#include "primitives.h"

#include "Segments.h"

#include <algorithm>
#include <cassert>
#include <limits>

namespace
{
// A cost no real delta reaches, yet far enough from the largest cost that a
// delta measured from it cannot overflow.
ex_vrp::Cost const UNREACHED_COST{std::numeric_limits<int64_t>::max() / 4};

// What insertFloor() settled about placing a client.
enum class InsertFloor
{
    RuledOut,  // the delta provably does not go below zero
    Priced,    // `priced` holds `out` plus the delta, as the proposal prices it
    Open,      // neither: only the proposal's own evaluation can tell
};

// The least duration cost a proposal pays that places `client` between the
// nodes at indices `last` and `next` of a route that does not
// mergesDuration(), `ds` being the duration segment of the nodes it keeps
// around `client`. Pauses only lengthen the route, so under a rest rule it
// lasts at least Route::restedFloor(), and under a break rule without one
// Route::pausedFloor(), either of which can top that segment's duration.
ex_vrp::Cost pausedDurationFloor(ex_vrp::search::Route const *route,
                                 size_t last,
                                 size_t next,
                                 size_t client,
                                 ex_vrp::ProblemData const &data,
                                 ex_vrp::DurationSegment const &ds)
{
    if (!route->hasDurationBound())
        return 0;

    auto duration = ds.duration();
    if (route->hasRestRule() || route->hasBreakRule())
    {
        auto const kept = route->kept(last, next);
        auto const &dur = data.durationMatrix(route->profile());
        ex_vrp::ProblemData::Client const &clientData = data.location(client);
        auto const travel
            = dur(kept.headEnd, client) + dur(client, kept.tailStart);
        auto const service = clientData.serviceDuration;
        duration = std::max(
            duration,
            route->hasRestRule()
                ? route->restedFloor(last, next, travel + service, travel)
                : route->pausedFloor(kept.travel + travel,
                                     kept.service + service));
    }

    return route->unitDurationCost() * static_cast<ex_vrp::Cost>(duration);
}

// Adds to a copy of `out` the delta of placing `client` between the nodes at
// indices `last` and `next`, any between them leaving, in steps, cheapest
// first, stopping once the sum rules the move out: the route's distance with
// the edges between the two nodes replaced by those through `client` and the
// penalty of the segments kept and `client`, then the excess load of the
// merged load segments, then the duration cost and time warp of the merged
// duration segments. Every step adds a non-negative term to what the route's
// whole cost was taken off, so each sum is a lower bound. Only for a route
// floorsInsertions() admits. On one that mergesDuration(), merging the
// route's own segments around `client` is all the proposal's folds do, so
// once every step has run the only term left out is the excess distance, and
// on a route that does not capsDistance() the sum is the delta itself. On a
// route under a rest or break rule the duration step counts the pauses the
// proposal must take (pausedDurationFloor()), and the floor only ever rules a
// move out. Breaks between `next` and the tail kept() starts at count as
// dropped, which only lowers each step. Compiled apart for routes that hold
// breaks, so the far more common ones skip Route::kept()'s break lookups.
template <bool WithBreaks>
InsertFloor insertFloor(ex_vrp::search::Route const *route,
                        size_t last,
                        size_t next,
                        size_t client,
                        ex_vrp::ProblemData const &data,
                        ex_vrp::CostEvaluator const &costEvaluator,
                        ex_vrp::Cost out,
                        ex_vrp::Cost &priced)
{
    using ex_vrp::DurationSegment;
    using ex_vrp::LoadSegment;

    auto const profile = route->profile();
    auto const vehicleType = route->vehicleType();
    auto const kept = route->kept<WithBreaks>(last, next);
    auto const from = kept.headEnd;
    auto const to = kept.tailStart;

    auto const &dist = data.distanceMatrix(profile);
    auto const distance = kept.distance + dist(from, client) + dist(client, to);

    auto const before = route->before(last);
    auto const after = route->after(kept.tailIdx);

    ex_vrp::Cost penalty = 0;
    if (data.hasPenaltyChannel())
        penalty = before.penalty(profile, vehicleType)
                  + after.penalty(profile, vehicleType)
                  + data.penalty(profile, client)
                  + data.lockPenalty(vehicleType, client);

    out += costEvaluator.deltaFloor(route, distance, 0, penalty);
    if (out >= 0)
        return InsertFloor::RuledOut;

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
        return InsertFloor::RuledOut;

    if (route->hasDurationCost())
    {
        auto const &dur = data.durationMatrix(profile);
        ex_vrp::ProblemData::Client const &clientData = data.location(client);
        auto const ds = DurationSegment::merge(
            dur(from, client),
            before.duration<false>(profile, vehicleType),
            DurationSegment::merge(
                dur(client, to),
                DurationSegment(clientData),
                after.template duration<false>(profile, vehicleType)));

        if (route->mergesDuration())
        {
            auto const [cost, timeWarp] = route->priceDuration(ds, 0, 0);
            out += cost + costEvaluator.twPenalty(timeWarp);
        }
        else
            out += pausedDurationFloor(route, last, next, client, data, ds)
                   + costEvaluator.twPenalty(ds.timeWarp(route->maxDuration()));

        if (out >= 0)
            return InsertFloor::RuledOut;
    }

    if (!route->mergesDuration() || route->capsDistance())
        return InsertFloor::Open;

    priced = out;
    return InsertFloor::Priced;
}

[[gnu::always_inline]] inline InsertFloor
insertFloor(ex_vrp::search::Route const *route,
            size_t last,
            size_t next,
            size_t client,
            ex_vrp::ProblemData const &data,
            ex_vrp::CostEvaluator const &costEvaluator,
            ex_vrp::Cost out,
            ex_vrp::Cost &priced)
{
    return route->numBreaks() == 0 ? insertFloor<false>(route,
                                                        last,
                                                        next,
                                                        client,
                                                        data,
                                                        costEvaluator,
                                                        out,
                                                        priced)
                                   : insertFloor<true>(route,
                                                       last,
                                                       next,
                                                       client,
                                                       data,
                                                       costEvaluator,
                                                       out,
                                                       priced);
}

// Whether insertFloor() may run on the route: one floorsProposals() admits
// without reloads, so merging the route's own segments around the client is
// all the proposal's folds do before they price, and pause it. A route that
// merges but carries excess the move might shed leaves the floor too low to
// rule much out, so it is floored too only when the floor prices the whole
// move and replaces the proposal's evaluation.
bool floorsInsertions(ex_vrp::search::Route const *route)
{
    return !route->hasReloads()
           && (route->floorsProposals()
               || (route->mergesDuration() && !route->capsDistance()));
}
}  // namespace

ex_vrp::Cost ex_vrp::search::insertCost(Route::Node *U,
                                        Route::Node *V,
                                        ProblemData const &data,
                                        CostEvaluator const &costEvaluator)
{
    // Below a bound no real delta reaches, the bounded check prices the move
    // exactly, through the floor where that prices it. Only a delta past the
    // bound needs the exact evaluation below.
    if (Cost cost;
        insertCostBelow(U, V, data, costEvaluator, UNREACHED_COST, cost))
        return cost;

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

    if (floorsInsertions(route))
    {
        Cost priced = 0;
        switch (insertFloor(route,
                            V->idx(),
                            V->idx() + 1,
                            U->client(),
                            data,
                            costEvaluator,
                            deltaCost,
                            priced))
        {
        case InsertFloor::RuledOut:
            return false;
        case InsertFloor::Priced:
            cost = priced + bound;
            return true;
        case InsertFloor::Open:
            break;
        }
    }

    // The proposal's duration is at least the route's travel with V's
    // outgoing edge replaced by the two through U, plus the route's client
    // service and U's own: waiting and depot service only add to it. As for
    // relocates, the bound does not hold with breaks or reloads.
    Cost durationBound = 0;
    if (route->hasDurationBound() && !data.hasBreaks() && !route->hasReloads())
    {
        auto const &dur = data.durationMatrix(route->profile());
        auto const from = V->client();
        auto const to = route->visit(V->idx() + 1);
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

bool ex_vrp::search::shipmentInsertionRuledOut(
    Route const *route,
    size_t pickupAfter,
    size_t deliveryAfter,
    size_t pickup,
    size_t delivery,
    ProblemData const &data,
    CostEvaluator const &costEvaluator,
    Cost out)
{
    // The same routes as insertFloor(): there kept() is the route's distance
    // without an edge, and the route's penalty what its segments sum to. The
    // floor reads the route's nodes as locations, so not on one with breaks.
    if (!floorsInsertions(route) || route->numBreaks() != 0)
        return false;

    auto const profile = route->profile();
    auto const vehicleType = route->vehicleType();
    auto const &dist = data.distanceMatrix(profile);
    auto const from = route->visit(pickupAfter);
    auto const to = route->visit(deliveryAfter + 1);

    auto distance = route->kept<false>(pickupAfter, pickupAfter + 1).distance
                    + dist(from, pickup);
    if (pickupAfter == deliveryAfter)
        distance += dist(pickup, delivery) + dist(delivery, to);
    else
    {
        auto const next = route->visit(pickupAfter + 1);
        auto const deliveryFrom = route->visit(deliveryAfter);
        distance += dist(pickup, next) - dist(deliveryFrom, to)
                    + dist(deliveryFrom, delivery) + dist(delivery, to);
    }

    auto penalty = route->penaltyCost();
    if (data.hasPenaltyChannel())
        penalty += data.penalty(profile, pickup)
                   + data.lockPenalty(vehicleType, pickup)
                   + data.penalty(profile, delivery)
                   + data.lockPenalty(vehicleType, delivery);

    out += costEvaluator.deltaFloor(route, distance, 0, penalty);
    return out >= 0;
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

    if constexpr (!exact)
        if (ex_vrp::search::shipmentInsertionRuledOut(route,
                                                      V->idx(),
                                                      W->idx(),
                                                      pickup->client(),
                                                      delivery->client(),
                                                      data,
                                                      costEvaluator,
                                                      deltaCost))
            return false;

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

    if (floorsInsertions(route))
    {
        Cost priced = 0;
        switch (insertFloor(route,
                            V->idx() - 1,
                            V->idx() + 1,
                            U->client(),
                            data,
                            costEvaluator,
                            deltaCost,
                            priced))
        {
        case InsertFloor::RuledOut:
            return false;
        case InsertFloor::Priced:
            return true;
        case InsertFloor::Open:
            break;
        }
    }

    // U takes V's place, so the proposal's travel swaps V's two edges for U's,
    // and its service V's for U's; waiting and depot service only add to its
    // duration. As for relocates, the bound does not hold with breaks or
    // reloads.
    Cost durationBound = 0;
    if (route->hasDurationBound() && !data.hasBreaks() && !route->hasReloads())
    {
        auto const &dur = data.durationMatrix(route->profile());
        auto const prev = route->visit(V->idx() - 1);
        auto const next = route->visit(V->idx() + 1);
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
