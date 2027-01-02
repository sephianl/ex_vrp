defmodule ExVrp.MatrixTest do
  @moduledoc """
  Tests for `ExVrp.Matrix` on the binary form's edge, a matrix with no locations, and on
  `cell_range/1`, which reads a binary in the NIF.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Matrix

  @tag :nif_required
  test "the cell range is the same in both forms" do
    rows = [[0, 5, -3], [7, 0, 2], [1, 9, 0]]
    assert Matrix.cell_range(rows) == {-3, 9}
    assert Matrix.cell_range(Matrix.from_lists(rows)) == {-3, 9}
    assert Matrix.cell_range(<<>>) == {0, 0}
    assert Matrix.cell_range([]) == {0, 0}
  end

  @tag :nif_required
  test "a matrix without a negative cell starts its range at 0" do
    rows = [[0, 5], [7, 0]]
    assert Matrix.cell_range(rows) == {0, 7}
    assert Matrix.cell_range(Matrix.from_lists(rows)) == {0, 7}
  end

  @tag timeout: 5_000
  test "padding an empty binary matrix returns the zero matrix of the padding" do
    assert Matrix.pad(<<>>, 2) == Matrix.from_lists([[0, 0], [0, 0]])
  end

  @tag timeout: 5_000
  test "an empty binary matrix has no rows" do
    assert Matrix.to_lists(<<>>) == []
  end
end
