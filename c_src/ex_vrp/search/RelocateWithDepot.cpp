#include "RelocateWithDepot.h"

#include "Route.h"
#include "Segments.h"

#include <cassert>

using ex_vrp::search::RelocateWithDepot;

void RelocateWithDepot::setFloor(Cost fixedCost,
                                 Route::Node *U,
                                 Route::Node *V,
                                 CostEvaluator const &costEvaluator)
{
    auto const *uRoute = U->route();
    auto const *vRoute = V->route();

    floor_.known = uRoute->numBreaks() == 0 && vRoute->floorsByLocation();
    if (!floor_.known)
        return;

    auto const &dist = data.distanceMatrix(vRoute->profile());
    auto const &dur = data.durationMatrix(vRoute->profile());
    auto const loc = [&](size_t idx) { return (*vRoute)[idx]->client(); };

    floor_.distances = &dist;
    floor_.durations = &dur;
    floor_.v = V->client();
    floor_.u = U->client();
    floor_.next = loc(V->idx() + 1);
    floor_.unitDistance
        = vRoute->hasDistanceCost() ? vRoute->unitDistanceCost() : 0;
    floor_.unitDuration
        = vRoute->hasDurationBound() ? vRoute->unitDurationCost() : 0;

    // The route without the edge from V on, which the legs replace.
    auto kept = vRoute->kept<false>(V->idx(), V->idx() + 1);
    auto extra = fixedCost;
    auto penalty = vRoute->penaltyCost();

    if (U != n(V) && uRoute != vRoute)
    {
        ProblemData::Client const &client = data.location(U->client());
        kept.duration
            = vRoute->hasRestRule()
                  ? vRoute->restedFloor(
                        V->idx(), V->idx() + 1, client.serviceDuration, 0)
                  : kept.duration + client.serviceDuration;
        extra += removal_(U, costEvaluator);
        if (data.hasPenaltyChannel())
            penalty += uRoute->at(U->idx()).penalty(vRoute->profile(),
                                                    vRoute->vehicleType());
    }
    else if (U != n(V))
    {
        // U leaves its place, which p(U) and n(U) then join. That shortens
        // the kept part by more than its least duration shows, so the floor
        // falls back to its travel and service.
        auto const prevU = loc(U->idx() - 1);
        auto const nextU = loc(U->idx() + 1);
        kept.distance += dist(prevU, nextU) - dist(prevU, floor_.u)
                         - dist(floor_.u, nextU);
        kept.duration = kept.travel + kept.service + dur(prevU, nextU)
                        - dur(prevU, floor_.u) - dur(floor_.u, nextU);
    }
    else if (vRoute->hasRestRule())
        kept.duration = vRoute->restedFloor(V->idx(), V->idx() + 1, 0, 0);

    floor_.base = extra
                  + costEvaluator.deltaFloor(
                      vRoute, kept.distance, kept.duration, penalty);
}

bool RelocateWithDepot::ruledOut(Cost reloadCost, Cost legsCost) const
{
    return floor_.base + reloadCost + legsCost >= std::min<Cost>(move_.cost, 0);
}

template <typename Features>
void RelocateWithDepot::evalDepotBefore(Features features,
                                        Cost fixedCost,
                                        Route::Node *U,
                                        Route::Node *V,
                                        CostEvaluator const &costEvaluator)
{
    auto const *uRoute = U->route();
    auto const *vRoute = V->route();
    auto const &vehType = data.vehicleType(vRoute->vehicleType());

    if (uRoute != vRoute)
    {
        auto const removal = removal_(U, costEvaluator);

        for (auto const depot : vehType.reloadDepots)
        {
            ProblemData::Depot const &depotData = data.location(depot);
            if (floor_.known
                && ruledOut(depotData.reloadCost, legs(depot, floor_.u)))
                continue;

            auto deltaCost = fixedCost + depotData.reloadCost + removal;
            costEvaluator.deltaCost(
                deltaCost,
                Route::propose(features,
                               vRoute->before(V->idx()),
                               ReloadDepotSegment(data, depot),
                               uRoute->at(U->idx()),
                               vRoute->after(V->idx() + 1)));

            if (deltaCost < move_.cost)
                move_ = {deltaCost, MoveType::DEPOT_U, depot};
        }
    }
    else  // within same route
    {
        auto const *route = vRoute;
        for (auto const depot : vehType.reloadDepots)
        {
            ProblemData::Depot const &depotData = data.location(depot);
            if (floor_.known
                && ruledOut(depotData.reloadCost, legs(depot, floor_.u)))
                continue;

            auto deltaCost = fixedCost + depotData.reloadCost;
            if (U->idx() < V->idx())
                costEvaluator.deltaCost(
                    deltaCost,
                    Route::propose(features,
                                   route->before(U->idx() - 1),
                                   route->between(U->idx() + 1, V->idx()),
                                   ReloadDepotSegment(data, depot),
                                   route->at(U->idx()),
                                   route->after(V->idx() + 1)));
            else
                costEvaluator.deltaCost(
                    deltaCost,
                    Route::propose(features,
                                   route->before(V->idx()),
                                   ReloadDepotSegment(data, depot),
                                   route->at(U->idx()),
                                   route->between(V->idx() + 1, U->idx() - 1),
                                   route->after(U->idx() + 1)));

            if (deltaCost < move_.cost)
                move_ = {deltaCost, MoveType::DEPOT_U, depot};
        }
    }
}

template <typename Features>
void RelocateWithDepot::evalDepotAfter(Features features,
                                       Cost fixedCost,
                                       Route::Node *U,
                                       Route::Node *V,
                                       CostEvaluator const &costEvaluator)
{
    auto const *uRoute = U->route();
    auto const *vRoute = V->route();
    auto const &vehType = data.vehicleType(vRoute->vehicleType());

    if (uRoute != vRoute)
    {
        auto const removal = removal_(U, costEvaluator);

        for (auto const depot : vehType.reloadDepots)
        {
            ProblemData::Depot const &depotData = data.location(depot);
            if (floor_.known
                && ruledOut(depotData.reloadCost, legs(floor_.u, depot)))
                continue;

            Cost deltaCost = fixedCost + depotData.reloadCost + removal;
            costEvaluator.deltaCost(
                deltaCost,
                Route::propose(features,
                               vRoute->before(V->idx()),
                               uRoute->at(U->idx()),
                               ReloadDepotSegment(data, depot),
                               vRoute->after(V->idx() + 1)));

            if (deltaCost < move_.cost)
                move_ = {deltaCost, MoveType::U_DEPOT, depot};
        }
    }
    else  // within same route
    {
        auto const *route = vRoute;
        for (auto const depot : vehType.reloadDepots)
        {
            ProblemData::Depot const &depotData = data.location(depot);
            if (floor_.known
                && ruledOut(depotData.reloadCost, legs(floor_.u, depot)))
                continue;

            Cost deltaCost = fixedCost + depotData.reloadCost;
            if (U->idx() < V->idx())
                costEvaluator.deltaCost(
                    deltaCost,
                    Route::propose(features,
                                   route->before(U->idx() - 1),
                                   route->between(U->idx() + 1, V->idx()),
                                   route->at(U->idx()),
                                   ReloadDepotSegment(data, depot),
                                   route->after(V->idx() + 1)));
            else
                costEvaluator.deltaCost(
                    deltaCost,
                    Route::propose(features,
                                   route->before(V->idx()),
                                   route->at(U->idx()),
                                   ReloadDepotSegment(data, depot),
                                   route->between(V->idx() + 1, U->idx() - 1),
                                   route->after(U->idx() + 1)));

            if (deltaCost < move_.cost)
                move_ = {deltaCost, MoveType::U_DEPOT, depot};
        }
    }
}

template <typename Features>
void RelocateWithDepot::evalInPlaceDepot(Features features,
                                         Route::Node *V,
                                         CostEvaluator const &costEvaluator)
{
    // Insert a depot between V and n(V) without moving any client.
    // Before: ... V -> U ... where U = n(V)
    // After:  ... V -> depot -> U ...
    auto const *route = V->route();
    auto const &vehType = data.vehicleType(route->vehicleType());

    for (auto const depot : vehType.reloadDepots)
    {
        ProblemData::Depot const &depotData = data.location(depot);
        if (floor_.known && ruledOut(depotData.reloadCost, legs(depot)))
            continue;

        Cost deltaCost = depotData.reloadCost;
        costEvaluator.deltaCost(deltaCost,
                                Route::propose(features,
                                               route->before(V->idx()),
                                               ReloadDepotSegment(data, depot),
                                               route->after(V->idx() + 1)));

        if (deltaCost < move_.cost)
            move_ = {deltaCost, MoveType::IN_PLACE, depot};
    }
}

ex_vrp::Cost RelocateWithDepot::evaluate(Route::Node *U,
                                         Route::Node *V,
                                         CostEvaluator const &costEvaluator)
{
    assert(!U->isDepot() && !V->isEndDepot());
    stats_.numEvaluations++;

    auto const *uRoute = U->route();
    auto const *vRoute = V->route();

    if (U == V)  // relocating U after itself is not a move
        return 0;

    if (vRoute->empty())  // if V's empty, Exchange<1, 0> suffices
        return 0;

    if (vRoute->numTrips() == vRoute->maxTrips())
        return 0;

    // Cannot evaluate this move because it requires a load segment to contain
    // a reload depot in the middle, which makes concatenation far more complex.
    if (uRoute == vRoute && U->trip() != V->trip())
        return 0;

    move_ = {};

    // Special case: U is directly after V in the same route. This is an
    // in-place depot insertion without relocating U.
    if (U == n(V))
    {
        // Insert depot between V and U: ... V U ... -> ... V depot U ...
        // We only insert a depot, no relocation happens.
        if (V->isReloadDepot() || U->isReloadDepot())
            return bestCost();

        setFloor(0, U, V, costEvaluator);
        withFeatures(data,
                     [&](auto features)
                     { evalInPlaceDepot(features, V, costEvaluator); });
        return bestCost();
    }

    Cost fixedCost = 0;
    if (uRoute != vRoute && uRoute->numClients() == 1)  // empty after move
        fixedCost -= uRoute->fixedVehicleCost();

    setFloor(fixedCost, U, V, costEvaluator);
    withFeatures(data,
                 [&](auto features)
                 { evalDepotMoves(features, fixedCost, U, V, costEvaluator); });

    return bestCost();
}

template <typename Features>
void RelocateWithDepot::evalDepotMoves(Features features,
                                       Cost fixedCost,
                                       Route::Node *U,
                                       Route::Node *V,
                                       CostEvaluator const &costEvaluator)
{
    if (!V->isReloadDepot())
        // If V is already a reload depot, there is no point inserting another
        // reload depot directly after it. If V is a start depot, however, that
        // might be OK to deal with initial vehicle load.
        evalDepotBefore(features, fixedCost, U, V, costEvaluator);

    if (!n(V)->isReloadDepot())
        // If n(V) is a reload depot, there is no point inserting another reload
        // depot directly before it. If n(V) is the end depot, however, that
        // might be OK to ensure the vehicle returns empty.
        evalDepotAfter(features, fixedCost, U, V, costEvaluator);
}

ex_vrp::Cost RelocateWithDepot::bestCost() const
{
    return move_.cost == std::numeric_limits<Cost>::max() ? 0 : move_.cost;
}

bool RelocateWithDepot::keepsShipments(Route::Node *U, Route::Node *V) const
{
    // The new depot after V must not land between a pickup and its delivery,
    // and a relocated U must not leave the other half of its shipment behind.
    return !V->route()->carriesShipmentAfter(V->idx())
           && (move_.type == MoveType::IN_PLACE
               || U->route()->isShipmentClosed(U->idx(), U->idx()));
}

void RelocateWithDepot::apply(Route::Node *U, Route::Node *V) const
{
    stats_.numApplications++;

    auto *vRoute = V->route();
    Route::Node depot = {move_.depot};

    // IN_PLACE: just insert depot between V and U (where U = n(V))
    // No relocation needed.
    if (move_.type == MoveType::IN_PLACE)
    {
        vRoute->insert(V->idx() + 1, &depot);
        return;
    }

    // For DEPOT_U and U_DEPOT, we relocate U after V with a depot.
    auto *uRoute = U->route();
    uRoute->remove(U->idx());

    // Capture index before insert, as insert may reallocate and invalidate V
    auto const insertIdx = V->idx() + 1;

    if (move_.type == MoveType::DEPOT_U)
    {
        vRoute->insert(insertIdx, U);
        vRoute->insert(insertIdx, &depot);
    }

    if (move_.type == MoveType::U_DEPOT)
    {
        vRoute->insert(insertIdx, U);
        vRoute->insert(insertIdx + 1, &depot);
    }
}

template <>
bool ex_vrp::search::supports<RelocateWithDepot>(ProblemData const &data)
{
    // We need at least one vehicle type for which reloading is enabled.
    for (auto const &vehType : data.vehicleTypes())
        if (!vehType.reloadDepots.empty() && vehType.maxReloads != 0)
            return true;

    return false;
}
