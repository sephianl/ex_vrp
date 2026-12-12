module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas
public import ShipmentLemmas
public import ProfileLemmas
public import KeepsLemmas
public import MatrixLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

theorem costs_of :
    (row : Term) →
      AllElems (fun cost => ∃ verdict, Elixir.ExVrp.Model.«non_neg_integer?/1» cost = .ok verdict ∧
        Truthy verdict) row →
      «costs?/1» row = .ok Term.true
  | .nil, _ => by simp [«costs?/1»]
  | .cons cost rest, ⟨⟨verdict, checked, truthy⟩, others⟩ => by
    unfold Elixir.ExVrp.Model.«non_neg_integer?/1» at checked
    obtain ⟨integer, natural⟩ := andAlso_truthy checked truthy
    have natural : Erlang.erlang.«>=/2» cost (.integer 0) = .ok Term.true := by
      unfold Erlang.erlang.«>=/2» at natural ⊢
      split at natural <;> simp_all [Truthy, Term.false]
    simp [«costs?/1», integer, natural, costs_of rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem penalty_rows_of {depth : Nat} {size : Int} :
    (rows : Term) →
      AllElems (fun row => ∃ verdict, Elixir.ExVrp.Model.«-validate_penalty_shape/2-fun-0-/2» (.integer size) row =
        .ok verdict ∧ Truthy verdict) rows →
      AllElems (fun row => ∃ verdict, Elixir.ExVrp.Model.«-validate_penalty_values/2-fun-0-/1»
        (Dispatcher.ofTable Erlang.program.fun_table depth) row = .ok verdict ∧ Truthy verdict) rows →
      «penalty_rows?/2» rows (.integer size) = .ok Term.true
  | .nil, _, _ => by simp [«penalty_rows?/2»]
  | .cons row rest, ⟨⟨shape, shaped, shape_truthy⟩, shapes⟩, ⟨⟨value, valued, value_truthy⟩, values⟩ => by
    unfold Elixir.ExVrp.Model.«-validate_penalty_shape/2-fun-0-/2» at shaped
    obtain ⟨listed, shaped⟩ := andAlso_truthy shaped shape_truthy
    obtain ⟨count, counted, compared⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 shaped
    unfold Elixir.ExVrp.Model.«-validate_penalty_values/2-fun-0-/1» at valued
    simp only [pure_bind] at valued
    have costs := all_true valued (truthy_not_member value_truthy) listed
    simp only [Erlang.program.«Elixir.ExVrp.Model:non_neg_integer?/1».pure] at costs
    simp [«penalty_rows?/2», listed, counted, equal_truthy compared shape_truthy, costs_of row costs,
      penalty_rows_of rest shapes values]
  | .integer _, held, _ | .float _, held, _ | .atom _, held, _ | .reference _, held, _
  | .function .., held, _ | .pid _, held, _ | .tuple _, held, _ | .map _, held, _
  | .bitstring .., held, _ => by simp [AllElems] at held

theorem penalties_step {n : Nat} {errors model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (checked : Elixir.ExVrp.Model.«validate_penalties/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok .nil) :
    «penalties_within?/1» model = .ok Term.true := by
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.Model") := by
    rw [Term.getMapKeys_single] at structured
    cases found : Term.mapLookup entries (.atom "__struct__") <;> simp_all
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨_, _, ⟨types, types_found, _⟩, _, _, _, ⟨distances, distances_found, _⟩, _, ⟨profiles, profiles_found, _⟩,
    ⟨penalties, penalties_found, penalties_listed⟩, _⟩ := all
  unfold «penalties_within?/1»
  simp only [getMapKeys_two struct penalties_found]
  unfold Elixir.ExVrp.Model.«validate_penalties/2» at checked
  simp only [Term.getMapKeys_single, penalties_found, Option.toList, pure_bind] at checked
  split at checked
  · rename_i empty
    simp at empty
    subst empty
    simp
  · rename_i nonempty
    obtain ⟨counted, counted_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨shaped, shaped_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨valued, valued_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain rfl := depot_zero_keeps _ _ _ _ checked rfl
    obtain rfl := penalty_values_keeps _ _ _ _ valued_ok rfl
    obtain rfl := penalty_shape_keeps _ _ _ _ shaped_ok rfl
    unfold Elixir.ExVrp.Model.«validate_per_profile_count/4» at counted_ok
    obtain ⟨expected, expected_ok, counted_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted_ok
    obtain ⟨count, count_ok, counted_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted_ok
    obtain ⟨verdict, compared, counted_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted_ok
    have matched : Erlang.erlang.«==/2» count expected = .ok Term.true := by
      rw [compared]
      split at counted_ok
      · iterate 3 (obtain ⟨_, _, counted_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 counted_ok)
        simp at counted_ok
      · rfl
      · simp at counted_ok
    unfold Elixir.ExVrp.Model.«validate_penalty_shape/2» at shaped_ok
    obtain ⟨size, located, shaped_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 shaped_ok
    obtain ⟨size, rfl⟩ := num_locations_integer located
    simp only [Term.getMapKeys_single, penalties_found, Option.toList, pure_bind] at shaped_ok
    obtain ⟨shape, shape_ok, shaped_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 shaped_ok
    simp only [Lynx.Except.guard_ok] at shaped_ok
    split at shaped_ok
    · simp at shaped_ok
    rename_i shape_accepted
    unfold Elixir.ExVrp.Model.«validate_penalty_values/2» at valued_ok
    simp only [Term.getMapKeys_single, penalties_found, Option.toList, pure_bind] at valued_ok
    obtain ⟨value, value_ok, valued_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 valued_ok
    simp only [Lynx.Except.guard_ok] at valued_ok
    split at valued_ok
    · simp at valued_ok
    rename_i value_accepted
    have shapes := all_true shape_ok shape_accepted penalties_listed
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_penalty_shape/2-fun-0-/1».pure] at shapes
    have values := all_true value_ok value_accepted penalties_listed
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_penalty_values/2-fun-0-/1».pure] at values
    have rows := penalty_rows_of penalties shapes values
    have counted : «penalty_count?/1» (.map entries) = .ok Term.true := by
      unfold «penalty_count?/1»
      simp only [getMapKeys_two struct distances_found, getMapKeys_two struct penalties_found]
      split
      · rfl
      · rename_i matrices_nonempty
        have nonempty : distances ≠ .nil := by
          intro same
          subst same
          exact matrices_nonempty rfl
        rw [profile_count_agrees (dispatcher := Dispatcher.ofTable Erlang.program.fun_table (n + 1)) struct
          profiles_found distances_found types_found nonempty]
        simp [count_ok, expected_ok, matched]
    split
    · rename_i empty
      simp at empty
      exact absurd (by simp [empty]) nonempty
    · simp [counted, located, rows]

end Elixir.ExVrp.ModelNativeLawsTest
