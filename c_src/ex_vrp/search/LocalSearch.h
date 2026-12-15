#ifndef EX_VRP_SEARCH_LOCALSEARCH_H
#define EX_VRP_SEARCH_LOCALSEARCH_H

#include "BreakRepair.h"
#include "CostEvaluator.h"
#include "LocalSearchOperator.h"
#include "PerturbationManager.h"
#include "ProblemData.h"
#include "RandomNumberGenerator.h"
#include "Route.h"
#include "SearchSpace.h"
#include "Solution.h"  // ex_vrp::search::Solution
#include "SwapTails.h"

#include <chrono>
#include <functional>
#include <limits>
#include <stdexcept>
#include <utility>
#include <vector>

namespace ex_vrp::search
{
class LocalSearch
{
    ProblemData const &data;

    // Stores the node-based solution representation used during LS.
    Solution solution_;

    // Manages the granular neighbourhood, promising clients, and the order in
    // which nodes and routes are searched.
    SearchSpace searchSpace_;

    // Perturbation manager that determines the size of the perturbation during
    // each LS invocation.
    PerturbationManager &perturbationManager_;

    // Places break clients, which the neighbourhoods cannot propose.
    BreakRepair breakRepair_;

    std::vector<NodeOperator *> nodeOps;
    std::vector<RouteOperator *> routeOps;

    // The longest span, on either side, that any node operator moves.
    size_t maxNodeOpSpan_ = 0;

    std::vector<int> lastTestedNodes;   // tracks node operator evaluation
    std::vector<int> lastTestedRoutes;  // tracks route operator evaluation
    std::vector<int> lastUpdated;       // tracks when routes were last modified

    // Maps each client to the same-vehicle groups it belongs to.
    std::vector<std::vector<size_t>> clientToSameVehicleGroups_;

    // Whether each location is in some same-vehicle group: one byte to read
    // where wouldViolateSameVehicle() is a call and a vector header, for the
    // node pairs whose clients are in none, which is nearly all of them.
    std::vector<char> inSameVehicleGroup_;

    [[nodiscard, gnu::always_inline]] inline bool
    mayViolateSameVehicle(Route::Node const *U, Route const *target) const
    {
        return inSameVehicleGroup_[U->client()]
               && wouldViolateSameVehicle(U, target);
    }

    // Moves a whole route to an empty route of another vehicle type, for the
    // re-type moves below. Its own instance, so its statistics stay apart
    // from the node operator's.
    SwapTails retypeOp_;

    // For each vehicle type, the other vehicle types it shares an exclusive
    // group with, ascending. Empty without exclusive groups.
    std::vector<std::vector<size_t>> exclusiveNeighbours_;

    // Scratch for the routes holding a vehicle type's exclusive groups.
    std::vector<Route *> holders_;

    // Hands U's whole load to a vehicle type it shares an exclusive group
    // with: alone, when that type's groups are free once U is empty, or
    // together with the one route V that holds them, whose load then moves to
    // a third type in turn. With a vehicle type per driver and vehicle pair,
    // the first changes the driver of a load to an idle one, the second swaps
    // the drivers of two loads. No node move can do the second, since each
    // half alone uses a driver the other still holds.
    bool applyRetypeMoves(Route *U,
                          int lastTested,
                          CostEvaluator const &costEvaluator);

    // Whether U's clients may all go to the vehicle type of route to: U has a
    // single trip, to's profile reaches them, and no same-vehicle group is
    // split.
    bool mayRetype(Route const *U, Route const *to) const;

    // Exact change in cost when U's whole load moves to the empty route to.
    Cost
    retypeCost(Route *U, Route *to, CostEvaluator const &costEvaluator) const;

    // Whether two vehicle types share an exclusive group.
    bool shareExclusiveGroup(size_t type, size_t other) const;

    // An empty vehicle type that one route holds, and a chain of routes that
    // frees it: the holder moves to another type, which is free or held by
    // one route that moves on in turn, up to MAX_CHAIN links. This is an
    // augmenting path: with drivers and vehicles, a free vehicle whose drivers
    // are all busy opens once one of them moves to another vehicle, whose
    // driver moves on, until a free driver is reached.
    struct Augment
    {
        size_t type = 0;  // the empty type that cannot open
        // Each route on the chain and the type it moves to, from the holder
        // of type outward.
        std::vector<std::pair<Route *, size_t>> links;
    };

    static constexpr size_t MAX_CHAIN = 4;

    // Per vehicle type, whether its first empty route may open, and the
    // augments, as of the occupancy when they were worked out: which routes
    // are empty. They are refreshed when a route opens or closes, and as a
    // route's clients may have changed since, a chain is checked against the
    // solution itself before it applies.
    std::vector<char> openable_;
    std::vector<Augment> augments_;
    std::vector<char> wasEmpty_;  // per route, as update() last saw it
    size_t occupancy_ = 0;        // bumped when a route opens or closes
    size_t exclusiveStamp_ = std::numeric_limits<size_t>::max();

    // Scratch for the chain search: a route that must move, the step whose
    // route's new type it holds, and that type.
    struct ChainStep
    {
        Route *route = nullptr;
        size_t parent = 0;
        size_t heldType = 0;
    };

    std::vector<ChainStep> chainSteps_;
    std::vector<Route *> chainHolders_;

    void refreshExclusive();

    // Marks the exclusive cache stale after routes changed outside update().
    void resetExclusive();

    // Searches the shortest chain that frees type, whose one holder is
    // holder, and adds it to augments_ if there is one.
    void addAugment(size_t type, Route *holder);

    // Whether augment can still be applied, and with it every group of its
    // type and links is free once its routes have moved; freed, if given,
    // is a route that empties as well.
    bool augmentHolds(Augment const &augment, Route const *freed);

    // Moves U, routed or not, into an empty route that cannot open, while the
    // chain of routes holding it moves to other types: no single move of any
    // link improves, as the first is barred and the others only free a
    // driver or vehicle.
    void applyAugmentMoves(Route::Node *U, CostEvaluator const &costEvaluator);

    // Routes beyond one per exclusive group, for asserting that no move adds
    // one.
    size_t numExclusiveViolations() const;

    size_t numUpdates_ = 0;         // modification counter
    bool searchCompleted_ = false;  // No further improving move found?

    // Timeout tracking
    std::chrono::steady_clock::time_point timeout_deadline_;
    bool has_timeout_ = false;

    // Load an initial solution that we will attempt to improve.
    void loadSolution(ex_vrp::Solution const &solution);

    // Tests the node pair (U, V).
    bool applyNodeOps(Route::Node *U,
                      Route::Node *V,
                      CostEvaluator const &costEvaluator);

    // Tests the route pair (U, V).
    bool applyRouteOps(Route *U, Route *V, CostEvaluator const &costEvaluator);

    // Tests a move removing the given reload depot.
    void applyDepotRemovalMove(Route::Node *U,
                               CostEvaluator const &costEvaluator);

    // Tests moves involving empty routes.
    void applyEmptyRouteMoves(Route::Node *U,
                              CostEvaluator const &costEvaluator);

    // Tests moves involving missing or optional clients.
    void applyOptionalClientMoves(Route::Node *U,
                                  CostEvaluator const &costEvaluator);

    // Inserts the unrouted delivery U at its cheapest place after its pickup,
    // removing the optional client on that route whose removal makes this
    // improve the most.
    void insertAfterPickupEjecting(Route::Node *U,
                                   CostEvaluator const &costEvaluator);

    // Tests moves involving clients in client groups.
    void applyGroupMoves(Route::Node *U, CostEvaluator const &costEvaluator);

    // Checks if moving U to targetRoute would violate same-vehicle constraints.
    bool wouldViolateSameVehicle(Route::Node const *U,
                                 Route const *targetRoute) const;

    // Whether two routes are driven by the same vehicle: they are one route,
    // or their vehicle types share a non-empty name (shifts of one vehicle).
    // A same-vehicle group may spread over such routes.
    bool sameVehicle(Route const *route, Route const *other) const;

    // Checks if the other half of U's or V's shipment, which a move between
    // their routes may carry along, would violate same-vehicle constraints.
    [[gnu::noinline]] bool
    wouldPartnerViolateSameVehicle(Route::Node const *U,
                                   Route::Node const *V) const;

    // Checks if U is forbidden from targetRoute.
    bool wouldViolateForbidden(Route::Node const *U,
                               Route const *targetRoute) const;

    // How far each node of a pair on different routes may carry its route's
    // clients onto the other route before reaching one that route's profile
    // forbids, answered once for every node operator the pair is offered to.
    // uFree is the offset from U of the first such client within the longest
    // span any node operator moves, or that span when there is none; vFree
    // likewise from V. Unrestricted pairs cannot violate anything.
    struct ForbiddenReach
    {
        bool unrestricted;
        size_t uFree;
        size_t vFree;
    };

    ForbiddenReach forbiddenReach(Route::Node const *U,
                                  Route::Node const *V) const;

    // The offset from U of the first of the span nodes starting at U that is
    // forbidden from targetRoute, or span when none is.
    size_t firstForbidden(Route::Node const *U,
                          size_t span,
                          Route const *targetRoute) const;

    // Checks whether swapping the tails behind U and V would land a client on
    // a route whose profile forbids it.
    bool wouldTailSwapViolateForbidden(Route::Node const *U,
                                       Route::Node const *V) const;

    // The last index on route of a client that profile forbids, or 0 when
    // there is none. A tail behind index idx crosses a forbidden client
    // exactly when this is above idx. Cached per route and profile until the
    // route next updates, since tail swaps ask it for every pair.
    size_t lastForbiddenIdx(Route const *route, size_t profile) const;

    struct LastForbidden
    {
        size_t numUpdates = std::numeric_limits<size_t>::max();
        size_t idx = 0;
    };

    // Indexed by route index times the number of profiles plus the profile.
    mutable std::vector<LastForbidden> lastForbidden_;

    // An attempt by improveWithMultiTrip() to give a client a trip of its own
    // depends only on the client and the route, so one that failed fails
    // again while the route is as it was. A failed attempt is undone, which
    // updates the route without changing it, so each route carries a stamp
    // that only a lasting change renews: the update count after that change,
    // kept while the update count stays at sameSince.
    struct RouteStamp
    {
        size_t stamp = std::numeric_limits<size_t>::max();
        size_t sameSince = std::numeric_limits<size_t>::max();
    };

    std::vector<RouteStamp> routeStamp_;  // per route

    // The route's stamp, renewed if it changed since the last call.
    size_t stampOf(Route const *route);

    // Per client, the route and its stamp when it last failed to take the
    // client in a trip of its own.
    struct FailedTrip
    {
        Route const *route = nullptr;
        size_t stamp = 0;
    };

    std::vector<FailedTrip> failedTrip_;

    // Checks whether applying nodeOp to the pair (U, V) would land a client on
    // a route whose profile forbids it. Dispatches on the operator's own
    // account of which nodes it moves, so it is exact rather than merely safe:
    // an operator moving span nodes from U crosses a forbidden one exactly when
    // the pair's uFree is below that span. Only for a restricted reach: an
    // unrestricted one bars nothing, which tryNodeOp() tests inline.
    bool wouldMoveViolateForbidden(NodeOperator const &nodeOp,
                                   Route::Node const *U,
                                   Route::Node const *V,
                                   ForbiddenReach const &reach) const;

    // The node operators applyNodeOps() tries from call sites of their own,
    // one per position in nodeOps. The order is fixed for a whole search, so
    // each site always reaches the same operator and its virtual calls are
    // predicted, where one loop site cycling through every operator
    // mispredicts nearly every call. Operators past these positions share a
    // loop.
    static constexpr size_t NODE_OP_SITES = 8;

    template <size_t... Site>
    bool tryNodeOpsAtSites(std::index_sequence<Site...>,
                           NodeOperator *const *ops,
                           size_t numOps,
                           Route::Node *U,
                           Route::Node *V,
                           CostEvaluator const &costEvaluator,
                           ForbiddenReach const &reach);

    // Evaluates nodeOp on (U, V) and makes its move if that improves and may
    // be made. Returns whether it made the move.
    [[gnu::always_inline]] inline bool
    tryNodeOp(NodeOperator &nodeOp,
              Route::Node *U,
              Route::Node *V,
              CostEvaluator const &costEvaluator,
              ForbiddenReach const &reach);

    // Makes the improving move nodeOp found on (U, V), unless it would split
    // a same-vehicle group or break a shipment. Returns whether it made it.
    [[gnu::noinline]] bool applyImproving(NodeOperator &nodeOp,
                                          Route::Node *U,
                                          Route::Node *V,
                                          Cost deltaCost,
                                          CostEvaluator const &costEvaluator);

    // Checks whether the route operators may exchange clients between these
    // two routes, that is, whether every client on each is allowed on the
    // other's profile.
    bool mayExchangeClients(Route const *U, Route const *V) const;

    // Checks if U is hard to place (reachable from very few reachability
    // classes); see ProblemData::isHardToPlace.
    bool isHardToPlace(Route::Node const *U) const;

    // Tries to unite same-vehicle group members that are on different routes.
    void applySameVehicleRepair(Route::Node *U,
                                CostEvaluator const &costEvaluator);

    // Checks if swapping tails at U and V would split any SVG group.
    bool wouldTailSwapSplitSVG(Route::Node const *U,
                               Route::Node const *V) const;

    // Checks whether the clients in the tail behind split, which a tail swap
    // carries to the route of otherSplit, leave a group partner behind on a
    // vehicle they rode before the swap and do not ride after it.
    bool tailLeavesPartnerBehind(Route::Node const *split,
                                 Route::Node const *otherSplit) const;

    // Updates solution state after an improving local search move.
    void update(Route *U, Route *V);

    // Whether every routed shipment delivery follows its pickup on the same
    // route and trip. For debug assertions after each applied move.
    bool shipmentsIntact() const;

    // How far a search may go. A search inside an iteration starts from a
    // perturbed local optimum and stops after a fixed number of steps, which
    // guards against moves that oscillate. A descent that builds a solution
    // from scratch also continues past them, for as long as each step still
    // lowers the penalised cost: on 10,000 clients the fixed steps stop it
    // 2.5% short.
    enum class Reach
    {
        FixedSteps,
        UntilConverged,
    };

    // Performs search on the currently loaded solution.
    void search(CostEvaluator const &costEvaluator,
                Reach reach = Reach::FixedSteps);

    // Performs intensify on the currently loaded solution.
    void intensify(CostEvaluator const &costEvaluator);

    // Runs BreakRepair on every non-empty route until it settles. Returns
    // whether anything changed.
    bool repairBreaks(CostEvaluator const &costEvaluator);

    // Penalised cost of the loaded solution: its routes, and the prizes of
    // the clients it leaves out.
    Cost penalisedCost(CostEvaluator const &costEvaluator) const;

    // Pre-pass for initial solution: inserts most-constrained clients first
    // (fewest reachable routes), ensuring zone-restricted clients get their
    // preferred vehicles before unrestricted clients fill them.
    void insertConstrainedFirst(CostEvaluator const &costEvaluator);

    // Marks missing clients as promising: required clients, prize clients,
    // and first members of required groups, to ensure they get inserted.
    void markMissingAsPromising();

    // Repairs routes with forbidden window violations by moving late
    // clients to new trips.  One-time pass after main search.
    void repairForbiddenWindowRoutes(CostEvaluator const &costEvaluator);

    // Tries to insert unassigned clients with prizes by creating new trips.
    // This is a one-time pass after the main search, not iterative.
    void improveWithMultiTrip(CostEvaluator const &costEvaluator,
                              bool skipFeasibility = false);

    // Final safety net: removes clients from routes where forbidden window
    // delays push service past tw_late.  Runs after all other post-processing.
    void stripForbiddenWindowViolations();

    // Last-resort: strip non-required clients from routes that remain
    // infeasible due to forbidden window time warp.
    void stripInfeasibleForbiddenWindowClients();

public:
    /**
     * Simple data structure that tracks statistics about the number of local
     * search moves applied to the most recently improved solution.
     *
     * Attributes
     * ----------
     * num_moves
     *     Number of evaluated node and route operator moves.
     * num_improving
     *     Number of evaluated moves that led to an objective improvement.
     * num_updates
     *     Total number of changes to the solution. This always includes the
     *     number of evaluated improving moves, but also e.g. insertion of
     *     required but missing clients.
     */
    struct Statistics
    {
        // Number of evaluated moves, that is, number of evaluations of a node
        // or route operator.
        size_t const numMoves;

        // Number of evaluated moves that led to an objective improvement.
        size_t const numImproving;

        // Number of times the solution has been modified in some way.
        size_t const numUpdates;
    };

    /**
     * Adds a local search operator that works on node/client pairs U and V.
     */
    void addNodeOperator(NodeOperator &op);

    /**
     * Adds a local search operator that works on route pairs U and V.
     */
    void addRouteOperator(RouteOperator &op);

    /**
     * Returns the node operators in use. Note that there is no defined
     * ordering.
     */
    std::vector<NodeOperator *> const &nodeOperators() const;

    /**
     * Returns the route operators in use. Note that there is no defined
     * ordering.
     */
    std::vector<RouteOperator *> const &routeOperators() const;

    /**
     * Set neighbourhood structure to use by the local search. For each client,
     * the neighbourhood structure is a vector of nearby clients. Depots have
     * no nearby client.
     */
    void setNeighbours(SearchSpace::Neighbours neighbours);

    /**
     * Returns the current neighbourhood structure.
     */
    SearchSpace::Neighbours const &neighbours() const;

    /**
     * Returns search statistics for the currently loaded solution.
     */
    Statistics statistics() const;

    /**
     * Iteratively calls ``search()`` and ``intensify()`` until no further
     * improvements are made.
     */
    ex_vrp::Solution operator()(ex_vrp::Solution const &solution,
                                CostEvaluator const &costEvaluator,
                                bool exhaustive = false,
                                int64_t timeout_ms = 0);

    /**
     * Performs regular (node-based) local search around the given solution,
     * and returns a new, hopefully improved solution.
     */
    ex_vrp::Solution search(ex_vrp::Solution const &solution,
                            CostEvaluator const &costEvaluator,
                            int64_t timeout_ms = 0);

    /**
     * Performs a more intensive route-based local search around the given
     * solution, and returns a new, hopefully improved solution.
     */
    ex_vrp::Solution intensify(ex_vrp::Solution const &solution,
                               CostEvaluator const &costEvaluator);

    /**
     * Shuffles the order in which the node and route pairs are evaluated, and
     * the order in which operators are applied.
     */
    void shuffle(RandomNumberGenerator &rng);

    LocalSearch(ProblemData const &data,
                SearchSpace::Neighbours neighbours,
                PerturbationManager &perturbationManager);
};
}  // namespace ex_vrp::search

#endif  // EX_VRP_SEARCH_LOCALSEARCH_H
