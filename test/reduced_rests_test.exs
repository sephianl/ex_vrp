defmodule ExVrp.ReducedRestsTest do
  @moduledoc """
  Reduced daily rests: up to `:max_reduced_rests` duty periods of a route that end at a rest
  may run to `:reduced_max_duty` instead of `:max_duty` (EU 561/2006 art. 8(4)). As the solver
  walks a route placing its rests, the first periods that would otherwise rest for their duty run
  long; the route's last period ends at its end depot, not at a rest, so it never does: when it
  would end past `:max_duty`, a rest comes on arrival there instead.

  The stored routes put every client on the depot, so a period's duty is the service of its
  clients, which no rest can split: client 1 to 4 each serve 840 (14 h), client 5 and 6 serve
  700, 7 to 9 are rests. With `:max_duty` 780 (13 h) and `:reduced_max_duty` 900 (15 h) a 14 h
  period is 60 over, and running it long saves those 60.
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

  @short 5
  @other_short 6
  @rest 7
  @rest_duration 660
  @max_duty 780
  @reduced_max_duty 900

  defp vehicle(rule_opts, vehicle_opts \\ []) do
    rule =
      [rest_duration: @rest_duration, max_duty: @max_duty, reduced_max_duty: @reduced_max_duty]
      |> Keyword.merge(rule_opts)
      |> DutyRule.new()

    Keyword.merge(
      [
        num_available: 1,
        capacity: [0],
        unit_distance_cost: 0,
        unit_duration_cost: 1,
        max_drive_between_breaks: 10_000,
        break_duration: 45,
        duty_rule: rule
      ],
      vehicle_opts
    )
  end

  defp model(rule_opts) do
    model =
      Enum.reduce(1..4, Model.add_depot(Model.new(), []), fn _client, model ->
        Model.add_client(model, service_duration: 840)
      end)

    model
    |> Model.add_client(service_duration: 700)
    |> Model.add_client(service_duration: 700)
    |> Model.add_client(required: false, is_break: true, is_rest: true)
    |> Model.add_client(required: false, is_break: true, is_rest: true)
    |> Model.add_client(required: false, is_break: true, is_rest: true)
    |> Model.add_vehicle_type(vehicle(rule_opts))
    |> Model.set_euclidean_matrices(List.duplicate({0, 0}, 10))
  end

  defp route(visits, rule_opts) do
    {:ok, data} = rule_opts |> model() |> Model.to_problem_data()
    {:ok, ref} = Native.create_solution_from_routes(data, [visits])
    %Solution{solution_ref: ref, routes: [visits]} |> Solution.routes() |> hd()
  end

  defp search_route(visits, rule_opts) do
    {:ok, data} = rule_opts |> model() |> Model.to_problem_data()
    Native.make_search_route_nif(data, visits, 0, 0)
  end

  # Where the route's rests fall, as how many visits come before each.
  defp rests(route), do: for(%{rest?: true} = rest <- Route.breaks(route), do: rest.visits_before)

  # Four 14 h periods: 1, rest, 2, rest, 3, rest, 4.
  @four_long [1, @rest, 2, @rest + 1, 3, @rest + 2, 4]

  describe "stored routes" do
    test "with three reduced rests, four 14 h periods count only the last one's excess" do
      route = route(@four_long, max_reduced_rests: 3)

      assert Route.duty_excess(route) == 840 - @max_duty
      assert Route.time_warp(route) == Route.duty_excess(route)
    end

    test "without reduced rests every period counts, as before" do
      assert Route.duty_excess(route(@four_long, max_reduced_rests: 0)) == 4 * (840 - @max_duty)
      assert Route.duty_excess(route(@four_long, [])) == 4 * (840 - @max_duty)
    end

    test "each reduced rest takes one period's excess off" do
      excesses = for count <- 0..3, do: Route.duty_excess(route(@four_long, max_reduced_rests: count))

      assert excesses == [240, 180, 120, 60]
    end

    test "a reduced period still counts its duty past reduced_max_duty" do
      route = route(@four_long, max_reduced_rests: 3, reduced_max_duty: 800)

      assert Route.duty_excess(route) == 3 * (840 - 800) + (840 - @max_duty)
    end

    test "the route's last period never runs long: a rest on arrival at the end depot ends it" do
      reduced = route([@short, @rest, 1], max_reduced_rests: 3)
      plain = route([@short, @rest, 1], max_reduced_rests: 0)

      assert Route.duty_excess(reduced) == 0
      assert rests(reduced) == [1, 2]
      # Without a reduced rest to take, a rest there would leave the same excess.
      assert Route.duty_excess(plain) == 840 - @max_duty
      assert rests(plain) == [1]
    end

    test "the first period that runs past max_duty is the one that runs long" do
      # Periods of 840 and 700, then 2 and 3, which the walk splits by a rest, then 700.
      route = route([1, @rest, @short, @rest + 1, 2, 3, @rest + 2, @other_short], max_reduced_rests: 1)

      assert Route.duty_excess(route) == 2 * (840 - @max_duty)
      assert rests(route) == [1, 2, 3, 4]
    end

    test "the carry in joins the first period, which may run long" do
      route = route([@short, @rest, @other_short], max_reduced_rests: 1, duty_carry_in: 140)

      assert Route.duty_excess(route) == 0
      assert rests(route) == [1]

      # Without a reduced rest, the carry leaves the first period no room: it rests first.
      plain = route([@short, @rest, @other_short], duty_carry_in: 140)
      assert Route.duty_excess(plain) == 0
      assert rests(plain) == [0, 1]
    end
  end

  describe "search routes" do
    test "price a route's duty as the stored route does, missing rests included" do
      for count <- 0..3,
          visits <- [@four_long, [1, 2, @rest, 3, 4], [1, 2, 3, 4], [@short, @rest, 1, 2]] do
        stored = route(visits, max_reduced_rests: count)
        search = search_route(visits, max_reduced_rests: count)

        assert Native.search_route_time_warp_nif(search) == Route.time_warp(stored), inspect({count, visits})
      end
    end

    test "price the rests the walk places, and the excess no rest fixes as time warp" do
      # A period of 840 runs long when it ends at a rest, so a route's last takes one at its
      # end depot while it may; without reduced rests no rest helps, and 60 per period is over.
      last_only = search_route([1], max_reduced_rests: 3)
      reduced = search_route([1, @rest, 2], max_reduced_rests: 3)
      plain = search_route([1, @rest, 2], max_reduced_rests: 0)

      assert Native.search_route_duration_nif(last_only) == 840 + @rest_duration
      assert Native.search_route_time_warp_nif(last_only) == 0
      assert Native.search_route_duration_nif(reduced) == 2 * 840 + 2 * @rest_duration
      assert Native.search_route_time_warp_nif(reduced) == 0
      assert Native.search_route_duration_nif(plain) == 2 * 840 + @rest_duration
      assert Native.search_route_time_warp_nif(plain) == 2 * (840 - @max_duty)
    end
  end

  describe "solving" do
    # Two 14 h clients and a short one, optional with a prize worth serving: with three reduced
    # rests 14 h, rest, 14 h, rest, short is legal; without, a 14 h client never fits a period.
    defp prize_model(count) do
      vehicle =
        vehicle([max_reduced_rests: count],
          time_windows: [{0, 5 * 1440}],
          shift_duration: 5 * 1440
        )

      Model.new()
      |> Model.add_depot([])
      |> Model.add_client(service_duration: 840, required: false, prize: 100_000)
      |> Model.add_client(service_duration: 840, required: false, prize: 100_000)
      |> Model.add_client(service_duration: 60, required: false, prize: 100_000)
      |> Model.add_vehicle_type(vehicle)
      |> Model.set_euclidean_matrices(List.duplicate({0, 0}, 4))
    end

    defp solve(model) do
      {:ok, result} = Solver.solve(model, stop: StoppingCriteria.max_iterations(400), num_starts: 1, seed: 1)
      result.best
    end

    defp served(solution), do: solution |> Solution.routes() |> Enum.flat_map(&Route.visits/1) |> Enum.sort()

    test "reduced rests let the solver serve 14 h clients that 13 h periods cannot" do
      without = solve(prize_model(0))
      with_reduced = solve(prize_model(3))

      assert Solution.feasible?(without)
      assert served(without) == [3]

      assert Solution.feasible?(with_reduced)
      assert served(with_reduced) == [1, 2, 3]

      [route] = Solution.routes(with_reduced)
      assert Route.duty_excess(route) == 0
      assert Enum.count(Route.breaks(route), & &1.rest?) == 2
    end
  end

  describe "pool" do
    test "breaks are counted for periods as long as reduced_max_duty when periods may run to it" do
      per_vehicle = fn rule_opts ->
        [max_work_between_breaks: 390, max_drive_between_breaks: :infinity]
        |> then(&vehicle(rule_opts, &1))
        |> ExVrp.VehicleType.new()
        |> ExVrp.Breaks.per_vehicle()
      end

      periods = 14 + 1

      assert per_vehicle.(max_reduced_rests: 0) == periods * (div(@max_duty + 389, 390) + 1)
      assert per_vehicle.(max_reduced_rests: 3) == periods * (div(@reduced_max_duty + 389, 390) + 1)
    end
  end

  describe "validation" do
    defp validation_errors(rule_opts) do
      case rule_opts |> model() |> Model.validate() do
        {:error, errors} -> errors
        :ok -> []
      end
    end

    test "reduced_max_duty defaults to max_duty" do
      assert DutyRule.new(max_duty: 780).reduced_max_duty == 780
      assert DutyRule.new(max_duty: 780, reduced_max_duty: 900).reduced_max_duty == 900
    end

    test "max_reduced_rests must be an integer in 0..3" do
      assert Enum.any?(validation_errors(max_reduced_rests: 4), &(&1 =~ "max_reduced_rests"))
      assert Enum.any?(validation_errors(max_reduced_rests: -1), &(&1 =~ "max_reduced_rests"))
      assert validation_errors(max_reduced_rests: 3) == []
    end

    test "reduced_max_duty may not be below max_duty" do
      assert Enum.any?(validation_errors(reduced_max_duty: @max_duty - 1), &(&1 =~ "reduced_max_duty"))
      assert validation_errors(reduced_max_duty: @max_duty) == []
    end
  end
end
