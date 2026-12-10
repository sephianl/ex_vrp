defmodule ExVrp.CostEvaluatorDifferentialTest do
  @moduledoc """
  Holds the NIF's penalised cost to `ExVrp.Reference.CostEvaluator`. A one-client route carries
  an excess load and a time warp of the test's choosing; the penalties it adds on top of the
  same route under zero weights must be the model's, for fractional weights too, and must grow
  with each violation.

  Each penalty is a double cast back to `int64_t`, so past `INT64_MAX` the cast wraps around
  and a hugely infeasible route scores as the cheapest there is. The last test pins that.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.Reference.CostEvaluator

  @moduletag :nif_required

  defp route(delivery, lateness) do
    {:ok, data} =
      Model.new()
      |> Model.add_depot([])
      |> Model.add_vehicle_type(num_available: 1, capacity: [0])
      |> Model.add_client(delivery: [delivery], tw_early: 0, tw_late: 0)
      |> Model.set_distance_matrices([[[0, 0], [0, 0]]])
      |> Model.set_duration_matrices([[[0, lateness], [lateness, 0]]])
      |> Model.to_problem_data()

    {:ok, solution} = Native.create_solution_from_routes(data, [[1]])
    solution
  end

  defp penalised(solution, load_weight, time_warp_weight) do
    {:ok, evaluator} =
      Native.create_cost_evaluator(load_penalties: [load_weight], tw_penalty: time_warp_weight, dist_penalty: 0.0)

    Native.solution_penalised_cost(solution, evaluator)
  end

  defp weight, do: one_of([float(min: 0.0, max: 100_000.0), map(integer(0..100_000), &(&1 * 1.0))])

  property "the NIF adds the model's penalties for excess load and time warp" do
    check all(
            delivery <- integer(0..1_000_000_000),
            lateness <- integer(0..1_000_000_000),
            load_weight <- weight(),
            time_warp_weight <- weight()
          ) do
      solution = route(delivery, lateness)
      [excess_load] = Native.solution_route_excess_load(solution, 0)
      time_warp = Native.solution_route_time_warp(solution, 0)

      assert penalised(solution, load_weight, time_warp_weight) - penalised(solution, 0.0, 0.0) ==
               CostEvaluator.excess_load_penalties([excess_load], [load_weight]) +
                 CostEvaluator.penalty(time_warp, time_warp_weight)
    end
  end

  property "more excess load never costs less" do
    check all(
            smaller <- integer(0..1_000_000_000),
            more <- integer(0..1_000_000_000),
            load_weight <- weight()
          ) do
      assert penalised(route(smaller, 0), load_weight, 0.0) <= penalised(route(smaller + more, 0), load_weight, 0.0)
    end
  end

  @tag :int64_overflow
  test "a load penalty past INT64_MAX wraps around to the cheapest cost there is" do
    excess = 100_000_000_000_000

    assert CostEvaluator.penalty(excess, 100_000.0) == 10_000_000_000_000_000_000
    assert penalised(route(excess, 0), 100_000.0, 0.0) < penalised(route(1_000, 0), 100_000.0, 0.0)
    assert penalised(route(excess, 0), 100_000.0, 0.0) < 0
  end
end
