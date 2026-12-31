#include "RelocateShipment.h"

#include "Route.h"
#include "Segments.h"
#include "primitives.h"

#include <algorithm>
#include <cassert>
#include <limits>

using ex_vrp::search::RelocateShipment;

namespace
{
using ex_vrp::search::Route;

// Whether the profile of route allows both halves of the shipment.
bool allowsBoth(ex_vrp::ProblemData const &data,
                Route const *route,
                Route::Node const *pickup)
{
    if (!data.hasForbiddenLocations())
        return true;

    auto const profile = data.vehicleType(route->vehicleType()).profile;
    return data.isAllowed(profile, pickup->client())
           && data.isAllowed(profile, pickup->partner()->client());
}
}  // namespace

ex_vrp::Cost RelocateShipment::evaluate(Route::Node *U,
                                        Route::Node *V,
                                        CostEvaluator const &costEvaluator)
{
    stats_.numEvaluations++;

    auto *uRoute = U->route();
    auto *vRoute = V->route();

    if (uRoute == vRoute || V->isEndDepot() || !carriesRoutedDelivery(U, data)
        || !allowsBoth(data, vRoute, U))
        return 0;

    auto *delivery = U->partner();
    assert(delivery->route() == uRoute && U->idx() < delivery->idx());

    auto const removed = removalCost(U, delivery, costEvaluator)
                         + Cost(vRoute->empty()) * vRoute->fixedVehicleCost();

    if (!pickupAloneImproves(U, V, removed, costEvaluator))
        return 0;

    markDeliveryNeighbours(delivery->client());

    // Only an improving move is applied, so each position is measured from
    // the best so far, or from zero before one improves, and one that cannot
    // go below that is ruled out on a floor or left part-priced.
    auto bestCost = std::numeric_limits<Cost>::max();
    for (auto *W = V;; W = n(W))
    {
        auto const bound = std::min<Cost>(bestCost, 0);
        if (deliveryMayFollow(V, W)
            && !shipmentInsertionRuledOut(vRoute,
                                          V->idx(),
                                          W->idx(),
                                          U->client(),
                                          delivery->client(),
                                          data,
                                          costEvaluator,
                                          removed - bound))
        {
            auto const deltaCost
                = insertionCost(U, V, W, removed - bound, costEvaluator);

            if (deltaCost < 0)
            {
                bestCost = deltaCost + bound;
                deliveryAfter_ = W;
            }
        }

        if (n(W)->isDepot())
            return bestCost;
    }
}

void RelocateShipment::markDeliveryNeighbours(size_t delivery)
{
    ++deliveryNeighbourStamp_;
    for (auto const neighbour : neighbours_[delivery])
        deliveryNeighbourMark_[neighbour] = deliveryNeighbourStamp_;
}

ex_vrp::Cost
RelocateShipment::removalCost(Route::Node const *U,
                              Route::Node const *delivery,
                              CostEvaluator const &costEvaluator) const
{
    auto const *uRoute = U->route();
    Cost deltaCost
        = -Cost(uRoute->numClients() == 2) * uRoute->fixedVehicleCost();

    if (U->idx() + 1 == delivery->idx())
        costEvaluator.deltaCost<true>(
            deltaCost,
            Route::Proposal(uRoute->before(U->idx() - 1),
                            uRoute->after(delivery->idx() + 1)));
    else
        costEvaluator.deltaCost<true>(
            deltaCost,
            Route::Proposal(uRoute->before(U->idx() - 1),
                            uRoute->between(U->idx() + 1, delivery->idx() - 1),
                            uRoute->after(delivery->idx() + 1)));

    return deltaCost;
}

bool RelocateShipment::pickupAloneImproves(
    Route::Node const *U,
    Route::Node const *V,
    Cost removed,
    CostEvaluator const &costEvaluator) const
{
    auto const *vRoute = V->route();
    Cost deltaCost = removed;
    costEvaluator.deltaCost<false, true>(
        deltaCost,
        Route::Proposal(vRoute->before(V->idx()),
                        ClientSegment(data, U->client()),
                        vRoute->after(V->idx() + 1)));

    return deltaCost < 0;
}

ex_vrp::Cost
RelocateShipment::insertionCost(Route::Node const *U,
                                Route::Node const *V,
                                Route::Node const *W,
                                Cost removed,
                                CostEvaluator const &costEvaluator) const
{
    auto const *vRoute = V->route();
    auto const delivery = U->partner()->client();
    Cost deltaCost = removed;

    if (W == V)
        costEvaluator.deltaCost(
            deltaCost,
            Route::Proposal(vRoute->before(V->idx()),
                            ClientSegment(data, U->client()),
                            ClientSegment(data, delivery),
                            vRoute->after(V->idx() + 1)));
    else
        costEvaluator.deltaCost(
            deltaCost,
            Route::Proposal(vRoute->before(V->idx()),
                            ClientSegment(data, U->client()),
                            vRoute->between(V->idx() + 1, W->idx()),
                            ClientSegment(data, delivery),
                            vRoute->after(W->idx() + 1)));

    return deltaCost;
}

bool RelocateShipment::deliveryMayFollow(Route::Node const *V,
                                         Route::Node const *W) const
{
    return W == V
           || deliveryNeighbourMark_[W->client()] == deliveryNeighbourStamp_;
}

void RelocateShipment::apply(Route::Node *U, Route::Node *V) const
{
    stats_.numApplications++;

    auto *delivery = U->partner();
    auto *uRoute = U->route();
    auto *vRoute = V->route();
    assert(deliveryAfter_ && deliveryAfter_->route() == vRoute);

    uRoute->remove(delivery->idx());
    uRoute->remove(U->idx());

    vRoute->insert(deliveryAfter_->idx() + 1, delivery);
    vRoute->insert(V->idx() + 1, U);
}

template <>
bool ex_vrp::search::supports<RelocateShipment>(ProblemData const &data)
{
    return data.hasShipments() && data.numVehicles() > 1;
}
