module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import FieldLemmas
public import GroupLemmas
public import ClientGroupLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- `Enum.reject/2` over a list returns a proper list. -/
theorem reject_list_list (dispatcher : Dispatcher) (function : Term) :
    (list result : Term) → Elixir.Enum.«reject_list/2» dispatcher list function = .ok result →
      ∃ elements, result = Term.list elements
  | .nil, _, returned => by
    simp [Elixir.Enum.«reject_list/2»] at returned
    subst returned
    exact ⟨[], rfl⟩
  | .cons head tail, result, returned => by
    unfold Elixir.Enum.«reject_list/2» at returned
    obtain ⟨value, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp only [Lynx.Except.guard_ok] at returned
    split at returned
    · obtain ⟨rest, rest_ok, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      obtain ⟨elements, rfl⟩ := reject_list_list dispatcher function tail rest rest_ok
      simp at returned
      subst returned
      exact ⟨head :: elements, rfl⟩
    · exact reject_list_list dispatcher function tail result returned
  | .integer _, _, returned | .float _, _, returned | .atom _, _, returned | .reference _, _, returned
  | .function .., _, returned | .pid _, _, returned | .tuple _, _, returned | .map _, _, returned
  | .bitstring .., _, returned => by
    simp [Elixir.Enum.«reject_list/2»] at returned

/-- A client the membership check accepts has a `:group`, and it names no group or one below the
number of groups. -/
theorem group_named_of {d : Dispatcher} {groups client location verdict : Term} {count : Int}
    (sized : Erlang.erlang.«tuple_size/1» groups = .ok (.integer count))
    (checked : Elixir.ExVrp.Model.«-validate_client_group_membership/2-fun-1-/2» d groups
      (.tuple #[client, location]) = .ok verdict)
    (truthy : Truthy verdict) :
    ∃ group, Term.getMapKeys [.atom "group"] client = [group] ∧
      «group_named?/2» group (.integer count) = .ok Term.true := by
  unfold Elixir.ExVrp.Model.«-validate_client_group_membership/2-fun-1-/2» at checked
  cases keys : Term.getMapKeys [.atom "group"] client with
  | nil =>
    obtain ⟨e, remote⟩ : ∃ e, Erlang.elixir_erl_pass.«no_parens_remote/2» client (.atom "group") =
        .ok (.tuple #[.atom "error", e]) := by
      cases client <;> simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]
    simp [keys, remote] at checked
  | cons group more =>
    have single : more = [] := by
      simpa [keys] using Term.getMapKeys_arity [.atom "group"] client (by simp [keys])
    subst single
    refine ⟨group, rfl, ?_⟩
    simp [keys] at checked
    unfold Elixir.ExVrp.Model.«listed_in_its_group?/3» at checked
    unfold «group_named?/2»
    split at checked
    · first | rfl | simp
    · obtain ⟨size, size_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      rw [sized] at size_ok
      cases size_ok
      cases indexed : Elixir.ExVrp.Model.«index?/3» group (.integer 0) (.integer count) with
      | error e => simp [indexed] at checked
      | ok index_verdict =>
        have index_truthy : Truthy index_verdict := by
          rw [Lynx.Except.andAlso_eq, indexed] at checked
          simp only [Lynx.Except.ok_bind] at checked
          split at checked
          · simp [Truthy]
          · cases checked
            simp [Truthy] at truthy
          · simp at checked
        split
        · simp_all
        · exact index_within_of_index indexed index_truthy

theorem groups_named_of {depth : Nat} {groups : Term} {count : Int}
    (sized : Erlang.erlang.«tuple_size/1» groups = .ok (.integer count)) :
    (clients : Term) →
      AllElems (fun client => ∃ index : Int, ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table (depth + 1)).pure
        (.function false "Elixir.ExVrp.Model" "-validate_client_group_membership/2-fun-1-" 1 #[groups])
        #[.tuple #[client, .integer index]] = .ok verdict ∧ Truthy verdict) clients →
      «groups_named?/2» clients (.integer count) = .ok Term.true
  | .nil, _ => by simp [«groups_named?/2»]
  | .cons client rest, ⟨⟨_, verdict, checked, truthy⟩, others⟩ => by
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_client_group_membership/2-fun-1-/1».pure] at checked
    obtain ⟨group, keys, named⟩ := group_named_of sized checked truthy
    unfold «groups_named?/2»
    simp [keys, named, groups_named_of sized rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem membership_step {n : Nat} {errors model result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (validated : Elixir.ExVrp.Model.«validate_client_group_membership/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok result) :
    «client_groups_named?/1» model = .ok Term.true := by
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
      obtain ⟨⟨clients, clients_found, clients_listed⟩, ⟨depots, depots_found, _⟩, _,
        ⟨groups, groups_found, _⟩, _⟩ := all
      unfold Elixir.ExVrp.Model.«validate_client_group_membership/2» at validated
      simp only [getMapKeys_three groups_found clients_found depots_found] at validated
      obtain ⟨tuple, made, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      obtain ⟨count, sized, groups_counted⟩ := tuple_of_clients made
      obtain ⟨first, depots_counted, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ depots_counted
      obtain ⟨indexed, indexed_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      unfold Elixir.Enum.«with_index/2» at indexed_ok
      simp only [clients_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
      simp at indexed_ok
      obtain ⟨indexed_listed, carried⟩ := with_index_list_int _ _ _ indexed_ok
      simp only [pure_bind] at validated
      obtain ⟨rejected, rejected_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      unfold Elixir.Enum.«reject/2» at rejected_ok
      simp only [indexed_listed, Lynx.Except.guard_ok] at rejected_ok
      obtain ⟨invalid, mapped, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
      obtain ⟨kept, rfl⟩ := reject_list_list _ _ _ _ rejected_ok
      have empty : kept = [] := by
        cases kept with
        | nil => rfl
        | cons r rs =>
          exfalso
          unfold Elixir.Enum.«map/2» at mapped
          simp [Elixir.Enum.«-map/2-lists^map/1-/2»] at mapped
          repeat (obtain ⟨_, _, mapped⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 mapped)
          cases mapped
          simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at validated
      subst empty
      have each := carried (reject_list_nil _ _ _ rejected_ok)
      unfold «client_groups_named?/1»
      simp [getMapKeys_three struct groups_found clients_found, groups_counted, groups_named_of sized clients each]
  | _ => simp [Term.getMapKeys] at structured

end Elixir.ExVrp.ModelNativeLawsTest
