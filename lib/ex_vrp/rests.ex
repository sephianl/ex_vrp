defmodule ExVrp.Rests do
  @moduledoc """
  The model side of rests: validating a vehicle type's `ExVrp.DutyRule`, and
  how many rest clients `ExVrp.Breaks.append_pool/1` adds for it.

  A rest is a break client, so it rides in the same pool, after the breaks.
  Each vehicle gets as many rests as its `:shift_duration` can hold back to
  back, and one more: a period cut short by its driving, or a rest placed
  early, needs more of them than full periods would. A vehicle type without a
  shift takes the cap.
  """

  import ExVrp.VehicleTypeCheck, only: [add_invalid: 4, positive_or_infinity?: 1, non_negative_integer?: 1, exceeds?: 2]

  alias ExVrp.DutyRule
  alias ExVrp.Model
  alias ExVrp.VehicleType

  @max_rests_per_vehicle 14

  @doc """
  Adds an error for each vehicle type whose duty rule cannot work: a rule
  that is not an `ExVrp.DutyRule`, a limit that is not positive, a rest
  duration or carry that is not a non-negative integer, a limit without a rest
  duration or a break limit, or a carry that alone overruns its limit, which
  no rest can fix.
  """
  @spec validate([String.t()], Model.t()) :: [String.t()]
  def validate(errors, %Model{vehicle_types: vehicle_types}) do
    errors
    |> add_invalid(vehicle_types, &not_a_duty_rule?/1, not_a_duty_rule_message())
    |> add_invalid(vehicle_types, &non_positive_limit?/1, non_positive_limit_message())
    |> add_invalid(vehicle_types, &non_integer_duration?/1, non_integer_duration_message())
    |> add_invalid(vehicle_types, &half_configured?/1, half_configured_message())
    |> add_invalid(vehicle_types, &carry_overruns?/1, carry_overruns_message())
    |> add_invalid(vehicle_types, &invalid_reduced_rests?/1, invalid_reduced_rests_message())
  end

  @doc "How many rest clients the pool holds for one vehicle of this type."
  @spec per_vehicle(VehicleType.t()) :: non_neg_integer()
  def per_vehicle(%VehicleType{duty_rule: rule, shift_duration: shift}),
    do: rests_for(DutyRule.limits?(rule), shift, rule)

  defp rests_for(false, _shift, _rule), do: 0
  defp rests_for(true, :infinity, _rule), do: @max_rests_per_vehicle
  defp rests_for(true, _shift, %DutyRule{rest_duration: rest}) when rest <= 0, do: @max_rests_per_vehicle

  defp rests_for(true, shift, %DutyRule{rest_duration: rest}), do: min(div(shift, rest) + 1, @max_rests_per_vehicle)

  defp not_a_duty_rule_message, do: "Vehicle type duty_rule must be nil or an ExVrp.DutyRule"

  defp non_positive_limit_message, do: "Vehicle type duty_rule max_duty and max_drive must be positive or :infinity"

  defp non_integer_duration_message do
    "Vehicle type duty_rule rest_duration, duty_carry_in, drive_carry_in and duty_after_end " <>
      "must be non-negative integers"
  end

  defp half_configured_message do
    "Vehicle type duty_rule with a limit needs a positive rest_duration and " <>
      "max_drive_between_breaks or max_work_between_breaks"
  end

  defp carry_overruns_message,
    do: "Vehicle type duty_rule duty_carry_in, drive_carry_in or duty_after_end exceeds its limit"

  defp invalid_reduced_rests_message do
    "Vehicle type duty_rule max_reduced_rests must be an integer in 0..3, and reduced_max_duty nil, " <>
      ":infinity or an integer at least max_duty"
  end

  @doc "Whether `:duty_rule` is neither `nil` nor an `ExVrp.DutyRule`."
  @spec not_a_duty_rule?(VehicleType.t()) :: boolean()
  def not_a_duty_rule?(%VehicleType{duty_rule: nil}), do: false
  def not_a_duty_rule?(%VehicleType{duty_rule: rule}), do: not is_struct(rule, DutyRule)

  @doc "Whether the duty rule's `:max_duty` or `:max_drive` is neither a positive integer nor `:infinity`."
  @spec non_positive_limit?(VehicleType.t()) :: boolean()
  def non_positive_limit?(%VehicleType{duty_rule: %DutyRule{max_duty: duty, max_drive: drive}}),
    do: not positive_or_infinity?(duty) or not positive_or_infinity?(drive)

  def non_positive_limit?(_vehicle_type), do: false

  @doc "Whether the duty rule's rest duration or a carry is not a non-negative integer."
  @spec non_integer_duration?(VehicleType.t()) :: boolean()
  def non_integer_duration?(%VehicleType{duty_rule: %DutyRule{} = rule}) do
    not Enum.all?(
      [rule.rest_duration, rule.duty_carry_in, rule.drive_carry_in, rule.duty_after_end],
      &non_negative_integer?/1
    )
  end

  def non_integer_duration?(_vehicle_type), do: false

  @doc "Whether the duty rule has a limit but no positive rest duration or no limit between breaks."
  @spec half_configured?(VehicleType.t()) :: boolean()
  def half_configured?(%VehicleType{duty_rule: %DutyRule{rest_duration: rest} = rule} = vehicle_type),
    do: DutyRule.limits?(rule) and not (rest > 0 and VehicleType.break_limits?(vehicle_type))

  def half_configured?(_vehicle_type), do: false

  @doc "Whether a carry of the duty rule alone overruns its finite limit."
  @spec carry_overruns?(VehicleType.t()) :: boolean()
  def carry_overruns?(%VehicleType{duty_rule: %DutyRule{} = rule}) do
    exceeds?(rule.duty_carry_in, rule.max_duty) or
      exceeds?(rule.duty_after_end, rule.max_duty) or
      exceeds?(rule.drive_carry_in, rule.max_drive)
  end

  def carry_overruns?(_vehicle_type), do: false

  @doc """
  Whether the duty rule's `:max_reduced_rests` is not an integer in 0..3, or its
  `:reduced_max_duty` is neither `nil` nor a limit at least `:max_duty`.
  """
  @spec invalid_reduced_rests?(VehicleType.t()) :: boolean()
  def invalid_reduced_rests?(%VehicleType{duty_rule: %DutyRule{max_reduced_rests: count} = rule}) do
    count not in 0..3 or invalid_reduced_max_duty?(rule.reduced_max_duty, rule.max_duty)
  end

  def invalid_reduced_rests?(_vehicle_type), do: false

  defp invalid_reduced_max_duty?(nil, _max_duty), do: false
  defp invalid_reduced_max_duty?(:infinity, _max_duty), do: false
  defp invalid_reduced_max_duty?(_reduced, :infinity), do: true
  defp invalid_reduced_max_duty?(reduced, max_duty) when is_integer(reduced), do: reduced < max_duty
  defp invalid_reduced_max_duty?(_reduced, _max_duty), do: true
end
