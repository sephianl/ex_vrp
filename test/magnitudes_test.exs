defmodule ExVrp.MagnitudesTest do
  @moduledoc """
  `ExVrp.Model.validate/1` refuses numbers large enough that the solver's int64 sums or
  products could overflow, which the release NIF would let wrap around without a word, and
  accepts production-sized ones.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Magnitudes
  alias ExVrp.Matrix
  alias ExVrp.Model

  @moduletag :nif_required

  setup do
    model =
      Model.new()
      |> Model.add_depot([])
      |> Model.add_vehicle_type(num_available: 2, capacity: [3_000_000], unit_duration_cost: 27_778)
      |> Model.add_client(delivery: [505_100], prize: 11_111_000_000, tw_early: 21_600, tw_late: 86_399)
      |> Model.add_client(delivery: [1], service_duration: 600)
      |> Model.set_distance_matrices([Matrix.from_lists([[0, 360_888, 1], [360_888, 0, 1], [1, 1, 0]])])
      |> Model.set_duration_matrices([[[0, 14_854, 1], [14_854, 0, 1], [1, 1, 0]]])

    %{model: model, vehicle_type: hd(model.vehicle_types), clients: model.clients}
  end

  test "production-sized numbers pass", %{model: model} do
    assert Model.validate(model) == :ok
  end

  test "infinite limits are not bounded, as :infinity or INT64_MAX", %{model: model, vehicle_type: vt} do
    vt = %{vt | shift_duration: :infinity, max_distance: :infinity, capacity: [9_223_372_036_854_775_807]}
    assert Model.validate(%{model | vehicle_types: [vt]}) == :ok
  end

  test "PyVRP's MAX_VALUE, 2^44, passes for a forbidden arc", %{model: model} do
    matrix = Matrix.from_lists([[0, Magnitudes.max_value(), 1], [1, 0, 1], [1, 1, 0]])
    assert Model.validate(%{model | distance_matrices: [matrix]}) == :ok
  end

  test "a prize, load or time window past 2^44 is refused", %{model: model, clients: [first, second]} do
    huge = Magnitudes.max_value() + 1

    for client <- [%{first | prize: huge}, %{first | delivery: [huge]}, %{first | tw_late: huge}] do
      assert_error(%{model | clients: [client, second]}, "exceed 2^44")
    end
  end

  test "a matrix cell past 2^44 is refused, in binary form too", %{model: model} do
    huge = Magnitudes.max_value() + 1
    matrix = Matrix.from_lists([[0, huge, 1], [1, 0, 1], [1, 1, 0]])

    assert_error(%{model | distance_matrices: [matrix]}, ":distance_matrices")
  end

  test "a negative matrix cell is refused, in either form and in an override row", %{model: model} do
    rows = [[0, -1, 1], [1, 0, 1], [1, 1, 0]]

    assert_error(%{model | distance_matrices: [rows]}, ":distance_matrices")
    assert_error(%{model | duration_matrices: [Matrix.from_lists(rows)]}, ":duration_matrices")

    override = Model.set_profiles(model, [%{matrix: 0, override_row: {0, [0, -5, 1], [0, 1, 1]}}])
    assert_error(override, ":override_row")
  end

  test "a unit cost that could overflow a route's cost is refused", %{model: model, vehicle_type: vt} do
    assert_error(%{model | vehicle_types: [%{vt | unit_distance_cost: Magnitudes.max_value()}]}, "exceeds 2^60")
    assert_error(%{model | vehicle_types: [%{vt | unit_duration_cost: Magnitudes.max_value()}]}, "exceeds 2^60")
  end

  test "a negative, fractional or non-number amount is refused, not raised on by the NIF", ctx do
    %{model: model, vehicle_type: vt, clients: [first, second]} = ctx

    for value <- [-1, 1.5, :soon, "5"] do
      assert_error(%{model | vehicle_types: [%{vt | fixed_cost: value}]}, "must be non-negative integers")
      assert_error(%{model | vehicle_types: [%{vt | max_duration: value}]}, "must be non-negative integers")
      assert_error(%{model | clients: [%{first | prize: value}, second]}, "must be non-negative integers")
    end
  end

  test "INT64_MAX leaves a limit open, but is a number like any other for a cost or a cell", ctx do
    %{model: model, vehicle_type: vt} = ctx
    int_max = 9_223_372_036_854_775_807

    assert Model.validate(%{model | vehicle_types: [%{vt | max_duration: int_max}]}) == :ok
    assert_error(%{model | vehicle_types: [%{vt | unit_overtime_cost: int_max}]}, "exceed 2^44")
    assert_error(Model.set_penalties(model, [[0, int_max, 0]]), "exceed 2^44")

    assert_error(
      %{model | distance_matrices: [Matrix.from_lists([[0, int_max, 1], [1, 0, 1], [1, 1, 0]])]},
      "exceed 2^44"
    )
  end

  test "a limit between breaks at INT64_MAX is refused, as ExVrp.Breaks would read it as a limit", ctx do
    %{model: model, vehicle_type: vt} = ctx
    vt = %{vt | max_drive_between_breaks: 9_223_372_036_854_775_807, break_duration: 1, max_drive: 100}
    assert_error(%{model | vehicle_types: [vt]}, "exceed 2^44")
  end

  defp assert_error(model, fragment) do
    assert {:error, errors} = Model.validate(model)
    assert Enum.any?(errors, &String.contains?(&1, fragment)), inspect(errors)
  end
end
