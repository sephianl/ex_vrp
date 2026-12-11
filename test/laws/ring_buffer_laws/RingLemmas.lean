module

public import Elixir.ExVrp.RingBufferLawsTest

@[expose] public section

namespace Elixir.ExVrp.RingBufferLawsTest

open Lynx

/-- `xs` consed onto `tail`, as the accumulator of `List.duplicate/3` builds it. -/
def prepend : List Term → Term → Term
  | [], tail => tail
  | x :: xs, tail => .cons x (prepend xs tail)

@[simp] theorem prepend_nil (xs : List Term) : prepend xs .nil = Term.list xs := by
  induction xs <;> simp_all [prepend]

theorem prepend_replicate_cons (e acc : Term) (n : Nat) :
    prepend (List.replicate n e) (.cons e acc) = .cons e (prepend (List.replicate n e) acc) := by
  induction n with
  | zero => rfl
  | succ n ih => simp [List.replicate_succ, prepend, ih]

theorem duplicate3 (e : Term) : ∀ (n : Nat) (acc : Term),
    Elixir.List.«duplicate/3» (.integer n) e acc = .ok (prepend (List.replicate n e) acc)
  | 0, acc => by rw [Elixir.List.«duplicate/3».eq_def]; simp [prepend]
  | n + 1, acc => by
    rw [Elixir.List.«duplicate/3».eq_def]
    have ih := duplicate3 e n (.cons e acc)
    have pred : ((n + 1 : Nat) : Int) - 1 = (n : Int) := by omega
    split
    · rename_i h
      simp at h
      omega
    · simp [pred, ih, prepend_replicate_cons, List.replicate_succ, prepend]

theorem duplicate2 (e : Term) (n : Nat) :
    Elixir.List.«duplicate/2» e (.integer n) = .ok (Term.list (List.replicate n e)) := by
  simp [Elixir.List.«duplicate/2», Lynx.Except.guard, Lynx.Except.tryWith, duplicate3]


theorem do_replace_at (value : Term) : ∀ (xs : List Term) (i : Nat), i < xs.length →
    Elixir.List.«do_replace_at/3» (Term.list xs) (.integer i) value = .ok (Term.list (xs.set i value))
  | [], i, h => by simp at h
  | x :: xs, 0, _ => by rw [Elixir.List.«do_replace_at/3».eq_def]; simp
  | x :: xs, i + 1, h => by
    have ih := do_replace_at value xs i (by simp at h; omega)
    have pred : ((i + 1 : Nat) : Int) - 1 = (i : Int) := by omega
    rw [Elixir.List.«do_replace_at/3».eq_def]
    split
    · rename_i heq; simp at heq
    · rename_i heq
      simp at heq
      omega
    · rename_i heq _
      simp at heq
      obtain ⟨rfl, rfl⟩ := heq
      simp [pred, ih]
    · rename_i h1 h2 h3
      simp_all

end Elixir.ExVrp.RingBufferLawsTest
