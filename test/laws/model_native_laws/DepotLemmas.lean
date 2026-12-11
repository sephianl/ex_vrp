module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas
public import ShipmentLemmas
public import GroupLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- `Enum.reject/2` over a list returns a list. -/
theorem reject_list_listed (dispatcher : Dispatcher) (function : Term) :
    (list result : Term) → Elixir.Enum.«reject_list/2» dispatcher list function = .ok result →
      Erlang.erlang.«is_list/1» result = .ok Term.true
  | .nil, _, returned => by
    simp [Elixir.Enum.«reject_list/2»] at returned
    subst returned
    simp [Erlang.erlang.«is_list/1»]
  | .cons head tail, _, returned => by
    unfold Elixir.Enum.«reject_list/2» at returned
    obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp only [Lynx.Except.guard_ok] at returned
    split at returned
    · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      simp at returned
      subst returned
      simp [Erlang.erlang.«is_list/1»]
    · exact reject_list_listed dispatcher function tail _ returned
  | .integer _, _, returned | .float _, _, returned | .atom _, _, returned | .reference _, _, returned
  | .function .., _, returned | .pid _, _, returned | .tuple _, _, returned | .map _, _, returned
  | .bitstring .., _, returned => by
    simp [Elixir.Enum.«reject_list/2»] at returned

/-- `Enum.map/2` of a list is empty only for an empty list. -/
theorem map_nil {dispatcher : Dispatcher} {list function : Term}
    (listed : Erlang.erlang.«is_list/1» list = .ok Term.true)
    (mapped : Elixir.Enum.«map/2» dispatcher list function = .ok .nil) : list = .nil := by
  unfold Elixir.Enum.«map/2» at mapped
  simp only [listed, Lynx.Except.guard_ok] at mapped
  cases list with
  | nil => rfl
  | cons =>
    unfold Elixir.Enum.«-map/2-lists^map/1-/2» at mapped
    obtain ⟨_, _, mapped⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 mapped
    obtain ⟨_, _, mapped⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 mapped
    simp at mapped
  | _ => simp [Erlang.erlang.«is_list/1»] at listed

/-- A term that a one-key pattern finds is a map holding that key. -/
theorem getMapKeys_one_found {term key value : Term}
    (found : Term.getMapKeys [key] term = [value]) :
    ∃ entries, term = .map entries ∧ Term.mapLookup entries key = some value := by
  cases term with
  | map entries =>
    rw [Term.getMapKeys_single] at found
    cases looked : Term.mapLookup entries key <;> simp [looked] at found
    exact ⟨entries, rfl, by simp_all⟩
  | _ => simp [Term.getMapKeys] at found

/-- The vehicle types that a `Enum.with_index/1 |> Enum.reject/2 |> Enum.map/2` check, which
reports any it keeps, finds no fault in: each is accepted by the check. -/
theorem none_rejected {dispatcher : Dispatcher} {types indexed rejected function index_of : Term}
    (types_listed : Erlang.erlang.«is_list/1» types = .ok Term.true)
    (indexed_ok : Elixir.Enum.«with_index/1» dispatcher types = .ok indexed)
    (rejected_ok : Elixir.Enum.«reject/2» dispatcher indexed function = .ok rejected)
    (mapped : Elixir.Enum.«map/2» dispatcher rejected index_of = .ok .nil) :
    AllElems (fun vehicle_type => ∃ index : Int, ∃ verdict,
      dispatcher.pure function #[.tuple #[vehicle_type, .integer index]] = .ok verdict ∧ Truthy verdict) types := by
  unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
  simp only [types_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
  simp at indexed_ok
  obtain ⟨indexed_listed, carried⟩ := with_index_list_int _ _ _ indexed_ok
  unfold Elixir.Enum.«reject/2» at rejected_ok
  simp only [indexed_listed, Lynx.Except.guard_ok] at rejected_ok
  have empty := map_nil (reject_list_listed _ _ _ _ rejected_ok) mapped
  subst empty
  exact carried (reject_list_nil _ _ _ rejected_ok)

theorem depot_check_ok {n : Nat} {vehicle_type verdict : Term} {index count : Int}
    (checked : (Dispatcher.ofTable Erlang.program.fun_table n).pure
      (.function false "Elixir.ExVrp.Model" "-validate_vehicle_depot_indices/2-fun-1-" 1 #[.integer count])
      #[.tuple #[vehicle_type, .integer index]] = .ok verdict)
    (truthy : Truthy verdict) :
    ∃ start stop, Term.getMapKeys [.atom "start_depot"] vehicle_type = [start] ∧
      Term.getMapKeys [.atom "end_depot"] vehicle_type = [stop] ∧
      «index_within?/3» start (.integer 0) (.integer count) = .ok Term.true ∧
      «index_within?/3» stop (.integer 0) (.integer count) = .ok Term.true := by
  simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_vehicle_depot_indices/2-fun-1-/1».pure] at checked
  unfold Elixir.ExVrp.Model.«-validate_vehicle_depot_indices/2-fun-1-/2» at checked
  simp only [] at checked
  obtain ⟨start, field, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  have start_found : Term.getMapKeys [.atom "start_depot"] vehicle_type = [start] := by
    cases keyed : Term.getMapKeys [.atom "start_depot"] vehicle_type with
    | cons value rest =>
      cases rest with
      | nil =>
        simp [keyed] at field
        rw [field]
      | cons => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
    | nil => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
  obtain ⟨start_ok, rest⟩ := andAlso_truthy checked truthy
  obtain ⟨stop, field', rest⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 rest
  have stop_found : Term.getMapKeys [.atom "end_depot"] vehicle_type = [stop] := by
    cases keyed : Term.getMapKeys [.atom "end_depot"] vehicle_type with
    | cons value others =>
      cases others with
      | nil =>
        simp [keyed] at field'
        rw [field']
      | cons => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
    | nil => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
  exact ⟨start, stop, start_found, stop_found, index_within_of_index start_ok (by simp [Truthy]),
    index_within_of_index rest truthy⟩

theorem reload_within_of {depth : Nat} {count : Int} :
    (reloads : Term) →
      AllElems (fun depot => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table depth).pure
        (.function false "Elixir.ExVrp.Model" "-validate_vehicle_reload_depots/2-fun-1-" 1 #[.integer count])
        #[depot] = .ok verdict ∧ Truthy verdict) reloads →
      «within?/3» reloads (.integer 0) (.integer count) = .ok Term.true
  | .nil, _ => by simp [«within?/3»]
  | .cons depot rest, ⟨⟨_, checked, truthy⟩, others⟩ => by
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_vehicle_reload_depots/2-fun-1-/1».pure,
      Elixir.ExVrp.Model.«-validate_vehicle_reload_depots/2-fun-1-/2»] at checked
    simp [«within?/3», index_within_of_index checked truthy, reload_within_of rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem reload_check_ok {n : Nat} {vehicle_type verdict : Term} {index count : Int}
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
      (.function false "Elixir.ExVrp.Model" "-validate_vehicle_reload_depots/2-fun-2-" 1 #[.integer count])
      #[.tuple #[vehicle_type, .integer index]] = .ok verdict)
    (truthy : Truthy verdict) :
    ∃ reloads, Term.getMapKeys [.atom "reload_depots"] vehicle_type = [reloads] ∧
      «within?/3» reloads (.integer 0) (.integer count) = .ok Term.true := by
  rw [Erlang.program.«Elixir.ExVrp.Model:-validate_vehicle_reload_depots/2-fun-2-/1».pure] at checked
  unfold Elixir.ExVrp.Model.«-validate_vehicle_reload_depots/2-fun-2-/2» at checked
  simp only [] at checked
  obtain ⟨reloads, field, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  have found : Term.getMapKeys [.atom "reload_depots"] vehicle_type = [reloads] := by
    cases keyed : Term.getMapKeys [.atom "reload_depots"] vehicle_type with
    | cons value rest =>
      cases rest with
      | nil =>
        simp [keyed] at field
        rw [field]
      | cons => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
    | nil => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
  obtain ⟨listed, rest⟩ := andAlso_truthy checked truthy
  obtain ⟨reloads', field', rest⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 rest
  have same : reloads = reloads' := by simpa [found] using field'
  subst same
  simp only [pure_bind] at rest
  exact ⟨reloads, found, reload_within_of reloads (all_true rest (truthy_not_member truthy) listed)⟩

theorem type_depots_within_of {n : Nat} {count : Int} :
    (types : Term) →
      AllElems (fun vehicle_type => ∃ index : Int, ∃ verdict,
        (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
          (.function false "Elixir.ExVrp.Model" "-validate_vehicle_depot_indices/2-fun-1-" 1 #[.integer count])
          #[.tuple #[vehicle_type, .integer index]] = .ok verdict ∧ Truthy verdict) types →
      AllElems (fun vehicle_type => ∃ index : Int, ∃ verdict,
        (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
          (.function false "Elixir.ExVrp.Model" "-validate_vehicle_reload_depots/2-fun-2-" 1 #[.integer count])
          #[.tuple #[vehicle_type, .integer index]] = .ok verdict ∧ Truthy verdict) types →
      «type_depots_within?/2» types (.integer count) = .ok Term.true
  | .nil, _, _ => by simp [«type_depots_within?/2»]
  | .cons vehicle_type rest, ⟨⟨_, _, depots_checked, depots_truthy⟩, depots_rest⟩,
      ⟨⟨_, _, reloads_checked, reloads_truthy⟩, reloads_rest⟩ => by
    obtain ⟨start, stop, start_found, stop_found, start_within, stop_within⟩ :=
      depot_check_ok depots_checked depots_truthy
    obtain ⟨reloads, reloads_found, reloads_within⟩ := reload_check_ok reloads_checked reloads_truthy
    obtain ⟨entries, rfl, has_start⟩ := getMapKeys_one_found start_found
    rw [Term.getMapKeys_single] at stop_found reloads_found
    cases has_stop : Term.mapLookup entries (.atom "end_depot") <;> simp [has_stop] at stop_found
    cases has_reloads : Term.mapLookup entries (.atom "reload_depots") <;> simp [has_reloads] at reloads_found
    subst stop_found reloads_found
    unfold «type_depots_within?/2»
    simp [getMapKeys_three has_stop has_reloads has_start, start_within, stop_within, reloads_within,
      type_depots_within_of rest depots_rest reloads_rest]
  | .integer _, held, _ | .float _, held, _ | .atom _, held, _ | .reference _, held, _
  | .function .., held, _ | .pid _, held, _ | .tuple _, held, _ | .map _, held, _
  | .bitstring .., held, _ => by simp [AllElems] at held

theorem depot_step {n : Nat} {entries : List (Term × Term)} {depots types errors result : Term}
    (depots_found : Term.mapLookup entries (.atom "depots") = some depots)
    (types_found : Term.mapLookup entries (.atom "vehicle_types") = some types)
    (types_listed : Erlang.erlang.«is_list/1» types = .ok Term.true)
    (validated : Elixir.ExVrp.Model.«validate_vehicle_depot_indices/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors (.map entries) = .ok result) :
    ∃ count : Int, Erlang.erlang.«length/1» depots = .ok (.integer count) ∧
      AllElems (fun vehicle_type => ∃ index : Int, ∃ verdict,
        (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
          (.function false "Elixir.ExVrp.Model" "-validate_vehicle_depot_indices/2-fun-1-" 1 #[.integer count])
          #[.tuple #[vehicle_type, .integer index]] = .ok verdict ∧ Truthy verdict) types := by
  unfold Elixir.ExVrp.Model.«validate_vehicle_depot_indices/2» at validated
  simp only [getMapKeys_two depots_found types_found, pure_bind] at validated
  obtain ⟨count, counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ counted
  obtain ⟨indexed, indexed_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  obtain ⟨rejected, rejected_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  obtain ⟨invalid, mapped, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  split at validated
  · exact ⟨count, counted, none_rejected types_listed indexed_ok rejected_ok mapped⟩
  · obtain ⟨_, inspected, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
    simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at inspected

theorem reload_step {n : Nat} {entries : List (Term × Term)} {depots types errors result : Term}
    (depots_found : Term.mapLookup entries (.atom "depots") = some depots)
    (types_found : Term.mapLookup entries (.atom "vehicle_types") = some types)
    (types_listed : Erlang.erlang.«is_list/1» types = .ok Term.true)
    (validated : Elixir.ExVrp.Model.«validate_vehicle_reload_depots/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors (.map entries) = .ok result) :
    ∃ count : Int, Erlang.erlang.«length/1» depots = .ok (.integer count) ∧
      AllElems (fun vehicle_type => ∃ index : Int, ∃ verdict,
        (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
          (.function false "Elixir.ExVrp.Model" "-validate_vehicle_reload_depots/2-fun-2-" 1 #[.integer count])
          #[.tuple #[vehicle_type, .integer index]] = .ok verdict ∧ Truthy verdict) types := by
  unfold Elixir.ExVrp.Model.«validate_vehicle_reload_depots/2» at validated
  simp only [getMapKeys_two depots_found types_found, pure_bind] at validated
  obtain ⟨count, counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ counted
  obtain ⟨indexed, indexed_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  obtain ⟨rejected, rejected_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  obtain ⟨invalid, mapped, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
  split at validated
  · exact ⟨count, counted, none_rejected types_listed indexed_ok rejected_ok mapped⟩
  · obtain ⟨_, inspected, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
    simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at inspected

theorem vehicle_depots_step {n : Nat} {e12 e13 e14 model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (depots_checked : Elixir.ExVrp.Model.«validate_vehicle_depot_indices/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e12 model = .ok e13)
    (reloads_checked : Elixir.ExVrp.Model.«validate_vehicle_reload_depots/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e13 model = .ok e14) :
    «vehicle_type_depots_within?/1» model = .ok Term.true := by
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
      obtain ⟨_, ⟨depots, depots_found, _⟩, ⟨types, types_found, types_listed⟩, _⟩ := all
      obtain ⟨count, counted, each_depot⟩ := depot_step depots_found types_found types_listed depots_checked
      obtain ⟨count', counted', each_reload⟩ := reload_step depots_found types_found types_listed reloads_checked
      rw [counted] at counted'
      simp at counted'
      subst counted'
      unfold «vehicle_type_depots_within?/1»
      simp [getMapKeys_three struct depots_found types_found, counted,
        type_depots_within_of types each_depot each_reload]
  | _ => simp [Term.getMapKeys] at structured

end Elixir.ExVrp.ModelNativeLawsTest
