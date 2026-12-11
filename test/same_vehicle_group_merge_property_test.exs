defmodule ExVrp.SameVehicleGroupMergePropertyTest do
  @moduledoc """
  Properties of `ExVrp.SameVehicleGroup.merge_through/2` over generated groups: each group ends
  up inside a merged group, never more groups than before, no two merged groups share a
  linking client, merging keeps the set of grouped clients, and merging again changes nothing.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVrp.SameVehicleGroup

  property "every group lies inside a merged group" do
    check all({groups, linking} <- groups_and_linking()) do
      merged = SameVehicleGroup.merge_through(groups, linking)

      for group <- groups do
        assert Enum.any?(merged, &contains?(&1, group))
      end
    end
  end

  property "merging never makes more groups" do
    check all({groups, linking} <- groups_and_linking()) do
      assert length(SameVehicleGroup.merge_through(groups, linking)) <= length(groups)
    end
  end

  property "no two merged groups share a linking client" do
    check all({groups, linking} <- groups_and_linking()) do
      merged = SameVehicleGroup.merge_through(groups, linking)

      for {left, i} <- Enum.with_index(merged), {right, j} <- Enum.with_index(merged), i < j do
        assert MapSet.disjoint?(linking_in(left, linking), linking_in(right, linking))
      end
    end
  end

  property "merging keeps the grouped clients" do
    check all({groups, linking} <- groups_and_linking()) do
      merged = SameVehicleGroup.merge_through(groups, linking)
      assert clients(merged) == clients(groups)
    end
  end

  property "merging twice is merging once" do
    check all({groups, linking} <- groups_and_linking()) do
      merged = SameVehicleGroup.merge_through(groups, linking)
      assert SameVehicleGroup.merge_through(merged, linking) == merged
    end
  end

  defp groups_and_linking do
    tuple({list_of(group(), max_length: 6), map(list_of(integer(0..8)), &MapSet.new/1)})
  end

  defp group do
    gen all(clients <- uniq_list_of(integer(0..8), min_length: 1, max_length: 4), name <- string(:alphanumeric)) do
      %SameVehicleGroup{clients: clients, name: name}
    end
  end

  defp contains?(%SameVehicleGroup{clients: merged}, %SameVehicleGroup{clients: clients}),
    do: MapSet.subset?(MapSet.new(clients), MapSet.new(merged))

  defp linking_in(%SameVehicleGroup{clients: clients}, linking), do: MapSet.intersection(MapSet.new(clients), linking)

  defp clients(groups), do: groups |> Enum.flat_map(& &1.clients) |> MapSet.new()
end
