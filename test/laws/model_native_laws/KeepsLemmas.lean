module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- A `validate/1` step keeps the errors it is handed: it returns none only when handed none. -/
def Keeps (step : Term → Except Exception Term) : Prop :=
  ∀ errors result, step errors = .ok result → result = .nil → errors = .nil

/-- `Keeps` for a list of errors, which is all `validate/1` hands its checks: it threads them from
`[]`. The shipment and profile checks put their errors before the ones in hand with
`Enum.concat/2` and `Enum.reverse/2`, which take any other enumerable through `Enumerable`, so
`%{}` would come back as `[]`. -/
def KeepsList (step : Term → Except Exception Term) : Prop :=
  ∀ errors result, Erlang.erlang.«is_list/1» errors = .ok Term.true → step errors = .ok result →
    result = .nil → errors = .nil

/-- A `validate/1` step returns a list when handed one. -/
def Lists (step : Term → Except Exception Term) : Prop :=
  ∀ errors result, Erlang.erlang.«is_list/1» errors = .ok Term.true → step errors = .ok result →
    Erlang.erlang.«is_list/1» result = .ok Term.true

theorem append_keeps {left errors result : Term}
    (appended : Erlang.erlang.«++/2» left errors = .ok result) (empty : result = .nil) : errors = .nil := by
  subst empty
  exact (append_nil appended).2

theorem append_listed {left right result : Term} (appended : Erlang.erlang.«++/2» left right = .ok result)
    (listed : Erlang.erlang.«is_list/1» right = .ok Term.true) :
    Erlang.erlang.«is_list/1» result = .ok Term.true := by
  cases left with
  | nil =>
    simp [Erlang.erlang.«++/2»] at appended
    subst appended
    exact listed
  | cons head tail =>
    unfold Erlang.erlang.«++/2» at appended
    cases rest : Erlang.erlang.«++/2» tail right with
    | error => simp [rest] at appended
    | ok value =>
      simp [rest] at appended
      subst appended
      simp
  | _ => simp [Erlang.erlang.«++/2»] at appended

theorem reverse_listed :
    (list : Term) → {tail result : Term} → Erlang.lists.«reverse/2» list tail = .ok result →
      Erlang.erlang.«is_list/1» tail = .ok Term.true → Erlang.erlang.«is_list/1» result = .ok Term.true
  | .nil, _, _, reversed, listed => by
    rw [Erlang.lists.«reverse/2».eq_def] at reversed
    simp at reversed
    rw [← reversed]
    exact listed
  | .cons _ rest, _, _, reversed, _ => by
    rw [Erlang.lists.«reverse/2».eq_def] at reversed
    exact reverse_listed rest reversed (by simp)
  | .integer _, _, _, reversed, _ | .float _, _, _, reversed, _ | .atom _, _, _, reversed, _
  | .reference _, _, _, reversed, _ | .function .., _, _, reversed, _ | .pid _, _, _, reversed, _
  | .tuple _, _, _, reversed, _ | .map _, _, _, reversed, _ | .bitstring .., _, _, reversed, _ => by
    rw [Erlang.lists.«reverse/2».eq_def] at reversed
    simp at reversed

/-- `Enum.reverse/2` of two lists is `:lists.reverse/2`. -/
theorem enum_reverse_list {d : Dispatcher} {list tail result : Term}
    (list_listed : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (tail_listed : Erlang.erlang.«is_list/1» tail = .ok Term.true)
    (reversed : Elixir.Enum.«reverse/2» d list tail = .ok result) :
    Erlang.lists.«reverse/2» list tail = .ok result := by
  unfold Elixir.Enum.«reverse/2» at reversed
  simp only [list_listed, Lynx.Except.guard_ok] at reversed
  obtain ⟨_, converted, reversed⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 reversed
  unfold Elixir.Enum.«to_list/1» at converted
  simp only [tail_listed, Lynx.Except.guard_ok] at converted
  simp at converted
  subst converted
  exact reversed

/-- `Enum.concat/2` of two lists is `++/2`. -/
theorem enum_concat_list {d : Dispatcher} {left right result : Term}
    (left_listed : Erlang.erlang.«is_list/1» left = .ok Term.true)
    (right_listed : Erlang.erlang.«is_list/1» right = .ok Term.true)
    (concatenated : Elixir.Enum.«concat/2» d left right = .ok result) :
    Erlang.erlang.«++/2» left right = .ok result := by
  unfold Elixir.Enum.«concat/2» at concatenated
  simpa [left_listed, right_listed, Lynx.Except.andAlso, Lynx.Except.guard_ok] using concatenated

theorem with_index_listed {d : Dispatcher} {list indexed : Term}
    (listed : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (indexed_ok : Elixir.Enum.«with_index/1» d list = .ok indexed) :
    Erlang.erlang.«is_list/1» indexed = .ok Term.true := by
  unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
  simp only [listed, Erlang.erlang.«is_integer/1»] at indexed_ok
  simp at indexed_ok
  exact (with_index_list_int (p := fun _ => True) _ _ _ indexed_ok).1

theorem flat_map_list_listed (d : Dispatcher) (function : Term) :
    (list result : Term) → Elixir.Enum.«flat_map_list/2» d list function = .ok result →
      Erlang.erlang.«is_list/1» result = .ok Term.true
  | .nil, _, returned => by
    simp [Elixir.Enum.«flat_map_list/2»] at returned
    subst returned
    simp
  | .cons head tail, _, returned => by
    unfold Elixir.Enum.«flat_map_list/2» at returned
    obtain ⟨value, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    split at returned
    · exact flat_map_list_listed d function tail _ returned
    · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      simp at returned
      subst returned
      simp
    · simp only [] at returned
      obtain ⟨verdict, listed⟩ := is_list_ok value
      rw [listed, Lynx.Except.guard_ok] at returned
      split at returned
      · obtain ⟨_, rest, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
        exact append_listed returned (flat_map_list_listed d function tail _ rest)
      · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
        obtain ⟨_, rest, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
        exact append_listed returned (flat_map_list_listed d function tail _ rest)
  | .integer _, _, returned | .float _, _, returned | .atom _, _, returned | .reference _, _, returned
  | .function .., _, returned | .pid _, _, returned | .tuple _, _, returned | .map _, _, returned
  | .bitstring .., _, returned => by
    simp [Elixir.Enum.«flat_map_list/2»] at returned

/-- `Enum.flat_map/2` over a list returns a list. -/
theorem flat_map_listed {d : Dispatcher} {list function result : Term}
    (listed : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (mapped : Elixir.Enum.«flat_map/2» d list function = .ok result) :
    Erlang.erlang.«is_list/1» result = .ok Term.true := by
  unfold Elixir.Enum.«flat_map/2» at mapped
  simp only [listed, Lynx.Except.guard_ok] at mapped
  exact flat_map_list_listed _ _ _ _ mapped

theorem reverse_keeps :
    (list : Term) → {errors result : Term} → Erlang.lists.«reverse/2» list errors = .ok result →
      result = .nil → errors = .nil
  | .nil, _, _, reversed, empty => by
    rw [Erlang.lists.«reverse/2».eq_def] at reversed
    simp at reversed
    rw [reversed, empty]
  | .cons _ rest, _, _, reversed, empty => by
    rw [Erlang.lists.«reverse/2».eq_def] at reversed
    cases reverse_keeps rest reversed empty
  | .integer _, _, _, reversed, _ | .float _, _, _, reversed, _ | .atom _, _, _, reversed, _
  | .reference _, _, _, reversed, _ | .function .., _, _, reversed, _ | .pid _, _, _, reversed, _
  | .tuple _, _, _, reversed, _ | .map _, _, _, reversed, _ | .bitstring .., _, _, reversed, _ => by
    rw [Erlang.lists.«reverse/2».eq_def] at reversed
    simp at reversed

/-- Splits a hypothesis `returned : step errors = .ok result` on the shape every check shares,
returning what it was handed or an error consed onto it, to show `errors = .nil` from
`result = .nil`; `kept` are `Keeps` lemmas for the checks the step calls on the errors. -/
syntax "keeps_cases" ("[" term,* "]")? : tactic
set_option hygiene false in
macro_rules
  | `(tactic| keeps_cases) => `(tactic| keeps_cases [])
  | `(tactic| keeps_cases [$kept,*]) => `(tactic| (
      simp only [] at returned
      repeat' (first
        | rfl
        $[| (refine $kept _ _ ‹_› ?_)]*
        | (refine append_keeps ‹_› ?_)
        | (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
        | split at returned
        | (simp only [Lynx.Except.guard_ok] at returned)
        | (simp only [Lynx.Except.guard_eq, Lynx.Except.tryWith] at returned))
      all_goals first | (simp at returned; done) | (simpa using returned) | simp_all))

/-- `keeps_cases` on a goal `Keeps step`. -/
syntax "keeps_step" ("[" term,* "]")? : tactic
set_option hygiene false in
macro_rules
  | `(tactic| keeps_step) => `(tactic| keeps_step [])
  | `(tactic| keeps_step [$kept,*]) => `(tactic| (
      intro errors result returned empty
      subst empty
      keeps_cases [$kept,*]))

/-- Splits a hypothesis `returned : step errors = .ok result` like `keeps_cases`, to show
`is_list/1` holds for `result` from `listed`, that it holds for `errors`; `kept` are `Lists`
lemmas for the checks the step calls on the errors. -/
syntax "lists_cases" ("[" term,* "]")? : tactic
set_option hygiene false in
macro_rules
  | `(tactic| lists_cases) => `(tactic| lists_cases [])
  | `(tactic| lists_cases [$kept,*]) => `(tactic| (
      simp only [] at returned
      repeat' (first
        | assumption
        $[| (refine $kept _ _ ?_ ‹_›)]*
        | (refine append_listed ‹_› ?_)
        | (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
        | split at returned
        | (simp only [Lynx.Except.guard_ok] at returned)
        | (simp only [Lynx.Except.guard_eq, Lynx.Except.tryWith] at returned))
      all_goals first
        | (simp at returned; done)
        | (simp at returned; subst returned; first | assumption | simp)
        | simp_all))

/-- `lists_cases` on a goal `Lists step`. -/
syntax "lists_step" ("[" term,* "]")? : tactic
set_option hygiene false in
macro_rules
  | `(tactic| lists_step) => `(tactic| lists_step [])
  | `(tactic| lists_step [$kept,*]) => `(tactic| (
      intro errors result listed returned
      lists_cases [$kept,*]))

theorem validate_matrices_keeps (d : Dispatcher) (matrices size name : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_matrices/4» d errors matrices size name) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_matrices/4»
  keeps_step

theorem check_diagonal_keeps (d : Dispatcher) (matrices size name : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«check_diagonal/4» d errors matrices size name) := by
  unfold Keeps Elixir.ExVrp.Model.«check_diagonal/4»
  keeps_step

theorem penalty_values_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_penalty_values/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_penalty_values/2»
  keeps_step

theorem depot_zero_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_depot_penalties_zero/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_depot_penalties_zero/2»
  keeps_step

theorem penalty_shape_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_penalty_shape/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_penalty_shape/2»
  keeps_step

theorem per_profile_keeps (d : Dispatcher) (list model name : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_per_profile_count/4» d errors list model name) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_per_profile_count/4»
  keeps_step

theorem membership_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_client_group_membership/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_client_group_membership/2»
  keeps_step

theorem lock_duplicates_keeps (d : Dispatcher) (locks : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_lock_duplicates/2» d errors locks) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_lock_duplicates/2»
  keeps_step

theorem penalties_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_penalties/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_penalties/2»
  keeps_step [(per_profile_keeps _ _ _ _), (penalty_shape_keeps _ _), (penalty_values_keeps _ _), (depot_zero_keeps _ _)]

theorem lock_entries_keeps (d : Dispatcher) (locks first stop count : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_lock_entries/5» d errors locks first stop count) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_lock_entries/5»
  keeps_step

theorem locks_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_vehicle_locks/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_vehicle_locks/2»
  keeps_step [(lock_entries_keeps _ _ _ _ _), (lock_duplicates_keeps _ _)]

theorem diagonals_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_matrix_diagonals/2» d errors model) := by
  intro errors result returned empty
  unfold Elixir.ExVrp.Model.«validate_matrix_diagonals/2» at returned
  simp only [] at returned
  split at returned
  · simp_all
  · split at returned
    · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      obtain ⟨_, distances, durations⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      exact check_diagonal_keeps _ _ _ _ _ _ distances (check_diagonal_keeps _ _ _ _ _ _ durations empty)
    · simp at returned

theorem dimensions_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_matrix_dimensions/2» d errors model) := by
  intro errors result returned empty
  unfold Elixir.ExVrp.Model.«validate_matrix_dimensions/2» at returned
  simp only [] at returned
  split at returned
  · simp_all
  · split at returned
    · iterate 3 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
      obtain ⟨_, distances, durations⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      exact validate_matrices_keeps _ _ _ _ _ _ distances (validate_matrices_keeps _ _ _ _ _ _ durations empty)
    · simp at returned

/-- `Enum.reduce/3`'s list loop keeps the accumulated errors when every call does. -/
theorem foldl_keeps {d : Dispatcher} {function : Term}
    (each : ∀ element, Keeps (fun acc => d.pure function #[element, acc])) :
    (list : Term) → Keeps (fun acc => Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d list acc function)
  | .nil, acc, result, returned, empty => by
    subst empty
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3» at returned
    simp only [Erlang.erlang.«error/2»] at returned
    cases functional : Erlang.erlang.«is_function/2» function (.integer 2) with
    | error =>
      simp only [functional, Lynx.Except.guard, Lynx.Except.tryWith] at returned
      split at returned <;> simp_all
    | ok verdict =>
      simp only [functional, Lynx.Except.guard_ok] at returned
      split at returned <;> simp_all
  | .cons head tail, acc, result, returned, empty => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3» at returned
    obtain ⟨value, called, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    exact each head _ _ called (foldl_keeps each tail _ _ returned empty)
  | .integer _, _, _, returned, _ | .float _, _, _, returned, _ | .atom _, _, _, returned, _
  | .reference _, _, _, returned, _ | .function .., _, _, returned, _ | .pid _, _, _, returned, _
  | .tuple _, _, _, returned, _ | .map _, _, _, returned, _ | .bitstring .., _, _, returned, _ => by
    simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», Erlang.erlang.«error/2»] at returned

/-- `Enum.reduce/3` over the indexed elements of a list keeps the errors it starts from when every
call does. -/
theorem indexed_reduce_keeps {d : Dispatcher} {function list indexed acc result : Term}
    (each : ∀ element, Keeps (fun acc => d.pure function #[element, acc]))
    (listed : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (indexed_ok : Elixir.Enum.«with_index/1» d list = .ok indexed)
    (reduced : Elixir.Enum.«reduce/3» d indexed acc function = .ok result) (empty : result = .nil) :
    acc = .nil := by
  unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
  simp only [listed, Erlang.erlang.«is_integer/1»] at indexed_ok
  simp at indexed_ok
  obtain ⟨indexed_listed, -⟩ := with_index_list_int (p := fun _ => True) _ _ _ indexed_ok
  unfold Elixir.Enum.«reduce/3» at reduced
  simp only [indexed_listed, Lynx.Except.guard_ok] at reduced
  exact foldl_keeps each _ _ _ reduced empty

theorem client_groups_keeps {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_client_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result returned empty
  simp only [] at returned
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _,
    ⟨groups, found, groups_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Model.«validate_client_groups/2» at returned
  simp only [getMapKeys_two found clients_found, getMapKeys_three found clients_found depots_found,
    pure_bind] at returned
  split at returned
  · simp_all
  · iterate 2 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    refine indexed_reduce_keeps (fun element acc result returned empty => ?_) groups_listed indexed returned empty
    subst empty
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_client_groups/2-fun-4-/2».pure] at returned
    unfold Elixir.ExVrp.Model.«-validate_client_groups/2-fun-4-/4» at returned
    keeps_cases

theorem same_vehicle_keeps {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_same_vehicle_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result returned empty
  simp only [] at returned
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _, _,
    ⟨groups, found, groups_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Model.«validate_same_vehicle_groups/2» at returned
  simp only [Term.getMapKeys_single, found, Option.toList,
    getMapKeys_three clients_found depots_found found, pure_bind] at returned
  split at returned
  · simp_all
  · iterate 2 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    refine indexed_reduce_keeps (fun element acc result returned empty => ?_) groups_listed indexed returned empty
    subst empty
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_same_vehicle_groups/2-fun-1-/2».pure] at returned
    unfold Elixir.ExVrp.Model.«-validate_same_vehicle_groups/2-fun-1-/4» at returned
    keeps_cases

theorem exclusive_groups_keeps {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_exclusive_vehicle_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result returned empty
  simp only [] at returned
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨_, _, ⟨types, types_found, _⟩, _, _, _, _, _, _, _, _, _, _,
    ⟨groups, found, groups_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Model.«validate_exclusive_vehicle_groups/2» at returned
  simp only [Term.getMapKeys_single, found, Option.toList, getMapKeys_two found types_found,
    pure_bind] at returned
  split at returned
  · simp_all
  · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    refine indexed_reduce_keeps (fun element acc result returned empty => ?_) groups_listed indexed returned empty
    subst empty
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_exclusive_vehicle_groups/2-fun-1-/2».pure] at returned
    unfold Elixir.ExVrp.Model.«-validate_exclusive_vehicle_groups/2-fun-1-/3» at returned
    keeps_cases

/-- `validate_vehicle_lock_groups/2` only adds errors: the groups' own faults in its reduce, and the
types in several groups put in front of those. -/
theorem lock_groups_keeps {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_vehicle_lock_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result returned empty
  simp only [] at returned
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨_, _, ⟨types, types_found, _⟩, _, _, _, _, _, _, _, _, _,
    ⟨groups, found, groups_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Model.«validate_vehicle_lock_groups/2» at returned
  simp only [Term.getMapKeys_single, found, Option.toList, getMapKeys_two found types_found,
    pure_bind] at returned
  split at returned
  · simp_all
  · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨checked, reduced, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    refine indexed_reduce_keeps (fun element acc result returned empty => ?_) groups_listed indexed reduced
      (append_keeps returned empty)
    subst empty
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_vehicle_lock_groups/2-fun-1-/2».pure] at returned
    unfold Elixir.ExVrp.Model.«-validate_vehicle_lock_groups/2-fun-1-/3» at returned
    keeps_cases

theorem shipments_keeps {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    KeepsList (fun errors => Elixir.ExVrp.Shipment.«validate/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result errors_listed returned empty
  subst empty
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨_, _, _, _, _, ⟨shipments, found, shipments_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Shipment.«validate/2» at returned
  simp only [Term.getMapKeys_single, found, Option.toList] at returned
  split at returned
  · simpa using returned
  · simp only [pure_bind] at returned
    iterate 2 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨_, mapped, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    exact append_keeps (enum_concat_list (flat_map_listed (with_index_listed shipments_listed indexed) mapped)
      errors_listed returned) rfl

/-- What `validate_profiles/2` returns: the errors it is handed when there are no profiles, or else
the profile errors reversed onto them. -/
theorem profiles_returned {n : Nat} {model errors result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (errors_listed : Erlang.erlang.«is_list/1» errors = .ok Term.true)
    (returned : Elixir.ExVrp.Model.«validate_profiles/2» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      errors model = .ok result) :
    result = errors ∨ ∃ found, Erlang.erlang.«is_list/1» found = .ok Term.true ∧
      Erlang.lists.«reverse/2» found errors = .ok result := by
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨_, _, _, _, _, _, ⟨_, distances_found, _⟩, ⟨_, durations_found, _⟩,
    ⟨_, profiles_found, profiles_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Model.«validate_profiles/2» at returned
  simp only [Term.getMapKeys_single, profiles_found, distances_found, durations_found, Option.toList,
    pure_bind] at returned
  split at returned
  · simp at returned
    exact .inl returned.symm
  · iterate 4 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨_, mapped, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    have found_listed := flat_map_listed (with_index_listed profiles_listed indexed) mapped
    exact .inr ⟨_, found_listed, enum_reverse_list found_listed errors_listed returned⟩

theorem profiles_keeps {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    KeepsList (fun errors => Elixir.ExVrp.Model.«validate_profiles/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result errors_listed returned empty
  rcases profiles_returned structured listed errors_listed returned with same | ⟨_, _, reversed⟩
  · rw [← same, empty]
  · exact reverse_keeps _ reversed empty

theorem profiles_lists {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_profiles/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result errors_listed returned
  rcases profiles_returned structured listed errors_listed returned with same | ⟨_, _, reversed⟩
  · rw [same]
    exact errors_listed
  · exact reverse_listed _ reversed errors_listed

/-- `Enum.reduce/3`'s list loop returns a list from a list when every call does. -/
theorem foldl_lists {d : Dispatcher} {function : Term}
    (each : ∀ element, Lists (fun acc => d.pure function #[element, acc])) :
    (list : Term) → Lists (fun acc => Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d list acc function)
  | .nil, acc, result, listed, returned => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3» at returned
    simp only [Erlang.erlang.«error/2»] at returned
    cases functional : Erlang.erlang.«is_function/2» function (.integer 2) with
    | error =>
      simp only [functional, Lynx.Except.guard, Lynx.Except.tryWith] at returned
      split at returned <;> simp_all
    | ok verdict =>
      simp only [functional, Lynx.Except.guard_ok] at returned
      split at returned <;> simp_all
  | .cons head tail, acc, result, listed, returned => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3» at returned
    obtain ⟨_, called, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    exact foldl_lists each tail _ _ (each head _ _ listed called) returned
  | .integer _, _, _, _, returned | .float _, _, _, _, returned | .atom _, _, _, _, returned
  | .reference _, _, _, _, returned | .function .., _, _, _, returned | .pid _, _, _, _, returned
  | .tuple _, _, _, _, returned | .map _, _, _, _, returned | .bitstring .., _, _, _, returned => by
    simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», Erlang.erlang.«error/2»] at returned

/-- `Enum.reduce/3` over the indexed elements of a list returns a list from a list when every call
does. -/
theorem indexed_reduce_lists {d : Dispatcher} {function list indexed acc result : Term}
    (each : ∀ element, Lists (fun acc => d.pure function #[element, acc]))
    (listed : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (acc_listed : Erlang.erlang.«is_list/1» acc = .ok Term.true)
    (indexed_ok : Elixir.Enum.«with_index/1» d list = .ok indexed)
    (reduced : Elixir.Enum.«reduce/3» d indexed acc function = .ok result) :
    Erlang.erlang.«is_list/1» result = .ok Term.true := by
  have indexed_listed := with_index_listed listed indexed_ok
  unfold Elixir.Enum.«reduce/3» at reduced
  simp only [indexed_listed, Lynx.Except.guard_ok] at reduced
  exact foldl_lists each _ _ _ acc_listed reduced

theorem client_groups_lists {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_client_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result errors_listed returned
  simp only [] at returned
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _,
    ⟨groups, found, groups_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Model.«validate_client_groups/2» at returned
  simp only [getMapKeys_two found clients_found, getMapKeys_three found clients_found depots_found,
    pure_bind] at returned
  split at returned
  · simp_all
  · iterate 2 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    refine indexed_reduce_lists (fun element acc result listed returned => ?_) groups_listed errors_listed
      indexed returned
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_client_groups/2-fun-4-/2».pure] at returned
    unfold Elixir.ExVrp.Model.«-validate_client_groups/2-fun-4-/4» at returned
    lists_cases

theorem same_vehicle_lists {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_same_vehicle_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model) := by
  intro errors result errors_listed returned
  simp only [] at returned
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _, _,
    ⟨groups, found, groups_listed⟩, _⟩ := all
  unfold Elixir.ExVrp.Model.«validate_same_vehicle_groups/2» at returned
  simp only [Term.getMapKeys_single, found, Option.toList,
    getMapKeys_three clients_found depots_found found, pure_bind] at returned
  split at returned
  · simp_all
  · iterate 2 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
    obtain ⟨_, indexed, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    refine indexed_reduce_lists (fun element acc result listed returned => ?_) groups_listed errors_listed
      indexed returned
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_same_vehicle_groups/2-fun-1-/2».pure] at returned
    unfold Elixir.ExVrp.Model.«-validate_same_vehicle_groups/2-fun-1-/4» at returned
    lists_cases

theorem membership_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_client_group_membership/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_client_group_membership/2»
  lists_step

theorem validate_matrices_lists (d : Dispatcher) (matrices size name : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_matrices/4» d errors matrices size name) := by
  unfold Lists Elixir.ExVrp.Model.«validate_matrices/4»
  lists_step

theorem check_diagonal_lists (d : Dispatcher) (matrices size name : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«check_diagonal/4» d errors matrices size name) := by
  unfold Lists Elixir.ExVrp.Model.«check_diagonal/4»
  lists_step

theorem dimensions_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_matrix_dimensions/2» d errors model) := by
  intro errors result listed returned
  unfold Elixir.ExVrp.Model.«validate_matrix_dimensions/2» at returned
  simp only [] at returned
  split at returned
  · simp_all
  · split at returned
    · iterate 3 (obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned)
      obtain ⟨_, distances, durations⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      exact validate_matrices_lists _ _ _ _ _ _ (validate_matrices_lists _ _ _ _ _ _ listed distances) durations
    · simp at returned

theorem diagonals_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_matrix_diagonals/2» d errors model) := by
  intro errors result listed returned
  unfold Elixir.ExVrp.Model.«validate_matrix_diagonals/2» at returned
  simp only [] at returned
  split at returned
  · simp_all
  · split at returned
    · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      obtain ⟨_, distances, durations⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      exact check_diagonal_lists _ _ _ _ _ _ (check_diagonal_lists _ _ _ _ _ _ listed distances) durations
    · simp at returned

theorem prepend_message_lists (indices message : Term) :
    Lists (fun errors => Elixir.ExVrp.VehicleTypeCheck.«prepend_message/3» indices errors message) := by
  unfold Lists Elixir.ExVrp.VehicleTypeCheck.«prepend_message/3»
  lists_step

theorem add_invalid_lists (d : Dispatcher) (vehicle_types invalid message : Term) :
    Lists (fun errors => Elixir.ExVrp.VehicleTypeCheck.«add_invalid/4» d errors vehicle_types invalid message) := by
  unfold Lists Elixir.ExVrp.VehicleTypeCheck.«add_invalid/4»
  lists_step [(prepend_message_lists _ _)]

theorem breaks_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Breaks.«validate/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Breaks.«validate/2»
  lists_step [(add_invalid_lists _ _ _ _)]

theorem rests_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Rests.«validate/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Rests.«validate/2»
  lists_step [(add_invalid_lists _ _ _ _)]

theorem extended_drive_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.ExtendedDrive.«validate/2» d errors model) := by
  unfold Lists Elixir.ExVrp.ExtendedDrive.«validate/2»
  lists_step [(add_invalid_lists _ _ _ _)]

theorem has_depots_lists (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_has_depots/2» errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_has_depots/2»
  lists_step

theorem has_vehicle_types_lists (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_has_vehicle_types/2» errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_has_vehicle_types/2»
  lists_step

theorem has_distance_matrix_lists (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_has_distance_matrix/2» errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_has_distance_matrix/2»
  lists_step

theorem duration_matrix_count_lists (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_duration_matrix_count/2» errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_duration_matrix_count/2»
  lists_step

theorem capacity_dimensions_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_capacity_dimensions/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_capacity_dimensions/2»
  lists_step

theorem client_time_windows_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_client_time_windows/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_client_time_windows/2»
  lists_step

theorem client_service_duration_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_client_service_duration/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_client_service_duration/2»
  lists_step

theorem client_demands_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_client_demands/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_client_demands/2»
  lists_step

theorem client_release_times_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_client_release_times/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_client_release_times/2»
  lists_step

theorem depot_time_windows_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_depot_time_windows/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_depot_time_windows/2»
  lists_step

theorem num_available_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_vehicle_num_available/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_vehicle_num_available/2»
  lists_step

theorem vehicle_time_windows_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_vehicle_time_windows/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_vehicle_time_windows/2»
  lists_step [(add_invalid_lists _ _ _ _)]

theorem vehicle_capacity_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_vehicle_capacity/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_vehicle_capacity/2»
  lists_step

theorem depot_indices_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_vehicle_depot_indices/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_vehicle_depot_indices/2»
  lists_step

theorem reload_depots_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_vehicle_reload_depots/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_vehicle_reload_depots/2»
  lists_step

theorem vehicle_profiles_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_vehicle_profiles/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_vehicle_profiles/2»
  lists_step

theorem forbidden_windows_lists (d : Dispatcher) (model : Term) :
    Lists (fun errors => Elixir.ExVrp.Model.«validate_vehicle_forbidden_windows/2» d errors model) := by
  unfold Lists Elixir.ExVrp.Model.«validate_vehicle_forbidden_windows/2»
  lists_step

/-- What `validate/1` accepting a model says about its checks after the vehicle types: each later
check keeps the errors it is handed, so the matrix, profile and penalty checks found none. Every
check returns a list from the `[]` `validate/1` starts from, which the shipment and profile checks
need to keep theirs. -/
theorem validate_late {n : Nat} {model v : Term}
    (validated : Elixir.ExVrp.Model.«validate/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) model =
      .ok v)
    (accepted : Erlang.erlang.«==/2» v (.atom "ok") = .ok Term.true) :
    Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"] ∧
      Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) model =
        .ok .nil ∧
      ∃ e19 e26,
        Elixir.ExVrp.Model.«validate_matrix_dimensions/2»
          (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e19 model = .ok .nil ∧
        Elixir.ExVrp.Model.«validate_matrix_diagonals/2»
          (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) .nil model = .ok .nil ∧
        Elixir.ExVrp.Model.«validate_profiles/2»
          (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) .nil model = .ok .nil ∧
        Elixir.ExVrp.Model.«validate_penalties/2»
          (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e26 model = .ok .nil := by
  obtain ⟨structured, listed, errors, contents, empty⟩ := validate_contents validated
  obtain rfl := empty accepted
  refine ⟨structured, listed, ?_⟩
  unfold Elixir.ExVrp.Model.«content_errors/1» at contents
  obtain ⟨_, h1, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h2, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h3, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h4, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h5, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h6, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h7, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h8, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h9, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h10, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h11, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h11t, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h12, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h13, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h14, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h15, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h16, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h17, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h18, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨_, h19, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e20, dimensions, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e21, diagonals, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e22, profiles, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e23, grouped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e24, members, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e25, same_vehicle, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e26, shipped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e27, penalised, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e28, locked, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e29, lock_grouped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e30, exclusive, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e31, forbidden, bounded⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  have l := has_depots_lists _ _ _ (by simp) h1
  have l := has_vehicle_types_lists _ _ _ l h2
  have l := has_distance_matrix_lists _ _ _ l h3
  have l := duration_matrix_count_lists _ _ _ l h4
  have l := capacity_dimensions_lists _ _ _ _ l h5
  have l := client_time_windows_lists _ _ _ _ l h6
  have l := client_service_duration_lists _ _ _ _ l h7
  have l := client_demands_lists _ _ _ _ l h8
  have l := client_release_times_lists _ _ _ _ l h9
  have l := depot_time_windows_lists _ _ _ _ l h10
  have l := num_available_lists _ _ _ _ l h11
  have l := vehicle_time_windows_lists _ _ _ _ l h11t
  have l := vehicle_capacity_lists _ _ _ _ l h12
  have l := depot_indices_lists _ _ _ _ l h13
  have l := reload_depots_lists _ _ _ _ l h14
  have l := vehicle_profiles_lists _ _ _ _ l h15
  have l := forbidden_windows_lists _ _ _ _ l h16
  have l := breaks_lists _ _ _ _ l h17
  have l := rests_lists _ _ _ _ l h18
  have l := extended_drive_lists _ _ _ _ l h19
  have l21 := diagonals_lists _ _ _ _ (dimensions_lists _ _ _ _ l dimensions) diagonals
  have l25 := same_vehicle_lists structured listed _ _
    (membership_lists _ _ _ _ (client_groups_lists structured listed _ _
      (profiles_lists structured listed _ _ l21 profiles) grouped) members) same_vehicle
  obtain rfl := magnitudes_keeps bounded
  obtain rfl := forbidden_keeps forbidden rfl
  obtain rfl := exclusive_groups_keeps structured listed _ _ exclusive rfl
  obtain rfl := lock_groups_keeps structured listed _ _ lock_grouped rfl
  obtain rfl := locks_keeps _ _ _ _ locked rfl
  obtain rfl := penalties_keeps _ _ _ _ penalised rfl
  obtain rfl := shipments_keeps structured listed _ _ l25 shipped rfl
  obtain rfl := same_vehicle_keeps structured listed _ _ same_vehicle rfl
  obtain rfl := membership_keeps _ _ _ _ members rfl
  obtain rfl := client_groups_keeps structured listed _ _ grouped rfl
  obtain rfl := profiles_keeps structured listed _ _ l21 profiles rfl
  obtain rfl := diagonals_keeps _ _ _ _ diagonals rfl
  exact ⟨_, _, dimensions, diagonals, profiles, penalised⟩

/-- What `validate/1` accepting a model says about its last checks: each returned, and the last
one found no error. Here rather than in `ValidateLemmas` because it steps back over the exclusive
group check with `exclusive_groups_keeps`. -/
theorem validate_tail {n : Nat} {model v : Term}
    (validated : Elixir.ExVrp.Model.«validate/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) model =
      .ok v)
    (accepted : Erlang.erlang.«==/2» v (.atom "ok") = .ok Term.true) :
    Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"] ∧
      Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) model =
        .ok .nil ∧
      ∃ e22 e23 e24 e25 e26 e27 e28,
        Elixir.ExVrp.Model.«validate_client_groups/2» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
          e22 model = .ok e23 ∧
        Elixir.ExVrp.Model.«validate_client_group_membership/2»
          (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e23 model = .ok e24 ∧
        Elixir.ExVrp.Model.«validate_same_vehicle_groups/2»
          (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e24 model = .ok e25 ∧
        Elixir.ExVrp.Shipment.«validate/2» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e25 model =
          .ok e26 ∧
        Elixir.ExVrp.Model.«validate_penalties/2» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
          e26 model = .ok e27 ∧
        Elixir.ExVrp.Model.«validate_vehicle_locks/2» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
          e27 model = .ok e28 ∧
        Elixir.ExVrp.Model.«validate_forbidden/2» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
          e28 model = .ok .nil := by
  obtain ⟨structured, listed, errors, contents, empty⟩ := validate_contents validated
  obtain rfl := empty accepted
  refine ⟨structured, listed, ?_⟩
  unfold Elixir.ExVrp.Model.«content_errors/1» at contents
  iterate 23 (obtain ⟨_, -, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents)
  obtain ⟨e23, grouped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e24, members, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e25, same_vehicle, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e26, shipped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e27, penalised, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e28, locked, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e29, lock_grouped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e30, exclusive, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e31, forbidden, bounded⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain rfl := magnitudes_keeps bounded
  obtain rfl := forbidden_keeps forbidden rfl
  obtain rfl := exclusive_groups_keeps structured listed _ _ exclusive rfl
  obtain rfl := lock_groups_keeps structured listed _ _ lock_grouped rfl
  exact ⟨_, _, _, _, _, _, _, grouped, members, same_vehicle, shipped, penalised, locked, forbidden⟩

end Elixir.ExVrp.ModelNativeLawsTest
