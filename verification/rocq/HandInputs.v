From Stdlib Require Import List Bool Ascii String PeanoNat NArith.
From YAMAI Require Import FixtureJson HandScoring.
Import ListNotations.
Local Open Scope string_scope.

(** 面子と待ちの枚数には赤五を通常の五と一緒に数える。赤ドラの計算には赤の印を残す。 *)
Record tile := Tile { kind : nat; red : bool }.
Definition suit (s : ascii) : option nat :=
  if Ascii.eqb s "m"%char then Some 0 else if Ascii.eqb s "p"%char then Some 9
  else if Ascii.eqb s "s"%char then Some 18 else None.
Definition tile_from s :=
  match s with
  | "E" => Some (Tile 27 false) | "S" => Some (Tile 28 false)
  | "W" => Some (Tile 29 false) | "N" => Some (Tile 30 false)
  | "P" => Some (Tile 31 false) | "F" => Some (Tile 32 false) | "C" => Some (Tile 33 false)
  | String rank (String color suffix) =>
      let* base := suit color in
      let n := nat_of_ascii rank - nat_of_ascii "0"%char in
      if (1 <=? n)%nat && (n <=? 9)%nat then
        if String.eqb suffix "" then Some (Tile (base + n - 1) false)
        else if Nat.eqb n 5 && String.eqb suffix "r" then Some (Tile (base + 4) true) else None
      else None
  | _ => None
  end.
Definition read_tile j := let* s := text j in tile_from s.
Definition read_tiles key obj := let* xs := items key obj in traverse read_tile xs.
Definition histogram (tiles : list tile) := fold_right (fun t => adjust S (kind t)) (repeat 0 34) tiles.

Inductive group_kind := Run | SetOfThree | SetOfFour.
Record group := Group { group_type : group_kind; base : nat; source : option nat }.
Definition opened m := match source m with Some _ => true | None => false end.
Definition as_group m := match m with
  | Triplet n => Group SetOfThree n None | Sequence n => Group Run n None end.
Definition members m := match group_type m with
  | Run => [base m; S (base m); S (S (base m))]
  | SetOfThree => repeat (base m) 3 | SetOfFour => repeat (base m) 4 end.

Definition read_meld actor j :=
  let* name := word "kind" j in let* tiles := read_tiles "tiles" j in
  let* open_flag := setting "open" j in
  let* k := match name with "chi" => Some Run | "pon" => Some SetOfThree
    | "ankan" | "kakan" | "daiminkan" => Some SetOfFour | _ => None end in
  let from := natural "source" j in
  let valid_source := match from with
    | None => match field "source" j with Some _ => false | None => String.eqb name "ankan" end
    | Some seat => open_flag && negb (String.eqb name "ankan") && (seat <? 4)%nat &&
                   match actor with None => true | Some a => negb (Nat.eqb seat a) &&
                     (negb (String.eqb name "chi") || Nat.eqb seat ((a + 3) mod 4)) end end in
  let b := fold_right Nat.min 34 (map kind tiles) in let m := Group k b from in
  if Bool.eqb open_flag (opened m) && valid_source &&
     (match k with Run => (b <? 27)%nat && (b mod 9 <=? 6)%nat | _ => true end) &&
     Nat.eqb (List.length tiles) (List.length (members m)) &&
     forallb (fun n => Nat.eqb (count_occ Nat.eq_dec (map kind tiles) n)
                               (count_occ Nat.eq_dec (members m) n)) (members m)
  then Some (m, tiles) else None.

Record hand := Hand { concealed : list tile; fixed : list group; physical : list tile }.
Definition read_hand actor j :=
  let* c := read_tiles "concealed_tiles" j in let* ms := items "melds" j in
  let* parts := traverse (read_meld actor) ms in
  if (List.length ms <=? 4)%nat && Nat.eqb (List.length c + 3 * List.length ms) 13
  then Some (Hand c (map fst parts) (c ++ flat_map snd parts)%list) else None.

Definition hand_waits h :=
  waits (List.length (fixed h)) (histogram (concealed h)) (histogram (physical h)).

Example red_five_kind : tile_from "5mr" = Some (Tile 4 true) /\ tile_from "4mr" = None.
Proof. split; reflexivity. Qed.
