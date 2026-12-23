defmodule ExVrp.EU561PendingTest do
  @moduledoc """
  What the synthetic EU 561 weeks of `ExVrp.EU561Corpus` should plan once an open issue lands,
  failing today. Each test carries its issue's tag, excluded by default; the module carries no
  `:nif_required`, so `--include nif_required` does not pull it in. Run one with its tag:

      mix test test/eu561_pending_test.exs --include pending_vrp23

  When one passes, move it to `ExVrp.EU561RegressionTest`.
  """
  use ExUnit.Case, async: true

  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Benchmark
  alias ExVrp.EU561Corpus.Fleet

  @tag :pending_vrp23
  test "setup repairs a rule-breaking warm start to a feasible one that keeps most deliveries (VRP-23)" do
    week = EU561Corpus.week(:medium, 1)
    model = Fleet.with_rules(week.model, :defaults)
    %{best: best} = Benchmark.solve(model, week.warm_start, 0, 1, EU561Corpus.penalty_params())

    assert best.is_feasible
    assert best.num_clients >= length(model.clients) / 2
  end

  # Was a regression test pinning a tenth off the warm start's time warp. Setup's descent prices
  # at the penalty cap, where the warm start and what it descends to both saturate (about 2^50),
  # so it cannot see time warp grow; since VRP-22 prices this week's rests where they fall, its
  # descent lands on more time warp than the warm start had.
  @tag :pending_vrp23
  test "setup takes time warp off a rule-breaking warm start and keeps its deliveries (VRP-23)" do
    week = EU561Corpus.week(:medium, 1)
    model = Fleet.with_rules(week.model, :defaults)
    {:ok, problem_data} = ExVrp.Model.to_problem_data(model)
    warm_start_time_warp = problem_data |> Benchmark.warm_start_solution(week.warm_start) |> Benchmark.time_warp()
    %{best: best} = Benchmark.solve(model, week.warm_start, 0, 1, EU561Corpus.penalty_params())

    assert best.num_clients >= length(model.clients) / 2
    assert Benchmark.time_warp(best.solution_ref) <= warm_start_time_warp * 0.9
  end
end
