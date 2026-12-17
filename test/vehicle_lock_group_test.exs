defmodule ExVrp.VehicleLockGroupTest do
  @moduledoc """
  Lock groups: a client locked to a vehicle type is served free by every type in that type's
  group, and pays its lock's price only on a type outside it.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Model
  alias ExVrp.Solution
  alias ExVrp.Solver
  alias ExVrp.StoppingCriteria

  # One depot, one client locked to vehicle type 0, three single-vehicle types.
  defp model do
    Model.new()
    |> Model.add_depot(tw_late: 1000)
    |> Model.add_client(delivery: [1], tw_late: 1000, required: true)
    |> Model.add_vehicle_type(num_available: 1, capacity: [10], unit_distance_cost: 1)
    |> Model.add_vehicle_type(num_available: 1, capacity: [10], unit_distance_cost: 1)
    |> Model.add_vehicle_type(num_available: 1, capacity: [10], unit_distance_cost: 1)
    |> Model.set_distance_matrices([[[0, 10], [10, 0]]])
    |> Model.set_duration_matrices([[[0, 10], [10, 0]]])
    |> Model.set_vehicle_locks([%{location: 1, vehicle_type: 0, price: 500}])
  end

  defp lock_cost_when_served_by(model, vehicle_type) do
    routes = for type <- 0..2, do: if(type == vehicle_type, do: [1], else: [])

    {:ok, result} = Solver.solve(model, stop: StoppingCriteria.max_iterations(0), initial_routes: routes)

    Solution.lock_cost(result.best)
  end

  describe "validation" do
    test "disjoint groups of existing vehicle types validate" do
      assert :ok == model() |> Model.set_vehicle_lock_groups([[0, 1], [2]]) |> Model.validate()
    end

    test "an empty group, an unknown vehicle type, a type in two groups and a non-list are rejected" do
      assert {:error, errors} =
               model()
               |> Model.set_vehicle_lock_groups([[], [0, 7], [1, 0], :all])
               |> Model.validate()

      assert "lock group 0 is empty" in errors
      assert "lock group 1 names a vehicle type that does not exist" in errors
      assert "vehicle type 0 is in more than one lock group" in errors
      assert "lock group 3 is not a list of vehicle type indices: :all" in errors
    end
  end

  describe "solution cost" do
    test "a vehicle type in the locked type's group serves the client free" do
      assert model() |> Model.set_vehicle_lock_groups([[0, 1]]) |> lock_cost_when_served_by(1) == 0
    end

    test "a vehicle type outside the locked type's group pays the lock's price" do
      assert model() |> Model.set_vehicle_lock_groups([[0, 1]]) |> lock_cost_when_served_by(2) == 500
    end

    test "without groups every other vehicle type pays, as before" do
      assert lock_cost_when_served_by(model(), 0) == 0
      assert lock_cost_when_served_by(model(), 1) == 500
      assert lock_cost_when_served_by(model(), 2) == 500
    end
  end

  describe "under local search" do
    # Twelve required clients on a line, every one locked to vehicle type 0, which holds only six.
    # Type 1 is identical. Without a group, half the clients must pay to ride type 1; grouped,
    # they ride it free.
    defp split_model(groups) do
      n = 12
      matrix = for i <- 0..n, do: for(j <- 0..n, do: abs(i - j) * 10)

      1..n
      |> Enum.reduce(Model.add_depot(Model.new(), tw_late: 100_000), fn _i, m ->
        Model.add_client(m, delivery: [1], tw_late: 100_000, required: true)
      end)
      |> Model.add_vehicle_type(num_available: 1, capacity: [6], unit_distance_cost: 1)
      |> Model.add_vehicle_type(num_available: 1, capacity: [6], unit_distance_cost: 1)
      |> Model.set_distance_matrices([matrix])
      |> Model.set_duration_matrices([matrix])
      |> Model.set_vehicle_locks(for loc <- 1..n, do: %{location: loc, vehicle_type: 0, price: 1_000})
      |> Model.set_vehicle_lock_groups(groups)
    end

    test "grouped vehicle types share the locked clients free" do
      {:ok, result} = Solver.solve(split_model([[0, 1]]), stop: StoppingCriteria.max_iterations(2_000))

      assert Solution.feasible?(result.best)
      assert Solution.lock_cost(result.best) == 0
    end

    test "ungrouped, the clients that do not fit on their locked type pay" do
      {:ok, result} = Solver.solve(split_model([]), stop: StoppingCriteria.max_iterations(2_000))

      assert Solution.feasible?(result.best)
      assert Solution.lock_cost(result.best) == 6_000
    end
  end
end
