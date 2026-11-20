From Stdlib Require Import List Bool PeanoNat NArith.
Import ListNotations.

(** 牌番号は萬子・筒子・索子・字牌の順に 0..33。枚数には副露と暗槓を含めず、
    確定済みの面子の数だけ、残りの分解で作る面子数を減らす。 *)
Inductive meld := Triplet (base : nat) | Sequence (base : nat).
Inductive shape := SevenPairs | ThirteenOrphans | Standard (pair : nat) (groups : list meld).

Definition count_at (counts : list nat) (tile : nat) := nth tile counts 0.

Fixpoint adjust (f : nat -> nat) (tile : nat) (counts : list nat) :=
  match tile, counts with
  | _, [] => []
  | O, n :: rest => f n :: rest
  | S i, n :: rest => n :: adjust f i rest
  end.

Fixpoint first_occupied (counts : list nat) : option nat :=
  match counts with
  | [] => None
  | 0 :: rest => option_map S (first_occupied rest)
  | _ :: _ => Some 0
  end.

Definition groups_at (counts : list nat) (base : nat) : list (meld * list nat) :=
  (if 3 <=? count_at counts base then
     [(Triplet base, adjust (fun n => n - 3) base counts)] else []) ++
  (if (base <? 27) && (base mod 9 <=? 6) &&
      (0 <? count_at counts (S base)) && (0 <? count_at counts (S (S base))) then
     [(Sequence base, fold_right (adjust Nat.pred) counts [base; S base; S (S base)])]
   else []).

Fixpoint decompose (remaining : nat) (counts : list nat) : list (list meld) :=
  if negb (Nat.eqb (fold_right Nat.add 0 counts) (3 * remaining)) then [] else
  match remaining with
  | O => [[]]
  | S n =>
      match first_occupied counts with
      | None => []
      | Some base =>
          flat_map (fun '(m, rest) => map (cons m) (decompose n rest)) (groups_at counts base)
      end
  end.

Theorem decompose_group_count remaining counts groups :
  In groups (decompose remaining counts) -> length groups = remaining.
Proof.
  revert counts groups. induction remaining as [|n IH]; intros counts groups; cbn [decompose].
  - destruct (negb _) eqn:E; [contradiction|]. intros [<- | []]. reflexivity.
  - destruct (negb _) eqn:E; [contradiction|].
    destruct (first_occupied counts) as [base|]; [|contradiction].
    intros H. apply in_flat_map in H as [[m rest] [_ H]].
    apply in_map_iff in H as [tail [<- H]]. simpl. f_equal. exact (IH _ _ H).
Qed.

Definition orphans := [0; 8; 9; 17; 18; 26; 27; 28; 29; 30; 31; 32; 33].
Definition shapes (fixed : nat) (counts : list nat) : list shape :=
  let special :=
    if (fixed =? 0) && (fold_right Nat.add 0 counts =? 14) then
      (if length (filter (Nat.eqb 2) counts) =? 7 then [SevenPairs] else []) ++
      (if forallb (fun i => 0 <? count_at counts i) orphans &&
          (fold_right Nat.add 0 (map (count_at counts) orphans) =? 14)
       then [ThirteenOrphans] else [])
    else [] in
  special ++ flat_map (fun i =>
    if 2 <=? count_at counts i then
      map (Standard i) (decompose (4 - fixed) (adjust (fun n => n - 2) i counts))
    else []) (seq 0 34).

Definition waits (fixed : nat) (concealed physical : list nat) : list nat :=
  filter (fun tile =>
    (count_at physical tile <? 4) &&
    match shapes fixed (adjust S tile concealed) with [] => false | _ => true end)
    (seq 0 34).

Theorem wait_respects_inventory fixed concealed physical tile :
  In tile (waits fixed concealed physical) -> count_at physical tile < 4.
Proof.
  unfold waits. intro H. apply filter_In in H as [_ H].
  apply Bool.andb_true_iff in H as [H _]. now apply Nat.ltb_lt.
Qed.

Example ambiguous_hand :
  let answers := shapes 0 (repeat 2 7 ++ repeat 0 27) in
  existsb (fun s => match s with SevenPairs => true | _ => false end) answers &&
  existsb (fun s => match s with Standard _ _ => true | _ => false end) answers = true.
Proof. vm_compute. reflexivity. Qed.

Local Open Scope N_scope.

(** 役なしは None。満貫以上を先に判定するため、翻数が大きくても
    翻数に比例する大きさのべき乗を計算しない。 *)
Definition basic_points (fu han yakuman : N) (kazoe kiriage : bool) : option N :=
  if 0 <? yakuman then Some (8000 * yakuman) else
  if han =? 0 then None else Some (
  if 13 <=? han then (if kazoe then 8000 else 6000) else
  if 11 <=? han then 6000 else if 8 <=? han then 4000 else if 6 <=? han then 3000 else
  if (5 <=? han) || ((han =? 4) && (40 <=? fu)) || ((han =? 3) && (70 <=? fu)) ||
     (kiriage && (((han =? 4) && (30 <=? fu)) || ((han =? 3) && (60 <=? fu))))
  then 2000 else fu * 2 ^ (han + 2)).

Definition ceil100 (points : N) := ((points + 99) / 100) * 100.
Definition payments (basic : N) (actor target dealer : nat) : list (nat * N) :=
  if Nat.eqb actor target then
    map (fun seat =>
      (seat, ceil100 (basic * (if Nat.eqb actor dealer || Nat.eqb seat dealer then 2 else 1))))
        (filter (fun seat => negb (Nat.eqb actor seat)) (seq 0 4))
  else [(target, ceil100 (basic * (if Nat.eqb actor dealer then 6 else 4)))].

Theorem rounded_to_hundreds points : ceil100 points mod 100 = 0.
Proof. unfold ceil100. apply N.Div0.mod_mul. Qed.

Example kiriage_boundary :
  basic_points 30 4 0 true false = Some 1920 /\
  basic_points 30 4 0 true true = Some 2000.
Proof. split; reflexivity. Qed.
