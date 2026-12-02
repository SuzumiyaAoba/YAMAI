From Stdlib Require Import Arith.PeanoNat Lists.List Bool.Bool.
From YAMAI Require Import Views.
Import ListNotations.

(** §6.4。字句と Schema を検査した join の選択値。ID の等値を自然数の等値で表す。 *)
Record selection := Selection { version : nat; profile : nat; revision : nat; hash : nat }.
Definition same_selection x y :=
  (version x =? version y) && (profile x =? profile y) &&
  (revision x =? revision y) && (hash x =? hash y).
Lemma selection_eq x y : same_selection x y = true <-> x = y.
Proof.
  destruct x, y. unfold same_selection; cbn.
  repeat rewrite andb_true_iff. repeat rewrite Nat.eqb_eq. intuition congruence.
Qed.

Record advertisement := Advertisement {
  versions : list nat; profiles : list nat; combinations : list selection;
  required : list nat; optional : list nat
}.
Definition includes (xs : list nat) x := existsb (Nat.eqb x) xs.
Lemma includes_spec xs x : includes xs x = true <-> In x xs.
Proof.
  unfold includes. rewrite existsb_exists. split.
  - intros [y [Hy He]]. apply Nat.eqb_eq in He. now subst.
  - intro H. exists x. split; [exact H|apply Nat.eqb_refl].
Qed.

Inductive participation :=
| NewPlay (requested : option seat)
| NewSpectator (started : bool)
| NewReplay (v : view)
| ResumePlay (original : seat).
Record join := Join {
  choice : selection; participation_of : participation; client_required : list nat; client_optional : list nat
}.
Inductive refusal := InvalidMessage | UnsupportedVersion | UnsupportedProfile | ProfileMismatch
                   | UnsupportedView | UnsupportedCapability | UnsupportedLimit | ResourceLimit | ResumeUnavailable.
Inductive reply := Welcome (m : mode) | Refused (reason : refusal).

Section Handshake.
  Variable ad : advertisement.
  Variables resume_cap snapshot_cap : nat.
  Variable free : seat -> bool.
  (* サービスが提供する view、受信上限、target または resume の資格・履歴の検査結果。 *)
  Variables offers_view limit_ok target_ok : join -> bool.

  Definition mode_allows j c :=
    match participation_of j with
    | NewPlay _ | ResumePlay _ => true
    | _ => negb (c =? resume_cap)
    end.
  Definition enabled j c :=
    includes (required ad ++ optional ad) c &&
    includes (client_required j ++ client_optional j) c && mode_allows j c.
  Definition caps_ok j :=
    forallb (enabled j) (required ad ++ client_required j) &&
    match participation_of j with
    | NewSpectator true => enabled j snapshot_cap
    | _ => true
    end.
  Definition assign j :=
    match participation_of j with
    | NewPlay requested => match allocate free requested with
                           | Some s => Welcome (Play s) | None => Refused ResourceLimit end
    | NewSpectator _ => if target_ok j then Welcome Spectate else Refused ResumeUnavailable
    | NewReplay v => if target_ok j then Welcome (Replay v) else Refused ResumeUnavailable
    | ResumePlay s => if enabled j resume_cap && target_ok j then Welcome (Play s) else Refused ResumeUnavailable
    end.
  Definition negotiate structured j :=
    if negb structured then Refused InvalidMessage
    else if negb (includes (versions ad) (version (choice j))) then Refused UnsupportedVersion
    else if negb (includes (profiles ad) (profile (choice j))) then Refused UnsupportedProfile
    else if negb (existsb (same_selection (choice j)) (combinations ad)) then Refused ProfileMismatch
    else if negb (offers_view j) then Refused UnsupportedView
    else if negb (caps_ok j) then Refused UnsupportedCapability
    else if negb (limit_ok j) then Refused UnsupportedLimit
    else assign j.

  Lemma welcome_checks structured j m :
    negotiate structured j = Welcome m ->
    structured = true /\ In (version (choice j)) (versions ad) /\ In (profile (choice j)) (profiles ad) /\
    In (choice j) (combinations ad) /\ offers_view j = true /\ caps_ok j = true /\
    limit_ok j = true /\ assign j = Welcome m.
  Proof.
    unfold negotiate. destruct structured; [|discriminate].
    destruct (includes (versions ad) _) eqn:Hv; [|discriminate].
    destruct (includes (profiles ad) _) eqn:Hp; [|discriminate].
    destruct (existsb _ _) eqn:Hc; [|discriminate].
    destruct (offers_view j), (caps_ok j), (limit_ok j); try discriminate.
    apply includes_spec in Hv, Hp. apply existsb_exists in Hc.
    destruct Hc as [c [Hin He]]. apply selection_eq in He. subst c. auto 8.
  Qed.

  (** resume member 自体は required capability ではない。共通の先行検査が
      成功した場合だけ再開条件を評価し、新規 play へは移行しない。 *)
  Lemma resume_after_capabilities j s :
    participation_of j = ResumePlay s ->
    includes (versions ad) (version (choice j)) = true ->
    includes (profiles ad) (profile (choice j)) = true ->
    existsb (same_selection (choice j)) (combinations ad) = true ->
    offers_view j = true ->
    negotiate true j =
      if forallb (enabled j) (required ad ++ client_required j) then
        if limit_ok j then
          if enabled j resume_cap && target_ok j then Welcome (Play s) else Refused ResumeUnavailable
        else Refused UnsupportedLimit
      else Refused UnsupportedCapability.
  Proof.
    intros Hmode Hv Hp Hchoice Hview. unfold negotiate, assign, caps_ok.
    rewrite Hv, Hp, Hchoice, Hview, Hmode, andb_true_r.
    destruct (forallb (enabled j) (required ad ++ client_required j)), (limit_ok j); reflexivity.
  Qed.

  Theorem welcome_capabilities structured j m :
    negotiate structured j = Welcome m ->
    (forall c, In c (required ad) \/ In c (client_required j) -> enabled j c = true) /\
    (forall c, enabled j c = true ->
       In c (required ad ++ optional ad) /\ In c (client_required j ++ client_optional j) /\ mode_allows j c = true) /\
    (participation_of j = NewSpectator true -> enabled j snapshot_cap = true).
  Proof.
    intro H. destruct (welcome_checks _ _ _ H) as (_ & _ & _ & _ & _ & Hcaps & _).
    unfold caps_ok in Hcaps. apply andb_true_iff in Hcaps as [Hreq Hmode].
    rewrite forallb_forall in Hreq. split; [intros c Hc; apply Hreq, in_or_app, Hc|]. split.
    - intros c. unfold enabled. repeat rewrite andb_true_iff. repeat rewrite includes_spec. tauto.
    - intro Hstarted. now rewrite Hstarted in Hmode.
  Qed.
End Handshake.
