defmodule ExVrp.EU561RegressionTest do
  @moduledoc """
  Regressions found on a real long-haul week under EU 561/2006, pinned on the synthetic weeks of
  `ExVrp.EU561Corpus`. Each test names the issue it comes from.

  Some pin today's state rather than the goal: without a duty rule the break repair gap has a
  ceiling at about one and a half times what it measures now, and the setup's repair of a
  rule-breaking warm start only has to take a tenth of its time warp off. Under a duty rule the
  search places breaks and rests as it prices a route (VRP-22), so there is no gap. What waits on
  an open issue is in `ExVrp.EU561PendingTest`.
  """
  use ExUnit.Case, async: true

  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Benchmark
  alias ExVrp.EU561Corpus.Fleet
  alias ExVrp.EU561Corpus.RepairGap
  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.PenaltyManager

  @moduletag :nif_required

  @hour 3_600
  @break_gap_ceiling 1 * @hour
  @setup_time_warp_ceiling 0.9

  defp solve(model, warm_start, iterations, seed),
    do: Benchmark.solve(model, warm_start, iterations, seed, EU561Corpus.penalty_params())

  defp repair_gap(mode) do
    week = EU561Corpus.week(:medium, 2)
    %{best: best} = week.model |> Fleet.with_rules(mode) |> solve(week.warm_start, 50, 2)

    RepairGap.measure(
      best.solution_ref,
      best.problem_data,
      PenaltyManager.init_from(best.problem_data, EU561Corpus.penalty_params())
    )
  end

  defp planned?(%{best: best}, client), do: best.is_feasible and client in List.flatten(best.routes)

  defp with_extended_days(model) do
    rule = %{Fleet.eu561_rule() | extended_max_drive: 10 * @hour, max_extended_drives: 2}
    %{model | vehicle_types: Enum.map(model.vehicle_types, &%{&1 | duty_rule: rule})}
  end

  describe "search and repair agree on a pause's price (VRP-12, VRP-22, VRP-23)" do
    test "without rules there is nothing to price virtually" do
      gap = repair_gap(:none)

      assert {gap.rests.pauses, gap.breaks.pauses} == {0, 0}
    end

    test "under a duty rule every rest and break is priced where it falls" do
      gap = repair_gap(:defaults)

      assert gap.rests.pauses > 0 and gap.breaks.pauses > 0
      assert {gap.rests.mispriced, gap.breaks.mispriced} == {0, 0}
    end

    test "without a duty rule a break repair placed is priced by the search within today's gap" do
      gap = repair_gap(:breaks)

      assert gap.breaks.pauses > 0
      assert gap.breaks.seconds_per_pause <= @break_gap_ceiling
    end
  end

  describe "a client only a long leg reaches (VRP-21, ZELO-4811)" do
    test "a 9.5 hour leg plans without rules" do
      week = EU561Corpus.long_leg_week(9.5)

      assert week.model
             |> Fleet.with_rules(:none)
             |> solve(week.warm_start, 100, 1)
             |> planned?(EU561Corpus.long_leg_client())
    end

    test "an 11 hour leg plans without rules" do
      week = EU561Corpus.long_leg_week(11.0)

      assert week.model
             |> Fleet.with_rules(:none)
             |> solve(week.warm_start, 100, 1)
             |> planned?(EU561Corpus.long_leg_client())
    end

    test "a 9.5 hour leg warm-started out and back stays planned, with or without the 10 hour days" do
      week = EU561Corpus.long_leg_week(9.5)
      warm_start = week.warm_start ++ [[:break, :break, EU561Corpus.long_leg_client(), :rest, :break, :break]]

      # Without them, a rest part-way along the leg (VRP-22) makes the leg legal.
      assert week.model |> with_extended_days() |> solve(warm_start, 100, 1) |> planned?(EU561Corpus.long_leg_client())
      assert week.model |> solve(warm_start, 100, 1) |> planned?(EU561Corpus.long_leg_client())
    end

    test "an 11 hour leg plans with a rest along the way (VRP-22, ZELO-4811)" do
      week = EU561Corpus.long_leg_week(11.0)

      assert week.model |> solve(week.warm_start, 100, 1) |> planned?(EU561Corpus.long_leg_client())
    end

    test "the search inserts a client a 9.5 hour leg reaches, with the 10 hour days (VRP-22, VRP-21)" do
      week = EU561Corpus.long_leg_week(9.5)

      assert week.model
             |> with_extended_days()
             |> solve(week.warm_start, 100, 1)
             |> planned?(EU561Corpus.long_leg_client())
    end
  end

  describe "a warm start that breaks the rules (VRP-23)" do
    # Pending VRP-23: setup's descent prices at the penalty cap, where both the warm start and
    # what it descends to saturate (about 2^50), so it cannot see time warp grow. Since VRP-22
    # prices this week's rests where they fall, its descent lands on more time warp.
    @tag :pending_vrp23
    test "comes out of setup with its deliveries and less time warp, if not yet feasible" do
      week = EU561Corpus.week(:medium, 1)
      model = Fleet.with_rules(week.model, :defaults)
      {:ok, problem_data} = Model.to_problem_data(model)
      warm_start_time_warp = problem_data |> Benchmark.warm_start_solution(week.warm_start) |> Benchmark.time_warp()
      setup = solve(model, week.warm_start, 0, 1)

      assert setup.best.num_clients >= length(model.clients) / 2
      assert Benchmark.time_warp(setup.best.solution_ref) <= warm_start_time_warp * @setup_time_warp_ceiling
    end
  end

  describe "one local search call (VRP-11)" do
    test "stops near its budget, even on the warm start's first repair" do
      week = EU561Corpus.week(:medium, 1)
      {:ok, problem_data} = week.model |> Fleet.with_rules(:defaults) |> Model.to_problem_data()
      solution = Benchmark.warm_start_solution(problem_data, week.warm_start)

      {:ok, cost_evaluator} =
        problem_data |> PenaltyManager.init_from(EU561Corpus.penalty_params()) |> PenaltyManager.cost_evaluator()

      local_search = Native.create_local_search(problem_data, 1)

      {elapsed_ms, {:ok, _solution}} =
        :timer.tc(fn -> Native.local_search_run(local_search, solution, cost_evaluator, 20) end, :millisecond)

      assert elapsed_ms < 20 + 500
    end
  end

  describe "determinism" do
    test "one seed gives one plan under every rule mode" do
      week = EU561Corpus.week(:tiny, 3)

      for mode <- Fleet.rule_modes() do
        model = Fleet.with_rules(week.model, mode)
        first = solve(model, week.warm_start, 30, 3)
        second = solve(model, week.warm_start, 30, 3)

        assert {first.best.routes, first.stats.final_cost} == {second.best.routes, second.stats.final_cost}
      end
    end
  end
end
