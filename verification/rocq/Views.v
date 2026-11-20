From Stdlib Require Import Lists.List Bool.Bool.
Import ListNotations.

(** §6.2, §11, §13.3。同じ可視情報を持つ二つの完全局面を投影して比較する。 *)
Inductive seat := Seat0 | Seat1 | Seat2 | Seat3.
Definition seats := [Seat0; Seat1; Seat2; Seat3].
Definition seat_eq (s t : seat) : {s = t} + {s <> t}.
Proof. decide equality. Defined.
Inductive view := Public | SeatView (s : seat) | Full.
Inductive mode := Play (s : seat) | Spectate | Replay (v : view).
Definition tile_view m :=
  match m with Play s => SeatView s | Spectate => Public | Replay v => v end.
Definition reveals v s :=
  match v with Public => false | Full => true | SeatView t => if seat_eq s t then true else false end.

(* 明示 seat の失敗時は他席へ移さない。未指定なら空いている最小 seat を返す。 *)
Definition allocate (free : seat -> bool) (requested : option seat) :=
  match requested with Some s => if free s then Some s else None | None => find free seats end.
Theorem allocate_first_free free s :
  allocate free None = Some s ->
  exists before after, seats = before ++ s :: after /\ Forall (fun t => free t = false) before /\ free s = true.
Proof.
  unfold allocate. generalize seats as order. intro order.
  induction order as [|t rest IH]; cbn; [discriminate|]. destruct (free t) eqn:Ht.
  - intro H. inversion H; subst. exists [], rest. auto.
  - intro H. destruct (IH H) as (before & after & -> & Hbefore & Hs).
    exists (t :: before), after. repeat split; auto.
Qed.

Section Projection.
  Context {Tile PublicData PrivateData : Type}.
  Definition hands := seat -> list Tile.
  Inductive hand_view := Count (n : nat) | Tiles (tiles : list Tile).
  Definition project_hands v (h : hands) :=
    map (fun s => if reveals v s then Tiles (h s) else Count (length (h s))) seats.

  Inductive event := Deal (h : hands) | Draw (s : seat) (tile : Tile) | Shared (body : PublicData).
  Inductive event_view := DealView (h : list hand_view) | DrawView (s : seat) (tile : option Tile)
                        | SharedView (body : PublicData).
  Definition project_event v e :=
    match e with
    | Deal h => DealView (project_hands v h)
    | Draw s t => DrawView s (if reveals v s then Some t else None)
    | Shared b => SharedView b
    end.

  (* PrivateData は self_state と pending_requests。座席 replay でも送らない。 *)
  Record snapshot := Snapshot {
    public_state : PublicData; concealed : hands; last_event : option event; private_state : seat -> PrivateData
  }.
  Record snapshot_view := SnapshotView {
    shared : PublicData; shown_hands : list hand_view; shown_last : option event_view;
    own_request_state : option PrivateData
  }.
  Definition project m snap :=
    let v := tile_view m in
    SnapshotView (public_state snap) (project_hands v (concealed snap))
      (option_map (project_event v) (last_event snap))
      (match m with Play s => Some (private_state snap s) | _ => None end).

  Definition hands_agree v (h g : hands) :=
    forall s, length (h s) = length (g s) /\ (reveals v s = true -> h s = g s).
  Inductive events_agree v : option event -> option event -> Prop :=
  | SameAbsent : events_agree v None None
  | SameShared b : events_agree v (Some (Shared b)) (Some (Shared b))
  | SameDraw s t u : (reveals v s = true -> t = u) -> events_agree v (Some (Draw s t)) (Some (Draw s u))
  | SameDeal h g : hands_agree v h g -> events_agree v (Some (Deal h)) (Some (Deal g)).

  Lemma hands_noninterference v h g : hands_agree v h g -> project_hands v h = project_hands v g.
  Proof.
    intro H. unfold project_hands. apply map_ext. intro s. destruct (H s) as [Hn Ht].
    destruct (reveals v s); f_equal; auto.
  Qed.

  Lemma last_event_noninterference v e f :
    events_agree v e f -> option_map (project_event v) e = option_map (project_event v) f.
  Proof.
    destruct 1; try reflexivity; cbn [option_map project_event].
    - destruct (reveals v s); [now rewrite H|reflexivity].
    - now rewrite (hands_noninterference _ _ _ H).
  Qed.

  Theorem snapshot_noninterference m left right :
    public_state left = public_state right ->
    hands_agree (tile_view m) (concealed left) (concealed right) ->
    events_agree (tile_view m) (last_event left) (last_event right) ->
    (forall s, m = Play s -> private_state left s = private_state right s) ->
    project m left = project m right.
  Proof.
    intros Hpub Hhands Hlast Hprivate. unfold project.
    rewrite Hpub, (hands_noninterference _ _ _ Hhands), (last_event_noninterference _ _ _ Hlast).
    destruct m; [now rewrite (Hprivate _ eq_refl)|reflexivity|reflexivity].
  Qed.

  Theorem observer_has_no_private_state m snap :
    (forall s, m <> Play s) -> own_request_state (project m snap) = None.
  Proof. destruct m as [s| |v]; try reflexivity. intro H. exfalso. now apply (H s). Qed.
End Projection.
