#include "SwapTails.h"

#include "Route.h"

#include <cassert>

using ex_vrp::search::SwapTails;

namespace
{
bool onLastTrip(ex_vrp::search::Route::Node *node)
{
    auto const *route = node->route();
    return node->trip() + 1 == route->numTrips();
}

// Clients after node, up to the end depot. Breaks there are not clients.
size_t clientsAfter(ex_vrp::search::Route::Node *node)
{
    auto const *route = node->route();
    auto const last = route->size() - 2;
    if (node->idx() == last || route->numBreaks() == 0)
        return last - node->idx();

    return last - node->idx()
           - route->between(node->idx() + 1, last).numBreaks();
}

// Whether route's tail after `node` holds a break: the floor reads a tail it
// gives away as locations (Route::stretch()).
bool breaksAfter(ex_vrp::search::Route::Node *node)
{
    auto const *route = node->route();
    return clientsAfter(node) != route->size() - 2 - node->idx();
}

// Change in fixed cost when route's tail after `node` becomes `incoming`
// clients: a route that gains its first client pays it, one that loses its
// last is spared it.
ex_vrp::Cost fixedCostDelta(ex_vrp::search::Route::Node *node, size_t incoming)
{
    auto const *route = node->route();
    auto const before = route->numClients();
    auto const after = before - clientsAfter(node) + incoming;
    return route->fixedVehicleCost()
           * (static_cast<ex_vrp::Cost>(after > 0)
              - static_cast<ex_vrp::Cost>(before > 0));
}
}  // namespace

template <typename Features>
ex_vrp::Cost SwapTails::tailFloor([[maybe_unused]] Features features,
                                  Route::Node *keep,
                                  Route::Node *give,
                                  CostEvaluator const &costEvaluator) const
{
    auto const *route = keep->route();
    auto const *source = give->route();
    auto const profile = route->profile();
    auto const &dist = data.distanceMatrix(profile);
    auto const &dur = data.durationMatrix(profile);

    auto const end = route->size() - 1;
    auto const first = give->idx() + 1;
    auto const last = source->size() - 2;

    // Left without clients, the route's proposal is empty, and costs nothing.
    if (keep->idx() == 0 && first > last)
        return costEvaluator.deltaFloor(route, 0, 0, 0);

    auto floor = route->kept<!Features::breakFree>(keep->idx(), end);

    // The proposals fold the end depot as a lone node, whose least duration
    // is no more than the travel to it: only the kept head's own counts.
    auto const head = route->before(keep->idx()).floorDuration(route);
    floor.duration = head;
    auto penalty = route->penaltyCost();
    auto prev = floor.headEnd;
    Duration service = 0;

    if (first <= last)
    {
        auto const tail = source->stretch(first, last);
        auto const firstLoc = source->visit(first);
        floor.distance += dist(prev, firstLoc) + tail.distance;
        floor.duration += dur(prev, firstLoc) + tail.duration;
        service = tail.service;
        prev = source->visit(last);

        if (data.hasPenaltyChannel())
            penalty += source->between(first, last)
                           .penalty(profile, route->vehicleType());
    }

    if (data.hasPenaltyChannel() && keep->idx() + 1 < end)
        penalty -= route->between(keep->idx() + 1, end - 1)
                       .penalty(profile, route->vehicleType());

    auto const endLoc = route->visit(end);
    floor.distance += dist(prev, endLoc);
    floor.duration += dur(prev, endLoc);

    if constexpr (!Features::breakFree)
    {
        auto const work = floor.duration - head;
        if (route->hasRestRule())
            floor.duration
                = route->restedFloor(keep->idx(), end, work, work - service);
        else if (route->hasBreakRule())
            floor.duration
                = std::max(floor.duration,
                           route->pausedFloor(floor.travel + work - service,
                                              floor.service + service));
    }

    return costEvaluator.deltaFloor(
        route, floor.distance, floor.duration, penalty);
}

ex_vrp::Cost SwapTails::evaluate(Route::Node *U,
                                 Route::Node *V,
                                 CostEvaluator const &costEvaluator)
{
    stats_.numEvaluations++;
    assert(!U->isEndDepot() && !U->isReloadDepot());
    assert(!V->isEndDepot() && !V->isReloadDepot());

    auto const *uRoute = U->route();
    auto const *vRoute = V->route();

    if (uRoute == vRoute)
        return 0;  // same route

    if (uRoute->idx() > vRoute->idx() && !uRoute->empty() && !vRoute->empty())
        return 0;  // move will be tackled in a later iteration

    if (!onLastTrip(U) || !onLastTrip(V))
        // We cannot move reload depots, so we only evaluate a move if it does
        // not include a reload depot.
        return 0;

    Cost deltaCost = 0;

    // We incur fixed cost if a route is currently empty but gains clients,
    // and lose it if a route loses its last client. Without breaks on either
    // route every node is a client, so the depots around U and V tell.
    if (uRoute->numBreaks() == 0 && vRoute->numBreaks() == 0)
    {
        if (uRoute->empty() && !n(V)->isEndDepot())
            deltaCost += uRoute->fixedVehicleCost();

        if (vRoute->empty() && !n(U)->isEndDepot())
            deltaCost += vRoute->fixedVehicleCost();

        if (!uRoute->empty() && U->isStartDepot() && n(V)->isEndDepot())
            deltaCost -= uRoute->fixedVehicleCost();

        if (!vRoute->empty() && V->isStartDepot() && n(U)->isEndDepot())
            deltaCost -= vRoute->fixedVehicleCost();
    }
    else  // breaks in the tails are not clients, so count clients instead
    {
        deltaCost += fixedCostDelta(U, clientsAfter(V));
        deltaCost += fixedCostDelta(V, clientsAfter(U));
    }

    auto const floors = uRoute->floorsProposals() && vRoute->floorsProposals()
                        && uRoute->profile() == vRoute->profile();

    withFeatures(data,
                 [&](auto features)
                 {
                     using Features = decltype(features);
                     if (floors
                         && (Features::breakFree
                             || (!breaksAfter(U) && !breaksAfter(V))))
                         if (auto const floor
                             = deltaCost
                               + tailFloor(features, U, V, costEvaluator)
                               + tailFloor(features, V, U, costEvaluator);
                             floor >= 0)
                         {
                             deltaCost = floor;
                             return;
                         }

                     addTailsCost(features, U, V, costEvaluator, deltaCost);
                 });

    return deltaCost;
}

template <typename Features>
void SwapTails::addTailsCost(Features features,
                             Route::Node *U,
                             Route::Node *V,
                             CostEvaluator const &costEvaluator,
                             Cost &deltaCost) const
{
    auto const *uRoute = U->route();
    auto const *vRoute = V->route();

    // deltaCost floors both proposals' duration itself.
    if (!n(U)->isEndDepot() && !n(V)->isEndDepot())
    {
        auto const uProposal
            = Route::propose(features,
                             uRoute->before(U->idx()),
                             vRoute->between(V->idx() + 1, vRoute->size() - 2),
                             uRoute->at(uRoute->size() - 1));

        auto const vProposal
            = Route::propose(features,
                             vRoute->before(V->idx()),
                             uRoute->between(U->idx() + 1, uRoute->size() - 2),
                             vRoute->at(vRoute->size() - 1));

        costEvaluator.deltaCost(deltaCost, uProposal, vProposal);
    }
    else if (!n(U)->isEndDepot() && n(V)->isEndDepot())
    {
        auto const uProposal = Route::propose(
            features, uRoute->before(U->idx()), uRoute->at(uRoute->size() - 1));

        auto const vProposal
            = Route::propose(features,
                             vRoute->before(V->idx()),
                             uRoute->between(U->idx() + 1, uRoute->size() - 2),
                             vRoute->at(vRoute->size() - 1));

        costEvaluator.deltaCost(deltaCost, uProposal, vProposal);
    }
    else if (n(U)->isEndDepot() && !n(V)->isEndDepot())
    {
        auto const uProposal
            = Route::propose(features,
                             uRoute->before(U->idx()),
                             vRoute->between(V->idx() + 1, vRoute->size() - 2),
                             uRoute->at(uRoute->size() - 1));

        auto const vProposal = Route::propose(
            features, vRoute->before(V->idx()), vRoute->at(vRoute->size() - 1));

        costEvaluator.deltaCost(deltaCost, uProposal, vProposal);
    }
}

bool SwapTails::keepsShipments(Route::Node *U, Route::Node *V) const
{
    // Neither cut may separate a pickup from its delivery.
    return !U->route()->carriesShipmentAfter(U->idx())
           && !V->route()->carriesShipmentAfter(V->idx());
}

void SwapTails::apply(Route::Node *U, Route::Node *V) const
{
    stats_.numApplications++;
    auto *nU = n(U);
    auto *nV = n(V);

    auto insertIdx = U->idx() + 1;
    while (!nV->isEndDepot())
    {
        auto *node = nV;
        nV = n(nV);
        V->route()->remove(node->idx());
        U->route()->insert(insertIdx++, node);
    }

    insertIdx = V->idx() + 1;
    while (!nU->isEndDepot())
    {
        auto *node = nU;
        nU = n(nU);
        U->route()->remove(node->idx());
        V->route()->insert(insertIdx++, node);
    }
}

template <> bool ex_vrp::search::supports<SwapTails>(ProblemData const &data)
{
    // Does not work for TSP, since the operator needs at least two routes.
    return data.numVehicles() > 1;
}
