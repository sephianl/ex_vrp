defmodule ExVrp.DurationSegmentLawsTest do
  @moduledoc """
  Lean proofs about `ExVrp.Reference.DurationSegment`, the model of
  `c_src/ex_vrp/DurationSegment.h` that `ExVrp.DurationSegmentDifferentialTest` holds the NIF to.

  The local search scores a move by merging cached segments in whatever grouping the move
  leaves them, so merging must be associative for a move's score to be the cost of the route it
  makes. It is wherever `merge` shifts the second segment's latest start exactly
  (`shifts_exactly?/3`). Where that shift would pass `INT64_MAX` the C++ keeps the unshifted
  latest start rather than `INT64_MAX`, and merging is then not associative; the differential
  test pins a counterexample. Reaching it takes a segment that warps back in time while its own
  latest start stays open, which no segment built from clients, depots and vehicles does.

  Time warp is never negative while its fields are not, a longer maximum duration never adds
  time warp, and a merge adds up the drive of its parts and its edge while never lowering their
  duration or time warp.

  The laws are over Elixir integers, which do not overflow: they describe the C++ only where its
  `int64_t` sums stay in range.
  """
  use ExUnit.Case, async: true
  use Lynx.Case, async: true

  alias ExVrp.Reference.DurationSegment

  @int_max 9_223_372_036_854_775_807

  laws "duration segment" do
    postlude("duration_segment_laws")

    law(merge_is_associative(first_edge, second_edge, first, second, third),
      requires:
        is_integer(first_edge) and is_integer(second_edge) and segment?(first) and segment?(second) and
          segment?(third) and shifts_exactly?(first_edge, first, second) and
          shifts_exactly?(second_edge, second, third) and
          shifts_exactly?(second_edge, DurationSegment.merge(first_edge, first, second), third) and
          shifts_exactly?(first_edge, first, DurationSegment.merge(second_edge, second, third)),
      ensures:
        DurationSegment.merge(second_edge, DurationSegment.merge(first_edge, first, second), third) ==
          DurationSegment.merge(first_edge, first, DurationSegment.merge(second_edge, second, third)),
      proof: ~LEAN"""
      obtain ⟨rest, right_exact⟩ := andAlso_ok_true requires
      obtain ⟨rest, left_exact⟩ := andAlso_ok_true rest
      obtain ⟨rest, second_exact⟩ := andAlso_ok_true rest
      obtain ⟨rest, first_exact⟩ := andAlso_ok_true rest
      obtain ⟨rest, third_valid⟩ := andAlso_ok_true rest
      obtain ⟨rest, second_valid⟩ := andAlso_ok_true rest
      obtain ⟨edges, first_valid⟩ := andAlso_ok_true rest
      obtain ⟨first_edge_valid, second_edge_valid⟩ := andAlso_ok_true edges
      obtain ⟨first_edge, rfl⟩ := integer_shape first_edge first_edge_valid
      obtain ⟨second_edge, rfl⟩ := integer_shape second_edge second_edge_valid
      obtain ⟨a, rfl⟩ := segment_shape first first_valid
      obtain ⟨b, rfl⟩ := segment_shape second second_valid
      obtain ⟨c, rfl⟩ := segment_shape third third_valid
      simp only [merge_term, shifts_exactly_term, bind, Except.bind] at first_exact second_exact left_exact right_exact
      simp [«merge_is_associative:ensures/5», merge_term,
        merge_assoc first_edge second_edge a b c (holds first_exact) (holds second_exact) (holds left_exact)
          (holds right_exact)]
      """
    )

    law(time_warp_is_never_negative(segment, max_duration),
      requires: segment?(segment) and is_integer(max_duration) and warps_forward?(segment),
      ensures: DurationSegment.time_warp(segment, max_duration) >= 0,
      proof: ~LEAN"""
      obtain ⟨rest, warps⟩ := andAlso_ok_true requires
      obtain ⟨segment_valid, max_valid⟩ := andAlso_ok_true rest
      obtain ⟨s, rfl⟩ := segment_shape segment segment_valid
      obtain ⟨max_duration, rfl⟩ := integer_shape max_duration max_valid
      have warps := warps_forward_term s ▸ warps
      simp [«time_warp_is_never_negative:ensures/2», time_warp_term, Dur.timeWarp'] at warps ⊢
      omega
      """
    )

    law(a_longer_max_duration_never_adds_time_warp(segment, shorter, longer),
      requires: segment?(segment) and is_integer(shorter) and is_integer(longer) and shorter <= longer,
      ensures: DurationSegment.time_warp(segment, longer) <= DurationSegment.time_warp(segment, shorter),
      proof: ~LEAN"""
      obtain ⟨rest, ordered⟩ := andAlso_ok_true requires
      obtain ⟨rest, longer_valid⟩ := andAlso_ok_true rest
      obtain ⟨segment_valid, shorter_valid⟩ := andAlso_ok_true rest
      obtain ⟨s, rfl⟩ := segment_shape segment segment_valid
      obtain ⟨shorter, rfl⟩ := integer_shape shorter shorter_valid
      obtain ⟨longer, rfl⟩ := integer_shape longer longer_valid
      simp at ordered
      simp [«a_longer_max_duration_never_adds_time_warp:ensures/3», time_warp_term, Dur.timeWarp']
      split <;> split <;> omega
      """
    )

    law(merge_adds_up_drive_and_never_drops_duration_or_time_warp(edge, first, second),
      requires: is_integer(edge) and segment?(first) and segment?(second),
      ensures: adds_up?(edge, first, second, DurationSegment.merge(edge, first, second)),
      proof: ~LEAN"""
      obtain ⟨rest, second_valid⟩ := andAlso_ok_true requires
      obtain ⟨edge_valid, first_valid⟩ := andAlso_ok_true rest
      obtain ⟨edge, rfl⟩ := integer_shape edge edge_valid
      obtain ⟨a, rfl⟩ := segment_shape first first_valid
      obtain ⟨b, rfl⟩ := segment_shape second second_valid
      simp only [«merge_adds_up_drive_and_never_drops_duration_or_time_warp:ensures/3», merge_term, bind,
        Except.bind]
      simp [«adds_up?/4», Dur.term, Dur.merge, Dur.arrival]
      constructor <;> split <;> omega
      """
    )
  end

  def segment?(
        {duration, time_warp, start_early, start_late, release_time, cum_duration, cum_time_warp, prev_end_late, drive}
      ) do
    is_integer(duration) and is_integer(time_warp) and is_integer(start_early) and is_integer(start_late) and
      is_integer(release_time) and is_integer(cum_duration) and is_integer(cum_time_warp) and
      is_integer(prev_end_late) and is_integer(drive)
  end

  def segment?(_segment), do: false

  def warps_forward?(
        {_duration, time_warp, _start_early, _start_late, _release_time, _cum_duration, cum_time_warp, _prev_end_late,
         _drive}
      ), do: time_warp >= 0 and cum_time_warp >= 0

  def adds_up?(
        edge,
        {duration, time_warp, _start_early, _start_late, _release_time, _cum_duration, _cum_time_warp, _prev_end_late,
         drive},
        {next_duration, next_time_warp, _next_start_early, _next_start_late, _next_release_time, _next_cum_duration,
         _next_cum_time_warp, _next_prev_end_late, next_drive},
        {merged_duration, merged_time_warp, _merged_start_early, _merged_start_late, _merged_release_time,
         _merged_cum_duration, _merged_cum_time_warp, _merged_prev_end_late, merged_drive}
      ) do
    merged_drive == drive + next_drive + edge and merged_duration >= duration + next_duration + edge and
      merged_time_warp >= time_warp + next_time_warp
  end

  def shifts_exactly?(
        edge,
        {duration, time_warp, _start_early, _start_late, _release_time, _cum_duration, _cum_time_warp, _prev_end_late,
         _drive},
        {_next_duration, _next_time_warp, _next_start_early, next_start_late, _next_release_time, _next_cum_duration,
         _next_cum_time_warp, _next_prev_end_late, _next_drive}
      ), do: duration - time_warp + edge > next_start_late - @int_max
end
