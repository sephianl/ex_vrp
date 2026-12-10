defmodule ExVrp.BreakPoolLawsTest do
  @moduledoc false
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.Breaks
  alias ExVrp.Client
  alias ExVrp.Model
  alias ExVrp.Rests

  laws "break pool" do
    cutoff_impls Enumerable, except: [List]
    cutoff &String.Chars.to_string/1
    cutoff &Kernel.inspect/1
    cutoff &Enum.EmptyError.exception/1
    cutoff &ArgumentError.exception/1
    cutoff Range
    termination_suffix &List.duplicate/3, ~LEAN"partial_fixpoint"

    postlude "break_pool_laws"

    law the_pool_appends_each_vehicles_breaks_then_its_rests(clients, vehicle_types),
      requires: is_list(clients) and counted?(vehicle_types),
      ensures:
        appended?(
          clients,
          Breaks.append_pool(pool_model(clients, vehicle_types)).clients,
          breaks(vehicle_types),
          rests(vehicle_types)
        ),
      proof: ~LEAN"""
      simp
      """
  end

  def pool_model(clients, vehicle_types), do: %Model{clients: clients, vehicle_types: vehicle_types}

  def counted?([vehicle_type | rest]) do
    case {vehicle_type.num_available, Breaks.per_vehicle(vehicle_type), Rests.per_vehicle(vehicle_type),
          length(vehicle_type.capacity)} do
      {available, breaks, rests, _dimensions}
      when is_integer(available) and available >= 0 and is_integer(breaks) and breaks >= 0 and is_integer(rests) and
             rests >= 0 ->
        counted?(rest)

      _uncounted ->
        false
    end
  end

  def counted?([]), do: true
  def counted?(_other), do: false

  def breaks([vehicle_type | rest]), do: vehicle_type.num_available * Breaks.per_vehicle(vehicle_type) + breaks(rest)
  def breaks([]), do: 0

  def rests([vehicle_type | rest]), do: vehicle_type.num_available * Rests.per_vehicle(vehicle_type) + rests(rest)
  def rests([]), do: 0

  def appended?([client | clients], [client | pooled], num_breaks, num_rests),
    do: appended?(clients, pooled, num_breaks, num_rests)

  def appended?([], pool, num_breaks, num_rests), do: pauses?(pool, num_breaks, num_rests)
  def appended?(_clients, _pooled, _num_breaks, _num_rests), do: false

  def pauses?([%Client{is_break: true, is_rest: false, required: false} | pool], num_breaks, num_rests)
      when num_breaks > 0,
      do: pauses?(pool, num_breaks - 1, num_rests)

  def pauses?([%Client{is_break: true, is_rest: true, required: false} | pool], 0, num_rests) when num_rests > 0,
    do: pauses?(pool, 0, num_rests - 1)

  def pauses?([], 0, 0), do: true
  def pauses?(_pool, _num_breaks, _num_rests), do: false
end
