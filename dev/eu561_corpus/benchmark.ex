defmodule ExVrp.EU561Corpus.Benchmark do
  @moduledoc """
  Times one warm-started solve the way VRP-23 splits it: the setup that repairs the warm start,
  the first three ILS iterations, and the steady state after them, which a short run's mean hides.

  The setup is a solve of 0 iterations, which hands back the repaired warm start. The ILS then
  runs from that start for `3 + iterations` iterations, with a stopping function that stamps
  the clock at each iteration, so one run splits into its phases. One start, the local search
  cap lifted: counts, costs and the repair gap repeat per seed, while every millisecond is
  wall-clock and moves with the machine's load. The ILS's local search is a fresh one, so its
  random draws differ from those of the same seed's `ExVrp.solve/2`, whose setup draws first.

  It takes any model with a warm start, so a private week can be measured next to the synthetic
  ones with the same code.
  """

  alias ExVrp.EU561Corpus.RepairGap
  alias ExVrp.IteratedLocalSearch
  alias ExVrp.Native
  alias ExVrp.PenaltyManager
  alias ExVrp.Solution
  alias ExVrp.WarmStart

  @warmup_iterations 3
  @uncapped_local_search_ms 600_000
  @descent_operators [
    :exchange10,
    :exchange20,
    :exchange11,
    :exchange21,
    :exchange22,
    :swap_tails,
    :relocate_with_depot
  ]

  @typedoc "One run's counts; `mix bench.eu561` adds the size, rule mode and seed it ran."
  @type measurement :: %{
          optional(:size) => atom(),
          optional(:mode) => atom(),
          optional(:seed) => non_neg_integer(),
          label: String.t(),
          clients: non_neg_integer(),
          iterations: non_neg_integer(),
          setup_ms: non_neg_integer(),
          setup_time_warp: non_neg_integer(),
          setup_feasible: boolean(),
          setup_clients_planned: non_neg_integer(),
          warm_start_time_warp: non_neg_integer(),
          first_iterations_ms: integer(),
          steady_ms_per_iteration: float(),
          cost: integer(),
          feasible: boolean(),
          clients_planned: non_neg_integer(),
          routes: non_neg_integer(),
          descent_evaluations: non_neg_integer(),
          descent_ms: non_neg_integer(),
          repair_gap: RepairGap.t()
        }

  @doc "Measures `model` warm-started from `warm_start` over `iterations` steady-state iterations."
  @spec run(String.t(), ExVrp.Model.t(), list(), pos_integer(), non_neg_integer(), PenaltyManager.Params.t()) ::
          measurement()
  def run(label, model, warm_start, iterations, seed, penalty_params) do
    {setup_ms, setup} = :timer.tc(fn -> solve(model, warm_start, 0, seed, penalty_params) end, :millisecond)
    %Solution{solution_ref: start, problem_data: problem_data} = setup.best
    penalty_manager = PenaltyManager.init_from(problem_data, penalty_params)
    {:ok, stamps} = Agent.start_link(fn -> [] end)
    stop = stamping_stop(stamps, @warmup_iterations + iterations)

    %{best: best} =
      IteratedLocalSearch.run(
        problem_data,
        penalty_manager,
        Native.create_local_search(problem_data, seed),
        start,
        stop,
        uncapped(),
        seed: seed
      )

    [finished | _earlier] = newest_first = Agent.get(stamps, & &1)
    Agent.stop(stamps)
    [started | iteration_ends] = Enum.reverse(newest_first)
    warmed_up = Enum.at(iteration_ends, @warmup_iterations - 1)
    {:ok, cost_evaluator} = PenaltyManager.cost_evaluator(penalty_manager)
    {descent_ms, descent} = :timer.tc(fn -> descent(best, cost_evaluator) end, :millisecond)

    %{
      label: label,
      clients: length(model.clients),
      iterations: iterations,
      setup_ms: setup_ms,
      setup_time_warp: time_warp(setup.best.solution_ref),
      setup_feasible: setup.best.is_feasible,
      setup_clients_planned: setup.best.num_clients,
      warm_start_time_warp: warm_start_time_warp(setup.best.problem_data, warm_start),
      first_iterations_ms: warmed_up - started,
      steady_ms_per_iteration: (finished - warmed_up) / iterations,
      cost: Native.solution_penalised_cost(best.solution_ref, cost_evaluator),
      feasible: best.is_feasible,
      clients_planned: best.num_clients,
      routes: Enum.count(best.routes, &(&1 != [])),
      descent_evaluations: Enum.sum_by(descent.operators, & &1.num_evaluations),
      descent_ms: descent_ms,
      repair_gap: RepairGap.measure(best.solution_ref, best.problem_data, penalty_manager)
    }
  end

  @doc """
  One start of `iterations` ILS iterations from `warm_start`, with every ILS default but the cap
  on one local search, lifted so the run repeats per seed whatever the machine's load.
  """
  @spec solve(ExVrp.Model.t(), list(), non_neg_integer(), non_neg_integer(), PenaltyManager.Params.t()) ::
          IteratedLocalSearch.Result.t()
  def solve(model, warm_start, iterations, seed, penalty_params) do
    {:ok, result} =
      ExVrp.solve(model,
        max_iterations: iterations,
        initial_routes: warm_start,
        num_starts: 1,
        seed: seed,
        penalty_params: penalty_params,
        ils_params: uncapped()
      )

    result
  end

  @doc """
  The ILS defaults with the cap on one local search lifted. Built with `struct/2`, not a literal,
  so the harness still compiles against a solver from before the cap, which the CI A/B builds
  as its base: that solver had no cap to lift, and drops the field.
  """
  @spec uncapped() :: IteratedLocalSearch.Params.t()
  def uncapped, do: struct(IteratedLocalSearch.Params, max_local_search_ms: @uncapped_local_search_ms)

  defp stamping_stop(stamps, iterations) do
    fn _best_cost ->
      now = System.monotonic_time(:millisecond)
      Agent.get_and_update(stamps, &{length(&1) >= iterations, [now | &1]})
    end
  end

  defp descent(%Solution{solution_ref: solution, problem_data: problem_data}, cost_evaluator),
    do:
      Native.local_search_stats(solution, problem_data, cost_evaluator,
        exhaustive: true,
        node_operators: @descent_operators
      )

  @doc "The summed time warp of `solution`'s routes, duty and clock excess included."
  @spec time_warp(reference()) :: non_neg_integer()
  def time_warp(solution) do
    Enum.sum_by(0..(Native.solution_num_routes(solution) - 1)//1, &Native.solution_route_time_warp(solution, &1))
  end

  defp warm_start_time_warp(problem_data, warm_start),
    do: problem_data |> warm_start_solution(warm_start) |> time_warp()

  @doc "`warm_start`, in `:initial_routes`' shape, as a solution of `problem_data`, unrepaired."
  @spec warm_start_solution(reference(), list()) :: reference()
  def warm_start_solution(problem_data, warm_start) do
    typed = warm_start |> Enum.with_index(&{&2, &1}) |> Enum.reject(&match?({_vehicle_type, []}, &1))
    {:ok, placed} = WarmStart.place_pauses(typed, WarmStart.pause_pools(problem_data))
    {:ok, solution} = Native.create_solution_from_routes_with_types(problem_data, placed)
    solution
  end
end
