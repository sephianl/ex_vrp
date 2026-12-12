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

theorem append_keeps {left errors result : Term}
    (appended : Erlang.erlang.«++/2» left errors = .ok result) (empty : result = .nil) : errors = .nil := by
  subst empty
  exact (append_nil appended).2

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
        | (refine reverse_keeps _ ‹_› ?_)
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

theorem shipments_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Shipment.«validate/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Shipment.«validate/2»
  keeps_step

theorem profiles_keeps (d : Dispatcher) (model : Term) :
    Keeps (fun errors => Elixir.ExVrp.Model.«validate_profiles/2» d errors model) := by
  unfold Keeps Elixir.ExVrp.Model.«validate_profiles/2»
  keeps_step

/-- What `validate/1` accepting a model says about its checks after the vehicle types: each later
check keeps the errors it is handed, so the matrix, profile and penalty checks found none. -/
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
  iterate 19 (obtain ⟨_, -, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents)
  obtain ⟨e20, dimensions, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e21, diagonals, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e22, profiles, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e23, grouped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e24, members, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e25, same_vehicle, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e26, shipped, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e27, penalised, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e28, locked, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e29, forbidden, bounded⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain rfl := magnitudes_keeps bounded
  obtain rfl := forbidden_keeps forbidden rfl
  obtain rfl := locks_keeps _ _ _ _ locked rfl
  obtain rfl := penalties_keeps _ _ _ _ penalised rfl
  obtain rfl := shipments_keeps _ _ _ _ shipped rfl
  obtain rfl := same_vehicle_keeps structured listed _ _ same_vehicle rfl
  obtain rfl := membership_keeps _ _ _ _ members rfl
  obtain rfl := client_groups_keeps structured listed _ _ grouped rfl
  obtain rfl := profiles_keeps _ _ _ _ profiles rfl
  obtain rfl := diagonals_keeps _ _ _ _ diagonals rfl
  exact ⟨_, _, dimensions, diagonals, profiles, penalised⟩

end Elixir.ExVrp.ModelNativeLawsTest
