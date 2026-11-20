From Stdlib Require Import Lists.List Bool.Bool Arith.PeanoNat NArith Lia.
From YAMAI Require Import Requests.
Import ListNotations.

(** §8.1, §8.4。他家を原因 seat からの距離 1, 2, 3 で識別する。
    判定には候補の列挙順や入力の到着順を渡さない。 *)
Inductive member := Near | Across | Far.
Definition members := [Near; Across; Far].
Definition distance s := match s with Near => 1 | Across => 2 | Far => 3 end.
Definition same_member x y := distance x =? distance y.
Record three (A : Type) := Three { near : A; across : A; far : A }.
Arguments Three {A}.
Definition slot {A} (xs : three A) s :=
  match xs, s with Three n _ _, Near => n | Three _ a _, Across => a | Three _ _ f, Far => f end.
Definition tabulate {A} (f : member -> A) := Three (f Near) (f Across) (f Far).

Inductive reaction := Pass | Chi | Pon | Daiminkan | Ron.
Inductive ron_policy := Multiple | HeadBump | DoubleOnly.
Definition rank a := match a with Pass => 0 | Chi => 1 | Pon | Daiminkan => 2 | Ron => 3 end.
Inductive result := Continue | Call (actor : member) (a : reaction)
                  | Wins (actors : list member) | Sanchaho | Penalty (offender : member).

Definition resolve policy (choices : three reaction) :=
  let of_rank n := fun s => rank (slot choices s) =? n in
  match filter (of_rank 3) members with
  | first :: rest =>
      match policy with
      | HeadBump => Wins [first]
      | DoubleOnly => if length rest =? 2 then Sanchaho else Wins (first :: rest)
      | Multiple => Wins (first :: rest)
      end
  | [] => match find (of_rank 2) members with
          | Some s => Call s (slot choices s)
          | None => match find (of_rank 1) members with
                    | Some s => Call s (slot choices s)
                    | None => Continue
                    end
          end
  end.

Definition adopted r s :=
  match r with
  | Wins actors => existsb (same_member s) actors
  | Call actor _ => same_member s actor
  | _ => false
  end.

(* §8.4 の優先関係から、各席が採用されるべきかを独立に定義する。 *)
Definition entitled policy (actions : three reaction) s :=
  let value i := rank (slot actions i) in
  let all_ron := forallb (fun i => value i =? 3) members in
  let tied_wins := match policy with HeadBump => false | _ => value s =? 3 end in
  (0 <? value s) &&
  (match policy with DoubleOnly => negb all_ron | _ => true end) &&
  forallb (fun i => (value i <? value s) ||
          ((value i =? value s) && (tied_wins || (distance s <=? distance i)))) members.

Theorem priority_agreement p a s : adopted (resolve p a) s = entitled p a s.
Proof. destruct a as [n a f]. destruct p, n, a, f, s; reflexivity. Qed.

Theorem triple_ron_only p a :
  resolve p a = Sanchaho <-> p = DoubleOnly /\ forall s, slot a s = Ron.
Proof.
  split.
  - destruct a as [n a f]. destruct p, n, a, f; try discriminate.
    intros _. split; [reflexivity|]. now intros [].
  - intros [-> H]. destruct a as [n a f].
    specialize (H Near) as Hn. specialize (H Across) as Ha. specialize (H Far) as Hf.
    cbn in Hn, Ha, Hf. subst. reflexivity.
Qed.

Record request := Request { window : clock; pass_id : nat; candidates : nat -> option reaction }.
Definition reaction_offer r := Offer (window r) (pass_id r) Pass (candidates r).
Inductive operation := Poll | Submit (actor : member) (id : nat).
Definition member_input external s op :=
  match op with
  | Poll => Timer
  | Submit actor id => if external s && same_member s actor then Action id else Timer
  end.

Definition selected_all {A} (xs : three (option A)) :=
  match xs with
  | Three (Some n) (Some a) (Some f) => Some (Three n a f)
  | _ => None
  end.
Lemma selected_all_iff {A} (xs : three (option A)) picked :
  selected_all xs = Some picked <-> forall s, slot xs s = Some (slot picked s).
Proof.
  destruct xs as [[n|] [a|] [f|]], picked as [n' a' f']; split; try discriminate.
  all: try (intros H; specialize (H Near); discriminate).
  all: try (intros H; specialize (H Across); discriminate).
  all: try (intros H; specialize (H Far); discriminate).
  - intro H. inversion H; subst. now intros [].
  - intro H. pose proof (H Near) as Hn. pose proof (H Across) as Ha. pose proof (H Far) as Hf.
    cbn in Hn, Ha, Hf |- *. congruence.
Qed.

Record settlement := Settlement { frozen : three (selection reaction); effect : result }.
Inductive ack := Accepted | Passed | Superseded | Defaulted | Stale.
Definition terminal_ack tx s :=
  let fixed := slot (frozen tx) s in
  match effect tx, origin fixed, move fixed with
  | Penalty _, _, _ | _, Cancelled, _ => Stale
  | _, Automatic, _ => Defaulted
  | _, User, Pass => Passed
  | r, User, _ => if adopted r s then Accepted else Superseded
  end.

Inductive phase := Gathering (pending : three (option (selection reaction)))
                 | Finished (tx : settlement).
Definition opened := Gathering (Three None None None).

Section Group.
  Variable requests : member -> request.
  Variable invalid : policy.
  Variable ron : ron_policy.

  Definition ingress pending external us op s :=
    register invalid (reaction_offer (requests s)) us (slot pending s) (member_input external s op).

  Definition cancel_choice us s (current : option (selection reaction)) :=
    match current with
    | Some fixed => fixed
    | None => let q := reaction_offer (requests s) in
              fix_choice q (default_id q) (default_move q) Cancelled
                (Nat.min (milliseconds us) (deadline (timing q)))
    end.

  (* 全 3 席の個別期限を同じ時刻で処理し、取消しまたは全員固定で一度だけ commit。 *)
  Definition decide pending external us op : phase * option settlement :=
    let update := ingress pending external us op in
    let picks := tabulate (fun s => fst (update s)) in
    let cancelled := find (fun s => match snd (update s) with Cancel => true | _ => false end) members in
    let tx := match cancelled with
              | Some offender => Some (Settlement
                  (tabulate (fun s => cancel_choice us s (slot picks s))) (Penalty offender))
              | None => match selected_all picks with
                        | Some all => Some (Settlement all (resolve ron (tabulate (fun s => move (slot all s)))))
                        | None => None
                        end
              end in
    match tx with Some committed => (Finished committed, Some committed)
                | None => (Gathering picks, None) end.

  Definition step p external us op :=
    match p with Finished _ => (p, None) | Gathering pending => decide pending external us op end.

  Theorem normal_commit_requires_all pending external us op tx :
    snd (decide pending external us op) = Some tx ->
    (forall offender, effect tx <> Penalty offender) ->
    (forall s, fst (ingress pending external us op s) = Some (slot (frozen tx) s)) /\
    effect tx = resolve ron (tabulate (fun s => move (slot (frozen tx) s))).
  Proof.
    unfold decide. destruct (find _ members) as [offender|].
    - intros H Hnormal. inversion H; subst. exfalso. now apply (Hnormal offender).
    - destruct (selected_all _) as [all|] eqn:Hready; [|discriminate].
      intros H _. inversion H; subst. split; [|reflexivity].
      intro s. pose proof (proj1 (selected_all_iff _ _) Hready s) as Hslot.
      destruct s; exact Hslot.
  Qed.

  Definition legal_pending (pending : three (option (selection reaction))) :=
    forall s x, slot pending s = Some x -> sound_choice (reaction_offer (requests s)) x.

  Definition legal_phase p :=
    match p with
    | Gathering pending => legal_pending pending
    | Finished tx => forall s, sound_choice (reaction_offer (requests s)) (slot (frozen tx) s)
    end.

  Lemma slot_tabulate {A} (f : member -> A) s : slot (tabulate f) s = f s.
  Proof. destruct s; reflexivity. Qed.

  Lemma step_legal p external us op :
    legal_phase p -> legal_phase (fst (step p external us op)).
  Proof.
    destruct p as [pending|tx]; [|auto]. intro Hp.
    set (update := ingress pending external us op).
    set (picks := tabulate (fun s => fst (update s))).
    assert (Hlegal : legal_pending picks).
    { intros s x. unfold picks. rewrite slot_tabulate.
      apply register_sound, Hp. }
    unfold step, decide. fold update picks.
    destruct (find _ members) as [offender|].
    - intro s. cbn [fst frozen]. rewrite slot_tabulate. unfold cancel_choice.
      destruct (slot picks s) as [x|] eqn:Hx.
      + exact (Hlegal _ _ Hx).
      + apply (default_sound _ _ (Nat.le_min_r _ _)).
    - destruct (selected_all picks) as [all|] eqn:Ha; [|exact Hlegal].
      intro s. apply Hlegal. exact (proj1 (selected_all_iff _ _) Ha s).
  Qed.

  Inductive reachable : phase -> Prop :=
  | Issued : reachable opened
  | Handle p external us op : reachable p -> reachable (fst (step p external us op)).

  Theorem reachable_choices p : reachable p -> legal_phase p.
  Proof.
    induction 1; [intros [] x; discriminate|now apply step_legal].
  Qed.

  Lemma emits_once p external us op tx :
    snd (step p external us op) = Some tx -> fst (step p external us op) = Finished tx.
  Proof.
    destruct p as [pending|finished]; [|discriminate]. unfold step, decide.
    destruct (find _ members); [|destruct (selected_all _)]; cbn [fst snd]; congruence.
  Qed.

  Definition group_deadline_ok common :=
    forall s, deadline (window (requests s)) <= common.

  Theorem deadline_progress pending external common us :
    group_deadline_ok common -> (N.of_nat common * 1000 <= us)%N ->
    exists tx, step (Gathering pending) external us Poll = (Finished tx, Some tx) /\
      forall s, Some (slot (frozen tx) s) = expire (reaction_offer (requests s)) us (slot pending s).
  Proof.
    intros Hall Htime.
    assert (Hfixed : forall s, exists x, expire (reaction_offer (requests s)) us (slot pending s) = Some x).
    { intro s. unfold expire. destruct (slot pending s); [eauto|].
      specialize (Hall s).
      assert (Hdue : (deadline_us (timing (reaction_offer (requests s))) <= us)%N).
      { unfold deadline_us. cbn [reaction_offer timing]. lia. }
      rewrite (proj2 (N.leb_le _ _) Hdue). eauto. }
    destruct (Hfixed Near) as [n Hn]. destruct (Hfixed Across) as [a Ha]. destruct (Hfixed Far) as [f Hf].
    unfold step, decide, ingress, member_input, register. cbn [members find tabulate fst snd].
    unfold tabulate. rewrite Hn, Ha, Hf. eexists. split; [reflexivity|].
    intros []; cbn [frozen slot]; congruence.
  Qed.

  Record tick := Tick { online_input : member -> bool; time_us : N; command : operation }.
  Fixpoint commits p (trace : list tick) :=
    match trace with
    | [] => []
    | t :: tail => let '(next, tx) := step p (online_input t) (time_us t) (command t) in
                   match tx with Some x => x :: commits next tail | None => commits next tail end
    end.

  Lemma finished_quiet tx trace : commits (Finished tx) trace = [].
  Proof. induction trace; assumption || reflexivity. Qed.

  Theorem at_most_one_commit p trace : length (commits p trace) <= 1.
  Proof.
    revert p. induction trace as [|t tail IH]; intro p; [cbn; lia|].
    cbn [commits]. destruct (step p (online_input t) (time_us t) (command t)) as [next [tx|]] eqn:Hs.
    - pose proof (emits_once p (online_input t) (time_us t) (command t) tx) as H.
      rewrite Hs in H. specialize (H eq_refl). cbn in H. subst next. rewrite finished_quiet. cbn. lia.
    - apply IH.
  Qed.
End Group.
