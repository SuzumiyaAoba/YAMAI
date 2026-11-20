From Stdlib Require Import List Bool PeanoNat String NArith Lia.
From YAMAI Require Import HandScoring HandInputs.
Import ListNotations.
Local Open Scope string_scope.
Local Open Scope nat_scope.

(** 発行済みの和了局面。候補の役・符はこの局面と手牌から求める。 *)
Record situation := Situation {
  winner : nat; target : nat; dealer : nat; round_wind : nat; winning : tile;
  riichi : bool; double_riichi : bool; ippatsu : bool; rinshan : bool;
  last_tile : bool; first_turn : bool; chankan : bool; rob_ankan : bool;
  dora : list tile; ura : list tile
}.
Record rules := Rules {
  open_tanyao : bool; kiriage : bool; kazoe : bool; allow_ankan_robbery : bool;
  doubles : list string
}.
Definition tsumo c := winner c =? target c.
Definition seat_wind c := 27 + (winner c + 4 - dealer c) mod 4.
Definition has (xs : list nat) t := existsb (Nat.eqb t) xs.
Definition any_copy (xs : list nat) (wanted : list nat) := existsb (has wanted) xs.
Definition all_of (xs wanted : list nat) := forallb (has xs) wanted.
Definition terminals := [0;8;9;17;18;26].
Definition winds := [27;28;29;30].
Definition dragons := [31;32;33].

(** 同じ分解でもロン牌の割り当て先で暗刻・待ちの符が異なる。 *)
Inductive placement := PairWait | InMeld (i : nat) | Special.
Definition placements s tile :=
  match s with
  | Standard eye groups =>
      map InMeld (filter (fun i => match nth_error groups i with
        | Some m => has (members (as_group m)) tile | None => false end) (seq 0 (List.length groups))) ++
      (if Nat.eqb eye tile then [PairWait] else [])
  | _ => [Special]
  end%list.
Definition is_run m := match group_type m with Run => true | _ => false end.
Definition is_quad m := match group_type m with SetOfFour => true | _ => false end.
Definition closed_meld c p i m := negb (opened m) &&
  match p with InMeld j => tsumo c || negb (i =? j) | _ => true end.
Definition wait_fu tile p groups :=
  match p with
  | PairWait => 2
  | InMeld i => match nth_error groups i with
    | Some m => let b := base m in if is_run m &&
          ((tile =? S b) || ((b mod 9 =? 0) && (tile =? b + 2)) || ((b mod 9 =? 6) && (tile =? b)))
        then 2 else 0
    | None => 0 end
  | Special => 0
  end.
Definition meld_fu c p indexed :=
  let '(i, m) := indexed in
  (match group_type m with Run => 0 | SetOfThree => 2 | SetOfFour => 8 end) *
  (if closed_meld c p i m then 2 else 1) * (if has orphans (base m) then 2 else 1).

Definition awards := list (string * nat).
Definition award (id : string) value yes : awards := if yes : bool then
  match value with 0 => [] | _ => [(id,value)] end else [].
Definition amount (a : awards) := fold_right Nat.add 0 (map snd a).
Fixpoint insert (x : string * nat) (xs : awards) : awards :=
  match xs with [] => [x] | y :: tl =>
    match String.compare (fst x) (fst y) with Gt => y :: insert x tl | _ => x :: xs end end.
Definition sorted := fold_right insert ([] : awards).
Definition yakuman r name yes dbl := award name
  (match dbl with Some id => if existsb (String.eqb id) (doubles r) then 2 else 1 | None => 1 end) yes.
Definition next_dora t :=
  if t <? 27 then (t / 9) * 9 + (t + 1) mod 9
  else if t <? 31 then 27 + (t + 1 - 27) mod 4 else 31 + (t + 1 - 31) mod 3.
Definition bonuses c tiles :=
  let kinds := map kind tiles in
  let sum_markers ms := fold_right Nat.add 0 (map (fun m => count_occ Nat.eq_dec kinds (next_dora (kind m))) ms) in
  sorted (award "dora" (sum_markers (dora c)) true ++ award "uradora" (sum_markers (ura c)) true ++
          award "akadora" (List.length (filter red tiles)) true)%list.

Record value := Value { roles : awards; bonus : awards; fu : nat; han : nat; multiplier : nat;
                        basic : N; hand_points : N }.
Definition evaluate_form r c h s p : option value :=
  let t := kind (winning c) in
  let tiles := winning c :: physical h in let ids := map kind tiles in
  let honor := existsb (fun i => 27 <=? i) ids in
  let colors := filter (fun suit => existsb (fun i => (i <? 27) && (i / 9 =? suit)) ids) [0;1;2] in
  let one_suit := List.length colors =? 1 in
  let closed := negb (existsb opened (fixed h)) in
  let '(eye, constructed) := match s with Standard i ms => (i, map as_group ms) | _ => (34,[]) end in
  let normal := eye <? 34 in
  let groups := (constructed ++ fixed h)%list in let indexed := combine (seq 0 (List.length groups)) groups in
  let runs := map base (filter is_run groups) in
  let sets := map base (filter (fun m => negb (is_run m)) groups) in
  let quads := List.length (filter is_quad groups) in
  let hidden := List.length (filter (fun '(i,m) => negb (is_run m) && closed_meld c p i m) indexed) in
  let pair_points := (if has dragons eye then 2 else 0) + (if eye =? seat_wind c then 2 else 0) +
                     (if eye =? round_wind c then 2 else 0) in
  let wait := wait_fu t p groups in
  let pinfu := normal && closed && (List.length runs =? 4) && (pair_points + wait =? 0) in
  let repeated := fold_right Nat.add 0 (map (fun i => count_occ Nat.eq_dec runs i / 2) (seq 0 27)) in
  let all_suits ns max := existsb (fun i => all_of ns [i;i+9;i+18]) (seq 0 max) in
  let outside := normal && has orphans eye && forallb (fun m => any_copy (members m) orphans) groups &&
                 negb (List.length runs =? 0) in
  let kokushi := match s with ThirteenOrphans => true | _ => false end in
  let seven := match s with SevenPairs => true | _ => false end in
  let pre := histogram (concealed h) in let complete := adjust S t pre in
  let gates := [3;1;1;1;1;1;1;1;3] in let offset := hd 0 colors * 9 in
  let gate_test ns pred := forallb (fun '(i,n) => pred n (count_at ns (offset+i))) (combine (seq 0 9) gates) in
  let ym := yakuman r in
  let limits := List.concat [
    ym "kokushi_musou" kokushi (if forallb (fun i => count_at pre i =? 1) orphans then Some "kokushi_13_wait" else None);
    ym "suuankou" (normal && (hidden =? 4)) (match p with PairWait => Some "suuankou_tanki" | _ => None end);
    ym "daisangen" (all_of sets dragons) None;
    ym "shousuushii" ((List.length (filter (has sets) winds) =? 3) && has winds eye) None;
    ym "daisuushii" (all_of sets winds) (Some "daisuushii");
    ym "tsuuiisou" (forallb (Nat.leb 27) ids) None; ym "chinroutou" (all_of terminals ids) None;
    ym "ryuuiisou" (all_of [19;20;21;23;25;32] ids) None;
    ym "chuuren_poutou" ((List.length (fixed h) =? 0) && one_suit && negb honor && gate_test complete Nat.leb)
       (if gate_test pre Nat.eqb then Some "junsei_chuuren" else None);
    ym "suukantsu" (quads =? 4) None;
    ym "tenhou" (tsumo c && first_turn c && (winner c =? dealer c)) None;
    ym "chiihou" (tsumo c && first_turn c && negb (winner c =? dealer c)) None ] in
  let y id shut open yes := award id (if closed then shut else open) yes in
  let ordinary := List.concat [
    y (if double_riichi c then "double_riichi" else "riichi") (if double_riichi c then 2 else 1) 0 (riichi c);
    y "ippatsu" 1 0 (ippatsu c); y "menzen_tsumo" 1 0 (tsumo c);
    y "tanyao" 1 (if open_tanyao r then 1 else 0) (negb (any_copy ids orphans));
    y "pinfu" 1 0 pinfu; y "ryanpeikou" 3 0 (repeated =? 2); y "iipeikou" 1 0 (repeated =? 1);
    y "yakuhai_haku" 1 1 (has sets 31); y "yakuhai_hatsu" 1 1 (has sets 32); y "yakuhai_chun" 1 1 (has sets 33);
    y "seat_wind" 1 1 (has sets (seat_wind c)); y "round_wind" 1 1 (has sets (round_wind c));
    y "rinshan_kaihou" 1 1 (rinshan c); y "chankan" 1 1 (chankan c); y (if tsumo c then "haitei" else "houtei") 1 1 (last_tile c);
    y "sanshoku_doujun" 2 1 (all_suits runs 7);
    y "ikkitsuukan" 2 1 (existsb (fun b => all_of runs [b;b+3;b+6]) [0;9;18]);
    y "chanta" 2 1 (outside && honor); y "junchan" 3 2 (outside && negb honor);
    y "chiitoitsu" 2 0 seven; y "toitoi" 2 2 (normal && (List.length runs =? 0));
    y "sanankou" 2 2 (3 <=? hidden); y "honroutou" 2 2 (all_of orphans ids);
    y "sanshoku_doukou" 2 2 (all_suits sets 9); y "sankantsu" 2 2 (quads =? 3);
    y "shousangen" 2 2 ((List.length (filter (has sets) dragons) =? 2) && has dragons eye);
    y "honitsu" 3 2 (one_suit && honor); y "chinitsu" 6 5 (one_suit && negb honor) ] in
  let limit := amount limits in let usual := limit =? 0 in
  let raw := 20 + (if tsumo c && negb pinfu then 2 else 0) + (if negb (tsumo c) && closed then 10 else 0) +
             pair_points + wait + fold_right Nat.add 0 (map (meld_fu c p) indexed) in
  let f := if usual then (if seven then 25 else if negb (tsumo c) && negb closed && (raw =? 20) then 30 else ((raw+9)/10)*10) else 0 in
  let bs := if usual then bonuses c tiles else [] in let n := if usual then amount ordinary + amount bs else 0 in
  if (rob_ankan c && negb (allow_ankan_robbery r && kokushi)) || (usual && (amount ordinary =? 0)) then None else
  match basic_points (N.of_nat f) (N.of_nat n) (N.of_nat limit) (kazoe r) (kiriage r) with
  | None => None
  | Some b => Some (Value (sorted (if usual then ordinary else limits)) bs f n limit b
                    (fold_right N.add 0%N (map snd (payments b (winner c) (target c) (dealer c)))))
  end.

Fixpoint names_before (xs ys : awards) :=
  match xs, ys with [], _ => true | _, [] => false | (x,_)::xt, (y,_)::yt =>
    match String.compare x y with Lt => true | Gt => false | Eq => names_before xt yt end end.
Definition better x y :=
  match N.compare (hand_points x) (hand_points y) with Eq =>
    match Nat.compare (multiplier x) (multiplier y) with Eq =>
      match Nat.compare (han x) (han y) with Eq =>
        match Nat.compare (fu x) (fu y) with Eq => names_before (roles x) (roles y) | Gt => true | Lt => false end
      | Gt => true | Lt => false end
    | Gt => true | Lt => false end
  | Gt => true | Lt => false end.

Definition choose (left right : option value) :=
  match left, right with
  | None, _ => right | _, None => left
  | Some a, Some b => if better b a then right else left
  end.

Definition best_value := fold_right choose None.

(** 本場・供託を加算する前の hand_points は、どの成立候補の点数以上でもある。 *)
Theorem best_hand_points xs v :
  In (Some v) xs -> exists best, best_value xs = Some best /\ (hand_points v <= hand_points best)%N.
Proof.
  assert (Hchoose : forall a b, exists c, choose (Some a) (Some b) = Some c /\
      (hand_points a <= hand_points c)%N /\ (hand_points b <= hand_points c)%N).
  { intros a b. unfold choose. destruct (better b a) eqn:E;
      [exists b | exists a]; repeat split; try apply N.le_refl;
      unfold better in E; destruct (N.compare_spec (hand_points b) (hand_points a)); try discriminate; lia. }
  induction xs as [|first tail IH]; [contradiction|].
  cbn [In]. intros [E | Hin].
  - subst first. cbn [best_value fold_right]. fold (best_value tail).
    destruct (best_value tail) as [b|].
    + destruct (Hchoose v b) as [c [-> [H _]]]. now exists c.
    + exists v. auto using N.le_refl.
  - destruct (IH Hin) as [b [E Hb]]. cbn [best_value fold_right]. fold (best_value tail). rewrite E.
    destruct first as [a|]; [|now exists b].
    destruct (Hchoose a b) as [c [-> [_ H]]]. exists c. split; [reflexivity | lia].
Qed.

Definition score r c h :=
  let t := kind (winning c) in let counts := adjust S t (histogram (concealed h)) in
  let candidates := flat_map (fun s => map (evaluate_form r c h s) (placements s t))
                             (shapes (List.length (fixed h)) counts) in
  best_value candidates.
