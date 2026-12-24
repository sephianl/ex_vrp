defmodule ExVrp.PenaltyManager do
  @moduledoc """
  Manages and dynamically adjusts penalty weights for constraint violations.

  This is a direct port of PyVRP's PenaltyManager. It tracks the feasibility
  of registered solutions and adjusts penalties to target a specific feasibility
  rate (default 65%). This balances exploration between feasible and infeasible
  solution space.
  """

  alias ExVrp.Native

  @max_penalty_cost Bitwise.bsl(1, 50)

  defmodule Params do
    @moduledoc """
    How the penalties on infeasibility adapt during a solve; pass one as
    `ExVrp.solve/2`'s `:penalty_params`.

    The search may pass through infeasible solutions, paying a penalty per unit
    of excess load, time warp and excess distance. Each of those has its own
    penalty, which the manager steers towards a share of feasible solutions:

    - `solutions_between_updates` - How many registered solutions each update
      looks back over (default: `100`)
    - `target_feasible` - The share of those that should be feasible in that
      dimension (default: `0.65`)
    - `feas_tolerance` - How far the share may stray from the target before the
      penalty moves (default: `0.05`)
    - `penalty_increase` - Factor applied when too few were feasible
      (default: `1.5`)
    - `penalty_decrease` - Factor applied when too many were (default: `0.95`)
    - `min_penalty`, `max_penalty` - The range every penalty is clamped to
      (defaults: `0.1` and `100_000.0`)
    """
    defstruct solutions_between_updates: 100,
              penalty_increase: 1.5,
              penalty_decrease: 0.95,
              target_feasible: 0.65,
              feas_tolerance: 0.05,
              min_penalty: 0.1,
              max_penalty: 100_000.0

    @type t :: %__MODULE__{
            solutions_between_updates: pos_integer(),
            penalty_increase: float(),
            penalty_decrease: float(),
            target_feasible: float(),
            feas_tolerance: float(),
            min_penalty: float(),
            max_penalty: float()
          }
  end

  @type t :: %__MODULE__{
          load_penalties: [float()],
          tw_penalty: float(),
          dist_penalty: float(),
          params: Params.t(),
          load_feas: [[boolean()]],
          tw_feas: [boolean()],
          dist_feas: [boolean()]
        }

  defstruct [
    :load_penalties,
    :tw_penalty,
    :dist_penalty,
    :params,
    load_feas: [],
    tw_feas: [],
    dist_feas: []
  ]

  @doc """
  Creates a new PenaltyManager with explicit initial penalties.
  """
  @spec new([float()], float(), float(), Params.t()) :: t()
  def new(load_penalties, tw_penalty, dist_penalty, params \\ %Params{}) do
    %__MODULE__{
      load_penalties: clip_penalties(load_penalties, params),
      tw_penalty: clip_penalty(tw_penalty, params),
      dist_penalty: clip_penalty(dist_penalty, params),
      params: params,
      load_feas: Enum.map(load_penalties, fn _penalty -> [] end),
      tw_feas: [],
      dist_feas: []
    }
  end

  @doc """
  Creates a PenaltyManager with initial penalties computed from problem data.

  This mirrors PyVRP's `PenaltyManager.init_from()` - it computes reasonable
  initial penalty values based on the problem's cost structure.
  """
  @spec init_from(reference(), Params.t()) :: t()
  def init_from(problem_data, params \\ %Params{}) do
    num_dims = Native.problem_data_num_load_dims(problem_data)
    {avg_cost, avg_distance, avg_duration} = Native.problem_data_mean_edge_measures(problem_data)

    # For load penalty, use max_penalty since we don't have easy access to
    # pickup/delivery data here. The penalty manager will adapt during search.
    init_load = List.duplicate(params.max_penalty, num_dims)
    init_tw = avg_cost / max(avg_duration, 1.0)
    init_dist = avg_cost / max(avg_distance, 1.0)

    # For prize-collecting problems, ensure tw_penalty is high enough relative
    # to prizes. Otherwise the solver may prefer keeping clients with time warp
    # violations over removing them.
    # We want: tw_penalty * typical_time_warp > avg_prize
    # Assuming typical time warp is ~1 hour (3600s), we need:
    # tw_penalty > avg_prize / 3600
    clients = Native.problem_data_clients_nif(problem_data)
    prizes = Enum.map(clients, fn {_tw_early, _tw_late, _svc, prize, _is_break} -> prize end)
    max_prize = if Enum.empty?(prizes), do: 0, else: Enum.max(prizes)

    init_tw =
      if max_prize > 0 do
        prize_based_tw = max_prize / 3600.0
        max(init_tw, prize_based_tw)
      else
        init_tw
      end

    new(init_load, init_tw, init_dist, params)
  end

  @doc """
  Returns the current penalties as a tuple.
  """
  @spec penalties(t()) :: {[float()], float(), float()}
  def penalties(%__MODULE__{} = pm) do
    {pm.load_penalties, pm.tw_penalty, pm.dist_penalty}
  end

  @doc """
  Creates a CostEvaluator using the current penalty values.
  """
  @spec cost_evaluator(t()) :: {:ok, reference()} | {:error, term()}
  def cost_evaluator(%__MODULE__{} = pm) do
    Native.create_cost_evaluator(
      load_penalties: pm.load_penalties,
      tw_penalty: pm.tw_penalty,
      dist_penalty: pm.dist_penalty
    )
  end

  @doc """
  Creates a CostEvaluator using maximum penalty values.
  Used for final solution evaluation.
  """
  @spec max_cost_evaluator(t()) :: {:ok, reference()} | {:error, term()}
  def max_cost_evaluator(%__MODULE__{params: params} = pm) do
    Native.create_cost_evaluator(
      load_penalties: Enum.map(pm.load_penalties, fn _penalty -> params.max_penalty end),
      tw_penalty: params.max_penalty,
      dist_penalty: params.max_penalty
    )
  end

  @doc """
  Whether `violation` units of time warp, excess load or excess distance cost `MAX_PENALTY` or
  more under `max_cost_evaluator/1`.

  The C++ saturates each penalty term at `MAX_PENALTY` (2^50), so that a hugely infeasible
  solution cannot overflow its cost. Past that point a term stops growing: at a maximum penalty
  of 3.3e11 a route an hour late already costs as much as one a week late, so a search under the
  max cost evaluator no longer sees that route's lateness.
  """
  @spec saturates_max_penalty?(t(), non_neg_integer()) :: boolean()
  def saturates_max_penalty?(%__MODULE__{params: params}, violation),
    do: violation * params.max_penalty >= @max_penalty_cost

  @doc """
  Registers a solution and updates penalties if needed.

  Tracks the feasibility of the solution across load, time window, and distance
  dimensions. After `solutions_between_updates` registrations, penalties are
  adjusted to target the configured feasibility rate.
  """
  @spec register(t(), reference()) :: t()
  def register(%__MODULE__{} = pm, solution_ref) do
    # Get feasibility info from solution
    is_feasible = Native.solution_is_feasible(solution_ref)

    # For now, treat all dimensions the same based on overall feasibility
    # A more accurate implementation would check each dimension separately
    pm
    |> register_load_feasibility(is_feasible)
    |> register_tw_feasibility(is_feasible)
    |> register_dist_feasibility(is_feasible)
    |> maybe_update_penalties()
  end

  # Private functions

  defp register_load_feasibility(%__MODULE__{load_feas: load_feas} = pm, is_feasible) do
    # Add feasibility to each dimension's list
    new_load_feas = Enum.map(load_feas, fn dim_feas -> [is_feasible | dim_feas] end)
    %{pm | load_feas: new_load_feas}
  end

  defp register_tw_feasibility(%__MODULE__{tw_feas: tw_feas} = pm, is_feasible) do
    %{pm | tw_feas: [is_feasible | tw_feas]}
  end

  defp register_dist_feasibility(%__MODULE__{dist_feas: dist_feas} = pm, is_feasible) do
    %{pm | dist_feas: [is_feasible | dist_feas]}
  end

  defp maybe_update_penalties(%__MODULE__{params: params, tw_feas: tw_feas} = pm) do
    if length(tw_feas) >= params.solutions_between_updates do
      update_penalties(pm)
    else
      pm
    end
  end

  defp update_penalties(%__MODULE__{params: params} = pm) do
    # Update load penalties for each dimension
    new_load_penalties =
      pm.load_penalties
      |> Enum.zip(pm.load_feas)
      |> Enum.map(fn {penalty, feas_list} ->
        updated_penalty(penalty, feas_list, params)
      end)

    # Update time window penalty
    new_tw_penalty = updated_penalty(pm.tw_penalty, pm.tw_feas, params)

    # Update distance penalty
    new_dist_penalty = updated_penalty(pm.dist_penalty, pm.dist_feas, params)

    # Reset feasibility tracking
    %{
      pm
      | load_penalties: new_load_penalties,
        tw_penalty: new_tw_penalty,
        dist_penalty: new_dist_penalty,
        load_feas: Enum.map(pm.load_feas, fn _feas -> [] end),
        tw_feas: [],
        dist_feas: []
    }
  end

  # How many increase steps one update takes when not a single registered
  # solution was feasible. One step a window is slow to climb out of a penalty
  # far too low, and a window without a feasible solution says it is: a
  # prize-collecting search that started at a too-low time-warp penalty sat at
  # zero feasible solutions for over a thousand iterations before one step a
  # window caught up.
  @steps_when_none_feasible 4

  @doc """
  The penalty one update moves `current_penalty` to, from the feasibility of the
  solutions registered since the last update (`feas_list`, newest first).

  Unchanged when nothing was registered. Otherwise the penalty is multiplied by
  `:penalty_increase` when the feasible share is below `:target_feasible` less
  `:feas_tolerance` (by its fourth power when none was feasible), by
  `:penalty_decrease` when the share is above the target plus the tolerance, left
  alone in between, and clipped to `:min_penalty` and `:max_penalty`.
  """
  @spec updated_penalty(number(), [boolean()], Params.t()) :: number()
  def updated_penalty(current_penalty, feas_list, params) do
    if Enum.empty?(feas_list) do
      current_penalty
    else
      feas_count = Enum.count(feas_list, & &1)
      feas_rate = feas_count / length(feas_list)

      new_penalty =
        cond do
          feas_count == 0 and params.target_feasible > params.feas_tolerance ->
            # None feasible - catch up several steps at once
            current_penalty * :math.pow(params.penalty_increase, @steps_when_none_feasible)

          feas_rate < params.target_feasible - params.feas_tolerance ->
            # Too few feasible - increase penalty
            current_penalty * params.penalty_increase

          feas_rate > params.target_feasible + params.feas_tolerance ->
            # Too many feasible - decrease penalty
            current_penalty * params.penalty_decrease

          true ->
            # Within tolerance - no change
            current_penalty
        end

      clip_penalty(new_penalty, params)
    end
  end

  defp clip_penalties(penalties, params) do
    Enum.map(penalties, &clip_penalty(&1, params))
  end

  defp clip_penalty(penalty, params) do
    penalty
    |> max(params.min_penalty)
    |> min(params.max_penalty)
  end
end
