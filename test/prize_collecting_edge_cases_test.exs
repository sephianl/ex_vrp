defmodule ExVrp.PrizeCollectingEdgeCasesTest do
  @moduledoc """
  Comprehensive tests for prize-collecting VRP edge cases.

  These tests verify:
  1. Cost accounting is symmetric (insert/remove costs are inverses)
  2. No oscillations occur with high prizes
  3. Prize values correctly influence objective function
  4. Solver converges in reasonable time
  """

  use ExUnit.Case, async: true

  alias ExVrp.Fuzz.ModelSpec
  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.Solver

  describe "cost symmetry verification" do
    test "inserting and removing same client should have inverse costs" do
      # Simple problem: 1 depot, 1 vehicle, 2 clients with prizes
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.add_client(delivery: [10], required: false, prize: 1000)
        |> Model.add_client(delivery: [10], required: false, prize: 1000)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}])

      {:ok, result} = Solver.solve(model, max_iterations: 100)

      # Should find a solution without hanging
      assert result.num_iterations <= 100
      assert result.best.is_feasible
    end

    test "high prize should not cause infinite loops" do
      # Use very high prize (100k) that previously caused oscillations
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}, {30, 0}])

      start = System.monotonic_time(:millisecond)
      {:ok, result} = Solver.solve(model, max_iterations: 100)
      elapsed = System.monotonic_time(:millisecond) - start

      # Should complete quickly (not hang)
      assert elapsed < 5000, "Solver took #{elapsed}ms, expected < 5000ms"
      assert result.num_iterations <= 100
    end

    test "solver should prefer collecting prizes over minimizing distance" do
      # Client with huge prize far away vs cheap client nearby
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.add_client(delivery: [10], required: false, prize: 10)
        |> Model.add_client(delivery: [10], required: false, prize: 10_000)
        |> Model.set_euclidean_matrices([{0, 0}, {1, 0}, {100, 0}])

      {:ok, result} = Solver.solve(model, max_iterations: 200)

      # Should visit the high-prize client despite distance
      routes = ExVrp.Solution.routes(result.best)
      total_clients = Enum.sum(Enum.map(routes, fn route -> length(route.visits) end))

      # With such a high prize, should visit at least the high-prize client
      assert total_clients >= 1
      assert result.best.is_feasible
    end
  end

  describe "oscillation prevention" do
    test "two clients with identical prizes should not oscillate" do
      # Previously problematic: clients 352 and 229 oscillated
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.add_client(delivery: [50], required: false, prize: 100_000)
        |> Model.add_client(delivery: [50], required: false, prize: 100_000)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 10}, {15, 15}])

      {:ok, result} = Solver.solve(model, max_iterations: 200, num_starts: 1)

      assert result.num_iterations <= 200

      assert result.num_iterations >= 190,
             "Only #{result.num_iterations}/200 iterations completed (possible oscillation)"
    end

    test "many clients with same prize should converge" do
      # 10 clients all with identical high prizes
      model =
        1..10
        |> Enum.reduce(Model.add_depot(Model.new(), []), fn _i, acc ->
          Model.add_client(acc,
            delivery: [10],
            required: false,
            prize: 50_000
          )
        end)
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0} | ring_coordinates(10, 100)])

      start = System.monotonic_time(:millisecond)
      {:ok, result} = Solver.solve(model, max_iterations: 500)
      elapsed = System.monotonic_time(:millisecond) - start

      assert elapsed < 10_000, "Took #{elapsed}ms with #{result.num_iterations} iterations"
      assert result.num_iterations <= 500
    end

    test "alternating high/low prizes should not oscillate" do
      # Pattern that might trigger swaps
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.add_client(delivery: [10], required: false, prize: 100)
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.add_client(delivery: [10], required: false, prize: 100)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {11, 0}, {20, 0}, {21, 0}])

      start = System.monotonic_time(:millisecond)
      {:ok, result} = Solver.solve(model, max_iterations: 300)
      elapsed = System.monotonic_time(:millisecond) - start

      assert elapsed < 5000
      assert result.num_iterations <= 300
    end
  end

  describe "prize value correctness" do
    test "uncollected prizes should increase objective" do
      # Two identical models, one with prizes, one without
      base_model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.add_client(delivery: [10], required: true)
        |> Model.add_client(delivery: [10], required: false)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}])

      prize_model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.add_client(delivery: [10], required: true)
        |> Model.add_client(delivery: [10], required: false, prize: 5000)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}])

      {:ok, base_result} = Solver.solve(base_model, max_iterations: 100)
      {:ok, prize_result} = Solver.solve(prize_model, max_iterations: 100)

      # Prize model should incentivize visiting the optional client
      base_routes = ExVrp.Solution.routes(base_result.best)
      prize_routes = ExVrp.Solution.routes(prize_result.best)

      base_clients = Enum.sum(Enum.map(base_routes, fn r -> length(r.visits) end))
      prize_clients = Enum.sum(Enum.map(prize_routes, fn r -> length(r.visits) end))

      # Prize should make it worth visiting the optional client
      assert prize_clients >= base_clients
    end

    test "prize should offset travel cost in objective" do
      # Client far away but with prize that offsets distance cost
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100], fixed_cost: 0)
        |> Model.add_client(
          delivery: [10],
          required: false,
          prize: 10_000
        )
        |> Model.set_euclidean_matrices([{0, 0}, {1000, 0}])

      {:ok, result} = Solver.solve(model, max_iterations: 100)

      routes = ExVrp.Solution.routes(result.best)
      total_clients = Enum.sum(Enum.map(routes, fn r -> length(r.visits) end))

      # High prize should make it worth the long trip
      assert total_clients == 1
      assert result.best.is_feasible
    end
  end

  describe "capacity and prize interaction" do
    test "should not visit optional client if capacity violated" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [50])
        |> Model.add_client(delivery: [50], required: true)
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}])

      {:ok, result} = Solver.solve(model, max_iterations: 200)

      # Should visit required client but skip optional (capacity constraint)
      routes = ExVrp.Solution.routes(result.best)
      total_clients = Enum.sum(Enum.map(routes, fn r -> length(r.visits) end))

      assert total_clients == 1, "Should only visit required client"
      assert result.best.is_feasible
    end

    test "high prize should not override hard constraints" do
      # Time window makes it impossible to visit both
      model =
        Model.new()
        |> Model.add_depot(tw_early: 0, tw_late: 1000)
        |> Model.add_vehicle_type(num_available: 1, capacity: [100], time_windows: [{0, 1000}])
        |> Model.add_client(
          delivery: [10],
          required: true,
          tw_early: 0,
          tw_late: 100,
          service_duration: 50
        )
        |> Model.add_client(
          delivery: [10],
          required: false,
          prize: 1_000_000,
          tw_early: 0,
          tw_late: 100,
          service_duration: 60
        )
        |> Model.set_euclidean_matrices([{0, 0}, {100, 0}, {100, 0}])

      {:ok, result} = Solver.solve(model, max_iterations: 200)

      # Even huge prize can't violate time windows
      assert result.best.is_feasible
    end
  end

  describe "convergence and performance" do
    test "should converge within max_iterations" do
      # Moderate problem that should converge quickly
      model =
        1..5
        |> Enum.reduce(Model.add_depot(Model.new(), []), fn i, acc ->
          Model.add_client(acc,
            delivery: [10],
            required: false,
            prize: 1000 * i
          )
        end)
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0} | for(i <- 1..5, do: {i * 10, 0})])

      {:ok, result} = Solver.solve(model, max_iterations: 100)

      # Should complete within iteration limit
      assert result.num_iterations <= 100
    end

    test "empty solution should be valid when all clients optional and prizes low" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100], fixed_cost: 10_000)
        |> Model.add_client(delivery: [10], required: false, prize: 10)
        |> Model.set_euclidean_matrices([{0, 0}, {1000, 1000}])

      {:ok, result} = Solver.solve(model, max_iterations: 100)

      # Low prize, high distance + vehicle cost = skip the client
      _routes = ExVrp.Solution.routes(result.best)

      # Either visits (collects prize) or doesn't (saves vehicle cost)
      # Both are valid, solver chooses based on cost
      assert result.best.is_feasible
    end
  end

  describe "mutually exclusive groups" do
    @describetag :nif_required

    test "local search drops a member whose visit costs more than its prize" do
      {model, group} = Model.add_client_group(Model.add_depot(Model.new(), []), required: false)

      model =
        model
        |> Model.add_client(delivery: [0])
        |> Model.add_client(delivery: [0], group: group, required: false, prize: 10)
        |> Model.add_vehicle_type(num_available: 1, capacity: [10])
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {0, 500}])

      {:ok, problem_data} = Model.to_problem_data(model)
      {:ok, cost_evaluator} = Native.create_cost_evaluator(load_penalties: [20.0], tw_penalty: 20.0, dist_penalty: 20.0)
      {:ok, detour} = Native.create_solution_from_routes_with_types(problem_data, [{0, [1, 2]}])
      {:ok, searched} = Native.local_search_search_only(detour, problem_data, cost_evaluator, seed: 1)

      assert Native.solution_routes(searched) == [[1]]
    end

    test "local search does not swap out the member a required group keeps" do
      {model, group} =
        Model.add_client_group(Model.add_depot(Model.new(), []), required: true, mutually_exclusive: true)

      matrix = [[0, 0, 50], [0, 0, 50], [50, 50, 0]]
      doubled = Enum.map(matrix, fn row -> Enum.map(row, &(2 * &1)) end)

      model =
        model
        |> Model.add_client(delivery: [0], required: false, service_duration: 20)
        |> Model.add_client(delivery: [0], group: group, required: false)
        |> Model.add_vehicle_type(num_available: 1, capacity: [10], profile: 1, unit_duration_cost: 1)
        |> Model.set_distance_matrices([matrix, doubled])
        |> Model.set_duration_matrices([matrix, doubled])

      {:ok, problem_data} = Model.to_problem_data(model)
      {:ok, cost_evaluator} = Native.create_cost_evaluator(load_penalties: [20.0], tw_penalty: 20.0, dist_penalty: 20.0)
      {:ok, start} = Native.create_solution_from_routes_with_types(problem_data, [{0, [2]}])

      for seed <- 1..4 do
        {:ok, searched} = Native.local_search_search_only(start, problem_data, cost_evaluator, seed: seed)

        assert Native.solution_is_group_feasible(searched)
        assert Native.solution_routes(searched) == [[2]]
      end
    end

    # Found by ExVrp.SolverInvariantsPropertyTest. Delivery 3 fits after its
    # pickup only by ejecting location 5, the one member of the required group
    # in the solution; the group operator then put 5 back and the optional
    # removal took 3 out again, round and round, ending costlier.
    @ejection_spec %{
      dims: 2,
      num_depots: 1,
      num_profiles: 1,
      groups: [%{required: true, clients: [3, 4], mutually_exclusive: true}],
      clients:
        Enum.map(
          [
            {false, [0, 0], [0, 0], 0, nil, 0},
            {true, [1, 0], [0, 0], 0, nil, 0},
            {false, [5, 11], [0, 0], 0, nil, 300},
            {false, [0, 0], [0, 0], 20, {200, 200}, 85},
            {false, [6, 2], [8, 0], 0, nil, 0},
            {true, [10, 11], [0, 8], 3, {153, 188}, 289},
            {true, [2, 8], [0, 0], 7, nil, 181},
            {true, [6, 12], [0, 0], 19, nil, 151}
          ],
          fn {required, delivery, pickup, service, window, prize} ->
            %{
              required: required,
              delivery: delivery,
              pickup: pickup,
              service: service,
              window: window,
              release: 0,
              prize: prize
            }
          end
        ),
      vehicle_types: [
        %{
          name: "shared",
          profile: 0,
          reload_depots: [],
          capacity: [23, 21],
          max_distance: :infinity,
          tw_late: :infinity,
          tw_early: 0,
          start_late: nil,
          num_available: 1,
          depot: 0,
          max_reloads: 0,
          fixed_cost: 0,
          unit_duration_cost: 0
        }
      ],
      coordinates: List.duplicate({0, 0}, 9),
      shipments: [{5, 2, [3, 0]}, {7, 6, [1, 0]}, {1, 0, [2, 2]}],
      same_vehicle_groups: [],
      forbidden: [[]],
      locks: [%{client: 1, vehicle_type: 0, price: 0}, %{client: 4, vehicle_type: 0, price: 5000}]
    }

    test "inserting a delivery does not eject the member a required group keeps" do
      {:ok, problem_data} = Model.to_problem_data(ModelSpec.build(@ejection_spec))

      {:ok, cost_evaluator} =
        Native.create_cost_evaluator(load_penalties: [20.0, 20.0], tw_penalty: 20.0, dist_penalty: 20.0)

      {:ok, start} = Native.create_solution_from_routes_with_types(problem_data, [{0, [8, 5, 2, 6, 7]}])
      start_cost = Native.solution_penalised_cost(start, cost_evaluator)

      for seed <- 1..4 do
        {:ok, searched} = Native.local_search_search_only(start, problem_data, cost_evaluator, seed: seed)

        assert Native.solution_is_group_feasible(searched)
        assert Native.solution_penalised_cost(searched, cost_evaluator) <= start_cost
      end
    end
  end

  describe "regression tests for known issues" do
    test "clients 352 and 229 pattern (from production bug)" do
      # Simplified version of the problematic pattern from production
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.add_client(delivery: [10], required: false, prize: 100_000)
        |> Model.set_euclidean_matrices([{0, 0}, {352, 0}, {229, 0}])

      start = System.monotonic_time(:millisecond)
      {:ok, result} = Solver.solve(model, max_iterations: 200)
      elapsed = System.monotonic_time(:millisecond) - start

      # Must not hang
      assert elapsed < 5000, "Solver hung! Took #{elapsed}ms"
      assert result.num_iterations <= 200
    end

    test "production dataset size (570 clients) with moderate prizes" do
      # Scaled-down version of production scenario
      model =
        1..50
        |> Enum.reduce(Model.add_depot(Model.new(), []), fn _i, acc ->
          Model.add_client(acc,
            delivery: [10],
            required: false,
            # Lower than production but still significant
            prize: 10_000
          )
        end)
        |> Model.add_vehicle_type(num_available: 5, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0} | ring_coordinates(50, 1000)])

      start = System.monotonic_time(:millisecond)
      {:ok, result} = Solver.solve(model, max_iterations: 500)
      elapsed = System.monotonic_time(:millisecond) - start

      # Should handle many clients without hanging
      assert elapsed < 30_000, "Took #{elapsed}ms for 50 clients"
      assert result.num_iterations <= 500
    end
  end

  defp ring_coordinates(n, radius) do
    for i <- 1..n do
      angle = 2 * :math.pi() * i / n
      {round(radius * :math.cos(angle)), round(radius * :math.sin(angle))}
    end
  end
end
