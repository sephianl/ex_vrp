defmodule Mix.Tasks.Bench.Compare do
  @shortdoc "Compare baseline and candidate A/B results and exit non-zero on regression"

  @moduledoc """
  Compares a baseline results JSON against a candidate results JSON and prints the
  verdict, then the per-instance tables.

      mix bench.compare results-base.json results-head.json
      mix bench.compare results-base.json results-head.json \\
        --speed-base speed-base.json --speed-head speed-head.json \\
        --eu561-base eu561-base.json --eu561-head eu561-head.json --markdown report.md

  Options:
    --speed-base, --speed-head  `mix bench.speed` results of each ref; give both or neither
    --eu561-base, --eu561-head  `mix bench.eu561` results of each ref, each repeatable. A file
                                that does not exist counts as a run that wrote nothing: a
                                baseline's is noted, a candidate's fails as missing
    --markdown                  Also write the report as markdown, for a PR comment

  Exits with status 1 if a hard regression is detected.
  """
  use Mix.Task

  alias ExVrp.ABBenchmark.Comparator
  alias ExVrp.ABBenchmark.Report

  @requirements ["app.config"]

  @impl Mix.Task
  def run(args) do
    {parsed, positional, _} =
      OptionParser.parse(args,
        switches: [
          speed_base: :string,
          speed_head: :string,
          eu561_base: :keep,
          eu561_head: :keep,
          markdown: :string
        ]
      )

    eu561 = {existing(Keyword.get_values(parsed, :eu561_base)), existing(Keyword.get_values(parsed, :eu561_head))}
    compare(positional, parsed[:speed_base], parsed[:speed_head], eu561, parsed[:markdown])
  end

  defp compare([baseline_path, candidate_path], speed_base_path, speed_head_path, {eu561_base, eu561_head}, markdown_path)
       when is_nil(speed_base_path) == is_nil(speed_head_path) do
    {verdict, summary} =
      Comparator.compare(
        decoded(baseline_path),
        decoded(candidate_path),
        decoded(speed_base_path),
        decoded(speed_head_path),
        Enum.map(eu561_base, &decoded/1),
        Enum.map(eu561_head, &decoded/1)
      )

    IO.puts(Report.render(summary, :text))
    write_markdown(summary, markdown_path)
    exit_with(verdict)
  end

  defp compare(_positional, _speed_base_path, _speed_head_path, _eu561, _markdown_path) do
    Mix.shell().error(
      "Usage: mix bench.compare <baseline.json> <candidate.json> " <>
        "[--speed-base <speed-base.json> --speed-head <speed-head.json>] " <>
        "[--eu561-base <eu561-base.json>... --eu561-head <eu561-head.json>...] [--markdown <report.md>]"
    )

    exit({:shutdown, 2})
  end

  defp existing(paths) do
    {found, absent} = Enum.split_with(paths, &File.exists?/1)
    Enum.each(absent, &Mix.shell().info("#{&1} does not exist: its runs count as not run"))
    found
  end

  defp decoded(nil), do: nil
  defp decoded(path), do: path |> File.read!() |> Jason.decode!()

  defp write_markdown(_summary, nil), do: :ok
  defp write_markdown(summary, path), do: File.write!(path, Report.render(summary, :markdown))

  defp exit_with(:ok), do: :ok
  defp exit_with(:regression), do: exit({:shutdown, 1})
end
