defmodule Test.Support.BoundaryGenerators do
  @moduledoc """
  `StreamData.integer/1` samples a range uniformly, so on a wide range a bound almost
  never comes up, and several fields at their bounds at once never does. These
  generators pin each bound often enough that the corners get exercised.

  The same module as Zelo's `Test.Support.BoundaryGenerators`, so tests read alike in both.
  """

  import StreamData

  @doc "Either bound of `range` a third of the time, otherwise a uniform value inside it."
  def integer_with_bounds(first..last//1 = range) do
    frequency([{1, constant(first)}, {1, constant(last)}, {4, integer(range)}])
  end

  @doc """
  Every combination of each range's two bounds, as maps keyed like `ranges`. Sampling
  hits a given corner of `n` fields once in `6^n` runs, so check these alongside the
  property rather than hoping it finds them.
  """
  def corners(ranges) do
    Enum.reduce(ranges, [%{}], fn {key, first..last//1}, acc ->
      for corner <- acc, bound <- Enum.uniq([first, last]), do: Map.put(corner, key, bound)
    end)
  end
end
