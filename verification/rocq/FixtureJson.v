From Stdlib Require Import Lists.List Strings.String Bool.Bool ZArith.
Import ListNotations.

(** 公式ベクトルの JSON をビルド時に取り込む。非負のカウンターと、
    席間の得失点に使う負整数を区別する。 *)
Inductive json :=
| Scalar
| NullValue
| Flag (b : bool)
| Text (s : string)
| Number (n : N)
| Negative (magnitude : positive)
| Array (items : list json)
| Object (fields : list (string * json)).

Notation "'let*' x ':=' e 'in' body" :=
  (match e with Some x => body | None => None end)
  (at level 200, x pattern, e at level 100, body at level 200, right associativity).

Definition field key j :=
  match j with
  | Object fields => option_map snd (find (fun p => String.eqb (fst p) key) fields)
  | _ => None
  end.
Definition text j := match j with Text s => Some s | _ => None end.
Definition number j := match j with Number n => Some n | _ => None end.
Definition signed j :=
  match j with Number n => Some (Z.of_N n) | Negative p => Some (Z.neg p) | _ => None end.
Definition flag j := match j with Flag b => Some b | _ => None end.
Definition array j := match j with Array xs => Some xs | _ => None end.
Definition word key j := let* v := field key j in text v.
Definition natural key j := let* v := field key j in option_map N.to_nat (number v).
Definition items key j := let* v := field key j in array v.
Definition quantity key j := let* v := field key j in number v.
Definition setting key j := let* v := field key j in flag v.

Definition override_fields base overrides :=
  match base, overrides with
  | Object defaults, Object local => Some (Object (local ++ defaults)%list)
  | _, _ => None
  end.

Fixpoint traverse {A B} (f : A -> option B) (xs : list A) : option (list B) :=
  match xs with
  | [] => Some []
  | x :: tail => let* y := f x in let* ys := traverse f tail in Some (y :: ys)
  end.
