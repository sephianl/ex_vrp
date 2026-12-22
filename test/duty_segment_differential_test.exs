defmodule ExVrp.DutySegmentDifferentialTest do
  @moduledoc """
  Holds the NIF's duty periods to `ExVrp.Reference.DutySegment`, and checks that merging them is
  associative, as `DutySegment.h` says and the search relies on: a route's prefixes, suffixes
  and every proposal built from them must cost the same duty periods.

  A route is a list of visits, breaks (pauses) and rests. `duty_segment_cost_nif/4` merges it as
  the binary tree a list of splits describes, travelling from the last visit on the left to the
  first on the right, and the model folds the same tree. Times stay below 2^40.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVrp.Native
  alias ExVrp.Reference

  @moduletag :nif_required

  @int_max 9_223_372_036_854_775_807

  defp visit do
    gen all(
          service <- integer(0..120),
          early <- integer(0..2_000),
          width <- one_of([constant(:open), integer(0..2_000)]),
          release <- one_of([constant(0), integer(0..1_000)])
        ) do
      {:visit, {service, 0, early, late(early, width), release}}
    end
  end

  defp late(_early, :open), do: @int_max
  defp late(early, width), do: early + width

  defp pause, do: map(integer(0..90), &{:pause, {&1, 0, 0, @int_max, 0}})

  defp token, do: frequency([{4, visit()}, {1, pause()}, {2, constant(:rest)}])

  defp limit(range), do: one_of([constant(@int_max), integer(range)])

  defp limits do
    gen all(
          {duty, drive, duty_carry_in, drive_carry_in, duty_after_end} <-
            tuple({limit(1..1_500), limit(1..800), integer(0..300), integer(0..300), integer(0..300)}),
          extra <- one_of([constant(0), constant(:infinity), integer(1..600)]),
          count <- frequency([{1, constant(0)}, {3, integer(1..3)}])
        ) do
      {duty, drive, duty_carry_in, drive_carry_in, duty_after_end, reduced(duty, extra), count}
    end
  end

  defp reduced(_duty, :infinity), do: @int_max
  defp reduced(@int_max, _extra), do: @int_max
  defp reduced(duty, extra), do: duty + extra

  defp route do
    gen all(
          tokens <- list_of(token(), min_length: 1, max_length: 14),
          travel <- list_of(integer(0..400), length: length(tokens)),
          splits <- list_of(integer(0..100), length: length(tokens)),
          limits <- limits()
        ) do
      {tokens, travel, splits, limits}
    end
  end

  defp model_cost(tokens, travel, splits, limits) do
    leaves = tokens |> Enum.map_reduce(0, &leaf/2) |> elem(0)
    {segment, _first, _last} = fold(leaves, travel, splits, limits)
    Reference.DutySegment.cost(segment, limits)
  end

  defp leaf({:visit, fields}, visits), do: {{Reference.DutySegment.visit(build(fields)), visits}, visits + 1}
  defp leaf({:pause, fields}, visits), do: {{Reference.DutySegment.pause(build(fields)), nil}, visits}
  defp leaf(:rest, visits), do: {{Reference.DutySegment.rest(), nil}, visits}

  defp build({duration, time_warp, start_early, start_late, release_time}),
    do: Reference.DurationSegment.new(duration, time_warp, start_early, start_late, release_time)

  defp fold([{segment, visit}], _travel, _splits, _limits), do: {segment, visit, visit}

  defp fold(leaves, travel, splits, limits) do
    {split, rest} = next_split(splits)
    {left, right} = Enum.split(leaves, rem(split, length(leaves) - 1) + 1)
    {left_segment, left_first, left_last} = fold(left, travel, rest, limits)
    {right_segment, right_first, right_last} = fold(right, travel, rest, limits)
    edge = travel_between(travel, left_last, right_first)

    {Reference.DutySegment.merge(edge, left_segment, right_segment, limits), left_first || right_first,
     right_last || left_last}
  end

  defp next_split([split | rest]), do: {split, rest}
  defp next_split([]), do: {0, []}

  defp travel_between(_travel, nil, _first), do: 0
  defp travel_between(_travel, _last, nil), do: 0
  defp travel_between(travel, last, _first), do: Enum.at(travel, last)

  defp nif_cost(tokens, travel, splits, limits), do: Native.duty_segment_cost_nif(tokens, travel, splits, limits)

  property "the NIF costs a route's duty periods as the model does" do
    check all({tokens, travel, splits, limits} <- route(), max_runs: 2_000) do
      assert nif_cost(tokens, travel, splits, limits) == model_cost(tokens, travel, splits, limits)
    end
  end

  property "every grouping of a route's merges costs the same duty periods" do
    check all({tokens, travel, splits, limits} <- route(), other <- list_of(integer(0..100)), max_runs: 2_000) do
      assert nif_cost(tokens, travel, splits, limits) == nif_cost(tokens, travel, other, limits)
      assert model_cost(tokens, travel, splits, limits) == model_cost(tokens, travel, other, limits)
    end
  end
end
