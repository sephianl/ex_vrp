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

theorem length_of_properList : (list : Term) → (elements : List Term) → list.properList? = some elements →
    Erlang.erlang.«length/1» list = .ok (.integer elements.length)
  | .nil, elements, proper => by
    simp [Term.properList?] at proper
    subst proper
    rfl
  | .cons _ tail, elements, proper => by
    simp only [Term.properList?] at proper
    cases rest : tail.properList? with
    | none => simp [rest] at proper
    | some others =>
      simp [rest] at proper
      subst proper
      simp [Erlang.erlang.«length/1», length_of_properList tail others rest]
  | .integer _, _, proper | .float _, _, proper | .atom _, _, proper | .reference _, _, proper
  | .function .., _, proper | .pid _, _, proper | .tuple _, _, proper | .map _, _, proper
  | .bitstring .., _, proper => by simp [Term.properList?] at proper

/-- `List.to_tuple/1` of the clients has as many elements as there are clients. -/
theorem tuple_of_clients {clients tuple : Term}
    (made : Erlang.erlang.«list_to_tuple/1» clients = .ok tuple) :
    ∃ count : Int, Erlang.erlang.«tuple_size/1» tuple = .ok (.integer count) ∧
      Erlang.erlang.«length/1» clients = .ok (.integer count) := by
  unfold Erlang.erlang.«list_to_tuple/1» at made
  cases proper : clients.properList? with
  | none => simp [proper] at made
  | some elements =>
    simp only [proper] at made
    split at made
    · cases made
      exact ⟨elements.length, by simp [Erlang.erlang.«tuple_size/1»], length_of_properList clients elements proper⟩
    · simp at made

theorem client_within_of_indices {depth : Nat} {tuple : Term} {first count : Int}
    (sized : Erlang.erlang.«tuple_size/1» tuple = .ok (.integer count)) :
    (clients : Term) →
      AllElems (fun client => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table depth).pure
        (.function false "Elixir.ExVrp.Model" "-validate_client_groups/2-fun-1-" 1
          #[tuple, .integer first]) #[client] = .ok verdict ∧ Truthy verdict) clients →
      «within?/3» clients (.integer first) (.integer (first + count)) = .ok Term.true
  | .nil, _ => by simp [«within?/3»]
  | .cons client rest, ⟨⟨_, checked, truthy⟩, others⟩ => by
    simp [Erlang.program.«Elixir.ExVrp.Model:-validate_client_groups/2-fun-1-/1».pure,
      Elixir.ExVrp.Model.«-validate_client_groups/2-fun-1-/3», sized] at checked
    simp [«within?/3», index_within_of_index checked truthy, client_within_of_indices sized rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

/-- A client group `validate/1` finds no fault in is a non-empty list of client locations. -/
theorem client_group_ok {n : Nat} {tuple group before value : Term} {index first count : Int}
    (sized : Erlang.erlang.«tuple_size/1» tuple = .ok (.integer count))
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
      (.function false "Elixir.ExVrp.Model" "-validate_client_groups/2-fun-4-" 2
        #[.function false "Elixir.ExVrp.Model" "-validate_client_groups/2-fun-1-" 1 #[tuple, .integer first],
          .function false "Elixir.ExVrp.Model" "-validate_client_groups/2-fun-0-" 1 #[tuple, .integer first]])
      #[.tuple #[group, .integer index], before] = .ok value) :
    ∃ clients, Term.getMapKeys [.atom "clients"] group = [clients] ∧ clients ≠ .nil ∧
      «within?/3» clients (.integer first) (.integer (first + count)) = .ok Term.true := by
  rw [Erlang.program.«Elixir.ExVrp.Model:-validate_client_groups/2-fun-4-/2».pure] at checked
  unfold Elixir.ExVrp.Model.«-validate_client_groups/2-fun-4-/4» at checked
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
          obtain ⟨all, all_ok, negated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 faulty_ok
          have accepted : all = .atom "true" := by
            cases all <;> simp [Erlang.erlang.«not/1»] at negated
            rename_i name
            by_cases yes : name = "true"
            · exact congrArg Term.atom yes
            · by_cases no : name = "false" <;> simp_all [Erlang.erlang.«not/1»]
          subst accepted
          rename_i is_list_true
          have proper : Erlang.erlang.«is_list/1» clients = .ok Term.true := by
            rw [listed_ok]
            simp
          have each := all_true all_ok (by simp) proper
          exact ⟨clients, found, nonempty, client_within_of_indices sized clients each⟩
        · simp at faulty_ok
        · simp at faulty_ok
      · simp at checked
    · simp at checked
  · rename_i other
    exact absurd rfl (other group (.integer index))

theorem all_client_groups_within_of {n : Nat} {tuple : Term} {first count : Int}
    (sized : Erlang.erlang.«tuple_size/1» tuple = .ok (.integer count)) :
    (groups : Term) →
      AllElems (fun group => ∃ index : Int, ∃ before value, (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_client_groups/2-fun-4-" 2
          #[.function false "Elixir.ExVrp.Model" "-validate_client_groups/2-fun-1-" 1 #[tuple, .integer first],
            .function false "Elixir.ExVrp.Model" "-validate_client_groups/2-fun-0-" 1 #[tuple, .integer first]])
        #[.tuple #[group, .integer index], before] = .ok value) groups →
      «groups_within?/3» groups (.integer first) (.integer (first + count)) = .ok Term.true
  | .nil, _ => by simp [«groups_within?/3»]
  | .cons group rest, ⟨⟨_, _, _, checked⟩, others⟩ => by
    obtain ⟨clients, found, nonempty, within⟩ := client_group_ok sized checked
    have rest_within := all_client_groups_within_of sized rest others
    cases clients with
    | cons head tail =>
      unfold «groups_within?/3»
      simp [found, within, rest_within]
    | nil => exact absurd rfl nonempty
    | _ => simp [«within?/3»] at within
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem client_groups_step {n : Nat} {errors model result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (validated : Elixir.ExVrp.Model.«validate_client_groups/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok result) :
    «client_groups_within?/1» model = .ok Term.true := by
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
      obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _,
        ⟨groups, found, groups_listed⟩, _⟩ := all
      unfold Elixir.ExVrp.Model.«validate_client_groups/2» at validated
      by_cases empty : groups = .nil
      · subst empty
        unfold «client_groups_within?/1»
        simp [getMapKeys_two struct found]
      · simp only [getMapKeys_two found clients_found] at validated
        split at validated
        · rename_i heads
          simp at heads
          exact absurd heads.1 empty
        simp only [getMapKeys_three found clients_found depots_found] at validated
        simp only [pure_bind] at validated
        obtain ⟨first, depots_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ depots_counted
        obtain ⟨tuple, made, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨count, sized, clients_counted⟩ := tuple_of_clients made
        obtain ⟨indexed, indexed_ok, reduced⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
        simp only [groups_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
        simp at indexed_ok
        obtain ⟨indexed_listed, carried⟩ := with_index_list_int _ _ _ indexed_ok
        unfold Elixir.Enum.«reduce/3» at reduced
        simp only [indexed_listed, Lynx.Except.guard_ok] at reduced
        have each := carried (foldl_ok _ _ _ _ _ reduced)
        have within := all_client_groups_within_of sized groups each
        unfold «client_groups_within?/1»
        simp only [getMapKeys_two struct found]
        split
        · rename_i nil_groups
          simp at nil_groups
          exact absurd nil_groups empty
        · have located : Elixir.ExVrp.Model.«num_locations/1» (.map entries) = .ok (.integer (first + count)) := by
            unfold Elixir.ExVrp.Model.«num_locations/1»
            simp [getMapKeys_three struct clients_found depots_found, depots_counted, clients_counted]
          simp [getMapKeys_three struct found depots_found, depots_counted, located, within]
  | _ => simp [Term.getMapKeys] at structured

end Elixir.ExVrp.ModelNativeLawsTest
