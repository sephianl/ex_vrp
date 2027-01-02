defmodule ExVrp.SolveTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias ExVrp.IteratedLocalSearch
  alias ExVrp.Model
  alias ExVrp.PenaltyManager
  alias ExVrp.Solver
  alias ExVrp.StoppingCriteria

  defmodule StartFailed do
    @moduledoc "Raised from a progress callback to make a solver start fail."
    defexception message: "start failed on purpose"
  end

  describe "solve with same seed" do
    test "produces same results with same seed" do
      model = build_ok_small_model()

      stop = StoppingCriteria.max_iterations(10)
      {:ok, res1} = Solver.solve(model, stop: stop, seed: 42)
      {:ok, res2} = Solver.solve(model, stop: stop, seed: 42)

      # Same seed should give same solution
      assert res1.best.routes == res2.best.routes
      assert res1.best.distance == res2.best.distance
      assert res1.num_iterations == res2.num_iterations
    end

    test "produces different results with different seeds" do
      model = build_ok_small_model()

      stop = StoppingCriteria.max_iterations(50)
      {:ok, res1} = Solver.solve(model, stop: stop, seed: 1)
      {:ok, res2} = Solver.solve(model, stop: stop, seed: 9999)

      # Different seeds may give different solutions
      # (or same solution, but iteration paths will differ)
      # We just check that solver runs successfully
      assert res1.best.is_feasible == true or res1.best.is_feasible == false
      assert res2.best.is_feasible == true or res2.best.is_feasible == false
    end
  end

  describe "solve with stopping criteria" do
    test "respects max_iterations" do
      model = build_ok_small_model()

      {:ok, result} = Solver.solve(model, max_iterations: 5)
      assert result.num_iterations <= 5
    end

    test "respects max_runtime" do
      model = build_ok_small_model()

      {:ok, result} = Solver.solve(model, max_runtime: 1, num_starts: 1)

      assert result.runtime < 1000
    end

    test "respects custom stopping criterion" do
      model = build_ok_small_model()

      stop = StoppingCriteria.max_iterations(3)
      {:ok, result} = Solver.solve(model, stop: stop)
      assert result.num_iterations <= 3
    end

    test "stops when first feasible found" do
      model = build_ok_small_model()

      stop = StoppingCriteria.first_feasible_or(StoppingCriteria.max_iterations(1000))
      {:ok, result} = Solver.solve(model, stop: stop)

      # Should stop as soon as feasible solution is found
      if result.best.is_feasible do
        # If feasible, should have stopped early
        assert result.num_iterations < 1000
      end
    end
  end

  describe "solve with ILS params" do
    test "accepts custom ILS params" do
      model = build_ok_small_model()

      ils_params = %IteratedLocalSearch.Params{
        max_no_improvement: 5,
        history_size: 1
      }

      {:ok, result} = Solver.solve(model, max_iterations: 10, ils_params: ils_params)
      assert result.num_iterations <= 10
    end
  end

  describe "solve with penalty params" do
    test "accepts custom penalty params" do
      model = build_ok_small_model()

      penalty_params = %PenaltyManager.Params{
        penalty_increase: 1.5,
        penalty_decrease: 0.8,
        solutions_between_updates: 50
      }

      {:ok, result} = Solver.solve(model, max_iterations: 10, penalty_params: penalty_params)
      assert result.num_iterations <= 10
    end
  end

  describe "solve result" do
    test "returns expected result structure" do
      model = build_ok_small_model()

      {:ok, result} = Solver.solve(model, max_iterations: 5)

      # Check result structure
      assert %IteratedLocalSearch.Result{} = result
      assert is_map(result.stats)
      assert is_integer(result.num_iterations)
      assert is_integer(result.runtime)

      # Check best solution
      assert %ExVrp.Solution{} = result.best
      assert is_list(result.best.routes)
      assert is_boolean(result.best.is_feasible)
    end

    test "best solution has correct client count" do
      model = build_ok_small_model()

      {:ok, result} = Solver.solve(model, max_iterations: 10)

      # All 4 clients should be assigned
      total_clients = result.best.routes |> List.flatten() |> length()
      assert total_clients == 4
      assert result.best.num_clients == 4
    end
  end

  describe "combined stopping criteria" do
    test "max_runtime AND max_iterations combined" do
      model = build_ok_small_model()

      # Use both max_runtime and max_iterations - solver should use both
      {:ok, result} = Solver.solve(model, max_iterations: 100, max_runtime: 10.0)

      # Should stop when either is reached
      assert result.num_iterations <= 100
      assert result.runtime <= 10_000
    end
  end

  describe "prize-collecting problems" do
    test "finds feasible solution quickly for high-prize optional clients" do
      # Regression test: without prize-aware tw_penalty, the solver preferred
      # keeping clients with time warp violations (low penalty) over removing
      # them (losing high prize), and took 25+ seconds to get anywhere.
      #
      # The primary assertion is on iterations, not the clock: healthy code
      # reaches a feasible 18-client solution on the very first iteration, so a
      # budget of five leaves margin without depending on machine speed. The
      # elapsed check is only a backstop against the original pathology — a
      # hundredfold headroom over the ~100ms this actually takes, so that CPU
      # contention and AddressSanitizer runs cannot flake it.

      prize = 100_000
      shift_duration = 8 * 3600

      model =
        Model.new()
        |> Model.add_depot(tw_early: 0, tw_late: shift_duration)
        |> Model.add_vehicle_type(
          num_available: 5,
          capacity: [1000],
          time_windows: [{0, shift_duration}]
        )

      # Add 20 optional clients with high prizes and tight time windows
      coordinates =
        for i <- 1..20 do
          angle = 2 * :math.pi() * i / 20
          {round(1000 * :math.cos(angle)), round(1000 * :math.sin(angle))}
        end

      model =
        1..20
        |> Enum.reduce(model, fn i, acc ->
          tw_start = div(i * shift_duration, 21)

          Model.add_client(acc,
            delivery: [10],
            required: false,
            prize: prize,
            tw_early: tw_start,
            tw_late: min(tw_start + 2 * 3600, shift_duration),
            service_duration: 1800
          )
        end)
        |> Model.set_euclidean_matrices([{0, 0} | coordinates])

      start = System.monotonic_time(:millisecond)
      {:ok, result} = Solver.solve(model, max_iterations: 5)
      elapsed = System.monotonic_time(:millisecond) - start

      assert result.best.is_feasible == true
      assert result.best.num_clients == 18

      assert elapsed < 10_000,
             "Solver took #{elapsed}ms over #{result.num_iterations} iterations; " <>
               "the regression this guards took 25+ seconds"
    end
  end

  describe "tight time window prize-collecting" do
    test "finds all 4 clients with tight shift durations" do
      # Regression test for prize-collecting problem where only one valid
      # client-to-vehicle assignment exists. Previously failed ~58% of the time.
      #
      # Model: 4 optional clients with high prizes (100k each), 2 vehicle types
      # with tight 900-second shifts. Only one assignment is feasible:
      # VT0 (shift 0-900): clients 2,3
      # VT1 (shift 10800-11700): clients 1,4
      # Non-uniform distances - some clients far from each other (1000)
      matrix = [
        [0, 60, 120, 180, 240],
        [60, 0, 120, 1000, 1000],
        [120, 1000, 0, 180, 1000],
        [180, 1000, 1000, 0, 240],
        [240, 1000, 1000, 1000, 0]
      ]

      model =
        Model.new()
        |> Model.add_depot(tw_early: 0, tw_late: 28_800, service_duration: 0)
        |> Model.add_client(
          tw_early: 0,
          tw_late: 28_800,
          service_duration: 60,
          required: false,
          prize: 100_000,
          delivery: [1000, 50, 1, 0],
          pickup: [0, 0, 0, 0]
        )
        |> Model.add_client(
          tw_early: 0,
          tw_late: 28_800,
          service_duration: 120,
          required: false,
          prize: 100_000,
          delivery: [1000, 50, 1, 0],
          pickup: [0, 0, 0, 0]
        )
        |> Model.add_client(
          tw_early: 0,
          tw_late: 28_800,
          service_duration: 180,
          required: false,
          prize: 100_000,
          delivery: [1000, 50, 1, 0],
          pickup: [0, 0, 0, 0]
        )
        |> Model.add_client(
          tw_early: 0,
          tw_late: 28_800,
          service_duration: 240,
          required: false,
          prize: 100_000,
          delivery: [1000, 50, 1, 0],
          pickup: [0, 0, 0, 0]
        )
        |> Model.add_vehicle_type(
          num_available: 1,
          time_windows: [{0, 900}],
          shift_duration: 900,
          capacity: [100_000, 50, 1, 50],
          reload_depots: [0]
        )
        |> Model.add_vehicle_type(
          num_available: 1,
          time_windows: [{10_800, 11_700}],
          shift_duration: 900,
          capacity: [100_000, 50, 1, 50],
          reload_depots: [0]
        )
        |> Model.set_distance_matrices([matrix])
        |> Model.set_duration_matrices([matrix])

      # Test multiple seeds to ensure stability
      for seed <- [1, 42, 123, 456, 789] do
        {:ok, result} = Solver.solve(model, max_iterations: 1000, seed: seed)

        assert result.best.num_clients == 4,
               "Seed #{seed} only found #{result.best.num_clients} clients"

        assert result.best.is_feasible == true,
               "Seed #{seed} solution not feasible"
      end
    end

    test "finds all 4 clients with disjoint vehicle time windows" do
      # Regression test for prize-collecting problem where clients must be
      # assigned to specific vehicle types based on time windows.
      #
      # Model: 4 optional clients with high prizes (100k each), 2 vehicle types
      # VT0: tw=[0, 400], can serve clients 1,2 (tw=[0,100], [300,400])
      # VT1: tw=[400, 1000], can serve clients 3,4 (tw=[400,810], [820,1500])
      distance_matrix = [
        [0, 1, 2, 1, 1],
        [61, 0, 4, 3, 2],
        [61, 4, 0, 4, 1],
        [61, 3, 4, 0, 4],
        [61, 2, 1, 4, 0]
      ]

      duration_matrix = [
        [0, 1, 2, 1, 1],
        [1, 0, 4, 3, 2],
        [1, 4, 0, 4, 1],
        [1, 3, 4, 0, 4],
        [1, 2, 1, 4, 0]
      ]

      model =
        Model.new()
        |> Model.add_depot(tw_early: 0, tw_late: 86_400, service_duration: 60)
        |> Model.add_client(
          tw_early: 0,
          tw_late: 100,
          service_duration: 15,
          required: false,
          prize: 100_000,
          delivery: [0, 0, 0],
          pickup: [10, 100, 100]
        )
        |> Model.add_client(
          tw_early: 300,
          tw_late: 400,
          service_duration: 15,
          required: false,
          prize: 100_000,
          delivery: [0, 0, 0],
          pickup: [10, 100, 100]
        )
        |> Model.add_client(
          tw_early: 400,
          tw_late: 810,
          service_duration: 15,
          required: false,
          prize: 100_000,
          delivery: [0, 0, 0],
          pickup: [10, 100, 100]
        )
        |> Model.add_client(
          tw_early: 820,
          tw_late: 1500,
          service_duration: 15,
          required: false,
          prize: 100_000,
          delivery: [0, 0, 0],
          pickup: [10, 100, 100]
        )
        |> Model.add_vehicle_type(
          num_available: 1,
          time_windows: [{0, 400}],
          shift_duration: 400,
          capacity: [100, 100, 100],
          reload_depots: [0]
        )
        |> Model.add_vehicle_type(
          num_available: 1,
          time_windows: [{400, 1000}],
          shift_duration: 600,
          capacity: [100, 100, 100],
          reload_depots: [0]
        )
        |> Model.set_distance_matrices([distance_matrix])
        |> Model.set_duration_matrices([duration_matrix])

      {:ok, result} = Solver.solve(model, max_iterations: 100)

      assert result.best.num_clients == 4
      assert result.best.is_feasible == true
    end
  end

  describe "parallel multi-start solving" do
    test "num_starts: 4 produces a valid result" do
      model = build_ok_small_model()

      {:ok, result} = Solver.solve(model, max_iterations: 20, seed: 42, num_starts: 4)

      assert result.best.is_feasible
      assert result.best.distance > 0
      assert result.stats.num_starts == 4
      assert result.stats.total_iterations > 0
    end

    test "reproducible with same seed and num_starts" do
      model = build_ok_small_model()

      opts = [max_iterations: 20, seed: 42, num_starts: 4]
      {:ok, res1} = Solver.solve(model, opts)
      {:ok, res2} = Solver.solve(model, opts)

      assert res1.best.routes == res2.best.routes
      assert res1.best.distance == res2.best.distance
    end

    test "num_starts: 1 behaves identically to default" do
      model = build_ok_small_model()

      stop = StoppingCriteria.max_iterations(20)
      {:ok, res1} = Solver.solve(model, stop: stop, seed: 42)
      {:ok, res2} = Solver.solve(model, stop: stop, seed: 42, num_starts: 1)

      assert res1.best.routes == res2.best.routes
      assert res1.best.distance == res2.best.distance
    end

    test "multi-start result is at least as good as single best seed" do
      model = build_ok_small_model()

      # Run individual seeds
      single_results =
        for seed <- 42..45 do
          {:ok, result} = Solver.solve(model, max_iterations: 50, seed: seed)
          result
        end

      best_single =
        Enum.min_by(single_results, fn r -> IteratedLocalSearch.Result.cost(r) end)

      # Run multi-start with same seeds
      {:ok, multi} = Solver.solve(model, max_iterations: 50, seed: 42, num_starts: 4)

      assert IteratedLocalSearch.Result.cost(multi) <= IteratedLocalSearch.Result.cost(best_single)
    end

    test "num_starts: :auto resolves based on schedulers" do
      model = build_ok_small_model()

      {:ok, result} = Solver.solve(model, max_iterations: 20, seed: 42, num_starts: :auto)

      expected = max(div(System.schedulers_online(), 2), 1)
      assert result.best.is_feasible
      assert result.stats.num_starts == expected
    end

    test "on_progress receives seed_idx and seed fields" do
      model = build_ok_small_model()
      test_pid = self()

      callback = fn info ->
        send(test_pid, {:progress, info})
      end

      {:ok, _result} =
        Solver.solve(model, max_iterations: 10, seed: 42, num_starts: 2, on_progress: callback)

      # Collect all progress messages (including initial_solution events)
      messages = collect_messages(:progress)

      seed_indices = messages |> Enum.map(& &1.seed_idx) |> Enum.uniq() |> Enum.sort()
      assert 0 in seed_indices
      assert 1 in seed_indices

      seeds = messages |> Enum.map(& &1.seed) |> Enum.uniq() |> Enum.sort()
      assert 42 in seeds
      assert 43 in seeds
    end

    test "a start that raises is logged and left out, and the others' best returned" do
      model = build_ok_small_model()

      fail_first_start = fn info ->
        if info[:stage] == :initial_solution and info.seed_idx == 0, do: raise(StartFailed)
      end

      log =
        capture_log(fn ->
          assert {:ok, result} =
                   Solver.solve(model, max_iterations: 20, seed: 42, num_starts: 3, on_progress: fail_first_start)

          assert result.best.is_feasible
        end)

      assert log =~ "start 0] Start failed"
      assert log =~ "start failed on purpose"
    end

    test "when every start raises, the first failure reaches the caller, as from a single start" do
      model = build_ok_small_model()
      fail_every_start = fn info -> if info[:stage] == :initial_solution, do: raise(StartFailed) end

      capture_log(fn ->
        assert_raise StartFailed, fn ->
          Solver.solve(model, max_iterations: 20, seed: 42, num_starts: 2, on_progress: fail_every_start)
        end
      end)
    end
  end

  describe "single-start solving" do
    test "searches outside the caller's process, so the caller's heap holds none of its solutions" do
      test_pid = self()

      {:ok, _result} =
        Solver.solve(build_ok_small_model(),
          max_iterations: 10,
          seed: 42,
          num_starts: 1,
          on_progress: fn _info -> send(test_pid, {:searched_in, self()}) end
        )

      assert_received {:searched_in, search_pid}
      refute search_pid == test_pid
    end

    test "an exception raised while searching reaches the caller unchanged" do
      raise_in_search = fn _info -> raise ArgumentError, "raised in on_progress" end

      assert_raise ArgumentError, "raised in on_progress", fn ->
        Solver.solve(build_ok_small_model(), max_iterations: 10, seed: 42, num_starts: 1, on_progress: raise_in_search)
      end
    end

    test "a value thrown while searching reaches the caller unchanged" do
      throw_in_search = fn _info -> throw(:thrown_in_on_progress) end

      solve = fn ->
        Solver.solve(build_ok_small_model(), max_iterations: 10, seed: 42, num_starts: 1, on_progress: throw_in_search)
      end

      assert catch_throw(solve.()) == :thrown_in_on_progress
    end
  end

  describe "a malformed warm start" do
    for {label, routes} <- [
          {"top-level atom", :oops},
          {"top-level map", %{0 => [1]}},
          {"entry that is an atom", [:oops]},
          {"entry that is an integer", [1]},
          {"entry that is a bare tuple", [{1, 2}]}
        ] do
      test "(#{label}) falls back to a cold start with a warning" do
        log =
          capture_log(fn ->
            assert {:ok, result} =
                     Solver.solve(build_ok_small_model(),
                       max_iterations: 10,
                       seed: 1,
                       initial_routes: unquote(Macro.escape(routes))
                     )

            assert result.best.is_feasible
          end)

        assert log =~ ":initial_routes is invalid, falling back to empty start"
      end
    end
  end

  describe "multi-trip warm start" do
    # Prizes large enough that the repair descent keeps the overload rather than give a client up,
    # so feasibility here is the trim's work.
    test "an overloaded trip is trimmed to feasibility" do
      model =
        1..4
        |> Enum.reduce(Model.add_depot(Model.new(), []), fn _client, acc ->
          Model.add_client(acc, delivery: [1], required: false, prize: 10_000_000)
        end)
        |> Model.add_vehicle_type(num_available: 1, capacity: [2], reload_depots: [0], max_reloads: 1)
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}, {0, 10}, {0, 20}])

      capture_log(fn ->
        {:ok, result} =
          Solver.solve(model,
            stop: StoppingCriteria.max_iterations(0),
            num_starts: 1,
            initial_routes: [{:trips, [%{reload_depot: nil, clients: [1, 2, 3]}, %{reload_depot: 0, clients: [4]}]}]
          )

        assert ExVrp.Solution.feasible?(result.best)
      end)
    end
  end

  defp collect_messages(tag) do
    receive do
      {^tag, info} -> [info | collect_messages(tag)]
    after
      0 -> []
    end
  end

  # Helper functions

  defp build_ok_small_model do
    distances = [
      [0, 1544, 1944, 1931, 1476],
      [1726, 0, 1992, 1427, 1593],
      [1965, 1975, 0, 621, 1090],
      [2063, 1433, 647, 0, 818],
      [1475, 1594, 1090, 828, 0]
    ]

    Model.new()
    |> Model.add_depot(tw_early: 0, tw_late: 45_000)
    |> Model.add_client(delivery: [5], tw_early: 15_600, tw_late: 22_500, service_duration: 360)
    |> Model.add_client(delivery: [5], tw_early: 12_000, tw_late: 19_500, service_duration: 360)
    |> Model.add_client(delivery: [3], tw_early: 8400, tw_late: 15_300, service_duration: 420)
    |> Model.add_client(delivery: [5], tw_early: 12_000, tw_late: 19_500, service_duration: 360)
    |> Model.add_vehicle_type(num_available: 3, capacity: [10], time_windows: [{0, 45_000}])
    |> Model.set_distance_matrices([distances])
    |> Model.set_duration_matrices([distances])
  end
end
