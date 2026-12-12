module

public import Elixir.ExVrp.RingBufferLawsTest

@[expose] public section

namespace Elixir.ExVrp.RingBufferLawsTest

open Lynx

theorem do_replace_at (value : Term) : ∀ (xs : List Term) (i : Nat), i < xs.length →
    Elixir.List.«do_replace_at/3» (Term.list xs) (.integer i) value = .ok (Term.list (xs.set i value))
  | [], i, h => by simp at h
  | x :: xs, 0, _ => by rw [Elixir.List.«do_replace_at/3».eq_def]; simp
  | x :: xs, i + 1, h => by
    have ih := do_replace_at value xs i (by simp at h; omega)
    rw [Elixir.List.«do_replace_at/3».eq_def]
    split
    · rename_i heq; simp at heq
    · rename_i heq
      simp at heq
      omega
    · rename_i heq _
      simp at heq
      obtain ⟨rfl, rfl⟩ := heq
      simp [ih]
    · simp_all

end Elixir.ExVrp.RingBufferLawsTest
