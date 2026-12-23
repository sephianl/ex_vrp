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
          extra <- raise_by(),
          count <- frequency([{1, constant(0)}, {3, integer(1..3)}]),
          drive_extra <- raise_by(),
          drives <- frequency([{1, constant(0)}, {3, integer(1..2)}])
        ) do
      {duty, drive, duty_carry_in, drive_carry_in, duty_after_end, raised(duty, extra), count,
       raised(drive, drive_extra), drives}
    end
  end

  defp raise_by, do: one_of([constant(0), constant(:infinity), integer(1..600)])

  defp raised(_limit, :infinity), do: @int_max
  defp raised(@int_max, _extra), do: @int_max
  defp raised(limit, extra), do: limit + extra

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

  describe "against a naive fold" do
    # Visits without time windows never wait, so a period's duty is its services, pauses and the
    # travel into its visits, and its driving that travel: the periods can be cut by hand, and
    # every choice of reduced and extended periods tried.

    defp open_visit, do: map(integer(0..400), &{:visit, {&1, 0, 0, @int_max, 0}})

    defp open_token, do: frequency([{4, open_visit()}, {1, pause()}, {2, constant(:rest)}])

    defp open_route do
      gen all(
            tokens <- list_of(open_token(), min_length: 1, max_length: 12),
            travel <- list_of(integer(0..400), length: length(tokens)),
            splits <- list_of(integer(0..100), length: length(tokens)),
            limits <- limits()
          ) do
        {tokens, travel, splits, limits}
      end
    end

    defp naive_periods(tokens, travel) do
      {periods, _visits} = Enum.reduce(tokens, {[{0, 0, false}], 0}, &naive_step(&1, &2, travel))
      Enum.reverse(periods)
    end

    defp naive_step(
           {:visit, {service, _warp, _early, _late, _release}},
           {[{duty, drive, _located} | done], visits},
           travel
         ) do
      edge = travel_into(travel, visits)
      {[{duty + edge + service, drive + edge, true} | done], visits + 1}
    end

    defp naive_step(
           {:pause, {pause, _warp, _early, _late, _release}},
           {[{duty, drive, located} | done], visits},
           _travel
         ), do: {[{duty + pause, drive, located} | done], visits}

    defp naive_step(:rest, {[head], visits}, _travel), do: {[{0, 0, false}, head], visits}
    defp naive_step(:rest, {[{_duty, _drive, false} | _done] = periods, visits}, _travel), do: {periods, visits}
    defp naive_step(:rest, {periods, visits}, _travel), do: {[{0, 0, false} | periods], visits}

    defp travel_into(_travel, 0), do: 0
    defp travel_into(travel, visits), do: Enum.at(travel, visits - 1)

    defp naive_loads(periods, limits) do
      {_duty, _drive, duty_carry_in, drive_carry_in, duty_after_end, _reduced, _count, _extended, _drives} = limits
      last = length(periods) - 1

      periods
      |> Enum.with_index()
      |> Enum.map(fn {{duty, drive, _located}, idx} ->
        {duty + carry(idx == 0, duty_carry_in) + carry(idx == last, duty_after_end),
         drive + carry(idx == 0, drive_carry_in)}
      end)
    end

    defp carry(true, amount), do: amount
    defp carry(false, _amount), do: 0

    defp naive_costs(loads, limits) do
      {_duty, _drive, _duty_carry_in, _drive_carry_in, _duty_after_end, _reduced, count, _extended, drives} = limits
      indices = Enum.to_list(0..(length(loads) - 1))

      for reduced <- subsets(Enum.drop(indices, -1), count), extended <- subsets(indices, drives) do
        loads
        |> Enum.with_index()
        |> Enum.map(fn {load, idx} -> naive_price(load, idx in reduced, idx in extended, limits) end)
        |> Enum.reduce({0, 0}, fn {excess, missing}, {total_excess, total_missing} ->
          {total_excess + excess, total_missing + missing}
        end)
      end
    end

    defp naive_price({on_duty, driving}, reduced?, extended?, limits) do
      {duty, drive, _duty_carry_in, _drive_carry_in, _duty_after_end, reduced, _count, extended, _drives} = limits
      duty_limit = pick(reduced?, reduced, duty)
      drive_limit = pick(extended?, extended, drive)

      needed =
        max(Reference.DutySegment.pieces(on_duty, duty_limit), Reference.DutySegment.pieces(driving, drive_limit))

      {max(on_duty - duty_limit, 0) + max(driving - drive_limit, 0), needed - 1}
    end

    defp pick(true, raised, _plain), do: raised
    defp pick(false, _raised, plain), do: plain

    defp subsets(_list, 0), do: [[]]
    defp subsets([], _count), do: [[]]
    defp subsets([first | rest], count), do: subsets(rest, count) ++ Enum.map(subsets(rest, count - 1), &[first | &1])

    # Each allowance picks its periods by excess alone, so where several choices leave the least
    # excess, the rests priced may be more than the fewest any of them lacks; never on a route
    # some choice makes legal, which lacks none.
    property "leaves the least excess any choice of periods leaves, at a cost some choice has" do
      check all({tokens, travel, splits, limits} <- open_route(), max_runs: 2_000) do
        costs = tokens |> naive_periods(travel) |> naive_loads(limits) |> naive_costs(limits)
        {excess, missing} = cost = nif_cost(tokens, travel, splits, limits)

        assert excess == costs |> Enum.map(&elem(&1, 0)) |> Enum.min()
        assert cost in costs
        assert excess > 0 or missing == 0
      end
    end
  end
end
