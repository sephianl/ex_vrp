defmodule ExVrp.ExtendedDrivesTest do
  @moduledoc """
  Extended daily driving times: up to `:max_extended_drives` duty periods of a route may drive
  to `:extended_max_drive` instead of `:max_drive` (EU 561/2006 art. 6(1)). As the solver walks
  a route placing its rests, the first periods that would otherwise rest for their driving drive
  long; any period may, the route's last included, and a period may take a reduced rest too.

  The stored routes travel 570 (9.5 h) into each of clients 1 to 4 and nothing into anything
  else. Every client serves 10, except client 6, which serves 300. Clients 7 to 9 are rests.
  With `:max_drive` 540 (9 h) a period's driving runs out 540 into such a leg, where the solver
  rests; with `:extended_max_drive` 600 (10 h) an extended period drives the whole leg.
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

  # The route's rests, as how many visits come before each and the driving on its leg before it.
  defp rests(route), do: for(%{rest?: true} = rest <- Route.breaks(route), do: {rest.visits_before, rest.drive_before})

  describe "stored routes" do
    test "a period that would rest for its driving drives to extended_max_drive instead" do
      assert rests(route([1], max_extended_drives: 0)) == [{0, 540}]
      assert rests(route([1], max_extended_drives: 1)) == []
      assert rests(route([1], extended_max_drive: nil, max_extended_drives: 1)) == [{0, 540}]
    end

    test "the first periods that need it drive long, as many as max_extended_drives" do
      # Three 570 legs: plain periods rest 540, 510 and 480 into them; the first extended one
      # drives on 30 into the second leg, the second extended one 60 into the third.
      counts = for count <- 0..2, do: [1, 2, 3] |> route(max_extended_drives: count) |> rests() |> length()

      assert counts == [3, 3, 2]
      assert rests(route([1, 2, 3], max_extended_drives: 2)) == [{1, 30}, {2, 60}]
    end

    test "an extended period still rests where extended_max_drive runs out" do
      assert rests(route([1], max_extended_drives: 1, extended_max_drive: 560)) == [{0, 560}]
    end

    test "every route's rests leave no excess, extended or not" do
      for count <- 0..2 do
        assert Route.duty_excess(route(@four_days, max_extended_drives: count)) == 0
      end
    end

    test "a rest placed by hand is taken where the period's driving runs out, extended or not" do
      # Extended, the first period has room for the whole leg, so the rest comes at its end.
      assert rests(route([@near, @rest, 1], max_extended_drives: 1)) == [{1, 570}]
      assert rests(route([@near, @rest, 1], max_extended_drives: 0)) == [{1, 540}]
    end

    test "the route's last period may drive long" do
      assert rests(route([@near, 1], max_extended_drives: 1)) == []
      assert rests(route([@near, 1], max_extended_drives: 0)) == [{1, 540}]
    end

    test "the drive carry in joins the first period, which may drive long" do
      assert rests(route([1], max_extended_drives: 1, drive_carry_in: 100)) == [{0, 500}]
      assert rests(route([1], drive_carry_in: 100)) == [{0, 440}]
    end

    test "a period may take a reduced rest and an extended drive at once" do
      # The first period drives 570 and is on duty 880: past both plain limits, within both
      # raised ones. Its driving rests it 540 into the leg, its duty before client 6.
      visits = [1, @long, @rest, @near]

      assert rests(route(visits, [])) == [{0, 540}, {2, 0}]
      assert rests(route(visits, max_reduced_rests: 1)) == [{0, 540}, {2, 0}]
      assert rests(route(visits, max_extended_drives: 1)) == [{1, 0}, {2, 0}]
      assert rests(route(visits, max_reduced_rests: 1, max_extended_drives: 1)) == [{2, 0}]
    end
  end

  describe "search routes" do
    test "price a route's rests as the stored route does" do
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

    test "price no rest an extended drive makes unneeded" do
      plain = search_route([1], [])
      extended = search_route([1], max_extended_drives: 1)

      assert Native.search_route_duration_nif(extended) == @leg + 10
      assert Native.search_route_duration_nif(plain) == @leg + 10 + @rest_duration
    end

    test "a period past both plain limits takes a rest of its own unless it has both allowances" do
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

  describe "solving" do
    # A client 9.5 h from the depot, optional with a prize worth serving: there and back is
    # 19 h of driving. Plain periods rest 540 into the way out and 510 into the way back; with
    # two extended drives the first period drives all the way out and the rest comes 30 into
    # the way back.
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

    test "a client 9.5 h away is served with rests along the way, one fewer on extended days" do
      for {count, expected} <- [{0, [{0, 540}, {1, 510}]}, {2, [{1, 30}]}] do
        solution = solve(prize_model(count))

        assert Solution.feasible?(solution)
        assert served(solution) == [1]

        [route] = Solution.routes(solution)
        assert Route.duty_excess(route) == 0
        assert rests(route) == expected
      end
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
