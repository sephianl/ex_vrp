defmodule ExVrp.Route do
  @moduledoc """
  Represents a single route in a VRP solution.

  A route is a sequence of client visits performed by one vehicle,
  starting and ending at designated depots.

  ## PyVRP Parity

  This module provides the same interface as PyVRP's Route class.
  Methods like `distance/1`, `duration/1`, etc. require the route
  to have a `solution_ref` and `route_idx` set. Use `Solution.route/2`
  or `Solution.routes/1` to get Route structs with proper context.

  ## Example

      {:ok, result} = Solver.solve(model)
      [route | _] = Solution.routes(result.best)

      # Now you can call route methods
      Route.distance(route)
      Route.feasible?(route)

  """

  alias ExVrp.Native

  @type t :: %__MODULE__{
          visits: [non_neg_integer()],
          vehicle_type: non_neg_integer(),
          start_depot: non_neg_integer(),
          end_depot: non_neg_integer(),
          trips: [ExVrp.Trip.t()],
          solution_ref: reference() | nil,
          route_idx: non_neg_integer() | nil
        }

  defstruct visits: [],
            vehicle_type: 0,
            start_depot: 0,
            end_depot: 0,
            trips: [],
            solution_ref: nil,
            route_idx: nil

  # ---------------------------------------------------------------------------
  # Feasibility
  # ---------------------------------------------------------------------------

  @doc """
  Checks if this route is feasible.
  """
  @spec feasible?(t()) :: boolean()
  def feasible?(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_is_feasible(ref, idx)
  end

  @doc """
  Checks if this route has excess load in any dimension.
  """
  @spec has_excess_load?(t()) :: boolean()
  def has_excess_load?(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_has_excess_load(ref, idx)
  end

  @doc """
  Checks if this route has excess distance.
  """
  @spec has_excess_distance?(t()) :: boolean()
  def has_excess_distance?(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_has_excess_distance(ref, idx)
  end

  @doc """
  Checks if this route has time warp.
  """
  @spec has_time_warp?(t()) :: boolean()
  def has_time_warp?(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_has_time_warp(ref, idx)
  end

  # ---------------------------------------------------------------------------
  # Load
  # ---------------------------------------------------------------------------

  @doc """
  Returns the total delivery load of this route per dimension.
  """
  @spec delivery(t()) :: [non_neg_integer()]
  def delivery(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_delivery(ref, idx)
  end

  @doc """
  Returns the total pickup load of this route per dimension.
  """
  @spec pickup(t()) :: [non_neg_integer()]
  def pickup(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_pickup(ref, idx)
  end

  @doc """
  Returns the excess load of this route per dimension.
  """
  @spec excess_load(t()) :: [non_neg_integer()]
  def excess_load(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_excess_load(ref, idx)
  end

  # ---------------------------------------------------------------------------
  # Distance/Duration
  # ---------------------------------------------------------------------------

  @doc """
  Returns the distance of this route.
  """
  @spec distance(t()) :: non_neg_integer()
  def distance(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_distance(ref, idx)
  end

  @doc """
  Returns the duration of this route.

  Includes the breaks placed for the vehicle type's limits between breaks,
  which are none of travel, service or waiting: break time is `duration -
  travel_duration - service_duration - wait_duration`.
  """
  @spec duration(t()) :: non_neg_integer()
  def duration(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_duration(ref, idx)
  end

  @doc """
  Returns the distance past the vehicle type's limits: the whole route past
  `:max_distance` plus each trip past `:max_distance_per_trip`. Both are priced
  at the same rate, so a route can breach either, both or neither.
  """
  @spec excess_distance(t()) :: non_neg_integer()
  def excess_distance(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_excess_distance(ref, idx)
  end

  @doc """
  Returns the time warp of this route.

  Includes `drive_excess/1`, `clock_excess/1`, `work_clock_excess/1` and
  `duty_excess/1`, which are penalties rather than delays: they make the route infeasible
  without moving `end_time/1`.
  """
  @spec time_warp(t()) :: non_neg_integer()
  def time_warp(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_time_warp(ref, idx)
  end

  @doc """
  Returns the overtime of this route, each unit priced at the vehicle type's
  `:unit_overtime_cost` on top of its `:unit_duration_cost`: the time `end_time/1`
  runs past `:overtime_start` when the vehicle type sets one, else the time
  `duration/1` runs past `:shift_duration`.
  """
  @spec overtime(t()) :: non_neg_integer()
  def overtime(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_overtime(ref, idx)
  end

  @doc """
  Returns the travel duration past the vehicle type's `:max_drive`.

  Also counted in `time_warp/1`.
  """
  @spec drive_excess(t()) :: non_neg_integer()
  def drive_excess(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_drive_excess(ref, idx)
  end

  @doc """
  Returns the travel past the vehicle type's `:max_drive_between_breaks`,
  summed over the stretches between breaks.

  Also counted in `time_warp/1`.
  """
  @spec clock_excess(t()) :: non_neg_integer()
  def clock_excess(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_clock_excess(ref, idx)
  end

  @doc """
  Returns the work (travel plus service) past the vehicle type's
  `:max_work_between_breaks`, summed over the stretches between breaks.

  Also counted in `time_warp/1`.
  """
  @spec work_clock_excess(t()) :: non_neg_integer()
  def work_clock_excess(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_work_clock_excess(ref, idx)
  end

  @doc """
  Returns the duty past the vehicle type's `duty_rule.max_duty` plus the driving past its
  `duty_rule.max_drive`, each summed over the duty periods between rests (`ExVrp.DutyRule`),
  less what the `duty_rule.max_reduced_rests` periods it saves the most on save by running to
  `duty_rule.reduced_max_duty`, and what the `duty_rule.max_extended_drives` periods it saves the
  most on save by driving to `duty_rule.extended_max_drive`. The vehicle type's own `:max_drive`,
  a whole-route cap, counts in `drive_excess/1` instead.

  Also counted in `time_warp/1`.
  """
  @spec duty_excess(t()) :: non_neg_integer()
  def duty_excess(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_duty_excess(ref, idx)
  end

  # ---------------------------------------------------------------------------
  # Costs
  # ---------------------------------------------------------------------------

  @doc """
  Returns `distance/1` priced at the vehicle type's `:unit_distance_cost`.
  """
  @spec distance_cost(t()) :: non_neg_integer()
  def distance_cost(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_distance_cost(ref, idx)
  end

  @doc """
  Returns `duration/1` priced at the vehicle type's `:unit_duration_cost`, plus
  `overtime/1` priced at its `:unit_overtime_cost`, plus the travel past its
  `:extended_drive` start priced at that `ExVrp.ExtendedDrive`'s `:unit_cost`.
  """
  @spec duration_cost(t()) :: non_neg_integer()
  def duration_cost(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_duration_cost(ref, idx)
  end

  # ---------------------------------------------------------------------------
  # Timing
  # ---------------------------------------------------------------------------

  @doc """
  Returns the earliest time this route can leave its depot with the least
  duration and time warp. Leaving earlier only adds waiting; leaving up to
  `slack/1` later changes nothing.
  """
  @spec start_time(t()) :: non_neg_integer()
  def start_time(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_start_time(ref, idx)
  end

  @doc """
  Returns the end time of this route.

  Time warp that shifts the timeline (arriving after a time window closes)
  pulls the end time back; `drive_excess/1`, `clock_excess/1` and
  `work_clock_excess/1` do not.
  """
  @spec end_time(t()) :: non_neg_integer()
  def end_time(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_end_time(ref, idx)
  end

  @doc """
  Returns how long departure can be put off past `start_time/1` without adding
  duration or time warp.
  """
  @spec slack(t()) :: non_neg_integer()
  def slack(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_slack(ref, idx)
  end

  @doc """
  Returns the total time spent serving clients on this route.
  """
  @spec service_duration(t()) :: non_neg_integer()
  def service_duration(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_service_duration(ref, idx)
  end

  @doc """
  Returns the total time spent driving on this route, from the duration matrix
  of the vehicle type's profile.
  """
  @spec travel_duration(t()) :: non_neg_integer()
  def travel_duration(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_travel_duration(ref, idx)
  end

  @doc """
  Returns the wait duration of this route.

  Excludes break time: a break taken where the vehicle would wait replaces
  that wait.
  """
  @spec wait_duration(t()) :: non_neg_integer()
  def wait_duration(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_wait_duration(ref, idx)
  end

  # ---------------------------------------------------------------------------
  # Accessors
  # ---------------------------------------------------------------------------

  @doc """
  Returns the visits (client indices) of this route.
  """
  @spec visits(t()) :: [non_neg_integer()]
  def visits(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_visits(ref, idx)
  end

  @doc """
  Returns the sum of the `:prize` of every client this route visits.
  """
  @spec prizes(t()) :: non_neg_integer()
  def prizes(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_prizes(ref, idx)
  end

  @doc """
  Returns the vehicle type of this route.
  """
  @spec vehicle_type(t()) :: non_neg_integer()
  def vehicle_type(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_vehicle_type(ref, idx)
  end

  @doc """
  Returns the start depot of this route.
  """
  @spec start_depot(t()) :: non_neg_integer()
  def start_depot(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_start_depot(ref, idx)
  end

  @doc """
  Returns the end depot of this route.
  """
  @spec end_depot(t()) :: non_neg_integer()
  def end_depot(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_end_depot(ref, idx)
  end

  @doc """
  Returns the number of trips in this route.
  """
  @spec num_trips(t()) :: non_neg_integer()
  def num_trips(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_num_trips(ref, idx)
  end

  @doc """
  Returns the schedule of this route as a list of ScheduledVisit tuples.

  Each tuple contains: {location, trip, start_service, end_service, wait_duration, time_warp}
  """
  @spec schedule(t()) ::
          [
            {non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(),
             non_neg_integer()}
          ]
  def schedule(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    Native.solution_route_schedule(ref, idx)
  end

  @doc """
  Returns the breaks the solver placed on this route, which `schedule/1` leaves out.

  `visits_before` counts this route's `visits/1` before the break, so `0` is a break before the
  first visit and `length(visits)` one after the last. Breaks taken back to back are separate
  entries with the same `visits_before`. A break takes no location: it is taken where the vehicle
  is, between `start_service` and `end_service`. Rests come back here too, with `rest?: true`,
  lasting the vehicle type's `:rest_duration`.

  Under a duty rule (`ExVrp.DutyRule`) a break or rest may fall part-way along the leg into the
  next visit: `drive_before` is the driving on that leg before it, and `start_service` is when
  the vehicle gets there. One as long into the leg as the leg itself is taken on arrival, before
  the visit. Without a duty rule `drive_before` is `0`: the break is reported where its leg
  begins.
  """
  @spec breaks(t()) :: [
          %{
            visits_before: non_neg_integer(),
            trip: non_neg_integer(),
            start_service: non_neg_integer(),
            end_service: non_neg_integer(),
            drive_before: non_neg_integer(),
            rest?: boolean()
          }
        ]
  def breaks(%__MODULE__{solution_ref: ref, route_idx: idx}) do
    ref
    |> Native.solution_route_breaks(idx)
    |> Enum.map(fn {visits_before, trip, start_service, end_service, drive_before, rest?} ->
      %{
        visits_before: visits_before,
        trip: trip,
        start_service: start_service,
        end_service: end_service,
        drive_before: drive_before,
        rest?: rest?
      }
    end)
  end

  # ---------------------------------------------------------------------------
  # Convenience (doesn't require solution_ref)
  # ---------------------------------------------------------------------------

  @doc """
  Returns the number of clients visited in this route.

  This uses the local `visits` field and doesn't require a solution reference.
  """
  @spec num_clients(t()) :: non_neg_integer()
  def num_clients(%__MODULE__{visits: visits}) do
    length(visits)
  end
end
