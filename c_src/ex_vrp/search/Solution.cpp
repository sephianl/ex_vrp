#include "Solution.h"

#include "primitives.h"

#include <algorithm>
#include <cassert>
#include <cstring>
#include <iterator>
#include <limits>

using ex_vrp::search::Solution;

namespace
{
// Whether route is the solution route of the given vehicle type with these
// trips, each as unload() writes it: start depot, end depot, number of visits
// and the visits.
bool hasTrips(ex_vrp::Route const &route,
              size_t vehicleType,
              std::vector<size_t> const &trips)
{
    if (route.vehicleType() != vehicleType)
        return false;

    auto pos = trips.begin();
    for (auto const &trip : route.trips())
    {
        if (trips.end() - pos < 3 || trip.startDepot() != pos[0]
            || trip.endDepot() != pos[1] || trip.size() != pos[2])
            return false;

        auto const visits = pos + 3;
        if (static_cast<size_t>(trips.end() - visits) < trip.size()
            || !std::equal(trip.begin(), trip.end(), visits))
            return false;

        pos = visits + static_cast<std::ptrdiff_t>(trip.size());
    }

    return pos == trips.end();
}

std::vector<ex_vrp::Trip> makeTrips(ex_vrp::ProblemData const &data,
                                    size_t vehicleType,
                                    std::vector<size_t> const &trips)
{
    std::vector<ex_vrp::Trip> made;
    for (auto pos = trips.begin(); pos != trips.end();)
    {
        auto const visits = pos + 3;
        auto const end = visits + static_cast<std::ptrdiff_t>(pos[2]);
        made.emplace_back(data,
                          std::vector<size_t>(visits, end),
                          vehicleType,
                          pos[0],
                          pos[1]);
        pos = end;
    }

    return made;
}
}  // namespace

Solution::Solution(ProblemData const &data)
    : data_(data),
      deliveryNeighbourMark_(data.numLocations(), 0),
      unloaded_(data.numVehicles())
{
    nodes.reserve(data.numLocations());
    for (size_t loc = 0; loc != data.numLocations(); ++loc)
        nodes.emplace_back(loc);

    for (auto const &shipment : data.shipments())
    {
        nodes[shipment.pickup].pairWith(&nodes[shipment.delivery]);
        nodes[shipment.delivery].pairWith(&nodes[shipment.pickup]);
    }

    routes.reserve(data.numVehicles());
    typeOffset_.reserve(data.numVehicleTypes());
    size_t rIdx = 0;
    for (size_t vehType = 0; vehType != data.numVehicleTypes(); ++vehType)
    {
        typeOffset_.push_back(rIdx);
        auto const numAvailable = data.vehicleType(vehType).numAvailable;
        for (size_t vehicle = 0; vehicle != numAvailable; ++vehicle)
            routes.emplace_back(data, rIdx++, vehType);
    }
}

bool Solution::isHeld(size_t group, Route const *except) const
{
    for (auto const vehType : data_.exclusiveGroups()[group])
    {
        auto const begin = typeOffset_[vehType];
        auto const end = begin + data_.vehicleType(vehType).numAvailable;
        for (auto idx = begin; idx != end; ++idx)
            if (!routes[idx].empty() && &routes[idx] != except)
                return true;
    }

    return false;
}

bool Solution::mayOpenExclusive(Route const *route, Route const *freed) const
{
    for (auto const group : data_.exclusiveGroupsOf(route->vehicleType()))
        if (isHeld(group, freed))
            return false;

    return true;
}

void Solution::holders(size_t vehType,
                       Route const *except,
                       std::vector<Route *> &out)
{
    out.clear();
    for (auto const group : data_.exclusiveGroupsOf(vehType))
        for (auto const member : data_.exclusiveGroups()[group])
        {
            auto const begin = typeOffset_[member];
            auto const end = begin + data_.vehicleType(member).numAvailable;
            for (auto idx = begin; idx != end; ++idx)
            {
                auto *route = &routes[idx];
                if (!route->empty() && route != except
                    && std::find(out.begin(), out.end(), route) == out.end())
                    out.push_back(route);
            }
        }
}

ex_vrp::search::Route *Solution::emptyRoute(size_t vehType)
{
    auto const begin = routes.begin() + typeOffset_[vehType];
    auto const end = begin + data_.vehicleType(vehType).numAvailable;
    auto const empty = std::find_if(
        begin, end, [](Route const &route) { return route.empty(); });

    return empty == end ? nullptr : &*empty;
}

void Solution::load(ex_vrp::Solution const &solution)
{
    // Determine offsets for vehicle types.
    std::vector<size_t> vehicleOffset(data_.numVehicleTypes(), 0);
    for (size_t vehType = 1; vehType < data_.numVehicleTypes(); vehType++)
    {
        auto const prevAvail = data_.vehicleType(vehType - 1).numAvailable;
        vehicleOffset[vehType] = vehicleOffset[vehType - 1] + prevAvail;
    }

    for (auto const &solRoute : solution.routes())
    {
        // Determine index of next route of this type to load, where we rely
        // on solution to be valid to not exceed the number of vehicles per
        // vehicle type.
        auto const idx = vehicleOffset[solRoute.vehicleType()]++;
        auto &route = routes[idx];

        if (route == solRoute)  // then the current route is still OK and we
            continue;           // can skip inserting and updating

        // Else we need to clear the route and insert the updated route from
        // the solution.
        route.clear();

        // Routes use a representation with nodes for each client, reload depot
        // (one per trip), and start/end depots. The start depot doubles as the
        // reload depot for the first trip.
        route.reserve(solRoute.size() + solRoute.numTrips() + 1);

        // Under a rest rule the route's walk places its breaks and rests as
        // the search prices it (Route::pauses()), so it starts without the
        // ones it had; unload() writes them back.
        auto const walksPauses
            = data_.vehicleType(solRoute.vehicleType()).hasRestRule();

        for (size_t tripIdx = 0; tripIdx != solRoute.numTrips(); ++tripIdx)
        {
            auto const &trip = solRoute.trip(tripIdx);

            if (tripIdx != 0)  // then we first insert a trip delimiter.
            {
                Route::Node depot = {trip.startDepot()};
                route.push_back(&depot);
            }

            for (auto const client : trip)
                if (!walksPauses || !data_.isBreak(client))
                    route.push_back(&nodes[client]);
        }

        route.update();
    }

    // Finally, we clear any routes that we have not re-used or inserted from
    // the solution.
    size_t firstOfType = 0;
    for (size_t vehType = 0; vehType != data_.numVehicleTypes(); ++vehType)
    {
        auto const numAvailable = data_.vehicleType(vehType).numAvailable;
        auto const firstOfNextType = firstOfType + numAvailable;
        for (size_t idx = vehicleOffset[vehType]; idx != firstOfNextType; ++idx)
            routes[idx].clear();

        firstOfType = firstOfNextType;
    }
}

ex_vrp::Solution Solution::unload() const
{
    std::vector<ex_vrp::Route> solRoutes;
    solRoutes.reserve(data_.numVehicles());

    std::vector<size_t> visits;

    // The pause clients on no route, which take the pauses the walks of
    // routes under a rest rule placed themselves (Route::pauses()).
    std::vector<size_t> freeRests;
    std::vector<size_t> freeBreaks;
    for (size_t client = data_.numDepots(); client != data_.numLocations();
         ++client)
        if (data_.isBreak(client) && !nodes[client].route())
            (data_.isRest(client) ? freeRests : freeBreaks).push_back(client);

    // Writes the pauses on the leg into node idx out before it, in the order
    // the walk took them: its own from the free ones, while there are any, and
    // the route's pause nodes on that leg as they were.
    auto const writePauses
        = [&](Route const &route, size_t idx, size_t &pause, size_t &node)
    {
        auto const &pauses = route.pauses();
        for (; pause != pauses.size() && pauses[pause].idx == idx; ++pause)
        {
            if (pauses[pause].fixed)
            {
                while (!data_.isBreak(route[node]->client()))
                    ++node;

                visits.push_back(route[node++]->client());
                continue;
            }

            auto &pool = pauses[pause].kind == PauseKind::REST ? freeRests
                                                               : freeBreaks;
            if (!pool.empty())
            {
                visits.push_back(pool.back());
                pool.pop_back();
            }
        }
    };

    // Each trip of the route being written, as its start depot, end depot,
    // number of visits and the visits.
    std::vector<size_t> tripsOut;

    for (auto const &route : routes)
    {
        if (route.empty())
            continue;

        tripsOut.clear();
        visits.clear();
        visits.reserve(route.numClients());

        auto const walked = !route.pauses().empty();
        size_t pause = 0;      // the next of route.pauses() to write
        size_t pauseNode = 0;  // the route's pause nodes before this written

        auto const *prevDepot = route[0];
        for (size_t idx = 1; idx != route.size(); ++idx)
        {
            auto const *node = route[idx];

            if (walked)
            {
                if (data_.isBreak(node->client()))
                    continue;

                writePauses(route, idx, pause, pauseNode);
            }

            if (!node->isDepot())
            {
                visits.push_back(node->client());
                continue;
            }

            tripsOut.push_back(prevDepot->client());
            tripsOut.push_back(node->client());
            tripsOut.push_back(visits.size());
            tripsOut.insert(tripsOut.end(), visits.begin(), visits.end());

            visits.clear();
            prevDepot = node;
        }

        auto &unloaded = unloaded_[route.idx()];
        if (!unloaded || !hasTrips(*unloaded, route.vehicleType(), tripsOut))
            unloaded.emplace(data_,
                             makeTrips(data_, route.vehicleType(), tripsOut),
                             route.vehicleType());

        assert(unloaded->numTrips() == route.numTrips());
        solRoutes.push_back(*unloaded);
    }

    return {data_, std::move(solRoutes)};
}

bool Solution::insert(Route::Node *U,
                      SearchSpace const &searchSpace,
                      CostEvaluator const &costEvaluator,
                      bool required)
{
    assert(size_t(std::distance(nodes.data(), U)) < nodes.size());

    // Every estimate below reads U's own location, which a break lacks.
    // Breaks are placed by BreakRepair.
    assert(!data_.isBreak(U->client()));

    if (data_.hasShipments() && data_.isShipmentDelivery(U->client()))
        return insertDelivery(U, searchSpace, costEvaluator, required);

    // A pickup inserted alone leaves its delivery only the slack after it on
    // that route, which a full route rarely has. So the pair goes in together
    // when that improves, and the pickup alone only otherwise. A pair that
    // must be inserted goes in together without the second look.
    if (data_.hasShipments() && data_.isShipmentPickup(U->client())
        && !U->partner()->route())
    {
        ProblemData::Client const &deliveryData
            = data_.location(U->partner()->client());
        if (required && deliveryData.required)
            return insertShipment(U, searchSpace, costEvaluator, true);

        if (insertShipment(U, searchSpace, costEvaluator, false))
            return true;
    }

    Route *requiredRoute = sameVehicleRoute(U->client());
    char const *requiredVehicleName
        = requiredRoute ? data_.vehicleType(requiredRoute->vehicleType()).name
                        : nullptr;

    auto isCompatibleRoute = [&](Route const *route) -> bool
    {
        if (!mayOpen(route))
            return false;

        if (!requiredRoute)
            return true;

        if (route == requiredRoute)
            return true;

        if (requiredVehicleName && requiredVehicleName[0] != '\0')
        {
            auto const *routeName
                = data_.vehicleType(route->vehicleType()).name;
            if (routeName && routeName[0] != '\0'
                && std::strcmp(requiredVehicleName, routeName) == 0)
                return true;
        }

        return false;
    };

    // Reachability check: only filter when the instance actually forbids
    // something, because filtering unconditionally prevents VRPB/backhaul
    // client placement.
    //
    // This used to key off numProfiles() <= 1, reasoning that with a single
    // profile every client is equally reachable. That held while reachability
    // was inferred from a distance-matrix sentinel: an unreachable client on
    // the only profile meant a broken model. It stopped holding once
    // reachability became explicit, since a caller can forbid a location on
    // the only profile and mean it. Keying off the allowed sets preserves the
    // VRPB behaviour for every model that forbids nothing — all of them, by
    // default — while making forbidding work whatever the profile count.
    auto const clientLoc = U->client();
    auto isReachable = [&](Route const *route) -> bool
    {
        if (!data_.hasForbiddenLocations())
            return true;
        auto const profile = data_.vehicleType(route->vehicleType()).profile;
        return data_.isAllowed(profile, clientLoc);
    };

    Route::Node *UAfter = nullptr;
    auto bestCost = std::numeric_limits<Cost>::max();

    for (auto &route : routes)
    {
        if (isCompatibleRoute(&route) && isReachable(&route))
        {
            UAfter = route[0];
            bestCost = insertCost(U, UAfter, data_, costEvaluator);
            break;
        }
    }

    if (!UAfter)
        return false;

    for (auto const vClient : searchSpace.neighboursOf(U->client()))
    {
        auto *V = &nodes[vClient];

        if (!V->route() || !isCompatibleRoute(V->route())
            || !isReachable(V->route()))
            continue;

        // bestCost is a real cost from here on, so the bounded check decides
        // the same `cost < bestCost` as an exact insertCost would.
        if (Cost cost;
            insertCostBelow(U, V, data_, costEvaluator, bestCost, cost))
        {
            bestCost = cost;
            UAfter = V;
        }
    }

    for (auto &route : routes)
    {
        if (route.empty() || UAfter->route() == &route
            || !isCompatibleRoute(&route) || !isReachable(&route))
            continue;

        if (Cost cost;
            insertCostBelow(U, route[0], data_, costEvaluator, bestCost, cost))
        {
            bestCost = cost;
            UAfter = route[0];
        }
    }

    // Then empty routes, as upstream: the first usable one of each vehicle
    // type, in the shuffled type order, stopping at the first improvement.
    // Taking the cheapest over all types instead always opens the type that is
    // cheapest for this one client, so the larger vehicles of a heterogeneous
    // fleet never come into use.
    auto const usableEmpty = [&](Route const &route)
    {
        return route.empty() && isCompatibleRoute(&route)
               && isReachable(&route);
    };

    for (auto const &[vehType, offset] : searchSpace.vehTypeOrder())
    {
        auto const begin = routes.begin() + offset;
        auto const end = begin + data_.vehicleType(vehType).numAvailable;
        auto const empty = std::find_if(begin, end, usableEmpty);

        if (empty == end)
            continue;

        if (Cost cost; insertCostBelow(
                U, (*empty)[0], data_, costEvaluator, bestCost, cost))
        {
            bestCost = cost;
            UAfter = (*empty)[0];
            break;
        }
    }

    // Compute wouldExceedCapacity BEFORE the insertion decision.
    // This determines if multi-trip could help resolve the capacity issue.
    bool wouldExceedCapacity = false;
    bool canUseMultiTrip = false;
    bool hasPrize = false;
    bool clientFitsAlone = true;  // Does client fit in a single trip by itself?

    if (UAfter && UAfter->route())
    {
        auto *route = UAfter->route();
        auto const &vehType = data_.vehicleType(route->vehicleType());
        canUseMultiTrip = !vehType.reloadDepots.empty()
                          && route->numTrips() < route->maxTrips();

        auto const clientLoc = U->client();
        if (clientLoc >= data_.numDepots())
        {
            ProblemData::Client const &client = data_.location(clientLoc);
            hasPrize = client.prize > 0;

            // Check if client fits alone in a trip
            for (size_t d = 0;
                 d < data_.numLoadDimensions() && d < vehType.capacity.size();
                 ++d)
            {
                Load clientDemand = 0;
                if (d < client.delivery.size())
                    clientDemand = std::max(clientDemand, client.delivery[d]);
                if (d < client.pickup.size())
                    clientDemand = std::max(clientDemand, client.pickup[d]);

                if (clientDemand > vehType.capacity[d])
                {
                    clientFitsAlone = false;
                    break;
                }
            }
        }

        if (data_.numLoadDimensions() > 0 && !vehType.capacity.empty()
            && canUseMultiTrip)
        {
            if (clientLoc >= data_.numDepots())
            {
                ProblemData::Client const &clientData
                    = data_.location(clientLoc);
                for (size_t d = 0; d < data_.numLoadDimensions()
                                   && d < vehType.capacity.size();
                     ++d)
                {
                    auto const lastClientIdx
                        = route->size() > 2 ? route->size() - 2 : 0;
                    auto const maxIdx = std::min(UAfter->idx(), lastClientIdx);

                    size_t tripStartIdx = 1;
                    for (size_t i = maxIdx; i >= 1; --i)
                    {
                        auto *node = route->operator[](i);
                        if (node->isReloadDepot())
                        {
                            tripStartIdx = i + 1;
                            break;
                        }
                    }

                    Load tripDelivery = 0;
                    Load tripPickup = 0;
                    for (size_t i = tripStartIdx; i <= maxIdx; ++i)
                    {
                        auto *node = route->operator[](i);
                        if (node->client() >= data_.numDepots())
                        {
                            ProblemData::Client const &loc
                                = data_.location(node->client());
                            if (d < loc.delivery.size())
                                tripDelivery = tripDelivery + loc.delivery[d];
                            if (d < loc.pickup.size())
                                tripPickup = tripPickup + loc.pickup[d];
                        }
                    }

                    Load newDelivery = 0;
                    Load newPickup = 0;
                    if (d < clientData.delivery.size())
                        newDelivery = clientData.delivery[d];
                    if (d < clientData.pickup.size())
                        newPickup = clientData.pickup[d];

                    Load startLoad = tripDelivery + newDelivery;
                    Load endLoad = tripPickup + newPickup;
                    Load maxLoad = std::max(startLoad, endLoad);

                    if (maxLoad > vehType.capacity[d])
                    {
                        wouldExceedCapacity = true;
                        break;
                    }
                }
            }
        }
    }

    // Try multi-trip insertion as a separate option.
    // If the client fits alone in a trip and multi-trip is available, calculate
    // the cost of inserting as a new trip and use that if it's better.
    // IMPORTANT: We perform full feasibility checks to avoid infinite loops
    // (insert -> remove due to time warp -> insert).
    bool insertAsNewTrip = false;
    Route *newTripRoute = nullptr;

    // For vehicles with forbidden windows, the regular insertion cost
    // (from DurationSegment evaluation) doesn't include forbidden window
    // time warp.  Check whether the best insertion route's current end
    // time plus the client's service would cross a forbidden window.
    // If so, inflate bestCost so multi-trip gets a fair comparison.
    if (UAfter && UAfter->route())
    {
        auto const &vt = data_.vehicleType(UAfter->route()->vehicleType());
        if (!vt.forbiddenWindows.empty())
        {
            // Estimate route end time: twEarly + duration (before time warp).
            // timelineTimeWarp() excludes penalty-only terms (drive excess)
            // that do not shift the clock, unlike timeWarp() itself.
            auto const routeEnd = vt.twEarly + UAfter->route()->duration()
                                  - UAfter->route()->timelineTimeWarp();
            ProblemData::Client const &cl = data_.location(U->client());

            for (auto const &[fStart, fEnd] : vt.forbiddenWindows)
            {
                // Would the client's service extend into the forbidden
                // window?  Route end + travel (~1) + service > fStart.
                if (routeEnd + cl.serviceDuration > fStart && routeEnd < fEnd)
                {
                    bestCost = std::max(bestCost, Cost(0));
                    break;
                }
            }
        }
    }

    if (hasPrize && clientFitsAlone && bestCost >= 0)
    {
        // The regular insertion didn't find an improving move (bestCost >= 0),
        // or we inflated it because of forbidden window time warp.
        // Try inserting as a new trip on a route that supports multi-trip.
        auto const clientLoc = U->client();
        ProblemData::Client const &client = data_.location(clientLoc);

        for (auto &route : routes)
        {
            // A new trip is an insertion like the ones above, so it must keep
            // to the same routes: one U's profile may visit, and the one its
            // same-vehicle group already rides.
            if (route.empty() || !isCompatibleRoute(&route)
                || !isReachable(&route))
                continue;

            auto const &vehType = data_.vehicleType(route.vehicleType());
            if (vehType.reloadDepots.empty())
                continue;
            if (route.numTrips() >= route.maxTrips())
                continue;

            // Skip routes that already have time warp, unless the time
            // warp is from forbidden windows (a new trip would fix it).
            // Drive excess also skips: a new trip only adds driving.
            if (route.timeWarp() > 0 && vehType.forbiddenWindows.empty())
                continue;

            auto const reloadDepot = vehType.reloadDepots[0];
            auto const profile = vehType.profile;
            auto const &durMatrix = data_.durationMatrix(profile);

            // Calculate duration of the new trip (including depot service)
            Duration tripDur = durMatrix(reloadDepot, clientLoc)
                               + client.serviceDuration
                               + durMatrix(clientLoc, reloadDepot);

            // Add reload depot service time
            if (reloadDepot < data_.numDepots())
            {
                ProblemData::Depot const &depot = data_.location(reloadDepot);
                tripDur = tripDur + depot.serviceDuration;
            }

            // Check if route can accommodate the new trip duration,
            // accounting for any forbidden window delay at the trip boundary.
            Duration currentDuration = route.duration();
            Duration maxDuration = vehType.maxDuration;
            // timelineTimeWarp() excludes penalty-only terms (drive excess)
            // that do not shift the clock, unlike timeWarp() itself.
            Duration tripBoundary
                = vehType.twEarly + currentDuration - route.timelineTimeWarp();
            Duration adjustedBoundary
                = advancePastForbidden(tripBoundary, vehType.forbiddenWindows);
            Duration forbiddenDelay = adjustedBoundary - tripBoundary;

            if (maxDuration < std::numeric_limits<Duration>::max()
                && currentDuration + tripDur + forbiddenDelay > maxDuration)
                continue;  // New trip would exceed the hard duration cap

            // Check if the client's time window can be satisfied.
            // The new trip starts after the current route ends (at earliest),
            // advanced past any forbidden window.
            Duration routeEndEarly = adjustedBoundary;

            // We depart for the new trip at routeEndEarly, arrive at client
            Duration arriveAtClient
                = routeEndEarly + durMatrix(reloadDepot, clientLoc);

            // Check client time window
            if (arriveAtClient > client.twLate)
                continue;  // Would arrive too late for client

            // Check vehicle time window
            Duration finishService = std::max(arriveAtClient, client.twEarly)
                                     + client.serviceDuration;
            Duration returnToDepot
                = finishService + durMatrix(clientLoc, reloadDepot);
            if (returnToDepot > vehType.twLate)
                continue;  // Would return after vehicle's time window ends

            // Priced exactly, and in the same currency as bestCost above.
            // A hand-rolled estimate here compares raw distance units against
            // a penalised delta in cost units, which makes opening a new trip
            // look cheap however expensive it really is.
            Cost newTripCost = insertTripCost(
                U, &route, reloadDepot, route.size() - 1, data_, costEvaluator);

            if (newTripCost < bestCost)
            {
                bestCost = newTripCost;
                insertAsNewTrip = true;
                newTripRoute = &route;
            }
        }
    }

    if (required || bestCost < 0)
    {
        if (insertAsNewTrip && newTripRoute)
        {
            // Insert as a new trip at the end of the route
            auto const &vehType
                = data_.vehicleType(newTripRoute->vehicleType());
            auto const insertIdx
                = newTripRoute->size() - 1;  // Before end depot
            Route::Node depot = {vehType.reloadDepots[0]};
            newTripRoute->insert(insertIdx, &depot);
            newTripRoute->insert(insertIdx + 1, U);
            return true;
        }

        auto *route = UAfter->route();
        auto const &vehType = data_.vehicleType(route->vehicleType());

        if (wouldExceedCapacity && canUseMultiTrip
            && !route->carriesShipmentAfter(UAfter->idx()))
        {
            auto const insertIdx = UAfter->idx() + 1;
            Route::Node depot = {vehType.reloadDepots[0]};
            route->insert(insertIdx, &depot);
            route->insert(insertIdx + 1, U);
        }
        else
        {
            route->insert(UAfter->idx() + 1, U);
        }
        return true;
    }

    return false;
}

ex_vrp::search::Route *Solution::sameVehicleRoute(size_t client)
{
    for (auto const &group : data_.sameVehicleGroups())
    {
        if (std::find(group.begin(), group.end(), client) == group.end())
            continue;

        for (auto const other : group)
            if (other != client && nodes[other].route())
                return nodes[other].route();
    }

    return nullptr;
}

bool Solution::mayJoinStrictly(size_t client, Route const *route)
{
    if (data_.hasForbiddenLocations())
    {
        auto const profile = data_.vehicleType(route->vehicleType()).profile;
        if (!data_.isAllowed(profile, client))
            return false;
    }

    auto const *required = sameVehicleRoute(client);
    return !required || required == route;
}

bool Solution::insertDelivery(Route::Node *delivery,
                              SearchSpace const &searchSpace,
                              CostEvaluator const &costEvaluator,
                              bool required)
{
    auto *pickup = delivery->partner();
    if (!pickup->route())
        return insertShipment(pickup, searchSpace, costEvaluator, required);

    auto *route = pickup->route();
    if (!mayJoinStrictly(delivery->client(), route))
        return false;

    Route::Node *after = pickup;
    auto bestCost = insertCost(delivery, pickup, data_, costEvaluator);
    // When the delivery need not go in, only a cost below zero can win.
    for (auto *W = n(pickup); !W->isDepot(); W = n(W))
        if (Cost cost;
            insertCostBelow(delivery,
                            W,
                            data_,
                            costEvaluator,
                            required ? bestCost : std::min<Cost>(bestCost, 0),
                            cost))
        {
            bestCost = cost;
            after = W;
        }

    if (!required && bestCost >= 0)
        return false;

    route->insert(after->idx() + 1, delivery);
    return true;
}

bool Solution::insertShipment(Route::Node *pickup,
                              SearchSpace const &searchSpace,
                              CostEvaluator const &costEvaluator,
                              bool required)
{
    auto *delivery = pickup->partner();

    Route::Node *bestV = nullptr;
    Route::Node *bestW = nullptr;
    auto bestCost = std::numeric_limits<Cost>::max();

    // The delivery goes directly after the pickup, or after one of its own
    // neighbours: the granular neighbourhood every other insertion keeps to.
    auto const stamp = ++deliveryNeighbourStamp_;
    for (auto const neighbour : searchSpace.neighboursOf(delivery->client()))
        deliveryNeighbourMark_[neighbour] = stamp;

    auto const deliveryMayFollow
        = [&](Route::Node const *V, Route::Node const *W)
    { return W == V || deliveryNeighbourMark_[W->client()] == stamp; };

    // Whether inserting after V and W costs less than the best so far. When
    // the pair need not go in, only a cost below zero can win, so that bounds
    // the search from the start; otherwise the first position is exact.
    auto const improves = [&](Route::Node *V, Route::Node *W, Cost &cost)
    {
        auto const bound = required ? bestCost : std::min<Cost>(bestCost, 0);
        if (bound != std::numeric_limits<Cost>::max())
            return insertShipmentCostBelow(
                pickup, V, W, data_, costEvaluator, bound, cost);

        cost = insertShipmentCost(pickup, V, W, data_, costEvaluator);
        return cost < bestCost;
    };

    auto const tryAfter = [&](Route::Node *V)
    {
        auto *route = V->route();
        if (!mayOpen(route) || !mayJoinStrictly(pickup->client(), route)
            || !mayJoinStrictly(delivery->client(), route))
            return;

        for (auto *W = V;; W = n(W))
        {
            if (Cost cost; deliveryMayFollow(V, W) && improves(V, W, cost))
            {
                bestCost = cost;
                bestV = V;
                bestW = W;
            }

            if (n(W)->isDepot())
                break;
        }
    };

    for (auto const client : {pickup->client(), delivery->client()})
        for (auto const neighbour : searchSpace.neighboursOf(client))
        {
            auto *V = &nodes[neighbour];
            if (!V->route())
                continue;

            tryAfter(V);
            tryAfter(p(V));
        }

    for (auto const &[vehType, offset] : searchSpace.vehTypeOrder())
    {
        auto const begin = routes.begin() + offset;
        auto const end = begin + data_.vehicleType(vehType).numAvailable;
        auto const empty = std::find_if(
            begin, end, [](Route const &route) { return route.empty(); });

        if (empty != end)
            tryAfter((*empty)[0]);
    }

    if (!bestV && required)
        for (auto &route : routes)
            if (mayOpen(&route) && mayJoinStrictly(pickup->client(), &route)
                && mayJoinStrictly(delivery->client(), &route))
            {
                bestV = bestW = route[0];
                break;
            }

    if (!bestV || (!required && bestCost >= 0))
        return false;

    auto *route = bestV->route();
    route->insert(bestW->idx() + 1, delivery);
    route->insert(bestV->idx() + 1, pickup);
    return true;
}
