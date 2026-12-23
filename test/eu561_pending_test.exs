defmodule ExVrp.EU561PendingTest do
  @moduledoc """
  What the synthetic EU 561 weeks of `ExVrp.EU561Corpus` should plan once an open issue lands,
  failing today. Each test carries its issue's tag, excluded by default; the module carries no
  `:nif_required`, so `--include nif_required` does not pull it in. Run one with its tag:

      mix test test/eu561_pending_test.exs --include pending_vrp22

  When one passes, move it to `ExVrp.EU561RegressionTest`.
  """
  use ExUnit.Case, async: true

  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Benchmark
  alias ExVrp.EU561Corpus.Fleet

  @tag :pending_vrp22
  test "an 11 hour leg plans with a rest along the way (VRP-22, ZELO-4811)" do
    week = EU561Corpus.long_leg_week(11.0)
    %{best: best} = Benchmark.solve(week.model, week.warm_start, 100, 1, EU561Corpus.penalty_params())

    assert best.is_feasible and EU561Corpus.long_leg_client() in List.flatten(best.routes)
  end

  @tag :pending_vrp22
  test "the search inserts a client a 9.5 hour leg reaches, with the 10 hour days (VRP-22, VRP-21)" do
    week = EU561Corpus.long_leg_week(9.5)
    rule = %{Fleet.eu561_rule() | extended_max_drive: 10 * 3_600, max_extended_drives: 2}
    model = %{week.model | vehicle_types: Enum.map(week.model.vehicle_types, &%{&1 | duty_rule: rule})}
    %{best: best} = Benchmark.solve(model, week.warm_start, 100, 1, EU561Corpus.penalty_params())

    assert best.is_feasible and EU561Corpus.long_leg_client() in List.flatten(best.routes)
  end

  @tag :pending_vrp23
  test "setup repairs a rule-breaking warm start to a feasible one that keeps most deliveries (VRP-23)" do
    week = EU561Corpus.week(:medium, 1)
    model = Fleet.with_rules(week.model, :defaults)
    %{best: best} = Benchmark.solve(model, week.warm_start, 0, 1, EU561Corpus.penalty_params())

    assert best.is_feasible
    assert best.num_clients >= length(model.clients) / 2
  end
end
