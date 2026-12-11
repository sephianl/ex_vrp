module

public import Elixir.ExVrp.LoadSegmentLawsTest

@[expose] public section

namespace Elixir.ExVrp.LoadSegmentLawsTest

open Lynx

/-- The fields of `LoadSegment.h`: `{delivery, pickup, load, excess_load}`. -/
structure Load where
  delivery : Int
  pickup : Int
  load : Int
  excess : Int

def Load.term (s : Load) : Term :=
  .tuple #[.integer s.delivery, .integer s.pickup, .integer s.load, .integer s.excess]

/-- Equations (9)–(11) of Vidal et al. (2014), as `LoadSegment::merge` computes them. -/
def Load.merge (a b : Load) : Load :=
  ⟨a.delivery + b.delivery, a.pickup + b.pickup, max (a.load + b.delivery) (b.load + a.pickup),
    a.excess + b.excess⟩

def Load.excessLoad (s : Load) (capacity : Int) : Int := s.excess + max (s.load - capacity) 0

theorem max_integers (x y : Int) :
    Erlang.erlang.«max/2» (.integer x) (.integer y) = .ok (.integer (max x y)) := by
  by_cases le : y ≤ x
  · simp [Erlang.erlang.«max/2», Int.isGE_compare, le, Int.max_eq_left le]
  · simp [Erlang.erlang.«max/2», Int.isGE_compare, le, Int.max_eq_right (by omega : x ≤ y)]

theorem andAlso_ok_true {left right : Except Exception Term} {badbool : Bool}
    (both : Lynx.Except.andAlso left right badbool = .ok (.atom "true")) :
    left = .ok (.atom "true") ∧ right = .ok (.atom "true") := by
  rcases left with exception | value
  · simp at both
  · rw [Lynx.Except.andAlso_eq] at both
    simp only [bind, Except.bind] at both
    split at both <;> simp_all

theorem segment_shape (x : Term) (valid : «segment?/1» x = .ok (.atom "true")) :
    ∃ s : Load, x = s.term := by
  unfold «segment?/1» at valid
  split at valid
  · rename_i d p l e
    cases d <;> simp at valid
    cases p <;> simp at valid
    cases l <;> simp at valid
    cases e <;> simp at valid
    rename_i d p l e
    exact ⟨⟨d, p, l, e⟩, rfl⟩
  · simp at valid

theorem well_formed_shape (x : Term) (valid : «well_formed?/1» x = .ok (.atom "true")) :
    ∃ s : Load, x = s.term ∧ s.delivery ≤ s.load ∧ s.pickup ≤ s.load := by
  unfold «well_formed?/1» at valid
  split at valid
  · obtain ⟨both, picked⟩ := andAlso_ok_true valid
    obtain ⟨valid, delivered⟩ := andAlso_ok_true both
    obtain ⟨s, shape⟩ := segment_shape _ valid
    simp only [Load.term, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at shape
    obtain ⟨rfl, rfl, rfl, rfl⟩ := shape
    simp at delivered picked
    exact ⟨s, rfl, delivered, picked⟩
  · simp at valid

theorem non_negative_shape (x : Term) (valid : «non_negative?/1» x = .ok (.atom "true")) :
    ∃ s : Load, x = s.term ∧ 0 ≤ s.delivery ∧ 0 ≤ s.pickup ∧ 0 ≤ s.excess := by
  unfold «non_negative?/1» at valid
  split at valid
  · obtain ⟨rest, excess⟩ := andAlso_ok_true valid
    obtain ⟨rest, picked⟩ := andAlso_ok_true rest
    obtain ⟨valid, delivered⟩ := andAlso_ok_true rest
    obtain ⟨s, shape⟩ := segment_shape _ valid
    simp only [Load.term, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at shape
    obtain ⟨rfl, rfl, rfl, rfl⟩ := shape
    simp at delivered picked excess
    exact ⟨s, rfl, delivered, picked, excess⟩
  · simp at valid

theorem merge_term (a b : Load) :
    Elixir.ExVrp.Reference.LoadSegment.«merge/2» a.term b.term = .ok (a.merge b).term := by
  simp [Load.term, Load.merge, Elixir.ExVrp.Reference.LoadSegment.«merge/2», max_integers]

theorem excess_load_term (s : Load) (capacity : Int) :
    Elixir.ExVrp.Reference.LoadSegment.«excess_load/2» s.term (.integer capacity) =
      .ok (.integer (s.excessLoad capacity)) := by
  simp [Load.term, Load.excessLoad, Elixir.ExVrp.Reference.LoadSegment.«excess_load/2», max_integers]

theorem merge_assoc (a b c : Load) : (a.merge b).merge c = a.merge (b.merge c) := by
  simp only [Load.merge, Load.mk.injEq]
  omega

end Elixir.ExVrp.LoadSegmentLawsTest
