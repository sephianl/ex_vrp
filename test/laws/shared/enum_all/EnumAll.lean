module

public import Elixir.Enum

@[expose] public section

namespace Elixir.ExVrp

open Lynx

/-- Every element of a proper list satisfies `p`. -/
def AllElems (p : Term → Prop) : Term → Prop
  | .nil => True
  | .cons head tail => p head ∧ AllElems p tail
  | _ => False

theorem allElems_list (p : Term → Prop) (elements : List Term) :
    AllElems p (Term.list elements) ↔ ∀ x ∈ elements, p x := by
  induction elements <;> simp_all [AllElems]

theorem allElems_mono {p q : Term → Prop} (weaker : ∀ x, p x → q x) {list : Term}
    (all : AllElems p list) : AllElems q list := by
  fun_induction AllElems p list <;> simp_all [AllElems]

/-- What an Elixir condition accepts: anything but `false` and `nil`. -/
def Truthy (value : Term) : Prop := value ≠ .atom "false" ∧ value ≠ .atom "nil"

theorem truthy_not_member {value : Term} (truthy : Truthy value) :
    Term.isMember value [.atom "false", .atom "nil"] ≠ .atom "true" := by
  obtain ⟨not_false, not_nil⟩ := truthy
  intro member
  simp [not_false, not_nil] at member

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

/-- `Enum.all?/2`'s list loop returns `true` when the function returns `true` for every element. -/
theorem predicate_list_of {dispatcher : Dispatcher} {function : Term} :
    (elements : List Term) → (∀ x ∈ elements, dispatcher.pure function #[x] = .ok Term.true) →
    Elixir.Enum.«predicate_list/3» dispatcher (Term.list elements) (.atom "true") function = .ok (.atom "true")
  | [], _ => by simp [Elixir.Enum.«predicate_list/3»]
  | x :: xs, all => by
    unfold Elixir.Enum.«predicate_list/3»
    simp [all x (by simp), Erlang.erlang.«==/2», predicate_list_of xs (fun y mem => all y (by simp [mem]))]

end Elixir.ExVrp
