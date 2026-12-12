module

public import Elixir.List

@[expose] public section

namespace Elixir.ExVrp

open Lynx

/-- Consing elements onto the empty list builds the proper list of them. -/
@[simp] theorem foldr_cons_nil (elements : List Term) : elements.foldr Term.cons .nil = Term.list elements := by
  induction elements <;> simp_all

theorem foldr_cons_replicate (element acc : Term) (n : Nat) :
    (List.replicate n element).foldr Term.cons (.cons element acc) =
      .cons element ((List.replicate n element).foldr Term.cons acc) := by
  induction n <;> simp_all [List.replicate_succ]

/-- `List.duplicate/3` puts `n` copies of the element in front of its accumulator. -/
theorem list_duplicate_acc (element : Term) (n : Nat) (acc : Term) :
    Elixir.List.«duplicate/3» (.integer n) element acc =
      .ok ((List.replicate n element).foldr Term.cons acc) := by
  induction n generalizing acc with
  | zero => rw [Elixir.List.«duplicate/3».eq_def]; simp
  | succ n ih =>
    rw [Elixir.List.«duplicate/3».eq_def]
    split
    · rename_i zero
      simp at zero
      omega
    · simp [ih, foldr_cons_replicate, List.replicate_succ]

/-- `List.duplicate/2` of a natural count is that many copies of the element. -/
theorem list_duplicate (element : Term) (n : Nat) :
    Elixir.List.«duplicate/2» element (.integer n) = .ok (Term.list (List.replicate n element)) := by
  simp [Elixir.List.«duplicate/2», list_duplicate_acc]

end Elixir.ExVrp
