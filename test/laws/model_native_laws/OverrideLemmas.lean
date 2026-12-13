module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas
public import KeepsLemmas
public import MatrixLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- A matrix index the profile check accepts lies below the number of matrices. -/
theorem matrix_within_of {matrix result : Term} {index count : Int}
    (checked : Elixir.ExVrp.Model.«matrix_errors/3» matrix (.integer index) (.integer count) = .ok result) :
    «index_within?/3» matrix (.integer 0) (.integer count) = .ok Term.true := by
  unfold Elixir.ExVrp.Model.«matrix_errors/3» at checked
  cases matrix with
  | integer value =>
    simp [«index_within?/3»]
    by_cases low : 0 ≤ value <;> by_cases high : value ≤ count - 1 <;>
      simp_all [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] <;> omega
  | _ => simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at checked

theorem row_of_of {cells size verdict : Term}
    (checked : Elixir.ExVrp.Matrix.«row?/2» cells size = .ok verdict) (truthy : Truthy verdict) :
    «row_of?/2» cells size = .ok Term.true := by
  unfold Elixir.ExVrp.Matrix.«row?/2» at checked
  unfold «row_of?/2»
  split at checked
  · obtain ⟨_, sized, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨_, scaled, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    simp [sized, scaled, equal_truthy checked truthy]
  · simp only [] at checked ⊢
    obtain ⟨listed, listed_ok⟩ := is_list_ok cells
    rw [listed_ok, Lynx.Except.guard_ok] at checked ⊢
    split at checked
    · obtain ⟨_, lengthed, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      simp [lengthed, equal_truthy checked truthy]
    · simp at checked
      subst checked
      simp [Truthy] at truthy

/-- Override cells the profile check accepts are one row of the matrix, zero on the diagonal. -/
theorem cells_of {depth : Nat} {name cells result : Term} {row index size : Int}
    (checked : Elixir.ExVrp.Model.«override_cell_errors/4» (Dispatcher.ofTable Erlang.program.fun_table depth)
      (.tuple #[name, cells]) (.integer row) (.integer index) (.integer size) = .ok result) :
    «override_cells?/3» (Dispatcher.ofTable Erlang.program.fun_table depth) cells (.integer row) (.integer size) =
      .ok Term.true := by
  unfold Elixir.ExVrp.Model.«override_cell_errors/4» at checked
  obtain ⟨verdict, rowed, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  simp only [Lynx.Except.guard_ok] at checked
  split at checked
  · simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at checked
  · rename_i accepted
    have truthy : Truthy verdict := by
      constructor <;> intro same <;> subst same <;> simp at accepted
    obtain ⟨cell, celled, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    unfold Elixir.ExVrp.Model.«diagonal_cell_errors/3» at checked
    split at checked
    · simp [«override_cells?/3», row_of_of rowed truthy, celled]
    · simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at checked

/-- An override row the profile check accepts is `nil`, or a location with cells it accepts. -/
theorem override_row_of {depth : Nat} {override result : Term} {index size : Int}
    (checked : Elixir.ExVrp.Model.«override_row_errors/3» (Dispatcher.ofTable Erlang.program.fun_table (depth + 1))
      override (.integer index) (.integer size) = .ok result) :
    «override_row_within?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) override (.integer size) =
      .ok Term.true := by
  unfold Elixir.ExVrp.Model.«override_row_errors/3» at checked
  split at checked
  · simp [«override_row_within?/2»]
  · simp only [] at checked
    split at checked
    · rename_i row distances durations _
      cases row with
      | integer value =>
        by_cases low : 0 ≤ value <;> by_cases high : value ≤ size - 1
        · simp [low, high] at checked
          unfold Elixir.Enum.«flat_map/2» at checked
          simp [Erlang.erlang.«is_list/1»] at checked
          have each := flat_map_list_ok _ _ _ _ checked
          simp only [AllElems, Erlang.program.«Elixir.ExVrp.Model:-override_row_errors/3-fun-0-/1».pure,
            Elixir.ExVrp.Model.«-override_row_errors/3-fun-0-/4»] at each
          obtain ⟨⟨_, distances_checked⟩, ⟨_, durations_checked⟩, -⟩ := each
          simp [«override_row_within?/2», «index_within?/3», cells_of distances_checked,
            cells_of durations_checked, low]
          omega
        all_goals simp [low, high, Elixir.String.Chars.«to_string/1»,
          Lynx.Except.cutoff] at checked
      | _ => simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at checked
    · simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at checked

/-- A profile the profile check accepts names a matrix below the number of matrices and an override
row it accepts. -/
theorem profile_of {depth : Nat} {profile result : Term} {index count size : Int}
    (checked : Elixir.ExVrp.Model.«profile_errors/4» (Dispatcher.ofTable Erlang.program.fun_table (depth + 1))
      profile (.integer index) (.integer count) (.integer size) = .ok result) :
    ∃ matrix override, Term.getMapKeys [.atom "matrix", .atom "override_row"] profile = [matrix, override] ∧
      «index_within?/3» matrix (.integer 0) (.integer count) = .ok Term.true ∧
      «override_row_within?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) override (.integer size) =
        .ok Term.true := by
  unfold Elixir.ExVrp.Model.«profile_errors/4» at checked
  simp only [] at checked
  split at checked
  · rename_i matrix override found
    obtain ⟨_, matrix_checked, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨_, override_checked, -⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    exact ⟨matrix, override, found, matrix_within_of matrix_checked, override_row_of override_checked⟩
  · simp [Elixir.String.Chars.«to_string/1», Lynx.Except.cutoff] at checked

theorem all_profiles_of {depth : Nat} {count size : Int} :
    (profiles : Term) →
      AllElems (fun profile => ∃ index : Int, ∃ value, (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_profiles/2-fun-0-" 1 #[.integer count, .integer size])
          #[.tuple #[profile, .integer index]] = .ok value) profiles →
      «all_profiles_within?/3» (Dispatcher.ofTable Erlang.program.fun_table depth) profiles (.integer count)
        (.integer size) = .ok Term.true
  | .nil, _ => by simp [«all_profiles_within?/3»]
  | .cons profile rest, ⟨⟨index, value, checked⟩, others⟩ => by
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_profiles/2-fun-0-/1».pure] at checked
    unfold Elixir.ExVrp.Model.«-validate_profiles/2-fun-0-/3» at checked
    simp only [] at checked
    obtain ⟨matrix, override, found, matrix_within, override_within⟩ := profile_of checked
    have rest_within := all_profiles_of rest others
    unfold «all_profiles_within?/3»
    simp [found, matrix_within, override_within, rest_within]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem profiles_step {depth : Nat} {errors result model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (depth + 2))
      model = .ok .nil)
    (checked : Elixir.ExVrp.Model.«validate_profiles/2»
      (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)) errors model = .ok result) :
    «profiles_within?/1» (Dispatcher.ofTable Erlang.program.fun_table depth) model = .ok Term.true := by
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.Model") := by
    rw [Term.getMapKeys_single] at structured
    cases found : Term.mapLookup entries (.atom "__struct__") <;> simp_all
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨_, _, _, _, _, _, ⟨distances, distances_found, _⟩, ⟨durations, durations_found, _⟩,
    ⟨profiles, profiles_found, profiles_listed⟩, _⟩ := all
  unfold «profiles_within?/1»
  simp only [getMapKeys_two struct profiles_found]
  unfold Elixir.ExVrp.Model.«validate_profiles/2» at checked
  simp only [Term.getMapKeys_single, profiles_found, distances_found, durations_found, Option.toList,
    pure_bind] at checked
  split at checked
  · rename_i empty
    simp at empty
    subst empty
    simp
  · rename_i nonempty
    obtain ⟨first, first_counted, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨second, second_counted, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ first_counted
    obtain ⟨⟨second, rfl⟩, _⟩ := length_ok _ _ second_counted
    obtain ⟨count, least, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨size, located, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨size, rfl⟩ := num_locations_integer located
    obtain ⟨indexed, indexed_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨_, flattened, -⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
    simp only [profiles_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
    simp at indexed_ok
    obtain ⟨indexed_listed, carried⟩ := with_index_list_int _ _ _ indexed_ok
    unfold Elixir.Enum.«flat_map/2» at flattened
    simp only [indexed_listed, Lynx.Except.guard_ok] at flattened
    have each := carried (flat_map_list_ok _ _ _ _ flattened)
    simp only [Erlang.erlang.«min/2_integers», Except.ok.injEq] at least
    subst least
    have within := all_profiles_of profiles each
    split
    · rename_i empty
      simp at empty
      exact absurd (by simp [empty]) nonempty
    · simp [getMapKeys_four struct distances_found durations_found profiles_found, first_counted,
        second_counted, located, within]

end Elixir.ExVrp.ModelNativeLawsTest
