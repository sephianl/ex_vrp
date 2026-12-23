defmodule ExVrp.VehicleType do
  @moduledoc """
  A class of interchangeable vehicles: how many there are, what they can carry,
  what they cost to run, and the limits they must respect.

  A vehicle type describes a *kind* of vehicle, not a single vehicle. Five
  identical vans are one vehicle type with `num_available: 5`. Add one to a
  model with `ExVrp.Model.add_vehicle_type/2`.

  Every limit is optional and defaults to `:infinity`, which constrains nothing.

  ## Routes and trips

  A **route** is one vehicle's whole working period: leave the start depot,
  visit clients, arrive at the end depot. A **trip** is one depot-to-depot leg
  of that route.

  Without `:reload_depots` a route is exactly one trip. With them, the vehicle
  can return to a depot mid-route to empty out or refill, and each such stop
  starts a new trip:

      depot ──trip 1──▶ reload ──trip 2──▶ reload ──trip 3──▶ depot
            clients            clients            clients

  Count them with `ExVrp.Route.num_trips/1`.

  ## What bounds what

  Each option bounds either the whole route or a single trip:

  | Option                   | Bounds          | Measures                               |
  | ------------------------ | --------------- | -------------------------------------- |
  | `:max_distance`          | the whole route | distance, summed over every trip       |
  | `:max_distance_per_trip` | one trip        | distance, reset at every reload        |
  | `:max_drive`             | the whole route | travel only, no service or waiting     |
  | `:extended_drive`        | the whole route | travel past its start is priced        |
  | `:max_drive_between_breaks` | between breaks | travel only, reset at every break   |
  | `:max_work_between_breaks`  | between breaks | travel and service, reset likewise  |
  | `:shift_duration`        | the whole route | elapsed time, idle included            |
  | `:max_duration`          | the whole route | elapsed time, idle included (hard cap) |
  | `:overtime_start`        | the whole route | clock time past the contracted end     |
  | `:max_reloads`           | the whole route | number of reloads, so trips - 1        |
  | `:capacity`              | one trip        | load carried, reset at every reload    |
  | `:time_windows`          | the whole route | when the vehicle may be on the road    |

  Without `:reload_depots` every row means the same thing.

  ## The two distance caps

  `:max_distance` bounds the route, summed over every trip — a vehicle that
  cannot refuel anywhere. `:max_distance_per_trip` bounds each trip and resets
  at every reload — a vehicle that refuels at the depot, so each trip starts
  with a full tank. They are independent: set either, both, or neither.

      iex> diesel = ExVrp.VehicleType.new(num_available: 1, capacity: [100], max_distance: 250_000)
      iex> electric = ExVrp.VehicleType.new(num_available: 1, capacity: [100], max_distance_per_trip: 250_000)
      iex> {diesel.max_distance, diesel.max_distance_per_trip}
      {250_000, :infinity}
      iex> {electric.max_distance, electric.max_distance_per_trip}
      {:infinity, 250_000}

  A vehicle that drives 140km, reloads, then drives another 120km breaches
  `max_distance: 250_000` by 10km, but satisfies
  `max_distance_per_trip: 250_000` — neither trip exceeded 250km on its own.

  Both violations are penalised at the same rate and reported together by
  `ExVrp.Route.excess_distance/1`, which does not say which cap was breached.
  A cap set too tight does not shorten routes: the solution is rejected and the
  vehicle drops out of the plan.

  ## Duration

  `:shift_duration` is the nominal shift, and the baseline for duration-based
  overtime. `:max_duration` is a hard ceiling that defaults to
  `:shift_duration`; raise it to allow overtime. `:overtime_start` marks a
  clock time after which work counts as overtime.

  Setting only `:shift_duration` therefore makes it the hard cap too, and
  overtime can never occur:

      iex> ExVrp.VehicleType.new(num_available: 1, capacity: [10], shift_duration: 480).max_duration
      480
      iex> ExVrp.VehicleType.new(num_available: 1, capacity: [10], shift_duration: 480, max_duration: 540).max_duration
      540

  The second allows up to 60 of overtime, each unit priced at
  `:unit_overtime_cost`; past 540 the route is infeasible.

  These three measure *elapsed* time from route start to route end, so waiting
  for a customer's window to open counts against them like driving does. There
  is no per-trip duration cap: a second trip spends the same budget as the
  first. For time actually worked:

      ExVrp.Route.travel_duration(route) + ExVrp.Route.service_duration(route)

  Not `duration - wait_duration`: that also counts break time.

  ## Driving time

  `:max_drive` caps how long the vehicle is actually moving: the travel time of
  every edge on the route, from the duration matrix, summed over all trips.
  Service, waiting for a window to open and reload time do not count, which
  the elapsed-time caps above cannot express. A route that drives 300 but
  waits 600 in between has an elapsed duration of 900:

  | Cap                 | Measures | Verdict    |
  | ------------------- | -------- | ---------- |
  | `max_duration: 500` | 900      | infeasible |
  | `max_drive: 500`    | 300      | feasible   |

  It does not reset at reloads, and there is no per-trip variant: a second
  trip drives on the same budget as the first. Two trips of 80 each breach
  `max_drive: 120`, though neither does on its own.

  A route that drives past the cap is infeasible. The excess is added to its
  time warp, so the search avoids it like a late arrival: it moves clients to
  another vehicle, or leaves optional ones unplanned. Unlike a late arrival it
  is not a delay — `ExVrp.Route.end_time/1`, overtime and trip boundaries are
  computed as if the cap were not there. Read it back per route or in total;
  both are part of `time_warp/1`:

      ExVrp.Route.drive_excess(route)
      ExVrp.Solution.drive_excess(solution)

  ### Priced driving below the cap

  An `ExVrp.ExtendedDrive` as `:extended_drive` marks a travel duration past
  which driving is allowed but costs: every unit of travel beyond its
  `:start` adds its `:unit_cost` to the route's `ExVrp.Route.duration_cost/1`.
  `:max_drive` stays the hard cap above it. This models a limit the law lets
  a driver exceed now and then, such as a 9-hour driving day that may run to
  10 hours twice a week: the solver uses the extra hour only where it is
  worth its price.

      iex> vt = ExVrp.VehicleType.new(num_available: 1, capacity: [10],
      ...>   max_drive: 600, extended_drive: ExVrp.ExtendedDrive.new(start: 540, unit_cost: 20))
      iex> {vt.extended_drive.start, vt.max_drive}
      {540, 600}

  A route that drives 570 pays `30 * 20` on top of its duration cost and stays
  feasible; one that drives 610 pays for all 70 past the start, the 10 over
  `:max_drive` included, and is infeasible by 10. A start at or above
  `:max_drive` could only price infeasible routes, so `ExVrp.Model.validate/1`
  rejects it.

  ## Breaks

  `:max_drive_between_breaks` and `:max_work_between_breaks` cap what a
  vehicle does between two breaks, and `:break_duration` is how long each
  break lasts. Set `:break_duration` together with at least one of the two.
  The solver then places the breaks itself: the model adds a pool of break
  clients that never show up in `visits`, schedules, `num_clients` or
  `unassigned`.

  The drive clock counts travel; the work clock counts travel plus client and
  reload service. Waiting counts toward neither, and every break resets both.
  A break is taken along its leg as late as the clocks allow, once one reaches
  its limit or at the leg's end, never inside service. Where along the leg it
  falls moves no arrival, so the schedule reports it where the leg begins.

      iex> vt = ExVrp.VehicleType.new(num_available: 1, capacity: [10],
      ...>   break_duration: 30, max_drive_between_breaks: 240)
      iex> {vt.break_duration, vt.max_drive_between_breaks, vt.max_work_between_breaks}
      {30, 240, :infinity}

  A break the vehicle can take while it would wait anyway shortens that wait
  instead of lengthening the route. Break time is part of
  `ExVrp.Route.duration/1`, but not of `wait_duration/1`.

  A clock left past its limit is infeasible: the excess counts as time warp,
  reported by `ExVrp.Route.clock_excess/1` (drive) and
  `ExVrp.Route.work_clock_excess/1`. Like `drive_excess/1`, it never moves
  `end_time/1`.

  ## Rests

  `:duty_rule` takes an `ExVrp.DutyRule`: how long a duty period, the time
  between two rests, may last and how much of it may be driving, and how long
  each rest lasts. Set it on a vehicle type with a break limit: rests are
  placed by the same pass as breaks, and a rest resets both break clocks. The
  model then adds a pool of rest clients, which show up only in
  `ExVrp.Route.breaks/1`, with `rest?: true`.

      iex> vt = ExVrp.VehicleType.new(num_available: 1, capacity: [10],
      ...>   break_duration: 45, max_drive_between_breaks: 270,
      ...>   duty_rule: ExVrp.DutyRule.new(max_duty: 780, max_drive: 540, rest_duration: 660))
      iex> {vt.duty_rule.max_duty, vt.duty_rule.max_drive}
      {780, 540}

  A period left past either limit is infeasible: the excess counts as time
  warp, reported by `ExVrp.Route.duty_excess/1`, and never moves `end_time/1`.
  `:max_drive` still bounds the whole route. Up to the rule's
  `:max_reduced_rests` periods that end at a rest may run to its
  `:reduced_max_duty` instead, and up to its `:max_extended_drives` periods
  may drive to its `:extended_max_drive` (`ExVrp.DutyRule`).

  ## Time windows

  `:time_windows` takes `{start, end}` tuples and is the only supported way to
  set when a vehicle may be on the road. `new/1` merges overlapping and
  adjacent windows, then derives `:tw_early`, `:tw_late`, and
  `:forbidden_windows` from the result. Setting those three directly raises —
  see `new/1`.

  All values are integers in your matrices' own units; the solver does not
  interpret them.
  """

  alias ExVrp.DutyRule
  alias ExVrp.ExtendedDrive

  @type t :: %__MODULE__{
          num_available: pos_integer(),
          start_depot: non_neg_integer(),
          end_depot: non_neg_integer(),
          capacity: [non_neg_integer()],
          fixed_cost: non_neg_integer(),
          tw_early: non_neg_integer(),
          tw_late: non_neg_integer() | :infinity,
          shift_duration: non_neg_integer() | :infinity,
          max_distance: non_neg_integer() | :infinity,
          max_distance_per_trip: non_neg_integer() | :infinity,
          max_drive: non_neg_integer() | :infinity,
          extended_drive: ExtendedDrive.t() | nil,
          max_drive_between_breaks: pos_integer() | :infinity,
          break_duration: non_neg_integer(),
          max_work_between_breaks: pos_integer() | :infinity,
          drive_carry_in: non_neg_integer(),
          work_carry_in: non_neg_integer(),
          work_after_end: non_neg_integer(),
          duty_rule: DutyRule.t() | nil,
          unit_distance_cost: non_neg_integer(),
          unit_duration_cost: non_neg_integer(),
          profile: non_neg_integer(),
          start_late: non_neg_integer() | nil,
          max_duration: non_neg_integer() | :infinity,
          unit_overtime_cost: non_neg_integer(),
          overtime_start: non_neg_integer() | :infinity,
          reload_depots: [non_neg_integer()],
          max_reloads: non_neg_integer() | :infinity,
          initial_load: [non_neg_integer()],
          name: String.t(),
          forbidden_windows: [{non_neg_integer(), non_neg_integer()}]
        }

  @enforce_keys [:num_available, :capacity]
  defstruct [
    :num_available,
    :capacity,
    start_depot: 0,
    end_depot: 0,
    fixed_cost: 0,
    tw_early: 0,
    tw_late: :infinity,
    shift_duration: :infinity,
    max_distance: :infinity,
    max_distance_per_trip: :infinity,
    max_drive: :infinity,
    extended_drive: nil,
    max_drive_between_breaks: :infinity,
    break_duration: 0,
    max_work_between_breaks: :infinity,
    drive_carry_in: 0,
    work_carry_in: 0,
    work_after_end: 0,
    duty_rule: nil,
    unit_distance_cost: 1,
    unit_duration_cost: 0,
    profile: 0,
    start_late: nil,
    max_duration: nil,
    unit_overtime_cost: 0,
    overtime_start: :infinity,
    reload_depots: [],
    max_reloads: :infinity,
    initial_load: [],
    name: "",
    forbidden_windows: []
  ]

  @doc """
  Creates a new vehicle type.

  `ExVrp.Model.add_vehicle_type/2` calls this and adds the result to a model in
  one step.

  Whether a limit bounds the whole route or a single trip is in
  [What bounds what](#module-what-bounds-what).

  ## Required Options

  - `:num_available` - Number of vehicles of this type available
  - `:capacity` - List of capacity values per dimension

  ## Optional Options

  - `:time_windows` - List of `{start, end}` tuples representing operating windows
    (default: `[{0, :infinity}]`). Overlapping/adjacent windows are merged automatically.
    Example: `[{0, 500}, {600, 1000}]` becomes `tw_early: 0, tw_late: 1000,
    forbidden_windows: [{500, 600}]`.
  - `:start_depot` - Index of starting depot (default: `0`)
  - `:end_depot` - Index of ending depot (default: `0`)
  - `:fixed_cost` - Charged once for each vehicle of this type that drives a route,
    however many trips that route makes; an unused vehicle costs nothing (default: `0`).
    This is how to ask for fewer vehicles: the solver opens another one only when it saves
    more distance and duration cost than this
  - `:shift_duration` - Nominal maximum duration of the **whole route**, and the
    baseline duration-based overtime is measured against (default: `:infinity`).
    Elapsed, not worked — see the scope table above
  - `:max_distance` - Maximum distance of the **whole route**, summed over every
    trip (default: `:infinity`). Reloading buys no extra range, so this models a
    vehicle that never refuels or recharges on the road
  - `:max_distance_per_trip` - Maximum distance of **one trip**, reset at every
    reload depot (default: `:infinity`). Models a vehicle that refuels or
    recharges each time it reloads, so every trip starts with a full tank.
    Independent of `:max_distance` — set either, both, or neither
  - `:max_drive` - Maximum **travel** duration of the whole route, across trips
    (default: `:infinity`). Service, waiting and reload time do not count.
    Excess counts as time warp and is reported by `ExVrp.Route.drive_excess/1`
    — see "Driving time" above
  - `:extended_drive` - An `ExVrp.ExtendedDrive`: travel of the whole route
    past its `:start` costs its `:unit_cost` per unit (default: `nil`,
    nothing priced) — see "Priced driving below the cap" above
  - `:max_drive_between_breaks` - Maximum travel between two breaks (default:
    `:infinity`) — see "Breaks" above
  - `:max_work_between_breaks` - Maximum work, travel plus client and reload
    service, between two breaks (default: `:infinity`)
  - `:break_duration` - How long each break lasts (default: `0`). Set it
    exactly when at least one of the two limits above is set
  - `:drive_carry_in` / `:work_carry_in` - Driving / work since the last break
    before the route starts, added to its first stretch (default: `0`)
  - `:work_after_end` - Work after the route ends (the last unload), added to
    its last stretch (default: `0`)
  - `:duty_rule` - An `ExVrp.DutyRule` limiting each duty period between two
    rests (default: `nil`, no rests) — see "Rests" above
  - `:unit_distance_cost` - Cost per unit distance (default: `1`)
  - `:unit_duration_cost` - Cost per unit time (default: `0`)
  - `:profile` - Index of distance/duration matrix to use (default: `0`)
  - `:start_late` - Latest time the route may start (default: `nil`, the end of the first
    time window). Set it to the start of the window to start the route right away, so time
    spent before the first stop counts in the route's duration: a vehicle already on the road
    cannot wait at its position at no cost
  - `:max_duration` - Hard maximum route duration, independent of `:shift_duration`
    but defaulting to it, i.e. a route may not run longer than its nominal shift
    unless you say otherwise. Measures **elapsed** time from route start to route
    end, so idle time between stops counts against it; it is not a cap on time
    worked. `new/1` resolves the default, so the struct always carries a concrete
    value
  - `:unit_overtime_cost` - Cost per unit of overtime (default: `0`)
  - `:overtime_start` - Clock time after which work counts as overtime, on the same
    axis as `:time_windows` (default: `:infinity`). When set, overtime is
    `max(0, route_end - overtime_start)` — time worked past the contracted end,
    regardless of how long the route itself took. When left at `:infinity`,
    overtime is `max(0, duration - shift_duration)` instead — which only ever
    exceeds zero if `:max_duration` was raised above `:shift_duration`.
  - `:reload_depots` - List of depot indices where vehicle can reload (default: `[]`)
  - `:max_reloads` - Maximum number of reloads per route (default: `:infinity`)
  - `:initial_load` - Initial load per dimension (default: `[]`)
  - `:name` - Vehicle type name (default: `""`)

  ## Raises

  - `ArgumentError` if `:time_windows` contains invalid tuples (start >= end or negative start)
  - `ArgumentError` if `:time_windows` is an empty list
  - `ArgumentError` if legacy options `:tw_early`, `:tw_late`, or `:forbidden_windows` are passed

  ## Examples

      iex> vt = ExVrp.VehicleType.new(num_available: 3, capacity: [100, 50], time_windows: [{0, 28_800}])
      iex> {vt.num_available, vt.capacity, vt.tw_early, vt.tw_late}
      {3, [100, 50], 0, 28_800}

  Gaps between windows become forbidden windows:

      iex> vt = ExVrp.VehicleType.new(num_available: 2, capacity: [100], time_windows: [{0, 500}, {600, 1000}])
      iex> {vt.tw_early, vt.tw_late, vt.forbidden_windows}
      {0, 1000, [{500, 600}]}

  Passing the derived fields directly is an error:

      iex> ExVrp.VehicleType.new(num_available: 1, capacity: [10], tw_early: 5)
      ** (ArgumentError) [:tw_early] cannot be set directly, use :time_windows instead

  """
  @spec new(keyword()) :: t()
  def new(opts) do
    validate_no_legacy_options!(opts)
    {time_windows, rest} = Keyword.pop(opts, :time_windows, [{0, :infinity}])

    validate_time_windows!(time_windows)

    {windows, {_first_unused, tw_late}} =
      time_windows
      |> Enum.sort_by(fn {s, _end} -> s end)
      |> merge_windows()

    [{tw_early, _early_end} | _rest] = windows

    forbidden =
      windows
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [{_s, gap_start}, {gap_end, _e}] -> {gap_start, gap_end} end)

    struct!(
      __MODULE__,
      Keyword.merge(rest,
        tw_early: tw_early,
        tw_late: tw_late,
        max_duration: resolve_max_duration(rest),
        forbidden_windows: forbidden
      )
    )
  end

  @doc "Whether the vehicle type limits driving or work between breaks, so its routes take breaks."
  @spec break_limits?(t()) :: boolean()
  def break_limits?(%__MODULE__{max_drive_between_breaks: :infinity, max_work_between_breaks: :infinity}), do: false
  def break_limits?(%__MODULE__{}), do: true

  defp resolve_max_duration(opts) do
    defaults = %__MODULE__{num_available: 1, capacity: []}

    Keyword.get(opts, :max_duration) ||
      Keyword.get(opts, :shift_duration, defaults.shift_duration)
  end

  defp validate_no_legacy_options!(opts) do
    legacy = [:tw_early, :tw_late, :forbidden_windows]

    found = Enum.filter(legacy, &Keyword.has_key?(opts, &1))

    if found != [] do
      raise ArgumentError,
            "#{inspect(found)} cannot be set directly, use :time_windows instead"
    end
  end

  defp validate_time_windows!(time_windows) do
    if time_windows == [] do
      raise ArgumentError, ":time_windows must be a non-empty list of {start, end} tuples"
    end

    Enum.each(time_windows, fn
      {s, :infinity} when is_integer(s) and s >= 0 ->
        :ok

      {s, e} when is_integer(s) and is_integer(e) and s >= 0 and e > s ->
        :ok

      other ->
        raise ArgumentError,
              "invalid time window: #{inspect(other)}, expected {start, end} where start >= 0 and end > start"
    end)
  end

  defp merge_windows([]), do: {[], nil}

  defp merge_windows([first | rest]) do
    [last | _tail] =
      reversed =
      Enum.reduce(rest, [first], fn {s, e}, [{cs, ce} | tail] ->
        if lte(s, ce) do
          [{cs, max_end(ce, e)} | tail]
        else
          [{s, e}, {cs, ce} | tail]
        end
      end)

    {Enum.reverse(reversed), last}
  end

  defp lte(_s, :infinity), do: true
  defp lte(s, ce), do: s <= ce

  defp max_end(:infinity, _other), do: :infinity
  defp max_end(_other, :infinity), do: :infinity
  defp max_end(a, b), do: max(a, b)
end
