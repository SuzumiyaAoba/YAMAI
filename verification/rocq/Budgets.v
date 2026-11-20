From Stdlib Require Import Lists.List Strings.String NArith Bool.Bool Lia.
From YAMAI Require Import Sessions FixtureJson.
Import ListNotations.
Open Scope N_scope.

(** §15.1。二進表現のカウンターで wire の安全な整数の全範囲を扱う。
    各カウンターの意味は Sessions.commit の対応する項目と同じ。 *)
Record amounts := Amounts { controls : N; control_bytes : N; ledger_bytes : N; replay_bytes : N }.
Definition amount a k :=
  match k with Controls => controls a | ControlBytes => control_bytes a
             | LedgerBytes => ledger_bytes a | ReplayBytes => replay_bytes a end.
Definition zero := Amounts 0 0 0 0.
Definition defaults := Amounts 100000 67108864 67108864 268435456.
Definition safe_max := 9007199254740991.
Definition wire_amount (v : json) :=
  let* n := number v in if n <=? safe_max then Some n else None.
Definition wire_limit v := let* n := wire_amount v in if n =? 0 then None else Some n.
Record fields := Fields { input_controls : json; input_bytes : json; output_bytes : json; replay : json }.
Definition read_fields (read : json -> option N) f :=
  let* n := read (input_controls f) in let* b := read (input_bytes f) in
  let* l := read (output_bytes f) in let* r := read (replay f) in Some (Amounts n b l r).
Definition limits_from := read_fields wire_limit.
Definition plus a b := Amounts (controls a + controls b) (control_bytes a + control_bytes b)
                               (ledger_bytes a + ledger_bytes b) (replay_bytes a + replay_bytes b).
Definition within cap proposed := forallb (fun k => amount proposed k <=? amount cap k) meters.

Lemma within_spec cap proposed :
  within cap proposed = true <-> forall k, amount proposed k <= amount cap k.
Proof.
  unfold within. rewrite forallb_forall. split.
  - intros H k. apply N.leb_le, H. destruct k; cbn; auto.
  - intros H k _. apply N.leb_le, H.
Qed.

Theorem same_admission_as_session cap proposed :
  within cap proposed = fits (fun k => N.to_nat (amount cap k))
                             (fun k => N.to_nat (amount proposed k)).
Proof.
  apply eq_true_iff_eq. rewrite within_spec, fits_spec.
  split; intros H k; specialize (H k); lia.
Qed.

Inductive budget := Open (used : amounts) | Closed (last : amounts).
Definition charge cap s delta :=
  match s with
  | Closed _ => s
  | Open used => let next := plus used delta in if within cap next then Open next else Closed used
  end.

(** 不正な加算量は None を返し、元の状態を保持する。閉鎖後の要求には、
    不正な値が含まれていても、同じ終端状態を返す。 *)
Definition checked_charge cap s f : option budget :=
  match s with
  | Closed _ => Some s
  | Open _ => option_map (charge cap s) (read_fields wire_amount f)
  end.

Example checked_boundaries :
  let z := Number 0 in let cap := Amounts 2 10 10 10 in
  limits_from (Fields (Number 2) z (Number 10) (Number 10)) = None /\
  checked_charge cap (Open zero) (Fields z z (Number (safe_max + 1)) z) = None /\
  checked_charge cap (Open zero) (Fields (Number 2) (Number 10) (Number 10) (Number 10)) =
    Some (Open cap) /\
  checked_charge cap (Open cap) (Fields z (Number 1) z z) = Some (Closed cap) /\
  checked_charge cap (Closed cap) (Fields Scalar z z z) = Some (Closed cap).
Proof. vm_compute. auto. Qed.

Theorem overflow_is_atomic cap used delta k :
  amount cap k < amount (plus used delta) k -> charge cap (Open used) delta = Closed used.
Proof.
  intro Hexcess. unfold charge. destruct (within cap (plus used delta)) eqn:H; [|reflexivity].
  pose proof (proj1 (within_spec _ _) H k). lia.
Qed.

Theorem exact_limits cap used delta : plus used delta = cap -> charge cap (Open used) delta = Open cap.
Proof.
  intro H. unfold charge. rewrite H. assert (within cap cap = true)
    by (apply within_spec; intro k; apply N.le_refl). now rewrite H0.
Qed.

Example invalid_amounts :
  map wire_amount [Scalar; Text "1"%string; Number (safe_max + 1)] = [None; None; None] /\
  wire_limit (Number 0) = None /\ wire_amount (Number 0) = Some 0 /\
  wire_limit (Number safe_max) = Some safe_max.
Proof. vm_compute. auto. Qed.

Definition run_charges cap := fold_left (charge cap).
Example duplicate_controls :
  run_charges (Amounts 2 1000 1000 1000) (repeat (Amounts 1 100 0 0) 3) (Open zero)
  = Closed (Amounts 2 200 0 0).
Proof. reflexivity. Qed.
Example late_attempts :
  run_charges (Amounts 128 100000 100000 100000) (repeat (Amounts 1 160 180 0) 129) (Open zero)
  = Closed (Amounts 128 20480 23040 0).
Proof. vm_compute. reflexivity. Qed.
Example replay_cost :
  run_charges (Amounts 10 1000 1000 300) (Amounts 0 0 100 0 :: repeat (Amounts 1 10 0 100) 4)
              (Open zero) = Closed (Amounts 3 30 100 300).
Proof. reflexivity. Qed.
Example recovery_accounting :
  run_charges (Amounts 3 1000 300 400)
    [Amounts 1 50 100 0; Amounts 1 50 100 0; Amounts 1 50 0 100; Amounts 1 50 0 0] (Open zero)
    = Closed (Amounts 3 150 200 100) /\
  charge defaults (Open zero) (Amounts 0 0 100 0) = Open (Amounts 0 0 100 0).
Proof. split; reflexivity. Qed.
Theorem closed_absorbing cap used deltas : run_charges cap deltas (Closed used) = Closed used.
Proof. induction deltas; [reflexivity|exact IHdeltas]. Qed.
