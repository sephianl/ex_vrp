defmodule ExVrp.NeighbourhoodTest do
  @moduledoc """
  Tests for compute_neighbours, ported from PyVRP's test_neighbourhood.py.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Model
  alias ExVrp.Neighbourhood
  alias ExVrp.NeighbourhoodParams

  @moduletag :nif_required

  # ---------------------------------------------------------------------------
  # NeighbourhoodParams Tests
  # ---------------------------------------------------------------------------

  describe "NeighbourhoodParams" do
    test "raises for empty neighbourhoods (num_neighbours <= 0)" do
      assert_raise ArgumentError, ~r/num_neighbours <= 0/, fn ->
        NeighbourhoodParams.new(num_neighbours: 0)
      end

      assert_raise ArgumentError, ~r/num_neighbours <= 0/, fn ->
        NeighbourhoodParams.new(num_neighbours: -1)
      end
    end

    test "does not raise for valid arguments" do
      # Non-empty neighbourhood structure
      assert %NeighbourhoodParams{} =
               NeighbourhoodParams.new(
                 weight_wait_time: 20.0,
                 weight_time_warp: 20.0,
                 num_neighbours: 1,
                 symmetric_proximity: true,
                 symmetric_neighbours: false
               )

      # No weights for wait time or time warp should be OK
      assert %NeighbourhoodParams{} =
               NeighbourhoodParams.new(
                 weight_wait_time: 0.0,
                 weight_time_warp: 0.0,
                 num_neighbours: 1
               )
    end

    test "has correct defaults" do
      params = NeighbourhoodParams.new()
      assert params.weight_wait_time == 0.2
      assert params.weight_time_warp == 1.0
      assert params.num_neighbours == 50
      assert params.symmetric_proximity == true
      assert params.symmetric_neighbours == false
    end
  end

  # ---------------------------------------------------------------------------
  # compute_neighbours Tests
  # ---------------------------------------------------------------------------

  describe "compute_neighbours" do
    test "returns correct structure" do
      {:ok, problem_data} = create_small_problem()
      params = NeighbourhoodParams.new(num_neighbours: 2)

      neighbours = Neighbourhood.compute_neighbours(problem_data, params)

      # Should have one list per location
      # 1 depot + 4 clients
      assert length(neighbours) == 5

      # First entry (depot) should be empty
      assert Enum.at(neighbours, 0) == []

      # Client entries should have neighbours
      for i <- 1..4 do
        nbrs = Enum.at(neighbours, i)
        assert is_list(nbrs)
        # Each client should have at most num_neighbours neighbours
        assert length(nbrs) <= 2
        # Neighbours should be client indices (not depots)
        assert Enum.all?(nbrs, fn j -> j >= 1 end)
        # Should not include self
        refute i in nbrs
      end
    end

    test "neighbours are sorted by proximity" do
      {:ok, problem_data} = create_line_problem()
      # With zero wait/time_warp weights, proximity = distance
      params =
        NeighbourhoodParams.new(
          weight_wait_time: 0.0,
          weight_time_warp: 0.0,
          num_neighbours: 10
        )

      neighbours = Neighbourhood.compute_neighbours(problem_data, params)

      # For client at x=10 (index 1), closest should be client at x=20 (index 2)
      # Then x=30 (index 3), x=40 (index 4)
      assert Enum.at(neighbours, 1) == [2, 3, 4]

      # For client at x=40 (index 4), closest should be x=30 (index 3)
      # Then x=20 (index 2), x=10 (index 1)
      assert Enum.at(neighbours, 4) == [3, 2, 1]
    end

    test "symmetric neighbours" do
      {:ok, problem_data} = create_small_problem()

      # Without symmetric neighbours
      params_asym =
        NeighbourhoodParams.new(
          num_neighbours: 1,
          symmetric_neighbours: false
        )

      asym_neighbours = Neighbourhood.compute_neighbours(problem_data, params_asym)

      # With symmetric neighbours: if (i, j) is in, then so is (j, i)
      params_sym =
        NeighbourhoodParams.new(
          num_neighbours: 1,
          symmetric_neighbours: true
        )

      sym_neighbours = Neighbourhood.compute_neighbours(problem_data, params_sym)

      # Check symmetry
      for {nbrs, i} <- Enum.with_index(sym_neighbours) do
        for j <- nbrs do
          assert i in Enum.at(sym_neighbours, j),
                 "Expected #{i} in neighbours of #{j} for symmetry"
        end
      end

      # Symmetric should have >= neighbours than asymmetric
      for i <- 1..4 do
        assert length(Enum.at(sym_neighbours, i)) >= length(Enum.at(asym_neighbours, i))
      end
    end

    test "more neighbours than instance size" do
      {:ok, problem_data} = create_small_problem()
      num_clients = 4

      # Request more neighbours than exist
      params = NeighbourhoodParams.new(num_neighbours: 100)
      neighbours = Neighbourhood.compute_neighbours(problem_data, params)

      # Each client should have all other clients as neighbours
      for i <- 1..4 do
        nbrs = Enum.at(neighbours, i)
        assert length(nbrs) == num_clients - 1
      end
    end

    test "a far client's high prize does not make it anyone's neighbour" do
      {:ok, problem_data} = create_far_prize_problem()
      far = 71

      first_client_neighbours = fn neighbours -> Enum.at(neighbours, 1) end

      elixir = Neighbourhood.compute_neighbours(problem_data, %NeighbourhoodParams{})
      solver = ExVrp.Native.build_neighbours_nif(problem_data)

      assert first_client_neighbours.(elixir) == Enum.to_list(2..51)
      assert Enum.sort(first_client_neighbours.(solver)) == Enum.to_list(2..51)
      refute Enum.any?(elixir, &(far in &1))
      refute Enum.any?(solver, &(far in &1))
    end

    test "mutually exclusive clients rank each other last, in both implementations" do
      {:ok, problem_data} = create_line_problem_with_exclusive_pair()
      params = NeighbourhoodParams.new(num_neighbours: 4)

      elixir = Neighbourhood.compute_neighbours(problem_data, params)
      solver = ExVrp.Native.build_neighbours_nif(problem_data)

      assert Enum.at(elixir, 2) == [1, 4, 5, 3]
      assert Enum.take(Enum.at(elixir, 3), -1) == [2]
      assert Enum.take(Enum.at(solver, 2), -1) == [3]
      assert Enum.take(Enum.at(solver, 3), -1) == [2]
    end

    test "multiple routing profiles" do
      {:ok, problem_data} = create_multi_profile_problem()

      params =
        NeighbourhoodParams.new(
          weight_wait_time: 0.0,
          weight_time_warp: 0.0,
          num_neighbours: 2
        )

      # Should use the profile with lower costs for each vehicle type
      neighbours = Neighbourhood.compute_neighbours(problem_data, params)

      # Basic check: should return valid structure
      # 1 depot + 3 clients
      assert length(neighbours) == 4
      assert Enum.at(neighbours, 0) == []
    end
  end

  # ---------------------------------------------------------------------------
  # Test Fixtures
  # ---------------------------------------------------------------------------

  describe "the solver's neighbourhood on a large model" do
    test "equals the Elixir neighbourhood across blocks of clients, ties and breaks" do
      {:ok, problem_data} = create_grid_problem()

      elixir = Neighbourhood.compute_neighbours(problem_data, %NeighbourhoodParams{})

      assert ExVrp.Native.build_neighbours_nif(problem_data) == elixir
    end
  end

  describe "compute_neighbours with breaks" do
    test "break clients neither have nor are neighbours, and take no client's place" do
      {:ok, problem_data} = create_small_problem_with_breaks()
      num_locations = ExVrp.Native.problem_data_num_locations(problem_data)
      breaks = 5..(num_locations - 1)

      neighbours = Neighbourhood.compute_neighbours(problem_data, NeighbourhoodParams.new(num_neighbours: 100))

      refute Enum.empty?(breaks)
      assert Enum.all?(breaks, &(Enum.at(neighbours, &1) == []))

      for client <- 1..4 do
        assert neighbours |> Enum.at(client) |> Enum.sort() == Enum.to_list(1..4) -- [client]
      end
    end
  end

  defp create_small_problem_with_breaks do
    Model.new()
    |> Model.add_depot([])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_vehicle_type(num_available: 1, capacity: [100], max_drive_between_breaks: 20, break_duration: 5)
    |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {10, 10}, {0, 10}, {5, 5}])
    |> Model.to_problem_data()
  end

  # 600 clients on a 30 x 20 grid, more than two of the solver's 256-client blocks, so most
  # pairs sit in different blocks and grid distances tie everywhere. The vehicle's break
  # limits add break clients.
  defp create_grid_problem do
    coordinates = for y <- 0..19, x <- 0..29, do: {x * 3, y * 3}

    coordinates
    |> Enum.reduce(Model.add_depot(Model.new(), []), fn _coordinate, model ->
      Model.add_client(model, delivery: [1])
    end)
    |> Model.add_vehicle_type(num_available: 1, capacity: [100], max_drive_between_breaks: 20, break_duration: 5)
    |> Model.set_euclidean_matrices([{45, 30} | coordinates])
    |> Model.to_problem_data()
  end

  defp create_small_problem do
    # 4 clients in a square pattern
    Model.new()
    |> Model.add_depot([])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_vehicle_type(num_available: 1, capacity: [100])
    |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {10, 10}, {0, 10}, {5, 5}])
    |> Model.to_problem_data()
  end

  defp create_line_problem do
    # 4 clients in a line at x = 10, 20, 30, 40
    Model.new()
    |> Model.add_depot([])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_client(delivery: [10])
    |> Model.add_vehicle_type(num_available: 1, capacity: [100])
    |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}, {30, 0}, {40, 0}])
    |> Model.to_problem_data()
  end

  defp create_line_problem_with_exclusive_pair do
    # 5 clients on a line at x = 1..5; the ones at locations 2 and 3 are alternatives
    {model, group} = Model.add_client_group(Model.add_depot(Model.new(), []), required: false)

    model
    |> Model.add_client(delivery: [1])
    |> Model.add_client(delivery: [1], group: group, required: false, prize: 10)
    |> Model.add_client(delivery: [1], group: group, required: false, prize: 10)
    |> Model.add_client(delivery: [1])
    |> Model.add_client(delivery: [1])
    |> Model.add_vehicle_type(num_available: 1, capacity: [100])
    |> Model.set_euclidean_matrices(Enum.map(0..5, &{&1, 0}))
    |> Model.to_problem_data()
  end

  defp create_far_prize_problem do
    # 70 clients one apart on a line and one far away with a prize far above any edge cost:
    # more clients than the 50 neighbours the solver keeps, so its lists have to choose.
    near =
      Enum.reduce(1..70, Model.add_depot(Model.new(), []), fn _client, model ->
        Model.add_client(model, delivery: [1], prize: 1)
      end)

    near
    |> Model.add_client(delivery: [1], prize: 1_000_000_000)
    |> Model.add_vehicle_type(num_available: 1, capacity: [100])
    |> Model.set_euclidean_matrices([{0, 0} | Enum.map(1..70, &{&1, 0})] ++ [{100_000, 0}])
    |> Model.to_problem_data()
  end

  defp create_multi_profile_problem do
    # 3 clients with 2 profiles
    model =
      Model.new()
      |> Model.add_depot([])
      |> Model.add_client(delivery: [10])
      |> Model.add_client(delivery: [10])
      |> Model.add_client(delivery: [10])
      |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}, {30, 0}])

    # Add vehicle type with profile 0
    model =
      Model.add_vehicle_type(model,
        num_available: 1,
        capacity: [100],
        profile: 0,
        unit_distance_cost: 1,
        unit_duration_cost: 0
      )

    Model.to_problem_data(model)
  end
end
