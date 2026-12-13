defmodule ExVrp.LoadSegmentLawsTest do
  @moduledoc """
  Lean proofs about `ExVrp.Reference.LoadSegment`, the model of `c_src/ex_vrp/LoadSegment.h`
  that `ExVrp.LoadSegmentDifferentialTest` holds the NIF to.

  The local search scores a move by merging cached segments in whatever grouping the move
  leaves them, so merging must be associative for a move's score to be the cost of the route it
  makes. A well-formed segment, one whose load is at least its delivery and its pickup, as every
  client's is, has the empty segment as identity on both sides, and merging keeps segments
  well-formed. Excess load only grows when a segment is extended at either end by a segment
  that delivers, picks up and carries excess no less than zero; a shipment's delivery is a
  negative pickup, so extending at the front by a segment that drops off a shipment may lower
  it, as it should. Finalising keeps the excess load against a capacity that is not negative.

  The laws are over Elixir integers, which do not overflow: they describe the C++ only where its
  `int64_t` sums stay in range.
  """
  use ExUnit.Case, async: true
  use Lynx.Case, async: true

  alias ExVrp.Reference.LoadSegment

  @moduletag timeout: to_timeout(minute: 5)

  laws "load segment" do
    postlude("load_segment_laws")

    law(merge_is_associative(first, second, third),
      requires: segment?(first) and segment?(second) and segment?(third),
      ensures:
        LoadSegment.merge(LoadSegment.merge(first, second), third) ==
          LoadSegment.merge(first, LoadSegment.merge(second, third)),
      proof: ~LEAN"""
      simp [«merge_is_associative:requires/3»] at requires
      obtain ⟨⟨first_valid, second_valid⟩, third_valid⟩ := requires
      obtain ⟨a, rfl⟩ := segment_shape first first_valid
      obtain ⟨b, rfl⟩ := segment_shape second second_valid
      obtain ⟨c, rfl⟩ := segment_shape third third_valid
      simp [«merge_is_associative:ensures/3», merge_term, merge_assoc]
      """
    )

    law(empty_segment_is_identity(segment),
      requires: well_formed?(segment),
      ensures:
        LoadSegment.merge(LoadSegment.new(0, 0, 0), segment) == segment and
          LoadSegment.merge(segment, LoadSegment.new(0, 0, 0)) == segment,
      proof: ~LEAN"""
      obtain ⟨s, rfl, delivered, picked⟩ := well_formed_shape segment requires
      have left : (Load.mk 0 0 0 0).merge s = s := by
        cases s
        simp only [Load.merge, Load.mk.injEq] at delivered picked ⊢
        omega
      have right : s.merge (Load.mk 0 0 0 0) = s := by
        cases s
        simp only [Load.merge, Load.mk.injEq] at delivered picked ⊢
        omega
      have zero : Elixir.ExVrp.Reference.LoadSegment.«new/3» (.integer 0) (.integer 0) (.integer 0) =
          .ok (Load.mk 0 0 0 0).term := by
        simp [Elixir.ExVrp.Reference.LoadSegment.«new/3», Elixir.ExVrp.Reference.LoadSegment.«new/4»,
          Load.term]
      simp [«empty_segment_is_identity:ensures/1», zero, merge_term, left, right, Lynx.Except.andAlso]
      """
    )

    law(merge_keeps_segments_well_formed(first, second),
      requires: well_formed?(first) and well_formed?(second),
      ensures: well_formed?(LoadSegment.merge(first, second)),
      proof: ~LEAN"""
      obtain ⟨first_valid, second_valid⟩ := (Lynx.Except.andAlso_eq_true _ _ _).mp requires
      obtain ⟨a, rfl, a_delivered, a_picked⟩ := well_formed_shape first first_valid
      obtain ⟨b, rfl, b_delivered, b_picked⟩ := well_formed_shape second second_valid
      simp only [«merge_keeps_segments_well_formed:ensures/2», merge_term]
      simp [«well_formed?/1», «segment?/1», Load.term, Load.merge]
      omega
      """
    )

    law(excess_load_grows_when_extended(first, second, capacity),
      requires: non_negative?(first) and non_negative?(second) and is_integer(capacity),
      ensures:
        LoadSegment.excess_load(LoadSegment.merge(first, second), capacity) >=
          LoadSegment.excess_load(first, capacity) and
          LoadSegment.excess_load(LoadSegment.merge(first, second), capacity) >=
            LoadSegment.excess_load(second, capacity),
      proof: ~LEAN"""
      obtain ⟨segments, capacity_valid⟩ := (Lynx.Except.andAlso_eq_true _ _ _).mp requires
      obtain ⟨first_valid, second_valid⟩ := (Lynx.Except.andAlso_eq_true _ _ _).mp segments
      obtain ⟨a, rfl, a_delivery, a_pickup, a_excess⟩ := non_negative_shape first first_valid
      obtain ⟨b, rfl, b_delivery, b_pickup, b_excess⟩ := non_negative_shape second second_valid
      cases capacity <;> simp at capacity_valid
      rename_i capacity
      simp [«excess_load_grows_when_extended:ensures/3», merge_term, excess_load_term, Load.excessLoad,
        Load.merge]
      omega
      """
    )

    law(finalise_keeps_excess_load(segment, capacity),
      requires: segment?(segment) and is_integer(capacity) and capacity >= 0,
      ensures:
        LoadSegment.excess_load(LoadSegment.finalise(segment, capacity), capacity) ==
          LoadSegment.excess_load(segment, capacity),
      proof: ~LEAN"""
      obtain ⟨rest, capacity_non_negative⟩ := (Lynx.Except.andAlso_eq_true _ _ _).mp requires
      obtain ⟨segment_valid, capacity_valid⟩ := (Lynx.Except.andAlso_eq_true _ _ _).mp rest
      obtain ⟨s, rfl⟩ := segment_shape segment segment_valid
      cases capacity <;> simp at capacity_valid
      rename_i capacity
      simp at capacity_non_negative
      have finalised : Elixir.ExVrp.Reference.LoadSegment.«finalise/2» s.term (.integer capacity) =
          .ok (Load.mk 0 0 0 (s.excessLoad capacity)).term := by
        simp only [Elixir.ExVrp.Reference.LoadSegment.«finalise/2», excess_load_term]
        rfl
      simp [«finalise_keeps_excess_load:ensures/2», finalised, excess_load_term, Load.excessLoad]
      omega
      """
    )
  end

  def segment?({delivery, pickup, load, excess_load}),
    do: is_integer(delivery) and is_integer(pickup) and is_integer(load) and is_integer(excess_load)

  def segment?(_segment), do: false

  def well_formed?({delivery, pickup, load, _excess_load} = segment),
    do: segment?(segment) and load >= delivery and load >= pickup

  def well_formed?(_segment), do: false

  def non_negative?({delivery, pickup, _load, excess_load} = segment),
    do: segment?(segment) and delivery >= 0 and pickup >= 0 and excess_load >= 0

  def non_negative?(_segment), do: false
end
