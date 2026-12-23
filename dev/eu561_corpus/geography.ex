defmodule ExVrp.EU561Corpus.Geography do
  @moduledoc """
  Where the depot and the stores of an `ExVrp.EU561Corpus` week lie, on a plane in kilometres,
  and the truck travel matrices between them.

  The depot sits at the origin, on the west edge of the map. Stores gather in clusters east of
  it: a near band of 1.5 to 3.5 hours' drive and a far band of 4.5 to 10.3 hours, whose spread
  takes the farthest stores past 11 hours. Roads run `@road_factor` times the straight line, at
  `@km_per_hour`.
  """

  alias ExVrp.EU561Corpus.Draw

  @type point :: {float(), float()}

  @km_per_hour 75.0
  @road_factor 1.25
  @store_spread_km 40.0
  @near_share 0.22
  @near_band {1.5, 3.5, -110.0, -30.0}
  @far_band {4.5, 10.3, -50.0, 55.0}

  @spec depot() :: point()
  def depot, do: {0.0, 0.0}

  @doc "The point `hours` of driving from the depot, at `bearing` degrees north of east."
  @spec at_drive_hours(float(), float()) :: point()
  def at_drive_hours(hours, bearing) do
    km = hours * @km_per_hour / @road_factor
    radians = bearing * :math.pi() / 180

    {km * :math.cos(radians), km * :math.sin(radians)}
  end

  @doc "`count` cluster centres, each with a weight for how many stores it draws."
  @spec clusters(Draw.state(), pos_integer()) :: {[{point(), float()}], Draw.state()}
  def clusters(state, count), do: Enum.map_reduce(1..count, state, fn _cluster, state -> cluster(state) end)

  defp cluster(state) do
    {near?, state} = Draw.chance?(state, @near_share)
    {centre, state} = centre_in(state, band(near?))
    {weight, state} = Draw.uniform(state, 0.5, 1.5)
    {{centre, weight}, state}
  end

  defp band(true = _near), do: @near_band
  defp band(false), do: @far_band

  defp centre_in(state, {min_hours, max_hours, min_bearing, max_bearing}) do
    {hours, state} = Draw.uniform(state, min_hours, max_hours)
    {bearing, state} = Draw.uniform(state, min_bearing, max_bearing)
    {at_drive_hours(hours, bearing), state}
  end

  @doc "`count` stores, `{point, centre}`, each scattered around a cluster centre drawn by weight."
  @spec stores(Draw.state(), [{point(), float()}], pos_integer()) :: {[{point(), point()}], Draw.state()}
  def stores(state, clusters, count),
    do: Enum.map_reduce(1..count, state, fn _store, state -> store(state, clusters) end)

  defp store(state, clusters) do
    {{x, y} = centre, state} = Draw.weighted(state, clusters)
    {dx, state} = Draw.normal(state, @store_spread_km)
    {dy, state} = Draw.normal(state, @store_spread_km)
    {{{x + dx, y + dy}, centre}, state}
  end

  @spec road_km(point(), point()) :: float()
  def road_km({x1, y1}, {x2, y2}), do: :math.sqrt((x2 - x1) ** 2 + (y2 - y1) ** 2) * @road_factor

  @spec drive_seconds(float()) :: non_neg_integer()
  def drive_seconds(road_km), do: round(road_km / @km_per_hour * 3600)

  @doc """
  The distance (metres) and duration (seconds) matrices between `points`, as binaries in the
  shape `ExVrp.Model.set_distance_matrices/2` takes.
  """
  @spec matrices([point()]) :: {binary(), binary()}
  def matrices(points) do
    rows = Enum.map(points, &row(&1, points))
    {rows |> Enum.map(&elem(&1, 0)) |> IO.iodata_to_binary(), rows |> Enum.map(&elem(&1, 1)) |> IO.iodata_to_binary()}
  end

  defp row(from, points) do
    kms = Enum.map(points, &road_km(from, &1))

    {for(km <- kms, into: <<>>, do: <<round(km * 1000)::signed-little-64>>),
     for(km <- kms, into: <<>>, do: <<drive_seconds(km)::signed-little-64>>)}
  end
end
