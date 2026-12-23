defmodule ExVrp.EU561FullWeekTest do
  @moduledoc """
  The 2,500-client synthetic week of `ExVrp.EU561Corpus`, the size of the real week behind
  VRP-11 to VRP-23. Tagged `:eu561_full` and excluded by default, as one solve takes minutes;
  `mix bench.eu561 --sizes full` measures the same week. It carries no `:nif_required`, so
  `--include nif_required` does not pull it in.

      mix test test/eu561_full_week_test.exs --include eu561_full
  """
  use ExUnit.Case, async: true

  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Benchmark
  alias ExVrp.EU561Corpus.Fleet
  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.PenaltyManager

  @moduletag :eu561_full
  @moduletag timeout: 1_800_000

  setup_all do
    week = EU561Corpus.week(:full, 1)
    %{week: week, model: Fleet.with_rules(week.model, :defaults)}
  end

  test "setup keeps the rule-breaking warm start's deliveries and takes time warp off (VRP-23)", %{
    week: week,
    model: model
  } do
    {:ok, problem_data} = Model.to_problem_data(model)
    warm_start_time_warp = problem_data |> Benchmark.warm_start_solution(week.warm_start) |> Benchmark.time_warp()
    %{best: best} = Benchmark.solve(model, week.warm_start, 0, 1, EU561Corpus.penalty_params())

    assert best.num_clients >= length(model.clients) / 2
    assert Benchmark.time_warp(best.solution_ref) < warm_start_time_warp
  end

  test "one local search call stops near its budget (VRP-11)", %{week: week, model: model} do
    {:ok, problem_data} = Model.to_problem_data(model)
    solution = Benchmark.warm_start_solution(problem_data, week.warm_start)

    {:ok, cost_evaluator} =
      problem_data |> PenaltyManager.init_from(EU561Corpus.penalty_params()) |> PenaltyManager.cost_evaluator()

    local_search = Native.create_local_search(problem_data, 1)

    {elapsed_ms, {:ok, _solution}} =
      :timer.tc(fn -> Native.local_search_run(local_search, solution, cost_evaluator, 100) end, :millisecond)

    assert elapsed_ms < 100 + 2_000
  end
end
