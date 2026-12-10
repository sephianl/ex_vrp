module

public import Elixir.ExVrp.DurationSegmentLawsTest

@[expose] public section

namespace Elixir.ExVrp.DurationSegmentLawsTest

open Lynx

/-- `INT64_MAX`, the `std::numeric_limits<Duration>::max()` the C++ guards against. -/
def intMax : Int := 9223372036854775807

/-- The fields of `DurationSegment.h`, in the order of the model's tuple. -/
structure Dur where
  duration : Int
  timeWarp : Int
  startEarly : Int
  startLate : Int
  releaseTime : Int
  cumDuration : Int
  cumTimeWarp : Int
  prevEndLate : Int
  drive : Int

def Dur.term (s : Dur) : Term :=
  .tuple #[.integer s.duration, .integer s.timeWarp, .integer s.startEarly, .integer s.startLate,
    .integer s.releaseTime, .integer s.cumDuration, .integer s.cumTimeWarp, .integer s.prevEndLate,
    .integer s.drive]

/-- When we arrive at the second segment, relative to the start of the first. -/
def Dur.arrival (edge : Int) (a : Dur) : Int := a.duration - a.timeWarp + edge

/-- `DurationSegment::merge`, ternary for ternary. -/
def Dur.merge (edge : Int) (a b : Dur) : Dur :=
  let arrival := a.arrival edge
  let addedTimeWarp := if a.startEarly + arrival > b.startLate then a.startEarly + arrival - b.startLate else 0
  let addedWait := if b.startEarly - arrival > a.startLate then b.startEarly - arrival - a.startLate else 0
  let secondLate := if arrival > b.startLate - intMax then b.startLate - arrival else intMax
  ⟨a.duration + b.duration + edge + addedWait, a.timeWarp + b.timeWarp + addedTimeWarp,
    max a.startEarly (b.startEarly - arrival) - addedWait, min a.startLate secondLate + addedTimeWarp,
    max a.releaseTime b.releaseTime, a.cumDuration + b.cumDuration, a.cumTimeWarp + b.cumTimeWarp,
    a.prevEndLate, a.drive + b.drive + edge⟩

theorem max_integers (x y : Int) :
    Erlang.erlang.«max/2» (.integer x) (.integer y) = .ok (.integer (max x y)) := by
  by_cases le : y ≤ x
  · simp [Erlang.erlang.«max/2», Int.isGE_compare, le, Int.max_eq_left le]
  · simp [Erlang.erlang.«max/2», Int.isGE_compare, le, Int.max_eq_right (by omega : x ≤ y)]

theorem min_integers (x y : Int) :
    Erlang.erlang.«min/2» (.integer x) (.integer y) = .ok (.integer (min x y)) := by
  by_cases le : x ≤ y
  · simp [Erlang.erlang.«min/2», Int.isLE_compare, le, Int.min_eq_left le]
  · simp [Erlang.erlang.«min/2», Int.isLE_compare, le, Int.min_eq_right (by omega : y ≤ x)]

theorem excess_integers (x y : Int) :
    Elixir.ExVrp.Reference.DurationSegment.«excess/2» (.integer x) (.integer y) =
      .ok (.integer (if x > y then x - y else 0)) := by
  by_cases over : y < x <;> simp [Elixir.ExVrp.Reference.DurationSegment.«excess/2», over]

theorem shifted_integers (late arrival : Int) :
    Elixir.ExVrp.Reference.DurationSegment.«shifted_start_late/2» (.integer late) (.integer arrival) =
      .ok (.integer (if arrival > late - intMax then late - arrival else intMax)) := by
  unfold intMax
  by_cases exact : late - 9223372036854775807 < arrival <;>
    simp [Elixir.ExVrp.Reference.DurationSegment.«shifted_start_late/2», exact]

theorem andAlso_ok_true {left right : Except Exception Term} {badbool : Bool}
    (both : Lynx.Except.andAlso left right badbool = .ok (.atom "true")) :
    left = .ok (.atom "true") ∧ right = .ok (.atom "true") := by
  rcases left with exception | value
  · simp at both
  · rw [Lynx.Except.andAlso_eq] at both
    simp only [bind, Except.bind] at both
    split at both <;> simp_all

theorem holds {p : Prop} [Decidable p]
    (valid : (Except.ok (if p then Term.atom "true" else .atom "false") : Except Exception Term) =
      .ok (.atom "true")) : p := by
  by_cases p <;> simp_all

theorem integer_shape (x : Term) (valid : Erlang.erlang.«is_integer/1» x = .ok (.atom "true")) :
    ∃ n : Int, x = .integer n := by
  cases x <;> simp at valid ⊢

theorem segment_shape (x : Term) (valid : «segment?/1» x = .ok (.atom "true")) :
    ∃ s : Dur, x = s.term := by
  unfold «segment?/1» at valid
  split at valid
  · rename_i d tw se sl r cd ctw pel dr
    cases d <;> simp at valid
    cases tw <;> simp at valid
    cases se <;> simp at valid
    cases sl <;> simp at valid
    cases r <;> simp at valid
    cases cd <;> simp at valid
    cases ctw <;> simp at valid
    cases pel <;> simp at valid
    cases dr <;> simp at valid
    rename_i d tw se sl r cd ctw pel dr
    exact ⟨⟨d, tw, se, sl, r, cd, ctw, pel, dr⟩, rfl⟩
  · simp at valid

theorem merge_term (edge : Int) (a b : Dur) :
    Elixir.ExVrp.Reference.DurationSegment.«merge/3» (.integer edge) a.term b.term =
      .ok (Dur.merge edge a b).term := by
  simp [Dur.term, Dur.merge, Dur.arrival, Elixir.ExVrp.Reference.DurationSegment.«merge/3», excess_integers,
    shifted_integers, max_integers, min_integers]

def Dur.startEarlyAt (s : Dur) : Int := max s.startEarly s.releaseTime

/-- `DurationSegment::duration`. -/
def Dur.total (s : Dur) : Int := s.cumDuration + s.duration + max (s.startEarlyAt - s.prevEndLate) 0

/-- `DurationSegment::timeWarp`. -/
def Dur.timeWarp' (s : Dur) (maxDuration : Int) : Int :=
  s.cumTimeWarp + s.timeWarp + max (s.releaseTime - s.startLate) 0 +
    (if s.total - (s.cumTimeWarp + s.timeWarp) > maxDuration then
      s.total - (s.cumTimeWarp + s.timeWarp) - maxDuration else 0)

theorem time_warp_term (s : Dur) (maxDuration : Int) :
    Elixir.ExVrp.Reference.DurationSegment.«time_warp/2» s.term (.integer maxDuration) =
      .ok (.integer (s.timeWarp' maxDuration)) := by
  simp [Dur.term, Dur.timeWarp', Dur.total, Dur.startEarlyAt, Elixir.ExVrp.Reference.DurationSegment.«time_warp/2»,
    Elixir.ExVrp.Reference.DurationSegment.«duration/1», Elixir.ExVrp.Reference.DurationSegment.«start_early/1»,
    excess_integers, max_integers]

theorem warps_forward_term (s : Dur) :
    «warps_forward?/1» s.term = Lynx.Except.andAlso (.ok (if 0 ≤ s.timeWarp then .atom "true" else .atom "false"))
      (.ok (if 0 ≤ s.cumTimeWarp then .atom "true" else .atom "false")) true := by
  simp [Dur.term, «warps_forward?/1»]

theorem bounded_term (s : Dur) :
    «bounded?/1» s.term =
      .ok (if s.startEarly ≤ intMax ∧ s.startLate ≤ intMax then .atom "true" else .atom "false") := by
  unfold intMax
  by_cases early : s.startEarly ≤ 9223372036854775807 <;>
    by_cases late : s.startLate ≤ 9223372036854775807 <;>
    simp [Dur.term, «bounded?/1», early, late]

theorem excess_eq (p q : Int) : (if p > q then p - q else 0) = max (p - q) 0 := by
  split <;> omega

/-- Below `INT64_MAX`, `merge` is Vidal's concatenation, written with `max` and `min` only: the
    latest start it saturates at `INT64_MAX` is then never the smaller one. -/
theorem merge_exact (edge : Int) (a b : Dur) (bounded : a.startLate ≤ intMax) :
    Dur.merge edge a b =
      ⟨a.duration + b.duration + edge + max (b.startEarly - a.arrival edge - a.startLate) 0,
        a.timeWarp + b.timeWarp + max (a.startEarly + a.arrival edge - b.startLate) 0,
        max a.startEarly (b.startEarly - a.arrival edge) - max (b.startEarly - a.arrival edge - a.startLate) 0,
        min a.startLate (b.startLate - a.arrival edge) + max (a.startEarly + a.arrival edge - b.startLate) 0,
        max a.releaseTime b.releaseTime, a.cumDuration + b.cumDuration, a.cumTimeWarp + b.cumTimeWarp,
        a.prevEndLate, a.drive + b.drive + edge⟩ := by
  unfold Dur.merge
  simp only [excess_eq]
  congr 1
  unfold intMax at *
  split <;> omega

theorem merge_start_late_bounded (edge : Int) (a b : Dur) (early : a.startEarly ≤ intMax)
    (late : a.startLate ≤ intMax) : (Dur.merge edge a b).startLate ≤ intMax := by
  rw [merge_exact _ _ _ late]
  simp only [Dur.arrival]
  unfold intMax at *
  omega

set_option maxHeartbeats 0 in
theorem merge_assoc (firstEdge secondEdge : Int) (a b c : Dur)
    (early : a.startEarly ≤ intMax) (late : a.startLate ≤ intMax) (next_late : b.startLate ≤ intMax) :
    Dur.merge secondEdge (Dur.merge firstEdge a b) c = Dur.merge firstEdge a (Dur.merge secondEdge b c) := by
  rw [merge_exact firstEdge a (Dur.merge secondEdge b c) late,
    merge_exact secondEdge (Dur.merge firstEdge a b) c (merge_start_late_bounded firstEdge a b early late),
    merge_exact firstEdge a b late, merge_exact secondEdge b c next_late]
  obtain ⟨ad, atw, ase, asl, ar, acd, actw, apel, adr⟩ := a
  obtain ⟨bd, btw, bse, bsl, br, bcd, bctw, bpel, bdr⟩ := b
  obtain ⟨cd, ctw, cse, csl, cr, ccd, cctw, cpel, cdr⟩ := c
  simp only [Dur.arrival, Dur.mk.injEq]
  refine ⟨?d, ?tw, ?se, ?sl, Int.max_assoc _ _ _, ?cd, ?ctw, trivial, ?dr⟩
  case d => omega
  case tw => omega
  case se => omega
  case sl => omega
  case cd => omega
  case ctw => omega
  case dr => omega

end Elixir.ExVrp.DurationSegmentLawsTest
