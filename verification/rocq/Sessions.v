From Stdlib Require Import Lists.List Arith.PeanoNat Bool.Bool Lia.
From Stdlib Require Strings.String.
Import ListNotations.

(** §13.1, §15.1。認証済みの一つの play session。token は等値だけを使う不透明 ID。 *)
Inductive meter := Controls | ControlBytes | LedgerBytes | ReplayBytes.
Definition meters := [Controls; ControlBytes; LedgerBytes; ReplayBytes].
Definition fits (limits proposed : meter -> nat) :=
  forallb (fun k => proposed k <=? limits k) meters.

Lemma fits_spec limits proposed : fits limits proposed = true <-> forall k, proposed k <= limits k.
Proof.
  unfold fits. rewrite forallb_forall. split.
  - intros H k. apply Nat.leb_le, H. destruct k; cbn; auto.
  - intros H k _. apply Nat.leb_le, H.
Qed.

Record lease := Lease { token : nat; retired : list nat; owner : nat; expires : nat }.
Record proposal := Proposal {
  presented : nat; replacement : nat; transport : nat; now_ms : nat; lifetime : nat;
  last_seq : nat; trusted_transport : bool; replay_available : bool; snapshot_available : bool
}.

Definition renew head l p : option lease :=
  if (presented p =? token l) && (now_ms p <? expires l) && (0 <? lifetime p) &&
     trusted_transport p && (last_seq p <=? head) && (replay_available p || snapshot_available p)
  then let history := token l :: retired l in
       if in_dec Nat.eq_dec (replacement p) history then None
       else Some (Lease (replacement p) history (transport p) (now_ms p + lifetime p))
  else None.

Lemma renewed_fresh head l p next :
  renew head l p = Some next ->
  presented p = token l /\ now_ms p < expires l /\ last_seq p <= head /\
  retired next = token l :: retired l /\ ~ In (token next) (retired next) /\
  owner next = transport p /\ token next = replacement p.
Proof.
  unfold renew. destruct (_ && _) eqn:Hok; [|discriminate].
  destruct (in_dec _ _ _) as [|Hfresh]; [discriminate|].
  intro He. inversion He; subst. repeat rewrite andb_true_iff in Hok.
  rewrite Nat.eqb_eq, Nat.ltb_lt, Nat.leb_le in Hok. cbn in Hfresh |- *. intuition.
Qed.

Section Session.
  Context {Entry : Type}.
  Variable wire : Entry -> String.string.
  Variable limits : meter -> nat.

  Fixpoint payload_size (messages : list Entry) :=
    match messages with [] => 0 | m :: ms => String.length (wire m) + payload_size ms end.
  Lemma payload_size_app xs ys : payload_size (xs ++ ys) = payload_size xs + payload_size ys.
  Proof. induction xs; cbn; lia. Qed.

  Record session := Session {
    access : option lease; used : meter -> nat; ledger : list Entry
  }.
  Definition start first connection expiry :=
    Session (Some (Lease first [] connection expiry)) (fun _ => 0) [].
  Definition stop s := Session None (used s) (ledger s).

  (* ingress はこの session に帰属した制御入力。再送は既存 entry の配送予約。
     複数の出力を一つの原子操作として容量検査する。 *)
  Record batch := Batch {
    ingress : list String.string; entries : list Entry; retransmissions : list Entry
  }.
  Definition cost b k :=
    match k with
    | Controls => length (ingress b)
    | ControlBytes => fold_right (fun w n => String.length w + n) 0 (ingress b)
    | LedgerBytes => payload_size (entries b)
    | ReplayBytes => payload_size (retransmissions b)
    end.
  Definition proposed s b k := used s k + cost b k.
  Definition commit s b :=
    match access s with
    | None => s
    | Some _ => if fits limits (proposed s b)
                then Session (access s) (proposed s b) (ledger s ++ entries b)
                else stop s
    end.

  (* resume 入力の予算 admission 後、welcome のキュー登録を確定点とする。 *)
  Definition resume s p :=
    match access s with
    | None => s
    | Some l => match renew (length (ledger s)) l p with
                | None => s
                | Some next => Session (Some next) (used s) (ledger s)
                end
    end.

  Theorem over_limit_atomic s b k :
    limits k < proposed s b k -> access s <> None -> commit s b = stop s.
  Proof.
    intros Hover Hopen. unfold commit. destruct (access s); [|contradiction].
    destruct (fits limits (proposed s b)) eqn:Hf; [|reflexivity].
    pose proof (proj1 (fits_spec _ _) Hf k). lia.
  Qed.

  Theorem admitted_whole s b l :
    access s = Some l -> (forall k, proposed s b k <= limits k) ->
    commit s b = Session (Some l) (proposed s b) (ledger s ++ entries b).
  Proof. intros Hs Hfit. unfold commit. now rewrite Hs, (proj2 (fits_spec _ _) Hfit). Qed.

  Theorem refused_resume_atomic s l p :
    access s = Some l -> renew (length (ledger s)) l p = None -> resume s p = s.
  Proof. intros Hs Hr. unfold resume. now rewrite Hs, Hr. Qed.

  Inductive operation := Admit (b : batch) | Rotate (p : proposal) | Fatal.
  Definition step s op := match op with Admit b => commit s b | Rotate p => resume s p | Fatal => stop s end.
  Definition run := fold_left step.

  Theorem fatal_absorbing s trace : run trace (stop s) = stop s.
  Proof. induction trace as [|op tail IH]; [reflexivity|]. destruct op; exact IH. Qed.

  Lemma monotone_step s op k :
    used s k <= used (step s op) k /\ exists extra, ledger (step s op) = ledger s ++ extra.
  Proof.
    destruct op as [b|p|]; cbn [step].
    - unfold commit. destruct (access s); [destruct (fits limits (proposed s b))|];
        cbn [stop used ledger]; split; try apply Nat.le_refl; try (exists []; now rewrite app_nil_r).
      + unfold proposed. lia.
      + exists (entries b). reflexivity.
    - unfold resume. destruct (access s) as [l|]; [destruct (renew _ l p)|].
      all: split; [apply Nat.le_refl|exists []; now rewrite app_nil_r].
    - split; [apply Nat.le_refl|exists []; now rewrite app_nil_r].
  Qed.

  Theorem cumulative_trace trace s k :
    used s k <= used (run trace s) k /\ exists extra, ledger (run trace s) = ledger s ++ extra.
  Proof.
    revert s. induction trace as [|op tail IH]; intro s.
    - split; [apply Nat.le_refl|exists []; now rewrite app_nil_r].
    - destruct (monotone_step s op k) as [H1 [xs Hxs]].
      destruct (IH (step s op)) as [H2 [ys Hys]]. split; [cbn; lia|].
      exists (xs ++ ys). cbn [run fold_left] in *. now rewrite Hys, Hxs, app_assoc.
  Qed.

  Definition accounted s :=
    (forall k, used s k <= limits k) /\ used s LedgerBytes = payload_size (ledger s) /\
    forall l, access s = Some l -> NoDup (token l :: retired l).

  Lemma accounted_step s op : accounted s -> accounted (step s op).
  Proof.
    intro Hacc. pose proof Hacc as (Hlim & Hbytes & Hlease). destruct op as [b|p|].
    - cbn [step]. unfold commit. destruct (access s) as [l|] eqn:Ha; [|exact Hacc].
      destruct (fits limits (proposed s b)) eqn:Hfit.
      + split; [exact (proj1 (fits_spec _ _) Hfit)|]. split.
        * change (used s LedgerBytes + payload_size (entries b) = payload_size (ledger s ++ entries b)).
          now rewrite payload_size_app, Hbytes.
        * intros l' H. inversion H; subst. now apply Hlease.
      + repeat split; try assumption. discriminate.
    - cbn [step]. unfold resume. destruct (access s) as [l|] eqn:Ha; [|exact Hacc].
      destruct (renew _ l p) as [next|] eqn:Hr; [|exact Hacc].
      destruct (renewed_fresh _ _ _ _ Hr) as (_ & _ & _ & Hhistory & Hfresh & _).
      repeat split; try assumption. intros l' H. inversion H; subst. constructor; [exact Hfresh|].
      rewrite Hhistory. now apply Hlease.
    - repeat split; try assumption. discriminate.
  Qed.

  Theorem reachable_accounts trace first connection expiry :
    accounted (run trace (start first connection expiry)).
  Proof.
    assert (H : forall s, accounted s -> accounted (run trace s)).
    { induction trace as [|op tail IH]; intros s Hs; [exact Hs|]. apply IH, accounted_step, Hs. }
    apply H. split; [intro k; apply Nat.le_0_l|]. split; [reflexivity|].
    intros l Hl. inversion Hl; subst. constructor; [intro Hnil; inversion Hnil|constructor].
  Qed.

  (* 一度更新に使った token は、その後何回再開しても入力権限を取り戻さない。 *)
  Definition revoked id s := forall l, access s = Some l -> In id (retired l) /\ id <> token l.
  Lemma revoked_step id s op : revoked id s -> revoked id (step s op).
  Proof.
    intro H. destruct op as [b|p|]; cbn [step].
    - unfold commit. destruct (access s) as [l|] eqn:Ha; [|exact H].
      destruct (fits limits (proposed s b)); [intros l' Hl; apply H; now rewrite Ha|discriminate].
    - unfold resume. destruct (access s) as [l|] eqn:Ha; [|exact H].
      destruct (renew _ l p) as [next|] eqn:Hr; [|exact H].
      destruct (H l Ha) as [Hin _].
      destruct (renewed_fresh _ _ _ _ Hr) as (_ & _ & _ & Hhistory & Hfresh & _).
      intros l' Hl. injection Hl as <-. assert (In id (retired next)) by (rewrite Hhistory; now right).
      split; [assumption|]. intro Heq. subst. contradiction.
    - discriminate.
  Qed.

  Theorem old_token_never_active trace s p old next :
    access s = Some old -> renew (length (ledger s)) old p = Some next ->
    revoked (token old) (run trace (resume s p)).
  Proof.
    intros Ha Hr. assert (H : forall s', revoked (token old) s' -> revoked (token old) (run trace s')).
    { induction trace as [|op tail IH]; intros s' Hs; [exact Hs|]. apply IH, revoked_step, Hs. }
    apply H. unfold resume. rewrite Ha, Hr. intros l Hl. inversion Hl; subst.
    destruct (renewed_fresh _ _ _ _ Hr) as (_ & _ & _ & Hhist & Hfresh & _).
    rewrite Hhist in *. split; [now left|]. intro Heq. apply Hfresh. now left.
  Qed.
End Session.
