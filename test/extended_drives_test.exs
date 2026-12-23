defmodule ExVrp.ExtendedDrivesTest do
  @moduledoc """
  Extended daily driving times: up to `:max_extended_drives` duty periods of a route may drive
  to `:extended_max_drive` instead of `:max_drive` (EU 561/2006 art. 6(1)). The cost picks the
  periods it saves the most on; any period may take it, the route's last included, and a period
  may take a reduced rest too.

  The stored routes travel 570 (9.5 h) into each of clients 1 to 4 and nothing into anything
  else, so a period holding one of them drives 570. Every client serves 10, except client 6,
  which serves 300. Clients 7 to 9 are rests. With `:max_drive` 540 (9 h) and
  `:extended_max_drive` 600 (10 h) a period driving 570 is 30 over, and extending it saves those
  30.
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

  @far 1..4
  @near 5
  @long 6
  @rest 7
  @leg 570
  @rest_duration 660
  @max_duty 780
  @max_drive 540
  @extended_max_drive 600
  @int_max 9_223_372_036_854_775_807

  defp vehicle(rule_opts, vehicle_opts \\ []) do
    rule =
      [
        rest_duration: @rest_duration,
        max_duty: @max_duty,
        max_drive: @max_drive,
        extended_max_drive: @extended_max_drive,
        reduced_max_duty: 900
      ]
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
      Enum.reduce(1..5, Model.add_depot(Model.new(), []), fn _client, model ->
        Model.add_client(model, service_duration: 10)
      end)

    matrix = for from <- 0..9, do: for(to <- 0..9, do: travel(from, to))

    model
    |> Model.add_client(service_duration: 300)
    |> Model.add_client(required: false, is_break: true, is_rest: true)
    |> Model.add_client(required: false, is_break: true, is_rest: true)
    |> Model.add_client(required: false, is_break: true, is_rest: true)
    |> Model.add_vehicle_type(vehicle(rule_opts))
    |> Model.set_distance_matrices([matrix])
    |> Model.set_duration_matrices([matrix])
  end

  defp travel(same, same), do: 0
  defp travel(_from, to) when to in @far, do: @leg
  defp travel(_from, _to), do: 0

  defp route(visits, rule_opts) do
    {:ok, data} = rule_opts |> model() |> Model.to_problem_data()
    {:ok, ref} = Native.create_solution_from_routes(data, [visits])
    %Solution{solution_ref: ref, routes: [visits]} |> Solution.routes() |> hd()
  end

  defp search_route(visits, rule_opts) do
    {:ok, data} = rule_opts |> model() |> Model.to_problem_data()
    Native.make_search_route_nif(data, visits, 0, 0)
  end

  # Four 9.5 h days: 1, rest, 2, rest, 3, rest, 4.
  @four_days [1, @rest, 2, @rest + 1, 3, @rest + 2, 4]

  describe "stored routes" do
    test "with two extended drives, four 9.5 h days count only two days' excess" do
      route = route(@four_days, max_extended_drives: 2)

      assert Route.duty_excess(route) == 2 * (@leg - @max_drive)
      assert Route.time_warp(route) == Route.duty_excess(route)
    end

    test "without extended drives every period counts, as before" do
      assert Route.duty_excess(route(@four_days, max_extended_drives: 0)) == 4 * (@leg - @max_drive)
      assert Route.duty_excess(route(@four_days, extended_max_drive: nil)) == 4 * (@leg - @max_drive)
    end

    test "each extended drive takes one period's excess off" do
      excesses = for count <- 0..2, do: Route.duty_excess(route(@four_days, max_extended_drives: count))

      assert excesses == [120, 90, 60]
    end

    test "an extended period still counts its driving past extended_max_drive" do
      route = route(@four_days, max_extended_drives: 2, extended_max_drive: 560)

      assert Route.duty_excess(route) == 2 * (@leg - 560) + 2 * (@leg - @max_drive)
    end

    test "the route's last period may drive long" do
      assert Route.duty_excess(route([@near, @rest, 1], max_extended_drives: 1)) == 0
      assert Route.duty_excess(route([@near, @rest, 1], max_extended_drives: 0)) == @leg - @max_drive
    end

    test "the periods saving the most are the ones chosen" do
      # Periods driving 1140 and 570, then a short last one: the first saves the full 60.
      route = route([1, 2, @rest, 3, @rest + 1, @near], max_extended_drives: 1)
      first_period_duty = 2 * @leg + 2 * 10

      assert Route.duty_excess(route) ==
               first_period_duty - @max_duty + (2 * @leg - @max_drive) + (@leg - @max_drive) -
                 (@extended_max_drive - @max_drive)
    end

    test "the drive carry in joins the first period, which may drive long" do
      with_extension = route([1, @rest, 2], max_extended_drives: 1, drive_carry_in: 100)
      without = route([1, @rest, 2], drive_carry_in: 100)

      assert Route.duty_excess(with_extension) == @leg + 100 - @extended_max_drive + (@leg - @max_drive)
      assert Route.duty_excess(without) == @leg + 100 - @max_drive + (@leg - @max_drive)
    end

    test "a period may take a reduced rest and an extended drive at once" do
      # The first period drives 570 and is on duty 880: past both plain limits, within both
      # raised ones.
      visits = [1, @long, @rest, @near]

      assert Route.duty_excess(route(visits, [])) == 880 - @max_duty + (@leg - @max_drive)
      assert Route.duty_excess(route(visits, max_reduced_rests: 1)) == @leg - @max_drive
      assert Route.duty_excess(route(visits, max_extended_drives: 1)) == 880 - @max_duty
      assert Route.duty_excess(route(visits, max_reduced_rests: 1, max_extended_drives: 1)) == 0
    end
  end

  describe "search routes" do
    test "price a route's duty as the stored route does, missing rests included" do
      for reduced <- 0..1,
          extended <- 0..2,
          visits <- [
            @four_days,
            [1, 2, @rest, 3, 4],
            [1, 2, 3, 4],
            [@near, @rest, 1, 2],
            [1, @long, @rest, @near]
          ] do
        rule_opts = [max_reduced_rests: reduced, max_extended_drives: extended]
        stored = route(visits, rule_opts)
        search = search_route(visits, rule_opts)

        assert Native.search_route_time_warp_nif(search) == Route.time_warp(stored), inspect({rule_opts, visits})
      end
    end

    test "a missing rest that an extended drive makes unneeded is not priced" do
      plain = search_route([1], [])
      extended = search_route([1], max_extended_drives: 1)

      assert Native.search_route_duration_nif(extended) == @leg + 10
      assert Native.search_route_duration_nif(plain) == @leg + 10 + @rest_duration
    end

    test "a period past both plain limits lacks no rest only with both allowances" do
      visits = [1, @long, @rest, @near]
      route_duration = @leg + 10 + 300 + @rest_duration + 10

      durations =
        for rule_opts <- [
              [],
              [max_reduced_rests: 1],
              [max_extended_drives: 1],
              [max_reduced_rests: 1, max_extended_drives: 1]
            ],
            do: Native.search_route_duration_nif(search_route(visits, rule_opts))

      assert durations == [
               route_duration + @rest_duration,
               route_duration + @rest_duration,
               route_duration + @rest_duration,
               route_duration
             ]
    end
  end

  describe "duty segments" do
    defp limits(count), do: {@max_duty, @max_drive, 0, 0, 0, @max_duty, 0, @extended_max_drive, count}

    @visit {:visit, {10, 0, 0, @int_max, 0}}
    @tokens [@visit, @visit, :rest, @visit, :rest, @visit]
    @travel [@leg, @leg, @leg]

    test "three 9.5 h periods with two extended drives count one period's excess and one missing rest" do
      assert Native.duty_segment_cost_nif(@tokens, @travel, [], limits(2)) == {30, 1}
      assert Native.duty_segment_cost_nif(@tokens, @travel, [], limits(0)) == {90, 3}
    end

    test "every split of the route into a prefix and a suffix costs the same" do
      costs =
        for count <- 0..2, split <- 0..(length(@tokens) - 2), into: MapSet.new() do
          {count, Native.duty_segment_cost_nif(@tokens, @travel, [split], limits(count))}
        end

      assert costs == MapSet.new([{0, {90, 3}}, {1, {60, 2}}, {2, {30, 1}}])
    end
  end

  describe "solving" do
    # A client 9.5 h from the depot, optional with a prize worth serving: there and back is two
    # periods driving 9.5 h each, split by a rest. The leg holding the rest is driven after it,
    # so no rest shortens a period's driving: both must be extended.
    defp prize_model(count) do
      vehicle =
        vehicle([max_extended_drives: count],
          time_windows: [{0, 5 * 1440}],
          shift_duration: 5 * 1440
        )

      Model.new()
      |> Model.add_depot([])
      |> Model.add_client(service_duration: 10, required: false, prize: 100_000)
      |> Model.add_client(required: false, is_break: true, is_rest: true)
      |> Model.add_client(required: false, is_break: true, is_rest: true)
      |> Model.add_vehicle_type(vehicle)
      |> Model.set_euclidean_matrices([{0, 0}, {@leg, 0}, {0, 0}, {0, 0}])
    end

    defp solve(model) do
      {:ok, result} = Solver.solve(model, stop: StoppingCriteria.max_iterations(400), num_starts: 1, seed: 1)
      result.best
    end

    defp served(solution), do: solution |> Solution.routes() |> Enum.flat_map(&Route.visits/1) |> Enum.sort()

    test "extended drives let the solver serve a client 9.5 h away that 9 h periods cannot" do
      without = solve(prize_model(0))
      one = solve(prize_model(1))
      with_extended = solve(prize_model(2))

      assert Solution.feasible?(without)
      assert served(without) == []

      assert Solution.feasible?(one)
      assert served(one) == []

      assert Solution.feasible?(with_extended)
      assert served(with_extended) == [1]

      [route] = Solution.routes(with_extended)
      assert Route.duty_excess(route) == 0
      assert Enum.count(Route.breaks(route), & &1.rest?) == 1
    end
  end

  describe "pool" do
    test "breaks are counted for periods driving as long as extended_max_drive when periods may" do
      per_vehicle = fn rule_opts ->
        [max_drive_between_breaks: 270, max_work_between_breaks: :infinity]
        |> then(&vehicle(rule_opts, &1))
        |> ExVrp.VehicleType.new()
        |> ExVrp.Breaks.per_vehicle()
      end

      periods = 14 + 1

      assert per_vehicle.(max_extended_drives: 0) == periods * (div(@max_drive + 269, 270) + 1)
      assert per_vehicle.(max_extended_drives: 2) == periods * (div(@extended_max_drive + 269, 270) + 1)
    end
  end

  describe "validation" do
    defp validation_errors(rule_opts) do
      case rule_opts |> model() |> Model.validate() do
        {:error, errors} -> errors
        :ok -> []
      end
    end

    test "extended_max_drive defaults to max_drive" do
      assert DutyRule.new(max_drive: 540).extended_max_drive == 540
      assert DutyRule.new(max_drive: 540, extended_max_drive: 600).extended_max_drive == 600
      assert DutyRule.new([]).extended_max_drive == :infinity
    end

    test "max_extended_drives must be an integer in 0..2" do
      assert Enum.any?(validation_errors(max_extended_drives: 3), &(&1 =~ "max_extended_drives"))
      assert Enum.any?(validation_errors(max_extended_drives: -1), &(&1 =~ "max_extended_drives"))
      assert validation_errors(max_extended_drives: 2) == []
    end

    test "extended_max_drive may not be below max_drive, nor finite when max_drive is not" do
      assert Enum.any?(validation_errors(extended_max_drive: @max_drive - 1), &(&1 =~ "extended_max_drive"))
      assert Enum.any?(validation_errors(max_drive: :infinity), &(&1 =~ "extended_max_drive"))
      assert validation_errors(extended_max_drive: @max_drive) == []
    end
  end
end
