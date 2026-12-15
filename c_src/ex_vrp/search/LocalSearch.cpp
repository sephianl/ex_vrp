#include "LocalSearch.h"
#include "DynamicBitset.h"
#include "Measure.h"
#include "Trip.h"
#include "primitives.h"

#include <algorithm>
#include <cassert>
#include <chrono>
#include <cstring>
#include <numeric>

using ex_vrp::Solution;
using ex_vrp::search::LocalSearch;
using ex_vrp::search::NodeOperator;
using ex_vrp::search::RouteOperator;
using ex_vrp::search::SearchSpace;

namespace
{
// Whether any vehicle type may reload, and so open a trip of its own.
bool anyVehicleReloads(ex_vrp::ProblemData const &data)
{
    for (size_t vehType = 0; vehType != data.numVehicleTypes(); ++vehType)
        if (!data.vehicleType(vehType).reloadDepots.empty())
            return true;

    return false;
}

// Whether client belongs to a required client group. The group operator keeps
// exactly one such member in the solution, and a solution missing it is not
// priced as worse, so no other move may take it out: the search would see a
// saving, then have to put it back.
bool inRequiredGroup(ex_vrp::ProblemData const &data,
                     ex_vrp::ProblemData::Client const &client)
{
    return client.group && data.group(*client.group).required;
}
}  // namespace

ex_vrp::Solution LocalSearch::operator()(ex_vrp::Solution const &solution,
                                         CostEvaluator const &costEvaluator,
                                         bool exhaustive,
                                         int64_t timeout_ms)
{
    loadSolution(solution);

    if (!exhaustive)
    {
        perturbationManager_.perturb(solution_, searchSpace_, costEvaluator);
        if (data.hasExclusiveGroups())  // perturbation does not update()
            resetExclusive();
    }

    markMissingAsPromising();

    // Set up timeout tracking.  Always apply a safety deadline to
    // prevent infinite loops caused by oscillating moves (e.g.
    // forbidden-window cost evaluation inaccuracies in multi-trip
    // instances).  The default of 5 seconds is generous — normal
    // invocations complete in < 5 ms.
    static constexpr int64_t SAFETY_TIMEOUT_MS = 5000;
    has_timeout_ = true;
    timeout_deadline_ = std::chrono::steady_clock::now()
                        + std::chrono::milliseconds(
                            timeout_ms > 0 ? timeout_ms : SAFETY_TIMEOUT_MS);

    static constexpr int MAX_OUTER_ITERS = 15;
    auto previousCost = std::numeric_limits<Cost>::max();
    for (int outerIter = 0; outerIter < MAX_OUTER_ITERS; ++outerIter)
    {
        search(costEvaluator);

        // Check timeout after search
        if (has_timeout_
            && std::chrono::steady_clock::now() >= timeout_deadline_)
            break;

        auto const numUpdates = numUpdates_;

        intensify(costEvaluator);

        // Check timeout after intensify
        if (has_timeout_
            && std::chrono::steady_clock::now() >= timeout_deadline_)
            break;

        // Changed breaks count as updates, so the next round searches the
        // routes as they now are.
        auto const breaksChanged = repairBreaks(costEvaluator);

        if (numUpdates_ == numUpdates)
            // Then intensify (route search) did not do any additional
            // updates, so the solution is locally optimal.
            break;

        // The search prices a missing break as virtual, then works around the
        // real one repair places, and the two can return each other to the
        // same solution round after round. Another round is only worth it
        // while the rounds that moved breaks keep lowering the cost.
        if (breaksChanged)
        {
            auto const cost = penalisedCost(costEvaluator);
            if (cost >= previousCost)
                break;

            previousCost = cost;
        }
    }

    // Re-insert unassigned prize clients as multi-trip after ILS
    // perturbation may have dismantled multi-trip structures.
    improveWithMultiTrip(costEvaluator);

    // Strip clients from trips where forbidden window delays push
    // service past tw_late.
    stripForbiddenWindowViolations();

    // Re-insert stripped clients: stripFW may remove clients from bad
    // trip orderings (e.g. C4 first), but improveWithMultiTrip can
    // insert them at earlier trip boundaries in the correct time order.
    improveWithMultiTrip(costEvaluator, true);  // skip feasibility

    // Clock overrun is time warp, so breaks go first: the strip below must
    // not mistake a missing break for a forbidden window violation.
    repairBreaks(costEvaluator);

    // Last resort: if any route with forbidden windows is still
    // infeasible, strip non-required clients until feasible.
    stripInfeasibleForbiddenWindowClients();

    // The strip can leave a route with stale breaks, or none at all. Every
    // route handed back has its breaks in place, as virtual ones are not.
    repairBreaks(costEvaluator);

    return solution_.unload();
}

ex_vrp::Solution LocalSearch::search(ex_vrp::Solution const &solution,
                                     CostEvaluator const &costEvaluator,
                                     int64_t timeout_ms)
{
    loadSolution(solution);

    // Set up timeout tracking (same as operator())
    if (timeout_ms > 0)
    {
        has_timeout_ = true;
        timeout_deadline_ = std::chrono::steady_clock::now()
                            + std::chrono::milliseconds(timeout_ms);
    }
    else
    {
        has_timeout_ = false;
    }

    insertConstrainedFirst(costEvaluator);

    // Breaks alone are short enough that their repair needs no second look,
    // and under a rest rule the search places breaks and rests itself as it
    // prices a route (Route::pauses()), so repair changes nothing it priced.
    search(costEvaluator, Reach::UntilConverged);
    repairBreaks(costEvaluator);

    // After the main search, repair routes that have forbidden window
    // violations by moving late clients to new trips.
    repairForbiddenWindowRoutes(costEvaluator);

    // After the main search, try to insert unassigned clients via multi-trip.
    // This is a one-time pass (not iterative) so it won't cause loops.
    improveWithMultiTrip(costEvaluator);

    // Final safety net: remove clients from trips where forbidden window
    // delays push service past tw_late.  The DurationSegment-based search
    // can't predict these violations, so we fix them here.
    stripForbiddenWindowViolations();

    // Re-insert stripped clients at earlier trip boundaries.
    improveWithMultiTrip(costEvaluator, true);  // skip feasibility

    repairBreaks(costEvaluator);  // before the strip, as in operator()

    // Last resort: if any route with forbidden windows is still
    // infeasible, strip non-required clients until feasible.
    stripInfeasibleForbiddenWindowClients();

    repairBreaks(costEvaluator);  // as in operator()

    return solution_.unload();
}

ex_vrp::Solution LocalSearch::intensify(ex_vrp::Solution const &solution,
                                        CostEvaluator const &costEvaluator)
{
    loadSolution(solution);
    intensify(costEvaluator);
    repairBreaks(costEvaluator);  // as in operator()
    return solution_.unload();
}

void LocalSearch::search(CostEvaluator const &costEvaluator, Reach reach)
{
    if (nodeOps.empty())
        return;

    markMissingAsPromising();

    // The DS-based cost evaluation is inexact for routes with forbidden
    // windows, so moves can appear improving while the solution oscillates.
    // See Reach for how far past the fixed steps a search goes, and why.
    static constexpr int FIXED_STEPS = 15;
    auto previousCost = std::numeric_limits<Cost>::max();
    searchCompleted_ = false;
    for (int step = 0; !searchCompleted_; ++step)
    {
        // Check timeout
        if (has_timeout_
            && std::chrono::steady_clock::now() >= timeout_deadline_)
            return;

        if (step >= FIXED_STEPS && reach == Reach::FixedSteps)
            return;

        if (step >= FIXED_STEPS)
        {
            auto const cost = penalisedCost(costEvaluator);
            if (cost >= previousCost)
                return;

            previousCost = cost;
        }

        searchCompleted_ = true;

        // Node operators are evaluated for neighbouring (U, V) pairs.
        for (auto const uClient : searchSpace_.clientOrder())
        {
            if (!searchSpace_.isPromising(uClient))
                continue;

            auto *U = &solution_.nodes[uClient];

            auto const lastTested = lastTestedNodes[U->client()];
            lastTestedNodes[U->client()] = numUpdates_;

            // First test removing or inserting U. Particularly relevant if not
            // all clients are required (e.g., when prize collecting).
            // Only test if solution changed since last test (prevents
            // oscillation)
            bool shouldTest = (lastTested == -1);  // First time
            if (!shouldTest && U->route())
            {
                // For routed clients, check if route was updated
                shouldTest = (lastUpdated[U->route()->idx()] > lastTested);
            }

            if (shouldTest)
                applyOptionalClientMoves(U, costEvaluator);

            // Evaluate moves involving the client's group, if it is in any.
            applyGroupMoves(U, costEvaluator);

            if (!U->route())  // we already evaluated inserting U, so there is
                continue;     // nothing left to be done for this client.

            applySameVehicleRepair(U, costEvaluator);

            // If U borders a reload depot, try removing it.
            applyDepotRemovalMove(p(U), costEvaluator);
            applyDepotRemovalMove(n(U), costEvaluator);

            // We next apply the regular operators that work on pairs of nodes
            // (U, V), where both U and V are in the solution.
            for (auto const vClient : searchSpace_.neighboursOf(U->client()))
            {
                auto *V = &solution_.nodes[vClient];

                if (!V->route())
                    continue;

                if (lastUpdated[U->route()->idx()] > lastTested
                    || lastUpdated[V->route()->idx()] > lastTested)
                {
                    if (applyNodeOps(U, V, costEvaluator))
                        continue;

                    if (p(V)->isStartDepot()
                        && applyNodeOps(U, p(V), costEvaluator))
                        continue;
                }
            }

            // Moves involving empty routes are not tested in the first
            // iteration to avoid using too many routes.
            if (step > 0)
                applyEmptyRouteMoves(U, costEvaluator);
        }
    }
}

void LocalSearch::intensify(CostEvaluator const &costEvaluator)
{
    if (routeOps.empty() && !data.hasExclusiveGroups())
        return;

    static constexpr int MAX_INTENSIFY_STEPS = 15;
    int intensifyStep = 0;

    searchCompleted_ = false;
    while (!searchCompleted_ && intensifyStep++ < MAX_INTENSIFY_STEPS)
    {
        // Check timeout
        if (has_timeout_
            && std::chrono::steady_clock::now() >= timeout_deadline_)
            return;

        searchCompleted_ = true;

        for (auto const rU : searchSpace_.routeOrder())
        {
            auto *U = &solution_.routes[rU];
            assert(U->idx() == rU);

            if (U->empty())
                continue;

            auto const lastTested = lastTestedRoutes[U->idx()];
            lastTestedRoutes[U->idx()] = numUpdates_;

            if (data.hasExclusiveGroups()
                && applyRetypeMoves(U, lastTested, costEvaluator))
                continue;  // U is empty now

            for (size_t rV = U->idx() + 1; rV != solution_.routes.size(); ++rV)
            {
                auto *V = &solution_.routes[rV];
                assert(V->idx() == rV);

                if (V->empty())
                    continue;

                if (lastUpdated[U->idx()] > lastTested
                    || lastUpdated[V->idx()] > lastTested)
                    applyRouteOps(U, V, costEvaluator);
            }
        }
    }
}

bool LocalSearch::mayRetype(Route const *U, Route const *to) const
{
    // Reload depots belong to a vehicle type, and SwapTails moves only a last
    // trip, so a route with reloads keeps its type.
    if (U->numTrips() > 1)
        return false;

    // An empty route may still hold the reload depots and breaks its last
    // client left behind. SwapTails would move them into U, and retypeCost
    // prices to as a bare depot-to-depot route, so only a bare one takes U.
    if (to->size() != 2)
        return false;

    if (data.hasForbiddenLocations() && !mayExchangeClients(U, to))
        return false;

    if (data.numSameVehicleGroups() == 0)
        return true;

    for (size_t idx = 1; idx + 1 < U->size(); ++idx)
        if (mayViolateSameVehicle((*U)[idx], to))
            return false;

    return true;
}

ex_vrp::Cost LocalSearch::retypeCost(Route *U,
                                     Route *to,
                                     CostEvaluator const &costEvaluator) const
{
    assert(!U->empty() && to->empty());

    // U gives its whole load to to: U pays its fixed cost no more, to starts
    // to. Exact, unlike SwapTails::evaluate, whose shortcut leaves a lower
    // bound once a move cannot improve: the pair move adds two of these, and
    // a cut-short half would make a worsening pair look improving.
    Cost cost = to->fixedVehicleCost() - U->fixedVehicleCost();
    auto const uProposal = Route::Proposal(U->before(0), U->at(U->size() - 1));
    auto const toProposal = Route::Proposal(
        to->before(0), U->between(1, U->size() - 2), to->at(to->size() - 1));

    costEvaluator.deltaCost<true>(cost, uProposal, toProposal);
    return cost;
}

bool LocalSearch::shareExclusiveGroup(size_t type, size_t other) const
{
    auto const &groups = data.exclusiveGroupsOf(type);
    auto const &others = data.exclusiveGroupsOf(other);
    return std::find_first_of(
               groups.begin(), groups.end(), others.begin(), others.end())
           != groups.end();
}

void LocalSearch::resetExclusive()
{
    for (auto const &route : solution_.routes)
        wasEmpty_[route.idx()] = route.empty();

    exclusiveStamp_ = std::numeric_limits<size_t>::max();
}

void LocalSearch::refreshExclusive()
{
    if (exclusiveStamp_ == occupancy_)
        return;

    exclusiveStamp_ = occupancy_;
    augments_.clear();

    for (size_t type = 0; type != data.numVehicleTypes(); ++type)
    {
        auto *route = solution_.emptyRoute(type);
        openable_[type] = route && solution_.mayOpen(route);
        if (!route || openable_[type])
            continue;

        solution_.holders(type, nullptr, holders_);
        if (holders_.size() == 1)
            addAugment(type, holders_[0]);
    }
}

void LocalSearch::addAugment(size_t type, Route *holder)
{
    // Breadth first over the routes that must move, so the shortest chain is
    // found; each route is visited once. A step's route needs a new type that
    // shares no group with type or with any type taken further up its chain,
    // and that is free once the routes on the chain have left their own.
    chainSteps_.clear();
    chainSteps_.push_back({holder, std::numeric_limits<size_t>::max(), type});

    auto const onChain = [&](size_t step, Route const *route)
    {
        for (; step != std::numeric_limits<size_t>::max();
             step = chainSteps_[step].parent)
            if (chainSteps_[step].route == route)
                return true;

        return false;
    };

    auto const clashes = [&](size_t step, size_t newType)
    {
        for (; step != std::numeric_limits<size_t>::max();
             step = chainSteps_[step].parent)
        {
            auto const taken = chainSteps_[step].heldType;
            if (taken == newType || shareExclusiveGroup(taken, newType))
                return true;
        }

        return false;
    };

    auto const depth = [&](size_t step)
    {
        size_t links = 0;
        for (; step != std::numeric_limits<size_t>::max();
             step = chainSteps_[step].parent)
            links++;

        return links;
    };

    for (size_t step = 0; step != chainSteps_.size(); ++step)
    {
        auto *route = chainSteps_[step].route;
        for (auto const newType : exclusiveNeighbours_[route->vehicleType()])
        {
            if (clashes(step, newType))
                continue;

            auto *to = solution_.emptyRoute(newType);
            if (!to || !mayRetype(route, to))
                continue;

            solution_.holders(newType, route, chainHolders_);
            std::erase_if(chainHolders_,
                          [&](Route *other) { return onChain(step, other); });

            if (chainHolders_.empty())  // found: unwind it into links
            {
                Augment augment{type, {{route, newType}}};
                for (auto at = step; chainSteps_[at].parent
                                     != std::numeric_limits<size_t>::max();
                     at = chainSteps_[at].parent)
                {
                    auto const parent = chainSteps_[at].parent;
                    augment.links.insert(
                        augment.links.begin(),
                        {chainSteps_[parent].route, chainSteps_[at].heldType});
                }

                augments_.push_back(std::move(augment));
                return;
            }

            auto *next = chainHolders_[0];
            if (chainHolders_.size() == 1 && depth(step) < MAX_CHAIN
                && std::none_of(chainSteps_.begin(),
                                chainSteps_.end(),
                                [next](auto const &other)
                                { return other.route == next; }))
                chainSteps_.push_back({next, step, newType});
        }
    }
}

bool LocalSearch::augmentHolds(Augment const &augment, Route const *freed)
{
    auto const moves = [&](Route const *route)
    {
        return route == freed
               || std::any_of(augment.links.begin(),
                              augment.links.end(),
                              [route](auto const &link)
                              { return link.first == route; });
    };

    auto const freeOnceMoved = [&](size_t type, Route const *except)
    {
        if (!solution_.emptyRoute(type))
            return false;

        solution_.holders(type, except, chainHolders_);
        return std::all_of(chainHolders_.begin(), chainHolders_.end(), moves);
    };

    if (!freeOnceMoved(augment.type, nullptr))
        return false;

    for (auto const &[route, to] : augment.links)
        if (route->empty() || !freeOnceMoved(to, route)
            || !mayRetype(route, solution_.emptyRoute(to)))
            return false;

    return true;
}

size_t LocalSearch::numExclusiveViolations() const
{
    size_t violations = 0;
    for (auto const &group : data.exclusiveGroups())
    {
        size_t used = 0;
        for (auto const &route : solution_.routes)
            used
                += !route.empty()
                   && std::find(group.begin(), group.end(), route.vehicleType())
                          != group.end();

        violations += used > 1 ? used - 1 : 0;
    }

    return violations;
}

void LocalSearch::applyAugmentMoves(Route::Node *U,
                                    CostEvaluator const &costEvaluator)
{
    refreshExclusive();
    if (augments_.empty())
        return;

    // A shipment's halves move together, and a break has no place of its own.
    if (U->partner() || data.isBreak(U->client()))
        return;

    auto *rU = U->route();
    auto const remove = rU ? removeCost(U, data, costEvaluator) : 0;

    auto *freed = rU && rU->numClients() == 1 ? rU : nullptr;
    auto const onChain = [rU](Augment const &augment)
    {
        return std::any_of(augment.links.begin(),
                           augment.links.end(),
                           [rU](auto const &link) { return link.first == rU; });
    };

    // The routes on a chain and the empty routes it fills are all distinct,
    // so the links' exact costs add up.
    Cost bestCost = 0;
    Augment const *best = nullptr;
    for (auto const &augment : augments_)
    {
        auto *route = solution_.emptyRoute(augment.type);
        if (!route || (rU && onChain(augment)))
            continue;

        auto const profile = data.vehicleType(augment.type).profile;
        if ((data.hasForbiddenLocations()
             && !data.isAllowed(profile, U->client()))
            || mayViolateSameVehicle(U, route))
            continue;

        // U must pay its own way: a link that improves alone is the re-type
        // moves' to find.
        auto cost = remove + insertCost(U, (*route)[0], data, costEvaluator);
        if (cost >= bestCost || !augmentHolds(augment, freed))
            continue;

        for (auto const &[link, to] : augment.links)
            cost += retypeCost(link, solution_.emptyRoute(to), costEvaluator);

        if (cost < bestCost)
        {
            bestCost = cost;
            best = &augment;
        }
    }

    if (!best)
        return;

    [[maybe_unused]] auto const violationsBefore = numExclusiveViolations();

    // The far end first, so each route moves into a type already given up.
    auto *route = solution_.emptyRoute(best->type);
    for (auto link = best->links.rbegin(); link != best->links.rend(); ++link)
    {
        auto *to = solution_.emptyRoute(link->second);
        retypeOp_.apply((*link->first)[0], (*to)[0]);
        update(link->first, to);
    }

    if (rU)
    {
        searchSpace_.markPromising(U);
        rU->remove(U->idx());
        update(rU, rU);
    }

    route->insert(1, U);
    update(route, route);
    searchSpace_.markPromising(U);

    assert(numExclusiveViolations() <= violationsBefore);
}

bool LocalSearch::applyRetypeMoves(Route *U,
                                   int lastTested,
                                   CostEvaluator const &costEvaluator)
{
    auto const changed = [&](Route const *route)
    { return lastUpdated[route->idx()] > lastTested; };

    auto const shareGroup = [&](size_t type, size_t other)
    { return shareExclusiveGroup(type, other); };

    Cost bestCost = 0;
    Route *bestTo = nullptr;   // where U's load goes
    Route *bestV = nullptr;    // the route that gives way, if any
    Route *bestVTo = nullptr;  // and where its load goes

    auto const &uNeighbours = exclusiveNeighbours_[U->vehicleType()];
    for (auto const type : uNeighbours)
    {
        auto *to = solution_.emptyRoute(type);
        if (!to || !mayRetype(U, to))
            continue;

        solution_.holders(type, U, holders_);

        if (holders_.empty())  // free once U is empty: U changes type alone
        {
            if (!changed(U) && !changed(to))
                continue;

            auto const cost = retypeCost(U, to, costEvaluator);
            if (cost < bestCost)
            {
                bestCost = cost;
                bestTo = to;
                bestV = bestVTo = nullptr;
            }

            continue;
        }

        if (holders_.size() != 1)
            continue;

        // Exactly one route V holds what type needs. V's load then goes to a
        // type that shares a group with both U and V, so that it takes up
        // what U leaves: with driver and vehicle pairs, V's driver takes U's
        // vehicle and U's driver takes V's.
        auto *V = holders_[0];
        if (!changed(U) && !changed(V) && !changed(to))
            continue;

        std::optional<Cost> uCost;  // worked out for the first candidate

        auto const &vNeighbours = exclusiveNeighbours_[V->vehicleType()];
        for (auto const vType : vNeighbours)
        {
            if (vType == type || vType == U->vehicleType()
                || !std::binary_search(
                    uNeighbours.begin(), uNeighbours.end(), vType)
                || shareGroup(type, vType))
                continue;

            auto *vTo = solution_.emptyRoute(vType);
            if (!vTo || vTo == to || !mayRetype(V, vTo))
                continue;

            solution_.holders(vType, U, holders_);
            auto const onlyV
                = std::all_of(holders_.begin(),
                              holders_.end(),
                              [V](auto *route) { return route == V; });
            if (!onlyV)
                continue;

            if (!uCost)
                uCost = retypeCost(U, to, costEvaluator);

            auto const cost = *uCost + retypeCost(V, vTo, costEvaluator);
            if (cost < bestCost)
            {
                bestCost = cost;
                bestTo = to;
                bestV = V;
                bestVTo = vTo;
            }
        }
    }

    if (!bestTo)
        return false;

    [[maybe_unused]] auto const routesCost = [&]()
    {
        auto const cost = costEvaluator.penalisedCost(*U)
                          + costEvaluator.penalisedCost(*bestTo);
        return bestV ? cost + costEvaluator.penalisedCost(*bestV)
                           + costEvaluator.penalisedCost(*bestVTo)
                     : cost;
    };

    [[maybe_unused]] auto const costBefore = routesCost();

    retypeOp_.apply((*U)[0], (*bestTo)[0]);
    update(U, bestTo);

    if (bestV)
    {
        retypeOp_.apply((*bestV)[0], (*bestVTo)[0]);
        update(bestV, bestVTo);
    }

    // As for the node operators, the delta is exact unless forbidden windows
    // are involved, whose effect the segments do not predict.
    assert(bestTo->hasForbiddenWindows()
           || (bestVTo && bestVTo->hasForbiddenWindows())
           || routesCost() == costBefore + bestCost);

    return true;
}

ex_vrp::Cost
LocalSearch::penalisedCost(CostEvaluator const &costEvaluator) const
{
    Cost cost = 0;
    for (auto const &route : solution_.routes)
        cost += costEvaluator.penalisedCost(route);

    for (auto const client : searchSpace_.clientOrder())
    {
        ProblemData::Client const &clientData = data.location(client);
        if (!solution_.nodes[client].route())
            cost += clientData.prize;
    }

    return cost;
}

bool LocalSearch::repairBreaks(CostEvaluator const &costEvaluator)
{
    if (!breakRepair_.hasBreaks())  // then there is nothing to place
        return false;

    // Releasing every route first frees the breaks some routes no longer
    // need, so the pool has them when another route materialises its own.
    bool changed = false;
    auto const settle = [&](Route &route, bool routeChanged)
    {
        if (!routeChanged)
            return;

        update(&route, &route);
        changed = true;

        for (auto *node : route)               // their moves are now priced
            searchSpace_.markPromising(node);  // differently
    };

    for (auto &route : solution_.routes)
        if (route.size() > 2)  // a route of only breaks releases them all
            settle(route, breakRepair_.release(route, costEvaluator));

    for (auto &route : solution_.routes)
        if (route.size() > 2)
            settle(route, breakRepair_.apply(route, solution_, costEvaluator));

    return changed;
}

void LocalSearch::shuffle(RandomNumberGenerator &rng)
{
    perturbationManager_.shuffle(rng);
    searchSpace_.shuffle(rng);

    rng.shuffle(nodeOps.begin(), nodeOps.end());
    rng.shuffle(routeOps.begin(), routeOps.end());
}

bool LocalSearch::isHardToPlace(Route::Node const *U) const
{
    // Precomputed per location by ProblemData over reachability classes, not
    // profiles, so profiles split by departure hour or penalties alone do not
    // move this guard. "Hard to place" is relative, and with two classes or
    // fewer a client barred from one still has a whole class left, so then
    // nothing is: protecting it would pin down most of the instance.
    return U->route() && !U->isDepot() && data.isHardToPlace(U->client());
}

bool LocalSearch::wouldViolateForbidden(Route::Node const *U,
                                        Route const *targetRoute) const
{
    if (!targetRoute || U->isDepot())
        return false;

    auto const profile = data.vehicleType(targetRoute->vehicleType()).profile;
    return !data.isAllowed(profile, U->client());
}

size_t LocalSearch::firstForbidden(Route::Node const *U,
                                   size_t span,
                                   Route const *targetRoute) const
{
    auto const *route = U->route();
    assert(route && targetRoute);

    auto const last = std::min(U->idx() + span, route->size());
    for (size_t idx = U->idx(); idx != last; ++idx)
        if (wouldViolateForbidden((*route)[idx], targetRoute))
            return idx - U->idx();

    return span;
}

LocalSearch::ForbiddenReach
LocalSearch::forbiddenReach(Route::Node const *U, Route::Node const *V) const
{
    // Routes whose clients may all cross to each other's profile cannot violate
    // anything, whichever nodes the operator moves. The routes cache that
    // answer, which spares walking both tails on every SwapTails evaluation.
    if (!data.hasForbiddenLocations()
        || mayExchangeClients(U->route(), V->route()))
        return {true, 0, 0};

    return {false,
            firstForbidden(U, maxNodeOpSpan_, V->route()),
            firstForbidden(V, maxNodeOpSpan_, U->route())};
}

bool LocalSearch::wouldTailSwapViolateForbidden(Route::Node const *U,
                                                Route::Node const *V) const
{
    auto const *rU = U->route();
    auto const *rV = V->route();

    // U and V themselves stay put under a tail swap; it is everything behind
    // them that crosses over.
    auto const uProfile = data.vehicleType(rU->vehicleType()).profile;
    auto const vProfile = data.vehicleType(rV->vehicleType()).profile;

    return lastForbiddenIdx(rU, vProfile) > U->idx()
           || lastForbiddenIdx(rV, uProfile) > V->idx();
}

size_t LocalSearch::lastForbiddenIdx(Route const *route, size_t profile) const
{
    auto &entry = lastForbidden_[route->idx() * data.numProfiles() + profile];
    if (entry.numUpdates == route->numUpdates())
        return entry.idx;

    // Walked from the end, so the first forbidden client found is the last.
    entry.idx = 0;
    for (auto idx = route->size() - 1; idx != 0; --idx)
    {
        auto const *node = (*route)[idx];
        if (!node->isDepot() && !data.isAllowed(profile, node->client()))
        {
            entry.idx = idx;
            break;
        }
    }

    entry.numUpdates = route->numUpdates();
    return entry.idx;
}

bool LocalSearch::wouldMoveViolateForbidden(NodeOperator const &nodeOp,
                                            Route::Node const *U,
                                            Route::Node const *V,
                                            ForbiddenReach const &reach) const
{
    assert(!reach.unrestricted);

    if (nodeOp.affectsEntireTail())
        return wouldTailSwapViolateForbidden(U, V);

    assert(nodeOp.spanU() <= maxNodeOpSpan_
           && nodeOp.spanV() <= maxNodeOpSpan_);
    return reach.uFree < nodeOp.spanU() || reach.vFree < nodeOp.spanV();
}

bool LocalSearch::mayExchangeClients(Route const *U, Route const *V) const
{
    assert(U != V);

    auto const uProfile = data.vehicleType(U->vehicleType()).profile;
    auto const vProfile = data.vehicleType(V->vehicleType()).profile;

    if (uProfile == vProfile)
        return true;

    // Route operators move whole spans of clients across, and which clients
    // end up where is operator-specific. Requiring both routes' clients to be
    // mutually allowed is stricter than any individual operator needs, but the
    // routes cache the answer, so it costs two bit tests and cannot let a
    // violation through.
    return U->mayTransferTo(vProfile) && V->mayTransferTo(uProfile);
}

bool LocalSearch::wouldViolateSameVehicle(Route::Node const *U,
                                          Route const *targetRoute) const
{
    // If U is not in any same-vehicle group, moving it is always allowed.
    auto const &groups = clientToSameVehicleGroups_[U->client()];
    if (groups.empty())
        return false;

    auto const *currentRoute = U->route();

    // If U is not currently in a route, or moving to the same route, no
    // violation is possible.
    if (!currentRoute || currentRoute == targetRoute)
        return false;

    // Moving to another shift of the same vehicle is always allowed.
    if (targetRoute && sameVehicle(currentRoute, targetRoute))
        return false;

    // Check each same-vehicle group U belongs to.
    for (auto const groupIdx : groups)
    {
        auto const &group = data.sameVehicleGroup(groupIdx);

        for (auto const otherClient : group)
        {
            if (otherClient == U->client())
                continue;

            auto const *otherRoute = solution_.nodes[otherClient].route();
            if (!otherRoute)
                continue;  // Partner not placed yet, no constraint

            // If partner rides the target vehicle, moving U there is good
            // (brings them together).
            if (targetRoute && sameVehicle(otherRoute, targetRoute))
                return false;

            // If partner rides U's current vehicle, on this route or another
            // shift of it, moving U to a different vehicle splits them.
            // Removing U (no target) splits nothing for a partner on another
            // shift, so only a partner on U's own route counts then.
            if (otherRoute == currentRoute
                || (targetRoute && sameVehicle(otherRoute, currentRoute)))
                return true;
        }
    }

    return false;
}

bool LocalSearch::sameVehicle(Route const *route, Route const *other) const
{
    if (route == other)
        return true;

    auto const *name = data.vehicleType(route->vehicleType()).name;
    auto const *otherName = data.vehicleType(other->vehicleType()).name;
    return name && otherName && name[0] != '\0'
           && std::strcmp(name, otherName) == 0;
}

bool LocalSearch::wouldPartnerViolateSameVehicle(Route::Node const *U,
                                                 Route::Node const *V) const
{
    auto const *uPartner = U->partner();
    if (uPartner && uPartner->route() == U->route()
        && wouldViolateSameVehicle(uPartner, V->route()))
        return true;

    auto const *vPartner = V->partner();
    return vPartner && vPartner->route() == V->route()
           && wouldViolateSameVehicle(vPartner, U->route());
}

bool LocalSearch::applyNodeOps(Route::Node *U,
                               Route::Node *V,
                               CostEvaluator const &costEvaluator)
{
    auto *rU = U->route();
    auto *rV = V->route();

    // A move into an empty route uses its vehicle type, so every exclusive
    // group of that type must be free. U is routed, so only V's route can be
    // empty. When U is its route's only client, every move that fills V's
    // route takes U along and so frees U's route: it may then hand its groups
    // over, which is how a load changes driver or vehicle by relocation. This
    // runs for every neighbour pair, so without exclusive groups it is one
    // test.
    if (data.hasExclusiveGroups()
        && !solution_.mayOpen(rV, rU->numClients() == 1 ? rU : nullptr))
        return false;

    // Skip if moving U to V's route (or vice versa) would violate same-vehicle
    // constraints or place a client on a zone-forbidden route.
    // We also check n(U) and n(V) to cover Exchange(2,*) operators that move
    // segments of 2 clients. This is slightly conservative for Exchange(1,*)
    // but the impact is negligible.
    if (rU != rV)
    {
        if (mayViolateSameVehicle(U, rV) || mayViolateSameVehicle(V, rU))
            return false;

        // A depot is in no same-vehicle group, so mayViolateSameVehicle()
        // already answers false for one; n(U) and n(V) need no depot test.
        if (mayViolateSameVehicle(n(U), rV) || mayViolateSameVehicle(n(V), rU))
            return false;

        if (data.hasShipments() && wouldPartnerViolateSameVehicle(U, V))
            return false;
    }

    // Which of each side's clients may cross is a property of the pair, so it
    // is worked out once here and then read by every operator below.
    auto const reach
        = rU != rV ? forbiddenReach(U, V) : ForbiddenReach{true, 0, 0};

    if (tryNodeOpsAtSites(std::make_index_sequence<NODE_OP_SITES>{},
                          nodeOps.data(),
                          nodeOps.size(),
                          U,
                          V,
                          costEvaluator,
                          reach))
        return true;

    for (size_t idx = NODE_OP_SITES; idx < nodeOps.size(); ++idx)
        if (tryNodeOp(*nodeOps[idx], U, V, costEvaluator, reach))
            return true;

    return false;
}

template <size_t... Site>
bool LocalSearch::tryNodeOpsAtSites(std::index_sequence<Site...>,
                                    NodeOperator *const *ops,
                                    size_t numOps,
                                    Route::Node *U,
                                    Route::Node *V,
                                    CostEvaluator const &costEvaluator,
                                    ForbiddenReach const &reach)
{
    return ((Site < numOps && tryNodeOp(*ops[Site], U, V, costEvaluator, reach))
            || ...);
}

bool LocalSearch::tryNodeOp(NodeOperator &nodeOp,
                            Route::Node *U,
                            Route::Node *V,
                            CostEvaluator const &costEvaluator,
                            ForbiddenReach const &reach)
{
    // Reachability is checked per operator rather than once for the pair,
    // because the operators disagree about which nodes actually cross:
    // Exchange(2, *) carries n(U) along, and SwapTails carries both whole
    // tails. Under the old distance sentinel this enforced itself — such a
    // move cost 1'000'000'000, so deltaCost < 0 never held. With the
    // distance channel carrying real distances, nothing stops it but this.
    // A barred operator is skipped rather than abandoning the pair, since
    // another operator may move a subset that is perfectly allowed.
    if (!reach.unrestricted && wouldMoveViolateForbidden(nodeOp, U, V, reach))
        return false;

    auto const deltaCost = nodeOp.evaluate(U, V, costEvaluator);
    return deltaCost < 0
           && applyImproving(nodeOp, U, V, deltaCost, costEvaluator);
}

bool LocalSearch::applyImproving(NodeOperator &nodeOp,
                                 Route::Node *U,
                                 Route::Node *V,
                                 [[maybe_unused]] Cost deltaCost,
                                 CostEvaluator const &costEvaluator)
{
    auto *rU = U->route();
    auto *rV = V->route();

    // For operators that swap entire tails (SwapTails/2-OPT*), the per-client
    // SVG check is insufficient — we must verify that no SVG group gets split
    // by the tail swap.
    if (rU != rV && nodeOp.affectsEntireTail() && wouldTailSwapSplitSVG(U, V))
        return false;

    // Asked only here, of improving moves, so that every other evaluation
    // pays nothing for shipments.
    if (data.hasShipments() && !nodeOp.keepsShipments(U, V))
        return false;

    [[maybe_unused]] auto const costBefore
        = costEvaluator.penalisedCost(*rU)
          + Cost(rU != rV) * costEvaluator.penalisedCost(*rV);

    searchSpace_.markPromising(U);
    searchSpace_.markPromising(V);

    nodeOp.apply(U, V);
    update(rU, rV);

    [[maybe_unused]] auto const costAfter
        = costEvaluator.penalisedCost(*rU)
          + Cost(rU != rV) * costEvaluator.penalisedCost(*rV);

    // When there is an improving move, the delta cost evaluation must be
    // exact. The resulting cost is then the sum of the cost before the move,
    // plus the delta cost. The assertion is skipped for routes with forbidden
    // windows because the delta evaluation uses DurationSegment-only costs for
    // consistency (forbidden window effects cannot be predicted in O(1)).
    assert(rU->hasForbiddenWindows() || (rU != rV && rV->hasForbiddenWindows())
           || costAfter == costBefore + deltaCost);

    assert(shipmentsIntact());

    return true;
}

bool LocalSearch::applyRouteOps(Route *U,
                                Route *V,
                                CostEvaluator const &costEvaluator)
{
    // Route operators exchange clients between two routes wholesale, so they
    // can move a client onto a profile that forbids it. Under the old
    // distance sentinel this enforced itself: such a move cost 1'000'000'000,
    // so deltaCost < 0 never held. With reachability explicit and the
    // distance channel carrying real distances, nothing stops it but this.
    if (data.hasForbiddenLocations() && !mayExchangeClients(U, V))
        return false;

    for (auto *routeOp : routeOps)
    {
        auto const deltaCost = routeOp->evaluate(U, V, costEvaluator);
        if (deltaCost < 0)
        {
            [[maybe_unused]] auto const costBefore
                = costEvaluator.penalisedCost(*U)
                  + Cost(U != V) * costEvaluator.penalisedCost(*V);

            routeOp->apply(U, V);
            update(U, V);

            [[maybe_unused]] auto const costAfter
                = costEvaluator.penalisedCost(*U)
                  + Cost(U != V) * costEvaluator.penalisedCost(*V);

            assert(U->hasForbiddenWindows()
                   || (U != V && V->hasForbiddenWindows())
                   || costAfter == costBefore + deltaCost);

            return true;
        }
    }

    return false;
}

void LocalSearch::applyDepotRemovalMove(Route::Node *U,
                                        CostEvaluator const &costEvaluator)
{
    if (!U->isReloadDepot())
        return;

    // Don't remove reload depots on vehicles with forbidden windows.
    // DurationSegment-based cost evaluation can't account for the
    // forbidden delay that would be reintroduced, causing an
    // insert-remove oscillation that runs until timeout.
    auto const &vehType = data.vehicleType(U->route()->vehicleType());
    if (!vehType.forbiddenWindows.empty())
        return;

    // We remove the depot when that's either better, or neutral. It can be
    // neutral if for example it's the same depot visited consecutively, but
    // that's then unnecessary.
    if (removeCost(U, data, costEvaluator) <= 0)
    {
        searchSpace_.markPromising(U);  // U's neighbours might not be depots
        auto *route = U->route();
        route->remove(U->idx());
        update(route, route);
    }
}

void LocalSearch::applySameVehicleRepair(Route::Node *U,
                                         CostEvaluator const &costEvaluator)
{
    // U moves alone, so it may not leave the other half of its shipment.
    auto const &groups = clientToSameVehicleGroups_[U->client()];
    if (groups.empty() || !U->route()
        || !U->route()->isShipmentClosed(U->idx(), U->idx()))
        return;

    for (auto const groupIdx : groups)
    {
        auto const &group = data.sameVehicleGroup(groupIdx);
        for (auto const otherClient : group)
        {
            if (otherClient == U->client())
                continue;

            auto *V = &solution_.nodes[otherClient];
            if (!V->route() || V->route() == U->route())
                continue;

            // If both routes use the same vehicle (same name, different
            // shifts), the SVG constraint is already satisfied.
            {
                auto const *uName
                    = data.vehicleType(U->route()->vehicleType()).name;
                auto const *vName
                    = data.vehicleType(V->route()->vehicleType()).name;
                if (uName && vName && uName[0] != '\0'
                    && std::strcmp(uName, vName) == 0)
                    continue;
            }

            // Partner V is on a different route. Try inserting U on V's
            // route at the best position. Accept if the total cost
            // (including SVG penalty savings) is improving.
            auto *rU = U->route();
            auto *rV = V->route();

            if (wouldViolateForbidden(U, rV))
                continue;

            // Cost of removing U from its current route
            Cost remCost = removeCost(U, data, costEvaluator);

            // Find best insertion position on V's route (exclude end depot)
            Cost bestIns = std::numeric_limits<Cost>::max();
            Route::Node *bestPos = nullptr;
            for (size_t idx = 0; idx + 1 < rV->size(); ++idx)
            {
                auto *pos = rV->operator[](idx);
                auto cost = insertCost(U, pos, data, costEvaluator);
                if (cost < bestIns)
                {
                    bestIns = cost;
                    bestPos = pos;
                }
            }

            if (!bestPos)
                continue;

            // Accept if removal + insertion + SVG penalty bonus < 0.
            Cost totalDelta = remCost + bestIns - Cost(500'000);
            if (totalDelta < 0)
            {
                searchSpace_.markPromising(U);
                rU->remove(U->idx());
                update(rU, rU);

                rV->insert(bestPos->idx() + 1, U);
                update(rV, rV);
                searchSpace_.markPromising(U);
                return;
            }
        }
    }
}

bool LocalSearch::wouldTailSwapSplitSVG(Route::Node const *U,
                                        Route::Node const *V) const
{
    return tailLeavesPartnerBehind(U, V) || tailLeavesPartnerBehind(V, U);
}

bool LocalSearch::tailLeavesPartnerBehind(Route::Node const *split,
                                          Route::Node const *otherSplit) const
{
    auto const *from = split->route();
    auto const *to = otherSplit->route();

    // Each tail crosses to the other route; everything else stays put.
    auto const routeAfterSwap = [&](Route::Node const *node) -> Route const *
    {
        if (node->route() == from && node->idx() > split->idx())
            return to;

        if (node->route() == to && node->idx() > otherSplit->idx())
            return from;

        return node->route();
    };

    for (auto const *node = n(split); !node->isEndDepot(); node = n(node))
    {
        if (node->isDepot())
            continue;

        for (auto const groupIdx : clientToSameVehicleGroups_[node->client()])
            for (auto const partner : data.sameVehicleGroup(groupIdx))
            {
                auto const *pNode = &solution_.nodes[partner];
                if (partner == node->client() || !pNode->route())
                    continue;

                if (sameVehicle(pNode->route(), from)
                    && !sameVehicle(routeAfterSwap(pNode), to))
                    return true;
            }
    }

    return false;
}

void LocalSearch::applyEmptyRouteMoves(Route::Node *U,
                                       CostEvaluator const &costEvaluator)
{
    assert(U->route());

    // We apply moves involving empty routes in the (randomised) order of
    // orderVehTypes. This helps because empty vehicle moves incur fixed cost,
    // and a purely greedy approach over-prioritises vehicles with low fixed
    // costs but possibly high variable costs.
    //
    // With exclusive groups most empty types cannot open, so only those that
    // can are probed, and then the chains that free one. A route U is all of
    // may hand its groups on, so every type is probed for it.
    auto const exclusive = data.hasExclusiveGroups();
    if (exclusive)
        refreshExclusive();

    auto const single = exclusive && U->route()->numClients() == 1;
    for (auto const &[vehType, offset] : searchSpace_.vehTypeOrder())
    {
        if (exclusive && !single && !openable_[vehType])
            continue;

        auto const begin = solution_.routes.begin() + offset;
        auto const end = begin + data.vehicleType(vehType).numAvailable;
        auto const pred = [](auto const &route) { return route.empty(); };
        auto empty = std::find_if(begin, end, pred);

        if (empty != end && applyNodeOps(U, (*empty)[0], costEvaluator))
            return;
    }

    if (exclusive)
        applyAugmentMoves(U, costEvaluator);
}

void LocalSearch::applyOptionalClientMoves(Route::Node *U,
                                           CostEvaluator const &costEvaluator)
{
    ProblemData::Client const &uData = data.location(U->client());

    if (uData.isBreak)  // no location, so neighbourhoods cannot place it
        return;

    if (uData.required && !U->route())  // then we must insert U
    {
        if (solution_.insert(U, searchSpace_, costEvaluator, true))
        {
            update(U->route(), U->route());
            searchSpace_.markPromising(U);
        }
    }

    // Required clients are not optional, and have just been inserted above
    // if not already in the solution. A member of a required group is not
    // optional either: the group operator keeps exactly one of them. A member
    // of an optional group may be removed like any optional client, since the
    // group operator only ever swaps members and never drops the last one.
    if (uData.required || inRequiredGroup(data, uData))
        return;

    // Don't remove U if it would violate same-vehicle constraints, or if
    // U is zone-restricted to very few vehicles (removing would likely leave
    // it unassigned since reinsertion options are severely limited). A
    // pickup takes its routed delivery along, so that must pass too.
    auto *dependent = carriesRoutedDelivery(U, data) ? U->partner() : nullptr;
    if (!wouldViolateSameVehicle(U, nullptr) && !isHardToPlace(U)
        && !(dependent
             && (wouldViolateSameVehicle(dependent, nullptr)
                 || isHardToPlace(dependent)))
        && removeCost(U, data, costEvaluator) < 0)  // remove if improving
    {
        searchSpace_.markPromising(U);
        auto *route = U->route();
        auto const &vt = data.vehicleType(route->vehicleType());

        route->removeWithDependents(U->idx());
        update(route, route);

        // When a route has forbidden windows, the DS-based delta
        // evaluation can't account for forbidden-window costs.
        // Removing looks improving (DS doesn't see the penalty) but
        // re-insertion recreates the same situation — causing an
        // infinite oscillation.  Skip re-insertion entirely.
        if (!vt.forbiddenWindows.empty())
            return;
    }

    // Groups are inserted by the group operator, which knows their members.
    if (U->route() || uData.group)
        return;

    // Attempt to insert U into the solution. This considers both existing
    // routes (via neighbourhood search) and empty routes, inserting U if doing
    // so improves the objective.
    if (solution_.insert(U, searchSpace_, costEvaluator, false))
    {
        update(U->route(), U->route());
        searchSpace_.markPromising(U);
        return;
    }

    // No route that may open takes U at a gain; one that a chain frees might.
    if (data.hasExclusiveGroups())
    {
        applyAugmentMoves(U, costEvaluator);
        if (U->route())
            return;
    }

    // A delivery may only take a place after its pickup, on the pickup's trip.
    if (data.hasShipments() && data.isShipmentDelivery(U->client()))
    {
        insertAfterPickupEjecting(U, costEvaluator);
        return;
    }

    // If neighbourhood-based insertion failed, try replacing another optional
    // client with U if that would be improving.
    for (auto const vClient : searchSpace_.neighboursOf(U->client()))
    {
        auto *V = &solution_.nodes[vClient];
        auto *route = V->route();

        if (!route)
            continue;

        ProblemData::Client const &vData = data.location(V->client());

        // Check same-vehicle constraint for V before removing it. U takes
        // V's place on V's route, so U must be allowed to go there — this is
        // an insertion, and it does not pass through Solution::insert, so U's
        // reachability and own same-vehicle groups are asked here. V goes
        // alone, so a pickup with its delivery on board may not, and neither
        // may the member a required group keeps in the solution.
        if (!vData.required && !inRequiredGroup(data, vData)
            && !wouldViolateSameVehicle(V, nullptr)
            && !carriesRoutedDelivery(V, data)
            && solution_.mayJoinStrictly(U->client(), route)
            && inplaceImproves(U, V, data, costEvaluator))
        {
            searchSpace_.markPromising(V);
            auto const idx = V->idx();
            route->remove(idx);
            route->insert(idx, U);
            update(route, route);
            searchSpace_.markPromising(U);
            return;
        }
    }
}

void LocalSearch::insertAfterPickupEjecting(Route::Node *U,
                                            CostEvaluator const &costEvaluator)
{
    auto *pickup = U->partner();
    auto *route = pickup->route();
    if (!route || !solution_.mayJoinStrictly(U->client(), route))
        return;

    // U goes where it is cheapest after its pickup, on the pickup's trip.
    Route::Node *after = pickup;
    auto afterCost = insertCost(U, pickup, data, costEvaluator);
    for (auto *V = n(pickup); !V->isDepot(); V = n(V))
        if (auto const cost = insertCost(U, V, data, costEvaluator);
            cost < afterCost)
        {
            afterCost = cost;
            after = V;
        }

    // A full trip takes U in only by giving up another of its clients: the
    // one whose removal together with U's insertion improves most. Only the
    // pickup's trip, as a segment between the two may not cross a reload.
    Route::Node *eject = nullptr;
    Cost bestCost = 0;
    for (auto *W = n((*route)[0]); !W->isEndDepot(); W = n(W))
    {
        if (W->isDepot() || W == pickup || W == after
            || W->trip() != pickup->trip())
            continue;

        ProblemData::Client const &wData = data.location(W->client());
        if (wData.required || inRequiredGroup(data, wData) || wData.isBreak
            || carriesRoutedDelivery(W, data)
            || wouldViolateSameVehicle(W, nullptr))
            continue;

        auto const cost = insertEjectingCost(U, after, W, data, costEvaluator);
        if (cost < bestCost)
        {
            bestCost = cost;
            eject = W;
        }
    }

    if (!eject)
        return;

    // The later position first, so the earlier one keeps its index.
    searchSpace_.markPromising(eject);
    if (eject->idx() > after->idx())
    {
        route->remove(eject->idx());
        route->insert(after->idx() + 1, U);
    }
    else
    {
        route->insert(after->idx() + 1, U);
        route->remove(eject->idx());
    }

    update(route, route);
    searchSpace_.markPromising(U);
}

void LocalSearch::applyGroupMoves(Route::Node *U,
                                  CostEvaluator const &costEvaluator)
{
    ProblemData::Client const &uData = data.location(U->client());

    if (!uData.group)
        return;

    auto const &group = data.group(*uData.group);
    assert(group.mutuallyExclusive);

    std::vector<size_t> inSol;
    auto const pred
        = [&](auto client) { return solution_.nodes[client].route(); };
    std::copy_if(group.begin(), group.end(), std::back_inserter(inSol), pred);

    if (inSol.empty())
    {
        auto const required = group.required;
        if (solution_.insert(U, searchSpace_, costEvaluator, required))
        {
            update(U->route(), U->route());
            searchSpace_.markPromising(U);
        }

        return;
    }

    // We remove clients in order of increasing cost delta (biggest improvement
    // first), and evaluate swapping the last client with U.
    std::vector<Cost> costs;
    for (auto const client : inSol)
    {
        auto cost = removeCost(&solution_.nodes[client], data, costEvaluator);
        costs.push_back(cost);
    }

    // Sort clients in order of increasing removal costs.
    std::vector<size_t> range(inSol.size());
    std::iota(range.begin(), range.end(), 0);
    std::sort(range.begin(),
              range.end(),
              [&costs](auto idx1, auto idx2)
              { return costs[idx1] < costs[idx2]; });

    // Remove all but the last client, whose removal is the least valuable.
    for (auto idx = range.begin(); idx != range.end() - 1; ++idx)
    {
        auto const client = inSol[*idx];
        auto const &node = solution_.nodes[client];
        auto *route = node.route();

        searchSpace_.markPromising(&node);
        route->remove(node.idx());
        update(route, route);
    }

    // Test swapping U and V, and do so if U is better to have than V.
    auto *V = &solution_.nodes[inSol[range.back()]];
    if (U != V && !wouldViolateForbidden(U, V->route())
        && inplaceImproves(U, V, data, costEvaluator))
    {
        auto *route = V->route();
        auto const idx = V->idx();
        route->remove(idx);
        route->insert(idx, U);
        update(route, route);
        searchSpace_.markPromising(U);
    }
}

void LocalSearch::insertConstrainedFirst(CostEvaluator const &costEvaluator)
{
    // Phase 1: Insert same-vehicle group members together on a jointly
    // reachable route. This ensures SVG feasibility from the start —
    // the search's wouldViolateSameVehicle check will then maintain it.
    for (size_t groupIdx = 0; groupIdx < data.numSameVehicleGroups();
         ++groupIdx)
    {
        auto const &group = data.sameVehicleGroup(groupIdx);

        // Skip if any member is already placed
        bool anyPlaced = false;
        for (auto const client : group)
            if (solution_.nodes[client].route())
                anyPlaced = true;
        if (anyPlaced)
            continue;

        // Find a route reachable by ALL group members
        for (auto &route : solution_.routes)
        {
            if (!solution_.mayOpen(&route))
                continue;

            auto const profile = data.vehicleType(route.vehicleType()).profile;

            bool allReachable = true;
            for (auto const client : group)
            {
                if (!data.isAllowed(profile, client))
                {
                    allReachable = false;
                    break;
                }
            }

            if (!allReachable)
                continue;

            // Check if the SVG group's total service time fits within
            // the vehicle's available operating time (excluding forbidden
            // windows). If not, skip — inserting would create infeasible
            // time warp that the local search can't fix (since SVG
            // members can't be removed individually).
            auto const &vehType = data.vehicleType(route.vehicleType());
            Duration availableTime = vehType.twLate - vehType.twEarly;
            for (auto const &[fStart, fEnd] : vehType.forbiddenWindows)
                availableTime -= (fEnd - fStart);

            Duration totalService = 0;
            for (auto const client : group)
            {
                ProblemData::Client const &cl = data.location(client);
                totalService += cl.serviceDuration;
            }

            if (totalService > availableTime)
                continue;

            // Insert all group members on this route (before end depot). A
            // delivery is left to Solution::insert, which places it after its
            // pickup on the pickup's trip, or brings the pickup along.
            for (auto const client : group)
                if (!data.isShipmentDelivery(client))
                    route.insert(route.size() - 1, &solution_.nodes[client]);
            route.update();
            break;
        }
    }

    // Phase 2: Insert zone-restricted clients (few reachable routes).
    std::vector<std::pair<size_t, size_t>> clientReach;
    for (auto client = data.numDepots(); client != data.numLocations();
         ++client)
    {
        // Breaks are placed by BreakRepair, never as clients.
        if (solution_.nodes[client].route() || data.isBreak(client))
            continue;

        size_t reachable = 0;
        for (auto const &route : solution_.routes)
        {
            auto const profile = data.vehicleType(route.vehicleType()).profile;
            if (data.isAllowed(profile, client))
                reachable++;
        }

        if (reachable > 0 && reachable < solution_.routes.size())
            clientReach.emplace_back(reachable, client);
    }

    std::sort(clientReach.begin(), clientReach.end());

    for (auto const &[reach, client] : clientReach)
    {
        auto *U = &solution_.nodes[client];
        if (U->route())
            continue;

        if (solution_.insert(U, searchSpace_, costEvaluator, true))
        {
            update(U->route(), U->route());
            searchSpace_.markPromising(U);
        }
    }
}

void LocalSearch::markMissingAsPromising()
{
    for (auto client = data.numDepots(); client != data.numLocations();
         ++client)
    {
        if (solution_.nodes[client].route())  // then it's not missing, so
            continue;                         // nothing to do

        ProblemData::Client const &clientData = data.location(client);
        if (clientData.required)
        {
            searchSpace_.markPromising(client);
            continue;
        }

        // Mark unassigned prize clients as promising so the search considers
        // inserting them even when perturbation didn't reach them.
        if (clientData.prize > 0)
        {
            searchSpace_.markPromising(client);
            continue;
        }

        if (clientData.group)  // mark the group's first client as promising so
        {                      // the group at least gets inserted if needed
            auto const &group = data.group(clientData.group.value());
            if (group.required && group.clients().front() == client)
            {
                searchSpace_.markPromising(client);
                continue;
            }
        }
    }
}

void LocalSearch::repairForbiddenWindowRoutes(
    [[maybe_unused]] CostEvaluator const &costEvaluator)
{
    // For routes with forbidden window time warp, move clients whose service
    // overlaps the forbidden window to a new trip.  One-time, non-iterative.
    for (auto &route : solution_.routes)
    {
        if (route.empty() || route.timelineTimeWarp() == 0)
            continue;

        auto const &vehType = data.vehicleType(route.vehicleType());
        if (vehType.forbiddenWindows.empty() || vehType.reloadDepots.empty())
            continue;
        if (route.numTrips() >= route.maxTrips())
            continue;

        // Walk the route timeline to find clients whose service crosses
        // the first forbidden window.
        auto const fStart = vehType.forbiddenWindows[0].first;
        auto const &durations = data.durationMatrix(vehType.profile);

        Duration now = vehType.twEarly;
        std::vector<size_t> lateClients;
        size_t firstLateIdx = route.size() - 1;

        for (size_t idx = 0; idx < route.size(); ++idx)
        {
            auto *node = route[idx];
            if (idx > 0)  // a break is no place: its edges alias around it
                now += durations(route.location(idx - 1), route.location(idx));

            if (node->isDepot() || node->isReloadDepot())
                continue;

            if (data.isBreak(node->client()))  // rest, never a late client
            {
                now += data.pauseDuration(vehType, node->client());
                continue;
            }

            ProblemData::Client const &cl = data.location(node->client());
            auto const wait = cl.twEarly > now ? cl.twEarly - now : Duration(0);
            auto const serviceEnd = now + wait + cl.serviceDuration;

            if (serviceEnd > fStart)
            {
                firstLateIdx = std::min(firstLateIdx, idx);
                lateClients.push_back(node->client());
            }

            now = serviceEnd;
        }

        // The late clients move to a new trip, so cutting before the first
        // of them must not separate a pickup from its delivery.
        if (lateClients.empty() || route.carriesShipmentAfter(firstLateIdx - 1))
            continue;

        // Remove late clients (in reverse order to keep indices valid).
        for (auto it = lateClients.rbegin(); it != lateClients.rend(); ++it)
        {
            auto *U = &solution_.nodes[*it];
            if (!U->route())
                continue;
            U->route()->remove(U->idx());
        }
        route.update();

        // Check if the remaining operating time after the last forbidden
        // window can fit the late clients.  If not, leave them unassigned.
        Duration latestFWEnd = 0;
        for (auto const &[fStart, fEnd] : vehType.forbiddenWindows)
            if (fEnd > latestFWEnd)
                latestFWEnd = fEnd;

        Duration remainingTime = vehType.twLate - latestFWEnd;
        Duration lateService = 0;
        for (auto client : lateClients)
        {
            ProblemData::Client const &cl = data.location(client);
            lateService += cl.serviceDuration;
        }

        if (lateService > remainingTime)
            continue;  // New trip won't fit — leave clients unassigned

        // Insert removed clients as a new trip at the end of the route.
        auto const reloadDepot = vehType.reloadDepots[0];
        for (auto client : lateClients)
        {
            auto *U = &solution_.nodes[client];
            auto const insertIdx = route.size() - 1;  // before end depot
            route.insert(insertIdx, U);
        }
        // Insert one reload depot before the late clients to form a new trip.
        {
            size_t firstLateIdx = route.size() - 1;
            for (size_t idx = 1; idx < route.size() - 1; ++idx)
            {
                auto *node = route[idx];
                for (auto c : lateClients)
                {
                    if (node->client() == c)
                    {
                        firstLateIdx = idx;
                        goto found;
                    }
                }
            }
        found:
            Route::Node depotNode(reloadDepot);
            route.insert(firstLateIdx, &depotNode);
        }
        route.update();
    }
}

void LocalSearch::improveWithMultiTrip(
    [[maybe_unused]] CostEvaluator const &costEvaluator, bool skipFeasibility)
{
    // This function tries to insert unassigned clients with prizes by creating
    // new trips. Unlike the main local search insert logic, this is a one-time
    // pass that won't cause infinite loops.
    //
    // For each unassigned client with a prize:
    // 1. Check if the client fits alone in a trip (capacity check)
    // 2. Find a route with multi-trip capability
    // 3. Estimate if adding a new trip is beneficial (prize vs travel cost)
    // 4. If yes, insert the client as a new trip
    //
    // Sort by tw_early so clients with earlier time windows are inserted
    // first.  New trips are appended at the route end, so inserting in
    // time order avoids "can't arrive in time" rejections.
    if (!anyVehicleReloads(data))
        return;

    std::vector<size_t> candidates;
    auto const hasShipments = data.hasShipments();
    for (auto client = data.numDepots(); client != data.numLocations();
         ++client)
    {
        auto *U = &solution_.nodes[client];
        if (U->route())
            continue;
        ProblemData::Client const &cd = data.location(client);
        if (cd.prize > 0 && !cd.isBreak)
            candidates.push_back(client);
    }

    // A trip of its own would hold a delivery without its pickup.
    if (hasShipments)
        std::erase_if(candidates,
                      [&](size_t client)
                      { return data.isShipmentDelivery(client); });

    std::sort(candidates.begin(),
              candidates.end(),
              [&](size_t a, size_t b) -> bool
              {
                  ProblemData::Client const &ca = data.location(a);
                  ProblemData::Client const &cb = data.location(b);
                  return ca.twEarly.get() < cb.twEarly.get();
              });

    for (auto client : candidates)
    {
        auto *U = &solution_.nodes[client];
        if (U->route())  // already assigned (by earlier iteration)
            continue;

        ProblemData::Client const &clientData = data.location(client);

        // Skip if a mutually exclusive group member is already assigned.
        if (clientData.group)
        {
            auto const &group = data.group(*clientData.group);
            if (group.mutuallyExclusive)
            {
                bool skip = false;
                for (auto member : group.clients())
                {
                    if (member != client && solution_.nodes[member].route())
                    {
                        skip = true;
                        break;
                    }
                }
                if (skip)
                    continue;
            }
        }

        // Find the best route to add a new trip
        Route *bestRoute = nullptr;
        Cost bestCost = 0;  // Must be negative to be worth inserting

        for (auto &route : solution_.routes)
        {
            if (route.empty())
                continue;

            auto const &vehType = data.vehicleType(route.vehicleType());

            // This is an insertion, and it does not go through
            // Solution::insert, so the reachability filter there does not
            // cover it.
            if (!data.isAllowed(vehType.profile, client))
                continue;

            // Check if multi-trip is available
            if (vehType.reloadDepots.empty())
                continue;
            if (route.numTrips() >= route.maxTrips())
                continue;

            // Check if route is currently feasible (avoid making bad routes
            // worse).  When called as a recovery pass after stripFW,
            // skipFeasibility is true — the route may be infeasible due to
            // bad trip ordering, but inserting at correct positions reduces TW.
            if (!skipFeasibility && !route.isFeasible())
                continue;

            // Check if client fits alone in a trip
            bool clientFits = true;
            for (size_t d = 0;
                 d < data.numLoadDimensions() && d < vehType.capacity.size();
                 ++d)
            {
                Load clientDemand = 0;
                if (d < clientData.delivery.size())
                    clientDemand
                        = std::max(clientDemand, clientData.delivery[d]);
                if (d < clientData.pickup.size())
                    clientDemand = std::max(clientDemand, clientData.pickup[d]);

                if (clientDemand > vehType.capacity[d])
                {
                    clientFits = false;
                    break;
                }
            }

            if (!clientFits)
                continue;

            // Estimate the cost of adding a new trip
            auto const reloadDepot = vehType.reloadDepots[0];
            auto const profile = vehType.profile;
            auto const &distMatrix = data.distanceMatrix(profile);
            auto const &durMatrix = data.durationMatrix(profile);

            auto const dist = distMatrix(reloadDepot, client)
                              + distMatrix(client, reloadDepot);
            auto const dur = durMatrix(reloadDepot, client)
                             + durMatrix(client, reloadDepot)
                             + clientData.serviceDuration;

            // Check if adding this trip would exceed the hard duration cap
            auto const maxDuration = vehType.maxDuration;
            auto const currentDuration = route.duration();
            if (maxDuration < std::numeric_limits<Duration>::max())
            {
                Duration reloadTime = 0;
                if (reloadDepot < data.numDepots())
                {
                    ProblemData::Depot const &depot
                        = data.location(reloadDepot);
                    reloadTime = depot.serviceDuration;
                }

                if (currentDuration + dur + reloadTime > maxDuration)
                    continue;  // Would exceed the hard duration cap
            }

            // Calculate cost: prize gained minus travel cost.
            //
            // This is deliberately optimistic, and deliberately not the
            // objective: raw distance units against a prize, rather than the
            // penalised delta insertTripCost() would give. Replacing it with
            // the exact figure was tried and reverted. It is correct, and it
            // makes this pass nearly a no-op — it can then only find trips the
            // main search would already have taken, and the whole point of
            // this last-resort pass is to place clients that search gave up
            // on. Measured on the 570-client production instance: exact
            // pricing here dropped coverage from 426/432 clients to 321/346,
            // failing the 400 gate on three of five seeds.
            //
            // Sibling site Solution.cpp does use insertTripCost(); that one is
            // a genuine comparison against an exactly-priced alternative, so
            // the two numbers have to be in the same currency. Here there is
            // no alternative to compare against — the threshold is a bare
            // zero — so the optimism is the mechanism, not a bug.
            //
            // A vehicle lock's price is not travel, though: it is a price the
            // caller set for exactly this assignment, so it counts in full.
            Cost tripCost = -static_cast<Cost>(clientData.prize)
                            + static_cast<Cost>(dist.get())
                            + data.lockPenalty(route.vehicleType(), client);

            if (tripCost < bestCost)
            {
                bestCost = tripCost;
                bestRoute = &route;
            }
        }

        // If we found a beneficial route, insert the client at the right
        // position.  Walk the route to find the first trip boundary where
        // departing would let us reach the client within its time window.
        // Fall back to the end if no earlier position works.
        if (bestRoute && bestCost < 0)
        {
            auto &failed = failedTrip_[client];
            auto const stamp = stampOf(bestRoute);
            if (failed.route == bestRoute && failed.stamp == stamp)
                continue;

            auto const &vehType = data.vehicleType(bestRoute->vehicleType());
            auto const reloadDepot = vehType.reloadDepots[0];
            auto const profile = vehType.profile;
            auto const &durMatrix = data.durationMatrix(profile);

            // Default: insert at end
            size_t insertIdx = bestRoute->size() - 1;
            bool foundBoundary = false;

            // Check if we can insert at the very beginning (before
            // all existing clients).  The vehicle departs at twEarly
            // and travels directly to the new client.
            bool canInsertAtBeginning = false;
            {
                Duration arrive
                    = vehType.twEarly + durMatrix(vehType.startDepot, client);
                arrive = advancePastForbidden(arrive, vehType.forbiddenWindows);
                if (arrive <= clientData.twLate)
                    canInsertAtBeginning = true;
            }

            // Scan trip boundaries (reload depots and end depot) for
            // the latest feasible position.  Using the last feasible
            // boundary maintains chronological ordering when
            // candidates are inserted in twEarly order.
            Duration now = vehType.twEarly;
            for (size_t idx = 0; idx < bestRoute->size(); ++idx)
            {
                auto *node = (*bestRoute)[idx];
                if (idx > 0)  // breaks alias to the node before them
                    now += durMatrix(bestRoute->location(idx - 1),
                                     bestRoute->location(idx));

                now = advancePastForbidden(now, vehType.forbiddenWindows);

                if (data.isBreak(node->client()))
                {
                    now += data.pauseDuration(vehType, node->client());
                    continue;
                }

                if (node->isReloadDepot() || (node->isDepot() && idx > 0))
                {
                    Duration depart = now;
                    if (node->isReloadDepot())
                    {
                        ProblemData::Depot const &dp
                            = data.location(node->client());
                        depart += dp.serviceDuration;
                        depart = advancePastForbidden(depart,
                                                      vehType.forbiddenWindows);
                    }
                    Duration arrive
                        = depart + durMatrix(node->client(), client);

                    if (arrive <= clientData.twLate)
                    {
                        insertIdx = idx;
                        foundBoundary = true;
                    }
                }

                // Advance past client service
                if (!node->isDepot() && !node->isReloadDepot())
                {
                    ProblemData::Client const &cl
                        = data.location(node->client());
                    auto const wait
                        = cl.twEarly > now ? cl.twEarly - now : Duration(0);
                    now += wait + cl.serviceDuration;
                }
                else if (node->isReloadDepot())
                {
                    ProblemData::Depot const &dp
                        = data.location(node->client());
                    now += dp.serviceDuration;
                    now = advancePastForbidden(now, vehType.forbiddenWindows);
                }
            }

            Route::Node depot = {reloadDepot};
            size_t clientIdx, depotIdx;
            if (!foundBoundary && canInsertAtBeginning)
            {
                // Insert at beginning: client first, then reload
                // after it, so the new client starts the first trip.
                bestRoute->insert(1, U);
                bestRoute->insert(2, &depot);
                clientIdx = 1;
                depotIdx = 2;
            }
            else
            {
                // Normal: reload before client at trip boundary.
                bestRoute->insert(insertIdx, U);
                bestRoute->insert(insertIdx, &depot);
                clientIdx = insertIdx + 1;
                depotIdx = insertIdx;
            }
            bestRoute->update();

            // If the insertion made the route infeasible (e.g. the new
            // trip's service exceeds tw_late after forbidden window
            // delays), undo the insertion.
            if (!bestRoute->isFeasible())
            {
                // Remove client first (it's after the depot node),
                // then the depot node.
                if (clientIdx > depotIdx)
                {
                    bestRoute->remove(clientIdx);
                    bestRoute->remove(depotIdx);
                }
                else
                {
                    bestRoute->remove(depotIdx);
                    bestRoute->remove(clientIdx);
                }
                bestRoute->update();
                routeStamp_[bestRoute->idx()].sameSince
                    = bestRoute->numUpdates();
                failed = {bestRoute, stamp};
                continue;
            }

            searchSpace_.markPromising(U);
        }
    }
}

size_t LocalSearch::stampOf(Route const *route)
{
    assert(!route->isDirty());

    auto &stamp = routeStamp_[route->idx()];
    if (stamp.sameSince != route->numUpdates())
        stamp = {route->numUpdates(), route->numUpdates()};

    return stamp.stamp;
}

void LocalSearch::stripForbiddenWindowViolations()
{
    for (auto &route : solution_.routes)
    {
        if (route.empty())
            continue;

        auto const &vehType = data.vehicleType(route.vehicleType());
        if (vehType.forbiddenWindows.empty())
            continue;

        // Walk the schedule forward to find clients whose service end
        // exceeds tw_late after accounting for forbidden window delays.
        // We always check (not gated on timeWarp) because the DS-based
        // timeWarp doesn't account for FW delays pushing past tw_late.
        auto const &durations = data.durationMatrix(vehType.profile);
        Duration now = vehType.twEarly;

        std::vector<size_t> toRemove;

        for (size_t idx = 0; idx < route.size(); ++idx)
        {
            auto *node = route[idx];
            if (idx > 0)  // breaks alias to the node before them
                now += durations(route.location(idx - 1), route.location(idx));

            now = advancePastForbidden(now, vehType.forbiddenWindows);

            if (node->isDepot() || node->isReloadDepot())
            {
                if (node->isReloadDepot())
                {
                    ProblemData::Depot const &depot
                        = data.location(node->client());
                    now += depot.serviceDuration;
                    now = advancePastForbidden(now, vehType.forbiddenWindows);

                    // Lookahead: if next node is a client whose presence
                    // at that location would overlap a forbidden window,
                    // wait at the depot.  Mirrors Route::update() logic,
                    // where a break next is taken at the depot.
                    if (idx + 1 < route.size() && !route[idx + 1]->isDepot()
                        && !route[idx + 1]->isReloadDepot())
                    {
                        auto const travel = durations(route.location(idx),
                                                      route.location(idx + 1));
                        auto const arrive = now + travel;
                        auto const nextLoc = route[idx + 1]->client();
                        ProblemData::Client const &next
                            = data.location(nextLoc);
                        auto const svcStart = std::max(arrive, next.twEarly);
                        auto const svcEnd
                            = svcStart
                              + (data.isBreak(nextLoc)
                                     ? data.pauseDuration(vehType, nextLoc)
                                     : next.serviceDuration);

                        for (auto const &[fStart, fEnd] :
                             vehType.forbiddenWindows)
                        {
                            if (arrive < fEnd && svcEnd > fStart)
                            {
                                if (fEnd > now)
                                    now = fEnd;
                                break;
                            }
                        }
                    }
                }
                continue;
            }

            if (data.isBreak(node->client()))  // rest, not an optional client
            {
                now += data.pauseDuration(vehType, node->client());
                continue;
            }

            ProblemData::Client const &cl = data.location(node->client());
            auto const wait = cl.twEarly > now ? cl.twEarly - now : Duration(0);
            now += wait;

            auto const serviceEnd = now + cl.serviceDuration;
            if (serviceEnd > vehType.twLate && !cl.required)
                toRemove.push_back(node->client());

            now = serviceEnd;
        }

        if (toRemove.empty())
            continue;

        // Remove in reverse index order.
        for (auto it = toRemove.rbegin(); it != toRemove.rend(); ++it)
        {
            auto *U = &solution_.nodes[*it];
            if (U->route() == &route)
                route.removeWithDependents(U->idx());
        }

        // Clean up orphaned reload depots (depot with no clients after it
        // before the next depot/end).
        bool changed = true;
        while (changed)
        {
            changed = false;
            for (size_t idx = 1; idx < route.size() - 1; ++idx)
            {
                if (!route[idx]->isReloadDepot())
                    continue;

                // Check if next node is a depot or end — if so, this reload
                // depot has no clients after it in its trip.
                bool orphaned = (idx + 1 >= route.size() - 1)
                                || route[idx + 1]->isDepot()
                                || route[idx + 1]->isReloadDepot();
                if (orphaned)
                {
                    route.remove(idx);
                    changed = true;
                    break;  // restart scan after removal
                }
            }
        }

        route.update();
    }
}

void LocalSearch::stripInfeasibleForbiddenWindowClients()
{
    for (auto &route : solution_.routes)
    {
        if (route.empty() || route.isFeasible())
            continue;

        auto const &vehType = data.vehicleType(route.vehicleType());
        if (vehType.forbiddenWindows.empty())
            continue;

        // Route is infeasible and has forbidden windows.  Strip
        // non-required clients one at a time (worst overlap first)
        // until feasible or no more optional clients remain.
        bool changed = true;
        while (changed && !route.isFeasible())
        {
            changed = false;

            auto const &durations = data.durationMatrix(vehType.profile);
            Duration now = vehType.twEarly;
            size_t worstClient = 0;
            Duration worstOverlap = 0;

            for (size_t idx = 0; idx < route.size(); ++idx)
            {
                auto *node = route[idx];
                if (idx > 0)  // breaks alias to the node before them
                    now += durations(route.location(idx - 1),
                                     route.location(idx));

                now = advancePastForbidden(now, vehType.forbiddenWindows);

                if (node->isDepot() || node->isReloadDepot())
                {
                    if (node->isReloadDepot())
                    {
                        ProblemData::Depot const &dp
                            = data.location(node->client());
                        now += dp.serviceDuration;
                        now = advancePastForbidden(now,
                                                   vehType.forbiddenWindows);
                    }
                    continue;
                }

                if (data.isBreak(node->client()))  // never stripped
                {
                    now += data.pauseDuration(vehType, node->client());
                    continue;
                }

                ProblemData::Client const &cl = data.location(node->client());
                if (cl.required)
                {
                    auto const wait
                        = cl.twEarly > now ? cl.twEarly - now : Duration(0);
                    now += wait + cl.serviceDuration;
                    continue;
                }

                auto const wait
                    = cl.twEarly > now ? cl.twEarly - now : Duration(0);
                auto const svcStart = now + wait;
                auto const svcEnd = svcStart + cl.serviceDuration;

                // Measure total forbidden window overlap for this client.
                Duration overlap = 0;
                for (auto const &[fStart, fEnd] : vehType.forbiddenWindows)
                {
                    auto const oStart = std::max(svcStart, fStart);
                    auto const oEnd = std::min(svcEnd, fEnd);
                    if (oStart < oEnd)
                        overlap += oEnd - oStart;
                }
                // Also count exceeding twLate as overlap.
                if (svcEnd > vehType.twLate)
                    overlap += svcEnd - vehType.twLate;

                if (overlap > worstOverlap)
                {
                    worstOverlap = overlap;
                    worstClient = node->client();
                }

                now = svcEnd;
            }

            if (worstOverlap > 0)
            {
                auto *U = &solution_.nodes[worstClient];
                if (U->route() == &route)
                {
                    route.removeWithDependents(U->idx());
                    route.update();
                    changed = true;
                }
            }
        }

        // Clean up orphaned reload depots.
        bool cleaned = true;
        while (cleaned)
        {
            cleaned = false;
            for (size_t idx = 1; idx < route.size() - 1; ++idx)
            {
                if (!route[idx]->isReloadDepot())
                    continue;
                bool orphaned = (idx + 1 >= route.size() - 1)
                                || route[idx + 1]->isDepot()
                                || route[idx + 1]->isReloadDepot();
                if (orphaned)
                {
                    route.remove(idx);
                    cleaned = true;
                    break;
                }
            }
        }

        route.update();
    }
}

bool LocalSearch::shipmentsIntact() const
{
    for (auto const &shipment : data.shipments())
    {
        auto const &pickup = solution_.nodes[shipment.pickup];
        auto const &delivery = solution_.nodes[shipment.delivery];

        if (!delivery.route())
            continue;

        if (pickup.route() != delivery.route() || pickup.idx() >= delivery.idx()
            || pickup.trip() != delivery.trip())
            return false;
    }

    return true;
}

void LocalSearch::update(Route *U, Route *V)
{
    numUpdates_++;
    searchCompleted_ = false;

    U->update();
    lastUpdated[U->idx()] = numUpdates_;

    for (auto *op : routeOps)  // this is used by some route operators
        op->update(U);         // to keep caches in sync.

    if (U != V)
    {
        V->update();
        lastUpdated[V->idx()] = numUpdates_;

        for (auto *op : routeOps)  // this is used by some route operators
            op->update(V);         // to keep caches in sync.
    }

    if (data.hasExclusiveGroups())  // a route opening or closing stales the
        for (auto const *route : {U, V})  // exclusive cache
            if (wasEmpty_[route->idx()] != route->empty())
            {
                wasEmpty_[route->idx()] = route->empty();
                occupancy_++;
            }
}

void LocalSearch::loadSolution(ex_vrp::Solution const &solution)
{
    std::fill(lastTestedNodes.begin(), lastTestedNodes.end(), -1);
    std::fill(lastTestedRoutes.begin(), lastTestedRoutes.end(), -1);
    std::fill(lastUpdated.begin(), lastUpdated.end(), 0);
    searchSpace_.markAllPromising();
    numUpdates_ = 0;

    solution_.load(solution);
    if (data.hasExclusiveGroups())
        resetExclusive();

    for (auto *nodeOp : nodeOps)
        nodeOp->init(solution);

    for (auto *routeOp : routeOps)
        routeOp->init(solution);
}

void LocalSearch::addNodeOperator(NodeOperator &op)
{
    nodeOps.emplace_back(&op);
    maxNodeOpSpan_ = std::max({maxNodeOpSpan_, op.spanU(), op.spanV()});
}

void LocalSearch::addRouteOperator(RouteOperator &op)
{
    routeOps.emplace_back(&op);
}

std::vector<NodeOperator *> const &LocalSearch::nodeOperators() const
{
    return nodeOps;
}

std::vector<RouteOperator *> const &LocalSearch::routeOperators() const
{
    return routeOps;
}

void LocalSearch::setNeighbours(SearchSpace::Neighbours neighbours)
{
    searchSpace_.setNeighbours(neighbours);
}

SearchSpace::Neighbours const &LocalSearch::neighbours() const
{
    return searchSpace_.neighbours();
}

LocalSearch::Statistics LocalSearch::statistics() const
{
    size_t numMoves = 0;
    size_t numImproving = 0;

    auto const count = [&](auto const *op)
    {
        auto const &stats = op->statistics();
        numMoves += stats.numEvaluations;
        numImproving += stats.numApplications;
    };

    std::for_each(nodeOps.begin(), nodeOps.end(), count);
    std::for_each(routeOps.begin(), routeOps.end(), count);

    assert(numImproving <= numUpdates_);
    return {numMoves, numImproving, numUpdates_};
}

LocalSearch::LocalSearch(ProblemData const &data,
                         SearchSpace::Neighbours neighbours,
                         PerturbationManager &perturbationManager)
    : data(data),
      solution_(data),
      searchSpace_(data, neighbours),
      perturbationManager_(perturbationManager),
      breakRepair_(data),
      lastTestedNodes(data.numLocations()),
      lastTestedRoutes(data.numVehicles()),
      lastUpdated(data.numVehicles()),
      clientToSameVehicleGroups_(data.numLocations()),
      inSameVehicleGroup_(data.numLocations(), false),
      retypeOp_(data),
      openable_(data.numVehicleTypes(), false),
      wasEmpty_(data.numVehicles(), true),
      routeStamp_(data.numVehicles()),
      failedTrip_(data.numLocations())
{
    lastForbidden_.resize(data.numVehicles() * data.numProfiles());

    if (data.hasExclusiveGroups())
    {
        exclusiveNeighbours_.resize(data.numVehicleTypes());
        for (size_t type = 0; type != data.numVehicleTypes(); ++type)
        {
            auto &neighbours = exclusiveNeighbours_[type];
            for (auto const group : data.exclusiveGroupsOf(type))
                for (auto const other : data.exclusiveGroups()[group])
                    if (other != type)
                        neighbours.push_back(other);

            std::sort(neighbours.begin(), neighbours.end());
            neighbours.erase(std::unique(neighbours.begin(), neighbours.end()),
                             neighbours.end());
        }
    }

    // Build client-to-same-vehicle-groups lookup for efficient constraint
    // checking during local search.
    for (size_t groupIdx = 0; groupIdx != data.numSameVehicleGroups();
         ++groupIdx)
        for (auto const client : data.sameVehicleGroup(groupIdx))
        {
            clientToSameVehicleGroups_[client].push_back(groupIdx);
            inSameVehicleGroup_[client] = true;
        }
}
