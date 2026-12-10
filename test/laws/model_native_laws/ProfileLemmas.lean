module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas
public import ShipmentLemmas
public import GroupLemmas
public import DepotLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

theorem profile_check_ok {n : Nat} {vehicle_type verdict : Term} {index count : Int}
    (checked : (Dispatcher.ofTable Erlang.program.fun_table n).pure
      (.function false "Elixir.ExVrp.Model" "-validate_vehicle_profiles/2-fun-1-" 1 #[.integer count])
      #[.tuple #[vehicle_type, .integer index]] = .ok verdict)
    (truthy : Truthy verdict) :
    ∃ profile, Term.getMapKeys [.atom "profile"] vehicle_type = [profile] ∧
      «index_within?/3» profile (.integer 0) (.integer count) = .ok Term.true := by
  simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_vehicle_profiles/2-fun-1-/1».pure] at checked
  unfold Elixir.ExVrp.Model.«-validate_vehicle_profiles/2-fun-1-/2» at checked
  simp only [] at checked
  obtain ⟨profile, field, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  have found : Term.getMapKeys [.atom "profile"] vehicle_type = [profile] := by
    cases keyed : Term.getMapKeys [.atom "profile"] vehicle_type with
    | cons value rest =>
      cases rest with
      | nil =>
        simp [keyed] at field
        rw [field]
      | cons => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
    | nil => cases vehicle_type <;> simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]
  exact ⟨profile, found, index_within_of_index checked truthy⟩

theorem type_profiles_within_of {n : Nat} {count : Int} :
    (types : Term) →
      AllElems (fun vehicle_type => ∃ index : Int, ∃ verdict,
        (Dispatcher.ofTable Erlang.program.fun_table n).pure
          (.function false "Elixir.ExVrp.Model" "-validate_vehicle_profiles/2-fun-1-" 1 #[.integer count])
          #[.tuple #[vehicle_type, .integer index]] = .ok verdict ∧ Truthy verdict) types →
      «type_profiles_within?/2» types (.integer count) = .ok Term.true
  | .nil, _ => by simp [«type_profiles_within?/2»]
  | .cons vehicle_type rest, ⟨⟨_, _, checked, truthy⟩, others⟩ => by
    obtain ⟨profile, found, within⟩ := profile_check_ok checked truthy
    unfold «type_profiles_within?/2»
    simp [found, within, type_profiles_within_of rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

/-- The test's profile count is `num_profiles/1` for a model with distance matrices. -/
theorem profile_count_agrees {dispatcher : Dispatcher} {entries : List (Term × Term)}
    {profiles matrices types : Term}
    (struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.Model"))
    (profiles_found : Term.mapLookup entries (.atom "profiles") = some profiles)
    (matrices_found : Term.mapLookup entries (.atom "distance_matrices") = some matrices)
    (types_found : Term.mapLookup entries (.atom "vehicle_types") = some types)
    (matrices_nonempty : matrices ≠ .nil) :
    «profile_count/1» (.map entries) = Elixir.ExVrp.Model.«num_profiles/1» dispatcher (.map entries) := by
  unfold «profile_count/1» Elixir.ExVrp.Model.«num_profiles/1»
  simp only [getMapKeys_two struct profiles_found, getMapKeys_two struct matrices_found,
    getMapKeys_two matrices_found types_found, Term.getMapKeys_single, profiles_found, matrices_found,
    Option.toList]
  cases profiles with
  | cons => rfl
  | _ =>
    cases matrices with
    | nil => exact absurd rfl matrices_nonempty
    | _ => rfl

theorem vehicle_profiles_step {n : Nat} {e14 e15 model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (validated : Elixir.ExVrp.Model.«validate_vehicle_profiles/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) e14 model = .ok e15) :
    «vehicle_type_profiles_within?/1» model = .ok Term.true := by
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
      obtain ⟨_, _, ⟨types, types_found, types_listed⟩, _, _, _, ⟨matrices, matrices_found, _⟩, _,
        ⟨profiles, profiles_found, _⟩, _⟩ := all
      by_cases empty : matrices = .nil
      · subst empty
        unfold «vehicle_type_profiles_within?/1»
        simp [getMapKeys_two struct matrices_found]
      · unfold Elixir.ExVrp.Model.«validate_vehicle_profiles/2» at validated
        simp only [Term.getMapKeys_single, matrices_found, types_found, Option.toList] at validated
        split at validated
        · rename_i heads
          simp at heads
          exact absurd heads empty
        · simp only [pure_bind] at validated
          obtain ⟨count, counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨indexed, indexed_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨rejected, rejected_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          obtain ⟨invalid, mapped, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
          split at validated
          · have agrees := profile_count_agrees (dispatcher := Dispatcher.ofTable Erlang.program.fun_table (n + 1))
              struct profiles_found matrices_found types_found empty
            rw [counted] at agrees
            have integer : ∃ k : Int, count = .integer k := by
              unfold «profile_count/1» at agrees
              simp only [getMapKeys_two struct profiles_found, getMapKeys_two struct matrices_found] at agrees
              cases profiles <;> simp at agrees <;> exact (length_ok _ _ agrees).1
            obtain ⟨k, rfl⟩ := integer
            have each := none_rejected types_listed indexed_ok rejected_ok mapped
            unfold «vehicle_type_profiles_within?/1»
            simp only [getMapKeys_two struct matrices_found]
            split
            · rename_i heads
              simp at heads
              exact absurd heads empty
            · simp [getMapKeys_two struct types_found, agrees, type_profiles_within_of types each]
          · obtain ⟨_, inspected, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
            simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at inspected
  | _ => simp [Term.getMapKeys] at structured

end Elixir.ExVrp.ModelNativeLawsTest
