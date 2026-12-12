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

end Elixir.ExVrp.ModelNativeLawsTest
