defmodule ExVrp.MatrixTest do
  @moduledoc """
  Tests for `ExVrp.Matrix` on the binary form's edge, a matrix with no locations, and on
  `max_cell/1`, which reads a binary in the NIF.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Matrix

  @tag :nif_required
  test "the largest cell is the same in both forms" do
    rows = [[0, 5, -3], [7, 0, 2], [1, 9, 0]]
    assert Matrix.max_cell(rows) == 9
    assert Matrix.max_cell(Matrix.from_lists(rows)) == 9
    assert Matrix.max_cell(<<>>) == 0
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
