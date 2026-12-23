defmodule ExVrp.EU561Corpus.Fleet do
  @moduledoc """
  The trucks of an `ExVrp.EU561Corpus` week and the driving rules they run under.

  Each truck is its own vehicle type, as each driver's limits are their own. A truck leaves on
  Sunday evening and may stay out until Saturday evening, reloading at the depot if it must.

  The rule modes, from none to all of EU 561/2006:

  - `:none`: no breaks, no rests, no weekly driving cap.
  - `:breaks`: a 45 minute break per 4.5 hours of driving (art. 7) and the 56 hour weekly cap
    (art. 6(2)).
  - `:defaults`: breaks and duty periods of at most 13 hours, 9 of them driving, each followed by
    an 11 hour rest (art. 6(1), 8(2)).
  - `:reduced_rests`: as `:defaults`, but up to 3 periods may run to 15 hours (art. 8(4)).

  Costs come in a production planner's magnitude, small currency units per metre and second, an
  hour's driving worth 162 km and a truck 4,000 km. The magnitude matters, not only the ratios:
  a penalty saturates at a fixed cap (`MAX_PENALTY` in `CostEvaluator.h`), so at these costs
  the setup's max-penalty descent stops seeing time warp past about an hour per route, as it
  does on a real week; at costs 400 times smaller it never saturates and plans otherwise.
  """

  alias ExVrp.DutyRule
  alias ExVrp.Model
  alias ExVrp.VehicleType

  @type rule_mode :: :none | :breaks | :reduced_rests | :defaults

  @hour 3_600
  @horizon 144 * @hour
  @capacity 400
  @unit_distance_cost 400
  @unit_duration_cost 18_000
  @fixed_cost 4_000_000 * @unit_distance_cost

  @spec rule_modes() :: [rule_mode()]
  def rule_modes, do: [:none, :breaks, :reduced_rests, :defaults]

  @doc """
  Whether the solver this harness runs against has what `mode` needs. The CI A/B builds the
  base solver under this harness, and a solver from before reduced rests (0.28.0) has no
  `:reduced_max_duty` to set, so a run skips that mode on it instead of crashing.
  """
  @spec supported?(rule_mode()) :: boolean()
  def supported?(:reduced_rests), do: DutyRule |> struct() |> Map.has_key?(:reduced_max_duty)
  def supported?(_mode), do: true

  @doc "How long the week runs, from Sunday evening's departure."
  @spec horizon() :: pos_integer()
  def horizon, do: @horizon

  @spec unit_duration_cost() :: pos_integer()
  def unit_duration_cost, do: @unit_duration_cost

  @spec fixed_cost() :: pos_integer()
  def fixed_cost, do: @fixed_cost

  @doc "Adds `count` trucks, each its own vehicle type, under `:defaults`."
  @spec add_trucks(Model.t(), pos_integer()) :: Model.t()
  def add_trucks(model, count) do
    Enum.reduce(1..count, model, fn truck, model -> Model.add_vehicle_type(model, truck_fields(truck)) end)
  end

  defp truck_fields(truck) do
    [
      num_available: 1,
      capacity: [@capacity],
      fixed_cost: @fixed_cost,
      time_windows: [{0, @horizon}],
      shift_duration: @horizon - 1_800,
      max_drive: 56 * @hour,
      max_drive_between_breaks: 16_200,
      break_duration: 2_700,
      duty_rule: eu561_rule(),
      unit_distance_cost: @unit_distance_cost,
      unit_duration_cost: @unit_duration_cost,
      reload_depots: [0],
      name: "truck-#{truck}"
    ]
  end

  @doc "EU 561/2006's daily limits: 13 hours on duty, 9 of them driving, then an 11 hour rest."
  @spec eu561_rule() :: DutyRule.t()
  def eu561_rule, do: DutyRule.new(max_duty: 13 * @hour, max_drive: 9 * @hour, rest_duration: 11 * @hour)

  @doc "`model` with every vehicle type under `mode`."
  @spec with_rules(Model.t(), rule_mode()) :: Model.t()
  def with_rules(%Model{vehicle_types: vehicle_types} = model, mode),
    do: %{model | vehicle_types: Enum.map(vehicle_types, &vehicle_type_with_rules(&1, mode))}

  @spec vehicle_type_with_rules(VehicleType.t(), rule_mode()) :: VehicleType.t()
  def vehicle_type_with_rules(vehicle_type, :none),
    do: %{vehicle_type | duty_rule: nil, max_drive_between_breaks: :infinity, break_duration: 0, max_drive: :infinity}

  def vehicle_type_with_rules(vehicle_type, :breaks), do: %{vehicle_type | duty_rule: nil}
  def vehicle_type_with_rules(vehicle_type, :defaults), do: %{vehicle_type | duty_rule: eu561_rule()}

  def vehicle_type_with_rules(vehicle_type, :reduced_rests),
    do: %{vehicle_type | duty_rule: %{eu561_rule() | reduced_max_duty: 15 * @hour, max_reduced_rests: 3}}
end
