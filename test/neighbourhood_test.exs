defmodule ExVrp.NeighbourhoodTest do
  @moduledoc """
  The solver's granular neighbourhood (`ExVrp.Native.build_neighbours_nif/1`), after PyVRP's
  test_neighbourhood.py. `ExVrp.NeighbourhoodDifferentialTest` holds it to an independent
  proximity on random and boundary models; these pin down its shape on small ones.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Model
  alias ExVrp.Native

  @moduletag :nif_required

  describe "the solver's neighbourhood" do
    test "gives the depot none, and each client other clients only" do
      {:ok, problem_data} = create_small_problem()

      neighbours = Native.build_neighbours_nif(problem_data)

      assert length(neighbours) == 5
      assert Enum.at(neighbours, 0) == []

      for client <- 1..4 do
        assert neighbours |> Enum.at(client) |> Enum.sort() == Enum.to_list(1..4) -- [client]
      end
    end

    test "lists neighbours nearest first" do
      {:ok, problem_data} = create_line_problem()

      neighbours = Native.build_neighbours_nif(problem_data)

      assert Enum.at(neighbours, 1) == [2, 3, 4]
      assert Enum.at(neighbours, 4) == [3, 2, 1]
    end

    test "a far client's high prize does not make it anyone's neighbour" do
      {:ok, problem_data} = create_far_prize_problem()
      far = 71

      neighbours = Native.build_neighbours_nif(problem_data)

      assert neighbours |> Enum.at(1) |> Enum.sort() == Enum.to_list(2..51)
      refute Enum.any?(neighbours, &(far in &1))
    end

    test "mutually exclusive clients rank each other last" do
      {:ok, problem_data} = create_line_problem_with_exclusive_pair()

      neighbours = Native.build_neighbours_nif(problem_data)

      assert Enum.take(Enum.at(neighbours, 2), -1) == [3]
      assert Enum.take(Enum.at(neighbours, 3), -1) == [2]
    end

    test "break clients neither have nor are neighbours, and take no client's place" do
      {:ok, problem_data} = create_small_problem_with_breaks()
      num_locations = Native.problem_data_num_locations(problem_data)
      breaks = 5..(num_locations - 1)

      neighbours = Native.build_neighbours_nif(problem_data)

      refute Enum.empty?(breaks)
      assert Enum.all?(breaks, &(Enum.at(neighbours, &1) == []))
      refute Enum.any?(neighbours, fn row -> Enum.any?(row, &(&1 in breaks)) end)

      for client <- 1..4 do
        assert neighbours |> Enum.at(client) |> Enum.sort() == Enum.to_list(1..4) -- [client]
      end
    end
  end

  defp create_small_problem do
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

  defp create_line_problem do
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
end
