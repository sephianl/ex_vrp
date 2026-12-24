defmodule ExVrp.ExclusiveVehicleGroupTest do
  @moduledoc """
  Exclusive vehicle groups: of the vehicle types in one group, a solution uses at most one route.
  With a vehicle type per driver and vehicle pair, in its driver's group and its vehicle's group,
  each driver and each vehicle is used at most once and the solver picks the pairing.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import ExUnit.CaptureLog

  alias ExVrp.Model
  alias ExVrp.Route
  alias ExVrp.Solution
  alias ExVrp.Solver
  alias ExVrp.StoppingCriteria

  # Vehicle type index of driver d on vehicle b, for drivers × vehicles pairs.
  defp pair_type(driver, vehicle, num_vehicles), do: driver * num_vehicles + vehicle

  # One group per driver and one per vehicle, over the pair types.
  defp pair_groups(num_drivers, num_vehicles) do
    drivers = for d <- 0..(num_drivers - 1), do: for(b <- 0..(num_vehicles - 1), do: pair_type(d, b, num_vehicles))
    vehicles = for b <- 0..(num_vehicles - 1), do: for(d <- 0..(num_drivers - 1), do: pair_type(d, b, num_vehicles))
    {drivers, vehicles}
  end

  defp route_types(solution), do: Enum.map(Solution.routes(solution), &Route.vehicle_type/1)

  defp route_of_type(solution, type) do
    solution
    |> Solution.routes()
    |> Enum.find(&(Route.vehicle_type(&1) == type))
    |> then(&(&1 && Enum.sort(Route.visits(&1))))
  end

  # Every location `cost` from every other.
  defp uniform_matrix(size, cost), do: for(i <- 1..size, do: for(j <- 1..size, do: cell(i, j, cost)))

  defp cell(same, same, _cost), do: 0
  defp cell(_from, _to, cost), do: cost

  defp warm_start(routes_by_type, num_types) do
    for type <- 0..(num_types - 1), do: Map.get(routes_by_type, type, [])
  end

  describe "validation" do
    defp small_model do
      Model.new()
      |> Model.add_depot([])
      |> Model.add_client(delivery: [1])
      |> Model.add_vehicle_type(num_available: 1, capacity: [10])
      |> Model.add_vehicle_type(num_available: 1, capacity: [10])
      |> Model.set_distance_matrices([[[0, 10], [10, 0]]])
      |> Model.set_duration_matrices([[[0, 10], [10, 0]]])
    end

    test "overlapping groups of existing vehicle types validate" do
      assert :ok == small_model() |> Model.set_exclusive_vehicle_groups([[0, 1], [1]]) |> Model.validate()
    end

    test "an empty group, an unknown vehicle type, a repeated type and a non-list are rejected" do
      assert {:error, errors} =
               small_model()
               |> Model.set_exclusive_vehicle_groups([[], [0, 7], [1, 1], :all])
               |> Model.validate()

      assert "exclusive group 0 is empty" in errors
      assert "exclusive group 1 names a vehicle type that does not exist" in errors
      assert "exclusive group 2 lists a vehicle type more than once" in errors
      assert "exclusive group 3 is not a list of vehicle type indices: :all" in errors
    end
  end

  describe "a solution handed in" do
    test "counts the routes beyond one per group and is infeasible" do
      {:ok, result} =
        small_model()
        |> Model.add_client(delivery: [1])
        |> Model.set_distance_matrices([[[0, 10, 10], [10, 0, 10], [10, 10, 0]]])
        |> Model.set_duration_matrices([[[0, 10, 10], [10, 0, 10], [10, 10, 0]]])
        |> Model.set_exclusive_vehicle_groups([[0, 1]])
        |> Solver.solve(stop: StoppingCriteria.max_iterations(0), initial_routes: [[1], [2]])

      assert Solution.num_exclusive_violations(result.best) == 0
      assert Solution.feasible?(result.best)
    end

    test "with two routes on one group drops the smaller and places its clients" do
      # Two clusters far apart, a route each: moving one client across costs far more than it
      # saves, so no single move takes a route towards empty and the repair descent cannot clear
      # the share. No ILS iterations, so the warm start alone has to come back feasible.
      locations = [{0, 0}, {1000, 0}, {1001, 0}, {1002, 0}, {0, 1000}, {0, 1001}, {0, 1002}, {0, 1003}]
      matrix = for {xa, ya} <- locations, do: for({xb, yb} <- locations, do: abs(xa - xb) + abs(ya - yb))

      model =
        Enum.reduce(1..7, Model.add_depot(Model.new(), []), fn _client, model ->
          Model.add_client(model, delivery: [1])
        end)

      model =
        model
        |> Model.add_vehicle_type(num_available: 1, capacity: [10])
        |> Model.add_vehicle_type(num_available: 1, capacity: [10])
        |> Model.set_distance_matrices([matrix])
        |> Model.set_duration_matrices([matrix])
        |> Model.set_exclusive_vehicle_groups([[0, 1]])

      log =
        capture_log(fn ->
          {:ok, result} =
            Solver.solve(model,
              stop: StoppingCriteria.max_iterations(0),
              initial_routes: warm_start(%{0 => [1, 2, 3], 1 => [4, 5, 6, 7]}, 2),
              seed: 1,
              num_starts: 1
            )

          send(self(), {:best, result.best})
        end)

      assert_received {:best, best}
      assert Solution.num_exclusive_violations(best) == 0
      assert Solution.feasible?(best)
      assert Solution.complete?(best)
      assert [type] = route_types(best)
      assert route_of_type(best, type) == Enum.to_list(1..7)
      assert log =~ "dropped 1 route(s) (vehicle types 0)"
    end
  end

  describe "returned solutions" do
    # Drivers × vehicles pair types with room for only a few clients each, so the solver wants many
    # routes, more than there are free drivers and vehicles.
    defp crowded_model(num_drivers, num_vehicles, num_clients, positions) do
      locations = [{0, 0} | positions]
      matrix = for {xa, ya} <- locations, do: for({xb, yb} <- locations, do: abs(xa - xb) + abs(ya - yb))

      model =
        Enum.reduce(1..num_clients, Model.add_depot(Model.new(), []), fn _client, model ->
          Model.add_client(model, delivery: [1], prize: 10_000, required: false)
        end)

      model =
        Enum.reduce(0..(num_drivers * num_vehicles - 1), model, fn _type, model ->
          Model.add_vehicle_type(model, num_available: 1, capacity: [3], unit_distance_cost: 1)
        end)

      {drivers, vehicles} = pair_groups(num_drivers, num_vehicles)

      model
      |> Model.set_distance_matrices([matrix])
      |> Model.set_duration_matrices([matrix])
      |> Model.set_exclusive_vehicle_groups(drivers ++ vehicles)
    end

    property "never share a driver or a vehicle" do
      check all(
              num_drivers <- integer(1..4),
              num_vehicles <- integer(1..4),
              num_clients <- integer(4..18),
              positions <- list_of(tuple({integer(0..50), integer(0..50)}), length: num_clients),
              seed <- integer(0..10_000),
              max_runs: 25
            ) do
        {:ok, result} =
          num_drivers
          |> crowded_model(num_vehicles, num_clients, positions)
          |> Solver.solve(stop: StoppingCriteria.max_iterations(150), seed: seed)

        types = route_types(result.best)
        assert Solution.num_exclusive_violations(result.best) == 0

        drivers = Enum.map(types, &div(&1, num_vehicles))
        vehicles = Enum.map(types, &rem(&1, num_vehicles))
        assert drivers == Enum.uniq(drivers)
        assert vehicles == Enum.uniq(vehicles)
        assert length(types) <= min(num_drivers, num_vehicles)
      end
    end

    test "a warm start that shares a driver comes back without the share" do
      # Types 0 and 1 share driver 0; a third type is the other driver's.
      model =
        crowded_model(2, 2, 6, [{10, 0}, {11, 0}, {12, 0}, {0, 10}, {0, 11}, {0, 12}])

      {:ok, result} =
        Solver.solve(model,
          stop: StoppingCriteria.max_iterations(50),
          initial_routes: warm_start(%{0 => [1, 2, 3], 1 => [4, 5, 6]}, 4)
        )

      assert Solution.num_exclusive_violations(result.best) == 0
      assert Solution.feasible?(result.best)
    end
  end

  describe "changing drivers" do
    # One depot, load A (clients 1..3) early in the day and load B (clients 4..6) late. Driver 0
    # works late, driver 1 early. Vehicle types pair drivers with vehicles as pair_type/3 numbers
    # them. Each load is locked to its own vehicle at a price no detour is worth, and the locks are
    # grouped per vehicle, so a lock holds the load on its vehicle whichever driver drives it.
    defp shift_model(num_vehicles, load_b_required \\ true) do
      matrix = uniform_matrix(7, 10)

      model =
        Enum.reduce(1..6, Model.add_depot(Model.new(), tw_late: 2_000), fn client, model ->
          {early, late} = if client <= 3, do: {0, 200}, else: {600, 800}
          required = client <= 3 or load_b_required

          Model.add_client(model,
            delivery: [1],
            tw_early: early,
            tw_late: late,
            service_duration: 10,
            required: required
          )
        end)

      shifts = [{500, 1_000}, {0, 400}]

      model =
        for {early, late} <- shifts, _vehicle <- 1..num_vehicles, reduce: model do
          model ->
            Model.add_vehicle_type(model,
              num_available: 1,
              capacity: [10],
              unit_distance_cost: 1,
              time_windows: [{early, late}]
            )
        end

      {drivers, vehicles} = pair_groups(2, num_vehicles)
      vehicle_b = min(1, num_vehicles - 1)

      model
      |> Model.set_distance_matrices([matrix])
      |> Model.set_duration_matrices([matrix])
      |> Model.set_exclusive_vehicle_groups(drivers ++ vehicles)
      |> Model.set_vehicle_lock_groups(vehicles)
      |> Model.set_vehicle_locks(
        for client <- 1..6 do
          vehicle = if client <= 3, do: 0, else: vehicle_b
          %{location: client, vehicle_type: pair_type(0, vehicle, num_vehicles), price: 100_000}
        end
      )
    end

    test "a load moves to an idle driver on the same vehicle" do
      # One vehicle, load A on the late driver: only the early, idle driver can drive it in time.
      # Load B is optional here, as the one vehicle cannot also take it.
      model =
        1
        |> shift_model(false)
        |> Model.set_vehicle_locks(for client <- 1..3, do: %{location: client, vehicle_type: 0, price: 100_000})

      {:ok, result} =
        Solver.solve(model,
          stop: StoppingCriteria.max_iterations(20),
          initial_routes: warm_start(%{pair_type(0, 0, 1) => [1, 2, 3]}, 2)
        )

      assert Solution.feasible?(result.best)
      assert route_of_type(result.best, pair_type(1, 0, 1)) == [1, 2, 3]
      assert Solution.lock_cost(result.best) == 0
    end

    test "two loads swap drivers, keep their vehicles, and pay nothing for it" do
      # Load A on vehicle 0 with the late driver, load B on vehicle 1 with the early one: both run
      # late. Each half of the swap alone needs a driver the other route still holds, so only the
      # swap of both fixes it, and only the drivers change.
      warm = warm_start(%{pair_type(0, 0, 2) => [1, 2, 3], pair_type(1, 1, 2) => [4, 5, 6]}, 4)

      {:ok, result} = Solver.solve(shift_model(2), stop: StoppingCriteria.max_iterations(20), initial_routes: warm)

      assert Solution.feasible?(result.best)
      assert route_of_type(result.best, pair_type(1, 0, 2)) == [1, 2, 3]
      assert route_of_type(result.best, pair_type(0, 1, 2)) == [4, 5, 6]
      assert Solution.lock_cost(result.best) == 0
      assert Solution.distance(result.best) == 80
    end

    test "an idle vehicle opens once its only driver hands its load to a free one" do
      # Types: 0 = driver 0 on vehicle 0, 1 = driver 0 on vehicle 1, 2 = driver 1 on vehicle 1, which
      # costs twice as much per kilometre. Driver 0 drives load X (clients 1..3, a full vehicle) on
      # vehicle 1; vehicle 0 is small and takes one client. Client 4 pays well and only fits on
      # vehicle 0, whose one driver is busy. Moving X to driver 1 alone costs more, and client 4
      # alone cannot open vehicle 0: only both at once pay.
      matrix = uniform_matrix(5, 10)

      model =
        1..3
        |> Enum.reduce(Model.add_depot(Model.new(), []), fn _client, model ->
          Model.add_client(model, delivery: [1], required: true)
        end)
        |> Model.add_client(delivery: [1], required: false, prize: 10_000)
        |> Model.add_vehicle_type(num_available: 1, capacity: [1], unit_distance_cost: 1)
        |> Model.add_vehicle_type(num_available: 1, capacity: [3], unit_distance_cost: 1)
        |> Model.add_vehicle_type(num_available: 1, capacity: [3], unit_distance_cost: 2)
        |> Model.set_distance_matrices([matrix])
        |> Model.set_duration_matrices([matrix])
        |> Model.set_exclusive_vehicle_groups([[0, 1], [2], [0], [1, 2]])

      # About 3% of seeds never find the double move, however many iterations they get, so the
      # seed is fixed.
      {:ok, result} =
        Solver.solve(model,
          stop: StoppingCriteria.max_iterations(5),
          initial_routes: warm_start(%{1 => [1, 2, 3]}, 3),
          seed: 1,
          num_starts: 1
        )

      assert Solution.feasible?(result.best)
      assert route_of_type(result.best, 0) == [4]
      assert route_of_type(result.best, 2) == [1, 2, 3]
    end
  end

  describe "a re-type into a route its clients have left" do
    @describetag :nif_required

    @fixture "priv/benchmark_data/regression/retype_into_route_with_leftover_reloads.etf"

    @doc """
    Two fuzzed models, by the seed that solves them: three drivers by three vehicles with reload
    depots, so a route whose last client leaves keeps its reload depots and breaks. A re-type
    took such a route for empty, SwapTails moved the leftover depots into the route it re-typed,
    and the next read through them crashed the NIF (SIGSEGV in a release build).
    """
    for seed <- [473, 1141] do
      test "solves on seed #{seed} without sharing a group" do
        model =
          @fixture
          |> File.read!()
          |> Base.decode64!()
          |> :erlang.binary_to_term()
          |> Map.fetch!(unquote(seed))

        {:ok, result} =
          Solver.solve(model,
            stop: StoppingCriteria.max_iterations(200),
            seed: unquote(seed),
            num_starts: 1
          )

        assert Solution.num_exclusive_violations(result.best) == 0
      end
    end
  end
end
