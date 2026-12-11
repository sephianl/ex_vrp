defmodule ExVrp.Reference.CostEvaluator do
  @moduledoc """
  The penalised cost of `c_src/ex_vrp/CostEvaluator.h` in pure Elixir, term for term, so that
  Lynx can prove its laws in Lean and the NIF can be fuzzed against it.

  A solution's statistics are the map of the terms `penalisedCost` adds up. Each infeasibility
  penalty is its violation times a weight, truncated to an integer and saturated at
  `max_penalty/0`: the C++ multiplies an `int64_t` by a `double` and casts the product back,
  capped at `MAX_PENALTY`. Elixir does the same arithmetic on the same IEEE doubles, but its
  integers do not overflow, so the model agrees with the NIF only while the sum stays within
  `int64_t`, which the cap keeps it for up to 2^13 saturated terms.
  """

  @max_penalty Bitwise.bsl(1, 50)

  @same_vehicle_violation_penalty 500_000

  @type weights :: %{load: [number()], time_warp: number(), distance: number()}
  @type statistics :: %{
          distance_cost: integer(),
          duration_cost: integer(),
          penalty_cost: integer(),
          fixed_vehicle_cost: integer(),
          reload_cost: integer(),
          excess_load: [integer()],
          time_warp: integer(),
          excess_distance: integer(),
          uncollected_prizes: integer(),
          same_vehicle_violations: integer()
        }

  @doc "The most any one penalty term costs: `MAX_PENALTY` in `CostEvaluator.h`."
  @spec max_penalty() :: pos_integer()
  def max_penalty, do: @max_penalty

  @spec penalty(integer(), number()) :: integer()
  def penalty(0, _weight), do: 0
  def penalty(violation, weight), do: min(trunc(violation * weight), @max_penalty)

  @spec load_penalty(integer(), integer(), number()) :: integer()
  def load_penalty(load, capacity, weight), do: penalty(max(load - capacity, 0), weight)

  @spec distance_penalty(integer(), integer(), number()) :: integer()
  def distance_penalty(distance, max_distance, weight), do: penalty(max(distance - max_distance, 0), weight)

  @spec excess_load_penalties([integer()], [number()]) :: integer()
  def excess_load_penalties([excess | excesses], [weight | weights]),
    do: penalty(excess, weight) + excess_load_penalties(excesses, weights)

  def excess_load_penalties([], []), do: 0

  @spec penalised_cost(statistics(), weights()) :: integer()
  def penalised_cost(statistics, weights) do
    statistics.distance_cost + statistics.duration_cost + statistics.penalty_cost + statistics.fixed_vehicle_cost +
      statistics.reload_cost + excess_load_penalties(statistics.excess_load, weights.load) +
      penalty(statistics.time_warp, weights.time_warp) +
      distance_penalty(statistics.excess_distance, 0, weights.distance) +
      statistics.uncollected_prizes + statistics.same_vehicle_violations * @same_vehicle_violation_penalty
  end
end
