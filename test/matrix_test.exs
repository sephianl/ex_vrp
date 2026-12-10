defmodule ExVrp.MatrixTest do
  @moduledoc """
  Tests for `ExVrp.Matrix` on the binary form's edge: a matrix with no locations.
  """
  use ExUnit.Case, async: true

  alias ExVrp.Matrix

  @tag timeout: 5_000
  test "padding an empty binary matrix returns the zero matrix of the padding" do
    assert Matrix.pad(<<>>, 2) == Matrix.from_lists([[0, 0], [0, 0]])
  end

  @tag timeout: 5_000
  test "an empty binary matrix has no rows" do
    assert Matrix.to_lists(<<>>) == []
  end
end
