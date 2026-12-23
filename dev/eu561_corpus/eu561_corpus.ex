defmodule ExVrp.EU561Corpus do
  @moduledoc """
  Synthetic weeks of long-haul deliveries under EU 561/2006, for regression tests and
  benchmarks of the driving rules.

  A week is shaped like a long-haul wholesaler's: one depot far west of its stores, which gather
  in clusters 1.5 to 11 hours' drive away; trucks leave on Sunday evening and stay out up to
  six days, each truck its own vehicle type; stores take deliveries 04:00 to 20:00 on Monday to
  Thursday, small next to a truck's capacity, and every delivery is optional, with a prize. The
  warm start is how a planner without a solver drives it, one truck per stretch of the map and
  no rests, so it breaks the duty rules (`ExVrp.EU561Corpus.DriverRoutes`).

  Everything is drawn from the seed when called; nothing is read from disk. Time 0 is Sunday
  20:00, distances are metres and durations seconds.

      iex> week = ExVrp.EU561Corpus.week(:tiny, 1)
      iex> {length(week.model.clients), length(week.model.vehicle_types)}
      {50, 2}
  """

  alias ExVrp.EU561Corpus.Draw
  alias ExVrp.EU561Corpus.DriverRoutes
  alias ExVrp.EU561Corpus.Fleet
  alias ExVrp.EU561Corpus.Geography
  alias ExVrp.EU561Corpus.StoreWeek
  alias ExVrp.Model
  alias ExVrp.PenaltyManager

  @type size :: :tiny | :medium | :full

  defmodule Week do
    @moduledoc "One `ExVrp.EU561Corpus` instance: its model and the warm start for `:initial_routes`."
    @type t :: %__MODULE__{name: String.t(), model: Model.t(), warm_start: [[pos_integer()]]}
    @enforce_keys [:name, :model, :warm_start]
    defstruct [:name, :model, :warm_start]
  end

  @hour 3_600
  @client_counts %{tiny: 50, medium: 300, full: 2_500}
  @clients_per_cluster 50
  @clients_per_truck 36
  @depot_service 900
  @prize 16 * Fleet.fixed_cost()

  @spec sizes() :: [size()]
  def sizes, do: [:tiny, :medium, :full]

  @spec client_count(size()) :: pos_integer()
  def client_count(size), do: Map.fetch!(@client_counts, size)

  @doc "The week of `size` drawn from `seed`, under `ExVrp.EU561Corpus.Fleet`'s `:defaults` rules."
  @spec week(size(), non_neg_integer()) :: Week.t()
  def week(size, seed) do
    count = client_count(size)
    trucks = max(2, round(count / @clients_per_truck))
    {clusters, state} = seed |> Draw.seed(size) |> Geography.clusters(max(3, round(count / @clients_per_cluster)))
    {deliveries, store_count, state} = StoreWeek.deliveries(state, count)
    {stores, _state} = Geography.stores(state, clusters, store_count)
    stores = List.to_tuple(stores)
    located = Enum.map(deliveries, &elem(stores, &1.store))

    %Week{
      name: "eu561_#{size}_s#{seed}",
      model: model(deliveries, Enum.map(located, &elem(&1, 0)), trucks),
      warm_start:
        deliveries
        |> Enum.zip(located)
        |> Enum.with_index(fn {delivery, {point, centre}}, idx -> {idx + 1, point, centre, delivery.day} end)
        |> DriverRoutes.routes(trucks)
    }
  end

  @doc """
  A small week whose last client lies alone `hours` of driving east of the depot, so only a
  direct leg of that length reaches it, among six clients two hours out that take Monday's
  delivery. The lone client takes it Monday or Tuesday, so a rest along the way still arrives in
  time. Its warm start leaves that client out.
  """
  @spec long_leg_week(float()) :: Week.t()
  def long_leg_week(hours) do
    near = for bearing <- [-60.0, -40.0, -20.0, 0.0, 20.0, 40.0], do: Geography.at_drive_hours(2.0, bearing)
    points = near ++ [Geography.at_drive_hours(hours, 0.0)]
    deliveries = Enum.map(points, fn _point -> %{day: 0, demand: 5, service: 1_200} end)
    model = model(deliveries, points, 2)
    clients = List.update_at(model.clients, -1, &%{&1 | tw_late: day_start(1) + 16 * @hour})

    %Week{name: "eu561_leg_#{hours}h", model: %{model | clients: clients}, warm_start: [[1, 2, 3, 4, 5, 6]]}
  end

  @doc "The client `long_leg_week/1` puts at the end of the long leg."
  @spec long_leg_client() :: pos_integer()
  def long_leg_client, do: 7

  @doc """
  Penalty bounds in the scale of this corpus's costs: a tenth of a second's duration cost up to
  15 million seconds', the range a production planner uses.
  """
  @spec penalty_params() :: PenaltyManager.Params.t()
  def penalty_params do
    unit = Fleet.unit_duration_cost()
    %PenaltyManager.Params{min_penalty: 0.1 * unit, max_penalty: 15_000_000.0 * unit}
  end

  @doc "The day, 0 for Monday to 3 for Thursday, whose delivery window holds `time`."
  @spec day_of(non_neg_integer()) :: 0..3
  def day_of(time), do: div(time - day_start(0), 24 * @hour)

  defp model(deliveries, points, trucks) do
    {distances, durations} = Geography.matrices([Geography.depot() | points])

    deliveries
    |> Enum.reduce(depot(), &add_delivery/2)
    |> Fleet.add_trucks(trucks)
    |> Model.set_distance_matrices([distances])
    |> Model.set_duration_matrices([durations])
  end

  defp depot, do: Model.add_depot(Model.new(), tw_early: 0, tw_late: Fleet.horizon(), service_duration: @depot_service)

  defp add_delivery(%{day: day, demand: demand, service: service}, model) do
    opens = day_start(day)

    Model.add_client(model,
      delivery: [demand],
      service_duration: service,
      tw_early: opens,
      tw_late: opens + 16 * @hour,
      prize: @prize,
      required: false
    )
  end

  defp day_start(day), do: 8 * @hour + day * 24 * @hour
end
