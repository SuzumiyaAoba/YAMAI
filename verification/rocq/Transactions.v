From Stdlib Require Import Lists.List Arith.PeanoNat Lia.
From Stdlib Require Strings.String.
From YAMAI Require Import Requests Reactions Delivery Sessions.
Import ListNotations.

(** §3.2, §8.1.2, §8.4–8.5, §13。group の確定から一つの受信 session への配送まで。 *)
Inductive audience := Responder (s : member) | OtherPeer | Detached.

Section Transaction.
  Context {Event View : Type}.
  Variable request_id : member -> nat.
  (* 同じ種別に複数の候補がある。採用した request/action の組を profile の展開へ渡す。 *)
  Definition adopted_ids tx :=
    map (fun s => (request_id s, action_id (slot (frozen tx) s))) (filter (adopted (effect tx)) members).

  Theorem effect_uses_frozen_ids tx rid aid :
    In (rid, aid) (adopted_ids tx) <-> exists s,
      adopted (effect tx) s = true /\ request_id s = rid /\ action_id (slot (frozen tx) s) = aid.
  Proof.
    unfold adopted_ids. rewrite in_map_iff. split.
    - intros (s & He & Hin). apply filter_In in Hin as [_ Hwin]. inversion He; subst. eauto.
    - intros (s & Hwin & <- & <-). exists s. split; [reflexivity|].
      apply filter_In. split; [destruct s; cbn; auto|exact Hwin].
  Qed.

  Variable expand : result -> list (nat * nat) -> list Event.
  Inductive message :=
  | RejectedAck (request action elapsed bank : nat)
  | TerminalAck (request action : nat) (status : ack) (elapsed bank : nat)
  | GameEvent (e : Event).

  Definition terminal tx s :=
    let fixed := slot (frozen tx) s in
    TerminalAck (request_id s) (action_id fixed) (terminal_ack tx s) (elapsed_ms fixed) (bank_ms fixed).

  Definition before_terminal tx s op :=
    match effect tx, op with
    | Penalty offender, Submit _ id =>
        let fixed := slot (frozen tx) s in
        if same_member s offender
        then [RejectedAck (request_id s) id (elapsed_ms fixed) (bank_ms fixed)] else []
    | _, _ => []
    end.

  Definition project tx who op :=
    let events := map GameEvent (expand (effect tx) (adopted_ids tx)) in
    match who with
    | Responder s => before_terminal tx s op ++ terminal tx s :: events
    | OtherPeer => events
    | Detached => []
    end.

  Theorem ack_before_results tx s op :
    project tx (Responder s) op = before_terminal tx s op ++
      terminal tx s :: map GameEvent (expand (effect tx) (adopted_ids tx)).
  Proof. reflexivity. Qed.

  (* seq ごとに最初の payload を一度だけ確定する。serializer は session に固定。 *)
  Variable encode : nat -> message -> String.string.
  Local Notation record := (@Delivery.entry message View).
  Fixpoint number seq (messages : list message) : list record :=
    match messages with
    | [] => []
    | m :: tail => Delivery.Message (encode seq m) m :: number (S seq) tail
    end.

  Lemma numbered_exactly seq ms j m :
    nth_error ms j = Some m ->
    nth_error (number seq ms) j = Some (Delivery.Message (encode (seq + j) m) m).
  Proof.
    revert seq j. induction ms as [|a tail IH]; intros seq [|j] H; try discriminate.
    - cbn in H. inversion H; subst. now rewrite Nat.add_0_r.
    - cbn [number nth_error]. rewrite Nat.add_succ_r. apply (IH (S seq) j H).
  Qed.

  Variable limits : meter -> nat.
  Local Notation peer := (@Sessions.session record).
  Definition outgoing (p : peer) tx who op :=
    Sessions.Batch [] (number (S (length (Sessions.ledger p))) (project tx who op)) [].

  Definition dispatch (answer : phase * option settlement) (p : peer) who op :=
    (fst answer,
     match snd answer with
     | None => p
     | Some tx => Sessions.commit Delivery.bytes limits p (outgoing p tx who op)
     end).

  (* 他の席の容量や切断が group の終端判断へ影響しない。 *)
  Theorem decision_independent_of_delivery answer p who op :
    fst (dispatch answer p who op) = fst answer.
  Proof. reflexivity. Qed.

  Theorem detached_ledger p tx phase op :
    Sessions.ledger (snd (dispatch (phase, Some tx) p Detached op)) = Sessions.ledger p.
  Proof.
    cbn [dispatch snd]. unfold Sessions.commit. destruct (Sessions.access p); [|reflexivity].
    destruct (fits limits _); [apply app_nil_r|reflexivity].
  Qed.

  Theorem transaction_replay phase tx p who op l live :
    Sessions.access p = Some l ->
    (forall k, Sessions.proposed Delivery.bytes p (outgoing p tx who op) k <= limits k) ->
    let next := snd (dispatch (phase, Some tx) p who op) in
    let old := length (Sessions.ledger p) in
    Delivery.replay (Sessions.ledger next ++ live) old (length (Sessions.ledger next)) =
      number (S old) (project tx who op).
  Proof.
    intros Ha Hfit. cbn [dispatch snd].
    rewrite (Sessions.admitted_whole _ _ _ _ _ Ha Hfit).
    rewrite Delivery.replay_fixed by lia. cbn [Sessions.ledger].
    unfold Delivery.replay. rewrite firstn_all, skipn_app, skipn_all, Nat.sub_diag. reflexivity.
  Qed.

  Theorem resolved_ack_replays requests invalid ron pending external us op tx p s l live :
    snd (Reactions.step requests invalid ron pending external us op) = Some tx ->
    Sessions.access p = Some l ->
    (forall k, Sessions.proposed Delivery.bytes p (outgoing p tx (Responder s) op) k <= limits k) ->
    let old := length (Sessions.ledger p) in
    let next := snd (dispatch (Reactions.step requests invalid ron pending external us op) p (Responder s) op) in
    let offset := length (before_terminal tx s op) in
    nth_error (Delivery.replay (Sessions.ledger next ++ live) old (length (Sessions.ledger next))) offset =
      Some (Delivery.Message (encode (S old + offset) (terminal tx s)) (terminal tx s)).
  Proof.
    destruct (Reactions.step _ _ _ _ _ _ _) as [phase answer]. cbn [snd].
    intros H Ha Hfit. subst answer.
    rewrite (transaction_replay phase tx p (Responder s) op l live Ha Hfit).
    apply numbered_exactly. rewrite ack_before_results, nth_error_app2 by lia.
    now rewrite Nat.sub_diag.
  Qed.
End Transaction.
