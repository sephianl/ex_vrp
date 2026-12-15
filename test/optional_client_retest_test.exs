defmodule ExVrp.OptionalClientRetestTest do
  @moduledoc """
  An unplanned client is tested for insertion again whenever the solution has changed since its
  last test, not only once per search.

  The one vehicle starts on `[3, 1, 2]`, a detour that runs 1000 past its shift. Inserting the
  optional client 4 there adds its service to that overrun, which costs far more than its prize.
  Relocating client 3 behind client 2 frees the shift, and then client 4 fits with time to
  spare. Whether the search reaches client 4 before or after that relocate depends on the seed,
  so every seed must end with client 4 planned.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Model
  alias ExVrp.Native

  @moduletag :nif_required

  @optional 4
  @detour [3, 1, 2]

  defp problem_data do
    {:ok, problem_data} =
      Model.new()
      |> Model.add_depot([])
      |> Model.add_client([])
      |> Model.add_client([])
      |> Model.add_client([])
      |> Model.add_client(required: false, prize: 10_000, service_duration: 500)
      |> Model.add_vehicle_type(num_available: 1, capacity: [0], shift_duration: 7000)
      |> Model.set_euclidean_matrices([{0, 0}, {1000, 0}, {2000, 0}, {3000, 0}, {1500, 100}])
      |> Model.to_problem_data()

    problem_data
  end

  defp search_from_detour(problem_data, cost_evaluator, seed) do
    {:ok, detour} = Native.create_solution_from_routes(problem_data, [@detour])
    {:ok, searched} = Native.local_search_search_only(detour, problem_data, cost_evaluator, seed: seed)
    Native.solution_routes(searched)
  end

  test "an optional client is inserted once another move frees the room it needs" do
    problem_data = problem_data()

    {:ok, cost_evaluator} =
      Native.create_cost_evaluator(load_penalties: [100.0], tw_penalty: 100.0, dist_penalty: 100.0)

    seeds_leaving_it_out =
      Enum.reject(1..30, fn seed ->
        problem_data
        |> search_from_detour(cost_evaluator, seed)
        |> List.flatten()
        |> Enum.member?(@optional)
      end)

    assert seeds_leaving_it_out == []
  end
end
