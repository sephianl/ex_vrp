defmodule ExVrp.EU561Corpus.DriverRoutes do
  @moduledoc """
  A warm start for an `ExVrp.EU561Corpus` week the way a planner without a solver drives it:
  each truck takes one stretch of the map and works through it day by day, Monday to Thursday,
  going to the nearest store next, with no thought for rests. Every delivery is on some route,
  and most routes break the duty rules, as a real week's hand-made routes do.
  """

  alias ExVrp.EU561Corpus.Geography

  @type located_client :: {pos_integer(), Geography.point(), Geography.point(), 0..3}

  @doc """
  `vehicle_count` routes over `clients`, `{client, point, cluster_centre, day}`, in the shape
  `:initial_routes` takes: route `i` is vehicle type `i`'s. Clusters are swept by bearing from
  the depot and their clients cut into stretches of equal size.
  """
  @spec routes([located_client()], pos_integer()) :: [[pos_integer()]]
  def routes(clients, vehicle_count) do
    clients
    |> Enum.sort_by(fn {client, _point, centre, _day} -> {bearing(centre), centre, client} end)
    |> Enum.chunk_every(ceil(length(clients) / vehicle_count))
    |> Enum.map(&by_day/1)
  end

  defp by_day(stretch) do
    stretch
    |> Enum.group_by(fn {_client, _point, _centre, day} -> day end)
    |> Enum.sort()
    |> Enum.flat_map_reduce(Geography.depot(), fn {_day, clients}, from -> nearest_first(clients, from, []) end)
    |> elem(0)
  end

  defp nearest_first([], from, visited), do: {Enum.reverse(visited), from}

  defp nearest_first(clients, from, visited) do
    {client, point, _centre, _day} =
      next = Enum.min_by(clients, fn {client, point, _centre, _day} -> {Geography.road_km(from, point), client} end)

    nearest_first(List.delete(clients, next), point, [client | visited])
  end

  defp bearing({x, y}), do: :math.atan2(y, x)
end
