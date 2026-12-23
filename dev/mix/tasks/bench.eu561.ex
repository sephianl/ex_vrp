defmodule Mix.Tasks.Bench.Eu561 do
  @shortdoc "Time warm-started solves of the synthetic EU 561 weeks per size and rule mode"

  @moduledoc """
  Runs `ExVrp.EU561Corpus.Benchmark` on `ExVrp.EU561Corpus` weeks, one row per size and rule
  mode, and prints the setup, the first three iterations, steady-state ms per iteration, cost,
  clients planned and the repair gap.

      mix bench.eu561
      mix bench.eu561 --sizes full --iterations 40 --out eu561.json
      mix bench.eu561 --sizes medium --modes none,defaults --seed 2

  Milliseconds are wall-clock: on a busy machine compare ratios between modes, not values
  between runs. Counts, costs and the gap repeat per seed.

  Options:
    --sizes       Comma-separated sizes: tiny, medium, full (default: tiny,medium)
    --modes       Comma-separated rule modes: none, breaks, reduced_rests, defaults (default: all)
    --iterations  Steady-state ILS iterations after the first three (default: 40)
    --seed        Seed for both the week and the solve (default: 1)
    --out         Also write the rows as JSON to this path
  """
  use Mix.Task

  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Benchmark
  alias ExVrp.EU561Corpus.BenchmarkTable
  alias ExVrp.EU561Corpus.Fleet

  @requirements ["app.config"]

  @impl Mix.Task
  def run(args) do
    {parsed, _args, _invalid} =
      OptionParser.parse(args,
        switches: [sizes: :string, modes: :string, iterations: :integer, seed: :integer, out: :string]
      )

    Application.ensure_all_started(:ex_vrp)
    Logger.configure(level: :warning)

    sizes = atoms(parsed[:sizes], [:tiny, :medium], EU561Corpus.sizes())
    modes = atoms(parsed[:modes], Fleet.rule_modes(), Fleet.rule_modes())
    iterations = parsed[:iterations] || 40
    seed = parsed[:seed] || 1

    rows =
      for size <- sizes, week = EU561Corpus.week(size, seed), mode <- modes do
        model = Fleet.with_rules(week.model, mode)
        row = Benchmark.run("#{size}/#{mode}", model, week.warm_start, iterations, seed, EU561Corpus.penalty_params())
        Mix.shell().info(BenchmarkTable.row(row))
        row
      end

    Mix.shell().info("\n" <> BenchmarkTable.render(rows))
    write_json(parsed[:out], rows)
  end

  defp atoms(nil, default, _allowed), do: default

  defp atoms(list, _default, allowed) do
    names = String.split(list, ",", trim: true)
    by_name = Map.new(allowed, &{Atom.to_string(&1), &1})

    Enum.map(
      names,
      &(Map.get(by_name, &1) || Mix.raise("unknown value #{&1}, expected one of #{Enum.join(Map.keys(by_name), ", ")}"))
    )
  end

  defp write_json(nil, _rows), do: :ok

  defp write_json(path, rows) do
    File.write!(path, Jason.encode!(rows, pretty: true))
    Mix.shell().info("Wrote #{path}")
  end
end
