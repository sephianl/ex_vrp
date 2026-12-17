defmodule ExVrp.DurationSegmentDifferentialTest do
  @moduledoc """
  Holds the NIF's duration segments to `ExVrp.Reference.DurationSegment`, the model whose merge
  `ExVrp.DurationSegmentLawsTest` proves associative.

  Routes are built as the search builds them: a vehicle's segment at each end, clients and
  reload depots in between, and an edge duration between every two. The search scores a move
  from cached prefixes and suffixes, so every grouping of a trip's merges must agree, and a
  multi-trip route folded forwards through `finalise_back/1` (as `durBefore` is) must cost what
  it costs folded backwards through `finalise_front/1` (as `durAfter` and proposals are). A
  reload depot, with its service and time window, opens the trip after it in both folds: forwards
  the trip before it ends on arrival there and is finalised before the depot joins the next.

  Times stay below 2^40, where the C++'s `int64_t` sums cannot overflow, but for latest starts
  left open at `INT64_MAX`. The last test pins how the C++ wraps around past it.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVrp.DurationSegment
  alias ExVrp.Reference

  @moduletag :nif_required

  @int_max 9_223_372_036_854_775_807
  @horizon 1_099_511_627_776

  defp scale, do: member_of([5, 60, 1_000, @horizon])

  defp late(early, horizon), do: one_of([constant(@int_max), map(integer(0..horizon), &(early + &1))])

  defp client(horizon) do
    gen all(
          service <- integer(0..min(horizon, 600)),
          early <- integer(0..horizon),
          late <- late(early, horizon),
          release <- one_of([constant(0), integer(0..horizon)])
        ) do
      {:client, {service, 0, early, late, release}}
    end
  end

  defp vehicle(horizon) do
    gen all(early <- integer(0..horizon), late <- late(early, 2 * horizon)) do
      {:vehicle, {0, 0, early, late, 0}}
    end
  end

  defp depot(horizon) do
    gen all(
          service <- integer(0..min(horizon, 600)),
          early <- one_of([constant(0), integer(0..horizon)]),
          late <- late(early, horizon)
        ) do
      {:depot, {service, 0, early, late, 0}}
    end
  end

  defp route(stop) do
    gen all(
          horizon <- scale(),
          vehicle <- vehicle(horizon),
          stops <- list_of(stop.(horizon), min_length: 1, max_length: 7),
          edges <- list_of(integer(0..horizon), length: length(stops) + 1)
        ) do
      {[vehicle | stops] ++ [vehicle], edges}
    end
  end

  defp trip, do: route(&client/1)

  defp multi_trip, do: route(fn horizon -> frequency([{3, client(horizon)}, {1, depot(horizon)}]) end)

  defp build(module, {_kind, {duration, time_warp, start_early, start_late, release_time}}),
    do: module.new(duration, time_warp, start_early, start_late, release_time)

  defp observe(module, segment) do
    %{
      duration: module.duration(segment),
      time_warp: module.time_warp(segment),
      start_early: module.start_early(segment),
      start_late: module.start_late(segment),
      end_early: module.end_early(segment),
      end_late: module.end_late(segment),
      prev_end_late: module.prev_end_late(segment),
      release_time: module.release_time(segment),
      slack: module.slack(segment),
      drive: module.drive(segment)
    }
  end

  defp fold_left(module, [first | rest], edges) do
    edges
    |> Enum.zip(rest)
    |> Enum.reduce(first, fn {edge, segment}, merged ->
      module.merge(edge, merged, segment)
    end)
  end

  defp fold_tree(_module, [segment], [], _splits), do: segment

  defp fold_tree(module, segments, edges, [split | splits]) do
    at = rem(split, length(segments) - 1) + 1
    {left, right} = Enum.split(segments, at)
    {left_edges, [edge | right_edges]} = Enum.split(edges, at - 1)
    module.merge(edge, fold_tree(module, left, left_edges, splits), fold_tree(module, right, right_edges, splits))
  end

  defp fold_forward(module, stops, edges) do
    [first | rest] = Enum.map(stops, &build(module, &1))
    kinds = stops |> Enum.drop(1) |> Enum.map(&elem(&1, 0))

    [edges, rest, kinds]
    |> Enum.zip()
    |> Enum.reduce(first, fn {edge, segment, kind}, merged -> extend_forward(module, kind, edge, merged, segment) end)
  end

  defp extend_forward(module, :depot, edge, merged, depot) do
    arrived = module.merge(edge, merged, module.new(0, 0, 0, @int_max, 0))
    module.merge(0, module.finalise_back(arrived), depot)
  end

  defp extend_forward(module, _kind, edge, merged, segment), do: module.merge(edge, merged, segment)

  defp fold_backward(module, stops, edges) do
    [last | rest] = stops |> Enum.reverse() |> Enum.map(&build(module, &1))
    kinds = stops |> Enum.reverse() |> Enum.map(&elem(&1, 0))

    [Enum.reverse(edges), rest, kinds]
    |> Enum.zip()
    |> Enum.reduce(last, fn {edge, segment, next}, merged ->
      module.merge(edge, segment, finalise_before(module, next, merged))
    end)
  end

  defp finalise_before(module, :depot, segment), do: module.finalise_front(segment)
  defp finalise_before(_module, _kind, segment), do: segment

  property "the NIF computes what the model computes for every prefix of a trip" do
    check all({stops, edges} <- trip()) do
      for length <- 1..length(stops) do
        prefix = Enum.take(stops, length)
        prefix_edges = Enum.take(edges, length - 1)
        merged = fold_left(DurationSegment, Enum.map(prefix, &build(DurationSegment, &1)), prefix_edges)

        modelled =
          fold_left(Reference.DurationSegment, Enum.map(prefix, &build(Reference.DurationSegment, &1)), prefix_edges)

        assert observe(DurationSegment, merged) == observe(Reference.DurationSegment, modelled)

        assert observe(DurationSegment, DurationSegment.finalise_back(merged)) ==
                 observe(Reference.DurationSegment, Reference.DurationSegment.finalise_back(modelled))

        assert observe(DurationSegment, DurationSegment.finalise_front(merged)) ==
                 observe(Reference.DurationSegment, Reference.DurationSegment.finalise_front(modelled))
      end
    end
  end

  property "every grouping of a trip's merges observes the same segment" do
    check all({stops, edges} <- trip(), splits <- list_of(integer(0..100), length: length(stops))) do
      segments = Enum.map(stops, &build(DurationSegment, &1))

      assert observe(DurationSegment, fold_tree(DurationSegment, segments, edges, splits)) ==
               observe(DurationSegment, fold_left(DurationSegment, segments, edges))
    end
  end

  property "a multi-trip route costs the same folded forwards and backwards" do
    check all({stops, edges} <- multi_trip()) do
      forward = fold_forward(DurationSegment, stops, edges)
      backward = fold_backward(DurationSegment, stops, edges)

      assert observe(DurationSegment, forward) ==
               observe(Reference.DurationSegment, fold_forward(Reference.DurationSegment, stops, edges))

      assert observe(DurationSegment, backward) ==
               observe(Reference.DurationSegment, fold_backward(Reference.DurationSegment, stops, edges))

      assert DurationSegment.duration(forward) == DurationSegment.duration(backward)
      assert DurationSegment.time_warp(forward) == DurationSegment.time_warp(backward)
    end
  end

  property "extending a trip never lowers its duration or time warp" do
    check all({stops, edges} <- trip()) do
      segments = Enum.map(stops, &build(DurationSegment, &1))
      shorter = fold_left(DurationSegment, Enum.drop(segments, -1), Enum.drop(edges, -1))
      longer = fold_left(DurationSegment, segments, edges)

      assert DurationSegment.duration(longer) >= DurationSegment.duration(shorter)
      assert DurationSegment.time_warp(longer) >= DurationSegment.time_warp(shorter)
    end
  end

  defp raw_segment do
    gen all(
          duration <- integer(0..@horizon),
          time_warp <- integer(0..@horizon),
          start_early <- integer(0..@horizon),
          start_late <- one_of([constant(@int_max), integer(0..@horizon)]),
          release_time <- integer(0..@horizon)
        ) do
      {:raw, {duration, time_warp, start_early, start_late, release_time}}
    end
  end

  property "merging is associative even for segments that warp back further than they last" do
    check all(
            stops <- list_of(raw_segment(), length: 3),
            first_edge <- integer(0..@horizon),
            second_edge <- integer(0..@horizon)
          ) do
      for module <- [DurationSegment, Reference.DurationSegment] do
        [a, b, c] = Enum.map(stops, &build(module, &1))
        left = module.merge(second_edge, module.merge(first_edge, a, b), c)
        right = module.merge(first_edge, a, module.merge(second_edge, b, c))

        assert observe(module, left) == observe(module, right)
      end
    end
  end

  test "a latest start that would shift past INT64_MAX saturates there, whichever way merges group" do
    first = {37, 169, 99, @int_max, 154}
    second = {14, 0, 136, @int_max, 89}
    third = {124, 0, 122, @int_max, 0}

    for module <- [DurationSegment, Reference.DurationSegment] do
      [a, b, c] = Enum.map([first, second, third], &build(module, {:raw, &1}))
      left = module.merge(28, module.merge(12, a, b), c)
      right = module.merge(12, a, module.merge(28, b, c))

      assert module.start_late(left) == @int_max
      assert module.start_late(right) == @int_max
      assert observe(module, left) == observe(module, right)
    end
  end

  describe "where the C++ departs from exact arithmetic" do
    @tag :int64_overflow
    test "a time warp past INT64_MAX wraps around in the NIF" do
      late_client = {20, 0, @int_max - 10, @int_max - 10, 0}
      closed_client = {0, 0, 0, 0, 0}

      [nif_first, nif_second] = Enum.map([late_client, closed_client], &build(DurationSegment, {:raw, &1}))

      [model_first, model_second] =
        Enum.map([late_client, closed_client], &build(Reference.DurationSegment, {:raw, &1}))

      assert Reference.DurationSegment.time_warp(Reference.DurationSegment.merge(0, model_first, model_second)) ==
               @int_max + 10

      assert DurationSegment.time_warp(DurationSegment.merge(0, nif_first, nif_second)) == 20
    end
  end
end
