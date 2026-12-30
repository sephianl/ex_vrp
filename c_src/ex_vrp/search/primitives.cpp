#include "primitives.h"

#include "Segments.h"

#include <algorithm>
#include <cassert>
#include <limits>

namespace
{
// Under a rest rule, the least the route lasts with U inserted after V
// (Route::restedFloor()), which can top the pause-free duration the merged
// segments give, as pauses only lengthen the route.
ex_vrp::Duration restedInsertFloor(ex_vrp::search::Route::Node *U,
                                   ex_vrp::search::Route::Node *V,
                                   ex_vrp::ProblemData const &data)
{
    auto const *route = V->route();
    auto const &dur = data.durationMatrix(route->profile());
    auto const client = U->client();
    ex_vrp::ProblemData::Client const &clientData = data.location(client);

    auto const travel = dur(V->client(), client)
                        + dur(client, (*route)[V->idx() + 1]->client());
    return route->restedFloor(
        V->idx(), V->idx() + 1, travel + clientData.serviceDuration, travel);
}

// Whether inserting U after V provably adds `out` or more to `out`, which
// then must stay below zero for the insertion to win. Works up a lower bound
// on the delta in steps, cheapest first, stopping once one rules the move
// out: the route's distance with the edge from V replaced by the two through
// U and U's penalty, then the excess load of the merged load segments, then
// the duration and time warp of the merged duration segments. These merges
// are what the proposal's folds start with; overtime, drive cost and pauses
// only add to what they give. Only for a route that floorsProposals() and has
// no reloads, so that merging the route's own segments around U is all those
// folds do before they price the result.
bool insertRuledOut(ex_vrp::search::Route::Node *U,
                    ex_vrp::search::Route::Node *V,
                    ex_vrp::ProblemData const &data,
                    ex_vrp::CostEvaluator const &costEvaluator,
                    ex_vrp::Cost out)
{
    using ex_vrp::DurationSegment;
    using ex_vrp::LoadSegment;

    auto const *route = V->route();
    auto const profile = route->profile();
    auto const vehicleType = route->vehicleType();
    auto const from = V->client();
    auto const to = (*route)[V->idx() + 1]->client();
    auto const client = U->client();

    auto const &dist = data.distanceMatrix(profile);
    auto const distance = route->kept(V->idx(), V->idx() + 1).distance
                          + dist(from, client) + dist(client, to);

    auto penalty = route->penaltyCost();
    if (data.hasPenaltyChannel())
        penalty += data.penalty(profile, client)
                   + data.lockPenalty(vehicleType, client);

    out += costEvaluator.deltaFloor(route, distance, 0, penalty);
    if (out >= 0)
        return true;

    auto const before = route->before(V->idx());
    auto const after = route->after(V->idx() + 1);
    ex_vrp::ProblemData::Client const &clientData = data.location(client);

    for (auto const dim : route->loadedDimensions())
    {
        auto const ls = LoadSegment::merge(
            before.load(dim),
            LoadSegment::merge(LoadSegment(data, client, dim),
                               after.load(dim)));
        out += costEvaluator.loadPenalty(
            ls.excessLoad(route->capacity()[dim]), 0, dim);
    }

    if (out >= 0)
        return true;

    if (!route->hasDurationCost())
        return false;

    auto const &dur = data.durationMatrix(profile);
    auto const ds = DurationSegment::merge(
        dur(from, client),
        before.duration<false>(profile, vehicleType),
        DurationSegment::merge(dur(client, to),
                               DurationSegment(clientData),
                               after.duration<false>(profile, vehicleType)));

    if (route->hasDurationBound())
    {
        auto duration = ds.duration();
        if (route->hasRestRule())
            duration = std::max(duration, restedInsertFloor(U, V, data));

        out += route->unitDurationCost() * static_cast<ex_vrp::Cost>(duration);
    }

    out += costEvaluator.twPenalty(ds.timeWarp(route->maxDuration()));
    return out >= 0;
}
}  // namespace

ex_vrp::Cost ex_vrp::search::insertCost(Route::Node *U,
                                        Route::Node *V,
                                        ProblemData const &data,
                                        CostEvaluator const &costEvaluator)
{
    if (!V->route() || U->isDepot())
        return 0;

    auto *route = V->route();
    ProblemData::Client const &client = data.location(U->client());

    Cost deltaCost
        = Cost(route->empty()) * route->fixedVehicleCost() - client.prize;

    costEvaluator.deltaCost<true>(
        deltaCost,
        Route::Proposal(route->before(V->idx()),
                        ClientSegment(data, U->client()),
                        route->after(V->idx() + 1)));

    return deltaCost;
}

bool ex_vrp::search::insertCostBelow(Route::Node *U,
                                     Route::Node *V,
                                     ProblemData const &data,
                                     CostEvaluator const &costEvaluator,
                                     Cost bound,
                                     Cost &cost)
{
    if (!V->route() || U->isDepot())
    {
        cost = 0;  // as insertCost
        return cost < bound;
    }

    auto *route = V->route();
    ProblemData::Client const &client = data.location(U->client());

    // Measured from the bound, so the evaluator's shortcuts, which stop once
    // the delta can no longer go below zero, stop once it can no longer go
    // below the bound. Only an evaluation that runs to the end is exact.
    Cost deltaCost = Cost(route->empty()) * route->fixedVehicleCost()
                     - client.prize - bound;

    if (route->floorsProposals() && !route->hasReloads()
        && insertRuledOut(U, V, data, costEvaluator, deltaCost))
        return false;

    // The proposal's duration is at least the route's travel with V's
    // outgoing edge replaced by the two through U, plus the route's client
    // service and U's own: waiting and depot service only add to it. As for
    // relocates, the bound does not hold with breaks or reloads.
    Cost durationBound = 0;
    if (route->hasDurationBound() && !data.hasBreaks() && !route->hasReloads())
    {
        auto const &dur = data.durationMatrix(route->profile());
        auto const from = V->client();
        auto const to = (*route)[V->idx() + 1]->client();
        auto const travel = route->travel() - dur(from, to)
                            + dur(from, U->client()) + dur(U->client(), to);
        auto const duration
            = travel + route->clientService() + client.serviceDuration;
        durationBound = route->unitDurationCost() * static_cast<Cost>(duration);
    }

    auto const exact = costEvaluator.deltaCost(
        deltaCost,
        Route::Proposal(route->before(V->idx()),
                        ClientSegment(data, U->client()),
                        route->after(V->idx() + 1)),
        durationBound);

    if (!exact || deltaCost >= 0)
        return false;

    cost = deltaCost + bound;
    return true;
}

ex_vrp::Cost ex_vrp::search::insertTripCost(Route::Node *U,
                                            Route const *route,
                                            size_t depot,
                                            size_t idx,
                                            ProblemData const &data,
                                            CostEvaluator const &costEvaluator)
{
    // Not a move that can be made, so it must never win a `<` comparison
    // against a real delta cost the way a zero would.
    if (!route || U->isDepot())
        return std::numeric_limits<Cost>::max();

    assert(idx >= 1 && idx < route->size());

    ProblemData::Client const &client = data.location(U->client());
    ProblemData::Depot const &depotData = data.location(depot);

    // Reload cost is not part of what deltaCost recomputes, so it is added
    // here the way RelocateWithDepot does.
    Cost deltaCost = Cost(route->empty()) * route->fixedVehicleCost()
                     + depotData.reloadCost - client.prize;

    costEvaluator.deltaCost<true>(
        deltaCost,
        Route::Proposal(route->before(idx - 1),
                        ReloadDepotSegment(data, depot),
                        ClientSegment(data, U->client()),
                        route->after(idx)));

    return deltaCost;
}

namespace
{
// Adds the shipment's insertion to `deltaCost`, as deltaCost<exact> does:
// returns whether the result is exact.
template <bool exact>
bool addShipmentInsertion(ex_vrp::Cost &deltaCost,
                          ex_vrp::search::Route::Node *pickup,
                          ex_vrp::search::Route::Node *V,
                          ex_vrp::search::Route::Node *W,
                          ex_vrp::ProblemData const &data,
                          ex_vrp::CostEvaluator const &costEvaluator)
{
    using ex_vrp::Cost;
    using ex_vrp::ProblemData;
    using ex_vrp::search::ClientSegment;
    using ex_vrp::search::Route;

    auto *delivery = pickup->partner();
    auto *route = V->route();
    assert(delivery && route && W->route() == route);
    assert(V->idx() <= W->idx() && V->trip() == W->trip());

    ProblemData::Client const &pickupData = data.location(pickup->client());
    ProblemData::Client const &deliveryData = data.location(delivery->client());

    deltaCost += Cost(route->empty()) * route->fixedVehicleCost()
                 - pickupData.prize - deliveryData.prize;

    if (V == W)
        return costEvaluator.deltaCost<exact>(
            deltaCost,
            Route::Proposal(route->before(V->idx()),
                            ClientSegment(data, pickup->client()),
                            ClientSegment(data, delivery->client()),
                            route->after(V->idx() + 1)));

    return costEvaluator.deltaCost<exact>(
        deltaCost,
        Route::Proposal(route->before(V->idx()),
                        ClientSegment(data, pickup->client()),
                        route->between(V->idx() + 1, W->idx()),
                        ClientSegment(data, delivery->client()),
                        route->after(W->idx() + 1)));
}
}  // namespace

ex_vrp::Cost
ex_vrp::search::insertShipmentCost(Route::Node *pickup,
                                   Route::Node *V,
                                   Route::Node *W,
                                   ProblemData const &data,
                                   CostEvaluator const &costEvaluator)
{
    Cost deltaCost = 0;
    addShipmentInsertion<true>(deltaCost, pickup, V, W, data, costEvaluator);
    return deltaCost;
}

bool ex_vrp::search::insertShipmentCostBelow(Route::Node *pickup,
                                             Route::Node *V,
                                             Route::Node *W,
                                             ProblemData const &data,
                                             CostEvaluator const &costEvaluator,
                                             Cost bound,
                                             Cost &cost)
{
    // Measured from the bound, as in insertCostBelow().
    Cost deltaCost = -bound;
    auto const exact = addShipmentInsertion<false>(
        deltaCost, pickup, V, W, data, costEvaluator);

    if (!exact || deltaCost >= 0)
        return false;

    cost = deltaCost + bound;
    return true;
}

namespace
{
// Delta cost of removing a pickup together with its delivery, both on the
// pickup's route.
ex_vrp::Cost removeShipmentCost(ex_vrp::search::Route::Node *pickup,
                                ex_vrp::ProblemData const &data,
                                ex_vrp::CostEvaluator const &costEvaluator)
{
    using ex_vrp::Cost;
    using ex_vrp::ProblemData;
    using ex_vrp::search::Route;

    auto *delivery = pickup->partner();
    auto *route = pickup->route();
    assert(delivery->route() == route && pickup->idx() < delivery->idx());

    ProblemData::Client const &pickupData = data.location(pickup->client());
    ProblemData::Client const &deliveryData = data.location(delivery->client());

    Cost deltaCost
        = pickupData.prize + deliveryData.prize
          - Cost(route->numClients() == 2) * route->fixedVehicleCost();

    if (pickup->idx() + 1 == delivery->idx())
        costEvaluator.deltaCost<true>(
            deltaCost,
            Route::Proposal(route->before(pickup->idx() - 1),
                            route->after(delivery->idx() + 1)));
    else
        costEvaluator.deltaCost<true>(
            deltaCost,
            Route::Proposal(
                route->before(pickup->idx() - 1),
                route->between(pickup->idx() + 1, delivery->idx() - 1),
                route->after(delivery->idx() + 1)));

    return deltaCost;
}

// Whether the unrouted U may take V's place without its shipment partner.
bool mayArriveAlone(ex_vrp::search::Route::Node const *U,
                    ex_vrp::search::Route::Node const *V,
                    ex_vrp::ProblemData const &data)
{
    auto const *pickup = U->partner();
    if (!pickup || !data.isShipmentDelivery(U->client()))
        return true;

    return pickup->route() == V->route() && pickup->trip() == V->trip()
           && pickup->idx() < V->idx();
}
}  // namespace

ex_vrp::Cost
ex_vrp::search::insertEjectingCost(Route::Node *U,
                                   Route::Node *V,
                                   Route::Node *W,
                                   ProblemData const &data,
                                   CostEvaluator const &costEvaluator)
{
    assert(!U->route() && V->route() && W->route() == V->route() && W != V);

    auto const *route = V->route();
    ProblemData::Client const &uClient = data.location(U->client());
    ProblemData::Client const &wClient = data.location(W->client());
    Cost deltaCost = wClient.prize - uClient.prize;

    if (W->idx() < V->idx())
        costEvaluator.deltaCost<true>(
            deltaCost,
            Route::Proposal(route->before(W->idx() - 1),
                            route->between(W->idx() + 1, V->idx()),
                            ClientSegment(data, U->client()),
                            route->after(V->idx() + 1)));
    else if (W->idx() == V->idx() + 1)
        costEvaluator.deltaCost<true>(
            deltaCost,
            Route::Proposal(route->before(V->idx()),
                            ClientSegment(data, U->client()),
                            route->after(W->idx() + 1)));
    else
        costEvaluator.deltaCost<true>(
            deltaCost,
            Route::Proposal(route->before(V->idx()),
                            ClientSegment(data, U->client()),
                            route->between(V->idx() + 1, W->idx() - 1),
                            route->after(W->idx() + 1)));

    return deltaCost;
}

bool ex_vrp::search::carriesRoutedDelivery(Route::Node *U,
                                           ProblemData const &data)
{
    return U->partner() && U->partner()->route()
           && data.isShipmentPickup(U->client());
}

ex_vrp::Cost ex_vrp::search::removeCost(Route::Node *U,
                                        ProblemData const &data,
                                        CostEvaluator const &costEvaluator)
{
    if (!U->route() || U->isStartDepot() || U->isEndDepot())
        return 0;

    if (carriesRoutedDelivery(U, data))
        return removeShipmentCost(U, data, costEvaluator);

    auto *route = U->route();
    Cost deltaCost = 0;

    if (!U->isDepot())
    {
        ProblemData::Client const &client = data.location(U->client());
        deltaCost
            = client.prize
              - Cost(route->numClients() == 1) * route->fixedVehicleCost();
    }

    costEvaluator.deltaCost<true>(deltaCost,
                                  Route::Proposal(route->before(U->idx() - 1),
                                                  route->after(U->idx() + 1)));

    return deltaCost;
}

ex_vrp::Cost ex_vrp::search::inplaceCost(Route::Node *U,
                                         Route::Node *V,
                                         ProblemData const &data,
                                         CostEvaluator const &costEvaluator)
{
    if (U->route() || !V->route())
        return 0;

    // V leaves alone, so it may not take a routed delivery's pickup away. U
    // arrives alone: a pickup may (its delivery is not routed while it is
    // not), a delivery only after its pickup on the pickup's trip.
    if (carriesRoutedDelivery(V, data) || !mayArriveAlone(U, V, data))
        return 0;

    auto const *route = V->route();
    ProblemData::Client const &uClient = data.location(U->client());
    ProblemData::Client const &vClient = data.location(V->client());

    Cost deltaCost = vClient.prize - uClient.prize;

    costEvaluator.deltaCost<true>(
        deltaCost,
        Route::Proposal(route->before(V->idx() - 1),
                        ClientSegment(data, U->client()),
                        route->after(V->idx() + 1)));

    return deltaCost;
}

bool ex_vrp::search::inplaceImproves(Route::Node *U,
                                     Route::Node *V,
                                     ProblemData const &data,
                                     CostEvaluator const &costEvaluator)
{
    if (U->route() || !V->route())
        return false;  // inplaceCost is zero here

    if (carriesRoutedDelivery(V, data) || !mayArriveAlone(U, V, data))
        return false;

    auto const *route = V->route();
    ProblemData::Client const &uClient = data.location(U->client());
    ProblemData::Client const &vClient = data.location(V->client());

    Cost deltaCost = vClient.prize - uClient.prize;

    // U takes V's place, so the proposal's travel swaps V's two edges for U's,
    // and its service V's for U's; waiting and depot service only add to its
    // duration. As for relocates, the bound does not hold with breaks or
    // reloads.
    Cost durationBound = 0;
    if (route->hasDurationBound() && !data.hasBreaks() && !route->hasReloads())
    {
        auto const &dur = data.durationMatrix(route->profile());
        auto const prev = (*route)[V->idx() - 1]->client();
        auto const next = (*route)[V->idx() + 1]->client();
        auto const travel = route->travel() - dur(prev, V->client())
                            - dur(V->client(), next) + dur(prev, U->client())
                            + dur(U->client(), next);
        auto const duration = travel + route->clientService()
                              - vClient.serviceDuration
                              + uClient.serviceDuration;
        durationBound = route->unitDurationCost() * static_cast<Cost>(duration);
    }

    // Only the sign is asked for, so the evaluation may stop as soon as the
    // delta can no longer go below zero; one that runs to the end is exact.
    auto const exact = costEvaluator.deltaCost(
        deltaCost,
        Route::Proposal(route->before(V->idx() - 1),
                        ClientSegment(data, U->client()),
                        route->after(V->idx() + 1)),
        durationBound);

    return exact && deltaCost < 0;
}
