#ifndef EX_VRP_PROBLEMDATA_H
#define EX_VRP_PROBLEMDATA_H

#include "DriveClock.h"
#include "DutyLimits.h"
#include "DynamicBitset.h"
#include "Matrix.h"
#include "MatrixView.h"
#include "Measure.h"

#include <cassert>
#include <cstdint>
#include <iosfwd>
#include <limits>
#include <optional>
#include <string>
#include <vector>

namespace ex_vrp
{

/**
 * Advances ``now`` past any forbidden window it falls within.
 * Returns the (possibly advanced) time.
 */
inline Duration
advancePastForbidden(Duration now,
                     std::vector<std::pair<Duration, Duration>> const &fw)
{
    for (auto const &[fStart, fEnd] : fw)
        if (now >= fStart && now < fEnd)
            return fEnd;
    return now;
}

/**
 * ProblemData(
 *     clients: list[Client],
 *     depots: list[Depot],
 *     vehicle_types: list[VehicleType],
 *     distance_matrices: list[numpy.ndarray[int]],
 *     duration_matrices: list[numpy.ndarray[int]],
 *     groups: list[ClientGroup] = [],
 * )
 *
 * Creates a problem data instance. This instance contains all information
 * needed to solve the vehicle routing problem.
 *
 * .. note::
 *
 *    The matrices in the ``distance_matrices`` and ``duration_matrices``
 *    arguments should have all depots in the lower indices, starting from
 *    index ``0``. See also the :meth:`ProblemData.location`
 *    method for details.
 *
 * Parameters
 * ----------
 * clients
 *     List of clients to visit.
 * depots
 *     List of depots. At least one depot must be passed.
 * vehicle_types
 *     List of vehicle types in the problem instance.
 * distance_matrices
 *     Distance matrices that give the travel distances between all locations
 *     (both depots and clients). Each matrix corresponds to a routing profile,
 *     unless ``profiles`` says otherwise.
 * duration_matrices
 *     Duration matrices that give the travel durations between all locations
 *     (both depots and clients). Each matrix corresponds to a routing profile,
 *     unless ``profiles`` says otherwise.
 * groups
 *     List of client groups. Client groups have certain restrictions - see the
 *     definition for details. By default there are no groups, and empty groups
 *     must not be passed.
 * profiles
 *     Routing profiles, each naming the matrix pair it reads and at most one
 *     row it replaces. By default there is one profile per matrix pair, which
 *     replaces nothing.
 *
 * Raises
 * ------
 * ValueError
 *     When the data is inconsistent.
 * IndexError
 *     When the data references clients, depots, or groups that do not exist
 *     because the referenced index is out of range.
 */
class ProblemData
{
    // Validates the consistency of the constructed instance.
    void validate() const;
    void validateShipments() const;

public:
    /**
     * Client(
     *    x: float,
     *    y: float,
     *    delivery: list[int] = [],
     *    pickup: list[int] = [],
     *    service_duration: int = 0,
     *    tw_early: int = 0,
     *    tw_late: int = np.iinfo(np.int64).max,
     *    release_time: int = 0,
     *    prize: int = 0,
     *    required: bool = True,
     *    group: int | None = None,
     *    *,
     *    name: str = "",
     * )
     *
     * Simple data object storing all client data as properties. See also
     * :doc:`../setup/concepts` for further information about these properties.
     *
     * Parameters
     * ----------
     * x
     *     Horizontal coordinate of this client, that is, the 'x' part of the
     *     client's (x, y) location tuple. This can for example be a longitude
     *     value.
     * y
     *     Vertical coordinate of this client, that is, the 'y' part of the
     *     client's (x, y) location tuple. This can for example be a latitude
     *     value.
     * delivery
     *     The amounts this client demands from the depot.
     * pickup
     *     The amounts this client ships back to the depot.
     * service_duration
     *     Amount of time a vehicle needs to spend at this client before
     *     resuming its route. Service should start (but not necessarily end)
     *     within the [:py:attr:`~tw_early`, :py:attr:`~tw_late`] interval.
     *     Default 0.
     * tw_early
     *     Earliest time at which this client may be visited to start service.
     *     Default 0.
     * tw_late
     *     Latest time at which this client may be visited to start service.
     *     Unconstrained if not provided.
     * release_time
     *     Earliest time at which this client is released, that is, the earliest
     *     time at which a vehicle may leave the depot on a trip to visit this
     *     client. Default 0.
     * prize
     *     Prize collected by visiting this client. Default 0. If this client
     *     is not required, the prize needs to be sufficiently large to offset
     *     any travel cost before this client will be visited in a solution.
     * required
     *     Whether this client must be part of a feasible solution. Default
     *     True. Make sure to also update the prize value when setting this
     *     argument to False.
     * group
     *     Indicates membership of the given client group, if any. By default
     *     clients are not part of any groups.
     * name
     *     Free-form name field for this client. Default empty.
     *
     * Attributes
     * ----------
     * x
     *     Horizontal coordinate of this client.
     * y
     *     Vertical coordinate of this client.
     * delivery
     *     Client delivery amounts shipped from the depot.
     * pickup
     *     Client pickup amounts returned to the depot.
     * service_duration
     *     Amount of time a vehicle needs to spend at this client before
     *     resuming its route.
     * tw_early
     *     Earliest time at which this client may be visited to start service.
     * tw_late
     *     Latest time at which this client may be visited to start service.
     * release_time
     *     Earliest time at which a vehicle may leave the depot on a trip to
     *     visit this client.
     * prize
     *     Prize collected by visiting this client.
     * required
     *     Whether visiting this client is required.
     * group
     *     Indicates membership of the given client group, if any.
     * name
     *     Free-form name field for this client.
     */
    struct Client
    {
        Duration const serviceDuration;
        Duration const twEarly;  // Earliest possible start of service
        Duration const twLate;   // Latest possible start of service
        std::vector<Load> const delivery;
        std::vector<Load> const pickup;
        Duration const releaseTime;  // Earliest possible time to leave depot
        Cost const prize;            // Prize for visiting this client
        bool const required;         // Must client be in solution?
        std::optional<size_t> const group;  // Optional client group membership
        char const *name;                   // Client name (for reference)

        // A break has no location: routes skip it in every edge lookup, so
        // it only adds its route's VehicleType::breakDuration (its own
        // service duration must be zero). See search::BreakSegment.
        bool const isBreak;

        // A rest is a break client that lasts its route's
        // VehicleType::restDuration instead of its breakDuration. It ends a
        // driving period like a break does; BreakRepair never places one.
        bool const isRest;

        Client(std::vector<Load> delivery = {},
               std::vector<Load> pickup = {},
               Duration serviceDuration = 0,
               Duration twEarly = 0,
               Duration twLate = std::numeric_limits<Duration>::max(),
               Duration releaseTime = 0,
               Cost prize = 0,
               bool required = true,
               std::optional<size_t> group = std::nullopt,
               std::string name = "",
               bool isBreak = false,
               bool isRest = false);

        bool operator==(Client const &other) const;

        Client(Client const &client);
        Client(Client &&client);

        Client &operator=(Client const &client) = delete;
        Client &operator=(Client &&client) = delete;

        ~Client();
    };

    /**
     * ClientGroup(
     *    clients: list[int] = [],
     *    required: bool = True,
     *    *,
     *    name: str = "",
     * )
     *
     * A client group that imposes additional restrictions on visits to clients
     * in the group.
     *
     * .. note::
     *
     *    Only mutually exclusive client groups are supported for now.
     *
     * Parameters
     * ----------
     * clients
     *     The clients in the group.
     * required
     *     Whether visiting this client group is required.
     * name
     *    Free-form name field for this client group. Default empty.
     *
     * Attributes
     * ----------
     * clients
     *     The clients in the group.
     * required
     *     Whether visiting this client group is required.
     * mutually_exclusive
     *     When ``True``, exactly one of the clients in this group must be
     *     visited if the group is required, and at most one if the group is
     *     not required.
     * name
     *    Free-form name field for this client group.
     *
     * Raises
     * ------
     * ValueError
     *     When the given clients contain duplicates, or when a client is added
     *     to the group twice.
     */
    class ClientGroup
    {
        std::vector<size_t> clients_;  // clients in this group

    public:
        bool const required;                  // is visiting the group required?
        bool const mutuallyExclusive = true;  // at most one visit in group?
        char const *name;                     // Group name (for reference)

        explicit ClientGroup(std::vector<size_t> clients = {},
                             bool required = true,
                             std::string name = "");

        bool operator==(ClientGroup const &other) const;

        ClientGroup(ClientGroup const &group);
        ClientGroup(ClientGroup &&group);

        ClientGroup &operator=(ClientGroup const &group) = delete;
        ClientGroup &operator=(ClientGroup &&group) = delete;

        ~ClientGroup();

        bool empty() const;
        size_t size() const;

        std::vector<size_t>::const_iterator begin() const;
        std::vector<size_t>::const_iterator end() const;

        std::vector<size_t> const &clients() const;

        void addClient(size_t client);
        void clear();
    };

    /**
     * SameVehicleGroup(
     *    clients: list[int] = [],
     *    *,
     *    name: str = "",
     * )
     *
     * A group of clients that must all be visited by the same vehicle if any
     * of them are visited.
     *
     * Parameters
     * ----------
     * clients
     *     The clients in the group.
     * name
     *     Free-form name field for this group. Default empty.
     *
     * Attributes
     * ----------
     * clients
     *     The clients in the group.
     * name
     *     Free-form name field for this group.
     */
    class SameVehicleGroup
    {
        std::vector<size_t> clients_;  // clients in this group

    public:
        char const *name;  // Group name (for reference)

        explicit SameVehicleGroup(std::vector<size_t> clients = {},
                                  std::string name = "");

        bool operator==(SameVehicleGroup const &other) const;

        SameVehicleGroup(SameVehicleGroup const &group);
        SameVehicleGroup(SameVehicleGroup &&group);

        SameVehicleGroup &operator=(SameVehicleGroup const &group) = delete;
        SameVehicleGroup &operator=(SameVehicleGroup &&group) = delete;

        ~SameVehicleGroup();

        bool empty() const;
        size_t size() const;

        std::vector<size_t>::const_iterator begin() const;
        std::vector<size_t>::const_iterator end() const;

        std::vector<size_t> const &clients() const;

        void addClient(size_t client);
        void clear();
    };

    /**
     * Shipment(pickup: int, delivery: int, amount: list[int] = [])
     *
     * Goods collected at one client and dropped off at another. Both are
     * ordinary clients, each with its own time window, service duration and
     * prize; the shipment only ties them together. The delivery may be visited
     * only after its pickup, on the same route and the same trip. The pickup
     * may be visited alone, in which case its goods ride back to the depot.
     *
     * Parameters
     * ----------
     * pickup
     *     Location index of the client where the goods are collected.
     * delivery
     *     Location index of the client where the goods are dropped off.
     * amount
     *     Load the goods take up, per load dimension, from pickup to delivery.
     */
    struct Shipment
    {
        size_t const pickup;
        size_t const delivery;
        std::vector<Load> const amount;

        Shipment(size_t pickup, size_t delivery, std::vector<Load> amount = {});

        bool operator==(Shipment const &other) const = default;
    };

    /**
     * Depot(
     *    x: float,
     *    y: float,
     *    tw_early: int = 0,
     *    tw_late: int = np.iinfo(np.int64).max,
     *    service_duration: int = 0,
     *    reload_cost: int = 0,
     *    *,
     *    name: str = "",
     * )
     *
     * Simple data object storing all depot data as (read-only) properties.
     *
     * Parameters
     * ----------
     * x
     *     Horizontal coordinate of this depot, that is, the 'x' part of the
     *     depot's (x, y) location tuple. This can for example be a longitude
     *     value.
     * y
     *     Vertical coordinate of this depot, that is, the 'y' part of the
     *     depot's (x, y) location tuple. This can for example be a latitude
     *     value.
     * tw_early
     *     Opening time of this depot. Default 0.
     * tw_late
     *     Closing time of this depot. Default unconstrained.
     * service_duration
     *     Time required for loading/unloading at this depot during reloads.
     *     This time is added when a vehicle visits this depot for reloading.
     *     Default 0.
     * reload_cost
     *     Cost incurred when a vehicle reloads at this depot. Only applies
     *     when the depot is used as a reload depot (not for start/end).
     *     Default 0.
     * name
     *     Free-form name field for this depot. Default empty.
     *
     * Attributes
     * ----------
     * x
     *     Horizontal coordinate of this depot.
     * y
     *     Vertical coordinate of this depot.
     * tw_early
     *     Opening time of this depot.
     * tw_late
     *     Closing time of this depot.
     * service_duration
     *     Time required for loading/unloading at this depot during reloads.
     * reload_cost
     *     Cost incurred when reloading at this depot.
     * name
     *     Free-form name field for this depot.
     */
    struct Depot
    {
        Duration const twEarly;          // Depot opening time
        Duration const twLate;           // Depot closing time
        Duration const serviceDuration;  // Service time during reloads
        Cost const reloadCost;  // Cost incurred when reloading at depot
        char const *name;       // Depot name (for reference)

        Depot(Duration twEarly = 0,
              Duration twLate = std::numeric_limits<Duration>::max(),
              Duration serviceDuration = 0,
              Cost reloadCost = 0,
              std::string name = "");

        bool operator==(Depot const &other) const;

        Depot(Depot const &depot);
        Depot(Depot &&depot);

        Depot &operator=(Depot const &depot) = delete;
        Depot &operator=(Depot &&depot) = delete;

        ~Depot();
    };

    /**
     * VehicleType(
     *     num_available: int = 1,
     *     capacity: list[int] = [],
     *     start_depot: int = 0,
     *     end_depot: int = 0,
     *     fixed_cost: int = 0,
     *     tw_early: int = 0,
     *     tw_late: int = np.iinfo(np.int64).max,
     *     shift_duration: int = np.iinfo(np.int64).max,
     *     max_distance: int = np.iinfo(np.int64).max,
     *     unit_distance_cost: int = 1,
     *     unit_duration_cost: int = 0,
     *     profile: int = 0,
     *     start_late: int | None = None,
     *     initial_load: list[int] = [],
     *     reload_depots: list[int] = [],
     *     max_reloads: int = np.iinfo(np.uint64).max,
     *     max_duration: int | None = None,
     *     unit_overtime_cost: int = 0,
     *     overtime_start: int | None = None,
     *     max_distance_per_trip: int = np.iinfo(np.int64).max,
     *     *,
     *     name: str = "",
     * )
     *
     * Simple data object storing all vehicle type data as properties. See also
     * :doc:`../setup/concepts` for further information about these properties.
     *
     * Parameters
     * ----------
     * num_available
     *     Number of vehicles of this type that are available. Must be positive.
     *     Default 1.
     * capacity
     *     Capacities of this vehicle type, per load dimension. This capacity is
     *     the maximum total delivery or pickup amount that the vehicle can
     *     store along the route.
     * start_depot
     *     Depot (location index) where vehicles of this type start their
     *     routes. Default 0 (first depot).
     * end_depot
     *     Depot (location index) where vehicles of this type end routes.
     *     Default 0 (first depot).
     * fixed_cost
     *     Fixed cost of using a vehicle of this type. Default 0.
     * tw_early
     *     Start of the vehicle type's shift. Default 0.
     * tw_late
     *     End of the vehicle type's shift. Unconstrained if not provided.
     * shift_duration
     *     Nominal maximum route duration, and the baseline that duration-based
     *     overtime is measured against. Raise :py:attr:`~max_duration` above it
     *     to let routes run past it at additional cost. Unconstrained if not
     *     explicitly provided.
     * max_distance
     *     Maximum distance of the whole route, summed over every trip. Models a
     *     vehicle that never refuels or recharges along its route.
     * Unconstrained if not explicitly provided. max_distance_per_trip Maximum
     * distance of any single trip, reset at every reload depot. Models a
     * vehicle that refuels or recharges whenever it reloads. Independent of
     * :py:attr:`~max_distance`: set either, both, or neither. Unconstrained if
     * not explicitly provided. unit_distance_cost Cost per unit of distance
     * travelled by vehicles of this type. Default 1. unit_duration_cost Cost
     * per unit of duration on routes serviced by vehicles of this type. Default
     * 0. profile This vehicle type's routing profile. Default 0, the first
     * profile. start_late Latest start of the vehicle type's shift.
     * Unconstrained if not provided. initial_load Load already on the vehicle
     * that need to be dropped off at a depot. This load is present irrespective
     * of any client visits. By default this value is zero, and the vehicle only
     * considers loads from client visits. reload_depots List of reload depots
     * (location indices) this vehicle may visit along its route, to empty and
     * reload for subsequent client visits. Defaults to an empty list, in which
     * case no reloads are allowed. max_reloads Maximum number of reloads the
     * vehicle may perform on a route. Unconstrained if not explicitly provided.
     * max_duration
     *     Hard maximum route duration, measured as **elapsed** time from route
     *     start to route end. Idle time between stops counts against it, so
     *     this is not a cap on time worked: a day made of two short shifts
     *     separated by a long gap can breach it while the driver worked very
     *     little. Defaults to :py:attr:`~shift_duration`,
     *     that is, a route may not run longer than its nominal shift. Pass a
     *     larger value to allow routes to run longer than nominal — note that
     *     duration-based overtime is only reachable when you do, since at the
     *     default a route exceeding :py:attr:`~shift_duration` is infeasible
     *     rather than merely expensive. Values below
     *     :py:attr:`~shift_duration` make the nominal shift unreachable.
     * unit_overtime_cost
     *     Cost of a unit of overtime. This is in addition to the regular
     *     :py:attr:`~unit_duration_cost` of route durations. Default 0.
     * overtime_start
     *     Contracted end of shift, on the same axis as the time windows. When
     *     given, overtime is measured from this clock time rather than from
     *     :py:attr:`~shift_duration`: it is ``max(0, route end -
     *     overtime_start)``, so a route that finishes past the contracted end
     *     incurs overtime however short the route itself was. Unconstrained if
     *     not explicitly provided, in which case overtime remains
     *     ``max(0, duration - shift_duration)``.
     * name
     *     Free-form name field for this vehicle type. Default empty.
     *
     * Attributes
     * ----------
     * num_available
     *     Number of vehicles of this type that are available.
     * capacity
     *     Capacities of this vehicle type, per load dimension.
     * start_depot
     *     Start location associated with these vehicles.
     * end_depot
     *     End location associated with these vehicles.
     * fixed_cost
     *     Fixed cost of using a vehicle of this type.
     * tw_early
     *     Start of the vehicle type's shift, if specified.
     * tw_late
     *     End of the vehicle type's shift, if specified.
     * shift_duration
     *     Nominal maximum shift duration of the route this vehicle type is
     *     assigned to. Default unconstrained.
     * max_distance
     *     Maximum travel distance of the whole route this vehicle type is
     *     assigned to, summed over every trip. This is a very large number when
     *     the maximum distance is unconstrained.
     * max_distance_per_trip
     *     Maximum travel distance of any single trip, reset at every reload
     *     depot. This is a very large number when it is unconstrained.
     * max_drive
     *     Maximum total travel duration of the route, across trips. Service,
     *     waiting and reload time do not count. Excess counts as time warp.
     *     Unconstrained if not explicitly provided.
     * max_drive_between_breaks
     *     Maximum travel duration between two breaks (see Client::isBreak).
     *     Excess counts as time warp. Unconstrained if not provided.
     * break_duration
     *     How long each break client on this vehicle type's routes lasts. Set
     *     exactly when either ``…_between_breaks`` limit is.
     * max_work_between_breaks
     *     Maximum work (travel plus client and reload-depot service) between
     *     two breaks, reset at the same breaks. Excess counts as time warp.
     * drive_carry_in, work_carry_in
     *     Driving and work since the last break before the route starts; they
     *     join the route's first stretch.
     * work_after_end
     *     Work after the route ends, joining its last stretch.
     * rest_duration
     *     How long each rest client (see Client::isRest) on this vehicle
     *     type's routes lasts.
     * max_duty_period
     *     Maximum elapsed time, waiting included, between two rests: a duty
     *     period. Excess counts as time warp. Unconstrained if not provided.
     * max_duty_drive
     *     Maximum travel duration within one duty period. Excess counts as
     *     time warp. Unconstrained if not provided.
     * duty_carry_in, duty_drive_carry_in
     *     Duty and driving since the last rest before the route starts; they
     *     join the route's first duty period.
     * duty_after_end
     *     Duty after the route ends, joining its last duty period.
     * reduced_max_duty_period
     *     Maximum duty of a period that ends at a rest, on at most
     *     ``max_reduced_rests`` periods of a route: a period before a reduced
     *     daily rest (EU 561/2006 art. 8(4)). Equal to ``max_duty_period``
     *     when not provided.
     * max_reduced_rests
     *     How many of a route's periods may run to
     *     ``reduced_max_duty_period``, at most 3: the first that would
     *     otherwise rest for their duty (see PauseWalk).
     * extended_max_duty_drive
     *     Maximum travel of a period on at most ``max_extended_drives``
     *     periods of a route, its last included: an extended daily driving
     *     time (EU 561/2006 art. 6(1)). Equal to ``max_duty_drive`` when not
     *     provided.
     * max_extended_drives
     *     How many of a route's periods may drive to
     *     ``extended_max_duty_drive``, at most 2: the first that would
     *     otherwise rest for their driving. A period may take both.
     * extended_drive_start
     *     Travel duration past which driving is priced: every unit of the
     *     route's travel beyond it costs ``unit_extended_drive_cost``.
     *     ``max_drive`` stays the hard cap. Unset (the maximum representable
     *     duration) prices nothing.
     * unit_extended_drive_cost
     *     Cost per unit of travel past ``extended_drive_start``. Default 0.
     * unit_distance_cost
     *     Cost per unit of distance travelled by vehicles of this type.
     * unit_duration_cost
     *     Cost per unit of duration on routes using vehicles of this type.
     * profile
     *     This vehicle type's routing profile.
     * start_late
     *     Latest start of the vehicle type's shift. This is equal to
     *     ``tw_late`` when the latest start is not constrained.
     * initial_load
     *     Load already on the vehicle that need to be dropped off at a depot.
     *     This load is present irrespective of any client visits.
     * reload_depots
     *     List of reload locations this vehicle may visit along it route, to
     *     empty and reload.
     * max_reloads
     *     Maximum number of reloads the vehicle may perform on a route.
     * unit_overtime_cost
     *     Additional cost of a unit of overtime.
     * overtime_start
     *     Contracted end of shift past which work counts as overtime. Equal to
     *     the maximum representable duration when overtime is measured from
     *     :py:attr:`~shift_duration` instead.
     * max_duration
     *     Hard maximum route duration constraint. Equal to
     *     :py:attr:`~shift_duration` unless the caller passed a different one.
     * name
     *     Free-form name field for this vehicle type.
     */
    struct VehicleType
    {
        size_t const numAvailable;          // Available vehicles of this type
        size_t const startDepot;            // Departure depot location
        size_t const endDepot;              // Return depot location
        std::vector<Load> const capacity;   // This type's vehicle capacity
        Duration const twEarly;             // Start of shift
        Duration const twLate;              // End of shift
        Duration const shiftDuration;       // Nominal shift duration
        Distance const maxDistance;         // Maximum whole-route distance
        Distance const maxDistancePerTrip;  // Maximum distance of one trip
        Cost const fixedCost;         // Fixed cost of using this vehicle type
        Cost const unitDistanceCost;  // Variable cost per unit of distance
        Cost const unitDurationCost;  // Variable cost per unit of duration
        size_t const profile;         // Distance and duration profile
        Duration const startLate;     // Latest start of shift
        std::vector<Load> const initialLoad;     // Initially used capacity
        std::vector<size_t> const reloadDepots;  // Reload locations
        size_t const maxReloads;                 // Maximum number of reloads
        Cost const unitOvertimeCost;             // Cost per unit of overtime
        Duration const overtimeStart;  // Contracted end of shift; max() when
                                       // overtime is duration-based
        Duration const maxDuration;    // Hard maximum route duration
        Duration const maxDrive;       // Maximum travel duration
        Duration const maxDriveBetweenBreaks;  // Maximum travel between breaks
        Duration const breakDuration;          // Duration of each break
        Duration const maxWorkBetweenBreaks;   // Maximum work between breaks
        Duration const driveCarryIn;   // Driving since the last break, at start
        Duration const workCarryIn;    // Work since the last break, at start
        Duration const workAfterEnd;   // Work after the route ends
        Duration const restDuration;   // Duration of each daily rest
        Duration const maxDutyPeriod;  // Maximum elapsed time between rests
        Duration const maxDutyDrive;   // Maximum travel between rests
        Duration const dutyCarryIn;    // Duty since the last rest, at start
        Duration const dutyDriveCarryIn;      // Driving since the last rest
        Duration const dutyAfterEnd;          // Duty after the route ends
        Duration const reducedMaxDutyPeriod;  // Before a reduced rest
        size_t const maxReducedRests;         // Periods that may run so long
        Duration const extendedMaxDutyDrive;  // Travel of an extended period
        size_t const maxExtendedDrives;       // Periods that may drive so long
        Duration const extendedDriveStart;    // Travel past which driving costs
        Cost const unitExtendedDriveCost;     // Cost per unit of that travel
        std::vector<std::pair<Duration, Duration>> const
            forbiddenWindows;  // Forbidden time windows
        char const *name;      // Type name (for reference)

        VehicleType(
            size_t numAvailable = 1,
            std::vector<Load> capacity = {},
            size_t startDepot = 0,
            size_t endDepot = 0,
            Cost fixedCost = 0,
            Duration twEarly = 0,
            Duration twLate = std::numeric_limits<Duration>::max(),
            Duration shiftDuration = std::numeric_limits<Duration>::max(),
            Distance maxDistance = std::numeric_limits<Distance>::max(),
            Cost unitDistanceCost = 1,
            Cost unitDurationCost = 0,
            size_t profile = 0,
            std::optional<Duration> startLate = std::nullopt,
            std::vector<Load> initialLoad = {},
            std::vector<size_t> reloadDepots = {},
            size_t maxReloads = std::numeric_limits<size_t>::max(),
            std::optional<Duration> maxDuration = std::nullopt,
            Cost unitOvertimeCost = 0,
            std::string name = "",
            std::vector<std::pair<Duration, Duration>> forbiddenWindows = {},
            Duration overtimeStart = std::numeric_limits<Duration>::max(),
            Distance maxDistancePerTrip = std::numeric_limits<Distance>::max(),
            Duration maxDrive = std::numeric_limits<Duration>::max(),
            Duration maxDriveBetweenBreaks
            = std::numeric_limits<Duration>::max(),
            Duration breakDuration = 0,
            Duration maxWorkBetweenBreaks
            = std::numeric_limits<Duration>::max(),
            Duration driveCarryIn = 0,
            Duration workCarryIn = 0,
            Duration workAfterEnd = 0,
            Duration restDuration = 0,
            Duration maxDutyPeriod = std::numeric_limits<Duration>::max(),
            Duration maxDutyDrive = std::numeric_limits<Duration>::max(),
            Duration dutyCarryIn = 0,
            Duration dutyDriveCarryIn = 0,
            Duration dutyAfterEnd = 0,
            Duration extendedDriveStart = std::numeric_limits<Duration>::max(),
            Cost unitExtendedDriveCost = 0,
            std::optional<Duration> reducedMaxDutyPeriod = std::nullopt,
            size_t maxReducedRests = 0,
            std::optional<Duration> extendedMaxDutyDrive = std::nullopt,
            size_t maxExtendedDrives = 0);

        // Whether travel past extendedDriveStart is priced at all.
        [[nodiscard]] bool pricesExtendedDrive() const
        {
            return unitExtendedDriveCost != 0
                   && extendedDriveStart
                          != std::numeric_limits<Duration>::max();
        }

        // What a route that travels for the given duration pays for the
        // travel past extendedDriveStart. An unset start is never exceeded
        // and a zero price multiplies to zero, so this hot path needs no
        // pricesExtendedDrive() check.
        [[nodiscard]] Cost extendedDriveCost(Duration drive) const
        {
            return drive > extendedDriveStart
                       ? unitExtendedDriveCost
                             * static_cast<Cost>(drive - extendedDriveStart)
                       : 0;
        }

        // The limit of the clock over the given quantity; max() when unset.
        [[nodiscard]] Duration breakLimit(ClockQuantity quantity) const
        {
            return quantity == ClockQuantity::Drive ? maxDriveBetweenBreaks
                                                    : maxWorkBetweenBreaks;
        }

        // Both clocks' limits, which place every break together.
        [[nodiscard]] BreakLimits breakLimits() const
        {
            return {maxDriveBetweenBreaks, maxWorkBetweenBreaks};
        }

        // Whether either clock is limited, so routes may need breaks.
        [[nodiscard]] bool hasBreakRule() const
        {
            return maxDriveBetweenBreaks != std::numeric_limits<Duration>::max()
                   || maxWorkBetweenBreaks
                          != std::numeric_limits<Duration>::max();
        }

        // Whether duty periods are limited, so routes may need rests.
        [[nodiscard]] bool hasRestRule() const
        {
            return maxDutyPeriod != std::numeric_limits<Duration>::max()
                   || maxDutyDrive != std::numeric_limits<Duration>::max();
        }

        // What bounds each duty period, and what the route's first and last
        // ones carry in from outside it.
        [[nodiscard]] DutyLimits dutyLimits() const
        {
            return {maxDutyPeriod,
                    maxDutyDrive,
                    dutyCarryIn,
                    dutyDriveCarryIn,
                    dutyAfterEnd,
                    reducedMaxDutyPeriod,
                    maxReducedRests,
                    extendedMaxDutyDrive,
                    maxExtendedDrives};
        }

        /**
         * Overtime incurred by a route of the given duration that ends at the
         * given time.
         *
         * When ``overtime_start`` is set, overtime is clock-based: every unit
         * worked past the contracted end of shift counts, however short the
         * route itself was. A driver contracted until 16:00 who runs 09:00 to
         * 17:00 has worked an hour of overtime even though the route lasted
         * only the nominal eight hours.
         *
         * When ``overtime_start`` is unset, overtime is duration-based:
         * ``max(0, duration - shift_duration)``.
         */
        [[nodiscard]] inline Duration overtime(Duration endTime,
                                               Duration duration) const
        {
            if (overtimeStart != std::numeric_limits<Duration>::max())
                return endTime > overtimeStart ? endTime - overtimeStart
                                               : Duration(0);

            return duration > shiftDuration ? duration - shiftDuration
                                            : Duration(0);
        }

        bool operator==(VehicleType const &other) const;

        VehicleType(VehicleType const &vehicleType);
        VehicleType(VehicleType &&vehicleType);

        VehicleType &operator=(VehicleType const &vehicleType) = delete;
        VehicleType &operator=(VehicleType &&vehicleType) = delete;

        ~VehicleType();

        /**
         * Returns the maximum number of trips these vehicle can execute.
         */
        size_t maxTrips() const;
    };

    /**
     * A per-location vehicle lock: the vehicle type a location is locked to,
     * and the price charged when a different vehicle type serves it instead.
     */
    struct VehicleLock
    {
        size_t const vehicleType = 0;
        Cost const price = 0;

        bool operator==(VehicleLock const &other) const = default;
    };

    /**
     * A routing profile: the distance and duration matrices at index
     * ``matrix``, with row ``overrideRow`` read from ``distanceRow`` and
     * ``durationRow`` instead when the profile replaces one. Profiles that
     * differ only in that row share their matrices rather than each owning a
     * copy.
     */
    struct Profile
    {
        size_t matrix = 0;
        std::optional<size_t> overrideRow = std::nullopt;
        std::vector<Distance> distanceRow = {};
        std::vector<Duration> durationRow = {};

        bool operator==(Profile const &other) const = default;
    };

private:
    /**
     * Simple union type that distinguishes between client and depot locations.
     */
    union Location
    {
        Client const *client;
        Depot const *depot;

        inline operator Client const &() const;
        inline operator Depot const &() const;
    };

    std::vector<Matrix<Distance>> const dists_;  // Distance matrices
    std::vector<Matrix<Duration>> const durs_;   // Duration matrices
    std::vector<Profile> const profiles_;        // Routing profiles

    // One view per profile into dists_, durs_ and profiles_' rows, built once
    // so that reading a profile's matrix costs the search a row-pointer
    // lookup, no more than when every profile owned its matrices. They point
    // into this instance, which is why ProblemData cannot be copied.
    std::vector<MatrixView<Distance>> const distViews_;
    std::vector<MatrixView<Duration>> const durViews_;

    std::vector<Client> const clients_;            // Client information
    std::vector<Depot> const depots_;              // Depot information
    std::vector<VehicleType> const vehicleTypes_;  // Vehicle type information
    std::vector<ClientGroup> const groups_;        // Client groups
    std::vector<SameVehicleGroup> const
        sameVehicleGroups_;                  // Same-vehicle groups
    std::vector<Shipment> const shipments_;  // Pickup and delivery pairs

    // Per-profile, per-location cost in micro-euros, added to the objective
    // once for each visited location. Zone penalties live here rather than in
    // the distance matrix, which frees that channel to carry real metres.
    std::vector<std::vector<Cost>> const penalties_;

    // For each profile, the first profile whose penalties are the same; see
    // samePenalties().
    std::vector<size_t> const penaltyClass_;

    // Per-location vehicle lock: visiting a locked location on any vehicle
    // type other than the locked one costs the lock's price. Node-additive
    // like penalties_, but keyed by vehicle type rather than profile. Empty
    // when the model sets no locks.
    std::vector<std::optional<VehicleLock>> const locks_;

    // Per-vehicle-type lock group; see lockGroup(). Empty when every vehicle
    // type is its own group.
    std::vector<size_t> const lockGroups_;

    // See hasPenaltyChannel().
    bool const hasPenaltyChannel_;

    // Exclusive vehicle groups; see exclusiveGroups(). Each lists vehicle
    // types of which at most one route may be used, and groups may overlap.
    std::vector<std::vector<size_t>> const exclusiveGroups_;

    // Per-vehicle-type indices into exclusiveGroups_: the groups that type is
    // in. Empty when the model sets no exclusive groups.
    std::vector<std::vector<size_t>> const typeExclusiveGroups_;

    // Per-profile reachability. A location whose bit is unset must never be
    // visited by a vehicle on that profile. This is the search-pruning half of
    // what the 1'000'000'000 distance sentinel used to do.
    std::vector<DynamicBitset> const allowed_;

    // Whether any location is forbidden on any profile. Search uses this to
    // decide whether reachability filtering is worth doing at all, so that a
    // model that never forbids anything behaves exactly as it did before the
    // predicate existed.
    bool const hasForbidden_;

    // allowed_ transposed: bit p of a location's word is set when profile p
    // may visit it. Built only when something is forbidden and there are at
    // most 64 profiles, so that a route can tell which profiles take all its
    // clients with one AND per client; empty otherwise.
    std::vector<uint64_t> const allowedProfiles_;

    // Per location, whether few reachability classes may visit it; see
    // isHardToPlace(). A class is a set of profiles with the same allowed_
    // row, so profiles split only by matrices or penalties count once.
    std::vector<bool> const hardToPlace_;

    size_t const numVehicles_;
    size_t const numLoadDimensions_;
    bool const hasTimeWindows_;

    // Client::isBreak per location, packed: search::Route::update() asks for
    // every node, and the Client structs are too wide to scan for one flag.
    std::vector<bool> const isBreak_;

    // Client::isRest per location, packed for the same reason.
    std::vector<bool> const isRest_;

    // Whether isBreak_ holds any break. Every move evaluation asks, through
    // search::Route::Proposal, so problems without breaks skip counting them.
    bool const hasBreaks_;

    // See isBreakFree().
    bool const isBreakFree_;
    static constexpr size_t NO_SHIPMENT = std::numeric_limits<size_t>::max();

    // The shipment each location belongs to, or NO_SHIPMENT, packed like
    // isBreak_: search asks per node, and only when hasShipments().
    std::vector<size_t> const shipmentOf_;

    // Signed shipment load per location and load dimension, row-major: the
    // amount at a pickup, minus the amount at a delivery. Empty without
    // shipments. See LoadSegment's client constructor.
    std::vector<Load> const shipmentLoads_;

    // The load dimensions some client or vehicle type puts load in, ascending.
    // Load is zero along every route in any other dimension, so it can never
    // exceed capacity there, and move evaluation prices only these.
    std::vector<size_t> const loadedDimensions_;

public:
    bool operator==(ProblemData const &other) const = default;

    /**
     * Returns location data for the location at the given index. This can
     * be a depot or a client: a depot if the ``idx`` argument is smaller than
     * :py:attr:`~num_depots`, and a client if the ``idx`` is bigger than that.
     *
     * Parameters
     * ----------
     * idx
     *     Location index whose information to retrieve.
     */
    [[nodiscard]] inline Location location(size_t idx) const;

    /**
     * Returns a list of all clients in the problem instance.
     */
    [[nodiscard]] std::vector<Client> const &clients() const;

    /**
     * Returns a list of all depots in the problem instance.
     */
    [[nodiscard]] std::vector<Depot> const &depots() const;

    /**
     * Returns a list of all client groups in the problem instance.
     */
    [[nodiscard]] std::vector<ClientGroup> const &groups() const;

    /**
     * Returns a list of all same-vehicle groups in the problem instance.
     */
    [[nodiscard]] std::vector<SameVehicleGroup> const &
    sameVehicleGroups() const;

    /**
     * Returns a list of all shipments in the problem instance.
     */
    [[nodiscard]] std::vector<Shipment> const &shipments() const;

    /**
     * Returns a list of all vehicle types in the problem instance.
     */
    [[nodiscard]] std::vector<VehicleType> const &vehicleTypes() const;

    /**
     * Returns the distance matrices the routing profiles are built on. A
     * profile's own matrix is :meth:`distanceMatrix`, which may replace a row.
     *
     * .. note::
     *
     *    This method returns a read-only view of the underlying data. No
     *    matrices are copied, but the resulting data cannot be modified in any
     *    way!
     */
    [[nodiscard]] std::vector<Matrix<Distance>> const &distanceMatrices() const;

    /**
     * Returns the duration matrices the routing profiles are built on. A
     * profile's own matrix is :meth:`durationMatrix`, which may replace a row.
     *
     * .. note::
     *
     *    This method returns a read-only view of the underlying data. No
     *    matrices are copied, but the resulting data cannot be modified in any
     *    way!
     */
    [[nodiscard]] std::vector<Matrix<Duration>> const &durationMatrices() const;

    /**
     * Returns the client group at the given index.
     *
     * Parameters
     * ----------
     * group
     *     Group index whose information to retrieve.
     */
    [[nodiscard]] ClientGroup const &group(size_t group) const;

    /**
     * Returns the same-vehicle group at the given index.
     *
     * Parameters
     * ----------
     * group
     *     Group index whose information to retrieve.
     */
    [[nodiscard]] SameVehicleGroup const &sameVehicleGroup(size_t group) const;

    /**
     * Returns the shipment at the given index.
     */
    [[nodiscard]] Shipment const &shipment(size_t shipment) const;

    /**
     * Returns vehicle type data for the given vehicle type.
     *
     * Parameters
     * ----------
     * vehicle_type
     *     Vehicle type number whose information to retrieve.
     */
    [[nodiscard]] VehicleType const &vehicleType(size_t vehicleType) const;

    /**
     * The full travel distance matrix associated with the given routing
     * profile.
     *
     * .. note::
     *
     *    This method returns a read-only view of the underlying data. No
     *    matrix is copied, but the resulting data cannot be modified in any
     *    way!
     *
     * Parameters
     * ----------
     * profile
     *     Routing profile whose associated distance matrix to retrieve.
     */
    [[nodiscard]] inline MatrixView<Distance> const &
    distanceMatrix(size_t profile) const;

    /**
     * The full travel duration matrix associated with the given routing
     * profile.
     *
     * .. note::
     *
     *    This method returns a read-only view of the underlying data. No
     *    matrix is copied, but the resulting data cannot be modified in any
     *    way!
     *
     * Parameters
     * ----------
     * profile
     *     Routing profile whose associated duration matrix to retrieve.
     */
    [[nodiscard]] inline MatrixView<Duration> const &
    durationMatrix(size_t profile) const;

    /**
     * The routing profiles: which matrices each reads, and the row it
     * replaces, if any.
     */
    [[nodiscard]] std::vector<Profile> const &profiles() const;

    /**
     * Per-location penalties (in cost units) for the given routing profile.
     */
    [[nodiscard]] inline std::vector<Cost> const &
    penalties(size_t profile) const;

    /**
     * Penalty incurred by visiting the given location on the given profile.
     */
    [[nodiscard]] inline Cost penalty(size_t profile, size_t location) const;

    /**
     * Whether the two profiles charge every location the same penalty. Routing
     * profiles that differ only in a depot row usually do, so a segment moved
     * between them keeps its penalty.
     */
    [[nodiscard]] inline bool samePenalties(size_t profile, size_t other) const;

    /**
     * Price charged for visiting ``location`` on ``vehicleType``: the lock's
     * price when the location is locked to a vehicle type outside
     * ``vehicleType``'s lock group, else zero.
     */
    [[nodiscard]] inline Cost lockPenalty(size_t vehicleType,
                                          size_t location) const;

    /**
     * Whether any location carries a vehicle lock.
     */
    [[nodiscard]] inline bool hasVehicleLocks() const;

    /**
     * Whether any location carries a penalty or a vehicle lock, on any
     * profile or vehicle type. Without one the penalty channel is zero on
     * every route and proposal.
     */
    [[nodiscard]] inline bool hasPenaltyChannel() const;

    /**
     * The lock group of ``vehicleType``: vehicle types in one group serve
     * each other's locked locations free. A type in no group is its own.
     */
    [[nodiscard]] inline size_t lockGroup(size_t vehicleType) const;

    /**
     * Exclusive vehicle groups: lists of vehicle types of which a solution
     * uses at most one route in total. Groups may overlap, so a vehicle type
     * that pairs a driver with a vehicle sits in its driver's group and in
     * its vehicle's group, and then each driver and each vehicle is used once.
     */
    [[nodiscard]] std::vector<std::vector<size_t>> const &
    exclusiveGroups() const;

    /**
     * Indices into exclusiveGroups() of the groups ``vehicleType`` is in.
     */
    [[nodiscard]] inline std::vector<size_t> const &
    exclusiveGroupsOf(size_t vehicleType) const;

    /**
     * Whether the model sets any exclusive vehicle group.
     */
    [[nodiscard]] inline bool hasExclusiveGroups() const;

    /**
     * Whether the given location may be visited on the given profile.
     */
    [[nodiscard]] inline bool isAllowed(size_t profile, size_t location) const;

    /**
     * Whether the given location is a break client. Depots never are.
     */
    [[nodiscard]] inline bool isBreak(size_t location) const;

    /**
     * Whether the given location is a rest client, a break client that lasts
     * its route's rest duration. Depots never are.
     */
    [[nodiscard]] inline bool isRest(size_t location) const;

    /**
     * How long the given break client lasts on the given vehicle type's
     * routes: its rest duration for a rest, else its break duration.
     */
    [[nodiscard]] inline Duration pauseDuration(VehicleType const &vehicleType,
                                                size_t location) const;

    /**
     * Whether any location is a break client.
     */
    [[nodiscard]] inline bool hasBreaks() const;

    /**
     * Whether no location is a break client and no vehicle type has a break
     * or rest rule. Then no route ever holds, lacks or prices a pause, so the
     * search
     * evaluates its moves with the folds that know nothing of breaks.
     */
    [[nodiscard]] inline bool isBreakFree() const;
    /**
     * Whether the instance has any shipments. Without them every shipment
     * check is vacuous, so search skips them wholesale.
     */
    [[nodiscard]] inline bool hasShipments() const;

    /**
     * Whether the given location is the pickup of a shipment.
     */
    [[nodiscard]] inline bool isShipmentPickup(size_t location) const;

    /**
     * Whether the given location is the delivery of a shipment.
     */
    [[nodiscard]] inline bool isShipmentDelivery(size_t location) const;

    /**
     * The other half of the given location's shipment: the delivery of a
     * pickup, the pickup of a delivery. The location must be in a shipment.
     */
    [[nodiscard]] inline size_t shipmentPartner(size_t location) const;

    /**
     * Load the given location's shipment adds in the given dimension: its
     * amount at a pickup, minus its amount at a delivery, zero elsewhere.
     */
    [[nodiscard]] inline Load shipmentLoad(size_t location,
                                           size_t dimension) const;

    /**
     * Whether any location is forbidden on any profile. When false,
     * :meth:`~is_allowed` is true everywhere and reachability filtering can be
     * skipped wholesale.
     */
    [[nodiscard]] inline bool hasForbiddenLocations() const;

    /**
     * Per location, the profiles that may visit it as a bit mask (bit ``p``
     * for profile ``p``). Empty when nothing is forbidden or there are more
     * than 64 profiles; ask :meth:`~is_allowed` then.
     */
    [[nodiscard]] inline std::vector<uint64_t> const &
    allowedProfileMasks() const;

    /**
     * Whether the given location is hard to place: at most two reachability
     * classes may visit it, while the instance has more than two. A
     * reachability class is a set of profiles that forbid exactly the same
     * locations, so splitting a profile by matrices or penalties alone
     * changes no answer. Search keeps such optional clients from improving
     * removals, since few routes could take them back. Always false for a
     * depot, and false everywhere with two classes or fewer, where a client
     * barred from one still has a whole class left.
     */
    [[nodiscard]] inline bool isHardToPlace(size_t location) const;

    /**
     * Determines whether any of the :meth:`~clients` or :meth:`~depots` in this
     * instance have nonstandard time windows, or if any :meth:`~vehicle_types`
     * have nonstandard shift time windows or latest start constraints.
     */
    [[nodiscard]] inline bool hasTimeWindows() const;

    /**
     * Number of clients in this problem instance.
     */
    [[nodiscard]] size_t numClients() const;

    /**
     * Number of depots in this problem instance.
     */
    [[nodiscard]] size_t numDepots() const;

    /**
     * Number of client groups in this problem instance.
     */
    [[nodiscard]] size_t numGroups() const;

    /**
     * Number of same-vehicle groups in this problem instance.
     */
    [[nodiscard]] size_t numSameVehicleGroups() const;

    /**
     * Number of shipments in this problem instance.
     */
    [[nodiscard]] size_t numShipments() const;

    /**
     * Number of locations in this problem instance, that is, the number of
     * depots plus the number of clients in the instance.
     */
    [[nodiscard]] size_t numLocations() const;

    /**
     * Number of vehicle types in this problem instance.
     */
    [[nodiscard]] size_t numVehicleTypes() const;

    /**
     * Number of vehicles in this problem instance.
     */
    [[nodiscard]] size_t numVehicles() const;

    /**
     * Number of routing profiles in this problem instance.
     */
    [[nodiscard]] size_t numProfiles() const;

    /**
     * Number of load dimensions in this problem instance.
     */
    [[nodiscard]] size_t numLoadDimensions() const;

    /**
     * The load dimensions some client delivers or picks up in, or some vehicle
     * type starts with load in, in ascending order. No route can exceed its
     * capacity in any other dimension.
     */
    [[nodiscard]] inline std::vector<size_t> const &loadedDimensions() const;

    ProblemData(std::vector<Client> clients,
                std::vector<Depot> depots,
                std::vector<VehicleType> vehicleTypes,
                std::vector<Matrix<Distance>> distMats,
                std::vector<Matrix<Duration>> durMats,
                std::vector<ClientGroup> groups = {},
                std::vector<SameVehicleGroup> sameVehicleGroups = {},
                std::vector<std::vector<Cost>> penalties = {},
                std::vector<DynamicBitset> allowed = {},
                std::vector<std::optional<VehicleLock>> locks = {},
                std::vector<Profile> profiles = {},
                std::vector<Shipment> shipments = {},
                std::vector<size_t> lockGroups = {},
                std::vector<std::vector<size_t>> exclusiveGroups = {});

    ProblemData() = delete;
    ProblemData(ProblemData const &) = delete;
    ProblemData &operator=(ProblemData const &) = delete;
};

ProblemData::Location::operator Client const &() const { return *client; }

ProblemData::Location::operator Depot const &() const { return *depot; }

ProblemData::Location ProblemData::location(size_t idx) const
{
    assert(idx < numLocations());
    return idx < depots_.size()
               ? Location{.depot = &depots_[idx]}
               : Location{.client = &clients_[idx - depots_.size()]};
}

MatrixView<Distance> const &ProblemData::distanceMatrix(size_t profile) const
{
    assert(profile < distViews_.size());
    return distViews_[profile];
}

MatrixView<Duration> const &ProblemData::durationMatrix(size_t profile) const
{
    assert(profile < durViews_.size());
    return durViews_[profile];
}

std::vector<Cost> const &ProblemData::penalties(size_t profile) const
{
    assert(profile < penalties_.size());
    return penalties_[profile];
}

bool ProblemData::samePenalties(size_t profile, size_t other) const
{
    assert(profile < penaltyClass_.size() && other < penaltyClass_.size());
    return penaltyClass_[profile] == penaltyClass_[other];
}

Cost ProblemData::penalty(size_t profile, size_t location) const
{
    assert(profile < penalties_.size());
    assert(location < penalties_[profile].size());
    return penalties_[profile][location];
}

Cost ProblemData::lockPenalty(size_t vehicleType, size_t location) const
{
    if (locks_.empty())
        return 0;

    assert(location < locks_.size());
    auto const &lock = locks_[location];
    return lock && lock->vehicleType != vehicleType
                   && lockGroup(lock->vehicleType) != lockGroup(vehicleType)
               ? lock->price
               : 0;
}

bool ProblemData::hasVehicleLocks() const { return !locks_.empty(); }

bool ProblemData::hasPenaltyChannel() const { return hasPenaltyChannel_; }

size_t ProblemData::lockGroup(size_t vehicleType) const
{
    if (lockGroups_.empty())
        return vehicleType;

    assert(vehicleType < lockGroups_.size());
    return lockGroups_[vehicleType];
}

std::vector<size_t> const &
ProblemData::exclusiveGroupsOf(size_t vehicleType) const
{
    assert(vehicleType < typeExclusiveGroups_.size());
    return typeExclusiveGroups_[vehicleType];
}

bool ProblemData::hasExclusiveGroups() const
{
    return !exclusiveGroups_.empty();
}

bool ProblemData::isAllowed(size_t profile, size_t location) const
{
    assert(profile < allowed_.size());
    assert(location < allowed_[profile].size());
    return allowed_[profile][location];
}

bool ProblemData::isBreak(size_t location) const
{
    assert(location < isBreak_.size());
    return isBreak_[location];
}

bool ProblemData::isRest(size_t location) const
{
    assert(location < isRest_.size());
    return isRest_[location];
}

Duration ProblemData::pauseDuration(VehicleType const &vehicleType,
                                    size_t location) const
{
    assert(isBreak(location));
    return isRest(location) ? vehicleType.restDuration
                            : vehicleType.breakDuration;
}

bool ProblemData::hasBreaks() const { return hasBreaks_; }

bool ProblemData::isBreakFree() const { return isBreakFree_; }
bool ProblemData::hasShipments() const { return !shipments_.empty(); }

bool ProblemData::isShipmentPickup(size_t location) const
{
    assert(location < shipmentOf_.size());
    auto const shipment = shipmentOf_[location];
    return shipment != NO_SHIPMENT && shipments_[shipment].pickup == location;
}

bool ProblemData::isShipmentDelivery(size_t location) const
{
    assert(location < shipmentOf_.size());
    auto const shipment = shipmentOf_[location];
    return shipment != NO_SHIPMENT && shipments_[shipment].delivery == location;
}

size_t ProblemData::shipmentPartner(size_t location) const
{
    assert(location < shipmentOf_.size());
    assert(shipmentOf_[location] != NO_SHIPMENT);
    auto const &shipment = shipments_[shipmentOf_[location]];
    return shipment.pickup == location ? shipment.delivery : shipment.pickup;
}

Load ProblemData::shipmentLoad(size_t location, size_t dimension) const
{
    if (shipmentLoads_.empty())
        return 0;

    assert(location * numLoadDimensions_ + dimension < shipmentLoads_.size());
    return shipmentLoads_[location * numLoadDimensions_ + dimension];
}

std::vector<size_t> const &ProblemData::loadedDimensions() const
{
    return loadedDimensions_;
}

bool ProblemData::hasForbiddenLocations() const { return hasForbidden_; }

std::vector<uint64_t> const &ProblemData::allowedProfileMasks() const
{
    return allowedProfiles_;
}

bool ProblemData::isHardToPlace(size_t location) const
{
    assert(location < hardToPlace_.size());
    return hardToPlace_[location];
}

bool ProblemData::hasTimeWindows() const { return hasTimeWindows_; }
}  // namespace ex_vrp

#endif  // EX_VRP_PROBLEMDATA_H
