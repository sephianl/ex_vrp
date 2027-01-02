defmodule ExVrp.Magnitudes do
  @moduledoc """
  Bounds the numbers in a model so that the solver's `int64_t` arithmetic cannot overflow.

  The release NIF is built without assertions, so a sum or product past `INT64_MAX` wraps
  around without a word: a time warp just past it comes out as a handful of seconds, and an
  overloaded route looks feasible. Rather than check every operation in the search,
  `ExVrp.Model.validate/1` refuses a model whose numbers could get there:

    * every finite number is at most `max_value/0`, 2^44: PyVRP's `MAX_VALUE`, which it and
      `ExVrp.Read` use for an arc no vehicle may take and a capacity without limit. Sums of
      fewer than 2^18 of them, as a route's loads, prizes and costs are, stay below 2^62;
    * the largest unit distance cost, times the largest distance, times one more than the
      number of stops (locations plus the break and rest pool), is at most
      `max_unit_cost_product/0`, 2^60; and so is the largest unit duration, overtime or
      extended drive cost times the largest time. A route's distance or duration is at most
      that many legs, services and waits, so its cost stays below 2^62.

  Every number it reads must be a non-negative integer: the NIF reads a float or another term as
  something it was not, and the C++ refuses a negative scalar with an `ArgumentError` from
  `to_problem_data/1` but checks a matrix only for its zero diagonal. A negative matrix cell
  would break the search's assumption that merging route segments only adds time and
  distance, so every matrix and override row is read here for its smallest cell as well as
  its largest (`ExVrp.Matrix.cell_range/1`). Only a limit (`@limits`: a latest time, a horizon, a maximum, a
  capacity) may be left without bound, as `:infinity` or `INT64_MAX`, which the NIF turns
  `:infinity` into and the C++ handles as its own case, or as `nil` where the field has no
  default; neither is bounded. Anything else at `INT64_MAX`, such as a cost or a matrix cell,
  is a number like any other and is bounded. So are the limits between breaks and on a duty
  (`@limits_read_as_numbers_in_elixir`): `ExVrp.Breaks` and `ExVrp.Rests` read only `:infinity`
  as no limit there, so at `INT64_MAX` they would size a break pool for a limit the C++ ignores.
  Penalties for infeasibility
  saturate in the C++ (`MAX_PENALTY`), so they need no bound here. Production data sits far
  below both bounds: its largest number is a prize near 2^34, and its largest unit cost
  product near 2^43.
  """

  alias ExVrp.Breaks
  alias ExVrp.Matrix
  alias ExVrp.Model
  alias ExVrp.Rests

  @max_value Bitwise.bsl(1, 44)
  @int64_max 9_223_372_036_854_775_807
  @max_unit_cost_product Bitwise.bsl(1, 60)

  @client_times [:service_duration, :tw_early, :tw_late, :release_time]
  @depot_times [:tw_early, :tw_late, :service_duration]
  @vehicle_type_times [
    :tw_early,
    :tw_late,
    :shift_duration,
    :max_drive,
    :max_drive_between_breaks,
    :break_duration,
    :max_work_between_breaks,
    :drive_carry_in,
    :work_carry_in,
    :work_after_end,
    :start_late,
    :max_duration,
    :overtime_start,
    :forbidden_windows
  ]
  @duty_rule_times [
    :rest_duration,
    :max_duty,
    :max_drive,
    :duty_carry_in,
    :drive_carry_in,
    :duty_after_end,
    :reduced_max_duty,
    :extended_max_drive
  ]
  @vehicle_type_distances [:max_distance, :max_distance_per_trip]
  @vehicle_type_time_unit_costs [:unit_duration_cost, :unit_overtime_cost]
  @vehicle_type_counts [:max_reloads]

  @limits [
    :tw_late,
    :shift_duration,
    :max_drive,
    :max_drive_between_breaks,
    :max_work_between_breaks,
    :start_late,
    :max_duration,
    :overtime_start,
    :max_duty,
    :reduced_max_duty,
    :extended_max_drive,
    :max_distance,
    :max_distance_per_trip,
    :capacity,
    :max_reloads
  ]
  @limits_read_as_numbers_in_elixir [
    :max_drive_between_breaks,
    :max_work_between_breaks,
    :max_duty,
    :reduced_max_duty,
    :extended_max_drive
  ]

  @doc "The largest finite number a model may hold."
  @spec max_value() :: pos_integer()
  def max_value, do: @max_value

  @doc "The largest a unit cost times a time or distance times the stops may be."
  @spec max_unit_cost_product() :: pos_integer()
  def max_unit_cost_product, do: @max_unit_cost_product

  @doc """
  Prepends an error for each bound the model breaks. It reads the numbers as the other checks
  of `ExVrp.Model.validate/1` leave them, so it only runs when those found nothing.
  """
  @spec validate([String.t()], Model.t()) :: [String.t()]
  def validate([], %Model{} = model) do
    distances = distances(model)
    times = times(model)
    distance_unit_costs = fields(model.vehicle_types, [:unit_distance_cost])
    time_unit_costs = time_unit_costs(model)
    counts = fields(model.vehicle_types, @vehicle_type_counts)
    named_values = Enum.concat([distances, times, loads(model), costs(model), distance_unit_costs, time_unit_costs])

    named_values
    |> Enum.concat(counts)
    |> malformed_names()
    |> bound_errors(
      %{
        named_values: named_values,
        distances: distances,
        times: times,
        distance_unit_costs: distance_unit_costs,
        time_unit_costs: time_unit_costs
      },
      model
    )
  end

  def validate(errors, %Model{}), do: errors

  defp bound_errors([], values, model) do
    stops = num_stops(model)

    Enum.concat([
      oversized_errors(bounded(values.named_values)),
      unit_cost_product_errors(
        "distance",
        largest(bounded(values.distance_unit_costs)),
        largest(bounded(values.distances)),
        stops
      ),
      unit_cost_product_errors("time", largest(bounded(values.time_unit_costs)), largest(bounded(values.times)), stops)
    ])
  end

  defp bound_errors(malformed, _values, _model),
    do: ["Values of #{inspect(malformed)} must be non-negative integers, or :infinity for a limit"]

  defp malformed_names(named_values) do
    named_values
    |> Enum.reject(fn {name, value} -> non_negative_integer?(value) or unbounded_limit?(name, value) end)
    |> Enum.map(fn {name, _value} -> name end)
    |> Enum.uniq()
  end

  defp bounded(named_values), do: Enum.reject(named_values, fn {name, value} -> unbounded_limit?(name, value) end)

  defp non_negative_integer?(value), do: is_integer(value) and value >= 0

  defp unbounded_limit?(name, @int64_max), do: name in @limits and name not in @limits_read_as_numbers_in_elixir
  defp unbounded_limit?(name, value), do: name in @limits and value in [:infinity, nil]

  defp oversized_errors(named_values) do
    named_values
    |> Enum.filter(fn {_name, value} -> value > @max_value end)
    |> Enum.map(fn {name, _value} -> name end)
    |> Enum.uniq()
    |> oversized_message()
  end

  defp oversized_message([]), do: []
  defp oversized_message(names), do: ["Values of #{inspect(names)} exceed 2^44 (#{@max_value})"]

  defp unit_cost_product_errors(_kind, unit_cost, amount, stops)
       when unit_cost * amount * (stops + 1) <= @max_unit_cost_product, do: []

  defp unit_cost_product_errors(kind, unit_cost, amount, stops) do
    [
      "Largest #{kind} unit cost #{unit_cost} times largest #{kind} #{amount} times #{stops + 1} " <>
        "exceeds 2^60 (#{@max_unit_cost_product})"
    ]
  end

  defp distances(model) do
    Enum.concat([
      fields(model.vehicle_types, @vehicle_type_distances),
      Enum.flat_map(model.distance_matrices, &named(:distance_matrices, Matrix.cell_range(&1))),
      Enum.flat_map(model.profiles, &override_row_cells(&1, :distances))
    ])
  end

  defp times(model) do
    Enum.concat([
      fields(model.clients, @client_times),
      fields(model.depots, @depot_times),
      fields(model.vehicle_types, @vehicle_type_times),
      model.vehicle_types |> nested(:duty_rule) |> fields(@duty_rule_times),
      model.vehicle_types |> nested(:extended_drive) |> fields([:start]),
      Enum.flat_map(model.duration_matrices, &named(:duration_matrices, Matrix.cell_range(&1))),
      Enum.flat_map(model.profiles, &override_row_cells(&1, :durations))
    ])
  end

  defp loads(model) do
    Enum.concat([
      fields(model.clients, [:delivery, :pickup]),
      fields(model.vehicle_types, [:capacity, :initial_load]),
      fields(model.shipments, [:amount])
    ])
  end

  defp costs(model) do
    Enum.concat([
      fields(model.clients, [:prize]),
      fields(model.depots, [:reload_cost]),
      fields(model.vehicle_types, [:fixed_cost]),
      fields(model.vehicle_locks, [:price]),
      named(:penalties, model.penalties)
    ])
  end

  defp time_unit_costs(model) do
    fields(model.vehicle_types, @vehicle_type_time_unit_costs) ++
      (model.vehicle_types |> nested(:extended_drive) |> fields([:unit_cost]))
  end

  defp override_row_cells(%{override_row: {_row, distances, _durations}}, :distances),
    do: named(:override_row, Matrix.cell_range([distances]))

  defp override_row_cells(%{override_row: {_row, _distances, durations}}, :durations),
    do: named(:override_row, Matrix.cell_range([durations]))

  defp override_row_cells(_profile, _kind), do: []

  defp num_stops(model) do
    pool = Enum.sum_by(model.vehicle_types, &(&1.num_available * (Breaks.per_vehicle(&1) + Rests.per_vehicle(&1))))
    length(model.depots) + length(model.clients) + pool
  end

  defp nested(structs, field), do: structs |> Enum.map(&Map.get(&1, field)) |> Enum.reject(&is_nil/1)

  defp fields(structs, keys),
    do: for(struct <- structs, key <- keys, pair <- named(key, Map.get(struct, key)), do: pair)

  defp named(name, values) when is_list(values), do: Enum.flat_map(values, &named(name, &1))
  defp named(name, {first, last}), do: named(name, [first, last])
  defp named(name, value), do: [{name, value}]

  defp largest(named_values), do: Enum.reduce(named_values, 0, fn {_name, value}, acc -> max(acc, value) end)
end
