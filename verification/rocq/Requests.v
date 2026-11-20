From Stdlib Require Import Arith.PeanoNat NArith Lists.List Lia.
Import ListNotations.

(** §8–9。時刻は発行 barrier からの単調時計の差（マイクロ秒）。 *)
Record clock := Clock { grace : nat; timeout : nat; bank : nat }.
Definition deadline c := grace c + timeout c + bank c.
Definition deadline_us c := (N.of_nat (deadline c) * 1000)%N.
Definition milliseconds us := N.to_nat (us / 1000)%N.
Definition remaining c elapsed :=
  bank c - Nat.min (elapsed - (grace c + timeout c)) (bank c).

(** ホストのタイマー処理が遅れても個別期限で時計を止める。
    二進表現の時刻を期限に丸めてから nat に変換する。 *)
Definition observed_clock c (us : N) :=
  let elapsed := N.to_nat (N.min (us / 1000) (N.of_nat (deadline c))) in
  (elapsed, remaining c elapsed).

Lemma observed_elapsed c us :
  fst (observed_clock c us) = Nat.min (milliseconds us) (deadline c).
Proof. unfold observed_clock, milliseconds. cbn [fst]. now rewrite N2Nat.inj_min, Nat2N.id. Qed.

Lemma remaining_bounds c t : remaining c t <= bank c.
Proof. unfold remaining. lia. Qed.

Lemma deadline_exhausts_bank c : remaining c (deadline c) = 0.
Proof. unfold remaining, deadline. rewrite Nat.add_sub_swap by lia.
  replace (grace c + timeout c - (grace c + timeout c)) with 0 by lia.
  cbn. rewrite Nat.min_id. lia.
Qed.

Record offer (A : Type) := Offer {
  timing : clock; default_id : nat; default_move : A; alternative : nat -> option A
}.
Arguments Offer {A}.
Arguments timing {A}.
Arguments default_id {A}.
Arguments default_move {A}.
Arguments alternative {A}.

Definition lookup {A} (q : offer A) id :=
  if id =? default_id q then Some (default_move q) else alternative q id.

Inductive source := User | Automatic | Cancelled.
Record selection (A : Type) := Selection {
  action_id : nat; move : A; origin : source; elapsed_ms : nat; bank_ms : nat
}.
Arguments Selection {A}.
Arguments action_id {A}.
Arguments move {A}.
Arguments origin {A}.
Arguments elapsed_ms {A}.
Arguments bank_ms {A}.

Definition fix_choice {A} (q : offer A) id (a : A) src elapsed :=
  Selection id a src elapsed (remaining (timing q) elapsed).
Definition use_default {A} (q : offer A) elapsed :=
  fix_choice q (default_id q) (default_move q) Automatic elapsed.

Definition expire {A} (q : offer A) us (s : option (selection A)) :=
  match s with
  | Some _ => s
  | None => let d := deadline (timing q) in
            if (deadline_us (timing q) <=? us)%N then Some (use_default q d) else None
  end.

Inductive policy := Reject | Default | Chombo.
Inductive input := Timer | Action (id : nat).
(* Cancel は group 全体の取消し、Late は終端 ACK の後に記録する診断の契機。 *)
Inductive notice := Quiet | Rejected | Cancel | RequestConflict | Late.

Definition register {A} rule (q : offer A) us s op : option (selection A) * notice :=
  let current := expire q us s in
  match op with
  | Timer => (current, Quiet)
  | Action id =>
      match current with
      | Some fixed =>
          match origin fixed with
          | Automatic | Cancelled => (current, Late)
          | User => (current, if id =? action_id fixed then Quiet else RequestConflict)
          end
      | None =>
          let elapsed := milliseconds us in
          match lookup q id with
          | Some a => (Some (fix_choice q id a User elapsed), Quiet)
          | None => match rule with
                    | Reject => (None, Rejected)
                    | Default => (Some (use_default q elapsed), Quiet)
                    | Chombo => (None, Cancel)
                    end
          end
      end
  end.

Definition sound_choice {A} (q : offer A) (s : selection A) :=
  lookup q (action_id s) = Some (move s) /\
  elapsed_ms s <= deadline (timing q) /\
  bank_ms s = remaining (timing q) (elapsed_ms s) /\
  match origin s with
  | User => elapsed_ms s < deadline (timing q)
  | Automatic | Cancelled => action_id s = default_id q
  end.

Lemma default_sound {A} (q : offer A) t :
  t <= deadline (timing q) -> sound_choice q (use_default q t).
Proof. intro H. unfold sound_choice, use_default, fix_choice, lookup; cbn.
  rewrite Nat.eqb_refl. auto.
Qed.

Lemma before_deadline_ms us c : (us < deadline_us c)%N -> milliseconds us < deadline c.
Proof.
  unfold deadline_us, milliseconds. intro H.
  assert (us / 1000 < N.of_nat (deadline c))%N by (apply N.Div0.div_lt_upper_bound; lia).
  lia.
Qed.

Theorem fixed_clock_and_action {A} rule (q : offer A) us s op :
  fst (register rule q us (Some s) op) = Some s.
Proof.
  destruct op as [|id]; [reflexivity|]. unfold register, expire.
  destruct (origin s); reflexivity.
Qed.

Theorem timeout_wins {A} rule (q : offer A) us op :
  (deadline_us (timing q) <= us)%N ->
  fst (register rule q us None op) = Some (use_default q (deadline (timing q))).
Proof.
  intro H. unfold register, expire. rewrite (proj2 (N.leb_le _ _) H).
  destruct op; reflexivity.
Qed.

Theorem legal_before_deadline {A} rule (q : offer A) us id a :
  (us < deadline_us (timing q))%N -> lookup q id = Some a ->
  register rule q us None (Action id) =
    (Some (fix_choice q id a User (milliseconds us)), Quiet).
Proof.
  intros Ht Ha. unfold register, expire.
  now rewrite (proj2 (N.leb_gt _ _) Ht), Ha.
Qed.

Theorem reject_keeps_open {A} (q : offer A) us id :
  (us < deadline_us (timing q))%N -> lookup q id = None ->
  register Reject q us None (Action id) = (None, Rejected).
Proof.
  intros Ht Ha. unfold register, expire.
  now rewrite (proj2 (N.leb_gt _ _) Ht), Ha.
Qed.

Lemma register_sound {A} rule (q : offer A) us s op fixed :
  (forall old, s = Some old -> sound_choice q old) ->
  fst (register rule q us s op) = Some fixed -> sound_choice q fixed.
Proof.
  intros IH H. destruct s as [old|].
  - rewrite fixed_clock_and_action in H. inversion H; subst. now apply IH.
  - unfold register, expire in H. destruct (deadline_us (timing q) <=? us)%N eqn:Hd.
    + destruct op; inversion H; subst; apply default_sound; lia.
    + apply N.leb_gt, before_deadline_ms in Hd. destruct op as [|id]; [discriminate|].
      destruct (lookup q id) as [a|] eqn:Ha.
      * inversion H; subst. unfold sound_choice, fix_choice; cbn. auto with arith.
      * assert (Hdefault : sound_choice q (use_default q (milliseconds us)))
          by (apply default_sound; lia).
        destruct rule; inversion H; subst. exact Hdefault.
Qed.

Fixpoint inputs {A} rule (q : offer A) s (trace : list (N * input)) :=
  match trace with
  | [] => s
  | (us, op) :: tail => inputs rule q (fst (register rule q us s op)) tail
  end.

Theorem reachable_selection {A} rule (q : offer A) trace s :
  inputs rule q None trace = Some s -> sound_choice q s.
Proof.
  assert (H : forall start, (forall x, start = Some x -> sound_choice q x) ->
              inputs rule q start trace = Some s -> sound_choice q s).
  { induction trace as [|[us op] tail IH]; intros start Hstart; cbn.
    - apply Hstart.
    - apply IH. intros x. apply register_sound, Hstart. }
  apply H. discriminate.
Qed.

Theorem fixed_under_retries {A} rule (q : offer A) trace s :
  inputs rule q (Some s) trace = Some s.
Proof.
  induction trace as [|[us op] tail IH]; [reflexivity|].
  cbn [inputs]. now rewrite fixed_clock_and_action.
Qed.

(* §9.2。同一 request に登録済みの後着 action_id を保ち、再送を冪等にする。
   新規通知を予約する段階で登録するので、終端 ACK を待つ間の重複も除ける。 *)
Definition reserve_stale (known : list nat) id : list nat * bool :=
  if in_dec Nat.eq_dec id known then (known, false) else (id :: known, true).

Theorem stale_once known id :
  reserve_stale (fst (reserve_stale known id)) id =
    (fst (reserve_stale known id), false).
Proof.
  unfold reserve_stale. destruct (in_dec Nat.eq_dec id known) as [Hin|Hnew]; cbn [fst].
  - destruct (in_dec Nat.eq_dec id known); tauto.
  - destruct (in_dec Nat.eq_dec id (id :: known)); [reflexivity|]. exfalso; apply n. now left.
Qed.

Fixpoint stale_notices known attempts :=
  match attempts with
  | [] => []
  | id :: tail =>
      let '(seen, fresh) := reserve_stale known id in
      let later := stale_notices seen tail in if fresh then id :: later else later
  end.

Theorem stale_notifications_unique attempts known :
  NoDup (stale_notices known attempts) /\
  forall id, In id (stale_notices known attempts) <-> In id attempts /\ ~ In id known.
Proof.
  revert known. induction attempts as [|first tail IH]; intro known.
  - split; [constructor|intro id; cbn; tauto].
  - cbn [stale_notices]. unfold reserve_stale. destruct (in_dec Nat.eq_dec first known) as [Hold|Hnew].
    + destruct (IH known) as [Hnodup Hin]. split; [exact Hnodup|].
      intro id. rewrite Hin. cbn [In]. intuition congruence.
    + destruct (IH (first :: known)) as [Hnodup Hin]. split.
      * constructor; [rewrite Hin; cbn; tauto|exact Hnodup].
      * intro id. cbn [In]. rewrite Hin. cbn [In]. destruct (Nat.eq_dec first id); intuition congruence.
Qed.
