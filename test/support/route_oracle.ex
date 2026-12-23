defmodule ExVrp.RouteOracle do
  @moduledoc """
  Evaluates one vehicle's route the way `ExVrp.VehicleType`, `ExVrp.Client`, `ExVrp.Depot` and
  `ExVrp.Route` document it, by walking the route clock forward, so the NIF's segment algebra
  can be checked against something it was not ported from.

  The route leaves its start depot at a departure time, serves each trip's clients in order,
  passes the reload depot between trips and ends at the end depot. At every stop the vehicle
  waits until the window opens, and arriving after it closes is time warp: the clock is put
  back to the window's end. A trip leaves no earlier than the latest release time among its
  clients; the first trip also leaves no later than the vehicle's latest start, so a release
  past it is time warp. A reload waits for the next trip's release before its service starts.

  The vehicle's start (its time window, latest start and the first trip's release) comes first,
  then the start depot's window: a depot that opens after the latest start is waited for, not
  time warp. At the end the vehicle arrives within the end depot's window, then within its own,
  so a route that time warps back before either opens waits at the end depot. The reload
  depot's window bounds the start of its service, after the wait for the next trip's release: a
  release past the depot's closing is time warp, as one past the vehicle's latest start is.

  Every departure time is tried. The route starts at the earliest one with the least time warp
  and, among those, the least duration. Elapsed time past `:max_duration` counts as time warp
  too. Loads and capacities are per trip and per dimension.

  `ExVrp.Route.service_duration/1` is documented as time spent serving clients, so a reload
  depot's service is not in it; the route reports that time in `wait_duration/1` instead.
  """

  @type limit :: non_neg_integer() | :infinity

  @type window :: %{tw_early: non_neg_integer(), tw_late: limit()}

  @type client :: %{
          delivery: [non_neg_integer()],
          pickup: [non_neg_integer()],
          service: non_neg_integer(),
          tw_early: non_neg_integer(),
          tw_late: limit(),
          release: non_neg_integer()
        }

  @type vehicle :: %{
          capacity: [non_neg_integer()],
          tw_early: non_neg_integer(),
          tw_late: limit(),
          start_late: non_neg_integer() | nil,
          max_duration: limit(),
          max_distance: limit(),
          max_distance_per_trip: limit(),
          profile: non_neg_integer()
        }

  @type spec :: %{
          start_depot: window(),
          reload_depot: window(),
          reload_service: non_neg_integer(),
          clients: [client()],
          vehicle: vehicle(),
          distances: [[[non_neg_integer()]]],
          durations: [[[non_neg_integer()]]],
          trips: [[pos_integer()]]
        }

  @type visit :: {non_neg_integer(), non_neg_integer(), integer(), integer(), integer(), integer()}

  @start_depot 0
  @reload_depot 1
  @num_depots 2

  @spec num_depots() :: pos_integer()
  def num_depots, do: @num_depots

  @spec reload_depot() :: non_neg_integer()
  def reload_depot, do: @reload_depot

  @spec evaluate(spec()) :: map()
  def evaluate(spec) do
    stops = stops(spec)
    start_time = best_departure(spec, stops)
    walk = walk(spec, stops, start_time)
    duration = walk.travel + walk.service + walk.reload + walk.wait
    elapsed = duration - walk.time_warp

    %{
      distance: walk.distance,
      excess_distance: excess_distance(spec, walk),
      travel: walk.travel,
      service: walk.service,
      wait: walk.wait + walk.reload,
      duration: duration,
      time_warp: walk.time_warp + excess(elapsed, spec.vehicle.max_duration),
      start_time: start_time,
      end_time: start_time + elapsed,
      slack: slack(spec, stops, start_time),
      schedule: Enum.reverse(walk.visits),
      excess_load: excess_load(spec)
    }
  end

  defp stops(spec) do
    last_trip = length(spec.trips) - 1

    trip_stops =
      spec.trips
      |> Enum.with_index()
      |> Enum.flat_map(fn {clients, trip} -> trip_stops(spec, clients, trip) end)

    [{:start, @start_depot, 0, trip_release(spec, 0)} | trip_stops] ++ [{:end, @start_depot, last_trip}]
  end

  defp trip_stops(_spec, clients, 0), do: Enum.map(clients, &{:client, &1, 0})

  defp trip_stops(spec, clients, trip),
    do: [{:reload, @reload_depot, trip, trip_release(spec, trip)} | Enum.map(clients, &{:client, &1, trip})]

  defp trip_release(spec, trip) do
    spec.trips
    |> Enum.at(trip)
    |> Enum.map(&client(spec, &1).release)
    |> Enum.max(fn -> 0 end)
  end

  defp client(spec, location), do: Enum.at(spec.clients, location - @num_depots)

  defp best_departure(spec, stops) do
    Enum.min_by(0..departure_horizon(spec), &timing(spec, stops, &1))
  end

  defp slack(spec, stops, start_time) do
    best = timing(spec, stops, start_time)
    horizon = departure_horizon(spec)

    (start_time + 1)..horizon//1
    |> Enum.find(&(timing(spec, stops, &1) != best))
    |> slack_until(start_time, horizon)
  end

  defp slack_until(nil, start_time, horizon), do: {:at_least, horizon - start_time}
  defp slack_until(first_change, start_time, _horizon), do: {:exactly, first_change - 1 - start_time}

  defp timing(spec, stops, departure) do
    walk = walk(spec, stops, departure)
    {walk.time_warp, walk.travel + walk.service + walk.reload + walk.wait}
  end

  defp departure_horizon(spec) do
    finite_times =
      Enum.flat_map(spec.clients, &[&1.service, &1.tw_early, &1.tw_late, &1.release]) ++
        [spec.reload_service, spec.vehicle.tw_early, spec.vehicle.tw_late, spec.vehicle.start_late] ++
        Enum.flat_map([spec.start_depot, spec.reload_depot], &[&1.tw_early, &1.tw_late])

    edges = spec.durations |> Enum.at(spec.vehicle.profile) |> List.flatten()

    (finite_times ++ edges)
    |> Enum.filter(&is_integer/1)
    |> Enum.sum()
    |> Kernel.+(1)
  end

  defp walk(spec, [{:start, location, trip, release} | rest], departure) do
    start = %{
      clock: departure,
      location: location,
      distance: 0,
      trip_distances: %{},
      travel: 0,
      service: 0,
      reload: 0,
      wait: 0,
      time_warp: 0,
      visits: []
    }

    start
    |> arrive_within(max(spec.vehicle.tw_early, release), spec.vehicle.start_late || spec.vehicle.tw_late)
    |> arrive_within(spec.start_depot.tw_early, spec.start_depot.tw_late)
    |> join_last_two_arrivals()
    |> record(location, trip, 0)
    |> walk_stops(spec, rest)
  end

  defp walk_stops(state, _spec, []), do: state

  defp walk_stops(state, spec, [{:client, location, trip} | rest]) do
    client = client(spec, location)

    state
    |> drive(spec, location, trip)
    |> arrive_within(client.tw_early, client.tw_late)
    |> record(location, trip, client.service)
    |> walk_stops(spec, rest)
  end

  defp walk_stops(state, spec, [{:reload, location, trip, release} | rest]) do
    state
    |> drive(spec, location, trip - 1)
    |> arrive_within(max(release, spec.reload_depot.tw_early), spec.reload_depot.tw_late)
    |> record(location, trip, spec.reload_service)
    |> count_as_reload(spec.reload_service)
    |> walk_stops(spec, rest)
  end

  defp walk_stops(state, spec, [{:end, location, trip}]) do
    state
    |> drive(spec, location, trip)
    |> arrive_within(spec.start_depot.tw_early, spec.start_depot.tw_late)
    |> arrive_within(spec.vehicle.tw_early, spec.vehicle.tw_late)
    |> join_last_two_arrivals()
    |> record(location, trip + 1, 0)
  end

  defp join_last_two_arrivals(%{visits: [{wait, warp}, {earlier_wait, earlier_warp} | visits]} = state),
    do: %{state | visits: [{earlier_wait + wait, earlier_warp + warp} | visits]}

  defp drive(state, spec, location, trip) do
    profile = spec.vehicle.profile
    distance = edge(spec.distances, profile, state.location, location)
    duration = edge(spec.durations, profile, state.location, location)

    %{
      state
      | clock: state.clock + duration,
        location: location,
        distance: state.distance + distance,
        trip_distances: Map.update(state.trip_distances, trip, distance, &(&1 + distance)),
        travel: state.travel + duration
    }
  end

  defp edge(matrices, profile, from, to), do: matrices |> Enum.at(profile) |> Enum.at(from) |> Enum.at(to)

  defp arrive_within(state, opening, closing) do
    wait = max(opening - state.clock, 0)
    warp = excess(state.clock + wait, closing)

    %{
      state
      | clock: state.clock + wait - warp,
        wait: state.wait + wait,
        time_warp: state.time_warp + warp,
        visits: [{wait, warp} | state.visits]
    }
  end

  defp record(%{visits: [{wait, warp} | earlier]} = state, location, trip, service) do
    visit = {location, trip, state.clock, state.clock + service, wait, warp}
    %{state | clock: state.clock + service, service: state.service + service, visits: [visit | earlier]}
  end

  defp count_as_reload(state, service), do: %{state | service: state.service - service, reload: state.reload + service}

  defp excess(_value, :infinity), do: 0
  defp excess(value, limit), do: max(value - limit, 0)

  defp excess_distance(spec, walk) do
    per_trip = Enum.sum_by(Map.values(walk.trip_distances), &excess(&1, spec.vehicle.max_distance_per_trip))
    excess(walk.distance, spec.vehicle.max_distance) + per_trip
  end

  defp excess_load(spec) do
    spec.vehicle.capacity
    |> Enum.with_index()
    |> Enum.map(fn {capacity, dimension} ->
      Enum.sum_by(spec.trips, &excess(peak_load(spec, &1, dimension), capacity))
    end)
  end

  defp peak_load(spec, clients, dimension) do
    loads = Enum.map(clients, &load_change(client(spec, &1), dimension))
    departure = Enum.sum_by(loads, &elem(&1, 0))

    loads
    |> Enum.scan(departure, fn {delivery, pickup}, load -> load - delivery + pickup end)
    |> Enum.max(fn -> departure end)
    |> max(departure)
  end

  defp load_change(client, dimension), do: {Enum.at(client.delivery, dimension), Enum.at(client.pickup, dimension)}
end
