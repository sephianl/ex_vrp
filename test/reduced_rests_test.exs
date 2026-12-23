defmodule ExVrp.ReducedRestsTest do
  @moduledoc """
  Reduced daily rests: up to `:max_reduced_rests` duty periods of a route that end at a rest
  may run to `:reduced_max_duty` instead of `:max_duty` (EU 561/2006 art. 8(4)). The cost picks
  the periods it saves the most on; the route's last period ends at its end depot, so it never
  runs long.

  The stored routes put every client on the depot, so a period's duty is the service of its
  clients: client 1 to 4 each serve 840 (14 h), client 5 and 6 serve 700, 7 to 9 are rests. With
  `:max_duty` 780 (13 h) and `:reduced_max_duty` 900 (15 h) a 14 h period is 60 over, and
  running it long saves those 60.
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
  @int_max 9_223_372_036_854_775_807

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

    test "the route's last period never runs long" do
      route = route([@short, @rest, 1], max_reduced_rests: 3)

      assert Route.duty_excess(route) == 840 - @max_duty
    end

    test "the periods saving the most are the ones chosen" do
      # Periods of 840, 700 and 1680 (two clients), then a short last one.
      route = route([1, @rest, @short, @rest + 1, 2, 3, @rest + 2, @other_short], max_reduced_rests: 1)

      assert Route.duty_excess(route) == 60 + (1680 - @max_duty) - (@reduced_max_duty - @max_duty)
    end

    test "the carry in joins the first period, which may run long" do
      route = route([@short, @rest, @other_short], max_reduced_rests: 1, duty_carry_in: 140)

      assert Route.duty_excess(route) == 0
      assert Route.duty_excess(route([@short, @rest, @other_short], duty_carry_in: 140)) == 700 + 140 - @max_duty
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

    test "a missing rest that a reduced period makes unneeded is not priced" do
      # A period of 840 lacks one rest against 780 and none against 900, but only a period
      # that ends at a rest may run long: the route's last always lacks its rest.
      last_only = search_route([1], max_reduced_rests: 3)
      reduced = search_route([1, @rest, 2], max_reduced_rests: 3)
      plain = search_route([1, @rest, 2], max_reduced_rests: 0)

      assert Native.search_route_duration_nif(last_only) == 840 + @rest_duration
      assert Native.search_route_duration_nif(reduced) == 2 * 840 + @rest_duration + @rest_duration
      assert Native.search_route_duration_nif(plain) == 2 * 840 + @rest_duration + 2 * @rest_duration
    end
  end

  describe "duty segments" do
    defp limits(count), do: {@max_duty, @int_max, 0, 0, 0, @reduced_max_duty, count, @int_max, 0}

    @long {:visit, {840, 0, 0, @int_max, 0}}
    @tokens [@long, :rest, @long, :rest, @long, :rest, @long]
    @travel [0, 0, 0, 0]

    test "four 14 h periods with three reduced rests count one period's excess and one missing rest" do
      assert Native.duty_segment_cost_nif(@tokens, @travel, [], limits(3)) == {60, 1}
      assert Native.duty_segment_cost_nif(@tokens, @travel, [], limits(0)) == {240, 4}
    end

    test "every split of the route into a prefix and a suffix costs the same" do
      costs =
        for count <- 0..3, split <- 0..(length(@tokens) - 2), into: MapSet.new() do
          {count, Native.duty_segment_cost_nif(@tokens, @travel, [split], limits(count))}
        end

      assert costs == MapSet.new([{0, {240, 4}}, {1, {180, 3}}, {2, {120, 2}}, {3, {60, 1}}])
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
