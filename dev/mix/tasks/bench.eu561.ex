defmodule Mix.Tasks.Bench.Eu561 do
  @shortdoc "Time warm-started solves of the synthetic EU 561 weeks per size and rule mode"

  @moduledoc """
  Runs `ExVrp.EU561Corpus.Benchmark` on `ExVrp.EU561Corpus` weeks, one row per size, rule mode
  and seed, and prints the setup, the first three iterations, steady-state ms per iteration,
  cost, clients planned and the repair gap.

      mix bench.eu561
      mix bench.eu561 --sizes full --iterations 40 --out eu561.json
      mix bench.eu561 --sizes medium --modes none,defaults --seeds 2
      mix bench.eu561 --sizes tiny,medium --seeds 1,2,3,4 --concurrency 4 --out eu561-head.json --ref head

  Milliseconds are wall-clock: on a busy machine compare ratios between modes, not values
  between runs, and keep `--concurrency` at 1 when they matter. Counts, costs and the gap
  repeat per seed whatever the concurrency, as no run stops on the clock.

  A mode the solver lacks what it needs for (`ExVrp.EU561Corpus.Fleet.supported?/1`) is
  skipped and listed under `"skipped"`, and a run that raises is recorded with its `"error"`,
  so the CI A/B, which runs this harness on the base solver too, compares what both refs have.

  Options:
    --sizes        Comma-separated sizes: tiny, medium, full (default: tiny,medium)
    --modes        Comma-separated rule modes: none, breaks, reduced_rests, defaults (default: all)
    --iterations   Steady-state ILS iterations after the first three (default: 40)
    --seeds        Comma-separated seeds, each for both the week and the solve (default: 1)
    --seed         One seed, as `--seeds` with a single value
    --concurrency  Runs at a time (default: 1)
    --out          Also write the rows as JSON to this path
    --ref          Label for this run in the JSON (default: current git branch)
  """
  use Mix.Task

  alias ExVrp.ABBenchmark.Checkout
  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Benchmark
  alias ExVrp.EU561Corpus.BenchmarkTable
  alias ExVrp.EU561Corpus.Fleet

  @requirements ["app.config"]

  @impl Mix.Task
  def run(args) do
    {parsed, _args, _invalid} =
      OptionParser.parse(args,
        switches: [
          sizes: :string,
          modes: :string,
          iterations: :integer,
          seeds: :string,
          seed: :integer,
          concurrency: :integer,
          out: :string,
          ref: :string
        ]
      )

    Application.ensure_all_started(:ex_vrp)
    Logger.configure(level: :warning)

    sizes = atoms(parsed[:sizes], [:tiny, :medium], EU561Corpus.sizes())
    modes = atoms(parsed[:modes], Fleet.rule_modes(), Fleet.rule_modes())
    {supported, unsupported} = Enum.split_with(modes, &Fleet.supported?/1)
    skipped = for size <- sizes, mode <- unsupported, do: skipped(size, mode)
    Enum.each(skipped, &Mix.shell().info("#{&1.size}/#{&1.mode}: skipped, #{&1.reason}"))

    runs = for size <- sizes, seed <- seeds(parsed[:seeds], parsed[:seed]), mode <- supported, do: {size, seed, mode}
    rows = measure_all(runs, parsed[:iterations] || 40, parsed[:concurrency] || 1)

    Mix.shell().info("\n" <> BenchmarkTable.render(Enum.reject(rows, &Map.has_key?(&1, :error))))
    write_json(parsed[:out], parsed[:ref], rows, skipped)
  end

  defp measure_all(runs, iterations, concurrency) do
    runs
    |> Task.async_stream(fn {size, seed, mode} -> measure(size, seed, mode, iterations) end,
      max_concurrency: concurrency,
      timeout: :infinity,
      ordered: false
    )
    |> Enum.map(fn {:ok, row} -> row end)
    |> Enum.sort_by(fn row -> Enum.find_index(runs, &(&1 == {row.size, row.seed, row.mode})) end)
  end

  defp measure(size, seed, mode, iterations) do
    week = EU561Corpus.week(size, seed)
    model = Fleet.with_rules(week.model, mode)
    label = "#{size}/#{mode}/s#{seed}"

    row =
      label
      |> Benchmark.run(model, week.warm_start, iterations, seed, EU561Corpus.penalty_params())
      |> Map.merge(%{size: size, mode: mode, seed: seed})

    Mix.shell().info(BenchmarkTable.row(row))
    row
  rescue
    exception in [ArgumentError, ErlangError, KeyError, MatchError, FunctionClauseError, CaseClauseError, RuntimeError] ->
      message = Exception.message(exception)
      Mix.shell().error("#{size}/#{mode}/s#{seed}: raised #{message}")
      %{label: "#{size}/#{mode}/s#{seed}", size: size, mode: mode, seed: seed, error: message}
  end

  defp skipped(size, mode), do: %{size: size, mode: mode, reason: "this solver lacks what #{mode} needs"}

  defp seeds(nil, nil), do: [1]
  defp seeds(nil, seed), do: [seed]
  defp seeds(list, _seed), do: list |> String.split(",", trim: true) |> Enum.map(&String.to_integer/1)

  defp atoms(nil, default, _allowed), do: default

  defp atoms(list, _default, allowed) do
    names = String.split(list, ",", trim: true)
    by_name = Map.new(allowed, &{Atom.to_string(&1), &1})

    Enum.map(
      names,
      &(Map.get(by_name, &1) || Mix.raise("unknown value #{&1}, expected one of #{Enum.join(allowed, ", ")}"))
    )
  end

  defp write_json(nil, _ref, _rows, _skipped), do: :ok

  defp write_json(path, ref, rows, skipped) do
    results = %{ref: ref || Checkout.branch(), commit: Checkout.commit(), rows: rows, skipped: skipped}
    File.write!(path, Jason.encode!(results, pretty: true))
    Mix.shell().info("Wrote #{path}")
  end
end
