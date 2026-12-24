defmodule ExVrp.EU561Corpus.RepairGap do
  @moduledoc """
  How far the local search's price of a missing rest or break sits from the price of the one
  `BreakRepair` placed (VRP-12, VRP-22).

  Without a duty rule the search prices a missing break as virtual duration, and repair then
  places a real one, which can push later stops past their windows or soak up waiting the route
  already had. Under a duty rule the search places a route's breaks and rests where they fall as
  it prices the route (VRP-22), so taking one out prices the route the same and the gap is 0;
  before VRP-22 it priced a missing rest as a virtual one at the route's end. On a solution
  whose pauses repair has just placed, each pause in turn is taken out and its route priced by
  the search's own route without it: the difference to the route's price with it is what the
  search thinks that pause is worth, against what it is. Search and repair agree where it is 0,
  as on a route whose price is the same with the pause real or virtual.

  For rests and breaks apart: `:mispriced` counts pauses whose difference is not 0,
  `:seconds_per_pause` is the mean difference in duration plus time warp, which no penalty
  scales, and `:net` and `:absolute` sum the differences in cost, and their sizes, over the
  routes' summed cost. A multi-trip route is left out and counted under `:multi_trip_routes`, as
  a search route built from a client list has no reloads.
  """

  alias ExVrp.Native
  alias ExVrp.PenaltyManager
  alias ExVrp.WarmStart

  @type pause_gap :: %{
          pauses: non_neg_integer(),
          mispriced: non_neg_integer(),
          seconds_per_pause: float(),
          net: float(),
          absolute: float()
        }
  @type t :: %{routes: non_neg_integer(), multi_trip_routes: non_neg_integer(), rests: pause_gap(), breaks: pause_gap()}

  @doc "The gap on `solution` of `problem_data`, pricing violations at `penalty_manager`'s penalties."
  @spec measure(reference(), reference(), PenaltyManager.t()) :: t()
  def measure(solution, problem_data, %PenaltyManager{} = penalty_manager) do
    pools = WarmStart.pause_pools(problem_data)
    {single_trip, multi_trip} = solution |> WarmStart.vehicle_type_trips() |> Enum.split_with(&single_trip?/1)
    priced = Enum.map(single_trip, &route_prices(&1, problem_data, penalty_manager))
    total = Enum.sum_by(priced, fn {{cost, _seconds}, _without_each} -> cost end)

    %{
      routes: length(single_trip),
      multi_trip_routes: length(multi_trip),
      rests: pause_gap(priced, MapSet.new(pools.rest), total),
      breaks: pause_gap(priced, MapSet.new(pools.break), total)
    }
  end

  defp single_trip?({_vehicle_type, [_trip]}), do: true
  defp single_trip?({_vehicle_type, _trips}), do: false

  defp route_prices({vehicle_type, [%{clients: visits}]}, problem_data, penalty_manager) do
    {cost, seconds} = with_all = price(problem_data, penalty_manager, visits, vehicle_type)

    without_each =
      visits
      |> Enum.with_index()
      |> Enum.map(fn {client, position} ->
        {cost_without, seconds_without} =
          price(problem_data, penalty_manager, without_position(visits, position), vehicle_type)

        {client, cost_without - cost, seconds_without - seconds}
      end)

    {with_all, without_each}
  end

  defp without_position(visits, position) do
    {before, [_visit | rest]} = Enum.split(visits, position)
    before ++ rest
  end

  defp price(
         problem_data,
         %PenaltyManager{load_penalties: load_penalties, tw_penalty: tw_penalty},
         visits,
         vehicle_type
       ) do
    route = Native.make_search_route_nif(problem_data, visits, 0, vehicle_type)
    time_warp = Native.search_route_time_warp_nif(route)

    cost =
      Native.search_route_fixed_vehicle_cost_nif(route) + Native.search_route_distance_cost_nif(route) +
        Native.search_route_duration_cost_nif(route) + round(tw_penalty * time_warp) +
        excess_load_penalty(Native.search_route_excess_load_nif(route), load_penalties)

    {cost, Native.search_route_duration_nif(route) + time_warp}
  end

  defp excess_load_penalty(excess_load, load_penalties) do
    excess_load |> Enum.zip(load_penalties) |> Enum.sum_by(fn {excess, penalty} -> round(excess * penalty) end)
  end

  defp pause_gap(priced, pool, total) do
    differences =
      for {_with_all, without_each} <- priced,
          {client, cost, seconds} <- without_each,
          MapSet.member?(pool, client),
          do: {cost, seconds}

    %{
      pauses: length(differences),
      mispriced: Enum.count(differences, &(&1 != {0, 0})),
      seconds_per_pause: mean(Enum.map(differences, &elem(&1, 1))),
      net: share(Enum.sum_by(differences, &elem(&1, 0)), total),
      absolute: share(Enum.sum_by(differences, &abs(elem(&1, 0))), total)
    }
  end

  defp mean([]), do: 0.0
  defp mean(values), do: Enum.sum(values) / length(values)

  defp share(_part, 0), do: 0.0
  defp share(part, whole), do: part / whole
end
