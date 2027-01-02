defmodule ExVrp.ModelIndexValidationTest do
  @moduledoc """
  `ExVrp.Model.validate/1` rejects every index the solver could not look up, and every list
  field that is not a list, instead of handing them to the NIF; the NIF itself raises on an
  index that does not decode.
  """
  use ExUnit.Case, async: true

  alias ExVrp.ClientGroup
  alias ExVrp.Model
  alias ExVrp.SameVehicleGroup

  setup do
    model =
      Model.new()
      |> Model.add_depot([])
      |> Model.add_vehicle_type(num_available: 1, capacity: [10], time_windows: [{0, 1000}])
      |> Model.add_client(delivery: [1])
      |> Model.add_client(delivery: [1])
      |> Model.set_euclidean_matrices([{0, 0}, {1, 1}, {2, 2}])

    %{model: model, vehicle_type: hd(model.vehicle_types), clients: model.clients}
  end

  describe "vehicle type indices" do
    test "a profile without a matrix", %{model: model, vehicle_type: vt} do
      assert_error(%{model | vehicle_types: [%{vt | profile: 3}]}, "invalid profile index")
    end

    test "a profile that is not an index, before any matrix is set", %{model: model, vehicle_type: vt} do
      model = %{model | vehicle_types: [%{vt | profile: :car}], distance_matrices: [], duration_matrices: []}
      assert_error(%{model | penalties: [[0]]}, "at least one distance matrix")
    end

    test "a negative or fractional start or end depot", %{model: model, vehicle_type: vt} do
      assert_error(%{model | vehicle_types: [%{vt | start_depot: -1}]}, "invalid depot index")
      assert_error(%{model | vehicle_types: [%{vt | end_depot: -1}]}, "invalid depot index")
      assert_error(%{model | vehicle_types: [%{vt | start_depot: 0.5}]}, "invalid depot index")
    end

    test "a negative reload depot", %{model: model, vehicle_type: vt} do
      assert_error(%{model | vehicle_types: [%{vt | reload_depots: [-1]}]}, "invalid reload depot index")
    end

    test "reload depots given as a map", %{model: model, vehicle_type: vt} do
      assert_error(%{model | vehicle_types: [%{vt | reload_depots: %{}}]}, "invalid reload depot index")
    end
  end

  describe "vehicle type durations the break pool counts with" do
    test "a negative or fractional shift under a break rule", %{model: model, vehicle_type: vt} do
      rule = %{vt | max_drive_between_breaks: 100, break_duration: 10}

      for shift <- [-100, 100.5] do
        assert_error(%{model | vehicle_types: [%{rule | shift_duration: shift}]}, "shift_duration and max_drive")
      end
    end

    test "a fractional max_drive, which skipped the extended drive check", %{model: model, vehicle_type: vt} do
      vt = %{vt | max_drive: 100.5, extended_drive: %ExVrp.ExtendedDrive{start: 200, unit_cost: 1}}
      assert_error(%{model | vehicle_types: [vt]}, "shift_duration and max_drive")
    end

    test "a break duration that is not an integer", %{model: model, vehicle_type: vt} do
      vt = %{vt | max_drive_between_breaks: 100, break_duration: :soon}
      assert_error(%{model | vehicle_types: [vt]}, "break_duration, drive_carry_in")
    end

    test "a negative or fractional carry", %{model: model, vehicle_type: vt} do
      for carry <- [:drive_carry_in, :work_carry_in, :work_after_end], value <- [-1, 1.5] do
        assert_error(%{model | vehicle_types: [Map.put(vt, carry, value)]}, "break_duration, drive_carry_in")
      end
    end

    test "a num_available that is not a positive integer", %{model: model, vehicle_type: vt} do
      rule = %{vt | max_drive_between_breaks: 100, break_duration: 10}

      for type <- [vt, rule], num_available <- [0, -1, 1.5, :infinity, "2", [1]] do
        assert_error(%{model | vehicle_types: [%{type | num_available: num_available}]}, "num_available")
      end
    end
  end

  describe "client groups" do
    test "a client naming a group that does not exist", %{model: model, clients: [first, second]} do
      assert_error(%{model | clients: [%{first | group: 5}, second]}, "name a group that does not list them")
    end

    test "a group listing a client that names no group", %{model: model} do
      assert_error(%{model | client_groups: [%ClientGroup{clients: [1]}]}, "lists a client that is not in it")
    end

    test "an empty group", %{model: model} do
      assert_error(%{model | client_groups: [%ClientGroup{clients: []}]}, "Group 0 is empty")
    end

    test "a client naming a group whose members are not a list", %{model: model, clients: [first, second]} do
      model = %{model | client_groups: [%ClientGroup{clients: 5}], clients: [%{first | group: 0}, second]}
      assert_error(model, "Group 0 has invalid client index")
    end

    test "members given as a map", %{model: model} do
      assert_error(%{model | client_groups: [%ClientGroup{clients: %{}}]}, "Group 0 has invalid client index")
    end

    test "a fractional member", %{model: model, clients: [first, second]} do
      model = %{
        model
        | client_groups: [%ClientGroup{clients: [1.5], required: false, mutually_exclusive: false}],
          clients: [%{first | group: 0}, second]
      }

      assert_error(model, "Group 0 has invalid client index")
    end
  end

  test "a fractional same-vehicle group member", %{model: model} do
    model = %{model | same_vehicle_groups: [%SameVehicleGroup{clients: [1.5, 2]}]}
    assert_error(model, "Same-vehicle group 0 has invalid client index")
  end

  test "same-vehicle group members that are not a list", %{model: model} do
    for clients <- [%{}, 5, {1, 2}] do
      model = %{model | same_vehicle_groups: [%SameVehicleGroup{clients: clients}]}
      assert_error(model, "Same-vehicle group 0 has invalid client index")
    end
  end

  describe "a shipment" do
    setup %{model: model} do
      %{model: %{model | shipments: [%ExVrp.Shipment{pickup: 1, delivery: 2, amount: [1]}]}}
    end

    test "with an amount that is not a list", %{model: model} do
      [shipment] = model.shipments
      assert_error(%{model | shipments: [%{shipment | amount: 1}]}, "Shipment 0 amount 1 must be a list")
    end

    test "next to a vehicle capacity that is not a list", %{model: model, vehicle_type: vt} do
      assert_error(%{model | vehicle_types: [%{vt | capacity: 10}]}, "Negative vehicle capacity")
    end

    test "with a client naming a group that is not an index", %{model: model, clients: [first, second]} do
      for group <- [1.5, :soon, "0"] do
        assert_error(%{model | clients: [first, %{second | group: group}]}, "name a group that does not list them")
      end
    end
  end

  test "list fields given as maps are errors, not crashes", %{model: model} do
    for field <-
          [:vehicle_locks, :shipments, :same_vehicle_groups, :client_groups, :profiles] ++
            [:forbidden, :penalties, :clients, :depots, :vehicle_types] do
      assert {:error, [message]} = Model.validate(Map.put(model, field, %{}))
      assert message =~ inspect(field)
    end
  end

  describe "vehicle time windows the C++ refuses" do
    test "a latest start outside the vehicle's window", %{model: model, vehicle_type: vt} do
      for {tw_early, start_late, tw_late} <- [{500, 100, 1000}, {0, 2000, 1000}] do
        vt = %{vt | tw_early: tw_early, start_late: start_late, tw_late: tw_late}
        assert_error(%{model | vehicle_types: [vt]}, "tw_early <= start_late <= tw_late")
      end
    end

    test "a window that misses its depot's", %{model: model, vehicle_type: vt} do
      [depot] = model.depots
      model = %{model | depots: [%{depot | tw_early: 0, tw_late: 0}]}
      assert_error(%{model | vehicle_types: [%{vt | tw_early: 1000}]}, "no overlapping time windows")
    end
  end

  describe "list fields of a struct that are not lists are errors, not crashes" do
    test "a client's delivery or pickup", %{model: model, clients: [first, second]} do
      for field <- [:delivery, :pickup] do
        assert {:error, _reasons} = Model.validate(%{model | clients: [Map.put(first, field, 5), second]})
      end
    end

    test "a vehicle's forbidden windows, or one that is not a pair", %{model: model, vehicle_type: vt} do
      for windows <- [5, [5], [{1}]] do
        assert_error(%{model | vehicle_types: [%{vt | forbidden_windows: windows}]}, "forbidden windows invalid")
      end
    end

    test "forbidden windows that overlap, touch or are out of order", %{model: model, vehicle_type: vt} do
      for windows <- [[{100, 200}, {150, 300}], [{300, 400}, {100, 200}], [{100, 200}, {200, 300}]] do
        assert_error(%{model | vehicle_types: [%{vt | forbidden_windows: windows}]}, "forbidden windows invalid")
      end
    end

    test "forbidden windows in order with a gap between them pass, as new/1 builds them", %{model: model} do
      spaced =
        ExVrp.VehicleType.new(num_available: 1, capacity: [10], time_windows: [{0, 100}, {200, 300}, {400, 1000}])

      assert spaced.forbidden_windows == [{100, 200}, {300, 400}]
      assert Model.validate(%{model | vehicle_types: [spaced]}) == :ok
    end
  end

  describe "the NIF on an index validate/1 would reject" do
    test "raises for a fractional same-vehicle group member", %{model: model} do
      model = %{model | same_vehicle_groups: [%SameVehicleGroup{clients: [1.5, 2]}]}

      assert_raise ArgumentError, ~r/non-negative integer index/, fn ->
        ExVrp.Native.create_problem_data(model)
      end
    end

    test "raises for a fractional client group member", %{model: model, clients: [first, second]} do
      model = %{
        model
        | client_groups: [%ClientGroup{clients: [1.5], required: false, mutually_exclusive: false}],
          clients: [%{first | group: 0}, second]
      }

      assert_raise ArgumentError, ~r/non-negative integer index/, fn ->
        ExVrp.Native.create_problem_data(model)
      end
    end

    test "raises for a fractional start depot", %{model: model, vehicle_type: vt} do
      assert_raise ArgumentError, ~r/non-negative integer index/, fn ->
        ExVrp.Native.create_problem_data(%{model | vehicle_types: [%{vt | start_depot: 0.5}]})
      end
    end
  end

  defp assert_error(model, fragment) do
    assert {:error, errors} = Model.validate(model)
    assert Enum.any?(errors, &String.contains?(&1, fragment)), inspect(errors)
  end
end
