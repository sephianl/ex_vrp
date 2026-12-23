module

public import Elixir.ExVrp.VehicleTypeRulesLawsTest
public import Erlang.program

@[expose] public section

namespace Elixir.ExVrp.VehicleTypeRulesLawsTest

open Lynx

/-- A boolean as the atom Erlang returns for it. -/
def bool (b : Bool) : Term := if b then .atom "true" else .atom "false"

@[simp] theorem bool_true : bool true = .atom "true" := rfl
@[simp] theorem bool_false : bool false = .atom "false" := rfl

theorem eq_atom_ne {t : Term} {name : String} (h : t ≠ .atom name) :
    Erlang.erlang.«==/2» t (.atom name) = .ok (.atom "false") := by
  simp [Erlang.erlang.«==/2», h, Term.equal_eq_decide]

/-- The law's `limit?/1` is the code's `positive_or_infinity?/1`. -/
theorem positive_or_infinity_eq (t : Term) :
    Elixir.ExVrp.VehicleTypeCheck.«positive_or_infinity?/1» t = «limit?/1» t := by
  by_cases h : t = .atom "infinity"
  · subst h
    rfl
  · unfold Elixir.ExVrp.VehicleTypeCheck.«positive_or_infinity?/1»
    split
    · exact absurd rfl h
    · simp [«limit?/1», eq_atom_ne h]

/-- Every term is a limit or not: `limit?/1` returns a boolean. -/
theorem limit_bool (t : Term) : ∃ b : Bool, «limit?/1» t = .ok (bool b) := by
  by_cases h : t = .atom "infinity"
  · exact ⟨true, by subst h; rfl⟩
  · cases t <;> simp [«limit?/1», eq_atom_ne h, Erlang.erlang.«is_integer/1», Erlang.erlang.«>/2»] <;>
      first
      | exact ⟨false, rfl⟩
      | exact ⟨true, rfl⟩
      | exact (Classical.em _).symm
      | exact Classical.em _

/-- `>` and `=<` always return opposite booleans. -/
theorem gt_le_bool (a b : Term) :
    ∃ c : Bool, Erlang.erlang.«>/2» a b = .ok (bool c) ∧ Erlang.erlang.«=</2» a b = .ok (bool !c) := by
  cases h : Term.compare (Term.fuel a b) a b with
  | lt => exact ⟨false, by simp [Erlang.erlang.«>/2», Erlang.erlang.«=</2», h, bool]⟩
  | eq => exact ⟨false, by simp [Erlang.erlang.«>/2», Erlang.erlang.«=</2», h, bool]⟩
  | gt => exact ⟨true, by simp [Erlang.erlang.«>/2», Erlang.erlang.«=</2», h, bool]⟩

/-- Against a positive or infinite limit, the code's `exceeds?/2` is the law's `over?/2`. -/
theorem exceeds_eq_over (c l : Term) (valid : «limit?/1» l = .ok (.atom "true")) :
    Elixir.ExVrp.VehicleTypeCheck.«exceeds?/2» c l = «over?/2» c l := by
  by_cases h : l = .atom "infinity"
  · subst h
    rfl
  · cases l <;> simp [«limit?/1», eq_atom_ne h, Erlang.erlang.«is_integer/1»] at valid
    rename_i n
    simp [Elixir.ExVrp.VehicleTypeCheck.«exceeds?/2», «over?/2»,
      Erlang.erlang.«is_integer/1», valid]

/-- The law's `natural?/1` is the code's `non_negative_integer?/1`. -/
theorem non_negative_integer_eq (t : Term) :
    Elixir.ExVrp.VehicleTypeCheck.«non_negative_integer?/1» t = «natural?/1» t := rfl

/-- Every term is a natural or not: `natural?/1` returns a boolean. -/
theorem natural_bool (t : Term) : ∃ b : Bool, «natural?/1» t = .ok (bool b) := by
  cases t <;> simp [«natural?/1», Erlang.erlang.«is_integer/1»]
  omega

/-- The law's `horizon?/1` is the code's `non_negative_or_infinity?/1`. -/
theorem non_negative_or_infinity_eq (t : Term) :
    Elixir.ExVrp.VehicleTypeCheck.«non_negative_or_infinity?/1» t = «horizon?/1» t := by
  by_cases h : t = .atom "infinity"
  · subst h
    rfl
  · unfold Elixir.ExVrp.VehicleTypeCheck.«non_negative_or_infinity?/1»
    split
    · exact absurd rfl h
    · simp [«horizon?/1», eq_atom_ne h, non_negative_integer_eq]

/-- Every term is a horizon or not: `horizon?/1` returns a boolean. -/
theorem horizon_bool (t : Term) : ∃ b : Bool, «horizon?/1» t = .ok (bool b) := by
  by_cases h : t = .atom "infinity"
  · exact ⟨true, by subst h; rfl⟩
  · obtain ⟨b, hb⟩ := natural_bool t
    exact ⟨b, by simp [«horizon?/1», eq_atom_ne h, hb]⟩

/-- `over?/2` returns a boolean. -/
theorem over_bool (c l : Term) : ∃ b : Bool, «over?/2» c l = .ok (bool b) := by
  unfold «over?/2»
  split
  · exact ⟨false, rfl⟩
  · obtain ⟨b, gt, -⟩ := gt_le_bool c l
    exact ⟨b, gt⟩

/-- A limit is `:infinity` or a positive integer. -/
theorem limit_cases {t : Term} (valid : «limit?/1» t = .ok (.atom "true")) :
    t = .atom "infinity" ∨ ∃ n : Int, t = .integer n ∧ 0 < n := by
  by_cases h : t = .atom "infinity"
  · exact .inl h
  · right
    cases t <;> simp [«limit?/1», eq_atom_ne h, Erlang.erlang.«is_integer/1»] at valid
    exact ⟨_, rfl, valid⟩

/-- A natural is a non-negative integer. -/
theorem natural_cases {t : Term} (valid : «natural?/1» t = .ok (.atom "true")) :
    ∃ n : Int, t = .integer n ∧ 0 ≤ n := by
  cases t <;> simp [«natural?/1», Erlang.erlang.«is_integer/1»] at valid
  exact ⟨_, rfl, valid⟩

/-- The pairs `Enum.with_index/1` makes of a list, from offset `k`. -/
def indexed : List Term → Int → List Term
  | [], _ => []
  | x :: xs, k => .tuple #[x, .integer k] :: indexed xs (k + 1)

theorem with_index_list_eq (xs : List Term) (k : Int) :
    Elixir.Enum.«with_index_list/2» (Term.list xs) (.integer k) = .ok (Term.list (indexed xs k)) := by
  induction xs generalizing k with
  | nil => rfl
  | cons x xs ih => simp [Elixir.Enum.«with_index_list/2», ih, indexed]

/-- `add_invalid/4`'s filter keeps none of the pairs when the check holds for no vehicle type. -/
theorem filter_none (d : Nat) (f : Term) (xs : List Term) (k : Int)
    (valid : ∀ x ∈ xs, Lynx.Dispatcher.pure (Lynx.Dispatcher.ofTable Erlang.program.fun_table d) f #[x] =
      .ok (.atom "false")) :
    Elixir.Enum.«filter_list/2» (Lynx.Dispatcher.ofTable Erlang.program.fun_table (d + 1))
        (Term.list (indexed xs k))
        (.function false "Elixir.ExVrp.VehicleTypeCheck" "-add_invalid/4-fun-1-" 1 #[f]) =
      .ok .nil := by
  induction xs generalizing k with
  | nil => rfl
  | cons x xs ih =>
    have head := valid x (by simp)
    have rest := ih (k + 1) (fun y mem => valid y (by simp [mem]))
    simp [Elixir.Enum.«filter_list/2», indexed, Elixir.ExVrp.VehicleTypeCheck.«-add_invalid/4-fun-1-/2», head,
      Lynx.Term.isMember, rest]

/-- `add_invalid/4` leaves the errors alone when its check holds for no vehicle type. -/
theorem add_invalid_none (d : Nat) (errors f message : Term) (xs : List Term)
    (valid : ∀ x ∈ xs, Lynx.Dispatcher.pure (Lynx.Dispatcher.ofTable Erlang.program.fun_table d) f #[x] =
      .ok (.atom "false")) :
    Elixir.ExVrp.VehicleTypeCheck.«add_invalid/4» (Lynx.Dispatcher.ofTable Erlang.program.fun_table (d + 1))
        errors (Term.list xs) f message = .ok errors := by
  simp [Elixir.ExVrp.VehicleTypeCheck.«add_invalid/4», Elixir.Enum.«with_index/1», Elixir.Enum.«with_index/2»,
    with_index_list_eq, Elixir.Enum.«filter/2»,
    filter_none d f xs 0 valid, Elixir.Enum.«map/2», Elixir.Enum.«-map/2-lists^map/1-/2»,
    Elixir.ExVrp.VehicleTypeCheck.«prepend_message/3», Erlang.erlang.«is_function/2»]

/-- A list keeping every break rule is a list whose vehicle types each fail no check. -/
theorem keep_break_rules_list (vts : Term) (valid : «keep_break_rules?/1» vts = .ok (.atom "true")) :
    ∃ xs : List Term, vts = Term.list xs ∧ ∀ x ∈ xs,
      Elixir.ExVrp.Breaks.«non_positive_limit?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Breaks.«non_integer_duration?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Breaks.«non_natural_horizon?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Breaks.«mismatched_duration?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Breaks.«carry_overruns?/1» x = .ok (.atom "false") := by
  induction vts using «keep_break_rules?/1».induct with
  | case1 x rest ih =>
    unfold «keep_break_rules?/1» at valid
    cases h1 : Elixir.ExVrp.Breaks.«non_positive_limit?/1» x <;>
      cases h4 : Elixir.ExVrp.Breaks.«non_integer_duration?/1» x <;>
      cases h5 : Elixir.ExVrp.Breaks.«non_natural_horizon?/1» x <;>
      cases h2 : Elixir.ExVrp.Breaks.«mismatched_duration?/1» x <;>
      cases h3 : Elixir.ExVrp.Breaks.«carry_overruns?/1» x <;>
      simp [h1, h2, h3, h4, h5] at valid
    split at valid
    · obtain ⟨xs, rfl, each⟩ := ih valid
      refine ⟨x :: xs, rfl, ?_⟩
      intro y mem
      simp at mem
      rcases mem with rfl | mem
      · exact ⟨h1, h4, h5, h2, h3⟩
      · exact each y mem
    · simp at valid
  | case2 => exact ⟨[], rfl, by simp⟩
  | case3 other notCons notNil => simp_all [«keep_break_rules?/1»]

/-- A list keeping every rest rule is a list whose vehicle types each fail no check. -/
theorem keep_rest_rules_list (dispatch : Dispatcher) (vts : Term)
    (valid : «keep_rest_rules?/1» dispatch vts = .ok (.atom "true")) :
    ∃ xs : List Term, vts = Term.list xs ∧ ∀ x ∈ xs,
      Elixir.ExVrp.Rests.«not_a_duty_rule?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Rests.«non_positive_limit?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Rests.«non_integer_duration?/1» dispatch x = .ok (.atom "false") ∧
      Elixir.ExVrp.Rests.«half_configured?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Rests.«carry_overruns?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Rests.«invalid_reduced_rests?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.Rests.«invalid_extended_drives?/1» x = .ok (.atom "false") := by
  induction vts using «keep_rest_rules?/1».induct with
  | case1 x rest ih =>
    unfold «keep_rest_rules?/1» at valid
    cases h1 : Elixir.ExVrp.Rests.«not_a_duty_rule?/1» x <;>
      cases h2 : Elixir.ExVrp.Rests.«non_positive_limit?/1» x <;>
      cases h3 : Elixir.ExVrp.Rests.«non_integer_duration?/1» dispatch x <;>
      cases h4 : Elixir.ExVrp.Rests.«half_configured?/1» x <;>
      cases h5 : Elixir.ExVrp.Rests.«carry_overruns?/1» x <;>
      cases h6 : Elixir.ExVrp.Rests.«invalid_reduced_rests?/1» x <;>
      cases h7 : Elixir.ExVrp.Rests.«invalid_extended_drives?/1» x <;>
      simp [h1, h2, h3, h4, h5, h6, h7] at valid
    split at valid
    · obtain ⟨xs, rfl, each⟩ := ih valid
      refine ⟨x :: xs, rfl, ?_⟩
      intro y mem
      simp at mem
      rcases mem with rfl | mem
      · exact ⟨h1, h2, h3, h4, h5, h6, h7⟩
      · exact each y mem
    · simp at valid
  | case2 => exact ⟨[], rfl, by simp⟩
  | case3 other notCons notNil => simp_all [«keep_rest_rules?/1»]

/-- Whether a duty rule's durations are naturals does not depend on the call depth. -/
theorem non_integer_duration_depth (n m : Nat) (x : Term) :
    Elixir.ExVrp.Rests.«non_integer_duration?/1» (Lynx.Dispatcher.ofTable Erlang.program.fun_table n) x =
      Elixir.ExVrp.Rests.«non_integer_duration?/1» (Lynx.Dispatcher.ofTable Erlang.program.fun_table m) x := by
  unfold Elixir.ExVrp.Rests.«non_integer_duration?/1»
  split <;> simp [Elixir.Enum.«all?/2», Elixir.Enum.«predicate_list/3»]

/-- A list keeping every extended drive rule is a list whose vehicle types each fail no check. -/
theorem keep_extended_drive_rules_list (vts : Term)
    (valid : «keep_extended_drive_rules?/1» vts = .ok (.atom "true")) :
    ∃ xs : List Term, vts = Term.list xs ∧ ∀ x ∈ xs,
      Elixir.ExVrp.ExtendedDrive.«invalid?/1» x = .ok (.atom "false") ∧
      Elixir.ExVrp.ExtendedDrive.«starts_at_or_past_max_drive?/1» x = .ok (.atom "false") := by
  induction vts using «keep_extended_drive_rules?/1».induct with
  | case1 x rest ih =>
    unfold «keep_extended_drive_rules?/1» at valid
    cases h1 : Elixir.ExVrp.ExtendedDrive.«invalid?/1» x <;>
      cases h2 : Elixir.ExVrp.ExtendedDrive.«starts_at_or_past_max_drive?/1» x <;>
      simp [h1, h2] at valid
    split at valid
    · obtain ⟨xs, rfl, each⟩ := ih valid
      refine ⟨x :: xs, rfl, ?_⟩
      intro y mem
      simp at mem
      rcases mem with rfl | mem
      · exact ⟨h1, h2⟩
      · exact each y mem
    · simp at valid
  | case2 => exact ⟨[], rfl, by simp⟩
  | case3 other notCons notNil => simp_all [«keep_extended_drive_rules?/1»]

end Elixir.ExVrp.VehicleTypeRulesLawsTest
