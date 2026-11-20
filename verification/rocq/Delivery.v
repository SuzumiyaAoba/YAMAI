From Stdlib Require Import Lists.List Arith.PeanoNat Arith.Compare_dec Bool.Bool Lia.
From Stdlib Require Strings.String.
Import ListNotations.

(** §3.2, §5, §13。ledger の添字 [i] は 1 始まりの wire seq [S i] に対応する。 *)
Section Delivery.
  Context {Event View : Type}.
  Variable initial : View.
  Variable apply_event : View -> Event -> View.
  Variable view_eq : forall x y : View, {x = y} + {x <> y}.

  (* wire は一度直列化したオクテット列。body はその検証済みの解釈。 *)
  Inductive entry :=
  | Message (wire : String.string) (body : Event)
  | Snapshot (wire : String.string) (replaces : nat) (image : View).

  Definition bytes (e : entry) :=
    match e with Message w _ | Snapshot w _ _ => w end.

  Definition advance (v : View) (e : entry) :=
    match e with Message _ body => apply_event v body | Snapshot _ _ _ => v end.

  Definition state_at (log : list entry) (n : nat) :=
    fold_left advance (firstn n log) initial.

  Lemma firstn_next {A} (xs : list A) i x :
    nth_error xs i = Some x -> firstn (S i) xs = firstn i xs ++ [x].
  Proof.
    revert xs. induction i; intros [|y ys] H; try discriminate.
    - cbn in H. inversion H. reflexivity.
    - cbn. f_equal. now apply IHi.
  Qed.

  Lemma state_next log i e :
    nth_error log i = Some e ->
    state_at log (S i) = advance (state_at log i) e.
  Proof.
    intro H. unfold state_at. rewrite (firstn_next _ _ _ H), fold_left_app.
    reflexivity.
  Qed.

  Lemma firstn_unchanged {A} (xs ys : list A) n :
    n <= length xs -> firstn n (xs ++ ys) = firstn n xs.
  Proof. intro H. rewrite firstn_app, (proj2 (Nat.sub_0_le _ _) H), app_nil_r. reflexivity. Qed.

  (* 全ての checkpoint が実在した prefix を写すというホスト側の不変条件。 *)
  Definition checkpoints (log : list entry) :=
    forall i w k v, nth_error log i = Some (Snapshot w k v) ->
      k = i /\ v = state_at log i.

  Definition publish (log : list entry) (batch : list (String.string * Event)) :=
    log ++ map (fun m => Message (fst m) (snd m)) batch.

  Definition seal (log : list entry) w :=
    log ++ [Snapshot w (length log) (state_at log (length log))].

  Lemma checkpoints_append log extra :
    checkpoints log ->
    (forall j w k v, nth_error extra j = Some (Snapshot w k v) ->
       k = length log + j /\ v = state_at (log ++ extra) (length log + j)) ->
    checkpoints (log ++ extra).
  Proof.
    intros Hlog Hextra i w k v Hentry.
    destruct (lt_dec i (length log)) as [Hlt|Hge].
    - rewrite nth_error_app1 in Hentry by lia. apply Hlog in Hentry.
      unfold state_at. rewrite firstn_unchanged by lia. exact Hentry.
    - rewrite nth_error_app2 in Hentry by lia. apply Hextra in Hentry.
      now replace (length log + (i - length log)) with i in Hentry by lia.
  Qed.

  Lemma publish_valid log batch : checkpoints log -> checkpoints (publish log batch).
  Proof.
    intro H. apply checkpoints_append; [exact H|].
    intros j w k v. rewrite nth_error_map. destruct (nth_error batch j); discriminate.
  Qed.

  Lemma seal_valid log w : checkpoints log -> checkpoints (seal log w).
  Proof.
    intro H. apply checkpoints_append; [exact H|].
    intros [|[|j]] w' k v He; try discriminate. cbn in He. inversion He; subst.
    rewrite Nat.add_0_r. split; [reflexivity|]. unfold state_at.
    rewrite firstn_unchanged by lia. reflexivity.
  Qed.

  (* last は適用済み seq、through は welcome 時に固定した最大 seq。 *)
  Definition replay (log : list entry) last through := skipn last (firstn through log).

  Theorem replay_fixed log live last through :
    through <= length log -> replay (log ++ live) last through = replay log last through.
  Proof. intro H. unfold replay. now rewrite firstn_unchanged. Qed.

  Theorem replay_interval log last through :
    through <= length log ->
    length (replay log last through) = through - last /\
    forall j, j < through - last ->
      nth_error (replay log last through) j = nth_error log (last + j).
  Proof.
    intro H. unfold replay. split.
    - rewrite length_skipn, length_firstn, Nat.min_l by lia. reflexivity.
    - intros j Hj. rewrite nth_error_skipn, nth_error_firstn.
      now rewrite (proj2 (Nat.ltb_lt (last + j) through) ltac:(lia)).
  Qed.

  Record peer := Peer {
    applied : nat;
    visible : View;
    retained : nat -> option String.string;
    recovery : option nat
  }.

  Definition fresh := Peer 0 initial (fun _ => None) None.
  Definition waiting (p : peer) n :=
    Peer (applied p) (visible p) (retained p)
      (Some (match recovery p with None => n | Some old => Nat.max old n end)).

  Definition frontier p :=
    match recovery p with None => applied p | Some n => Nat.max (applied p) n end.
  Definition begin_resume p through :=
    if frontier p <=? through then Some (waiting p through) else None.

  Theorem resume_frontier p through :
    begin_resume p through = Some (waiting p through) <->
      applied p <= through /\ forall old, recovery p = Some old -> old <= through.
  Proof.
    unfold begin_resume, frontier. destruct (recovery p) as [n|].
    - destruct (Nat.max (applied p) n <=? through) eqn:H.
      + apply Nat.leb_le in H. split; [intros _; split; [lia|intros old He; inversion He; lia]|reflexivity].
      + apply Nat.leb_gt in H. split; [discriminate|]. intros [Hp Hr]. specialize (Hr n eq_refl). lia.
    - destruct (applied p <=? through) eqn:H.
      + apply Nat.leb_le in H. split; [intros _; split; [assumption|discriminate]|reflexivity].
      + apply Nat.leb_gt in H. split; [discriminate|]. intros [Hp _]. lia.
  Qed.

  Definition accept (p : peer) i w v :=
    Peer (S i) v (fun j => if Nat.eq_dec j i then Some w else retained p j)
      (match recovery p with
       | Some n => if S i <? n then Some n else None
       | None => None
       end).

  Inductive verdict := Applied | Duplicate | Forgotten | Conflict | Gap | InvalidSnapshot.

  Definition old_message (p : peer) i w :=
    match retained p i with
    | None => Forgotten
    | Some old => if String.eqb old w then Duplicate else Conflict
    end.

  (* フレーム・方向・mode/view の検査済み入力。midgame は途中観戦の初期化許可。 *)
  Definition receive (cap midgame : bool) (p : peer) i (e : entry) : verdict * peer :=
    if i <? applied p then (old_message p i (bytes e), p) else
    match e with
    | Message w body =>
        if i =? applied p then (Applied, accept p i w (apply_event (visible p) body))
        else (Gap, waiting p (S i))
    | Snapshot w k v =>
        if cap && (k =? i) then
          if i =? applied p then
            if (0 <? i) || midgame ||
                 match recovery p with Some _ => true | None => false end then
              (* 開始前の初期化・回復は初めて状態を与える。 *)
              if i =? 0 then (Applied, accept p i w v)
              else if view_eq (visible p) v then (Applied, accept p i w v)
                   else (InvalidSnapshot, p)
            else (InvalidSnapshot, p)
          else match recovery p with
               | Some target => if target <=? k then (Applied, accept p i w v)
                                else (InvalidSnapshot, p)
               | None => (InvalidSnapshot, p)
               end
        else (InvalidSnapshot, p)
    end.

  Theorem old_seq_never_reapplied cap midgame p i e :
    i < applied p -> receive cap midgame p i e = (old_message p i (bytes e), p).
  Proof. intro H. unfold receive. now rewrite (proj2 (Nat.ltb_lt _ _) H). Qed.

  Theorem retained_bytes_decide cap midgame p i e w :
    i < applied p -> retained p i = Some w ->
    receive cap midgame p i e =
      (if String.eqb w (bytes e) then Duplicate else Conflict, p).
  Proof. intros Hi Hw. rewrite old_seq_never_reapplied by exact Hi.
    unfold old_message. now rewrite Hw.
  Qed.

  Theorem snapshot_jump p i w image target midgame :
    applied p < i -> recovery p = Some target ->
    receive true midgame p i (Snapshot w i image) =
      if target <=? i then (Applied, accept p i w image) else (InvalidSnapshot, p).
  Proof.
    intros Hi Hr. unfold receive. rewrite (proj2 (Nat.ltb_ge i (applied p)) ltac:(lia)).
    now rewrite Nat.eqb_refl, (proj2 (Nat.eqb_neq i (applied p)) ltac:(lia)), Hr.
  Qed.

  Theorem only_recovery_can_skip cap midgame p i e next :
    applied p < i -> receive cap midgame p i e = (Applied, next) ->
    exists w image target, e = Snapshot w i image /\ cap = true /\
      recovery p = Some target /\ target <= i /\ next = accept p i w image.
  Proof.
    intros Hi Hrecv. unfold receive in Hrecv.
    rewrite (proj2 (Nat.ltb_ge i (applied p)) ltac:(lia)) in Hrecv.
    destruct e as [w body|w k v]; rewrite (proj2 (Nat.eqb_neq i (applied p)) ltac:(lia)) in Hrecv;
      [discriminate|]. destruct (cap && (k =? i)) eqn:Hok; [|discriminate].
    apply andb_true_iff in Hok as [Hcap Hk]. apply Nat.eqb_eq in Hk. subst k.
    destruct (recovery p) as [target|] eqn:Hr; [|discriminate].
    destruct (target <=? i) eqn:Htarget; [|discriminate]. apply Nat.leb_le in Htarget.
    inversion Hrecv. exists w, v, target. auto.
  Qed.

  Theorem gap_preserves_state cap midgame p i w body :
    applied p < i ->
    receive cap midgame p i (Message w body) = (Gap, waiting p (S i)).
  Proof.
    intro H. unfold receive. rewrite (proj2 (Nat.ltb_ge i (applied p)) ltac:(lia)).
    now rewrite (proj2 (Nat.eqb_neq i (applied p)) ltac:(lia)).
  Qed.

  Lemma accept_frontier p i w v :
    frontier (accept p i w v) <= Nat.max (frontier p) (S i).
  Proof.
    unfold frontier, accept. cbn [recovery applied]. destruct (recovery p) as [n|]; [|lia].
    destruct (S i <? n); lia.
  Qed.

  Lemma receive_frontier cap midgame p i e :
    frontier (snd (receive cap midgame p i e)) <= Nat.max (frontier p) (S i).
  Proof.
    unfold receive. destruct (i <? applied p); [apply Nat.le_max_l|].
    destruct e as [w body|w k v].
    - destruct (i =? applied p); [apply accept_frontier|].
      unfold frontier, waiting. cbn [snd applied recovery]. destruct (recovery p); lia.
    - destruct (cap && (k =? i)); [|apply Nat.le_max_l]. destruct (i =? applied p).
      + destruct ((0 <? i) || midgame || match recovery p with Some _ => true | None => false end);
          [|apply Nat.le_max_l]. destruct (i =? 0); [apply accept_frontier|].
        destruct (view_eq (visible p) v); [apply accept_frontier|apply Nat.le_max_l].
      + destruct (recovery p); [|apply Nat.le_max_l].
        destruct (_ <=? k); [apply accept_frontier|apply Nat.le_max_l].
  Qed.

  Definition aligned log p :=
    applied p <= length log /\ visible p = state_at log (applied p) /\
    forall i w, retained p i = Some w ->
      i < applied p /\ exists e, nth_error log i = Some e /\ bytes e = w.

  Lemma aligned_append log extra p : aligned log p -> aligned (log ++ extra) p.
  Proof.
    intros (Hpos & Hv & Hseen). split; [rewrite length_app; lia|]. split.
    - unfold state_at. now rewrite firstn_unchanged.
    - intros i w Hi. destruct (Hseen _ _ Hi) as (Hlt & e & He & Hw).
      split; [exact Hlt|]. exists e. rewrite nth_error_app1 by lia. auto.
  Qed.

  Lemma aligned_wait log p n : aligned log p -> aligned log (waiting p n).
  Proof. intros H. exact H. Qed.

  Lemma aligned_accept log p i e v :
    aligned log p -> applied p <= i -> nth_error log i = Some e ->
    v = state_at log (S i) -> aligned log (accept p i (bytes e) v).
  Proof.
    intros (Hp & Hv & Hseen) Hi He Hnext.
    assert (i < length log) by (apply nth_error_Some; congruence).
    split; [cbn; lia|]. split; [exact Hnext|]. intros j w Hget.
    cbn in Hget. destruct (Nat.eq_dec j i) as [->|Hne].
    - inversion Hget; subst. split; [cbn; lia|]. exists e. auto.
    - destruct (Hseen _ _ Hget) as [Hlt Hwire]. split; [cbn; lia|exact Hwire].
  Qed.

  Theorem receive_aligned log p cap midgame i e :
    checkpoints log -> aligned log p -> nth_error log i = Some e ->
    aligned log (snd (receive cap midgame p i e)).
  Proof.
    intros Hlog Hp He. pose proof (proj1 (proj2 Hp)) as Hv.
    unfold receive. destruct (i <? applied p) eqn:Hold; [exact Hp|].
    apply Nat.ltb_ge in Hold. pose proof (state_next _ _ _ He) as Hnext.
    destruct e as [w body|w k v].
    - destruct (i =? applied p) eqn:Hcur; [|now apply aligned_wait].
      apply Nat.eqb_eq in Hcur. subst i.
      apply (aligned_accept _ _ _ (Message w body)); auto. cbn in Hnext. now rewrite Hv.
    - destruct (Hlog _ _ _ _ He) as [Hk Himage].
      change (state_at log (S i) = state_at log i) in Hnext.
      assert (Ha : aligned log (accept p i w v)).
      { apply (aligned_accept _ _ _ (Snapshot w k v)); auto. congruence. }
      destruct (cap && (k =? i)); [|exact Hp]. destruct (i =? applied p).
      + destruct ((0 <? i) || midgame || match recovery p with Some _ => true | None => false end);
          [|exact Hp]. destruct (i =? 0); [exact Ha|]. destruct (view_eq (visible p) v); assumption.
      + destruct (recovery p) as [n|]; [|exact Hp]. destruct (n <=? k); assumption.
  Qed.

  (* ホスト追記・復旧開始・欠番・再配送の任意の交錯。通常切断は状態を保存する。 *)
  Inductive reachable (cap midgame : bool) : list entry -> peer -> Prop :=
  | Start : reachable cap midgame [] fresh
  | Commit log p batch : reachable cap midgame log p -> reachable cap midgame (publish log batch) p
  | Checkpoint log p w : reachable cap midgame log p -> cap = true -> reachable cap midgame (seal log w) p
  | Resume log p : reachable cap midgame log p -> reachable cap midgame log (waiting p (length log))
  | Deliver log p i e : reachable cap midgame log p -> nth_error log i = Some e ->
      reachable cap midgame log (snd (receive cap midgame p i e)).

  Theorem reachable_prefix cap midgame log p :
    reachable cap midgame log p -> checkpoints log /\ aligned log p.
  Proof.
    induction 1 as [|l r batch _ [Hl Hr]|l r w _ [Hl Hr] Hcap|l r _ [Hl Hr]|l r i e _ [Hl Hr] He].
    - split.
      + intros [|i] w k v; discriminate.
      + split; [reflexivity|]. split; [reflexivity|]. intros i w; discriminate.
    - split; [now apply publish_valid|now apply aligned_append].
    - split; [now apply seal_valid|now apply aligned_append].
    - split; [exact Hl|now apply aligned_wait].
    - split; [exact Hl|now apply receive_aligned].
  Qed.

  Definition supported cap e := match e with Message _ _ => True | Snapshot _ _ _ => cap = true end.

  Lemma contiguous_accept log cap p e :
    checkpoints log -> aligned log p -> nth_error log (applied p) = Some e ->
    supported cap e -> (applied p = 0 -> recovery p <> None) ->
    exists next, receive cap false p (applied p) e = (Applied, next) /\ applied next = S (applied p).
  Proof.
    intros Hlog Hp He Hcap Hz. unfold receive. rewrite Nat.ltb_irrefl, Nat.eqb_refl.
    destruct e as [w body|w k v]; [eexists; split; reflexivity|].
    destruct (Hlog _ _ _ _ He) as [-> Himage].
    change (cap = true) in Hcap. subst cap. rewrite Nat.eqb_refl.
    assert (Hallowed : (0 <? applied p) || false ||
                    match recovery p with Some _ => true | None => false end = true).
    { destruct (applied p) eqn:Hpos; [|reflexivity].
      destruct (recovery p); [reflexivity|]. exfalso. now apply Hz. }
    rewrite Hallowed. destruct (applied p =? 0); [eexists; split; reflexivity|].
    destruct (view_eq (visible p) v) as [Heq|Hne]; [eexists; split; reflexivity|].
    exfalso. apply Hne. rewrite Himage. exact (proj1 (proj2 Hp)).
  Qed.

  (* 再送の各フレームを実際の receive に渡す。途中で拒否や gap があれば失敗。 *)
  Fixpoint playback cap p i (frames : list entry) : option peer :=
    match frames with
    | [] => Some p
    | e :: tail => match receive cap false p i e with
                   | (Applied, next) => playback cap next (S i) tail
                   | _ => None
                   end
    end.

  Lemma playback_prefix log cap frames p :
    checkpoints log -> aligned log p -> (applied p = 0 -> recovery p <> None) ->
    Forall (supported cap) frames ->
    (forall j e, nth_error frames j = Some e -> nth_error log (applied p + j) = Some e) ->
    exists next, playback cap p (applied p) frames = Some next /\
                 applied next = applied p + length frames /\ aligned log next.
  Proof.
    intros Hlog. revert p. induction frames as [|e tail IH]; intros p Hp Hz Hcap Hframes.
    - exists p. cbn. rewrite Nat.add_0_r. auto.
    - inversion Hcap as [|? ? HeCap HtailCap]; subst.
      pose proof (Hframes 0 e eq_refl) as He. rewrite Nat.add_0_r in He.
      destruct (contiguous_accept _ _ _ _ Hlog Hp He HeCap Hz) as (p' & Hrecv & Hpos).
      pose proof (receive_aligned _ _ cap false _ _ Hlog Hp He) as Hnext.
      rewrite Hrecv in Hnext. cbn [snd] in Hnext.
      destruct (IH p' Hnext) as (next & Hplay & Hlength & Haligned).
      + lia.
      + exact HtailCap.
      + intros j frame Hframe. rewrite Hpos. replace (S (applied p) + j) with (applied p + S j) by lia.
        apply Hframes. exact Hframe.
      + exists next. cbn [playback]. rewrite Hrecv, <- Hpos. split; [exact Hplay|].
        split; [cbn; lia|exact Haligned].
  Qed.

  Theorem replay_converges log cap p through :
    checkpoints log -> aligned log p -> applied p <= through -> through <= length log ->
    Forall (supported cap) (replay log (applied p) through) ->
    exists next, playback cap (waiting p through) (applied p) (replay log (applied p) through) = Some next /\
                 applied next = through /\ visible next = state_at log through.
  Proof.
    intros Hlog Hp Hlast Hhead Hcap.
    destruct (replay_interval log (applied p) through Hhead) as [Hlen Hwire].
    destruct (playback_prefix log cap (replay log (applied p) through)
                (waiting p through) Hlog (aligned_wait _ _ _ Hp))
      as (next & Hplay & Hpos & Hnext).
    - discriminate.
    - exact Hcap.
    - intros j e He. change (nth_error log (applied p + j) = Some e).
      rewrite <- Hwire; [exact He|]. rewrite <- Hlen. apply nth_error_Some. congruence.
    - exists next. split; [exact Hplay|]. cbn [waiting applied] in Hpos. rewrite Hlen in Hpos.
      replace through with (applied next) by lia. split; [reflexivity|exact (proj1 (proj2 Hnext))].
  Qed.

  Theorem reachable_resume cap midgame log p through :
    reachable cap midgame log p -> applied p <= through -> through <= length log ->
    exists next, playback cap (waiting p through) (applied p) (replay log (applied p) through) = Some next /\
                 applied next = through /\ visible next = state_at log through.
  Proof.
    intros Hreach Hpos Hhead. destruct (reachable_prefix _ _ _ _ Hreach) as [Hlog Hp].
    apply replay_converges; try assumption.
    assert (Hsupported : Forall (supported cap) log).
    { clear Hlog Hp Hhead Hpos through. induction Hreach; try assumption.
      - constructor.
      - apply Forall_app. split; [assumption|]. apply Forall_map, Forall_forall. intros [w body] _. exact I.
      - apply Forall_app. split; [assumption|]. constructor; [assumption|constructor]. }
    apply Forall_forall. intros e Hin. apply (proj1 (Forall_forall _ _) Hsupported).
    apply In_nth_error in Hin as [j He]. apply nth_error_In with (applied p + j).
    destruct (replay_interval log (applied p) through Hhead) as [Hlen Hwire].
    rewrite <- Hwire; [exact He|]. rewrite <- Hlen. apply nth_error_Some. congruence.
  Qed.

  Theorem current_head_can_resume cap midgame log p :
    reachable cap midgame log p ->
    begin_resume p (length log) = Some (waiting p (length log)).
  Proof.
    intro H. unfold begin_resume. assert (Hhead : frontier p <= length log).
    { induction H.
      - cbn. lia.
      - unfold publish. rewrite length_app. lia.
      - unfold seal. rewrite length_app. lia.
      - unfold frontier, waiting in *. cbn [applied recovery]. destruct (recovery p); lia.
      - apply Nat.le_trans with (Nat.max (frontier p) (S i)); [apply receive_frontier|].
        assert (i < length log) by (apply nth_error_Some; congruence). lia. }
    now rewrite (proj2 (Nat.leb_le _ _) Hhead).
  Qed.
End Delivery.
