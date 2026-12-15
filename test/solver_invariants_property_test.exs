defmodule ExVrp.SolverInvariantsPropertyTest do
  @moduledoc """
  Fuzzes the solver end to end. Random small models (`ExVrp.Fuzz.ModelSpec.generator/0`) and every
  combination of boundary values on a three-client model (`ExVrp.Fuzz.ModelSpec.boundary_cases/0`)
  go through `ExVrp.solve/2`, local search and warm starts, and `ExVrp.Fuzz.Invariants` checks
  each solution against its model from first principles: visits, completeness, groups,
  shipments, forbidden locations, locks, fleet size, reloads, distance, load, time warp,
  feasibility and cost.

  Depot time windows are left out: the search does not price them yet, so the solution's time
  warp and its schedule disagree on purpose until it does.

  A search without perturbation never makes a complete, group-feasible start costlier, with two
  deliberate exceptions the property steps around. Dropping reload depots skips the last-resort
  multi-trip pass, which prices a new trip optimistically (prize against distance alone) because
  exact pricing there was measured to cost a fifth of the clients it places. Dropping forbidden
  locations and same-vehicle groups skips `insertConstrainedFirst`, which inserts zone-restricted
  clients and unplaced group members whether or not they pay, optional ones included. An
  incomplete start may get costlier too, since the search must insert what is missing and the
  penalised cost does not price what is missing.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVrp.Fuzz.Invariants
  alias ExVrp.Fuzz.ModelSpec
  alias ExVrp.IteratedLocalSearch.Result
  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.Solution

  @moduletag :nif_required
  @moduletag timeout: 600_000

  @solve_timeout 20_000
  @iterations 25

  property "every solve keeps its model's invariants" do
    check all(spec <- ModelSpec.generator(), seed <- integer(1..10_000), max_runs: 200) do
      model = ModelSpec.build(spec)
      assert Model.validate(model) == :ok

      assert solve_violations(model, seed) == []
    end
  end

  property "local search from a random start keeps the invariants" do
    check all(spec <- ModelSpec.generator(), seed <- integer(1..10_000), max_runs: 200) do
      model = ModelSpec.build(spec)
      {:ok, problem_data} = Model.to_problem_data(model)
      cost_evaluator = cost_evaluator(model)
      {:ok, start} = Native.create_random_solution(problem_data, seed: seed)
      {:ok, perturbed} = Native.local_search(start, problem_data, cost_evaluator, seed: seed)

      assert Invariants.violations(model, start, cost_evaluator, false) == []
      assert Invariants.violations(model, perturbed, cost_evaluator, false) == []
    end
  end

  property "a search without perturbation from a complete start never raises the penalised cost" do
    check all(
            spec <- map(ModelSpec.generator(), &without_forced_insertions/1),
            seed <- integer(1..10_000),
            max_runs: 200
          ) do
      model = ModelSpec.build(spec)
      {:ok, problem_data} = Model.to_problem_data(model)
      cost_evaluator = cost_evaluator(model)
      {:ok, start} = Native.create_random_solution(problem_data, seed: seed)
      {:ok, searched} = Native.local_search_search_only(start, problem_data, cost_evaluator, seed: seed)

      assert Invariants.violations(model, searched, cost_evaluator, false) == []
      assert search_cost_violations(start, searched, cost_evaluator) == []
    end
  end

  property "a solve warm-started from a feasible solution ends no costlier than it" do
    check all(spec <- ModelSpec.generator(), seed <- integer(1..10_000), max_runs: 100) do
      model = ModelSpec.build(spec)
      {:ok, first} = solve(model, seed)

      assert warm_start_violations(model, first, seed) == []
    end
  end

  test "every combination of boundary values keeps its model's invariants" do
    failures =
      ModelSpec.boundary_cases()
      |> Task.async_stream(&boundary_failure/1, ordered: false, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, failure} -> failure end)

    assert failures == []
  end

  test "every corner of the numeric ranges keeps its model's invariants" do
    failures =
      ModelSpec.corner_cases()
      |> Task.async_stream(&boundary_failure/1, ordered: false, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, failure} -> failure end)

    assert failures == []
  end

  defp boundary_failure({switches, spec}) do
    model = ModelSpec.build(spec)

    case Model.validate(model) do
      :ok -> boundary_solve_failure(switches, model)
      {:error, reasons} -> [{switches, {:invalid_model, reasons}}]
    end
  end

  defp boundary_solve_failure(switches, model) do
    case solve_violations(model, 1) do
      [] -> []
      violations -> [{switches, violations}]
    end
  end

  defp solve_violations(model, seed) do
    case solve(model, seed) do
      {:ok, result} -> Invariants.violations(model, result.best.solution_ref, cost_evaluator(model), true)
      failure -> [{:solve_failed, failure}]
    end
  end

  defp without_forced_insertions(spec) do
    %{
      spec
      | vehicle_types: Enum.map(spec.vehicle_types, &%{&1 | reload_depots: []}),
        forbidden: Enum.map(spec.forbidden, fn _clients -> [] end),
        same_vehicle_groups: []
    }
  end

  defp search_cost_violations(start, searched, cost_evaluator) do
    cost_rise(
      Native.solution_is_complete(start) and Native.solution_is_group_feasible(start),
      Native.solution_penalised_cost(start, cost_evaluator),
      Native.solution_penalised_cost(searched, cost_evaluator)
    )
  end

  defp cost_rise(false = _start_complete?, _start_cost, _searched_cost), do: []
  defp cost_rise(true, start_cost, searched_cost) when searched_cost <= start_cost, do: []
  defp cost_rise(true, start_cost, searched_cost), do: [{:search_got_costlier, start_cost, searched_cost}]

  defp warm_start_violations(model, first, seed) do
    with true <- Result.feasible?(first),
         {:ok, initial_routes} <- Solution.warm_start(first.best),
         {:ok, resumed} <- solve(model, seed + 1, initial_routes) do
      compare_warm_start(Result.cost(first), Result.cost(resumed))
    else
      {:error, {:vehicle_type_has_several_routes, _vehicle_type}} -> []
      false -> []
      failure -> [{:warm_start_failed, failure}]
    end
  end

  defp compare_warm_start(start_cost, resumed_cost) when resumed_cost <= start_cost, do: []
  defp compare_warm_start(start_cost, resumed_cost), do: [{:warm_start_got_costlier, start_cost, resumed_cost}]

  defp solve(model, seed, initial_routes \\ nil) do
    task = Task.async(fn -> ExVrp.solve(model, solve_options(seed, initial_routes)) end)

    case Task.yield(task, @solve_timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      nil -> {:hung, @solve_timeout}
      {:exit, reason} -> {:crashed, reason}
    end
  end

  defp solve_options(seed, nil), do: [seed: seed, max_iterations: @iterations, num_starts: 1]
  defp solve_options(seed, initial_routes), do: [initial_routes: initial_routes] ++ solve_options(seed, nil)

  defp cost_evaluator(model) do
    dims = model.vehicle_types |> hd() |> Map.fetch!(:capacity) |> length()

    {:ok, cost_evaluator} =
      Native.create_cost_evaluator(load_penalties: List.duplicate(20.0, dims), tw_penalty: 20.0, dist_penalty: 20.0)

    cost_evaluator
  end
end
