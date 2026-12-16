module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- `Magnitudes.validate/2` finds no error only when it was handed none: with errors in hand it
returns them as they are, without reading the model. -/
theorem magnitudes_keeps {d : Dispatcher} {errors model : Term}
    (bounded : Elixir.ExVrp.Magnitudes.«validate/2» d errors model = .ok .nil) : errors = .nil := by
  cases errors with
  | nil => rfl
  | _ =>
    unfold Elixir.ExVrp.Magnitudes.«validate/2» at bounded
    simp only [] at bounded
    (repeat' split at bounded) <;> simp_all

/-- What `validate/1` returning says: the model is an `ExVrp.Model` of list fields, its checks
returned, and they found no error when it accepted the model. -/
theorem validate_contents {d : Dispatcher} {model v : Term}
    (validated : Elixir.ExVrp.Model.«validate/1» d model = .ok v) :
    Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"] ∧
      Elixir.ExVrp.Model.«non_list_fields/1» d model = .ok .nil ∧
      ∃ errors, Elixir.ExVrp.Model.«content_errors/1» d model = .ok errors ∧
        (Erlang.erlang.«==/2» v (.atom "ok") = .ok Term.true → errors = .nil) := by
  unfold Elixir.ExVrp.Model.«validate/1» at validated
  simp only [] at validated
  split at validated
  · rename_i structured
    obtain ⟨fields, listed, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
    unfold Elixir.ExVrp.Model.«validate_fields/2» at validated
    split at validated
    · obtain ⟨errors, contents, finished⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      refine ⟨structured, listed, errors, contents, fun accepted => ?_⟩
      unfold Elixir.ExVrp.Model.«validation_result/1» at finished
      split at finished
      · first | rfl | assumption
      · simp at finished
        subst finished
        simp [Erlang.erlang.«==/2»] at accepted
    · obtain ⟨_, inspected, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at inspected
  · simp at validated

/-- What `validate/1` accepting a model says about its vehicle type index checks: each returned. -/
theorem validate_vehicle_types {d : Dispatcher} {model v : Term}
    (validated : Elixir.ExVrp.Model.«validate/1» d model = .ok v) :
    Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"] ∧
      Elixir.ExVrp.Model.«non_list_fields/1» d model = .ok .nil ∧
      ∃ e12 e13 e14 e15,
        Elixir.ExVrp.Model.«validate_vehicle_depot_indices/2» d e12 model = .ok e13 ∧
        Elixir.ExVrp.Model.«validate_vehicle_reload_depots/2» d e13 model = .ok e14 ∧
        Elixir.ExVrp.Model.«validate_vehicle_profiles/2» d e14 model = .ok e15 := by
  obtain ⟨structured, listed, errors, contents, -⟩ := validate_contents validated
  refine ⟨structured, listed, ?_⟩
  unfold Elixir.ExVrp.Model.«content_errors/1» at contents
  iterate 13 (obtain ⟨_, -, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents)
  obtain ⟨e13, depots, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e14, reloads, contents⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  obtain ⟨e15, profiles, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 contents
  exact ⟨_, _, _, _, depots, reloads, profiles⟩

theorem per_profile_count_keeps {d : Dispatcher} {errors list model name result : Term}
    (counted : Elixir.ExVrp.Model.«validate_per_profile_count/4» d errors list model name = .ok result)
    (empty : result = .nil) : errors = .nil := by
  subst empty
  unfold Elixir.ExVrp.Model.«validate_per_profile_count/4» at counted
  obtain ⟨_, _, counted⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted
  obtain ⟨_, _, counted⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted
  obtain ⟨_, _, counted⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted
  split at counted
  · iterate 3 (obtain ⟨_, _, counted⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted)
    simp at counted
  · simpa using counted
  · simp at counted

theorem forbidden_indices_keeps {d : Dispatcher} {errors model result : Term}
    (checked : Elixir.ExVrp.Model.«validate_forbidden_indices/2» d errors model = .ok result)
    (empty : result = .nil) : errors = .nil := by
  subst empty
  unfold Elixir.ExVrp.Model.«validate_forbidden_indices/2» at checked
  simp only [pure_bind] at checked
  iterate 6 (obtain ⟨_, _, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked)
  simp only [Lynx.Except.guard_ok] at checked
  split at checked
  · iterate 3 (obtain ⟨_, _, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked)
    simp at checked
  · simpa using checked

/-- `validate_forbidden/2` only adds errors: it finds none only when it was handed none. -/
theorem forbidden_keeps {d : Dispatcher} {errors model result : Term}
    (validated : Elixir.ExVrp.Model.«validate_forbidden/2» d errors model = .ok result)
    (empty : result = .nil) : errors = .nil := by
  unfold Elixir.ExVrp.Model.«validate_forbidden/2» at validated
  simp only [] at validated
  split at validated
  · simp at validated
    rw [validated]
    exact empty
  · obtain ⟨_, _, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
    obtain ⟨_, counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
    exact per_profile_count_keeps counted (forbidden_indices_keeps validated empty)

theorem getMapKeys_two {entries : List (Term × Term)} {first second x y : Term}
    (hx : Term.mapLookup entries first = some x) (hy : Term.mapLookup entries second = some y) :
    Term.getMapKeys [first, second] (.map entries) = [x, y] := by
  simp [Term.getMapKeys_map, hx, hy]

theorem getMapKeys_three {entries : List (Term × Term)} {first second third x y z : Term}
    (hx : Term.mapLookup entries first = some x) (hy : Term.mapLookup entries second = some y)
    (hz : Term.mapLookup entries third = some z) :
    Term.getMapKeys [first, second, third] (.map entries) = [x, y, z] := by
  simp [Term.getMapKeys_map, hx, hy, hz]

theorem per_profile_count_list {dispatcher : Dispatcher} {errors list model name counted : Term}
    (counted_ok : Elixir.ExVrp.Model.«validate_per_profile_count/4» dispatcher errors list model name = .ok counted) :
    Erlang.erlang.«is_list/1» list = .ok Term.true := by
  unfold Elixir.ExVrp.Model.«validate_per_profile_count/4» at counted_ok
  obtain ⟨_, _, counted_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted_ok
  obtain ⟨_, lengthed, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted_ok
  exact (length_ok _ _ lengthed).2

theorem num_locations_integer {model stop : Term}
    (located : Elixir.ExVrp.Model.«num_locations/1» model = .ok stop) : ∃ count : Int, stop = .integer count := by
  unfold Elixir.ExVrp.Model.«num_locations/1» at located
  simp only [] at located
  split at located
  · obtain ⟨_, depots, located⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located
    obtain ⟨_, clients, located⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located
    obtain ⟨⟨_, rfl⟩, _⟩ := length_ok _ _ depots
    obtain ⟨⟨_, rfl⟩, _⟩ := length_ok _ _ clients
    simp at located
    exact ⟨_, located.symm⟩
  · simp at located

/-- An index the forbidden check accepts lies within the client range. -/
theorem index_within_of {first last : Int} {index verdict : Term}
    (checked : Elixir.ExVrp.Model.«-validate_forbidden_indices/2-fun-0-/3» (.integer first) (.integer last) index =
      .ok verdict)
    (truthy : Truthy verdict) :
    «index_within?/3» index (.integer first) (.integer (last + 1)) = .ok Term.true := by
  cases index <;> simp [Elixir.ExVrp.Model.«-validate_forbidden_indices/2-fun-0-/3»] at checked
  all_goals try (subst checked; simp [Truthy] at truthy)
  rename_i index
  simp [«index_within?/3»]
  by_cases low : first ≤ index <;> by_cases high : index ≤ last <;> simp_all [Truthy] <;> omega

theorem within_of {depth : Nat} {first last : Int} :
    (row : Term) →
      AllElems (fun index => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table depth).pure
        (.function false "Elixir.ExVrp.Model" "-validate_forbidden_indices/2-fun-0-" 1
          #[.integer first, .integer last]) #[index] = .ok verdict ∧ Truthy verdict) row →
      «within?/3» row (.integer first) (.integer (last + 1)) = .ok Term.true
  | .nil, _ => by simp [«within?/3»]
  | .cons index rest, ⟨⟨verdict, checked, truthy⟩, others⟩ => by
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_forbidden_indices/2-fun-0-/1».pure] at checked
    simp [«within?/3», index_within_of checked truthy, within_of rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem rows_within_of {depth : Nat} {first last : Int} :
    (rows : Term) →
      AllElems (fun row => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table (depth + 1)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_forbidden_indices/2-fun-1-" 1
          #[.integer first, .integer last]) #[row] = .ok verdict ∧ Truthy verdict) rows →
      «rows_within?/3» rows (.integer first) (.integer (last + 1)) = .ok Term.true
  | .nil, _ => by simp [«rows_within?/3»]
  | .cons row rest, ⟨⟨verdict, checked, truthy⟩, others⟩ => by
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_forbidden_indices/2-fun-1-/1».pure] at checked
    unfold Elixir.ExVrp.Model.«-validate_forbidden_indices/2-fun-1-/3» at checked
    by_cases proper : Erlang.erlang.«is_list/1» row = .ok Term.true
    · simp only [proper, pure_bind] at checked
      have row_within := within_of row (all_true checked (truthy_not_member truthy) proper)
      simp [«rows_within?/3», row_within, rows_within_of rest others]
    · cases row <;> simp_all [Erlang.erlang.«is_list/1», Truthy]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem forbidden_step {n : Nat} {errors model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (validated : Elixir.ExVrp.Model.«validate_forbidden/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok .nil) :
    «forbidden_within_clients?/1» model = .ok Term.true := by
  cases model with
  | map entries =>
    rw [Term.getMapKeys_single] at structured
    cases struct : Term.mapLookup entries (.atom "__struct__") with
    | none => simp [struct] at structured
    | some name =>
      simp [struct] at structured
      subst structured
      unfold Elixir.ExVrp.Model.«validate_forbidden/2» at validated
      simp only [Term.getMapKeys_single] at validated
      cases found : Term.mapLookup entries (.atom "forbidden") with
      | none =>
        simp [found, Erlang.elixir_erl_pass.«no_parens_remote/2»] at validated
      | some forbidden =>
        simp only [found, Option.toList] at validated
        split at validated
        · rename_i empty
          simp at empty
          subst empty
          unfold «forbidden_within_clients?/1»
          simp [getMapKeys_two struct found]
        · rename_i nonempty
          obtain ⟨field, fielded, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          simp at fielded
          subst fielded
          obtain ⟨counted, _, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          unfold Elixir.ExVrp.Model.«validate_forbidden_indices/2» at checked
          simp only [Term.getMapKeys_single, found] at checked
          cases depots_found : Term.mapLookup entries (.atom "depots") with
          | none => simp [depots_found, Erlang.elixir_erl_pass.«no_parens_remote/2»] at checked
          | some depots =>
            simp only [depots_found, Option.toList, pure_bind] at checked
            obtain ⟨first, lengthed, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
            obtain ⟨stop, located, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
            obtain ⟨last, subtracted, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
            obtain ⟨valid, judged, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
            simp only [Lynx.Except.guard_ok] at checked
            split at checked
            · obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ lengthed
              simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at checked
            · rename_i accepted
              clear checked
              have rows := all_true judged accepted (per_profile_count_list ‹_›)
              obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ lengthed
              obtain ⟨stop, rfl⟩ := num_locations_integer located
              simp at subtracted
              subst subtracted
              unfold «forbidden_within_clients?/1»
              simp only [getMapKeys_two struct found]
              split
              · rename_i nil_forbidden
                simp at nil_forbidden
                exact absurd (by rw [nil_forbidden]) nonempty
              · rw [getMapKeys_three struct depots_found found]
                simp [lengthed, located]
                have within := rows_within_of forbidden rows
                simp at within
                exact within
  | _ => simp [Term.getMapKeys] at structured

theorem append_nil {left right : Term} (appended : Erlang.erlang.«++/2» left right = .ok .nil) :
    left = .nil ∧ right = .nil := by
  cases left with
  | nil => exact ⟨rfl, by simpa [Erlang.erlang.«++/2»] using appended⟩
  | cons head tail =>
    unfold Erlang.erlang.«++/2» at appended
    cases rest : Erlang.erlang.«++/2» tail right <;> simp [rest] at appended
  | _ => simp [Erlang.erlang.«++/2»] at appended

/-- `validate_vehicle_lock_groups/2` only adds errors: it finds none only when it was handed none. -/
theorem lock_groups_keeps {d : Dispatcher} {errors model result : Term}
    (validated : Elixir.ExVrp.Model.«validate_vehicle_lock_groups/2» d errors model = .ok result)
    (empty : result = .nil) : errors = .nil := by
  unfold Elixir.ExVrp.Model.«validate_vehicle_lock_groups/2» at validated
  simp only [] at validated
  split at validated
  · simp at validated
    rw [validated]
    exact empty
  · split at validated
    · iterate 11 (obtain ⟨_, _, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated)
      obtain ⟨_, appended, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      subst empty
      obtain rfl := (append_nil validated).2
      exact (append_nil appended).2
    · simp at validated

/-- `validate_exclusive_vehicle_groups/2` only adds errors: it finds none only when it was handed
none. -/
theorem exclusive_groups_keeps {d : Dispatcher} {errors model result : Term}
    (validated : Elixir.ExVrp.Model.«validate_exclusive_vehicle_groups/2» d errors model = .ok result)
    (empty : result = .nil) : errors = .nil := by
  unfold Elixir.ExVrp.Model.«validate_exclusive_vehicle_groups/2» at validated
  simp only [] at validated
  split at validated
  · simp at validated
    rw [validated]
    exact empty
  · split at validated
    · repeat (obtain ⟨_, _, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated)
      subst empty
      exact (append_nil validated).2
    · simp at validated

/-- What `validate/1` accepting a model says about its last checks: each returned, and the last
one found no error. -/
theorem validate_tail {d : Dispatcher} {model v : Term}
    (validated : Elixir.ExVrp.Model.«validate/1» d model = .ok v)
    (accepted : Erlang.erlang.«==/2» v (.atom "ok") = .ok Term.true) :
    Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"] ∧
      Elixir.ExVrp.Model.«non_list_fields/1» d model = .ok .nil ∧
      ∃ e22 e23 e24 e25 e26 e27 e28,
        Elixir.ExVrp.Model.«validate_client_groups/2» d e22 model = .ok e23 ∧
        Elixir.ExVrp.Model.«validate_client_group_membership/2» d e23 model = .ok e24 ∧
        Elixir.ExVrp.Model.«validate_same_vehicle_groups/2» d e24 model = .ok e25 ∧
        Elixir.ExVrp.Shipment.«validate/2» d e25 model = .ok e26 ∧
        Elixir.ExVrp.Model.«validate_penalties/2» d e26 model = .ok e27 ∧
        Elixir.ExVrp.Model.«validate_vehicle_locks/2» d e27 model = .ok e28 ∧
        Elixir.ExVrp.Model.«validate_forbidden/2» d e28 model = .ok .nil := by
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
  obtain rfl := exclusive_groups_keeps exclusive rfl
  obtain rfl := lock_groups_keeps lock_grouped rfl
  exact ⟨_, _, _, _, _, _, _, grouped, members, same_vehicle, shipped, penalised, locked, forbidden⟩

end Elixir.ExVrp.ModelNativeLawsTest
