From Stdlib Require Import List String Bool PeanoNat ZArith.
From YAMAI Require Import FixtureJson Reactions RequestVectors HandInputs HandValue.
Import ListNotations.
Local Open Scope string_scope.

(** §7.6。公式の正例が持つ手牌、ルール、和了直前の局面を入力とする。
    期待結果は別に読み、同じ型への投影を比較する。 *)
Definition scoring_rules j :=
  let* open_hand := setting "kuitan" j in let* round_up := setting "kiriage_mangan" j in
  let* counted := word "kazoe_yakuman" j in let* robbery := word "ankan_chankan" j in
  let* ids := items "double_yakuman" j in let* ds := traverse text ids in
  Some (Rules open_hand round_up (String.eqb counted "yakuman") (String.eqb robbery "kokushi_only") ds).

Definition situation_from input state :=
  let* actor := natural "actor" input in let* from := natural "target" input in
  let* method := word "win_method" input in let* oya := natural "oya" state in
  let* w := field "bakaze" state in let* wind := read_tile w in
  let* t := field "winning_tile" input in let* tile := read_tile t in
  let* reach := setting "reach_accepted" state in let* double := setting "double_riichi" state in
  let* one := setting "ippatsu" state in let* replacement := setting "rinshan" state in
  let* last := setting "last_tile" state in let* first := setting "first_turn" state in
  let* kan := field "pending_kan" state in
  let* robbery := match kan with NullValue => Some "" | _ => word "kind" kan end in
  let* visible := read_tiles "dora_markers" input in let* hidden := read_tiles "ura_dora_markers" input in
  if String.eqb method (if Nat.eqb actor from then "tsumo" else "ron") then
    Some (Situation actor from oya (kind wind) tile reach double one replacement last first
          (negb (String.eqb robbery "")) (String.eqb robbery "ankan") visible hidden)
  else None.

(** 捨て牌のうち、最終手牌の待ちからフリテンを確定できるものを調べる。
    自分の河は常に対象。リーチ成立後は合法な暗槓でも待ちの集合が変わらない。
    他家の以前の打牌で和了していれば局は既に終了している。 *)
Fixpoint discarded_wait (actor : nat) (waits : list nat) (accepted : bool) (events : list json) : option bool :=
  match events with
  | [] => Some false
  | e :: rest =>
      let* typ := word "type" e in let* s := natural "actor" e in
      let own := Nat.eqb s actor in
      let* later := discarded_wait actor waits (accepted || (own && String.eqb typ "reach_accepted")) rest in
      if String.eqb typ "dahai" && (own || accepted) then
        let* pai := field "pai" e in let* t := read_tile pai in Some (has waits (kind t) || later)
      else Some later
  end.

Definition furiten_ok c h state :=
  let* declared := setting "furiten" state in let* pre := field "pre_state" state in
  let* accepted := setting "reach_accepted" pre in let* es := items "events" state in
  (* 最後の原因牌は見逃しではない。空の投影は過去の見逃しがなかった証拠ではない。 *)
  let* known := match removelast es with [] => Some false
                | prior => discarded_wait (winner c) (hand_waits h) accepted prior end in
  Some ((negb known || declared) && (negb declared || tsumo c)).

Record win := Win {
  actor : nat; from_seat : nat; win_tile : tile;
  yakus : list (string * nat * string); bonuses : awards;
  win_fu : nat; win_han : nat; base_points : N; points : N
}.

Definition hand_context input state :=
  let* c := situation_from input state in let* raw := field "hand" input in
  let* h := read_hand (Some (winner c)) raw in Some (c, h).

Definition fixture_furiten_ok fixture :=
  let* input := field "input" fixture in let* state := field "state" fixture in
  let* ctx := hand_context input state in furiten_ok (fst ctx) (snd ctx) state.

Definition evaluate_win r input state :=
  let* ctx := hand_context input state in let '(c,h) := ctx in let* ok := furiten_ok c h state in
  if negb ok then None else
  let* v := score r c h in
  let unit := if Nat.eqb (multiplier v) 0 then "han" else "yakuman" in
  Some (Win (winner c) (target c) (winning c) (map (fun p => (fst p, snd p, unit)) (roles v))
            (bonus v) (fu v) (han v) (basic v) (hand_points v)).

Definition recorded_win j :=
  let* a := natural "actor" j in let* t := natural "target" j in
  let* tile := field "winning_tile" j in let* wt := read_tile tile in
  let* ys := items "yakus" j in let* bs := items "bonuses" j in
  let* y := traverse (fun v => let* id := word "id" v in let* n := natural "value" v in
                               let* u := word "unit" v in Some (id, n, u)) ys in
  let* b := traverse (fun v => let* id := word "id" v in let* n := natural "han" v in Some (id,n)) bs in
  let* f := natural "fu" j in let* n := natural "han" j in
  let* base := quantity "basic_points" j in let* p := quantity "hand_points" j in
  Some (Win a t wt y b f n base p).

Inductive outcome := Hora (wins : list win) | Fanpai (tenpai : list bool) | TripleRon | Chombo (offender : nat).

Definition win_outcome rules input state :=
  let* r := scoring_rules rules in let* primary := evaluate_win r input state in
  let* rest := match field "other_winners" input with None => Some [] | Some a => array a end in
  let* others := traverse (fun entry => let* st := field "state" entry in evaluate_win r entry st) rest in
  let origin := from_seat primary in
  if Nat.eqb origin (actor primary) then
    match others with [] => Some (Hora [primary]) | _ => None end else
  let all := primary :: others in
  let claimed seat := existsb (fun w => Nat.eqb (actor w) seat) all in
  let choices := tabulate (fun i => if claimed ((origin + distance i) mod 4) then Ron else Pass) in
  let* policy := word "ron_policy" rules in let* p := ron_rule policy in
  match resolve p choices with
  | Sanchaho => Some TripleRon
  | Wins seats =>
      let chosen seat := existsb (fun s => Nat.eqb seat ((origin + distance s) mod 4)) seats in
      option_map Hora (traverse (fun s => find (fun w => Nat.eqb (actor w) s) all) (filter chosen (seq 0 4)))
  | _ => None end.

Definition evaluate rules input state :=
  let* typ := word "type" input in
  match typ with
  | "hora" => win_outcome rules input state
  | "ryukyoku" =>
      let* reason := word "reason" input in let* hs := items "hands" input in
      let* hands := traverse (fun '(s,j) => read_hand (Some s) j) (combine (seq 0 4) hs) in
      if String.eqb reason "fanpai" && Nat.eqb (List.length hs) 4 then
        Some (Fanpai (map (fun h => match hand_waits h with [] => false | _ => true end) hands)) else None
  | "penalty" => option_map Chombo (natural "offender" input)
  | _ => None end.

Definition recorded j :=
  let* typ := word "result_type" j in
  match typ with
  | "hora" => let* ws := items "wins" j in option_map Hora (traverse recorded_win ws)
  | "ryukyoku" => let* why := word "reason" j in let* tenpai := field "tenpai" j in
      match why, tenpai with "sanchaho", NullValue => Some TripleRon
      | "fanpai", Array xs => option_map Fanpai (traverse flag xs) | _, _ => None end
  | "penalty" => let* why := word "reason" j in if String.eqb why "illegal_action"
                 then option_map Chombo (natural "offender" j) else None
  | _ => None end.

Definition score_list key j := let* xs := items key j in traverse signed xs.
Definition projected default_rules fixture : option Prop :=
  let* overrides := field "rule_overrides" fixture in let* rules := override_fields default_rules overrides in
  let* input := field "input" fixture in let* state := field "state" fixture in let* e := field "expected" fixture in
  let* actual := evaluate rules input state in let* wanted := recorded e in
  let* before := score_list "scores" state in let* after := score_list "scores" e in let* deltas := score_list "deltas" e in
  let* old := quantity "kyotaku" state in let* next := quantity "kyotaku" e in let* stick := quantity "riichi_stick_value" rules in
  Some (actual = wanted /\ List.length before = 4%nat /\ List.length deltas = 4%nat /\
        map (fun '(s,d) => Z.add s d) (combine before deltas) = after /\
        (fold_right Z.add 0 deltas + (Z.of_N next - Z.of_N old) * Z.of_N stick = 0)%Z).

Definition matches rules fixture := match projected rules fixture with Some p => p | None => False end.
