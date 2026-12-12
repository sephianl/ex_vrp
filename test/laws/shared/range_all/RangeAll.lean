module

public import Elixir.Range
public import Elixir.Enum
public import EnumAll

@[expose] public section

namespace Elixir.ExVrp

open Lynx

/-- The range `Range.new/3` builds. -/
abbrev rangeTerm (first last step : Int) : Term :=
  .map [(.atom "__struct__", .atom "Elixir.Range"), (.atom "first", .integer first), (.atom "last", .integer last),
    (.atom "step", .integer step)]

theorem range_new (first last step : Int) (nonzero : step ≠ 0) :
    Elixir.Range.«new/3» (.integer first) (.integer last) (.integer step) = .ok (rangeTerm first last step) := by
  simp [Elixir.Range.«new/3», nonzero]

@[simp] theorem range_keys (first last step : Int) :
    Term.getMapKeys [.atom "__struct__", .atom "first", .atom "last", .atom "step"] (rangeTerm first last step) =
      [.atom "Elixir.Range", .integer first, .integer last, .integer step] := by
  simp [Term.getMapKeys]

/-- `Enum.all?/2` over a range of step one accepting means the function accepts every integer in it. -/
theorem predicate_range_all {d : Dispatcher} {function verdict : Term} :
    (n : Nat) → (first last : Int) → last + 1 - first = n →
      Elixir.Enum.«predicate_range/5» d (.integer first) (.integer last) (.integer 1) (.atom "true") function =
        .ok verdict → Truthy verdict →
      ∀ j : Int, first ≤ j → j ≤ last → ∃ w, d.pure function #[.integer j] = .ok w ∧ Truthy w
  | 0, first, last, counted, _, _, j, low, high => by omega
  | n + 1, first, last, counted, returned, truthy, j, low, high => by
    rw [Elixir.Enum.«predicate_range/5».eq_1] at returned
    simp [show first ≤ last by omega, Erlang.erlang.«=:=/2», Erlang.erlang.«or/2»] at returned
    obtain ⟨w, called, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    by_cases accepted : Truthy w
    · simp [accepted.1, accepted.2, Erlang.erlang.«==/2»] at returned
      by_cases same : j = first
      · exact ⟨w, same ▸ called, accepted⟩
      · exact predicate_range_all n (first + 1) last (by omega) returned truthy j (by omega) high
    · have falsy : w = .atom "false" ∨ w = .atom "nil" := by
        by_cases f : w = .atom "false"
        · exact .inl f
        · exact .inr (Classical.byContradiction fun n => accepted ⟨f, n⟩)
      rcases falsy with rfl | rfl <;>
        simp [Erlang.erlang.«==/2», Erlang.erlang.«not/1»] at returned <;>
        subst returned <;> simp [Truthy] at truthy

/-- `Enum.all?/2` over a range of step one accepts when the function returns `true` for every integer
in it. -/
theorem predicate_range_of {d : Dispatcher} {function : Term} :
    (n : Nat) → (first last : Int) → last + 1 - first = n →
      (∀ j : Int, first ≤ j → j ≤ last → d.pure function #[.integer j] = .ok (.atom "true")) →
      Elixir.Enum.«predicate_range/5» d (.integer first) (.integer last) (.integer 1) (.atom "true") function =
        .ok (.atom "true")
  | 0, first, last, counted, _ => by
    rw [Elixir.Enum.«predicate_range/5».eq_1]
    simp [show ¬ first ≤ last by omega, Erlang.erlang.«=:=/2», Erlang.erlang.«or/2»]
  | n + 1, first, last, counted, all => by
    rw [Elixir.Enum.«predicate_range/5».eq_1]
    simp [show first ≤ last by omega, Erlang.erlang.«=:=/2», Erlang.erlang.«or/2», all first (Int.le_refl _)
      (by omega), Erlang.erlang.«==/2»]
    exact predicate_range_of n (first + 1) last (by omega) (fun j low high => all j (by omega) high)

end Elixir.ExVrp
