module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas
public import ShipmentLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- `Enum.reduce/3` over a list returns only when the function returned for every element. -/
theorem foldl_ok (dispatcher : Dispatcher) (function : Term) :
    (list acc result : Term) → Elixir.Enum.«-reduce/3-lists^foldl/2-/3» dispatcher list acc function = .ok result →
      AllElems (fun element => ∃ before value, dispatcher.pure function #[element, before] = .ok value) list
  | .nil, _, _, _ => trivial
  | .cons head tail, acc, _, returned => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3» at returned
    obtain ⟨value, called, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    exact ⟨⟨acc, value, called⟩, foldl_ok dispatcher function tail value _ returned⟩
  | .integer _, _, _, returned | .float _, _, _, returned | .atom _, _, _, returned
  | .reference _, _, _, returned | .function .., _, _, returned | .pid _, _, _, returned
  | .tuple _, _, _, returned | .map _, _, _, returned | .bitstring .., _, _, returned => by
    simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», Erlang.erlang.«error/2»] at returned

/-- An index `Model.index?/3` accepts is one `index_within?/3` accepts. -/
theorem index_within_of_index {location verdict : Term} {first stop : Int}
    (checked : Elixir.ExVrp.Model.«index?/3» location (.integer first) (.integer stop) = .ok verdict)
    (truthy : Truthy verdict) : «index_within?/3» location (.integer first) (.integer stop) = .ok Term.true := by
  cases location with
  | integer index =>
    simp [Elixir.ExVrp.Model.«index?/3»] at checked
    simp [«index_within?/3»]
    by_cases low : first ≤ index <;> by_cases high : index < stop <;> simp_all [Truthy]
  | _ =>
    simp [Elixir.ExVrp.Model.«index?/3»] at checked
    subst checked
    simp [Truthy] at truthy

theorem within_of_indices {depth : Nat} {first count : Int} :
    (clients : Term) →
      AllElems (fun client => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table depth).pure
        (.function false "Elixir.ExVrp.Model" "-validate_same_vehicle_groups/2-fun-0-" 1
          #[.integer count, .integer first]) #[client] = .ok verdict ∧ Truthy verdict) clients →
      «within?/3» clients (.integer first) (.integer (first + count)) = .ok Term.true
  | .nil, _ => by simp [«within?/3»]
  | .cons client rest, ⟨⟨_, checked, truthy⟩, others⟩ => by
    simp [Erlang.program.«Elixir.ExVrp.Model:-validate_same_vehicle_groups/2-fun-0-/1».pure,
      Elixir.ExVrp.Model.«-validate_same_vehicle_groups/2-fun-0-/3»] at checked
    simp [«within?/3», index_within_of_index checked truthy, within_of_indices rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

/-- A same-vehicle group `validate/1` finds no fault in is a non-empty list of client locations. -/
theorem same_vehicle_group_ok {n : Nat} {group before value : Term} {index first count : Int}
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
      (.function false "Elixir.ExVrp.Model" "-validate_same_vehicle_groups/2-fun-1-" 2
        #[.integer count, .integer first])
      #[.tuple #[group, .integer index], before] = .ok value) :
    ∃ clients, Term.getMapKeys [.atom "clients"] group = [clients] ∧ clients ≠ .nil ∧
      «within?/3» clients (.integer first) (.integer (first + count)) = .ok Term.true := by
  rw [Erlang.program.«Elixir.ExVrp.Model:-validate_same_vehicle_groups/2-fun-1-/2».pure] at checked
  unfold Elixir.ExVrp.Model.«-validate_same_vehicle_groups/2-fun-1-/4» at checked
  split at checked
  · rename_i group' index' same
    simp at same
    obtain ⟨rfl, rfl⟩ := same
    obtain ⟨clients, field, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    have found : Term.getMapKeys [.atom "clients"] group = [clients] := by
      cases keyed : Term.getMapKeys [.atom "clients"] group with
      | cons value rest =>
        cases rest with
        | nil =>
          simp [keyed] at field
          rw [field]
        | cons => cases group <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
      | nil => cases group <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
    obtain ⟨empty, emptied, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    split at checked
    · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
    · have nonempty : clients ≠ .nil := by
        intro same
        subst same
        simp [Erlang.erlang.«==/2»] at emptied
      obtain ⟨clients', field', checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      have same : clients = clients' := by simpa [found] using field'
      subst same
      obtain ⟨listed, listed_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      obtain ⟨faulty, faulty_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      split at checked
      · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
        simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
      · split at faulty_ok
        · obtain ⟨clients'', field'', faulty_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 faulty_ok
          have same : clients = clients'' := by simpa [found] using field''
          subst same
          simp only [pure_bind] at faulty_ok
          obtain ⟨all, all_ok, negated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 faulty_ok
          have accepted : all = .atom "true" := by
            cases all <;> simp [Erlang.erlang.«not/1»] at negated
            rename_i name
            by_cases yes : name = "true"
            · exact congrArg Term.atom yes
            · by_cases no : name = "false" <;> simp_all [Erlang.erlang.«not/1»]
          subst accepted
          have proper : Erlang.erlang.«is_list/1» clients = .ok Term.true := by
            rw [listed_ok]
            simp
          have each := all_true all_ok (by simp) proper
          exact ⟨clients, found, nonempty, within_of_indices clients each⟩
        · simp at faulty_ok
        · simp at faulty_ok
      · simp at checked
    · simp at checked
  · rename_i other
    exact absurd rfl (other group (.integer index))

theorem all_groups_within_of {n : Nat} {first count : Int} :
    (groups : Term) →
      AllElems (fun group => ∃ index : Int, ∃ before value, (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_same_vehicle_groups/2-fun-1-" 2
          #[.integer count, .integer first])
        #[.tuple #[group, .integer index], before] = .ok value) groups →
      «groups_within?/3» groups (.integer first) (.integer (first + count)) = .ok Term.true
  | .nil, _ => by simp [«groups_within?/3»]
  | .cons group rest, ⟨⟨_, _, _, checked⟩, others⟩ => by
    obtain ⟨clients, found, nonempty, within⟩ := same_vehicle_group_ok checked
    have rest_within := all_groups_within_of rest others
    cases clients with
    | cons head tail =>
      unfold «groups_within?/3»
      simp [found, within, rest_within]
    | nil => exact absurd rfl nonempty
    | _ => simp [«within?/3»] at within
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem same_vehicle_step {n : Nat} {errors model result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (validated : Elixir.ExVrp.Model.«validate_same_vehicle_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok result) :
    «same_vehicle_groups_within?/1» model = .ok Term.true := by
  cases model with
  | map entries =>
    rw [Term.getMapKeys_single] at structured
    cases struct : Term.mapLookup entries (.atom "__struct__") with
    | none => simp [struct] at structured
    | some name =>
      simp [struct] at structured
      subst structured
      have all := fields_listed listed
      simp only [AllElems] at all
      obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _, _,
        ⟨groups, found, groups_listed⟩, _⟩ := all
      unfold Elixir.ExVrp.Model.«validate_same_vehicle_groups/2» at validated
      simp only [Term.getMapKeys_single, found, Option.toList] at validated
      split at validated
      · rename_i empty
        simp at empty
        subst empty
        unfold «same_vehicle_groups_within?/1»
        simp [getMapKeys_two struct found]
      · rename_i nonempty
        simp only [getMapKeys_three clients_found depots_found found] at validated
        simp only [pure_bind] at validated
        obtain ⟨count, clients_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨first, depots_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ clients_counted
        obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ depots_counted
        obtain ⟨indexed, indexed_ok, reduced⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
        simp only [groups_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
        simp at indexed_ok
        obtain ⟨indexed_listed, carried⟩ := with_index_list_int _ _ _ indexed_ok
        unfold Elixir.Enum.«reduce/3» at reduced
        simp only [indexed_listed, Lynx.Except.guard_ok] at reduced
        have each := carried (foldl_ok _ _ _ _ _ reduced)
        have within := all_groups_within_of groups each
        unfold «same_vehicle_groups_within?/1»
        simp only [getMapKeys_two struct found]
        split
        · rename_i nil_groups
          simp at nil_groups
          exact absurd (by rw [nil_groups]) nonempty
        · have located : Elixir.ExVrp.Model.«num_locations/1» (.map entries) = .ok (.integer (first + count)) := by
            unfold Elixir.ExVrp.Model.«num_locations/1»
            simp [getMapKeys_three struct clients_found depots_found, depots_counted, clients_counted]
          simp [getMapKeys_three struct depots_found found, depots_counted, located, within]
  | _ => simp [Term.getMapKeys] at structured

theorem within_of_type_indices {depth : Nat} {count : Int} :
    (types : Term) →
      AllElems (fun type => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table depth).pure
        (.function false "Elixir.ExVrp.Model" "-validate_exclusive_vehicle_groups/2-fun-0-" 1
          #[.integer count]) #[type] = .ok verdict ∧ Truthy verdict) types →
      «within?/3» types (.integer 0) (.integer count) = .ok Term.true
  | .nil, _ => by simp [«within?/3»]
  | .cons type rest, ⟨⟨_, checked, truthy⟩, others⟩ => by
    simp [Erlang.program.«Elixir.ExVrp.Model:-validate_exclusive_vehicle_groups/2-fun-0-/1».pure,
      Elixir.ExVrp.Model.«-validate_exclusive_vehicle_groups/2-fun-0-/2»] at checked
    simp [«within?/3», index_within_of_index checked truthy, within_of_type_indices rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

/-- An exclusive vehicle group `validate/1` finds no fault in is a non-empty list of vehicle types. -/
theorem exclusive_group_ok {n : Nat} {group before value : Term} {index count : Int}
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
      (.function false "Elixir.ExVrp.Model" "-validate_exclusive_vehicle_groups/2-fun-1-" 2
        #[.integer count])
      #[.tuple #[group, .integer index], before] = .ok value) :
    group ≠ .nil ∧ «within?/3» group (.integer 0) (.integer count) = .ok Term.true := by
  rw [Erlang.program.«Elixir.ExVrp.Model:-validate_exclusive_vehicle_groups/2-fun-1-/2».pure] at checked
  unfold Elixir.ExVrp.Model.«-validate_exclusive_vehicle_groups/2-fun-1-/3» at checked
  split at checked
  · rename_i group' index' same
    simp at same
    obtain ⟨rfl, rfl⟩ := same
    obtain ⟨empty, emptied, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    split at checked
    · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
    · have nonempty : group ≠ .nil := by
        intro same
        subst same
        simp [Erlang.erlang.«==/2»] at emptied
      obtain ⟨listed, listed_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      split at checked
      · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
        simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
      · simp only [pure_bind] at checked
        obtain ⟨all, all_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
        split at checked
        · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
          simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
        · obtain ⟨_, counted, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
          obtain ⟨_, proper⟩ := length_ok _ _ counted
          have each := all_true all_ok (by simp) proper
          exact ⟨nonempty, within_of_type_indices group each⟩
        · simp at checked
      · simp at checked
    · simp at checked
  · rename_i other
    exact absurd rfl (other group (.integer index))

theorem all_exclusive_groups_within_of {n : Nat} {count : Int} :
    (groups : Term) →
      AllElems (fun group => ∃ index : Int, ∃ before value, (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_exclusive_vehicle_groups/2-fun-1-" 2
          #[.integer count])
        #[.tuple #[group, .integer index], before] = .ok value) groups →
      «type_groups_within?/2» groups (.integer count) = .ok Term.true
  | .nil, _ => by simp [«type_groups_within?/2»]
  | .cons group rest, ⟨⟨_, _, _, checked⟩, others⟩ => by
    obtain ⟨nonempty, within⟩ := exclusive_group_ok checked
    have rest_within := all_exclusive_groups_within_of rest others
    cases group with
    | cons head tail =>
      unfold «type_groups_within?/2»
      simp [within, rest_within]
    | nil => exact absurd rfl nonempty
    | _ => simp [«within?/3»] at within
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem exclusive_step {n : Nat} {errors model result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (validated : Elixir.ExVrp.Model.«validate_exclusive_vehicle_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok result) :
    «exclusive_groups_within?/1» model = .ok Term.true := by
  cases model with
  | map entries =>
    rw [Term.getMapKeys_single] at structured
    cases struct : Term.mapLookup entries (.atom "__struct__") with
    | none => simp [struct] at structured
    | some name =>
      simp [struct] at structured
      subst structured
      have all := fields_listed listed
      simp only [AllElems] at all
      obtain ⟨_, _, ⟨types, types_found, _⟩, _, _, _, _, _, _, _, _, _, _,
        ⟨groups, found, groups_listed⟩, _⟩ := all
      unfold Elixir.ExVrp.Model.«validate_exclusive_vehicle_groups/2» at validated
      simp only [Term.getMapKeys_single, found, Option.toList] at validated
      split at validated
      · rename_i empty
        simp at empty
        subst empty
        unfold «exclusive_groups_within?/1»
        simp [getMapKeys_two struct found]
      · rename_i nonempty
        simp only [getMapKeys_two found types_found, pure_bind] at validated
        obtain ⟨count, types_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ types_counted
        obtain ⟨indexed, indexed_ok, reduced⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
        simp only [groups_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
        simp at indexed_ok
        obtain ⟨indexed_listed, carried⟩ := with_index_list_int _ _ _ indexed_ok
        unfold Elixir.Enum.«reduce/3» at reduced
        simp only [indexed_listed, Lynx.Except.guard_ok] at reduced
        have each := carried (foldl_ok _ _ _ _ _ reduced)
        have within := all_exclusive_groups_within_of groups each
        unfold «exclusive_groups_within?/1»
        simp only [getMapKeys_two struct found]
        split
        · rename_i nil_groups
          simp at nil_groups
          exact absurd (by rw [nil_groups]) nonempty
        · simp [getMapKeys_three struct found types_found, types_counted, within]
  | _ => simp [Term.getMapKeys] at structured

theorem within_of_lock_type_indices {depth : Nat} {count : Int} :
    (types : Term) →
      AllElems (fun type => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table depth).pure
        (.function false "Elixir.ExVrp.Model" "-validate_vehicle_lock_groups/2-fun-0-" 1
          #[.integer count]) #[type] = .ok verdict ∧ Truthy verdict) types →
      «within?/3» types (.integer 0) (.integer count) = .ok Term.true
  | .nil, _ => by simp [«within?/3»]
  | .cons type rest, ⟨⟨_, checked, truthy⟩, others⟩ => by
    simp [Erlang.program.«Elixir.ExVrp.Model:-validate_vehicle_lock_groups/2-fun-0-/1».pure,
      Elixir.ExVrp.Model.«-validate_vehicle_lock_groups/2-fun-0-/2»] at checked
    simp [«within?/3», index_within_of_index checked truthy, within_of_lock_type_indices rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

/-- A lock group `validate/1` finds no fault in is a non-empty list of vehicle types. -/
theorem lock_group_ok {n : Nat} {group before value : Term} {index count : Int}
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
      (.function false "Elixir.ExVrp.Model" "-validate_vehicle_lock_groups/2-fun-1-" 2
        #[.integer count])
      #[.tuple #[group, .integer index], before] = .ok value) :
    group ≠ .nil ∧ «within?/3» group (.integer 0) (.integer count) = .ok Term.true := by
  rw [Erlang.program.«Elixir.ExVrp.Model:-validate_vehicle_lock_groups/2-fun-1-/2».pure] at checked
  unfold Elixir.ExVrp.Model.«-validate_vehicle_lock_groups/2-fun-1-/3» at checked
  split at checked
  · rename_i group' index' same
    simp at same
    obtain ⟨rfl, rfl⟩ := same
    obtain ⟨empty, emptied, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    split at checked
    · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
    · have nonempty : group ≠ .nil := by
        intro same
        subst same
        simp [Erlang.erlang.«==/2»] at emptied
      obtain ⟨listed, listed_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      split at checked
      · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
        simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
      · have proper : Erlang.erlang.«is_list/1» group = .ok Term.true := by
          simpa using listed_ok
        simp only [pure_bind] at checked
        obtain ⟨all, all_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
        split at checked
        · obtain ⟨_, stringified, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
          simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at stringified
        · have each := all_true all_ok (by simp) proper
          exact ⟨nonempty, within_of_lock_type_indices group each⟩
        · simp at checked
      · simp at checked
    · simp at checked
  · rename_i other
    exact absurd rfl (other group (.integer index))

theorem all_lock_groups_within_of {n : Nat} {count : Int} :
    (groups : Term) →
      AllElems (fun group => ∃ index : Int, ∃ before value, (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_vehicle_lock_groups/2-fun-1-" 2
          #[.integer count])
        #[.tuple #[group, .integer index], before] = .ok value) groups →
      «type_groups_within?/2» groups (.integer count) = .ok Term.true
  | .nil, _ => by simp [«type_groups_within?/2»]
  | .cons group rest, ⟨⟨_, _, _, checked⟩, others⟩ => by
    obtain ⟨nonempty, within⟩ := lock_group_ok checked
    have rest_within := all_lock_groups_within_of rest others
    cases group with
    | cons head tail =>
      unfold «type_groups_within?/2»
      simp [within, rest_within]
    | nil => exact absurd rfl nonempty
    | _ => simp [«within?/3»] at within
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem lock_groups_step {n : Nat} {errors model result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (validated : Elixir.ExVrp.Model.«validate_vehicle_lock_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok result) :
    «lock_groups_within?/1» model = .ok Term.true := by
  cases model with
  | map entries =>
    rw [Term.getMapKeys_single] at structured
    cases struct : Term.mapLookup entries (.atom "__struct__") with
    | none => simp [struct] at structured
    | some name =>
      simp [struct] at structured
      subst structured
      have all := fields_listed listed
      simp only [AllElems] at all
      obtain ⟨_, _, ⟨types, types_found, _⟩, _, _, _, _, _, _, _, _, _,
        ⟨groups, found, groups_listed⟩, _⟩ := all
      unfold Elixir.ExVrp.Model.«validate_vehicle_lock_groups/2» at validated
      simp only [Term.getMapKeys_single, found, Option.toList] at validated
      split at validated
      · rename_i empty
        simp at empty
        subst empty
        unfold «lock_groups_within?/1»
        simp [getMapKeys_two struct found]
      · rename_i nonempty
        simp only [getMapKeys_two found types_found, pure_bind] at validated
        obtain ⟨count, types_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ types_counted
        obtain ⟨indexed, indexed_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨_, reduced, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
        simp only [groups_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
        simp at indexed_ok
        obtain ⟨indexed_listed, carried⟩ := with_index_list_int _ _ _ indexed_ok
        unfold Elixir.Enum.«reduce/3» at reduced
        simp only [indexed_listed, Lynx.Except.guard_ok] at reduced
        have each := carried (foldl_ok _ _ _ _ _ reduced)
        have within := all_lock_groups_within_of groups each
        unfold «lock_groups_within?/1»
        simp only [getMapKeys_two struct found]
        split
        · rename_i nil_groups
          simp at nil_groups
          exact absurd (by rw [nil_groups]) nonempty
        · simp [getMapKeys_three struct found types_found, types_counted, within]
  | _ => simp [Term.getMapKeys] at structured

end Elixir.ExVrp.ModelNativeLawsTest
