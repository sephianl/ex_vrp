defmodule Mix.Tasks.Pgo.Train do
  @shortdoc "Solve the profile-guided optimisation's training instances"

  @moduledoc """
  Solves a training set with a `PGO=generate` NIF, so it records which branches and calls
  the search takes. `task nif:pgo` runs it between the generate and the use build.

  The training set covers every kind of model the speed corpus measures (time windows,
  capacity, multi-trip, prize collecting, shipments, production days with and without
  breaks, insertion, and EU 561 weeks in every rule mode) through instances the speed corpus
  does not measure: other corpus instances, and EU 561 weeks drawn from seed 2. Only
  `pc_R1_10_4` is in both, solved from another seed, as the corpus has no other
  prize-collecting instance. A profile fitted to the measured instances would flatter
  `mix bench.speed` without speeding up Zelo's days.
  """
  use Mix.Task

  alias ExVrp.ABBenchmark.Speed
  alias ExVrp.StoppingCriteria

  @requirements ["app.config"]

  @seed 7
  @eu561_week_seed 2

  @training [
    {"rc208", 600},
    {"x101", 300},
    {"pr01", 300},
    {"cvrp_X-n749-k98", 100},
    {"vrptw_R101", 600},
    {"mtr_C201R0.5", 400},
    {"pdp_lr1_2_1", 400},
    {"prod_clients_085", 600},
    {"prodbrk_clients_085", 300},
    {"prodship_clients_085", 600},
    {"ins_insertion_0830_free", 300},
    {"pc_R1_10_4", 300},
    {"eu561_tiny_none", 200},
    {"eu561_tiny_breaks", 200},
    {"eu561_tiny_defaults", 200},
    {"eu561_tiny_reduced_rests", 200},
    {"eu561_medium_none", 100},
    {"eu561_medium_breaks", 100},
    {"eu561_medium_defaults", 100},
    {"eu561_medium_reduced_rests", 100}
  ]

  @spec training() :: [{String.t(), pos_integer()}]
  def training, do: @training

  @impl Mix.Task
  def run(_args) do
    {:ok, _apps} = Application.ensure_all_started(:ex_vrp)
    Enum.each(@training, &train/1)
  end

  defp train({id, iterations}) do
    {model, options} = Speed.instance(id, @eu561_week_seed)

    {:ok, result} =
      ExVrp.solve(model, [stop: StoppingCriteria.max_iterations(iterations), seed: @seed, num_starts: 1] ++ options)

    Mix.shell().info("[pgo] #{id}: #{iterations} iterations, distance #{result.best.distance}")
  end
end
