defmodule ExVrp.ClientGroupTest do
  use ExUnit.Case, async: true

  alias ExVrp.ClientGroup

  describe "new/1" do
    test "creates group with default options" do
      group = ClientGroup.new()

      assert group.clients == []
      assert group.required == true
      assert group.mutually_exclusive == true
      assert group.name == ""
    end

    test "creates non-required group with mutually_exclusive true by default" do
      group = ClientGroup.new(required: false)

      assert group.required == false
      assert group.mutually_exclusive == true
    end

    test "creates group with custom name" do
      group = ClientGroup.new(name: "priority_customers")

      assert group.name == "priority_customers"
    end

    test "a group the solver cannot honour fails validation instead of solving as mutually exclusive" do
      {model, group} =
        ExVrp.Model.add_client_group(ExVrp.Model.add_depot(ExVrp.Model.new(), []), mutually_exclusive: false)

      model =
        1..3
        |> Enum.reduce(model, fn _client, acc ->
          ExVrp.Model.add_client(acc, delivery: [1], group: group, required: false, prize: 100)
        end)
        |> ExVrp.Model.add_vehicle_type(num_available: 1, capacity: [100])
        |> ExVrp.Model.set_euclidean_matrices(Enum.map(0..3, &{&1, 0}))

      assert {:error, reasons} = ExVrp.Model.validate(model)
      assert "Group 0 is not mutually exclusive; the solver supports only mutually exclusive groups" in reasons
    end
  end

  describe "add_client/2" do
    test "adds client index to group" do
      group = ClientGroup.new()

      group = ClientGroup.add_client(group, 5)
      assert group.clients == [5]

      group = ClientGroup.add_client(group, 10)
      assert group.clients == [10, 5]
    end

    test "preserves other group properties" do
      group = ClientGroup.new(required: false, name: "test")

      group = ClientGroup.add_client(group, 1)

      assert group.required == false
      assert group.mutually_exclusive == true
      assert group.name == "test"
    end
  end

  describe "clear/1" do
    test "removes all clients from group" do
      group =
        ClientGroup.new()
        |> ClientGroup.add_client(1)
        |> ClientGroup.add_client(2)
        |> ClientGroup.add_client(3)

      assert group.clients == [3, 2, 1]

      cleared = ClientGroup.clear(group)
      assert cleared.clients == []
    end

    test "preserves other group properties after clear" do
      group =
        [required: false, name: "priority"]
        |> ClientGroup.new()
        |> ClientGroup.add_client(1)
        |> ClientGroup.clear()

      assert group.required == false
      assert group.mutually_exclusive == true
      assert group.name == "priority"
    end

    test "clearing empty group is a no-op" do
      group = ClientGroup.new()
      cleared = ClientGroup.clear(group)

      assert cleared.clients == []
    end
  end
end
