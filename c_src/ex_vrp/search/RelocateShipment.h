#ifndef EX_VRP_SEARCH_RELOCATESHIPMENT_H
#define EX_VRP_SEARCH_RELOCATESHIPMENT_H

#include "LocalSearchOperator.h"
#include "SearchSpace.h"

#include <vector>

namespace ex_vrp::search
{
/**
 * RelocateShipment(data: ProblemData, neighbours: Neighbours)
 *
 * Given a pickup :math:`U` whose delivery is on the same route, and a node
 * :math:`V` on another route, tests moving the pickup to directly after
 * :math:`V` and its delivery to directly after the pickup, or after a later
 * node of :math:`V`'s trip that neighbours the delivery. Applies the best of
 * those.
 *
 * Exchange moves a shipment between routes only when both halves sit within
 * one moved segment; this operator moves them wherever they are. Within a
 * route, Exchange moves either half on its own.
 */
class RelocateShipment : public NodeOperator
{
    // The local search's granular neighbourhood, which it may replace.
    SearchSpace::Neighbours const &neighbours_;

    // Node in V's route to insert the delivery after, of the move last
    // evaluated.
    Route::Node *deliveryAfter_ = nullptr;

    // The delivery's neighbours, marked with the stamp of the evaluation
    // that marked them, so each position asks one lookup, not a search.
    std::vector<size_t> deliveryNeighbourMark_;
    size_t deliveryNeighbourStamp_ = 0;

    // Marks the delivery's neighbours for deliveryMayFollow().
    void markDeliveryNeighbours(size_t delivery);

    // Whether the delivery may go directly after W, when the pickup goes
    // directly after V.
    bool deliveryMayFollow(Route::Node const *V, Route::Node const *W) const;

    // Exact cost delta of taking the pickup U and its delivery off U's
    // route, fixed cost included.
    Cost removalCost(Route::Node const *U,
                     Route::Node const *delivery,
                     CostEvaluator const &costEvaluator) const;

    // Whether the move would improve with the pickup alone directly after V,
    // V's load left unchanged. Inserting the delivery as well adds distance,
    // duration and load, so on a metric instance a move that fails this test
    // cannot improve either, and its delivery positions go unpriced.
    bool pickupAloneImproves(Route::Node const *U,
                             Route::Node const *V,
                             Cost removed,
                             CostEvaluator const &costEvaluator) const;

    // Cost delta of the move with the pickup directly after V and the
    // delivery directly after W, added to ``removed``: exact when the sum is
    // below zero, and otherwise only known not to be.
    Cost insertionCost(Route::Node const *U,
                       Route::Node const *V,
                       Route::Node const *W,
                       Cost removed,
                       CostEvaluator const &costEvaluator) const;

public:
    RelocateShipment(ProblemData const &data,
                     SearchSpace::Neighbours const &neighbours)
        : NodeOperator(data),
          neighbours_(neighbours),
          deliveryNeighbourMark_(data.numLocations(), 0)
    {
    }

    Cost evaluate(Route::Node *U,
                  Route::Node *V,
                  CostEvaluator const &costEvaluator) override;

    void apply(Route::Node *U, Route::Node *V) const override;

    // V stays where it is; evaluate() checks both halves may join V's route.
    size_t spanV() const override { return 0; }
};

template <> bool supports<RelocateShipment>(ProblemData const &data);
}  // namespace ex_vrp::search

#endif  // EX_VRP_SEARCH_RELOCATESHIPMENT_H
