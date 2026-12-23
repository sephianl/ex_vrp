defmodule ExVrp.PauseWalkTest do
  @moduledoc """
  Under a duty rule the solver places a route's breaks and daily rests while it prices the
  route (`PauseWalk` in the C++ core): it drives each leg until a break clock or the duty
  period runs out and pauses there, part-way along the leg if that is where it runs out. A
  stored route and a search route price a route alike, and so do the moves the search
  evaluates, so placing the pauses after the search changes no cost.

  Times are minutes: 13 h of duty (780), 9 h of driving (540) and an 11 h rest (660) per
  period, a 45 minute break after 4.5 h of driving (270).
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

  @max_duty 780
  @max_drive 540
  @rest_duration 660
  @break_drive 270
  @break_duration 45
  @day 1440

  # A drive clock no route here runs out, for the tests about rests alone.
  @no_breaks [max_drive_between_breaks: 10_000]

  defp vehicle(rule_opts, vehicle_opts \\ []) do
    rule =
      [rest_duration: @rest_duration, max_duty: @max_duty, max_drive: @max_drive]
      |> Keyword.merge(rule_opts)
      |> DutyRule.new()

    Keyword.merge(
      [
        num_available: 1,
        capacity: [0],
        unit_distance_cost: 0,
        unit_duration_cost: 1,
        time_windows: [{0, 10 * @day}],
        shift_duration: 10 * @day,
        max_drive_between_breaks: @break_drive,
        break_duration: @break_duration,
        duty_rule: rule
      ],
      vehicle_opts
    )
  end

  # Locations on a line at the given positions, the depot at 0, so every leg is the distance
  # between two of them.
  defp line_model(positions, services, rule_opts \\ [], vehicle_opts \\ []) do
    services
    |> Enum.reduce(Model.add_depot(Model.new(), []), fn service, model ->
      Model.add_client(model, service_duration: service)
    end)
    |> Model.add_vehicle_type(vehicle(rule_opts, vehicle_opts))
    |> Model.set_euclidean_matrices(Enum.map([0 | positions], &{&1, 0}))
  end

  defp stored_route(model, visits) do
    {:ok, data} = Model.to_problem_data(model)
    {:ok, ref} = Native.create_solution_from_routes(data, [visits])
    %Solution{solution_ref: ref, routes: [visits]} |> Solution.routes() |> hd()
  end

  defp pauses(route), do: Enum.map(Route.breaks(route), &{&1.visits_before, &1.drive_before, &1.rest?})

  describe "where pauses fall" do
    test "a leg of 11 h plans with one rest along the way" do
      solution =
        [660]
        |> line_model([30])
        |> Solver.solve(stop: StoppingCriteria.max_iterations(50), num_starts: 1, seed: 1)
        |> then(fn {:ok, result} -> result.best end)

      assert Solution.feasible?(solution)
      [route] = Solution.routes(solution)
      assert Route.visits(route) == [1]

      outbound = Enum.filter(Route.breaks(route), &(&1.visits_before == 0))
      assert [rest] = Enum.filter(outbound, & &1.rest?)
      assert rest.drive_before > 0 and rest.drive_before < 660
      assert Route.duty_excess(route) == 0
      assert Route.time_warp(route) == 0
    end

    test "a rest falls where the period's driving runs out, part-way along the leg" do
      # Legs of 250, 250, 300 and 800 back: the 9 h of driving run out 40 into the third, and
      # again 280 into the way back.
      route = [250, 500, 800] |> line_model([30, 30, 30], [], @no_breaks) |> stored_route([1, 2, 3])

      assert pauses(route) == [{2, 40, true}, {3, 280, true}]
      assert Route.duty_excess(route) == 0
      assert Route.duration(route) == 1600 + 90 + 2 * @rest_duration
    end

    test "a break falls where the drive clock runs out, and the clock restarts there" do
      route = [600] |> line_model([0], max_drive: 600, max_duty: 900) |> stored_route([1])

      # The 600 of driving out use up the period's, so it rests where the way back begins.
      assert pauses(route) == [{0, 270, false}, {0, 540, false}, {1, 0, true}, {1, 270, false}, {1, 540, false}]
    end

    test "a rest comes instead of a break that would push the period past its duty" do
      # 270 of driving, then 45 of break would end at 315, past 300.
      route = [600] |> line_model([0], max_duty: 300, max_drive: 600) |> stored_route([1])

      assert [{0, 270, true} | _rest] = pauses(route)
    end

    test "a rest comes before a visit that would end past the period's duty, at the leg's end" do
      route =
        [100, 200]
        |> line_model([400, 400], [], @no_breaks)
        |> stored_route([1, 2])

      # 100 + 400 + 100 + 400 > 780: the rest is taken on arrival at the second client.
      assert pauses(route) == [{1, 100, true}]
    end

    test "a wait at least a rest long is taken as the rest, at no cost in time" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(service_duration: 30, tw_early: 0, tw_late: 150)
        |> Model.add_client(service_duration: 30, tw_early: 2000, tw_late: 3000)
        |> Model.add_vehicle_type(vehicle([], @no_breaks))
        |> Model.set_euclidean_matrices([{0, 0}, {100, 0}, {200, 0}])

      route = stored_route(model, [1, 2])

      assert [{1, 100, true}] = pauses(route)
      assert Route.duty_excess(route) == 0
      assert Route.time_warp(route) == 0
    end

    test "the first periods that would rest for their driving drive to extended_max_drive instead" do
      model = fn count ->
        line_model([600], [0], [extended_max_drive: 600, max_extended_drives: count], @no_breaks)
      end

      assert pauses(stored_route(model.(0), [1])) == [{0, 540, true}, {1, 480, true}]
      assert pauses(stored_route(model.(1), [1])) == [{1, 0, true}, {1, 540, true}]
      assert pauses(stored_route(model.(2), [1])) == [{1, 0, true}]
    end

    test "duty before the route joins its first period, so its rest comes sooner" do
      model = fn carry -> line_model([250, 500, 800], [30, 30, 30], [drive_carry_in: carry], @no_breaks) end

      assert pauses(stored_route(model.(0), [1, 2, 3])) == [{2, 40, true}, {3, 280, true}]
      assert pauses(stored_route(model.(100), [1, 2, 3])) == [{1, 190, true}, {3, 180, true}, {3, 720, true}]
    end
  end

  describe "pauses on the route" do
    test "a rest placed by hand is kept, and the walk places the others from there" do
      model = line_model([250, 500, 800], [30, 30, 30], [], @no_breaks)
      {:ok, data} = Model.to_problem_data(model)
      [rest | _rests] = Native.problem_data_rest_clients(data)

      route = stored_route(model, [1, rest, 2, 3])

      # The rest on the leg into 2 is taken at the leg's end, as the period had room for the
      # leg; the next period's 540 of driving then run out 240 and 780 into the way back.
      assert pauses(route) == [{1, 250, true}, {3, 240, true}, {3, 780, true}]
      assert Route.duty_excess(route) == 0
    end

    test "writing the walk's own pauses onto the route prices it the same" do
      for positions <- [[250, 500, 800], [660], [300, 600, 1200, 1300]] do
        services = Enum.map(positions, fn _position -> 30 end)
        model = line_model(positions, services)
        {:ok, data} = Model.to_problem_data(model)
        visits = Enum.to_list(1..length(positions))
        walked = stored_route(model, visits)

        written = write_pauses(visits, Route.breaks(walked), data)
        rewalked = stored_route(model, written)

        assert pauses(rewalked) == pauses(walked)
        assert Route.duration(rewalked) == Route.duration(walked)
        assert Route.time_warp(rewalked) == Route.time_warp(walked)
      end
    end
  end

  describe "search routes" do
    test "price a route's pauses as the stored route does" do
      for positions <- [[250, 500, 800], [660], [300, 600, 1200, 1300]],
          rule_opts <- [[], [reduced_max_duty: 900, max_reduced_rests: 2], [duty_carry_in: 200, duty_after_end: 100]] do
        services = Enum.map(positions, fn _position -> 30 end)
        model = line_model(positions, services, rule_opts)
        {:ok, data} = Model.to_problem_data(model)
        visits = Enum.to_list(1..length(positions))
        stored = stored_route(model, visits)
        search = Native.make_search_route_nif(data, visits, 0, 0)

        assert Native.search_route_duration_nif(search) == Route.duration(stored), inspect({positions, rule_opts})
        assert Native.search_route_time_warp_nif(search) == Route.time_warp(stored), inspect({positions, rule_opts})
        assert Native.search_route_virtual_breaks_nif(search) == 0
      end
    end
  end

  describe "against a brute-force placer" do
    # Drives each leg a minute at a time and pauses as soon as the next minute would break a
    # limit: the rule PauseWalk computes in closed form.
    defp brute_force(legs, services, limits) do
      state = %{duty: 0, drive: 0, clock: 0, located: true, pauses: []}

      legs
      |> Enum.zip(services ++ [0])
      |> Enum.with_index()
      |> Enum.reduce(state, fn {{leg, service}, idx}, state ->
        state = Enum.reduce(0..(leg - 1)//1, state, &drive_minute(&2, idx, &1, limits))
        arrive(state, idx, leg, service, limits)
      end)
      |> Map.fetch!(:pauses)
      |> Enum.reverse()
    end

    defp drive_minute(state, idx, at, limits) do
      state = pause_before(state, idx, at, limits)
      %{state | duty: state.duty + 1, drive: state.drive + 1, clock: state.clock + 1}
    end

    defp pause_before(state, idx, at, %{duty: duty, drive: drive, break: break} = limits) do
      cond do
        state.drive + 1 > drive or state.duty + 1 > duty ->
          pause_before(rest(state, idx, at), idx, at, limits)

        state.clock + 1 > break and state.duty + @break_duration > duty ->
          pause_before(rest(state, idx, at), idx, at, limits)

        state.clock + 1 > break ->
          pause_before(take_break(state, idx, at), idx, at, limits)

        true ->
          state
      end
    end

    defp arrive(state, idx, leg, service, %{duty: duty}) do
      keep = max(state.duty + service - duty, 0)
      split = max(state.duty - duty, 0) + max(service - duty, 0)
      state = if state.located and split < keep, do: rest(state, idx, leg), else: state
      %{state | duty: state.duty + service, located: true}
    end

    defp rest(state, idx, at),
      do: %{state | duty: 0, drive: 0, clock: 0, located: false, pauses: [{idx, at, true} | state.pauses]}

    defp take_break(state, idx, at),
      do: %{state | duty: state.duty + @break_duration, clock: 0, pauses: [{idx, at, false} | state.pauses]}

    test "places every pause where minute-by-minute driving does" do
      :rand.seed(:exsss, {22, 12, 2026})

      mismatches =
        for _case <- 1..150,
            num_clients = Enum.random(1..5),
            positions = Enum.scan(1..num_clients, 0, fn _client, at -> at + Enum.random(0..500) end),
            services = Enum.map(positions, fn _position -> Enum.random(0..200) end),
            limits = %{duty: Enum.random(400..900), drive: Enum.random(250..600), break: Enum.random(100..400)},
            model =
              line_model(positions, services, [max_duty: limits.duty, max_drive: limits.drive],
                max_drive_between_breaks: limits.break
              ),
            route = stored_route(model, Enum.to_list(1..num_clients)),
            legs = Enum.zip_with([0 | positions], positions ++ [0], &abs(&2 - &1)),
            expected = brute_force(legs, services, limits),
            pauses(route) != expected,
            do: {positions, services, limits, pauses(route), expected}

      assert mismatches == []
    end
  end

  defp write_pauses(visits, breaks, data) do
    rests = Native.problem_data_rest_clients(data)
    plain = Native.problem_data_break_clients(data) -- rests

    {written, pools} =
      visits
      |> Enum.with_index()
      |> Enum.flat_map_reduce({rests, plain}, fn {visit, idx}, pools ->
        breaks |> Enum.filter(&(&1.visits_before == idx)) |> take_pauses(pools, [visit])
      end)

    {home, _pools} = breaks |> Enum.filter(&(&1.visits_before == length(visits))) |> take_pauses(pools, [])
    written ++ home
  end

  defp take_pauses(pauses, pools, tail) do
    {taken, pools} =
      Enum.map_reduce(pauses, pools, fn
        %{rest?: true}, {[rest | rests], plain} -> {rest, {rests, plain}}
        %{rest?: false}, {rests, [break | plain]} -> {break, {rests, plain}}
      end)

    {taken ++ tail, pools}
  end
end
