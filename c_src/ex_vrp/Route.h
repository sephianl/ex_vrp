#ifndef EX_VRP_ROUTE_H
#define EX_VRP_ROUTE_H

#include "Measure.h"
#include "PauseWalk.h"
#include "ProblemData.h"
#include "RandomNumberGenerator.h"
#include "Trip.h"

#include <iosfwd>
#include <optional>
#include <vector>

namespace ex_vrp
{
/**
 * Route(data: ProblemData, visits: list[int] | list[Trip], vehicle_type: int)
 *
 * A simple class that stores the route plan and some statistics. Internally,
 * a route consists of one or more :class:`Trip` objects.
 */
class Route
{
    using Client = size_t;
    using Depot = size_t;
    using VehicleType = size_t;
    using Trips = std::vector<Trip>;
    using Visits = std::vector<Client>;

    // Validates the consistency of the constructed instance.
    void validate(ProblemData const &data) const;

    // Creates the data returned by ``schedule()``.
    void makeSchedule(ProblemData const &data);

    // Both clocks over the whole route, folded together; empty without a
    // break rule or clients.
    [[nodiscard]] BreakClocks foldClocks(ProblemData const &data) const;

    // Under a rest rule: places the route's breaks and rests with PauseWalk,
    // keeping those already on it, and prices its duration with them. The
    // schedule then takes them from pauses_.
    void walkPauses(ProblemData const &data);

public:
    /**
     * A break or rest under a rest rule, where PauseWalk placed it: on the
     * leg into the ``leg``-th located node after the start depot (reload
     * depots and the end depot included), after driving ``at`` of it.
     * ``client`` is the pause client on the route it is, or the number of
     * locations when the walk placed it itself.
     */
    struct Pause
    {
        size_t leg = 0;
        Duration at;
        PauseKind kind = PauseKind::BREAK;
        size_t client = 0;
    };
    /**
     * Forward iterator through the clients visited by this route.
     */
    class Iterator
    {
        Route const *route_ = nullptr;
        size_t trip_ = 0;
        size_t idx_ = 0;

    public:
        using iterator_category = std::forward_iterator_tag;
        using difference_type = std::ptrdiff_t;
        using value_type = Client;

        Iterator(Route const &route, size_t idx);

        Iterator() = default;
        Iterator(Iterator const &other) = default;
        Iterator(Iterator &&other) = default;

        Iterator &operator=(Iterator const &other) = default;
        Iterator &operator=(Iterator &&other) = default;

        bool operator==(Iterator const &other) const;

        Client operator*() const;

        Iterator operator++(int);
        Iterator &operator++();
    };

    /**
     * Simple object that stores some data about a client or depot visit.
     *
     * Attributes
     * ----------
     * location : int
     *     Index of the visited location (client or depot).
     * trip : int
     *     Index of the trip visiting this location.
     * start_service : int
     *     Time at which service begins.
     * end_service : int
     *     Time at which service completes.
     * service_duration : int
     *     Duration of the service.
     * wait_duration : int
     *     If the vehicle arrives early, this is the duration it has to wait
     *     until it can begin service.
     * time_warp : int
     *     If the vehicle arrives late, this is the duration it has to 'travel
     *     back in time' to begin service. Non-zero time warp indicates an
     *     infeasible route.
     */
    struct ScheduledVisit
    {
        size_t const location = 0;
        size_t const trip = 0;
        Duration const startService = 0;
        Duration const endService = 0;
        Duration const waitDuration = 0;
        Duration const timeWarp = 0;

        ScheduledVisit(size_t location,
                       size_t trip,
                       Duration startService,
                       Duration endService,
                       Duration waitDuration,
                       Duration timeWarp);

        [[nodiscard]] Duration serviceDuration() const;
    };

private:
    Trips trips_ = {};
    std::vector<ScheduledVisit> schedule_ = {};  // Client visit schedule data
    std::vector<Pause> pauses_ = {};             // Under a rest rule only
    Distance distance_ = 0;        // Total travel distance on this route
    Cost distanceCost_ = 0;        // Total cost of travel distance
    Distance excessDistance_ = 0;  // Excess travel distance
    std::vector<Load> delivery_;   // Total delivery amount served on this route
    std::vector<Load> pickup_;     // Total pickup amount gathered on this route
    std::vector<Load> excessLoad_;   // Excess pickup or delivery demand
    Duration duration_ = 0;          // Total duration of this route
    Duration overtime_ = 0;          // Total overtime of this route
    Cost durationCost_ = 0;          // Total cost of route duration
    Duration timeWarp_ = 0;          // Total time warp on this route
    Duration durationExcess_ = 0;    // Net duration past max_duration
    Duration driveExcess_ = 0;       // Travel past max_drive
    Duration clockExcess_ = 0;       // Travel past max_drive_between_breaks
    Duration workClockExcess_ = 0;   // Work past max_work_between_breaks
    Duration dutyExcess_ = 0;        // Duty and driving past the duty limits
    Duration travel_ = 0;            // Total *travel* duration on this route
    Duration service_ = 0;           // Total *service* duration on this route
    Duration breaks_ = 0;            // Total break duration on this route
    size_t numBreaks_ = 0;           // Break clients on this route
    Duration startTime_ = 0;         // (earliest) start time of this route
    Duration slack_ = 0;             // Total time slack on this route
    Cost prizes_ = 0;                // Total value of prizes on this route
    Cost reloadCost_ = 0;            // Total reload cost on this route
    Cost penaltyCost_ = 0;           // Total location penalty on this route
    Cost lockCost_ = 0;              // Lock share of penaltyCost_
    size_t numForbiddenVisits_ = 0;  // Visits this route's profile forbids

    VehicleType vehicleType_;  // Type of vehicle
    Depot startDepot_;         // Assigned start depot
    Depot endDepot_;           // Assigned end depot

public:
    [[nodiscard]] bool empty() const;

    /**
     * Returns the number of clients visited by this route, breaks included.
     */
    [[nodiscard]] size_t size() const;

    /**
     * Returns the number of clients visited by this route, less its breaks:
     * those are the solver's own.
     */
    [[nodiscard]] size_t numClients() const;

    /**
     * Under a rest rule, the route's breaks and rests where PauseWalk placed
     * them, in order; empty otherwise.
     */
    [[nodiscard]] std::vector<Pause> const &pauses() const;

    /**
     * Returns the number of trips in this route.
     */
    [[nodiscard]] size_t numTrips() const;

    [[nodiscard]] Client operator[](size_t idx) const;

    [[nodiscard]] Iterator begin() const;
    [[nodiscard]] Iterator end() const;

    /**
     * Returns the trips that make up this route.
     */
    [[nodiscard]] Trips const &trips() const;

    /**
     * Returns the trip at the given index.
     */
    [[nodiscard]] Trip const &trip(size_t idx) const;

    /**
     * Route visits, as a list of clients.
     */
    [[nodiscard]] Visits visits() const;

    /**
     * Statistics about each visit and the overall route schedule. This includes
     * all client visits, but also starting and leaving depots.
     *
     * .. note::
     *
     *    The schedule assumes the route starts at :meth:`~start_time`. Starting
     *    later may be feasible, but shifts the schedule.
     */
    [[nodiscard]] std::vector<ScheduledVisit> const &schedule() const;

    /**
     * Total distance travelled on this route.
     */
    [[nodiscard]] Distance distance() const;

    /**
     * Total cost of the distance travelled on this route.
     */
    [[nodiscard]] Cost distanceCost() const;

    /**
     * Distance in excess of the vehicle's distance constraints. Sums two
     * independent violations: the whole route beyond ``max_distance``, and
     * each individual trip beyond ``max_distance_per_trip``. A route can
     * breach either, both, or neither, and both are penalised at the same
     * rate, so this single figure is what the cost evaluator prices.
     */
    [[nodiscard]] Distance excessDistance() const;

    /**
     * Total client delivery load on this route.
     */
    [[nodiscard]] std::vector<Load> const &delivery() const;

    /**
     * Total client pickup load on this route.
     */
    [[nodiscard]] std::vector<Load> const &pickup() const;

    /**
     * Pickup or delivery loads in excess of the vehicle's capacity.
     */
    [[nodiscard]] std::vector<Load> const &excessLoad() const;

    /**
     * Total route duration, including travel, service, waiting and overtime.
     */
    [[nodiscard]] Duration duration() const;

    /**
     * Overtime incurred on this route.
     */
    [[nodiscard]] Duration overtime() const;

    /**
     * Total cost of the duration of this route, including overtime.
     */
    [[nodiscard]] Cost durationCost() const;

    /**
     * Total duration of client service on this route.
     */
    [[nodiscard]] Duration serviceDuration() const;

    /**
     * Amount of time warp incurred on this route.
     */
    [[nodiscard]] Duration timeWarp() const;

    /**
     * Travel duration past the vehicle type's ``max_drive``, which is also
     * counted in :meth:`time_warp`.
     */
    [[nodiscard]] Duration driveExcess() const;

    /**
     * Travel duration past the vehicle type's ``max_drive_between_breaks``,
     * summed over the stretches between breaks, which is also counted in
     * :meth:`time_warp`.
     */
    [[nodiscard]] Duration clockExcess() const;

    /**
     * Work (travel plus service) past the vehicle type's
     * ``max_work_between_breaks``, summed over the stretches between breaks,
     * which is also counted in :meth:`time_warp`.
     */
    [[nodiscard]] Duration workClockExcess() const;

    /**
     * Under a rest rule, duty and driving past a duty period's limits that
     * no rest PauseWalk places fixes, such as a service longer than a period,
     * summed over the periods (see PauseWalk for the reduced and extended
     * ones). Zero without a rest rule. Also counted in :meth:`time_warp`.
     */
    [[nodiscard]] Duration dutyExcess() const;

    /**
     * The part of :meth:`~timeWarp` that is an actual shift along the
     * timeline, used to derive clock times such as :meth:`~endTime`.
     * Excludes penalty-only terms folded into :meth:`~timeWarp` that do not
     * move when the route starts or ends (today, the net duration past
     * ``max_duration``, :meth:`~driveExcess`, :meth:`~clockExcess`,
     * :meth:`~workClockExcess` and :meth:`~dutyExcess`).
     */
    [[nodiscard]] Duration timelineTimeWarp() const;

    /**
     * Total duration of travel on this route.
     */
    [[nodiscard]] Duration travelDuration() const;

    /**
     * Total waiting duration on this route. Breaks are rest, not waiting.
     */
    [[nodiscard]] Duration waitDuration() const;

    /**
     * Start time of this route. This is the earliest possible time at which
     * the route can leave the depot and have a minimal duration and time warp.
     * If there is positive :meth:`~slack`, the start time can be delayed by at
     * most :meth:`~slack` time units without increasing the total (minimal)
     * route duration, or time warp.
     *
     * .. note::
     *
     *    It may be possible to leave before the start time (if the vehicle's
     *    time window allows for it). That will introduce additional waiting
     *    time, such that the route duration will then no longer be minimal.
     *    Delaying departure by more than :meth:`~slack` time units always
     *    increases time warp, which could turn the route infeasible.
     */
    [[nodiscard]] Duration startTime() const;

    /**
     * End time of the route. This is equivalent to
     * ``start_time + duration - timeline_time_warp``: :meth:`~time_warp`
     * itself is not a timeline shift when it includes penalty-only terms such
     * as drive excess.
     */
    [[nodiscard]] Duration endTime() const;

    /**
     * Time by which departure from the depot can be delayed without resulting
     * in (additional) time warp or increased route duration.
     */
    [[nodiscard]] Duration slack() const;

    /**
     * Earliest time at which this route can leave the depot. Follows from the
     * release times of clients visited on the first trip of this route.
     *
     * .. note::
     *
     *    The route's release time should not be later than its start time,
     *    unless the route has time warp.
     */
    [[nodiscard]] Duration releaseTime() const;

    /**
     * Total prize value collected on this route.
     */
    [[nodiscard]] Cost prizes() const;

    /**
     * Total reload cost incurred on this route.
     */
    [[nodiscard]] Cost reloadCost() const;

    /**
     * Total location penalty cost incurred on this route.
     *
     * This is a real objective term in micro-euros, charged once for each
     * client visited, and not an infeasibility penalty.
     */
    [[nodiscard]] Cost penaltyCost() const;

    /**
     * Lock share of this route's penalty cost.
     *
     * The part of :meth:`~penaltyCost` charged by vehicle locks.
     */
    [[nodiscard]] Cost lockCost() const;

    /**
     * Number of clients on this route that its own routing profile forbids.
     *
     * Always zero for a route the search produced, since forbidden locations
     * are pruned rather than priced. A nonzero count means a constraint
     * violation reached the objective unnoticed, so this is a backstop for
     * routes built from outside the search — and for gaps in it.
     */
    [[nodiscard]] size_t numForbiddenVisits() const;

    /**
     * Index of the type of vehicle used on this route.
     */
    [[nodiscard]] VehicleType vehicleType() const;

    /**
     * Location index of the route's starting depot.
     */
    [[nodiscard]] Depot startDepot() const;

    /**
     * Location index of the route's ending depot.
     */
    [[nodiscard]] Depot endDepot() const;

    /**
     * Returns whether this route is feasible.
     */
    [[nodiscard]] bool isFeasible() const;

    /**
     * Returns whether this route violates capacity constraints.
     */
    [[nodiscard]] bool hasExcessLoad() const;

    /**
     * Returns whether this route violates maximum distance constraints.
     */
    [[nodiscard]] bool hasExcessDistance() const;

    /**
     * Returns whether this route violates time window or maximum duration
     * constraints.
     */
    [[nodiscard]] bool hasTimeWarp() const;

    bool operator==(Route const &other) const;

    Route &operator=(Route const &other) = default;
    Route &operator=(Route &&other) = default;

    Route() = delete;

    Route(Route const &other) = default;
    Route(Route &&other) = default;

    Route(ProblemData const &data, Trips trips, VehicleType vehicleType);

    Route(ProblemData const &data, Visits visits, VehicleType vehicleType);
};
}  // namespace ex_vrp

std::ostream &operator<<(std::ostream &out, ex_vrp::Route const &route);

#endif  // EX_VRP_ROUTE_H
