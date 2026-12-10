module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

theorem allElems_mono {p q : Term → Prop} (weaker : ∀ x, p x → q x) :
    (list : Term) → AllElems p list → AllElems q list
  | .nil, _ => trivial
  | .cons head tail, ⟨first, rest⟩ => ⟨weaker head first, allElems_mono weaker tail rest⟩
  | .integer _, held | .float _, held | .atom _, held | .reference _, held | .function .., held
  | .pid _, held | .tuple _, held | .map _, held | .bitstring .., held => by simp [AllElems] at held

/-- `Enum.reject/2` over a list leaves nothing only when the function returned a truthy value for
every element. -/
theorem reject_list_nil (dispatcher : Dispatcher) (function : Term) :
    (list : Term) → Elixir.Enum.«reject_list/2» dispatcher list function = .ok .nil →
      AllElems (fun element => ∃ value, dispatcher.pure function #[element] = .ok value ∧ Truthy value) list
  | .nil, _ => trivial
  | .cons head tail, returned => by
    unfold Elixir.Enum.«reject_list/2» at returned
    obtain ⟨value, called, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp only [Lynx.Except.guard_ok] at returned
    split at returned
    · obtain ⟨_, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      simp at returned
    · rename_i truthy
      refine ⟨⟨value, called, ?_, ?_⟩, reject_list_nil dispatcher function tail returned⟩
      all_goals
        intro same
        subst same
        simp at truthy
  | .integer _, returned | .float _, returned | .atom _, returned | .reference _, returned
  | .function .., returned | .pid _, returned | .tuple _, returned | .map _, returned
  | .bitstring .., returned => by
    simp [Elixir.Enum.«reject_list/2»] at returned

theorem map_get_found {key value : Term} {entries : List (Term × Term)}
    (got : Erlang.erlang.«map_get/2» key (.map entries) = .ok value) :
    Term.mapLookup entries key = some value := by
  simp only [Erlang.erlang.«map_get/2»] at got
  change (entries.find? fun entry => Term.equalExact (Term.fuel key entry.1) key entry.1).map Prod.snd = _
  split at got
  · rename_i entry found
    rw [found]
    simp only [Option.map_some] at ⊢
    cases got
    rfl
  · simp at got

/-- Every field `non_list_fields/1` checks holds a list when it finds none that does not. -/
theorem fields_listed {depth : Nat} {entries : List (Term × Term)}
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table depth)
      (.map entries) = .ok .nil) :
    AllElems (fun field => ∃ value, Term.mapLookup entries field = some value ∧
        Erlang.erlang.«is_list/1» value = .ok Term.true)
      (Term.list [.atom "clients", .atom "depots", .atom "vehicle_types", .atom "client_groups",
        .atom "same_vehicle_groups", .atom "shipments", .atom "distance_matrices",
        .atom "duration_matrices", .atom "profiles", .atom "penalties", .atom "forbidden",
        .atom "vehicle_locks"]) := by
  unfold Elixir.ExVrp.Model.«non_list_fields/1» at listed
  simp only [pure_bind] at listed
  unfold Elixir.Enum.«reject/2» at listed
  simp only [Erlang.erlang.«is_list/1», Lynx.Except.guard_ok] at listed
  refine allElems_mono ?_ _ (reject_list_nil _ _ _ listed)
  intro field ⟨verdict, checked, truthy⟩
  simp only [Erlang.program.«Elixir.ExVrp.Model:-non_list_fields/1-fun-0-/1».pure,
    Elixir.ExVrp.Model.«-non_list_fields/1-fun-0-/2»] at checked
  obtain ⟨value, got, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  refine ⟨value, map_get_found got, ?_⟩
  cases value <;> simp [Erlang.erlang.«is_list/1»] at checked ⊢ <;> subst checked <;> simp [Truthy] at truthy

theorem locks_listed {depth : Nat} {model : Term}
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table depth)
      model = .ok .nil) :
    ∀ entries, model = .map entries →
      ∃ locks, Term.mapLookup entries (.atom "vehicle_locks") = some locks ∧
        Erlang.erlang.«is_list/1» locks = .ok Term.true := by
  intro entries same
  subst same
  have all := fields_listed listed
  simp only [AllElems] at all
  exact all.2.2.2.2.2.2.2.2.2.2.2.1

end Elixir.ExVrp.ModelNativeLawsTest
