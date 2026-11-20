From Stdlib Require Import ZArith Lists.List Lia.
From YAMAI Require Import Views.
Import ListNotations.
Local Open Scope Z_scope.

(** §7.4–7.6、付録 A。確定済み event が公開点数・供託に与える効果。 *)
Definition scores := seat -> Z.
Definition sum4 (p : scores) := p Seat0 + p Seat1 + p Seat2 + p Seat3.
Definition credit (p : scores) s amount : scores :=
  fun t => if seat_eq s t then p t + amount else p t.
Lemma credit_total p s n : sum4 (credit p s n) = sum4 p + n.
Proof. destruct s; unfold sum4, credit; cbn; lia. Qed.

Record payment := Payment { payer : seat; payee : seat; points : nat }.
Definition transfer p x := credit (credit p (payer x) (- Z.of_nat (points x))) (payee x) (Z.of_nat (points x)).
Lemma payments_conserve payments p : sum4 (fold_left transfer payments p) = sum4 p.
Proof.
  revert p. induction payments as [|x xs IH]; intro p; [reflexivity|].
  cbn [fold_left]. rewrite IH. unfold transfer. rewrite !credit_total. lia.
Qed.

Inductive distribution := FirstWinner | EqualSplit.
Fixpoint credit_each (winners : list seat) amount p :=
  match winners with [] => p | s :: rest => credit_each rest amount (credit p s amount) end.
Lemma credit_each_total winners amount p :
  sum4 (credit_each winners amount p) = sum4 p + Z.of_nat (length winners) * amount.
Proof.
  revert p. induction winners as [|s rest IH]; intro p; [cbn; lia|].
  cbn [credit_each length]. rewrite IH, credit_total, Nat2Z.inj_succ. lia.
Qed.

Record book := Book { balances : scores; sticks : nat }.
Section Accounting.
  Variable stick_hundreds : nat.
  Definition pool b := Z.of_nat (sticks b) * Z.of_nat stick_hundreds.
  Definition total b := sum4 (balances b) + 100 * pool b.
  Definition deposit b s :=
    Book (credit (balances b) s (- (100 * Z.of_nat stick_hundreds))) (S (sticks b)).

  (* winners は採用された和了者を原因席から近い順に並べたもの。流局は空列。 *)
  Definition settle b payments winners rule :=
    let paid := fold_left transfer payments (balances b) in
    match winners with
    | [] => Book paid (sticks b)
    | first :: others =>
        let units := pool b in
        let n := Z.of_nat (S (length others)) in
        let awarded := match rule with
                       | FirstWinner => credit paid first (100 * units)
                       | EqualSplit => credit (credit_each winners (100 * (units / n)) paid)
                                              first (100 * (units mod n))
                       end in Book awarded 0
    end.

  Lemma deposit_conserves b s : total (deposit b s) = total b.
  Proof. unfold total, deposit, pool. cbn [balances sticks]. rewrite credit_total, Nat2Z.inj_succ. ring. Qed.

  Theorem settlement_conserves b payments winners rule :
    total (settle b payments winners rule) = total b.
  Proof.
    unfold total, settle. destruct winners as [|first others].
    - cbn [balances]. rewrite payments_conserve. reflexivity.
    - unfold pool. cbn [balances sticks]. destruct rule.
      + rewrite credit_total, payments_conserve. ring.
      + rewrite credit_total, credit_each_total, payments_conserve. cbn [length].
        set (n := Z.of_nat (S (length others))). set (u := Z.of_nat (sticks b) * Z.of_nat stick_hundreds).
        assert (Hn : n <> 0) by (unfold n; lia). pose proof (Z.div_mod u n Hn). nia.
  Qed.

  Inductive stage := NotStarted | Ready | InKyoku | Ended.
  Record game := Game { phase : stage; funds : book; reach_paid : list seat }.
  Inductive event := StartGame | StartKyoku | ReachAccepted (actor : seat)
                   | EndKyoku (payments : list payment) (winners : list seat) (rule : distribution)
                   | EndGame.
  Definition apply g e :=
    match phase g, e with
    | NotStarted, StartGame => Some (Game Ready (funds g) [])
    | Ready, StartKyoku => Some (Game InKyoku (funds g) [])
    | InKyoku, ReachAccepted s =>
        if in_dec seat_eq s (reach_paid g) then None
        else Some (Game InKyoku (deposit (funds g) s) (s :: reach_paid g))
    | InKyoku, EndKyoku payments winners rule =>
        Some (Game Ready (settle (funds g) payments winners rule) [])
    | Ready, EndGame => Some (Game Ended (funds g) [])
    | _, _ => None
    end.

  Theorem ended_frozen g e : phase g = Ended -> apply g e = None.
  Proof. intro H. unfold apply. now rewrite H. Qed.

  Lemma apply_conserves g e next : apply g e = Some next -> total (funds next) = total (funds g).
  Proof.
    unfold apply. destruct (phase g), e; try discriminate;
      try (destruct (in_dec seat_eq actor (reach_paid g))); intro H; inversion H; subst;
      cbn [funds]; auto using deposit_conserves, settlement_conserves.
  Qed.

  Inductive reachable (starting : Z) : game -> Prop :=
  | Initial : reachable starting (Game NotStarted (Book (fun _ => starting) 0) [])
  | Commit g e next : reachable starting g -> apply g e = Some next -> reachable starting next.
  Theorem points_and_sticks_conserved starting g :
    reachable starting g -> total (funds g) = 4 * starting.
  Proof.
    induction 1 as [|prev e next _ IH He]; [unfold total, pool, sum4; cbn [funds balances sticks]; ring|].
    now rewrite (apply_conserves _ _ _ He).
  Qed.
End Accounting.
