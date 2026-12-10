defmodule ExVrp.Reference.DurationSegment do
  @moduledoc """
  The duration segment of `c_src/ex_vrp/DurationSegment.h` in pure Elixir, field for field and
  branch for branch, so that Lynx can prove its laws in Lean and the NIF can be fuzzed against
  it.

  A segment is the tuple of the nine C++ fields, `{duration, time_warp, start_early,
  start_late, release_time, cum_duration, cum_time_warp, prev_end_late, drive}`. The C++ guards
  two computations against `int64_t` overflow, the second segment's latest start in `merge/3`
  and `end_late/1`, and the model keeps both guards as written. Everywhere else the C++ wraps
  around past `INT64_MAX`, where Elixir integers keep counting, so the model agrees with the NIF
  only on segments whose other sums stay within 64 bits.
  """

  @int_max 9_223_372_036_854_775_807

  @type t ::
          {integer(), integer(), integer(), integer(), integer(), integer(), integer(), integer(), integer()}

  @spec new(integer(), integer(), integer(), integer(), integer(), integer(), integer(), integer()) :: t()
  def new(
        duration,
        time_warp,
        start_early,
        start_late,
        release_time,
        cum_duration \\ 0,
        cum_time_warp \\ 0,
        prev_end_late \\ @int_max
      ) do
    {duration, time_warp, start_early, start_late, release_time, cum_duration, cum_time_warp, prev_end_late, 0}
  end

  @spec merge(integer(), t(), t()) :: t()
  def merge(
        edge_duration,
        {duration, time_warp, start_early, start_late, release_time, cum_duration, cum_time_warp, prev_end_late, drive},
        {next_duration, next_time_warp, next_start_early, next_start_late, next_release_time, next_cum_duration,
         next_cum_time_warp, _next_prev_end_late, next_drive}
      ) do
    at_next = duration - time_warp + edge_duration
    added_time_warp = excess(start_early + at_next, next_start_late)
    added_wait = excess(next_start_early - at_next, start_late)

    {duration + next_duration + edge_duration + added_wait, time_warp + next_time_warp + added_time_warp,
     max(start_early, next_start_early - at_next) - added_wait,
     min(start_late, shifted_start_late(next_start_late, at_next)) + added_time_warp,
     max(release_time, next_release_time), cum_duration + next_cum_duration, cum_time_warp + next_cum_time_warp,
     prev_end_late, drive + next_drive + edge_duration}
  end

  @spec duration(t()) :: integer()
  def duration(
        {duration, _time_warp, _start_early, _start_late, _release_time, cum_duration, _cum_time_warp, prev_end_late,
         _drive} = segment
      ) do
    cum_duration + duration + max(start_early(segment) - prev_end_late, 0)
  end

  @spec time_warp(t(), integer()) :: integer()
  def time_warp(
        {_duration, time_warp, _start_early, start_late, release_time, _cum_duration, cum_time_warp, _prev_end_late,
         _drive} = segment,
        max_duration \\ @int_max
      ) do
    total_time_warp = cum_time_warp + time_warp

    total_time_warp + max(release_time - start_late, 0) +
      excess(duration(segment) - total_time_warp, max_duration)
  end

  @spec drive(t()) :: integer()
  def drive(
        {_duration, _time_warp, _start_early, _start_late, _release_time, _cum_duration, _cum_time_warp, _prev_end_late,
         drive}
      ), do: drive

  @spec drive_excess(t(), integer()) :: integer()
  def drive_excess(segment, max_drive), do: excess(drive(segment), max_drive)

  @spec start_early(t()) :: integer()
  def start_early(
        {_duration, _time_warp, start_early, _start_late, release_time, _cum_duration, _cum_time_warp, _prev_end_late,
         _drive}
      ), do: max(start_early, release_time)

  @spec start_late(t()) :: integer()
  def start_late(
        {_duration, _time_warp, _start_early, start_late, release_time, _cum_duration, _cum_time_warp, _prev_end_late,
         _drive}
      ), do: max(start_late, release_time)

  @spec end_early(t()) :: integer()
  def end_early(segment), do: start_early(segment) + trip_net_duration(segment)

  @spec end_late(t()) :: integer()
  def end_late(segment), do: saturated_end_late(start_late(segment), trip_net_duration(segment))

  @spec prev_end_late(t()) :: integer()
  def prev_end_late(
        {_duration, _time_warp, _start_early, _start_late, _release_time, _cum_duration, _cum_time_warp, prev_end_late,
         _drive}
      ), do: prev_end_late

  @spec release_time(t()) :: integer()
  def release_time(
        {_duration, _time_warp, _start_early, _start_late, release_time, _cum_duration, _cum_time_warp, _prev_end_late,
         _drive}
      ), do: release_time

  @spec slack(t()) :: integer()
  def slack(segment) do
    min(start_late(segment) - start_early(segment), max(prev_end_late(segment) - release_time(segment), 0))
  end

  @spec finalise_front(t()) :: t()
  def finalise_front(
        {duration, time_warp, start_early, start_late, _release_time, _cum_duration, _cum_time_warp, _prev_end_late,
         drive} = segment
      ) do
    release = new(0, 0, start_early(segment), start_late(segment), 0)
    merge(0, release, {duration, time_warp, start_early, start_late, 0, 0, 0, @int_max, drive})
  end

  @spec finalise_back(t()) :: t()
  def finalise_back(
        {_duration, _time_warp, _start_early, _start_late, _release_time, cum_duration, cum_time_warp, prev_end_late,
         _drive} = segment
      ) do
    finalised = merge(0, new(0, 0, 0, prev_end_late, 0), finalise_front(segment))

    {0, 0, end_early(finalised), @int_max, end_early(finalised), cum_duration + duration(finalised),
     cum_time_warp + time_warp(finalised), end_late(finalised), drive(finalised)}
  end

  defp trip_net_duration(
         {_duration, _time_warp, _start_early, _start_late, _release_time, cum_duration, cum_time_warp, _prev_end_late,
          _drive} = segment
       ) do
    duration(segment) - cum_duration - (time_warp(segment) - cum_time_warp)
  end

  defp excess(value, limit) when value > limit, do: value - limit
  defp excess(_value, _limit), do: 0

  defp shifted_start_late(start_late, at) when at > start_late - @int_max, do: start_late - at
  defp shifted_start_late(start_late, _at), do: start_late

  defp saturated_end_late(start_late, net_duration) when net_duration > @int_max - start_late, do: @int_max
  defp saturated_end_late(start_late, net_duration), do: start_late + net_duration
end
