defmodule ExVrp.EU561Corpus.BenchmarkTable do
  @moduledoc "Prints `ExVrp.EU561Corpus.Benchmark` measurements as a plain text table."

  alias ExVrp.EU561Corpus.Benchmark

  @columns [
    {"run", 22},
    {"setup ms", 9},
    {"setup tw h", 10},
    {"setup kept", 10},
    {"first3 ms", 9},
    {"ms/it", 8},
    {"planned", 11},
    {"feasible", 8},
    {"routes", 6},
    {"cost", 16},
    {"rest gap", 18},
    {"break gap", 18},
    {"descent evals", 13}
  ]

  @spec render([Benchmark.measurement()]) :: String.t()
  def render(rows), do: Enum.map_join([header() | Enum.map(rows, &row/1)], "\n", & &1)

  @spec header() :: String.t()
  def header, do: @columns |> Enum.map(fn {name, _width} -> name end) |> line()

  @doc "One measurement as a line: the rest and break gaps as mispriced/pauses and mean hours per pause."
  @spec row(Benchmark.measurement()) :: String.t()
  def row(measurement) do
    line([
      measurement.label,
      measurement.setup_ms,
      hours(measurement.setup_time_warp),
      measurement.setup_clients_planned,
      measurement.first_iterations_ms,
      Float.round(measurement.steady_ms_per_iteration, 1),
      "#{measurement.clients_planned}/#{measurement.clients}",
      measurement.feasible,
      measurement.routes,
      measurement.cost,
      pause_gap(measurement.repair_gap.rests),
      pause_gap(measurement.repair_gap.breaks),
      measurement.descent_evaluations
    ])
  end

  defp line(cells) do
    cells
    |> Enum.zip(@columns)
    |> Enum.map_join(" ", fn {cell, {_name, width}} -> String.pad_trailing(to_string(cell), width) end)
  end

  defp pause_gap(%{pauses: pauses, mispriced: mispriced, seconds_per_pause: seconds}),
    do: "#{mispriced}/#{pauses} #{hours(seconds)}h"

  defp hours(seconds), do: Float.round(seconds / 3600, 2)
end
