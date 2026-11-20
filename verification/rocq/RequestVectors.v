From Stdlib Require Import Lists.List Strings.String Arith.PeanoNat NArith.
From YAMAI Require Import FixtureJson Requests Reactions.
Import ListNotations.
Open Scope string_scope.

(** 入力と期待値を別々に読む。要求モデルは action ID の等値性だけを使うため、
    ID には一意の自然数を割り当てる。 *)
Fixpoint id_index key (names : list string) : option nat :=
  match names with
  | [] => None
  | s :: tl => if String.eqb key s then Some 0 else option_map S (id_index key tl)
  end.
Definition enum {A} (table : list (string * A)) key :=
  option_map snd (find (fun p => String.eqb (fst p) key) table).
Definition invalid_rule := enum [("reject", Reject); ("default", Default); ("chombo", Chombo)].
Definition ron_rule := enum [("multiple", Multiple); ("head_bump", HeadBump); ("double_only", DoubleOnly)].
Definition reaction_kind := enum [("none", Pass); ("chi", Chi); ("pon", Pon); ("daiminkan", Daiminkan); ("hora", Ron)].
Definition source_kind := enum [("user", User); ("default", Automatic); ("cancelled", Cancelled)].
Definition ack_kind := enum [("accepted", Accepted); ("passed", Passed); ("superseded", Superseded);
                             ("defaulted", Defaulted); ("stale", Stale)].

Record raw_request := RawRequest {
  rid : string; seat : nat; limits : clock; fallback : string; choices : list (string * string)
}.
Definition read_candidate j :=
  let* id := word "action_id" j in let* a := field "action" j in
  let* kind := word "type" a in Some (id, kind).
Definition read_request grace j :=
  let* id := word "request_id" j in let* actor := natural "seat" j in
  let* timeout := natural "timeout_ms" j in let* bank := natural "time_bank_ms" j in
  let* default := word "default_action_id" j in let* cs := items "legal_actions" j in
  let* legal := traverse read_candidate cs in Some (RawRequest id actor (Clock grace timeout bank) default legal).

Record raw_step := RawStep { time : N; submission : option (string * string) }.
Definition read_step j :=
  let* t := field "at_us" j in let* us := number t in let* op := word "op" j in
  if String.eqb op "submit" then
    let* id := word "request_id" j in let* a := word "action_id" j in Some (RawStep us (Some (id, a)))
  else if (String.eqb op "advance" || String.eqb op "resolve")%bool then Some (RawStep us None)
  else None.
Definition action_names rs steps :=
  List.app (flat_map (fun r => map fst (choices r)) rs)
           (flat_map (fun t => match submission t with Some (_, a) => [a] | None => [] end) steps).

Definition choice_view := (nat * source * nat * nat)%type.
Definition observe {A} (s : selection A) : choice_view := (action_id s, origin s, elapsed_ms s, bank_ms s).
Definition read_choice ids j : option choice_view :=
  let* a := word "action_id" j in let* id := id_index a ids in
  let* src := word "source" j in let* origin := source_kind src in
  let* elapsed := natural "elapsed_ms" j in let* bank := natural "time_bank_ms" j in
  Some (id, origin, elapsed, bank).

Definition indexed {A} ids (convert : nat -> string -> option A) cs :=
  traverse (fun p => let* i := id_index (fst p) ids in
                     let* a := convert i (snd p) in Some (i, a)) cs.
Definition candidate {A} (cs : list (nat * A)) id :=
  option_map snd (find (fun p => Nat.eqb (fst p) id) cs).
Definition check_turn ids rule r steps expected : option Prop :=
  let* d := id_index (fallback r) ids in
  let* cs := indexed ids (fun i _ => Some i) (choices r) in
  let q := Offer (limits r) d d (candidate cs) in
  let project t := (time t,
        match submission t with
        | Some (req, a) => if String.eqb req (rid r)
                           then match id_index a ids with Some i => Action i | None => Timer end
                           else Timer
        | None => Timer end) in
  let* e := field (rid r) expected in let* wanted := read_choice ids e in
  Some (option_map observe (inputs rule q None (map project steps)) = Some wanted).

Definition relative origin s : option member :=
  if (s <? 4)%nat then
    match (s + 4 - origin) mod 4 with 1 => Some Near | 2 => Some Across | 3 => Some Far | _ => None end
  else None.
Definition read_result origin j :=
  let* kind := word "type" j in
  if String.eqb kind "penalty" then let* s := natural "offender" j in option_map Penalty (relative origin s)
  else let* actors := items "actors" j in
       let* seats := traverse (fun v => let* s := number v in relative origin (N.to_nat s)) actors in
       if String.eqb kind "hora" then
         let sorted := filter (fun s => existsb (same_member s) seats) members in
         if Nat.eqb (List.length sorted) (List.length seats) then Some (Wins sorted) else None
       else match seats with
            | [s] => let* a := reaction_kind kind in Some (Call s a)
            | [] => enum [("sanchaho", Sanchaho); ("continue", Continue)] kind
            | _ => None end.

Definition check_group ids rule ron origin rs steps expected effects : option Prop :=
  let at_seat s := find (fun r => Nat.eqb (seat r) ((origin + distance s) mod 4)) rs in
  let* n := at_seat Near in let* a := at_seat Across in let* f := at_seat Far in
  let ordered := Three n a f in
  let offer_for r := let* d := id_index (fallback r) ids in
                     let* cs := indexed ids (fun _ kind => reaction_kind kind) (choices r) in
                     Some (Request (limits r) d (candidate cs)) in
  let* nq := offer_for n in let* aq := offer_for a in let* fq := offer_for f in
  let project t := Tick (fun _ => true) (time t)
    (match submission t with
     | Some (req, key) =>
       match find (fun s => String.eqb req (rid (slot ordered s))) members, id_index key ids with
       | Some s, Some i => Submit s i | _, _ => Poll end
     | None => Poll end) in
  let read_seat s := let* e := field (rid (slot ordered s)) expected in
                     let* c := read_choice ids e in let* status := word "status" e in
                     let* k := ack_kind status in Some (c, k) in
  let* wanted := traverse read_seat members in
  match effects with [e] =>
    let* result := read_result origin e in
    let view tx := (effect tx, map (fun s => (observe (slot (frozen tx) s), terminal_ack tx s)) members) in
    Some (map view (commits (slot (Three nq aq fq)) rule ron opened (map project steps)) = [(result, wanted)])
  | _ => None end.

Definition request_case j : option Prop :=
  let* grace := natural "grace_ms" j in let* origin := natural "target" j in
  let* policy := word "invalid_action_policy" j in let* rule := invalid_rule policy in
  let* policy := word "ron_policy" j in let* ron := ron_rule policy in
  let* requests := items "requests" j in let* rs := traverse (read_request grace) requests in
  let* operations := items "steps" j in let* steps := traverse read_step operations in
  let* expected := field "expected" j in let* phase := word "phase" expected in
  let* states := field "requests" expected in
  let ids := action_names rs steps in
  if String.eqb phase "TERMINAL" then
    match rs with
    | [r] => check_turn ids rule r steps states
    | [_; _; _] => let* effects := items "effects" expected in check_group ids rule ron origin rs steps states effects
    | _ => None end
  else None.

Definition matches j : Prop := match request_case j with Some claim => claim | None => False end.
