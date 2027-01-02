defmodule ExVrp.DutyPeriodsTest do
  @moduledoc """
  Duty periods: the time between two rests, held to an `ExVrp.DutyRule`'s
  `:max_duty`, and the driving in each, held to its `:max_drive`.

  The stored routes run a square of 250 a side: depot (0, 0), A (250, 0),
  B (250, 250), C (0, 250), each client served for 30. Driving all of it is
  1000, on duty 1090: one period too long and too much driving for the limits
  of 780 and 540. The solver places the rest that splits it where the 540 of
  driving run out, 40 into the leg from B to C (`ExVrp.PauseWalkTest` covers
  where pauses fall in detail). Client 4 is a rest placed by hand, client 5 a
  break. A window on A pins the start, where the tests need waiting the start
  cannot slide away.
  """
  use ExUnit.Case, async: true

  alias ExVrp.DutyRule
  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.Route
  alias ExVrp.Solution
  alias ExVrp.Solver
  alias ExVrp.StoppingCriteria

  @moduletag :nif_required

  @a 1
  @b 2
  @c 3
  @rest 4
  @break 5
  @service 30
  @rest_duration 660
  @max_duty 780
  @max_duty_drive 540
  @points [{0, 0}, {250, 0}, {250, 250}, {0, 250}, {5000, 0}, {6000, 0}]

  defp vehicle(vehicle_opts) do
    {rule_opts, vehicle_opts} = Keyword.pop(vehicle_opts, :rule, [])

    Keyword.merge(
      [
        num_available: 2,
        capacity: [0],
        unit_distance_cost: 0,
        unit_duration_cost: 1,
        max_drive_between_breaks: 10_000,
        break_duration: 45,
        duty_rule: duty_rule(rule_opts)
      ],
      vehicle_opts
    )
  end

  defp duty_rule(rule_opts) do
    [rest_duration: @rest_duration, max_duty: @max_duty, max_drive: @max_duty_drive]
    |> Keyword.merge(rule_opts)
    |> DutyRule.new()
  end

  defp model(vehicle_opts \\ [], c_opts \\ []) do
    Model.new()
    |> Model.add_depot([])
    |> Model.add_client(service_duration: @service, tw_early: 0, tw_late: 250)
    |> Model.add_client(service_duration: @service)
    |> Model.add_client(Keyword.put(c_opts, :service_duration, @service))
    |> Model.add_client(required: false, is_break: true, is_rest: true)
    |> Model.add_client(required: false, is_break: true)
    |> Model.add_vehicle_type(vehicle(vehicle_opts))
    |> Model.set_euclidean_matrices(@points)
  end

  defp route(visits, vehicle_opts \\ [], c_opts \\ []) do
    {:ok, data} = vehicle_opts |> model(c_opts) |> Model.to_problem_data()
    {:ok, ref} = Native.create_solution_from_routes(data, [visits])
    %Solution{solution_ref: ref, routes: [visits]} |> Solution.routes() |> hd()
  end

  defp pauses(route), do: Enum.map(Route.breaks(route), &{&1.visits_before, &1.drive_before, &1.rest?})

  defp route_cost(route), do: route_cost(route, Native.search_route_empty_nif(route))

  defp route_cost(_route, true = _empty), do: 0

  defp route_cost(route, false = _empty) do
    Native.search_route_fixed_vehicle_cost_nif(route) + Native.search_route_distance_cost_nif(route) +
      Native.search_route_duration_cost_nif(route) + Native.search_route_time_warp_nif(route) +
      Native.search_route_excess_distance_nif(route)
  end

  describe "stored routes" do
    test "a route too long for one period gets the rest that splits it, where its driving runs out" do
      route = route([@a, @b, @c])

      assert pauses(route) == [{2, 40, true}]
      assert Route.duty_excess(route) == 0
      assert Route.time_warp(route) == 0
      assert Route.duration(route) == 1090 + @rest_duration
    end

    test "a rest that splits the route into periods that fit leaves no excess" do
      route = route([@a, @b, @rest, @c])

      assert Route.duty_excess(route) == 0
      assert Route.time_warp(route) == 0
      assert Route.duration(route) == 1090 + @rest_duration
    end

    test "a rest placed by hand on a leg the period has room for is taken at the leg's end" do
      route = route([@a, @rest, @b, @c])

      assert pauses(route) == [{1, 250, true}]
      assert Route.duty_excess(route) == 0
    end

    test "waiting before the first visit after a rest lengthens the rest" do
      route = route([@a, @b, @rest, @c], [], tw_early: 3000)

      assert Route.wait_duration(route) > 0
      assert Route.duty_excess(route) == 0
    end

    test "a wait after the walk's rest lengthens the rest, not the next period" do
      waiting = route([@a, @b, @c], [], tw_early: 3000)

      assert Route.wait_duration(waiting) > 0
      assert pauses(waiting) == [{2, 40, true}]
      assert Route.duty_excess(waiting) == 0
    end

    test "duty and driving before the route join its first period, duty after it its last" do
      # 300 of duty before: 480 left, used up 200 into the leg from A to B; the next period's
      # driving then runs out 240 into the way back.
      assert pauses(route([@a, @b, @c], rule: [duty_carry_in: 300])) == [{1, 200, true}, {3, 240, true}]
      # 100 of driving before: 440 left, used up 190 into the leg from A to B, and the next
      # period's 540 run out 230 into the way back.
      assert pauses(route([@a, @b, @c], rule: [drive_carry_in: 100])) == [{1, 190, true}, {3, 230, true}]
      # 300 of duty after: the last period of 490 cannot take it, so a rest comes on arrival.
      assert pauses(route([@a, @b, @c], rule: [duty_after_end: 300])) == [{2, 40, true}, {3, 250, true}]
    end

    test "a break placed by hand is kept, and counts as duty" do
      # 220 into the leg from B to C the period's 780 are up, so its rest comes before the break.
      route = route([@a, @b, @break, @c], rule: [max_drive: :infinity])

      assert pauses(route) == [{2, 220, true}, {2, 250, false}]
      assert Route.duty_excess(route) == 0
    end

    test "max_drive still bounds the whole route, across its rests" do
      route = route([@a, @b, @rest, @c], max_drive: 900)

      assert Route.duty_excess(route) == 0
      assert Route.drive_excess(route) == 100
    end

    test "breaks/1 tells a rest from a break" do
      pauses = Route.breaks(route([@a, @break, @b, @rest, @c]))

      assert Enum.map(pauses, & &1.rest?) == [false, true]
      assert Enum.map(pauses, &(&1.end_service - &1.start_service)) == [45, @rest_duration]
    end
  end

  describe "search routes" do
    test "a search route prices the rests it places as the stored route does, none virtual" do
      {:ok, data} = Model.to_problem_data(model())
      search_route = Native.make_search_route_nif(data, [@a, @b, @c], 0, 0)
      stored = route([@a, @b, @c])

      assert Native.search_route_virtual_breaks_nif(search_route) == 0
      assert Native.search_route_time_warp_nif(search_route) == Route.time_warp(stored)
      assert Native.search_route_duration_nif(search_route) == Route.duration(stored)
    end

    test "an empty route's carries join no period" do
      {:ok, data} = [rule: [duty_carry_in: 700, duty_after_end: 100]] |> model() |> Model.to_problem_data()
      search_route = Native.make_search_route_nif(data, [], 0, 0)

      assert Native.search_route_duration_nif(search_route) == 0
      assert Native.search_route_time_warp_nif(search_route) == 0
    end

    test "a search route with its rests in place prices them as the stored route does" do
      {:ok, data} = Model.to_problem_data(model())
      search_route = Native.make_search_route_nif(data, [@a, @b, @rest, @c], 0, 0)

      assert Native.search_route_time_warp_nif(search_route) == 0
      assert Native.search_route_duration_nif(search_route) == Route.duration(route([@a, @b, @rest, @c]))
    end

    for {name, from, to, u_idx, v_idx} <- [
          {"a client into a route with a rest", [@c], [@a, @b, @rest], 1, 3},
          {"a client out of a route with a rest", [@a, @b, @rest, @c], [], 4, 0},
          {"a client across a rest within its period", [@a, @rest, @b, @c], [], 1, 0},
          {"a client onto a route the walk rests on", [@c], [@a, @b], 1, 2}
        ] do
      test "moving #{name} is priced exactly" do
        {:ok, data} = Model.to_problem_data(model())
        {:ok, evaluator} = Native.create_cost_evaluator(load_penalties: [0.0], tw_penalty: 1.0, dist_penalty: 1.0)

        from_visits = unquote(from)
        to_visits = unquote(to) -- from_visits
        route1 = Native.make_search_route_nif(data, from_visits, 0, 0)
        route2 = Native.make_search_route_nif(data, to_visits, 1, 0)
        before = route_cost(route1) + route_cost(route2)

        op = Native.create_exchange10_nif(data)
        u = Native.search_route_get_node_nif(route1, unquote(u_idx))
        v = Native.search_route_get_node_nif(route2, unquote(v_idx))
        delta = Native.exchange10_evaluate_nif(op, u, v, evaluator)

        :ok = Native.exchange10_apply_nif(op, u, v)
        Native.search_route_update_nif(route1)
        Native.search_route_update_nif(route2)

        assert delta == route_cost(route1) + route_cost(route2) - before
      end
    end
  end

  describe "every improving move" do
    @second_rest 6
    @sweep_points @points ++ [{7000, 0}]

    # Reduced rests, extended drives or both on both types, with different limits and counts,
    # or neither.
    defp allowances(:plain, _type), do: []
    defp allowances(:reduced, :first), do: [reduced_max_duty: 900, max_reduced_rests: 1]
    defp allowances(:reduced, :second), do: [reduced_max_duty: 820, max_reduced_rests: 2]
    defp allowances(:extended, :first), do: [extended_max_drive: 600, max_extended_drives: 1]
    defp allowances(:extended, :second), do: [extended_max_drive: 540, max_extended_drives: 2]
    defp allowances(:both, type), do: allowances(:reduced, type) ++ allowances(:extended, type)

    defp sweep_data(allowances) do
      first =
        vehicle(rule: [duty_carry_in: 120, drive_carry_in: 60, duty_after_end: 40] ++ allowances(allowances, :first))

      second =
        vehicle(
          rule:
            [rest_duration: 600, max_duty: 700, max_drive: 480, drive_carry_in: 60, duty_after_end: 90] ++
              allowances(allowances, :second)
        )

      {:ok, data} =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(service_duration: @service)
        |> Model.add_client(service_duration: @service, tw_early: 900, tw_late: 5000)
        |> Model.add_client(service_duration: @service)
        |> Model.add_client(required: false, is_break: true, is_rest: true)
        |> Model.add_client(required: false, is_break: true)
        |> Model.add_client(required: false, is_break: true, is_rest: true)
        |> Model.add_vehicle_type(first)
        |> Model.add_vehicle_type(second)
        |> Model.set_euclidean_matrices(@sweep_points)
        |> Model.to_problem_data()

      data
    end

    defp operator(:exchange10),
      do: {&Native.create_exchange10_nif/1, &Native.exchange10_evaluate_nif/4, &Native.exchange10_apply_nif/3}

    defp operator(:exchange20),
      do: {&Native.create_exchange20_nif/1, &Native.exchange20_evaluate_nif/4, &Native.exchange20_apply_nif/3}

    defp operator(:exchange21),
      do: {&Native.create_exchange21_nif/1, &Native.exchange21_evaluate_nif/4, &Native.exchange21_apply_nif/3}

    defp operator(:swap_tails),
      do: {&Native.create_swap_tails_nif/1, &Native.swap_tails_evaluate_nif/4, &Native.swap_tails_apply_nif/3}

    defp improving_move_mismatches(allowances, name, {visits1, visits2}, u_idx, v_idx) do
      {create, evaluate, apply} = operator(name)
      data = sweep_data(allowances)
      {:ok, evaluator} = Native.create_cost_evaluator(load_penalties: [0.0], tw_penalty: 1.0, dist_penalty: 1.0)

      route1 = Native.make_search_route_nif(data, visits1, 0, 0)
      route2 = Native.make_search_route_nif(data, visits2, 1, 1)
      before = route_cost(route1) + route_cost(route2)

      op = create.(data)
      u = Native.search_route_get_node_nif(route1, u_idx)
      v = Native.search_route_get_node_nif(route2, v_idx)

      improving_move_mismatch(evaluate.(op, u, v, evaluator), op, u, v, apply, {route1, route2}, before)
    end

    defp improving_move_mismatch(delta, _op, _u, _v, _apply, _routes, _before) when delta >= 0, do: []

    defp improving_move_mismatch(delta, op, u, v, apply, {route1, route2}, before) do
      :ok = apply.(op, u, v)
      Native.search_route_update_nif(route1)
      Native.search_route_update_nif(route2)

      case route_cost(route1) + route_cost(route2) - before do
        ^delta -> []
        applied -> [{delta, applied}]
      end
    end

    for {allowances, suffix} <- [
          {:plain, ""},
          {:reduced, ", with reduced rests"},
          {:extended, ", with extended drives"},
          {:both, ", with reduced rests and extended drives"}
        ] do
      test "is priced exactly, across rests, breaks, carries and vehicle types#{suffix}" do
        assert improving_move_mismatches(unquote(allowances)) == []
      end
    end

    defp improving_move_mismatches(allowances) do
      route_pairs = [
        {[@a, @b, @rest, @c], []},
        {[@a, @rest, @b], [@c]},
        {[@rest, @a, @b], [@c]},
        {[@a, @b, @c, @rest], []},
        {[@a, @break, @b, @rest, @c], []},
        {[@a, @rest, @second_rest, @b], [@c]},
        {[@a, @rest, @b, @second_rest, @c], []},
        {[@b, @c], [@a, @rest]},
        {[@c, @rest], [@a, @second_rest, @b]},
        {[@a, @rest, @break, @second_rest, @b], [@c]},
        {[@break, @rest, @a, @b], [@c, @second_rest]},
        {[@a, @second_rest, @b, @break], [@rest, @c]},
        {[@rest, @second_rest, @a], [@b, @c]}
      ]

      for name <- [:exchange10, :exchange20, :exchange21, :swap_tails],
          {visits1, visits2} = routes <- route_pairs,
          u_idx <- 1..length(visits1),
          v_idx <- 0..length(visits2),
          mismatch <- improving_move_mismatches(allowances, name, routes, u_idx, v_idx),
          do: {name, routes, u_idx, v_idx, mismatch}
    end
  end

  describe "every move within a long route" do
    # Ten clients along a zigzag, two rests and a break: routes long enough
    # that the stretch an intra-route move jumps reads the route's duty table
    # rather than folding node by node.
    @long_clients 1..10
    @long_rest 11
    @long_second_rest 12
    @long_break 13

    defp long_data(allowances) do
      points = [{0, 0} | Enum.map(@long_clients, &{100 * &1, rem(&1, 3) * 80})] ++ [{0, 0}, {0, 0}, {0, 0}]

      rule =
        [rest_duration: 600, max_duty: 700, max_drive: 480, duty_carry_in: 90, drive_carry_in: 60] ++
          allowances(allowances, :second)

      model =
        Enum.reduce(@long_clients, Model.add_depot(Model.new(), []), fn client, model ->
          Model.add_client(model, service_duration: @service, tw_early: 0, tw_late: long_tw_late(client))
        end)

      {:ok, data} =
        model
        |> Model.add_client(required: false, is_break: true, is_rest: true)
        |> Model.add_client(required: false, is_break: true, is_rest: true)
        |> Model.add_client(required: false, is_break: true)
        |> Model.add_vehicle_type(vehicle(rule: rule))
        |> Model.set_euclidean_matrices(points)
        |> Model.to_problem_data()

      data
    end

    defp long_tw_late(6), do: 2500
    defp long_tw_late(_client), do: 100_000

    defp intra_route_move(data, name, visits, u_idx, v_idx) do
      {create, evaluate, apply} = operator(name)
      {:ok, evaluator} = Native.create_cost_evaluator(load_penalties: [0.0], tw_penalty: 1.0, dist_penalty: 1.0)

      route = Native.make_search_route_nif(data, visits, 0, 0)
      before = route_cost(route)
      op = create.(data)
      u = Native.search_route_get_node_nif(route, u_idx)
      v = Native.search_route_get_node_nif(route, v_idx)

      apply_evaluated(evaluate.(op, u, v, evaluator), fn -> apply.(op, u, v) end, route, before)
    end

    defp apply_evaluated(0, _apply, _route, _before), do: []

    defp apply_evaluated(delta, apply, route, before) do
      :ok = apply.()
      Native.search_route_update_nif(route)
      [{delta, route_cost(route) - before}]
    end

    for {allowances, suffix} <- [
          {:plain, ""},
          {:reduced, ", with reduced rests"},
          {:extended, ", with extended drives"},
          {:both, ", with reduced rests and extended drives"}
        ] do
      test "is priced exactly when improving, and never above what it costs#{suffix}" do
        assert_long_route_moves_priced(unquote(allowances))
      end
    end

    defp assert_long_route_moves_priced(allowances) do
      data = long_data(allowances)
      clients = Enum.to_list(@long_clients)

      routes = [
        clients,
        Enum.reverse(clients),
        List.insert_at(List.insert_at(clients, 8, @long_second_rest), 4, @long_rest),
        [1, 2, @long_rest, 3, 4, 5, @long_break, 6, 7, @long_second_rest, 8, 9, 10],
        [@long_rest | Enum.take(clients, 5)] ++ [@long_second_rest | Enum.drop(clients, 5)]
      ]

      evaluated =
        for name <- [:exchange10, :exchange20, :exchange21],
            visits <- routes,
            u_idx <- 1..length(visits),
            v_idx <- 1..length(visits),
            u_idx != v_idx,
            {delta, applied} <- intra_route_move(data, name, visits, u_idx, v_idx),
            do: {name, visits, u_idx, v_idx, delta, applied}

      improving = Enum.filter(evaluated, fn {_name, _visits, _u, _v, delta, _applied} -> delta < 0 end)

      assert Enum.any?(improving, fn {_name, _visits, u_idx, v_idx, _delta, _applied} -> abs(u_idx - v_idx) >= 5 end)
      assert Enum.reject(improving, fn {_name, _visits, _u, _v, delta, applied} -> delta == applied end) == []
      assert Enum.reject(evaluated, fn {_name, _visits, _u, _v, delta, applied} -> delta <= applied end) == []
    end
  end

  describe "pool" do
    test "a vehicle without a shift gets breaks for each duty period, not the cap for each" do
      {:ok, data} = Model.to_problem_data(model())
      breaks_per_period = div(@max_duty_drive + 10_000 - 1, 10_000) + 1
      periods_per_vehicle = 14 + 1

      assert length(Native.problem_data_break_clients(data)) == 1 + 2 * periods_per_vehicle * breaks_per_period
    end
  end

  describe "break repair" do
    test "a break that pushes a period past max_duty gets the rest that fixes it" do
      vehicle_opts = [num_available: 1, max_drive_between_breaks: 900, rule: [max_duty: 1100, max_drive: :infinity]]
      {:ok, data} = vehicle_opts |> model() |> Model.to_problem_data()
      {:ok, seed} = Native.create_solution_from_routes(data, [[@a, @b, @c]])
      {:ok, evaluator} = Native.create_cost_evaluator(load_penalties: [0.0], tw_penalty: 1000.0, dist_penalty: 1.0)

      {:ok, ref} = Native.local_search_search_only(seed, data, evaluator)
      [route] = Solution.routes(%Solution{solution_ref: ref, routes: Native.solution_routes(ref)})

      assert Route.clock_excess(route) == 0
      assert Route.duty_excess(route) == 0
      assert Enum.any?(Route.breaks(route), & &1.rest?)
    end
  end

  describe "a multi-trip route's start and end" do
    # Client 1 (window [0, 100]) on the first trip, client 2 on the second, each 100 from the
    # depot. Client 2's release time or window holds the second trip back. Walking the pauses
    # forward, the second trip's hold once leaked into the route's start time (VRP-42).
    defp two_trip_timing(client_two_opts, rule_opts) do
      {:ok, data} =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(delivery: [1], tw_early: 0, tw_late: 100)
        |> Model.add_client([delivery: [1]] ++ client_two_opts)
        |> Model.add_vehicle_type([num_available: 1, capacity: [1], reload_depots: [0], max_reloads: 1] ++ rule_opts)
        |> Model.set_euclidean_matrices([{0, 0}, {100, 0}, {100, 0}])
        |> Model.to_problem_data()

      trips = [%{reload_depot: nil, clients: [1]}, %{reload_depot: 0, clients: [2]}]
      {:ok, ref} = Native.create_solution_from_routes_with_types(data, [{0, {:trips, trips}}])
      schedule = Native.solution_route_schedule(ref, 0)
      {_, first_start, _, _, _, _} = hd(schedule)
      {_, _, last_end, _, _, _} = List.last(schedule)

      %{
        start_time: Native.solution_route_start_time(ref, 0),
        end_time: Native.solution_route_end_time(ref, 0),
        time_warp: Native.solution_route_time_warp(ref, 0),
        schedule_start: first_start,
        schedule_end: last_end,
        schedule_time_warp: schedule |> Enum.map(&elem(&1, 5)) |> Enum.sum()
      }
    end

    @rest_rule [
      max_drive_between_breaks: 10_000,
      break_duration: 45,
      duty_rule: DutyRule.new(rest_duration: 660, max_duty: 780, max_drive: 540)
    ]

    for {label, client_two_opts, rule_opts} <- [
          {"a release time, no rule", [release_time: 600], []},
          {"a release time, a rest rule", [release_time: 600], @rest_rule},
          {"a window, a rest rule", [tw_early: 700], @rest_rule}
        ] do
      test "agree with the schedule under #{label}" do
        timing = two_trip_timing(unquote(client_two_opts), unquote(Macro.escape(rule_opts)))

        assert timing.start_time == 0
        assert timing.end_time == timing.schedule_end
        assert timing.time_warp == timing.schedule_time_warp
      end
    end
  end

  describe "solving" do
    @day 1440

    defp ring_model(num_clients, radius, horizon_days) do
      points =
        for idx <- 0..(num_clients - 1) do
          angle = 2 * :math.pi() * idx / num_clients
          {round(radius * :math.cos(angle)), round(radius * :math.sin(angle))}
        end

      vehicle = [
        num_available: 1,
        capacity: [0],
        unit_distance_cost: 1,
        unit_duration_cost: 1,
        time_windows: [{0, horizon_days * @day}],
        shift_duration: horizon_days * @day,
        max_drive_between_breaks: 270,
        break_duration: 45,
        duty_rule: duty_rule([])
      ]

      points
      |> Enum.reduce(Model.add_depot(Model.new(), []), fn _point, model ->
        Model.add_client(model, service_duration: 60)
      end)
      |> Model.add_vehicle_type(vehicle)
      |> Model.set_euclidean_matrices([{0, 0} | points])
    end

    defp solve(model) do
      {:ok, result} = Solver.solve(model, stop: StoppingCriteria.max_iterations(400), num_starts: 1, seed: 1)
      result.best
    end

    defp duty_periods(route) do
      [{_depot, _trip, start, _end, _wait, _tw} | _rest] = Route.schedule(route)
      rests = Enum.filter(Route.breaks(route), & &1.rest?)
      bounds = [start | Enum.flat_map(rests, &[&1.start_service, &1.end_service])] ++ [Route.end_time(route)]

      bounds |> Enum.chunk_every(2) |> Enum.map(fn [from, to] -> to - from end)
    end

    test "a route of several days' work gets the rests that keep every duty period legal" do
      solution = 8 |> ring_model(300, 6) |> solve()
      [route] = Solution.routes(solution)

      assert Solution.feasible?(solution)
      assert length(Route.visits(route)) == 8
      assert Route.duty_excess(route) == 0
      assert Route.clock_excess(route) == 0

      periods = duty_periods(route)
      assert length(periods) >= 3
      assert Enum.all?(periods, &(&1 <= @max_duty))
    end

    test "rests come back as rests, each lasting the rest duration" do
      [route] = 8 |> ring_model(300, 6) |> solve() |> Solution.routes()
      rests = Enum.filter(Route.breaks(route), & &1.rest?)

      assert rests != []
      assert Enum.all?(rests, &(&1.end_service - &1.start_service == @rest_duration))
    end

    test "a route that fits one duty period takes no rest" do
      [route] = 4 |> ring_model(60, 4) |> solve() |> Solution.routes()

      assert Route.duty_excess(route) == 0
      refute Enum.any?(Route.breaks(route), & &1.rest?)
    end

    test "work that does not fit the horizon once rested is infeasible" do
      refute 8 |> ring_model(300, 2) |> solve() |> Solution.feasible?()
    end

    test "a warm start marks each rest :rest, so a changed model resumes it as a rest" do
      model = ring_model(8, 300, 6)
      {:ok, [visits]} = model |> solve() |> Solution.warm_start()
      [vehicle_type] = model.vehicle_types
      changed = %{model | vehicle_types: [%{vehicle_type | num_available: 2}]}

      {:ok, resumed} =
        Solver.solve(changed, initial_routes: [visits], stop: StoppingCriteria.max_iterations(0), num_starts: 1)

      [route] = Solution.routes(resumed.best)
      num_rests = Enum.count(visits, &(&1 == :rest))

      assert num_rests > 0
      assert Enum.all?(visits, &(&1 in [:break, :rest] or &1 in 1..8))
      assert Enum.count(Route.breaks(route), & &1.rest?) == num_rests
    end
  end

  describe "validation" do
    defp validation_errors(vehicle_opts) do
      {:error, errors} = vehicle_opts |> model() |> Model.validate()
      errors
    end

    test "a duty limit must be positive or :infinity" do
      assert Enum.any?(validation_errors(rule: [max_duty: 0]), &(&1 =~ "max_duty and max_drive must be positive"))
    end

    test "a duty limit needs a rest duration" do
      assert Enum.any?(validation_errors(rule: [rest_duration: 0]), &(&1 =~ "needs a positive rest_duration"))
    end

    test "a duty limit needs a break limit" do
      errors = validation_errors(max_drive_between_breaks: :infinity, break_duration: 0)

      assert Enum.any?(errors, &(&1 =~ "needs a positive rest_duration"))
    end

    test "a rest duration must be an integer" do
      assert Enum.any?(validation_errors(rule: [rest_duration: :infinity]), &(&1 =~ "rest_duration"))

      assert Enum.any?(
               validation_errors(shift_duration: 2000, rule: [rest_duration: :infinity]),
               &(&1 =~ "rest_duration")
             )
    end

    test "a duty rule must be an ExVrp.DutyRule" do
      errors = validation_errors(duty_rule: %{max_duty: @max_duty, rest_duration: @rest_duration})

      assert Enum.any?(errors, &(&1 =~ "must be nil or an ExVrp.DutyRule"))
    end

    test "a carry that alone overruns its limit is rejected" do
      assert Enum.any?(validation_errors(rule: [duty_carry_in: @max_duty + 1]), &(&1 =~ "exceeds its limit"))
      assert Enum.any?(validation_errors(rule: [drive_carry_in: @max_duty_drive + 1]), &(&1 =~ "exceeds its limit"))
    end
  end
end
