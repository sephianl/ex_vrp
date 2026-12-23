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
end
