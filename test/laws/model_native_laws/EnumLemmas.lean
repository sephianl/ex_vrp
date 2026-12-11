module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- `length/1` returns an integer, and only for a list. -/
theorem length_ok : (list length : Term) → Erlang.erlang.«length/1» list = .ok length →
    (∃ count : Int, length = .integer count) ∧ Erlang.erlang.«is_list/1» list = .ok Term.true
  | .nil, _, returned => by
    simp [Erlang.erlang.«length/1»] at returned
    exact ⟨⟨0, returned.symm⟩, rfl⟩
  | .cons _ tail, _, returned => by
    unfold Erlang.erlang.«length/1» at returned
    cases counted : Erlang.erlang.«length/1» tail with
    | error _ => simp [counted] at returned
    | ok rest =>
      obtain ⟨⟨count, rfl⟩, _⟩ := length_ok tail rest counted
      simp [counted] at returned
      exact ⟨⟨_, returned.symm⟩, rfl⟩
  | .integer _, _, returned | .float _, _, returned | .atom _, _, returned | .reference _, _, returned
  | .function .., _, returned | .pid _, _, returned | .tuple _, _, returned | .map _, _, returned
  | .bitstring .., _, returned => by
    simp [Erlang.erlang.«length/1»] at returned

/-- Every element of a proper list satisfies `p`. -/
def AllElems (p : Term → Prop) : Term → Prop
  | .nil => True
  | .cons head tail => p head ∧ AllElems p tail
  | _ => False

/-- What an Elixir condition accepts: anything but `false` and `nil`. -/
def Truthy (value : Term) : Prop := value ≠ .atom "false" ∧ value ≠ .atom "nil"

/-- `Enum.all?/2` over a list returns `true` only when the function returned a truthy value for
every element. -/
theorem predicate_list_true (dispatcher : Dispatcher) (function : Term) :
    (list : Term) →
      Elixir.Enum.«predicate_list/3» dispatcher list (.atom "true") function = .ok (.atom "true") →
      AllElems (fun element => ∃ value, dispatcher.pure function #[element] = .ok value ∧ Truthy value) list
  | .nil, _ => trivial
  | .cons head tail, returned => by
    unfold Elixir.Enum.«predicate_list/3» at returned
    obtain ⟨verdict, judged, rest⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨value, called, judged⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 judged
    simp only [Lynx.Except.guard_ok] at judged
    split at judged
    · cases judged
      simp [Erlang.erlang.«==/2», Erlang.erlang.«not/1»] at rest
    · rename_i truthy
      cases judged
      simp [Erlang.erlang.«==/2»] at rest
      refine ⟨⟨value, called, ?_, ?_⟩, predicate_list_true dispatcher function tail rest⟩
      all_goals
        intro same
        subst same
        simp at truthy
  | .integer _, returned | .float _, returned | .atom _, returned | .reference _, returned
  | .function .., returned | .pid _, returned | .tuple _, returned | .map _, returned
  | .bitstring .., returned => by
    simp [Elixir.Enum.«predicate_list/3»] at returned

theorem truthy_not_member {value : Term} (truthy : Truthy value) :
    Term.isMember value [.atom "false", .atom "nil"] ≠ .atom "true" := by
  obtain ⟨not_false, not_nil⟩ := truthy
  intro member
  simp [not_false, not_nil] at member

/-- `Enum.all?/2` over a list answers a boolean. -/
theorem predicate_list_boolean (dispatcher : Dispatcher) (function : Term) :
    (list verdict : Term) →
      Elixir.Enum.«predicate_list/3» dispatcher list (.atom "true") function = .ok verdict →
      verdict = .atom "true" ∨ verdict = .atom "false"
  | .nil, _, returned => by
    simp [Elixir.Enum.«predicate_list/3»] at returned
    exact .inl returned.symm
  | .cons head tail, verdict, returned => by
    unfold Elixir.Enum.«predicate_list/3» at returned
    obtain ⟨judgement, judged, rest⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨value, _, judged⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 judged
    simp only [Lynx.Except.guard_ok] at judged
    split at judged
    · cases judged
      simp [Erlang.erlang.«==/2», Erlang.erlang.«not/1»] at rest
      exact .inr rest.symm
    · cases judged
      simp [Erlang.erlang.«==/2»] at rest
      exact predicate_list_boolean dispatcher function tail verdict rest
  | .integer _, _, returned | .float _, _, returned | .atom _, _, returned | .reference _, _, returned
  | .function .., _, returned | .pid _, _, returned | .tuple _, _, returned | .map _, _, returned
  | .bitstring .., _, returned => by
    simp [Elixir.Enum.«predicate_list/3»] at returned

/-- `Enum.all?/2` over a list returns `true` only when the function returned a truthy value for
every element. -/
theorem all_true {dispatcher : Dispatcher} {list function verdict : Term}
    (returned : Elixir.Enum.«all?/2» dispatcher list function = .ok verdict)
    (accepted : Term.isMember verdict [.atom "false", .atom "nil"] ≠ .atom "true")
    (proper : Erlang.erlang.«is_list/1» list = .ok Term.true) :
    AllElems (fun element => ∃ value, dispatcher.pure function #[element] = .ok value ∧ Truthy value) list := by
  unfold Elixir.Enum.«all?/2» at returned
  simp [proper] at returned
  rcases predicate_list_boolean _ _ _ _ returned with accepted' | rejected
  · subst accepted'
    exact predicate_list_true _ _ _ returned
  · subst rejected
    simp at accepted

end Elixir.ExVrp.ModelNativeLawsTest
