defmodule ExVrp.Reference.LoadSegment do
  @moduledoc """
  The load segment of `c_src/ex_vrp/LoadSegment.h` in pure Elixir, field for field and branch
  for branch, so that Lynx can prove its laws in Lean and the NIF can be fuzzed against it.

  A segment is the tuple `{delivery, pickup, load, excess_load}` of the C++ fields. Elixir
  integers do not overflow where `int64_t` does, so the model agrees with the NIF only on
  segments whose arithmetic stays within 64 bits.
  """

  @type t :: {integer(), integer(), integer(), integer()}

  @spec new(integer(), integer(), integer(), integer()) :: t()
  def new(delivery, pickup, load, excess_load \\ 0), do: {delivery, pickup, load, excess_load}

  @spec merge(t(), t()) :: t()
  def merge({delivery, pickup, load, excess_load}, {next_delivery, next_pickup, next_load, next_excess_load}) do
    {delivery + next_delivery, pickup + next_pickup, max(load + next_delivery, next_load + pickup),
     excess_load + next_excess_load}
  end

  @spec excess_load(t(), integer()) :: integer()
  def excess_load({_delivery, _pickup, load, excess_load}, capacity), do: excess_load + max(load - capacity, 0)

  @spec finalise(t(), integer()) :: t()
  def finalise(segment, capacity), do: {0, 0, 0, excess_load(segment, capacity)}
end
