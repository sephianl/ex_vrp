defmodule ExVrp.IteratedLocalSearch do
  @moduledoc """
  Iterated Local Search with Late Acceptance Hill-Climbing.

  This is a direct port of PyVRP's IteratedLocalSearch. The algorithm:
  1. Starts with an initial solution
  2. Each iteration: applies local search to generate a candidate
  3. Accepts the candidate using Late Acceptance Hill-Climbing (LAHC)
  4. Restarts from best solution after N iterations without improvement
  5. Continues until stopping criterion is met

  Late Acceptance Hill-Climbing (Burke & Bykov, 2017) accepts moves based on
  comparison with historical solutions, not just the current solution. This
  allows temporary worsening moves to escape local optima.
  """

  alias ExVrp.EliteBoard
  alias ExVrp.Native
  alias ExVrp.PenaltyManager
  alias ExVrp.Solution

  require Logger

  defmodule Params do
    @moduledoc """
    Parameters for Iterated Local Search; pass one as `ExVrp.solve/2`'s
    `:ils_params`.

    - `max_no_improvement` - Iterations without a new best before the search
      restarts from the best solution, or from a fresh one while none is
      feasible yet (default: `800`). Upstream PyVRP uses `150_000`, which assumes
      runs of millions of iterations. A 2-minute solve of about 150 locations
      runs about 10_000, so a value that high never restarts and a stalled
      search burns the rest of its budget. On a 153-order instance, 800 restarts
      3–6 times per start and raises total iterations by about 29%.
    - `history_size` - The length of the late acceptance history (default:
      `300`, as PyVRP #989 tuned it). A candidate is accepted when it beats the current solution or the
      one at the back of the history, so a longer history accepts more
      worsening moves.
    - `exhaustive_on_best` - Whether to polish each new best with a search that
      does not perturb it first (default: `true`, as PyVRP #988 does).
    - `max_local_search_ms` - The longest one local search call may run, in
      milliseconds, within what is left of `max_runtime` (default: `5_000`).
      A call normally takes milliseconds, but one that does not settle, as a
      descent under rest rules from a plan far from legal can, would otherwise
      take the whole budget and leave the search a single iteration.
    """
    defstruct max_no_improvement: 800,
              history_size: 300,
              exhaustive_on_best: true,
              max_local_search_ms: 5_000

    @type t :: %__MODULE__{
            max_no_improvement: pos_integer(),
            history_size: pos_integer(),
            exhaustive_on_best: boolean(),
            max_local_search_ms: pos_integer()
          }
  end

  # Ring buffer that matches PyVRP's RingBuffer behavior exactly
  # Key insight: skip() advances index without storing, keeping old element
  defmodule RingBuffer do
    @moduledoc false
    defstruct buffer: {}, idx: 0, maxlen: 0

    def new(maxlen) do
      %__MODULE__{buffer: Tuple.duplicate(nil, maxlen), idx: 0, maxlen: maxlen}
    end

    def clear(%__MODULE__{maxlen: maxlen}) do
      new(maxlen)
    end

    # Returns the element at current position (will be overwritten on append)
    def peek(%__MODULE__{buffer: buffer, idx: idx, maxlen: maxlen}) do
      elem(buffer, rem(idx, maxlen))
    end

    # Append value at current position and advance index
    def append(%__MODULE__{buffer: buffer, idx: idx, maxlen: maxlen} = rb, value) do
      %{rb | buffer: put_elem(buffer, rem(idx, maxlen), value), idx: idx + 1}
    end

    # Advance index without storing (keeps old value)
    def skip(%__MODULE__{idx: idx} = rb) do
      %{rb | idx: idx + 1}
    end
  end

  defmodule Result do
    @moduledoc """
    Result of running ILS.

    This matches PyVRP's Result class interface:
    - `cost/1` - Returns the cost of the best solution (infinity if infeasible)
    - `feasible?/1` - Returns whether the best solution is feasible
    - `best` - The best Solution found
    - `stats` - Statistics from the search
    - `num_iterations` - Total iterations performed
    - `runtime` - Runtime in milliseconds
    """
    defstruct [:best, :stats, :num_iterations, :runtime]

    @type t :: %__MODULE__{
            best: Solution.t(),
            stats: map(),
            num_iterations: non_neg_integer(),
            runtime: non_neg_integer()
          }

    @doc """
    Returns the cost of the best solution.

    This is the objective the search minimises: `unit_distance_cost` times
    distance, plus `unit_duration_cost` times duration, plus the fixed cost of
    every vehicle used, plus the prizes of any clients left unvisited.

    Returning `best.distance` instead makes callers rank solutions on one term
    of that sum, so a caller comparing independent starts picks on a metric no
    start optimised. That matters most when starts settle on different vehicle
    counts, or when the distance matrix carries penalties rather than metres.

    Returns `:infinity` if the solution is infeasible, matching PyVRP's behavior.
    """
    @spec cost(t()) :: non_neg_integer() | :infinity
    def cost(%__MODULE__{best: %{is_feasible: false}}), do: :infinity
    def cost(%__MODULE__{stats: %{final_cost: final_cost}}), do: final_cost

    @doc """
    Returns whether the best solution is feasible.
    """
    @spec feasible?(t()) :: boolean()
    def feasible?(%__MODULE__{best: best}) do
      best.is_feasible
    end

    @doc """
    Returns a summary string of the result.
    """
    @spec summary(t()) :: String.t()
    def summary(%__MODULE__{} = result) do
      """
      Solution results
      ================
      Feasible: #{result.best.is_feasible}
      Cost: #{cost(result)}
      Routes: #{length(result.best.routes)}
      Clients: #{result.best.num_clients}
      Distance: #{result.best.distance}
      Duration: #{result.best.duration}
      Iterations: #{result.num_iterations}
      Runtime: #{result.runtime}ms
      """
    end
  end

  @type stop_fn :: (non_neg_integer() -> boolean())

  @doc """
  Runs the Iterated Local Search algorithm.

  ## Parameters

  - `problem_data` - Reference to the problem data
  - `penalty_manager` - PenaltyManager for dynamic penalty adjustment
  - `local_search` - Persistent LocalSearch resource from Native.create_local_search/1
  - `initial_solution` - Starting solution reference
  - `stop_fn` - Function that takes best_cost and returns true to stop
  - `params` - ILS parameters (optional)

  ## Returns

  A Result struct containing the best solution found and statistics.
  """
  @spec run(reference(), PenaltyManager.t(), reference(), reference(), stop_fn(), Params.t(), keyword()) :: Result.t()
  def run(problem_data, penalty_manager, local_search, initial_solution, stop_fn, params \\ %Params{}, opts \\ []) do
    start_time = System.monotonic_time(:millisecond)

    # Get seed from options, default to random
    seed = Keyword.get(opts, :seed, :rand.uniform(1_000_000))
    on_progress = Keyword.get(opts, :on_progress)

    max_runtime_ms = Keyword.get(opts, :max_runtime_ms)

    {:ok, cost_eval} = PenaltyManager.cost_evaluator(penalty_manager)

    initial_penalised_cost = Native.solution_penalised_cost(initial_solution, cost_eval)
    # For best selection and stopping criterion, use cost() which returns :infinity for infeasible
    # This matches PyVRP's behavior where infeasible solutions can never become "best"
    initial_cost = Native.solution_cost(initial_solution, cost_eval)

    state = %{
      problem_data: problem_data,
      penalty_manager: penalty_manager,
      local_search: local_search,
      cost_eval: cost_eval,
      params: params,
      best: initial_solution,
      # Use cost() for best selection - infeasible solutions have infinite cost
      best_cost: initial_cost,
      best_penalised_cost: initial_penalised_cost,
      current: initial_solution,
      current_cost: initial_penalised_cost,
      # Ring buffer matching PyVRP's implementation exactly
      history: RingBuffer.new(params.history_size),
      iteration: 0,
      iters_no_improvement: 0,
      initial_cost: initial_penalised_cost,
      # Use seed for reproducible RNG in local search
      rng_seed: seed,
      start_time: start_time,
      max_runtime_ms: max_runtime_ms,
      stats: %{
        improvements: 0,
        restarts: 0
      },
      on_progress: on_progress,
      last_progress_time: start_time,
      elite: Keyword.get(opts, :elite),
      published_cost: nil
    }

    final_state = iterate(state, stop_fn)

    runtime = System.monotonic_time(:millisecond) - start_time

    %Result{
      best: build_solution(final_state.best, problem_data, final_state),
      stats:
        Map.merge(final_state.stats, %{
          initial_cost: final_state.initial_cost,
          final_cost: final_state.best_cost
        }),
      num_iterations: final_state.iteration,
      runtime: runtime
    }
  end

  # Main iteration loop
  defp iterate(state, stop_fn) do
    # Log progress every 100 iterations
    if rem(state.iteration, 100) == 0 and state.iteration > 0 do
      Logger.debug(
        "ILS iteration #{state.iteration}, best_cost=#{state.best_cost}, iters_no_improvement=#{state.iters_no_improvement}"
      )
    end

    # Use best_cost for stopping criterion - this is cost() which returns infinity
    # for infeasible solutions, matching PyVRP's behavior
    if stop_fn.(state.best_cost) do
      state
    else
      state
      |> maybe_restart()
      |> maybe_follow_leader()
      |> search_step()
      |> accept_step()
      |> maybe_publish_best()
      |> update_penalty_manager()
      |> Map.update!(:iteration, &(&1 + 1))
      |> maybe_report_progress()
      |> iterate(stop_fn)
    end
  end

  # Restart from best if no improvement for too long
  defp maybe_restart(%{iters_no_improvement: iters, params: params} = state) do
    if iters >= params.max_no_improvement do
      # On restart: if the best is infeasible, rebuild a fresh initial
      # solution with a different seed. This gives the solver a completely
      # new starting point instead of cycling from the same infeasible state.
      {restart_sol, restart_cost} =
        if state.best_cost == :infinity do
          restart_seed = state.rng_seed + state.stats.restarts + 1
          restart_ls = Native.create_local_search(state.problem_data, restart_seed)
          {:ok, max_eval} = PenaltyManager.max_cost_evaluator(state.penalty_manager)
          {:ok, empty} = Native.create_solution_from_routes(state.problem_data, [])

          {:ok, fresh} = Native.local_search_search_run(restart_ls, empty, max_eval, local_search_timeout_ms(state))
          {fresh, Native.solution_penalised_cost(fresh, state.cost_eval)}
        else
          {state.best, Native.solution_penalised_cost(state.best, state.cost_eval)}
        end

      %{
        state
        | current: restart_sol,
          current_cost: restart_cost,
          history: RingBuffer.clear(state.history),
          iters_no_improvement: 0,
          stats: Map.update!(state.stats, :restarts, &(&1 + 1))
      }
    else
      state
    end
  end

  # A start of a parallel solve given an `EliteBoard` checks, at each checkpoint, whether it has
  # fallen far enough behind the leading start to continue from the leader's best. Without a
  # board the search is untouched.
  defp maybe_follow_leader(%{elite: nil} = state), do: state
  defp maybe_follow_leader(%{elite: %EliteBoard{checkpoints_ms: []}} = state), do: state

  defp maybe_follow_leader(%{elite: %EliteBoard{checkpoints_ms: [due | later]} = board} = state) do
    elapsed_ms = System.monotonic_time(:millisecond) - state.start_time
    follow_at_checkpoint(elapsed_ms >= due, state, %{board | checkpoints_ms: later})
  end

  defp follow_at_checkpoint(false, state, _board), do: state

  defp follow_at_checkpoint(true, state, board) do
    board
    |> EliteBoard.leader_to_follow(state.best_cost)
    |> follow_leader(%{state | elite: board})
  end

  defp follow_leader(nil, state), do: state

  defp follow_leader(leader, state) do
    %{
      state
      | current: leader,
        current_cost: Native.solution_penalised_cost(leader, state.cost_eval),
        history: RingBuffer.clear(state.history),
        iters_no_improvement: 0,
        stats: Map.update(state.stats, :followed_leader, 1, &(&1 + 1))
    }
  end

  defp maybe_publish_best(%{elite: nil} = state), do: state
  defp maybe_publish_best(%{best_cost: cost, published_cost: cost} = state), do: state

  defp maybe_publish_best(%{elite: board, best_cost: cost, best: best} = state) do
    EliteBoard.publish(board, cost, best)
    %{state | published_cost: cost}
  end

  # Apply local search to generate candidate
  defp search_step(state) do
    timeout_ms = local_search_timeout_ms(state)

    # Use persistent LocalSearch for performance
    # RNG is stored in the LocalSearch resource and advances across calls,
    # matching PyVRP's behavior
    {:ok, candidate} =
      Native.local_search_run(
        state.local_search,
        state.current,
        state.cost_eval,
        timeout_ms
      )

    candidate_cost = Native.solution_penalised_cost(candidate, state.cost_eval)

    Map.merge(state, %{
      candidate: candidate,
      candidate_cost: candidate_cost
    })
  end

  # Late Acceptance Hill-Climbing acceptance criterion
  # This matches PyVRP's implementation exactly:
  # - cost() for best selection (infeasible = infinity)
  # - penalised_cost() for LAHC acceptance
  defp accept_step(state) do
    candidate_obj_cost = Native.solution_cost(state.candidate, state.cost_eval)

    {candidate, cand_cost, candidate_obj_cost, state} =
      maybe_exhaustive_on_best(state, candidate_obj_cost)

    %{current: current, current_cost: curr_cost, history: history} = state

    {new_best, new_best_cost, new_best_penalised, new_iters_no_improvement, new_stats} =
      update_best(state, candidate_obj_cost)

    late = RingBuffer.peek(history)
    late_cost = compute_late_cost(late, new_best, state.cost_eval)

    {new_current, new_curr_cost} =
      accept_candidate(candidate, cand_cost, current, curr_cost, state.best_cost, candidate_obj_cost, late_cost)

    new_history = update_history(history, new_current, new_curr_cost, late, late_cost)

    %{
      state
      | current: new_current,
        current_cost: new_curr_cost,
        best: new_best,
        best_cost: new_best_cost,
        best_penalised_cost: new_best_penalised,
        history: new_history,
        iters_no_improvement: new_iters_no_improvement,
        stats: new_stats
    }
  end

  # Exhaustive-on-best (PyVRP #988): when the candidate is a new global best,
  # polish it with a non-perturbing (exhaustive) local-search pass. The polished
  # result replaces the new best only when feasible, and is the candidate the
  # acceptance criterion weighs either way, as in PyVRP. Discarding an
  # infeasible polish instead throws its work away, and the next new best pays
  # for the same polish again: seconds per iteration at 10,000 clients.
  defp maybe_exhaustive_on_best(
         %{params: %{exhaustive_on_best: true}, best_cost: best_cost} = state,
         candidate_obj_cost
       )
       when candidate_obj_cost < best_cost do
    {:ok, polished} =
      Native.local_search_run(
        state.local_search,
        state.candidate,
        state.cost_eval,
        local_search_timeout_ms(state),
        true
      )

    keep_polished_or_candidate(state, polished, candidate_obj_cost)
  end

  defp maybe_exhaustive_on_best(state, candidate_obj_cost),
    do: {state.candidate, state.candidate_cost, candidate_obj_cost, state}

  defp keep_polished_or_candidate(state, polished, candidate_obj_cost) do
    penalised = Native.solution_penalised_cost(polished, state.cost_eval)

    if Native.solution_is_feasible(polished) do
      obj = Native.solution_cost(polished, state.cost_eval)
      {polished, penalised, obj, %{state | candidate: polished, candidate_cost: penalised}}
    else
      {polished, penalised, candidate_obj_cost, state}
    end
  end

  # Update best if candidate improves. Use cost() (infinity for infeasible)
  # so feasible always beats infeasible. When both are infeasible, fall back
  # to penalisedCost so the solver tracks progress toward feasibility.
  defp update_best(state, candidate_obj_cost) do
    %{candidate: candidate, candidate_cost: cand_cost, best: best, best_cost: best_cost} = state
    iters_no_improvement = state.iters_no_improvement + 1

    cond do
      candidate_obj_cost < best_cost ->
        stats = Map.update!(state.stats, :improvements, &(&1 + 1))
        {candidate, candidate_obj_cost, cand_cost, 0, stats}

      best_cost == :infinity and candidate_obj_cost == :infinity and
          cand_cost < state.best_penalised_cost ->
        # Both infeasible but candidate is closer to feasibility.
        # Update best for better restart point but DON'T reset
        # iters_no_improvement — we still want restarts to trigger.
        stats = Map.update!(state.stats, :improvements, &(&1 + 1))
        {candidate, :infinity, cand_cost, iters_no_improvement, stats}

      true ->
        {best, best_cost, state.best_penalised_cost, iters_no_improvement, state.stats}
    end
  end

  # PyVRP lines 157-159: late_cost from history.peek() or best
  defp compute_late_cost(nil, best, cost_eval), do: Native.solution_penalised_cost(best, cost_eval)

  defp compute_late_cost(late, _best, cost_eval), do: Native.solution_penalised_cost(late, cost_eval)

  # Accept if better than late or current. Also always accept the first
  # feasible solution when the current best is infeasible — the transition
  # from infeasible to feasible is always an improvement even if penalised
  # cost is higher (uncollected prizes inflate cost of feasible solutions).
  defp accept_candidate(candidate, cand_cost, current, curr_cost, best_cost, candidate_obj_cost, late_cost) do
    first_feasible? = best_cost == :infinity and candidate_obj_cost != :infinity

    if first_feasible? or cand_cost < late_cost or cand_cost < curr_cost do
      {candidate, cand_cost}
    else
      {current, curr_cost}
    end
  end

  # PyVRP lines 171-174: Update history
  # - append(current) if curr_cost < late_cost OR late is nil
  # - skip() otherwise
  defp update_history(history, current, _curr_cost, nil = _late, _late_cost), do: RingBuffer.append(history, current)

  defp update_history(history, current, curr_cost, _late, late_cost) when curr_cost < late_cost,
    do: RingBuffer.append(history, current)

  defp update_history(history, _current, _curr_cost, _late, _late_cost), do: RingBuffer.skip(history)

  # Registers the candidate's feasibility, which changes the manager on every
  # iteration, and builds a new cost evaluator only when its penalties change.
  # The cached penalised costs of the current and best solutions are re-priced
  # with it, so acceptance never weighs a candidate at today's penalties against
  # a current solution at yesterday's. PyVRP re-prices current on every
  # iteration; between penalty changes that gives the same numbers.
  defp update_penalty_manager(state) do
    new_pm = PenaltyManager.register(state.penalty_manager, state.candidate)

    refresh_cost_evaluator(
      PenaltyManager.penalties(new_pm),
      PenaltyManager.penalties(state.penalty_manager),
      %{state | penalty_manager: new_pm}
    )
  end

  defp refresh_cost_evaluator(penalties, penalties, state), do: state

  defp refresh_cost_evaluator(_new_penalties, _old_penalties, state) do
    {:ok, cost_eval} = PenaltyManager.cost_evaluator(state.penalty_manager)

    %{
      state
      | cost_eval: cost_eval,
        current_cost: Native.solution_penalised_cost(state.current, cost_eval),
        best_penalised_cost: Native.solution_penalised_cost(state.best, cost_eval)
    }
  end

  defp maybe_report_progress(%{on_progress: nil} = state), do: state
  defp maybe_report_progress(%{on_progress: f} = state) when not is_function(f, 1), do: state

  defp maybe_report_progress(state) do
    now = System.monotonic_time(:millisecond)

    if now - state.last_progress_time >= 1000 do
      routes = Native.solution_routes(state.best)
      distance = Native.solution_distance(state.best)
      duration = Native.solution_duration(state.best)
      num_clients = Native.solution_num_clients(state.best)

      state.on_progress.(%{
        iteration: state.iteration,
        best_cost: state.best_cost,
        current_cost: state.current_cost,
        is_feasible: Native.solution_is_feasible(state.best),
        improvements: state.stats.improvements,
        restarts: state.stats.restarts,
        elapsed_ms: now - state.start_time,
        num_routes: length(routes),
        total_duration: duration,
        num_clients: num_clients,
        best_distance: distance
      })

      %{state | last_progress_time: now}
    else
      state
    end
  end

  # The time one local search call may take: what is left of the budget, at most
  # max_local_search_ms. round/1 ensures an integer for the NIF when max_runtime_ms is a float.
  defp local_search_timeout_ms(%{max_runtime_ms: nil, params: params}), do: params.max_local_search_ms

  defp local_search_timeout_ms(%{params: params} = state) do
    elapsed_ms = System.monotonic_time(:millisecond) - state.start_time
    remaining_ms = max(round(state.max_runtime_ms) - elapsed_ms, 1)
    min(remaining_ms, params.max_local_search_ms)
  end

  # Build Solution struct from solution reference
  defp build_solution(solution_ref, problem_data, state) do
    %Solution{
      routes: Native.solution_routes(solution_ref),
      solution_ref: solution_ref,
      problem_data: problem_data,
      distance: Native.solution_distance(solution_ref),
      duration: Native.solution_duration(solution_ref),
      num_clients: Native.solution_num_clients(solution_ref),
      is_feasible: Native.solution_is_feasible(solution_ref),
      is_complete: Native.solution_is_complete(solution_ref),
      stats: %{
        iterations: state.iteration,
        initial_cost: state.initial_cost,
        final_cost: state.best_cost,
        improvements: state.stats.improvements,
        restarts: state.stats.restarts
      }
    }
  end
end
