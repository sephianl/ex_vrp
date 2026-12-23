defmodule ExVrp.ABBenchmark.EU561ComparisonTest do
  use ExUnit.Case, async: true

  alias ExVrp.ABBenchmark.Comparator
  alias ExVrp.ABBenchmark.EU561Comparison
  alias ExVrp.ABBenchmark.Report

  defp run(size, mode, seed, fields \\ %{}) do
    gap = %{"pauses" => 4, "mispriced" => 2, "seconds_per_pause" => 3600.0, "net" => 0.0, "absolute" => 0.0}

    Map.merge(
      %{
        "size" => size,
        "mode" => mode,
        "seed" => seed,
        "label" => "#{size}/#{mode}/s#{seed}",
        "cost" => 1_000,
        "clients" => 50,
        "clients_planned" => 48,
        "feasible" => true,
        "setup_time_warp" => 7_200,
        "setup_clients_planned" => 50,
        "repair_gap" => %{"rests" => gap, "breaks" => gap}
      },
      fields
    )
  end

  defp results(rows, skipped \\ []), do: %{"ref" => "r", "commit" => "c", "rows" => rows, "skipped" => skipped}

  defp quality do
    seeds = %{"1" => %{"objective" => 1000, "feasible" => true, "time_ms" => 1, "iterations" => 1}}
    %{"ref" => "r", "commit" => "c", "instances" => %{"a" => %{"variant" => "cvrp", "bks" => nil, "seeds" => seeds}}}
  end

  test "identical runs pass with no change" do
    base = [results([run("tiny", "defaults", 1), run("tiny", "defaults", 2)])]
    analysis = EU561Comparison.analyze(base, base)

    assert [%{id: "eu561 tiny/defaults", seeds: 2}] = analysis.rows
    assert EU561Comparison.hard_fails(analysis) == []
    assert EU561Comparison.results(analysis.rows) == []
  end

  test "sums each count over the paired seeds and names every change exactly" do
    base = [results([run("tiny", "defaults", 1), run("tiny", "defaults", 2)])]

    cand = [
      results([run("tiny", "defaults", 1, %{"cost" => 1_100}), run("tiny", "defaults", 2, %{"clients_planned" => 49})])
    ]

    %{rows: [row]} = EU561Comparison.analyze(base, cand)

    assert row.baseline.cost == 2_000
    assert row.candidate.cost == 2_100
    assert [line] = EU561Comparison.results([row])
    assert line =~ "cost +5.0%"
    assert line =~ "planned 96 -> 97"
  end

  test "a cost rise past 1% and fewer clients planned warn but do not fail" do
    base = [results([run("medium", "breaks", 1)])]
    cand = [results([run("medium", "breaks", 1, %{"cost" => 1_020, "clients_planned" => 47})])]
    analysis = EU561Comparison.analyze(base, cand)

    assert EU561Comparison.hard_fails(analysis) == []
    assert [cost, planned] = EU561Comparison.warnings(analysis.rows)
    assert cost =~ "cost worsened +2.0%"
    assert planned =~ "plans fewer clients (48 -> 47)"
  end

  test "a mode that loses every feasible seed fails" do
    base = [results([run("tiny", "breaks", 1)])]
    cand = [results([run("tiny", "breaks", 1, %{"feasible" => false})])]

    assert [fail] = base |> EU561Comparison.analyze(cand) |> EU561Comparison.hard_fails()
    assert fail =~ "regressed to infeasible"
  end

  test "a run the candidate raised on or never wrote fails as missing" do
    base = [results([run("tiny", "none", 1), run("full", "none", 1)])]
    cand = [results([%{"size" => "tiny", "mode" => "none", "seed" => 1, "error" => "boom"}])]

    assert [full, tiny] = base |> EU561Comparison.analyze(cand) |> EU561Comparison.hard_fails()
    assert full =~ "eu561 full/none: ran on the baseline but not on the candidate"
    assert tiny =~ "it raised: boom"
  end

  test "a mode the baseline's solver lacks is noted, not compared" do
    skipped = [%{"size" => "tiny", "mode" => "reduced_rests", "reason" => "this solver lacks what reduced_rests needs"}]
    base = [results([run("tiny", "defaults", 1)], skipped)]
    cand = [results([run("tiny", "defaults", 1), run("tiny", "reduced_rests", 1)])]
    analysis = EU561Comparison.analyze(base, cand)

    assert [%{id: "eu561 tiny/defaults"}] = analysis.rows
    assert EU561Comparison.hard_fails(analysis) == []
    assert [note] = analysis.notes
    assert note =~ "eu561 tiny/reduced_rests: skipped on the baseline (this solver lacks"
  end

  test "a seed the baseline raised on is noted and left out" do
    base = [results([run("tiny", "none", 1), %{"size" => "tiny", "mode" => "none", "seed" => 2, "error" => "boom"}])]
    cand = [results([run("tiny", "none", 1), run("tiny", "none", 2)])]
    analysis = EU561Comparison.analyze(base, cand)

    assert [%{seeds: 1}] = analysis.rows
    assert [note] = analysis.notes
    assert note =~ "the baseline raised on seeds [2]"
  end

  test "rows of several result files combine, as the CI writes small and full weeks apart" do
    base = [results([run("tiny", "none", 1)]), results([run("full", "none", 1)])]
    assert [%{id: "eu561 full/none"}, %{id: "eu561 tiny/none"}] = EU561Comparison.analyze(base, base).rows
  end

  test "the report says the corpus was not measured when given no results" do
    {:ok, summary} = Comparator.compare(quality(), quality(), nil, nil)
    assert Report.render(summary, :text) =~ "EU 561 corpus not measured"
  end

  test "the report lists exact changes in the verdict and folds the table away" do
    base = [results([run("tiny", "defaults", 1)])]
    cand = [results([run("tiny", "defaults", 1, %{"cost" => 990})])]
    {:ok, summary} = Comparator.compare(quality(), quality(), nil, nil, base, cand)
    [verdict, tables] = summary |> Report.render(:markdown) |> String.split("<details>")

    assert verdict =~ "EU 561 corpus, exact changes"
    assert verdict =~ "eu561 tiny/defaults: cost -1.0%"
    assert tables =~ "Rest gap b->c"
  end

  test "a candidate crash on the corpus fails the combined verdict" do
    base = [results([run("tiny", "defaults", 1)])]
    assert {:regression, summary} = Comparator.compare(quality(), quality(), nil, nil, base, [])
    assert Report.render(summary, :text) =~ "FAIL: eu561 tiny/defaults: ran on the baseline but not on the candidate"
  end
end
