module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

theorem getMapKeys_lookups (entries : List (Term × Term)) (keys : List Term) :
    Term.getMapKeys keys (.map entries) = (keys.mapM (Term.mapLookup entries)).getD [] := rfl

theorem getMapKeys_four {entries : List (Term × Term)} {a b c d w x y z : Term}
    (hw : Term.mapLookup entries a = some w) (hx : Term.mapLookup entries b = some x)
    (hy : Term.mapLookup entries c = some y) (hz : Term.mapLookup entries d = some z) :
    Term.getMapKeys [a, b, c, d] (.map entries) = [w, x, y, z] := by
  simp [getMapKeys_lookups, hw, hx, hy, hz]

/-- A term whose three keys a pattern finds is a map holding each of them. -/
theorem getMapKeys_three_found {term a b c x y z : Term}
    (found : Term.getMapKeys [a, b, c] term = [x, y, z]) :
    ∃ entries, term = .map entries ∧ Term.mapLookup entries a = some x ∧
      Term.mapLookup entries b = some y ∧ Term.mapLookup entries c = some z := by
  cases term with
  | map entries =>
    refine ⟨entries, rfl, ?_⟩
    rw [getMapKeys_lookups] at found
    simp only [List.mapM_cons, List.mapM_nil] at found
    cases ha : Term.mapLookup entries a <;> cases hb : Term.mapLookup entries b <;>
      cases hc : Term.mapLookup entries c <;> simp [ha, hb, hc] at found ⊢
    exact found
  | _ => simp [Term.getMapKeys] at found

theorem append_nil {left right : Term} (appended : Erlang.erlang.«++/2» left right = .ok .nil) :
    left = .nil ∧ right = .nil := by
  cases left with
  | nil => exact ⟨rfl, by simpa [Erlang.erlang.«++/2»] using appended⟩
  | cons head tail =>
    unfold Erlang.erlang.«++/2» at appended
    cases rest : Erlang.erlang.«++/2» tail right <;> simp [rest] at appended
  | _ => simp [Erlang.erlang.«++/2»] at appended

theorem is_list_ok (term : Term) : ∃ verdict, Erlang.erlang.«is_list/1» term = .ok verdict := by
  cases term <;> simp [Erlang.erlang.«is_list/1»]

/-- `Enum.flat_map/2` over a list returns only when the function returned for every element. -/
theorem flat_map_list_ok (dispatcher : Dispatcher) (function : Term) :
    (list result : Term) → Elixir.Enum.«flat_map_list/2» dispatcher list function = .ok result →
      AllElems (fun element => ∃ value, dispatcher.pure function #[element] = .ok value) list
  | .nil, _, _ => trivial
  | .cons head tail, _, returned => by
    unfold Elixir.Enum.«flat_map_list/2» at returned
    obtain ⟨value, called, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    refine ⟨⟨value, called⟩, ?_⟩
    split at returned
    · exact flat_map_list_ok dispatcher function tail _ returned
    · obtain ⟨_, rest, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      exact flat_map_list_ok dispatcher function tail _ rest
    · simp only [] at returned
      obtain ⟨verdict, listed⟩ := is_list_ok value
      rw [listed, Lynx.Except.guard_ok] at returned
      split at returned
      · obtain ⟨_, rest, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
        exact flat_map_list_ok dispatcher function tail _ rest
      · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
        obtain ⟨_, rest, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
        exact flat_map_list_ok dispatcher function tail _ rest
  | .integer _, _, returned | .float _, _, returned | .atom _, _, returned | .reference _, _, returned
  | .function .., _, returned | .pid _, _, returned | .tuple _, _, returned | .map _, _, returned
  | .bitstring .., _, returned => by
    simp [Elixir.Enum.«flat_map_list/2»] at returned

theorem location_lock_ok {dispatcher : Dispatcher} {location result : Term} {first stop : Int}
    (checked : Elixir.ExVrp.Model.«location_lock_errors/3» dispatcher location (.integer first) (.integer stop) =
      .ok result) :
    «index_within?/3» location (.integer first) (.integer stop) = .ok Term.true := by
  unfold Elixir.ExVrp.Model.«location_lock_errors/3» at checked
  obtain ⟨natural, natural_checked, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  simp only [Lynx.Except.guard_ok] at checked
  split at checked
  · simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at checked
  · rename_i truthy
    cases location with
    | integer index =>
      obtain ⟨low, low_checked, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      obtain ⟨high, high_checked, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      by_cases below : index < first
      · simp [below, Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at low_checked
      · by_cases beyond : stop ≤ index
        · simp [beyond, Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at high_checked
        · simp [«index_within?/3»]
          omega
    | _ =>
      simp [Elixir.ExVrp.Model.«non_neg_integer?/1»] at natural_checked
      subst natural_checked
      simp at truthy

theorem vehicle_type_lock_ok {location vehicle_type result : Term} {count : Int}
    (checked : Elixir.ExVrp.Model.«vehicle_type_lock_errors/3» location vehicle_type (.integer count) = .ok result) :
    «index_within?/3» vehicle_type (.integer 0) (.integer count) = .ok Term.true := by
  unfold Elixir.ExVrp.Model.«vehicle_type_lock_errors/3» at checked
  obtain ⟨natural, natural_checked, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  cases vehicle_type with
  | integer index =>
    simp [Elixir.ExVrp.Model.«non_neg_integer?/1»] at natural_checked
    subst natural_checked
    by_cases natural : 0 ≤ index
    · by_cases beyond : count ≤ index
      · simp [natural, beyond, Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at checked
      · simp [«index_within?/3»]
        omega
    · simp [natural, Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at checked
  | _ =>
    simp [Elixir.ExVrp.Model.«non_neg_integer?/1»] at natural_checked
    subst natural_checked
    simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at checked

theorem lock_ok {dispatcher : Dispatcher} {lock result : Term} {first stop count : Int}
    (checked : Elixir.ExVrp.Model.«lock_errors/4» dispatcher lock (.integer first) (.integer stop) (.integer count) =
      .ok result) :
    ∃ location vehicle_type,
      Term.getMapKeys [.atom "location", .atom "vehicle_type"] lock = [location, vehicle_type] ∧
      «index_within?/3» location (.integer first) (.integer stop) = .ok Term.true ∧
      «index_within?/3» vehicle_type (.integer 0) (.integer count) = .ok Term.true := by
  unfold Elixir.ExVrp.Model.«lock_errors/4» at checked
  simp only [] at checked
  split at checked
  · rename_i location price vehicle_type found
    obtain ⟨entries, rfl, has_location, _, has_vehicle_type⟩ := getMapKeys_three_found found
    obtain ⟨_, located, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨_, typed, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    exact ⟨location, vehicle_type, getMapKeys_two has_location has_vehicle_type, location_lock_ok located,
      vehicle_type_lock_ok typed⟩
  · simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at checked

theorem all_locks_within_of {depth : Nat} {first stop count : Int} :
    (locks : Term) →
      AllElems (fun lock => ∃ value, (Dispatcher.ofTable Erlang.program.fun_table (depth + 1)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_lock_entries/5-fun-0-" 1
          #[.integer first, .integer stop, .integer count]) #[lock] = .ok value) locks →
      «all_locks_within?/4» locks (.integer first) (.integer stop) (.integer count) = .ok Term.true
  | .nil, _ => by simp [«all_locks_within?/4»]
  | .cons lock rest, ⟨⟨_, checked⟩, others⟩ => by
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_lock_entries/5-fun-0-/1».pure,
      Elixir.ExVrp.Model.«-validate_lock_entries/5-fun-0-/4»] at checked
    obtain ⟨location, vehicle_type, found, located, typed⟩ := lock_ok checked
    unfold «all_locks_within?/4»
    simp [found, located, typed, all_locks_within_of rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem locks_step {n : Nat} {errors model result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : «listed_locks?/1» model = .ok Term.true)
    (validated : Elixir.ExVrp.Model.«validate_vehicle_locks/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok result) :
    «locks_within?/1» model = .ok Term.true := by
  cases model with
  | map entries =>
    rw [Term.getMapKeys_single] at structured
    cases struct : Term.mapLookup entries (.atom "__struct__") with
    | none => simp [struct] at structured
    | some name =>
      simp [struct] at structured
      subst structured
      unfold Elixir.ExVrp.Model.«validate_vehicle_locks/2» at validated
      simp only [Term.getMapKeys_single] at validated
      unfold «listed_locks?/1» at listed
      simp only [getMapKeys_lookups] at listed
      cases found : Term.mapLookup entries (.atom "vehicle_locks") with
      | none => simp [struct, found] at listed
      | some locks =>
        simp [struct, found] at listed
        simp only [found, Option.toList] at validated
        split at validated
        · rename_i empty
          simp at empty
          subst empty
          unfold «locks_within?/1»
          simp [getMapKeys_two struct found]
        · rename_i nonempty
          obtain ⟨depots, depots_field, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨first, depots_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨stop, located, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨types, types_field, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨count, types_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨listed_locks, locks_field, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨_, entered, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          simp at locks_field
          subst locks_field
          cases depots_found : Term.mapLookup entries (.atom "depots") with
          | none => simp [depots_found, Erlang.elixir_erl_pass.«no_parens_remote/2»] at depots_field
          | some depots' =>
          cases types_found : Term.mapLookup entries (.atom "vehicle_types") with
          | none => simp [types_found, Erlang.elixir_erl_pass.«no_parens_remote/2»] at types_field
          | some types' =>
            simp [depots_found] at depots_field
            simp [types_found] at types_field
            subst depots_field
            subst types_field
            obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ depots_counted
            obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ types_counted
            obtain ⟨stop, rfl⟩ := num_locations_integer located
            unfold Elixir.ExVrp.Model.«validate_lock_entries/5» at entered
            simp only [pure_bind] at entered
            obtain ⟨_, mapped, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 entered
            unfold Elixir.Enum.«flat_map/2» at mapped
            simp only [listed, Lynx.Except.guard_ok] at mapped
            have within := all_locks_within_of locks (flat_map_list_ok _ _ _ _ mapped)
            unfold «locks_within?/1»
            simp only [getMapKeys_two struct found]
            split
            · rename_i nil_locks
              simp at nil_locks
              exact absurd (by rw [nil_locks]) nonempty
            · rw [getMapKeys_four struct depots_found found types_found]
              simp [depots_counted, located, types_counted, within]
  | _ => simp [Term.getMapKeys] at structured

end Elixir.ExVrp.ModelNativeLawsTest
