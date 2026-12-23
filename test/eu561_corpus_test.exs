defmodule ExVrp.EU561CorpusTest do
  @moduledoc """
  The synthetic EU 561 weeks hold the shape they promise: one seed, one week; a depot far west
  of clustered stores up to about 11 hours out; deliveries 04:00 to 20:00 Monday to Thursday,
  small next to a truck; stores that recur on other days, now and then twice on one day; one
  vehicle type per truck; and a warm start that covers every delivery and breaks the rules.
  """
  use ExUnit.Case, async: true

  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Benchmark
  alias ExVrp.EU561Corpus.Fleet
  alias ExVrp.Matrix
  alias ExVrp.Model
  alias ExVrp.Native

  doctest EU561Corpus

  @hour 3_600

  setup_all do
    %{tiny: EU561Corpus.week(:tiny, 1), medium: EU561Corpus.week(:medium, 1)}
  end

  defp depot_leg_hours(%{model: %Model{duration_matrices: [durations]}}) do
    durations |> Matrix.to_lists() |> hd() |> tl() |> Enum.map(&(&1 / @hour))
  end

  defp share(list, predicate), do: Enum.count(list, predicate) / length(list)

  describe "one seed, one week" do
    test "the same seed draws the same week", %{tiny: tiny} do
      assert EU561Corpus.week(:tiny, 1) == tiny
    end

    test "another seed draws another", %{tiny: tiny} do
      refute EU561Corpus.week(:tiny, 2).model == tiny.model
    end
  end

  describe "shape" do
    test "each size has its client count and a truck per 36 clients", %{tiny: tiny, medium: medium} do
      assert {length(tiny.model.clients), length(tiny.model.vehicle_types)} == {50, 2}
      assert {length(medium.model.clients), length(medium.model.vehicle_types)} == {300, 8}
      assert Enum.all?(1..10, &(length(EU561Corpus.week(:medium, &1).model.clients) == 300))
    end

    test "every truck is a vehicle type of its own, under the EU 561 defaults", %{medium: %{model: model}} do
      assert Enum.all?(model.vehicle_types, &(&1.num_available == 1 and &1.duty_rule == Fleet.eu561_rule()))
      assert model.vehicle_types |> Enum.map(& &1.name) |> Enum.uniq() |> length() == length(model.vehicle_types)
    end

    test "every delivery is optional, with a prize", %{medium: %{model: model}} do
      assert Enum.all?(model.clients, &(not &1.required and &1.prize > 0))
    end

    test "deliveries are taken 04:00 to 20:00 on Monday to Thursday, Monday busiest", %{medium: %{model: model}} do
      days = Enum.map(model.clients, &EU561Corpus.day_of(&1.tw_early))

      assert Enum.all?(
               model.clients,
               &(&1.tw_late - &1.tw_early == 16 * @hour and rem(&1.tw_early, 24 * @hour) == 8 * @hour)
             )

      assert days |> Enum.uniq() |> Enum.sort() == [0, 1, 2, 3]
      assert Enum.count(days, &(&1 == 0)) > Enum.count(days, &(&1 == 3))
    end

    test "demands are small next to a truck's capacity", %{medium: %{model: model}} do
      [capacity] = hd(model.vehicle_types).capacity

      assert Enum.all?(model.clients, fn %{delivery: [demand]} -> demand <= capacity / 10 end)
    end

    test "stores lie up to about 12 hours out, a few needing a leg past 9 hours" do
      hours = Enum.flat_map(1..5, &depot_leg_hours(EU561Corpus.week(:medium, &1)))

      assert Enum.min(hours) > 0.1 and Enum.max(hours) < 13
      past_nine = share(hours, &(&1 >= 9))

      assert past_nine >= 0.03 and past_nine <= 0.30
      assert share(hours, &(&1 >= 4.5)) > 0.5
    end

    test "about half the deliveries share their store with another day's", %{medium: %{model: model}} do
      [durations] = model.duration_matrices
      rows = durations |> Matrix.to_lists() |> tl() |> Enum.map(&tl/1)

      twinned =
        rows
        |> Enum.with_index()
        |> Enum.count(fn {row, idx} -> row |> List.delete_at(idx) |> Enum.member?(0) end)

      assert twinned / length(rows) > 0.3 and twinned / length(rows) < 0.7
    end

    test "the warm start puts every delivery on exactly one truck", %{medium: %{model: model, warm_start: warm_start}} do
      assert warm_start |> List.flatten() |> Enum.sort() == Enum.to_list(1..length(model.clients))
      assert length(warm_start) <= length(model.vehicle_types)
    end
  end

  describe "warm start" do
    @describetag :nif_required

    test "is late once the duty rules' rests are in", %{medium: %{model: model, warm_start: warm_start}} do
      # The rests the rules take push most routes' later visits past their windows.
      {:ok, problem_data} = Model.to_problem_data(model)
      solution = Benchmark.warm_start_solution(problem_data, warm_start)
      routes = 0..(Native.solution_num_routes(solution) - 1)

      refute Native.solution_is_feasible(solution)

      assert Enum.count(routes, &(Native.solution_route_time_warp(solution, &1) > 0)) >
               length(Enum.to_list(routes)) / 2
    end
  end

  describe "long leg weeks" do
    test "put the lone client the given drive from the depot, with no client near it" do
      week = EU561Corpus.long_leg_week(9.5)
      [durations] = week.model.duration_matrices
      [depot_row | client_rows] = Matrix.to_lists(durations)
      lone = EU561Corpus.long_leg_client()

      assert_in_delta Enum.at(depot_row, lone) / @hour, 9.5, 0.01
      assert client_rows |> Enum.at(lone - 1) |> List.delete_at(lone) |> Enum.min() > 7 * @hour
    end
  end
end
