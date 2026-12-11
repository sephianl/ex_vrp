defmodule ExVrp.LoadSegmentDifferentialTest do
  @moduledoc """
  Holds the NIF's load segments to `ExVrp.Reference.LoadSegment`, the model whose merge
  `ExVrp.LoadSegmentLawsTest` proves associative.

  Segments are built as the search builds them for a client: a delivery, a pickup that is
  negative at a shipment's delivery, and a load of the larger of the two. Amounts stay below
  2^40, where the C++'s `int64_t` sums cannot overflow; the last test pins what happens past it.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVrp.LoadSegment
  alias ExVrp.Reference

  @moduletag :nif_required

  @int_max 9_223_372_036_854_775_807
  @bound 1_099_511_627_776

  defp client do
    gen all(delivery <- integer(0..@bound), pickup <- integer(-@bound..@bound)) do
      {delivery, pickup, max(delivery, pickup)}
    end
  end

  defp raw do
    tuple({integer(-@bound..@bound), integer(-@bound..@bound), integer(-@bound..@bound), integer(0..@bound)})
  end

  defp build(module, {delivery, pickup, load}), do: module.new(delivery, pickup, load)
  defp build(module, {delivery, pickup, load, excess_load}), do: module.new(delivery, pickup, load, excess_load)

  defp observe(LoadSegment, segment, capacity),
    do:
      {LoadSegment.delivery(segment), LoadSegment.pickup(segment), LoadSegment.load(segment),
       LoadSegment.excess_load(segment, capacity)}

  defp observe(Reference.LoadSegment, {delivery, pickup, load, _excess_load} = segment, capacity),
    do: {delivery, pickup, load, Reference.LoadSegment.excess_load(segment, capacity)}

  defp fold_left(module, [first | rest]), do: Enum.reduce(rest, first, &module.merge(&2, &1))

  defp fold_tree(_module, [segment], _splits), do: segment

  defp fold_tree(module, segments, [split | splits]) do
    {left, right} = Enum.split(segments, rem(split, length(segments) - 1) + 1)
    module.merge(fold_tree(module, left, splits), fold_tree(module, right, splits))
  end

  property "the NIF computes what the model computes, merged and finalised" do
    check all(
            stops <- list_of(one_of([client(), raw()]), min_length: 1, max_length: 8),
            capacity <- integer(0..@bound)
          ) do
      merged = fold_left(LoadSegment, Enum.map(stops, &build(LoadSegment, &1)))
      modelled = fold_left(Reference.LoadSegment, Enum.map(stops, &build(Reference.LoadSegment, &1)))

      assert observe(LoadSegment, merged, capacity) == observe(Reference.LoadSegment, modelled, capacity)

      assert observe(LoadSegment, LoadSegment.finalise(merged, capacity), capacity) ==
               observe(Reference.LoadSegment, Reference.LoadSegment.finalise(modelled, capacity), capacity)
    end
  end

  property "every grouping of a trip's merges observes the same segment" do
    check all(
            stops <- list_of(client(), min_length: 1, max_length: 8),
            splits <- list_of(integer(0..100), length: 8),
            capacity <- integer(0..@bound)
          ) do
      segments = Enum.map(stops, &build(LoadSegment, &1))

      assert observe(LoadSegment, fold_tree(LoadSegment, segments, splits), capacity) ==
               observe(LoadSegment, fold_left(LoadSegment, segments), capacity)
    end
  end

  @tag :int64_overflow
  test "a load past INT64_MAX wraps around in the NIF" do
    full = {@int_max, 0, @int_max}
    more = {1, 0, 1}

    assert {@int_max + 1, 0, @int_max + 1, 0} ==
             Reference.LoadSegment.merge(build(Reference.LoadSegment, full), build(Reference.LoadSegment, more))

    assert LoadSegment.load(LoadSegment.merge(build(LoadSegment, full), build(LoadSegment, more))) == 1
  end
end
