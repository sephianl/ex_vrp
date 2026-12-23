defmodule ExVrp.RouteEvaluationDifferentialTest do
  @moduledoc """
  Holds the NIF's evaluation of a given route to `ExVrp.RouteOracle`, which walks the route clock
  forward from every departure time as the module docs describe it, instead of composing duration
  segments as the C++ does.

  A route is built from explicit trips with `Native.create_solution_from_routes_with_types/2`, so
  the search plays no part: this is the evaluation every solution's distance, duration, time warp,
  schedule and load go through. Covered are client time windows (open-ended ones too), service,
  release times, the vehicle's time window and latest start, the start and reload depots' time
  windows, `:max_duration`, `:max_distance`, `:max_distance_per_trip`, two load dimensions with
  deliveries and pickups, multi-trip routes through a reload depot with service, and two routing
  profiles.

  One case stays out of the generators, known and tracked elsewhere: release times combined with
  a finite `:max_duration`, where the release time's warp is counted again against the duration
  cap (PyVRP #1225, fixed on its own branch). Breaks, rests, forbidden windows and driving limits
  are left to their own tests.

  The property draws random small routes; the exhaustive test crosses every boundary value of
  each dimension (zero, a window closed at its opening, an open window, a release at the window's
  end or past the latest start, caps met exactly or missed by one) and reports every failing
  combination at once. Dimensions that cannot interact (time, load, distance) are crossed
  separately so the product stays small.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Test.Support.BoundaryGenerators

  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.RouteOracle

  @moduletag :nif_required

  @dimensions 2
  @profiles 2

  defp model(spec) do
    spec
    |> depots()
    |> add_clients(spec.clients)
    |> Model.add_vehicle_type(vehicle_options(spec.vehicle))
    |> Model.set_distance_matrices(spec.distances)
    |> Model.set_duration_matrices(spec.durations)
  end

  defp depots(spec) do
    Model.new()
    |> Model.add_depot(tw_early: spec.start_depot.tw_early, tw_late: spec.start_depot.tw_late)
    |> Model.add_depot(
      service_duration: spec.reload_service,
      tw_early: spec.reload_depot.tw_early,
      tw_late: spec.reload_depot.tw_late
    )
  end

  defp add_clients(model, clients), do: Enum.reduce(clients, model, &add_client/2)

  defp add_client(client, model) do
    Model.add_client(model,
      delivery: client.delivery,
      pickup: client.pickup,
      service_duration: client.service,
      tw_early: client.tw_early,
      tw_late: client.tw_late,
      release_time: client.release
    )
  end

  defp vehicle_options(vehicle) do
    [
      num_available: 1,
      capacity: vehicle.capacity,
      time_windows: [{vehicle.tw_early, vehicle.tw_late}],
      max_duration: vehicle.max_duration,
      max_distance: vehicle.max_distance,
      max_distance_per_trip: vehicle.max_distance_per_trip,
      profile: vehicle.profile,
      reload_depots: [RouteOracle.reload_depot()],
      max_reloads: :infinity
    ] ++ start_late_option(vehicle.start_late)
  end

  defp start_late_option(nil), do: []
  defp start_late_option(start_late), do: [start_late: start_late]

  defp trips(spec) do
    spec.trips
    |> Enum.with_index()
    |> Enum.map(fn {clients, trip} -> %{reload_depot: trip_reload_depot(trip), clients: clients} end)
  end

  defp trip_reload_depot(0), do: nil
  defp trip_reload_depot(_trip), do: RouteOracle.reload_depot()

  defp evaluate(spec) do
    {:ok, problem_data} = Model.to_problem_data(model(spec))
    {:ok, solution} = Native.create_solution_from_routes_with_types(problem_data, [{0, {:trips, trips(spec)}}])

    %{
      distance: Native.solution_route_distance(solution, 0),
      excess_distance: Native.solution_route_excess_distance(solution, 0),
      travel: Native.solution_route_travel_duration(solution, 0),
      service: Native.solution_route_service_duration(solution, 0),
      wait: Native.solution_route_wait_duration(solution, 0),
      duration: Native.solution_route_duration(solution, 0),
      time_warp: Native.solution_route_time_warp(solution, 0),
      start_time: Native.solution_route_start_time(solution, 0),
      end_time: Native.solution_route_end_time(solution, 0),
      slack: Native.solution_route_slack(solution, 0),
      schedule: Native.solution_route_schedule(solution, 0),
      excess_load: Native.solution_route_excess_load(solution, 0)
    }
  end

  defp mismatches(spec) do
    expected = RouteOracle.evaluate(spec)
    actual = evaluate(spec)

    expected
    |> Map.keys()
    |> Enum.reject(&agrees?(&1, expected[&1], actual[&1]))
    |> Enum.map(&{&1, expected: expected[&1], actual: actual[&1]})
  end

  defp agrees?(:slack, {:exactly, slack}, actual), do: actual == slack
  defp agrees?(:slack, {:at_least, slack}, actual), do: actual >= slack
  defp agrees?(_field, expected, actual), do: expected == actual

  property "a random route evaluates as the oracle walks it" do
    check all(spec <- spec(), max_runs: 300) do
      mismatch = mismatches(spec)
      assert mismatch == [], inspect({spec, mismatch}, charlists: :as_lists)
    end
  end

  describe "a route back at 10 on a max_duration of 0, overtime from 4" do
    setup do
      {:ok, problem_data} =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(delivery: [0])
        |> Model.add_vehicle_type(num_available: 1, capacity: [0], max_duration: 0, overtime_start: 4)
        |> Model.set_distance_matrices([[[0, 0], [10, 0]]])
        |> Model.set_duration_matrices([[[0, 0], [10, 0]]])
        |> Model.to_problem_data()

      %{problem_data: problem_data}
    end

    test "ends at 10, with all 10 as time warp and 6 of overtime", %{problem_data: problem_data} do
      {:ok, solution} =
        Native.create_solution_from_routes_with_types(problem_data, [
          {0, {:trips, [%{reload_depot: nil, clients: [1]}]}}
        ])

      assert Native.solution_route_end_time(solution, 0) == 10
      assert Native.solution_route_time_warp(solution, 0) == 10
      assert Native.solution_route_overtime(solution, 0) == 6
    end

    test "in the search as well, where the 10 is no shift along the timeline", %{problem_data: problem_data} do
      route = Native.make_search_route_nif(problem_data, [1], 0, 0)

      assert Native.search_route_time_warp_nif(route) == 10
      assert Native.search_route_timeline_time_warp_nif(route) == 0
      assert Native.search_route_overtime_nif(route) == 6
    end
  end

  describe "a search route back at 300 that lacks a 45 break, due back by 300 on a max_duration of 100" do
    setup do
      {:ok, problem_data} =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(delivery: [0])
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [0],
          time_windows: [{0, 300}],
          max_duration: 100,
          max_drive_between_breaks: 270,
          break_duration: 45
        )
        |> Model.set_distance_matrices([[[0, 300], [0, 0]]])
        |> Model.set_duration_matrices([[[0, 300], [0, 0]]])
        |> Model.to_problem_data()

      %{route: Native.make_search_route_nif(problem_data, [1], 0, 0)}
    end

    test "is 45 late for the break, and 200 over its cap once that is warped back", %{route: route} do
      assert Native.search_route_virtual_breaks_nif(route) == 1
      assert Native.search_route_timeline_time_warp_nif(route) == 45
      assert Native.search_route_time_warp_nif(route) == 45 + 200
    end
  end

  test "every combination of boundary values evaluates as the oracle walks it" do
    failures =
      (time_boundaries() ++ depot_boundaries() ++ load_boundaries() ++ distance_boundaries())
      |> Task.async_stream(&{&1, mismatches(&1)}, ordered: false, timeout: :infinity)
      |> Enum.reject(fn {:ok, {_spec, mismatch}} -> mismatch == [] end)
      |> Enum.map(fn {:ok, failure} -> failure end)

    assert failures == [], failure_report(failures)
  end

  defp failure_report(failures) do
    failures
    |> Enum.group_by(fn {_spec, mismatch} -> Keyword.keys(mismatch) end)
    |> Enum.map_join("\n\n", &failure_group/1)
  end

  defp failure_group({fields, [example | _more] = failures}),
    do:
      "#{length(failures)} combinations disagree on #{inspect(fields)}, for example:\n" <>
        inspect(example, charlists: :as_lists)

  defp spec do
    gen all(
          horizon <- member_of([20, 100, 400]),
          num_clients <- integer_with_bounds(1..4),
          clients <- list_of(client(horizon), length: num_clients),
          vehicle <- vehicle(horizon),
          start_depot <- depot_window(horizon),
          reload_depot <- depot_window(horizon),
          reload_service <- integer_with_bounds(0..div(horizon, 4)),
          trips <- trip_split(num_clients),
          distances <- matrices(num_clients, horizon),
          durations <- matrices(num_clients, horizon)
        ) do
      spec = %{
        start_depot: start_depot,
        reload_depot: reload_depot,
        reload_service: reload_service,
        clients: clients,
        vehicle: vehicle,
        distances: distances,
        durations: durations,
        trips: trips
      }

      spec
      |> with_start_depot_overlapping_vehicle()
      |> without_release_against_duration_cap()
    end
  end

  defp client(horizon) do
    gen all(
          early <- integer_with_bounds(0..horizon),
          late <- one_of([constant(:infinity), map(integer_with_bounds(0..horizon), &(early + &1))]),
          release <- one_of([constant(0), integer_with_bounds(0..release_bound(late, horizon))]),
          service <- integer_with_bounds(0..div(horizon, 4)),
          delivery <- list_of(integer_with_bounds(0..5), length: @dimensions),
          pickup <- list_of(integer_with_bounds(0..5), length: @dimensions)
        ) do
      %{delivery: delivery, pickup: pickup, service: service, tw_early: early, tw_late: late, release: release}
    end
  end

  defp depot_window(horizon) do
    one_of([
      constant(open_window()),
      gen all(
            early <- integer_with_bounds(0..horizon),
            late <- one_of([constant(:infinity), map(integer_with_bounds(0..(2 * horizon)), &(early + &1))])
          ) do
        %{tw_early: early, tw_late: late}
      end
    ])
  end

  defp open_window, do: %{tw_early: 0, tw_late: :infinity}

  defp release_bound(:infinity, horizon), do: 2 * horizon
  defp release_bound(late, _horizon), do: late

  defp vehicle(horizon) do
    gen all(
          early <- integer_with_bounds(0..div(horizon, 2)),
          late <- one_of([constant(:infinity), map(integer_with_bounds(1..(3 * horizon)), &(early + &1))]),
          start_late <-
            one_of([constant(nil), map(integer_with_bounds(0..start_late_bound(early, late, horizon)), &(early + &1))]),
          max_duration <- limit(3 * horizon),
          max_distance <- limit(3 * horizon),
          max_distance_per_trip <- limit(2 * horizon),
          capacity <- list_of(integer_with_bounds(0..10), length: @dimensions),
          profile <- integer_with_bounds(0..(@profiles - 1))
        ) do
      %{
        capacity: capacity,
        tw_early: early,
        tw_late: late,
        start_late: start_late,
        max_duration: max_duration,
        max_distance: max_distance,
        max_distance_per_trip: max_distance_per_trip,
        profile: profile
      }
    end
  end

  defp start_late_bound(_early, :infinity, horizon), do: horizon
  defp start_late_bound(early, late, horizon), do: min(late - early, horizon)

  defp limit(bound), do: one_of([constant(:infinity), integer_with_bounds(0..bound)])

  defp trip_split(num_clients) do
    gen all(
          order <- constant(Enum.to_list(RouteOracle.num_depots()..(RouteOracle.num_depots() + num_clients - 1))),
          shuffled <- shuffle(order),
          cuts <- list_of(boolean(), length: num_clients - 1)
        ) do
      split_at_cuts(shuffled, cuts)
    end
  end

  defp split_at_cuts([first | rest], cuts) do
    rest
    |> Enum.zip(cuts)
    |> Enum.reduce([[first]], &extend_trips/2)
    |> Enum.map(&Enum.reverse/1)
    |> Enum.reverse()
  end

  defp extend_trips({client, true}, trips), do: [[client] | trips]
  defp extend_trips({client, false}, [trip | trips]), do: [[client | trip] | trips]

  defp matrices(num_clients, horizon) do
    size = RouteOracle.num_depots() + num_clients
    list_of(matrix(size, integer_with_bounds(0..div(horizon, 2))), length: @profiles)
  end

  defp matrix(size, cell) do
    gen all(cells <- list_of(cell, length: size * size)) do
      cells |> Enum.chunk_every(size) |> zero_diagonal()
    end
  end

  defp zero_diagonal(rows) do
    rows
    |> Enum.with_index()
    |> Enum.map(fn {row, i} -> List.replace_at(row, i, 0) end)
  end

  defp with_start_depot_overlapping_vehicle(%{start_depot: depot, vehicle: vehicle} = spec),
    do: with_start_depot_overlapping_vehicle(spec, opens_before?(depot, vehicle) and opens_before?(vehicle, depot))

  defp with_start_depot_overlapping_vehicle(spec, true = _overlaps?), do: spec
  defp with_start_depot_overlapping_vehicle(spec, false = _overlaps?), do: %{spec | start_depot: open_window()}

  defp opens_before?(%{tw_early: early}, %{tw_late: late}), do: late == :infinity or early <= late

  defp without_release_against_duration_cap(%{vehicle: %{max_duration: :infinity}} = spec), do: spec

  defp without_release_against_duration_cap(spec), do: %{spec | clients: Enum.map(spec.clients, &%{&1 | release: 0})}

  @horizon 10
  @edge 3

  defp line_matrix(size, step) do
    for i <- 0..(size - 1), do: for(j <- 0..(size - 1), do: abs(i - j) * step)
  end

  defp boundary_spec(clients, trips, vehicle, profile) do
    size = RouteOracle.num_depots() + length(clients)

    %{
      start_depot: open_window(),
      reload_depot: open_window(),
      reload_service: 2,
      clients: clients,
      vehicle: Map.put(vehicle, :profile, profile),
      distances: [line_matrix(size, @edge), line_matrix(size, @edge + 1)],
      durations: [line_matrix(size, @edge), line_matrix(size, @edge + 1)],
      trips: trips
    }
  end

  defp open_vehicle do
    %{
      capacity: [100, 100],
      tw_early: 0,
      tw_late: :infinity,
      start_late: nil,
      max_duration: :infinity,
      max_distance: :infinity,
      max_distance_per_trip: :infinity
    }
  end

  defp boundary_trips, do: [{1, [[2]]}, {2, [[2], [3]]}]

  defp time_boundaries do
    for {num_clients, trips} <- boundary_trips(),
        %{profile: profile, vehicle_early: vehicle_early, early: early, service: service} <- time_corners(),
        vehicle_late <- [:infinity, vehicle_early + 1],
        start_late <- [nil, vehicle_early],
        late <- [early, early + 1, :infinity],
        release <- release_boundaries(late, start_late || vehicle_late),
        vehicle = %{open_vehicle() | tw_early: vehicle_early, tw_late: vehicle_late, start_late: start_late},
        client = time_client(early, late, service, release),
        spec = boundary_spec(List.duplicate(client, num_clients), trips, vehicle, profile),
        cap <- duration_caps(spec),
        do: put_in(spec, [:vehicle, :max_duration], cap)
  end

  defp time_corners,
    do: corners(profile: 0..(@profiles - 1), vehicle_early: 0..@horizon, early: 0..@horizon, service: 0..@horizon)

  defp release_boundaries(late, latest_start) do
    [0, late, after_latest_start(latest_start)]
    |> Enum.filter(&(is_integer(&1) and within_window?(&1, late)))
    |> Enum.uniq()
  end

  defp after_latest_start(:infinity), do: nil
  defp after_latest_start(latest_start), do: latest_start + 1

  defp within_window?(_release, :infinity), do: true
  defp within_window?(release, late), do: release <= late

  defp time_client(early, late, service, release),
    do: %{delivery: [0, 0], pickup: [0, 0], service: service, tw_early: early, tw_late: late, release: release}

  defp duration_caps(%{clients: clients} = spec) do
    elapsed = elapsed(spec)
    released? = Enum.any?(clients, &(&1.release > 0))
    duration_caps(elapsed, released?)
  end

  defp duration_caps(_elapsed, true = _released?), do: [:infinity]
  defp duration_caps(elapsed, false = _released?), do: Enum.uniq([:infinity, max(elapsed, 0), max(elapsed - 1, 0)])

  defp elapsed(spec) do
    walked = RouteOracle.evaluate(spec)
    walked.end_time - walked.start_time
  end

  defp depot_boundaries do
    for {num_clients, trips} <- boundary_trips(),
        start_late <- [nil, 0],
        start_depot <- depot_window_boundaries(),
        reload_depot <- depot_window_boundaries(),
        release <- [0, @horizon + 1, 3 * @horizon],
        vehicle = %{open_vehicle() | start_late: start_late},
        client = time_client(0, :infinity, 1, release),
        spec = boundary_spec(List.duplicate(client, num_clients), trips, vehicle, 0),
        do: %{spec | start_depot: start_depot, reload_depot: reload_depot}
  end

  defp depot_window_boundaries do
    for early <- [0, @horizon],
        late <- [early, early + 1, :infinity],
        do: %{tw_early: early, tw_late: late}
  end

  defp load_boundaries do
    for {num_clients, trips} <- boundary_trips(),
        delivery <- [0, 1, 5],
        pickup <- [0, 1, 5],
        client = %{time_client(0, :infinity, 0, 0) | delivery: [delivery, pickup], pickup: [pickup, delivery]},
        spec = boundary_spec(List.duplicate(client, num_clients), trips, open_vehicle(), 0),
        capacity <- capacity_boundaries(max(delivery, pickup)),
        do: put_in(spec, [:vehicle, :capacity], capacity)
  end

  defp capacity_boundaries(load) do
    for first <- Enum.uniq([0, max(load - 1, 0), load]),
        second <- Enum.uniq([0, max(load - 1, 0), load]),
        do: [first, second]
  end

  defp distance_boundaries do
    for {num_clients, trips} <- boundary_trips(),
        profile <- 0..(@profiles - 1),
        spec =
          boundary_spec(List.duplicate(time_client(0, :infinity, 0, 0), num_clients), trips, open_vehicle(), profile),
        walked = RouteOracle.evaluate(spec),
        max_distance <- Enum.uniq([:infinity, 0, walked.distance, walked.distance - 1]),
        per_trip <- Enum.uniq([:infinity, 0, div(walked.distance, 2), walked.distance - 1]),
        do: %{spec | vehicle: %{spec.vehicle | max_distance: max_distance, max_distance_per_trip: per_trip}}
  end
end
