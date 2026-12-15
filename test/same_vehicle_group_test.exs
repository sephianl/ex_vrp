defmodule ExVrp.SameVehicleGroupTest do
  use ExUnit.Case, async: true

  alias ExVrp.Fuzz.ModelSpec
  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.SameVehicleGroup
  alias ExVrp.Solution

  describe "SameVehicleGroup struct" do
    test "constructor initializes fields" do
      group = SameVehicleGroup.new(clients: [1, 2, 3], name: "test")

      assert group.clients == [1, 2, 3]
      assert group.name == "test"
    end

    test "empty constructor creates empty group" do
      group = SameVehicleGroup.new()

      assert group.clients == []
      assert group.name == ""
    end

    test "add_client adds clients" do
      group =
        SameVehicleGroup.new()
        |> SameVehicleGroup.add_client(1)
        |> SameVehicleGroup.add_client(2)

      assert group.clients == [2, 1]
    end

    test "add_client raises for duplicate" do
      group = SameVehicleGroup.new(clients: [1, 2])

      assert_raise ArgumentError, ~r/already in same-vehicle group/, fn ->
        SameVehicleGroup.add_client(group, 1)
      end
    end

    test "clear empties the group" do
      group = SameVehicleGroup.new(clients: [1, 2, 3])
      assert SameVehicleGroup.size(group) == 3

      cleared = SameVehicleGroup.clear(group)
      assert SameVehicleGroup.size(cleared) == 0
      assert cleared.clients == []
    end

    test "size returns correct count" do
      assert SameVehicleGroup.size(SameVehicleGroup.new()) == 0
      assert SameVehicleGroup.size(SameVehicleGroup.new(clients: [1, 2, 3])) == 3
    end

    test "empty? returns correct value" do
      assert SameVehicleGroup.empty?(SameVehicleGroup.new()) == true
      assert SameVehicleGroup.empty?(SameVehicleGroup.new(clients: [1])) == false
    end
  end

  describe "Model.add_same_vehicle_group/3" do
    test "adds same-vehicle group to model" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_client([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}, {2, 2}, {3, 3}])

      [c1, c2, _c3] = model.clients

      model = Model.add_same_vehicle_group(model, [c1, c2], name: "group1")

      assert length(model.same_vehicle_groups) == 1
      [group] = model.same_vehicle_groups
      assert group.name == "group1"
      # Clients are offset by num_depots (1)
      assert group.clients == [1, 2]
    end

    test "raises when client not in model" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}])

      # distinct attributes: identity is by value now that coordinates are gone
      fake_client = ExVrp.Client.new(delivery: [999])

      assert_raise ArgumentError, ~r/Client not in model/, fn ->
        Model.add_same_vehicle_group(model, [fake_client])
      end
    end

    test "client indices are taken at face value" do
      model = model_with_three_identical_clients()

      model = Model.add_same_vehicle_group(model, [1, 2], name: "by_index")

      [group] = model.same_vehicle_groups
      assert group.name == "by_index"
      # Zero-based client indices, offset by num_depots (1).
      assert group.clients == [2, 3]
    end

    test "structs cannot distinguish identical clients, indices can" do
      model = model_with_three_identical_clients()
      [_c1, c2, c3] = model.clients

      by_struct = Model.add_same_vehicle_group(model, [c2, c3])
      by_index = Model.add_same_vehicle_group(model, [1, 2])

      # All three clients are structurally equal, so asking for the last two by
      # struct binds the first two instead: equality cannot express position.
      assert [%{clients: [1, 2]}] = by_struct.same_vehicle_groups

      # The same request by index binds what the caller actually meant. This is
      # why callers holding indices must pass them rather than round-tripping
      # through structs.
      assert [%{clients: [2, 3]}] = by_index.same_vehicle_groups
    end

    defp model_with_three_identical_clients do
      Model.new()
      |> Model.add_depot([])
      |> Model.add_client(delivery: [10])
      |> Model.add_client(delivery: [10])
      |> Model.add_client(delivery: [10])
      |> Model.add_vehicle_type(num_available: 2, capacity: [100])
      |> Model.set_euclidean_matrices([{0, 0}, {1, 1}, {2, 2}, {3, 3}])
    end
  end

  describe "depot addition updates same-vehicle group indices" do
    test "adding depot shifts client indices in same-vehicle groups" do
      # Create model with depot and clients first
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}, {2, 2}])

      [c1, c2] = model.clients

      # Add same-vehicle group (clients will have indices 1 and 2)
      model = Model.add_same_vehicle_group(model, [c1, c2])
      [group_before] = model.same_vehicle_groups
      assert group_before.clients == [1, 2]

      # Add another depot - indices should shift by 1
      model = Model.add_depot(model, [])
      [group_after] = model.same_vehicle_groups
      assert group_after.clients == [2, 3]
    end
  end

  describe "validation" do
    test "validates empty same-vehicle groups" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}])

      # Manually add empty group
      model = %{model | same_vehicle_groups: [SameVehicleGroup.new()]}

      assert {:error, errors} = Model.validate(model)
      assert Enum.any?(errors, &String.contains?(&1, "empty"))
    end

    test "validates invalid client indices in same-vehicle groups" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}])

      # Manually add group with invalid client index
      bad_group = SameVehicleGroup.new(clients: [999])
      model = %{model | same_vehicle_groups: [bad_group]}

      assert {:error, errors} = Model.validate(model)
      assert Enum.any?(errors, &String.contains?(&1, "invalid client index"))
    end

    test "validates duplicate clients in same-vehicle groups" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}])

      # Manually add group with duplicate client
      bad_group = SameVehicleGroup.new(clients: [1, 1])
      model = %{model | same_vehicle_groups: [bad_group]}

      assert {:error, errors} = Model.validate(model)
      assert Enum.any?(errors, &String.contains?(&1, "duplicate"))
    end
  end

  describe "merge_through/2" do
    test "merges groups that share a linking client, in the first one's place and name" do
      groups = [
        SameVehicleGroup.new(clients: [1, 2], name: "first"),
        SameVehicleGroup.new(clients: [3, 4], name: "apart"),
        SameVehicleGroup.new(clients: [1, 5], name: "second")
      ]

      assert [%{clients: [1, 2, 5], name: "first"}, %{clients: [3, 4], name: "apart"}] =
               SameVehicleGroup.merge_through(groups, MapSet.new([1]))
    end

    test "leaves groups apart that share only a client that does not link" do
      groups = [SameVehicleGroup.new(clients: [1, 2]), SameVehicleGroup.new(clients: [1, 3])]

      assert SameVehicleGroup.merge_through(groups, MapSet.new([2, 3])) == groups
    end

    test "merges a chain of groups that only meet through each other" do
      groups = [
        SameVehicleGroup.new(clients: [1, 2]),
        SameVehicleGroup.new(clients: [3, 4]),
        SameVehicleGroup.new(clients: [2, 3])
      ]

      assert [%{clients: clients}] = SameVehicleGroup.merge_through(groups, MapSet.new([2, 3]))
      assert Enum.sort(clients) == [1, 2, 3, 4]
    end

    test "keeps the first group's name when a later group joins two merged ones" do
      groups = [
        SameVehicleGroup.new(clients: [1, 2], name: "a"),
        SameVehicleGroup.new(clients: [3, 4], name: "b"),
        SameVehicleGroup.new(clients: [1, 5], name: "c"),
        SameVehicleGroup.new(clients: [3, 1], name: "d")
      ]

      assert [%{clients: clients, name: "a"}] = SameVehicleGroup.merge_through(groups, MapSet.new([1, 3]))
      assert Enum.sort(clients) == [1, 2, 3, 4, 5]
    end

    test "leaves disjoint groups as they are" do
      groups = [SameVehicleGroup.new(clients: [1, 2]), SameVehicleGroup.new(clients: [3, 4])]

      assert SameVehicleGroup.merge_through(groups, MapSet.new([1, 2, 3, 4])) == groups
    end
  end

  describe "a client in two groups" do
    @describetag :nif_required

    defp shared_client_model(shared_required) do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(delivery: [1], required: shared_required, prize: 1_000)
        |> Model.add_client(delivery: [1])
        |> Model.add_client(delivery: [1])
        |> Model.add_vehicle_type(num_available: 1, capacity: [10])
        |> Model.add_vehicle_type(num_available: 1, capacity: [10])
        |> Model.set_euclidean_matrices([{0, 0}, {0, 10}, {10, 0}, {-10, 0}])
        |> Model.add_same_vehicle_group([0, 1])
        |> Model.add_same_vehicle_group([0, 2])

      {:ok, problem_data} = Model.to_problem_data(model)
      problem_data
    end

    defp violations_with_partners_apart(problem_data) do
      {:ok, solution} = Native.create_solution_from_routes_with_types(problem_data, [{0, [2]}, {1, [3]}])
      Native.solution_num_same_vehicle_violations(solution)
    end

    test "ties its partners together when it is required" do
      assert violations_with_partners_apart(shared_client_model(true)) == 1
    end

    test "lets its partners ride apart while it is optional and unvisited" do
      assert violations_with_partners_apart(shared_client_model(false)) == 0
    end
  end

  describe "a required client shared by groups of optional clients" do
    @describetag :nif_required

    @fixture "priv/benchmark_data/regression/required_client_in_overlapping_groups.etf"

    @doc """
    A keep-docks replan from Zelo: 68 staged clients locked to their vehicles, 92 new optional
    ones, and twelve groups pairing a staged client with new ones; four staged clients (required,
    some of them shipment deliveries) are in two or three groups each. Perturbation removes such
    a client, its optional partners spread over routes, and putting it back split a group whatever
    route it took; separately, an optional client taking another's place, or a delivery going in
    after its pickup, joined a route without its own group being asked. Every candidate then
    stayed infeasible and the run never left the warm start's 68 clients. Each seed below needs
    both halves of the fix: seed 5 the merge through required clients, seeds 2 and 7 the checks
    in `LocalSearch` (found with 60 neighbours). A working search leaves the warm start within
    30 to 400 iterations depending on the seed, about as often with 50 neighbours as with 60; a
    broken one never does, so the budget is generous.
    """
    for seed <- [2, 5, 7] do
      test "gets past the warm start on seed #{seed}" do
        %{model: saved, penalty_params: penalty_params, initial_routes: initial_routes} =
          @fixture |> File.read!() |> Base.decode64!() |> :erlang.binary_to_term()

        # Rebuilt so that fields added to the model and its duty rules since it was saved take
        # their defaults.
        model = struct(Model, Map.from_struct(saved))
        model = %{model | vehicle_types: Enum.map(model.vehicle_types, &with_current_duty_rule/1)}

        {:ok, result} =
          ExVrp.Solver.solve(model,
            max_iterations: 400,
            num_starts: 1,
            seed: unquote(seed),
            penalty_params: penalty_params,
            initial_routes: initial_routes
          )

        assert Solution.feasible?(result.best)
        assert Solution.num_same_vehicle_violations(result.best) == 0
        assert Solution.num_clients(result.best) > 140
      end
    end
  end

  describe "solution feasibility with same-vehicle constraint" do
    test "feasible when same-group clients are on same route" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_client([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}, {2, 2}, {3, 3}])

      [c1, c2, _c3] = model.clients

      # Clients c1 and c2 must be on same vehicle
      model = Model.add_same_vehicle_group(model, [c1, c2])

      {:ok, result} = ExVrp.solve(model, max_iterations: 100)

      # Check that solution is feasible
      # Note: The solver should respect the same-vehicle constraint
      assert Solution.feasible?(result.best)
    end

    test "partial visits are allowed" do
      # When only some clients from a same-vehicle group are visited,
      # those visited must be on the same route. Unvisited clients are OK.
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(required: false)
        |> Model.add_client(required: false)
        |> Model.add_client(required: false)
        |> Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}, {2, 2}, {3, 3}])

      [c1, c2, c3] = model.clients

      # All three must be on same vehicle IF visited
      model = Model.add_same_vehicle_group(model, [c1, c2, c3])

      {:ok, result} = ExVrp.solve(model, max_iterations: 100)

      # Solution should be feasible
      assert Solution.feasible?(result.best)
    end

    test "group_feasible? returns true when constraint is satisfied" do
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client([])
        |> Model.add_client([])
        |> Model.add_client([])
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.set_euclidean_matrices([{0, 0}, {1, 1}, {2, 2}, {3, 3}])

      [c1, c2, _c3] = model.clients
      model = Model.add_same_vehicle_group(model, [c1, c2])

      {:ok, result} = ExVrp.solve(model, max_iterations: 100)

      assert Solution.group_feasible?(result.best)
    end
  end

  describe "same-vehicle group with multi-trip" do
    test "same-vehicle constraint allows clients across multiple trips of same vehicle" do
      # This test verifies that clients in a same-vehicle group can be served
      # by the same vehicle across different trips. The constraint requires
      # same VEHICLE, not same TRIP.
      #
      # Setup: 4 clients with high delivery demands that can't fit in one trip
      # but can be served by a single vehicle doing multiple trips.
      model =
        Model.new()
        |> Model.add_depot([])
        # 4 clients each requiring 60 units - too much for one trip (capacity 100)
        # but achievable with multi-trip
        |> Model.add_client(delivery: [60])
        |> Model.add_client(delivery: [60])
        |> Model.add_client(delivery: [60])
        |> Model.add_client(delivery: [60])
        # Single vehicle with reload capability
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [100],
          reload_depots: [0],
          max_reloads: 3
        )
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}, {30, 0}, {40, 0}])

      [c1, c2, c3, c4] = model.clients

      # All 4 clients must be served by the same vehicle
      model = Model.add_same_vehicle_group(model, [c1, c2, c3, c4])

      {:ok, result} = ExVrp.solve(model, max_iterations: 500)
      solution = result.best

      # Solution should be feasible - same-vehicle constraint is satisfied
      # because all clients are on the same route (same vehicle), even if
      # they're spread across multiple trips
      assert Solution.feasible?(solution)
      assert Solution.group_feasible?(solution)
      assert Solution.complete?(solution)

      # Verify we have one route with multiple trips
      assert Solution.num_routes(solution) == 1

      # The route should have multiple trips since single trip can't fit all
      num_trips = Solution.route_num_trips(solution, 0)
      assert num_trips >= 2, "Expected multiple trips, got #{num_trips}"
    end

    test "same-vehicle constraint fails when clients are on different vehicles" do
      # Setup a scenario where clients COULD be split across vehicles
      # if not for the same-vehicle constraint
      model =
        Model.new()
        |> Model.add_depot([])
        |> Model.add_client(delivery: [30])
        |> Model.add_client(delivery: [30])
        |> Model.add_client(delivery: [30])
        # Two vehicles, each can handle 2 clients
        |> Model.add_vehicle_type(num_available: 2, capacity: [70])
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}, {30, 0}])

      [c1, c2, c3] = model.clients

      # All clients must be on same vehicle
      model = Model.add_same_vehicle_group(model, [c1, c2, c3])

      {:ok, result} = ExVrp.solve(model, max_iterations: 200)
      solution = result.best

      # Should be feasible - solver must put all on one vehicle
      assert Solution.group_feasible?(solution)

      # All clients should be on the same route
      routes = Solution.routes(solution)

      if length(routes) == 1 do
        # Good - all clients on one route
        assert true
      else
        # If multiple routes, verify group clients are together
        route_with_group_clients =
          Enum.find(routes, fn route ->
            visits = ExVrp.Route.visits(route)
            # Check if this route has any of clients 1, 2, 3
            Enum.any?([1, 2, 3], &(&1 in visits))
          end)

        if route_with_group_clients do
          visits = ExVrp.Route.visits(route_with_group_clients)
          # All group clients should be on this route
          assert 1 in visits
          assert 2 in visits
          assert 3 in visits
        end
      end
    end

    test "multiple same-vehicle groups with multi-trip" do
      # Two independent same-vehicle groups
      model =
        Model.new()
        |> Model.add_depot([])
        # Group 1: clients at x=10, 20
        |> Model.add_client(delivery: [40])
        |> Model.add_client(delivery: [40])
        # Group 2: clients at x=100, 110
        |> Model.add_client(delivery: [40])
        |> Model.add_client(delivery: [40])
        |> Model.add_vehicle_type(
          num_available: 2,
          capacity: [100],
          reload_depots: [0],
          max_reloads: 2
        )
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}, {100, 0}, {110, 0}])

      [c1, c2, c3, c4] = model.clients

      # Group 1: clients 1 and 2 must be on same vehicle
      model = Model.add_same_vehicle_group(model, [c1, c2], name: "group1")
      # Group 2: clients 3 and 4 must be on same vehicle
      model = Model.add_same_vehicle_group(model, [c3, c4], name: "group2")

      {:ok, result} = ExVrp.solve(model, max_iterations: 300)
      solution = result.best

      assert Solution.feasible?(solution)
      assert Solution.group_feasible?(solution)
    end

    test "same-vehicle group with time windows forcing multi-trip" do
      # Use time windows to force clients into different trips
      # Client 1: early time window
      # Client 2: late time window
      # Both must be on same vehicle but different trips due to time
      model =
        Model.new()
        |> Model.add_depot([])
        # Early client - must be served in first trip
        |> Model.add_client(delivery: [30], tw_early: 0, tw_late: 50)
        # Late client - must be served after returning to depot
        |> Model.add_client(delivery: [30], tw_early: 200, tw_late: 300)
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [100],
          reload_depots: [0],
          max_reloads: 2,
          time_windows: [{0, 500}]
        )
        |> Model.set_euclidean_matrices([{0, 0}, {10, 0}, {20, 0}])

      [c1, c2] = model.clients
      model = Model.add_same_vehicle_group(model, [c1, c2])

      {:ok, result} = ExVrp.solve(model, max_iterations: 300)
      solution = result.best

      # Should be feasible - both clients on same vehicle (different trips OK)
      assert Solution.feasible?(solution)
      assert Solution.group_feasible?(solution)
      assert Solution.complete?(solution)

      # Should have one route (one vehicle)
      assert Solution.num_routes(solution) == 1
    end

    test "same-vehicle group with split vehicles (multiple vehicle types with same name)" do
      # This tests the scenario where a single physical vehicle is modeled as
      # multiple vehicle types with the same name but different time windows.
      # This models "equipment constraints" where certain clients require a
      # specific piece of equipment (e.g., a key) and only the vehicle with that
      # equipment can service them. With multiple shifts of the same vehicle,
      # the equipment can be split across routes.
      #
      # This test matches PyVRP's test_same_vehicle_group_spanning_multiple_shifts_with_capacity

      # Duration matrix (5x5): depot at index 0, clients at 1-4
      # All locations close to each other (1 time unit travel)
      duration_matrix = [
        [0, 1, 1, 1, 1],
        [1, 0, 1, 1, 1],
        [1, 1, 0, 1, 1],
        [1, 1, 1, 0, 1],
        [1, 1, 1, 1, 0]
      ]

      model =
        Model.new()
        |> Model.add_depot([])
        # 4 clients with demand 1 each, but vehicle capacity is only 2.
        # All 4 clients must be on the same vehicle (same-vehicle group).
        # This is only possible with multiple routes/shifts of that vehicle.
        |> Model.add_client(delivery: [1], required: true)
        |> Model.add_client(delivery: [1], required: true)
        |> Model.add_client(delivery: [1], required: true)
        |> Model.add_client(delivery: [1], required: true)
        # Two shifts of the same vehicle (same name, capacity=2 each)
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [2],
          time_windows: [{0, 500}],
          name: "v0"
        )
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [2],
          time_windows: [{500, 1000}],
          name: "v0"
        )
        |> Model.set_duration_matrices([duration_matrix])
        |> Model.set_distance_matrices([duration_matrix])

      [c1, c2, c3, c4] = model.clients

      # All 4 clients must be on the same vehicle (v0)
      # They can be split across the two shifts but must be on routes with the
      # same vehicle name.
      model = Model.add_same_vehicle_group(model, [c1, c2, c3, c4])

      {:ok, result} = ExVrp.solve(model, max_iterations: 1000)
      solution = result.best

      # Should be feasible and group feasible
      assert Solution.feasible?(solution), "Solution should be feasible"
      assert Solution.group_feasible?(solution), "Solution should be group feasible"
      assert Solution.complete?(solution), "Solution should visit all clients"

      # Should have 2 routes (one per shift of the same vehicle)
      assert Solution.num_routes(solution) == 2

      # Both routes should be using vehicle types with name "v0"
      routes = Solution.routes(solution)

      for route <- routes do
        vtype_idx = ExVrp.Route.vehicle_type(route)
        vtype = Enum.at(model.vehicle_types, vtype_idx)
        assert vtype.name == "v0"
      end

      # All 4 clients should be visited across the 2 routes
      all_visits =
        routes
        |> Enum.flat_map(&ExVrp.Route.visits/1)
        |> MapSet.new()

      assert MapSet.equal?(all_visits, MapSet.new([1, 2, 3, 4]))
    end

    test "without same-vehicle constraint, split vehicles can serve different clients" do
      # First verify that split vehicles work correctly WITHOUT the constraint
      duration_matrix = [
        [0, 1, 1, 1, 1],
        [1, 0, 1, 1, 1],
        [1, 1, 0, 1, 1],
        [1, 1, 1, 0, 1],
        [1, 1, 1, 1, 0]
      ]

      model =
        Model.new()
        |> Model.add_depot(tw_early: 0, tw_late: 1000)
        |> Model.add_client(service_duration: 116, tw_early: 0, tw_late: 1000)
        |> Model.add_client(service_duration: 116, tw_early: 0, tw_late: 1000)
        |> Model.add_client(service_duration: 116, tw_early: 0, tw_late: 1000)
        |> Model.add_client(service_duration: 116, tw_early: 0, tw_late: 1000)
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [1000],
          time_windows: [{0, 250}],
          name: "v0"
        )
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [1000],
          time_windows: [{500, 800}],
          name: "v0"
        )
        |> Model.set_duration_matrices([duration_matrix])
        |> Model.set_distance_matrices([duration_matrix])

      # NO same-vehicle group constraint

      {:ok, result} = ExVrp.solve(model, max_iterations: 1000)
      solution = result.best

      # Should be feasible
      assert Solution.feasible?(solution), "Solution should be feasible without constraint"
      assert Solution.complete?(solution), "Solution should visit all clients"

      # Should have 2 routes
      assert Solution.num_routes(solution) == 2
    end
  end

  describe "equipment constraints (same-vehicle with capacity limiting)" do
    @doc """
    These tests verify equipment constraints scenario from zelo where all clients
    in a same-vehicle group must be served by the same vehicle, but capacity
    limits may prevent serving all of them.
    """

    test "drops nodes when equipment constraint limits capacity" do
      # All 4 clients are in same equipment group, so they must all be served
      # by the same vehicle. With capacity 2 per vehicle, only 2 clients can
      # fit on a vehicle's single trip. With multi-trip, all could be served.
      # Without multi-trip, only 2 can be served.
      duration_matrix = [
        [0, 365, 443, 512, 399],
        [374, 0, 397, 292, 479],
        [475, 399, 0, 225, 166],
        [510, 292, 243, 0, 346],
        [414, 442, 142, 330, 0]
      ]

      model =
        Model.new()
        |> Model.add_depot(tw_early: 450, tw_late: 6750)
        # 4 clients with delivery demand of 1000 each - only 1 fits per trip
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 7200, required: false, prize: 100_000)
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 7200, required: false, prize: 100_000)
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 7200, required: false, prize: 100_000)
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 7200, required: false, prize: 100_000)
        # Two vehicles, capacity 2000 allows 2 clients per trip
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [2000],
          time_windows: [{450, 6750}],
          name: "v0"
        )
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [2000],
          time_windows: [{450, 6750}],
          name: "v1"
        )
        |> Model.set_duration_matrices([duration_matrix])
        |> Model.set_distance_matrices([duration_matrix])

      [c1, c2, c3, c4] = model.clients

      # Equipment constraint: all 4 must be on same vehicle
      model = Model.add_same_vehicle_group(model, [c1, c2, c3, c4])

      {:ok, result} = ExVrp.solve(model, max_iterations: 1000)
      solution = result.best

      # The equipment constraint forces all served clients to be on the same vehicle.
      # Without multi-trip, capacity 2000 with demand 1000 each means max 2 clients.
      # Check how many clients were actually served
      total_clients_served = solution.num_clients

      # Verify same-vehicle constraint for those that were served
      assert Solution.group_feasible?(solution), "Served clients should all be on same vehicle"

      if total_clients_served > 0 do
        # All served clients should be on the same vehicle
        routes = Solution.routes(solution)
        routes_with_clients = Enum.filter(routes, fn r -> r.visits != [] end)

        # Should have at most 1 route with clients (same-vehicle constraint)
        assert length(routes_with_clients) <= 1 or
                 (length(routes_with_clients) == 2 and
                    routes_with_clients |> Enum.map(& &1.vehicle_type) |> Enum.uniq() |> length() <= 1),
               "All served clients should be on same vehicle or vehicle type"
      end
    end

    test "same-vehicle group with multi-trip can serve all clients despite capacity" do
      # Similar to above but WITH multi-trip enabled
      duration_matrix = [
        [0, 365, 443, 512, 399],
        [374, 0, 397, 292, 479],
        [475, 399, 0, 225, 166],
        [510, 292, 243, 0, 346],
        [414, 442, 142, 330, 0]
      ]

      model =
        Model.new()
        |> Model.add_depot(tw_early: 0, tw_late: 28_800, service_duration: 60)
        # 4 clients with delivery demand of 1000 each
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 28_800, required: false, prize: 100_000)
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 28_800, required: false, prize: 100_000)
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 28_800, required: false, prize: 100_000)
        |> Model.add_client(delivery: [1000], tw_early: 0, tw_late: 28_800, required: false, prize: 100_000)
        # One vehicle with capacity 2000 and multi-trip enabled
        |> Model.add_vehicle_type(
          num_available: 1,
          capacity: [2000],
          time_windows: [{0, 28_800}],
          reload_depots: [0],
          max_reloads: :infinity,
          name: "v0"
        )
        |> Model.set_duration_matrices([duration_matrix])
        |> Model.set_distance_matrices([duration_matrix])

      [c1, c2, c3, c4] = model.clients

      # Equipment constraint: all 4 must be on same vehicle
      model = Model.add_same_vehicle_group(model, [c1, c2, c3, c4])

      {:ok, result} = ExVrp.solve(model, max_iterations: 2000)
      solution = result.best

      # With multi-trip, all 4 clients should be served
      assert Solution.complete?(solution), "All clients should be served with multi-trip"
      assert Solution.group_feasible?(solution), "Same-vehicle constraint should be satisfied"
      assert Solution.feasible?(solution), "Solution should be feasible"

      # Should have one route with multiple trips
      assert Solution.num_routes(solution) == 1
      num_trips = Solution.route_num_trips(solution, 0)
      assert num_trips >= 2, "Expected multiple trips to serve all clients, got #{num_trips}"
    end

    test "SVG not split by SwapTails across seeds (regression)" do
      # Regression test for SVG splitting. Before the fix, SwapTails (2-OPT*)
      # would swap route tails without checking if SVG members got separated.
      #
      # Setup: two geographic clusters with SVG members split across them.
      # Without SVG protection, the optimal solution puts each cluster on a
      # separate vehicle — splitting the SVG pair. The solver must keep them
      # together even though it costs more distance.
      model =
        Model.new()
        |> Model.add_depot([])
        # Cluster A (east): clients 1-5
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        # Cluster B (north): clients 6-10
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        # Two vehicles — natural split is one per cluster
        |> Model.add_vehicle_type(num_available: 2, capacity: [100])
        |> Model.set_euclidean_matrices([
          {0, 0},
          {100, 10},
          {110, -10},
          {105, 20},
          {95, -15},
          {108, 5},
          {-10, 100},
          {10, 110},
          {-5, 95},
          {15, 105},
          {0, 108}
        ])

      clients = model.clients
      # SVG: client 3 (cluster A) + client 8 (cluster B) must share a vehicle
      model = Model.add_same_vehicle_group(model, [Enum.at(clients, 2), Enum.at(clients, 7)])

      for seed <- 1..20 do
        {:ok, result} = ExVrp.solve(model, max_iterations: 2000, seed: seed)

        assert result.best.is_feasible,
               "seed #{seed}: solution should be feasible"

        assert Solution.group_feasible?(result.best),
               "seed #{seed}: SVG members should be on the same vehicle"
      end
    end

    test "SVG not split by Exchange(2,*) across seeds (regression)" do
      # Regression test for Exchange(2,0) / Exchange(2,1) splitting SVGs.
      # These operators move segments of 2 clients. Before the fix, the SVG
      # check only verified U and V, not n(U) — so moving [U, n(U)] where
      # n(U) is an SVG member would silently split the group.
      #
      # Setup: SVG members adjacent on a route, surrounded by clients that
      # create pressure for Exchange(2,*) to relocate the pair.
      model =
        Model.new()
        |> Model.add_depot([])
        # Line of clients along x-axis
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        # Clients on a separate branch (y-axis)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        |> Model.add_client(delivery: [10], prize: 150_000)
        # Two vehicles
        |> Model.add_vehicle_type(num_available: 2, capacity: [50])
        |> Model.set_euclidean_matrices([
          {0, 0},
          {10, 0},
          {20, 0},
          {30, 0},
          {40, 0},
          {0, 50},
          {0, 60},
          {0, 70},
          {0, 80}
        ])

      clients = model.clients
      # SVG: client 2 (x=20) + client 3 (x=30) — adjacent, likely to be
      # part of a 2-client segment that Exchange(2,*) tries to relocate
      model = Model.add_same_vehicle_group(model, [Enum.at(clients, 1), Enum.at(clients, 2)])

      for seed <- 1..20 do
        {:ok, result} = ExVrp.solve(model, max_iterations: 2000, seed: seed)

        assert result.best.is_feasible,
               "seed #{seed}: solution should be feasible"

        assert Solution.group_feasible?(result.best),
               "seed #{seed}: SVG members should be on the same vehicle"
      end
    end
  end

  describe "a group spread over two shifts of one named vehicle" do
    @describetag :nif_required

    # Found by ExVrp.SolverInvariantsPropertyTest and shrunk. The group's two
    # members are shipment deliveries, so they move with their pickups; with
    # both on shifts of the "shared" vehicle, carrying one pair to the unnamed
    # vehicle split the group, because only a partner on the same route
    # counted as riding together.
    @shifts_spec %{
      dims: 1,
      num_depots: 1,
      num_profiles: 1,
      clients:
        Enum.map([{0, false, 0}, {0, true, 0}, {0, true, 0}, {4, true, 0}, {6, true, 0}, {2, true, 20}], fn
          {delivery, required, service} ->
            %{
              service: service,
              required: required,
              release: 0,
              window: nil,
              delivery: [delivery],
              pickup: [0],
              prize: 0
            }
        end),
      coordinates: [{0, 36}, {50, 6}, {10, 19}, {38, 39}, {28, 0}, {8, 0}, {0, 4}],
      shipments: [{3, 2, [3]}, {5, 4, [0]}],
      groups: [],
      same_vehicle_groups: [[2, 4]],
      forbidden: [[]],
      locks: [%{client: 2, price: 0, vehicle_type: 0}, %{client: 3, price: 5000, vehicle_type: 1}],
      vehicle_types:
        Enum.map([{"", 8}, {"shared", 0}], fn {name, capacity} ->
          %{
            name: name,
            profile: 0,
            reload_depots: [],
            max_reloads: :infinity,
            unit_duration_cost: 0,
            fixed_cost: 0,
            capacity: [capacity],
            max_distance: :infinity,
            tw_late: :infinity,
            tw_early: 0,
            start_late: nil,
            num_available: 3,
            depot: 0
          }
        end)
    }

    test "local search keeps it on that vehicle" do
      {:ok, problem_data} = Model.to_problem_data(ModelSpec.build(@shifts_spec))
      {:ok, cost_evaluator} = Native.create_cost_evaluator(load_penalties: [20.0], tw_penalty: 20.0, dist_penalty: 20.0)

      split =
        for seed <- 1..40,
            {:ok, start} = Native.create_random_solution(problem_data, seed: seed),
            Native.solution_is_group_feasible(start),
            {:ok, searched} = Native.local_search_search_only(start, problem_data, cost_evaluator, seed: seed),
            not Native.solution_is_group_feasible(searched),
            do: seed

      assert split == []
    end
  end

  defp with_current_duty_rule(%{duty_rule: %ExVrp.DutyRule{} = rule} = vehicle_type),
    do: %{vehicle_type | duty_rule: struct(ExVrp.DutyRule, Map.from_struct(rule))}

  defp with_current_duty_rule(vehicle_type), do: vehicle_type
end
