module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumAll

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- `length/1` returns an integer, and only for a list. -/
theorem length_ok (list length : Term) (returned : Erlang.erlang.«length/1» list = .ok length) :
    (∃ count : Int, length = .integer count) ∧ Erlang.erlang.«is_list/1» list = .ok Term.true := by
  obtain ⟨elements, rfl, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp returned
  exact ⟨⟨_, rfl⟩, by simp⟩

/-- `Enum.with_index/1` pairs each element with an integer index. -/
theorem with_index_list_int {p : Term → Prop} :
    (list : Term) → (offset : Int) → (result : Term) →
      Elixir.Enum.«with_index_list/2» list (.integer offset) = .ok result →
      Erlang.erlang.«is_list/1» result = .ok Term.true ∧
      (AllElems p result → AllElems (fun element => ∃ index : Int, p (.tuple #[element, .integer index])) list)
  | .nil, _, _, returned => by
    simp [Elixir.Enum.«with_index_list/2»] at returned
    subst returned
    exact ⟨by simp [Erlang.erlang.«is_list/1»], fun _ => trivial⟩
  | .cons head tail, offset, _, returned => by
    unfold Elixir.Enum.«with_index_list/2» at returned
    obtain ⟨next, nexted, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp at nexted
    subst nexted
    obtain ⟨rest, rest_ok, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp at returned
    subst returned
    obtain ⟨_, carried⟩ := with_index_list_int tail (offset + 1) rest rest_ok
    exact ⟨by simp [Erlang.erlang.«is_list/1»], fun ⟨first, others⟩ => ⟨⟨offset, first⟩, carried others⟩⟩
  | .integer _, _, _, returned | .float _, _, _, returned | .atom _, _, _, returned
  | .reference _, _, _, returned | .function .., _, _, returned | .pid _, _, _, returned
  | .tuple _, _, _, returned | .map _, _, _, returned | .bitstring .., _, _, returned => by
    simp [Elixir.Enum.«with_index_list/2»] at returned

end Elixir.ExVrp.ModelNativeLawsTest
