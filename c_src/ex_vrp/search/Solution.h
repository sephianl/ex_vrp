#ifndef EX_VRP_SEARCH_SOLUTION_H
#define EX_VRP_SEARCH_SOLUTION_H

#include "../Solution.h"  // ex_vrp::Solution
#include "CostEvaluator.h"
#include "ProblemData.h"
#include "Route.h"  // ex_vrp::search::Route
#include "SearchSpace.h"

#include <optional>
#include <vector>

namespace ex_vrp::search
{
/**
 * Solution(data: ProblemData)
 *
 * An alternative representation of a routing solution that is more amenable
 * to efficient modification. This is intended for use in the local search.
 *
 * This solution struct owns a vector of nodes, for the depots and clients. It
 * additionally owns a vector of (search) routes, which store non-owning
 * pointers into the nodes to model route visits. Modifying the solution via
 * search operators involves copying pointers, not whole nodes. That is very
 * efficient in practice.
 *
 * The solution does not protect its internal state---it is just a simple
 * wrapper around nodes and routes. Ensuring the solution remains valid is
 * up to the interacting code.
 */
class Solution
{
    ProblemData const &data_;

    // Index of the first route of each vehicle type in routes.
    std::vector<size_t> typeOffset_;

    // Per location, the insertShipment() call that last marked it as a
    // neighbour of the delivery it inserts: a stamp, so that each call marks
    // the delivery's few neighbours without clearing the rest.
    std::vector<size_t> deliveryNeighbourMark_;
    size_t deliveryNeighbourStamp_ = 0;

    // Per route, the solution route unload() last built for it. A search
    // changes only a few routes, and building a solution route computes its
    // statistics and schedule, so unload() copies the one it built before
    // when the route still has the same trips.
    mutable std::vector<std::optional<ex_vrp::Route>> unloaded_;

    // Route of a routed client that shares a same-vehicle group with client,
    // if any: the route client must then join.
    Route *sameVehicleRoute(size_t client);

    // insert() for a shipment delivery. Its pickup is either routed, and the
    // delivery goes after it on its trip, or it is inserted together with the
    // pickup at the best pair of positions.
    bool insertDelivery(Route::Node *delivery,
                        SearchSpace const &searchSpace,
                        CostEvaluator const &costEvaluator,
                        bool required);

    bool insertShipment(Route::Node *pickup,
                        SearchSpace const &searchSpace,
                        CostEvaluator const &costEvaluator,
                        bool required);

public:
    std::vector<Route::Node> nodes;  // size numLocations()
    std::vector<Route> routes;       // size numVehicles(), ordered by type

    Solution(ProblemData const &data);

    // Whether client may join route: reachable on its profile, and on the
    // route its same-vehicle group requires, if any.
    bool mayJoinStrictly(size_t client, Route const *route);

    // Whether some non-empty route other than except uses a vehicle type in
    // the given exclusive group.
    bool isHeld(size_t group, Route const *except = nullptr) const;

    // Whether route may hold clients without sharing an exclusive group: it
    // already does, or every group of its vehicle type is free once freed,
    // if given, has given up its clients.
    [[nodiscard, gnu::always_inline]] inline bool
    mayOpen(Route const *route, Route const *freed = nullptr) const
    {
        return !data_.hasExclusiveGroups() || !route->empty()
               || mayOpenExclusive(route, freed);
    }

    bool mayOpenExclusive(Route const *route, Route const *freed) const;

    // Collects into out the distinct non-empty routes, other than except,
    // that share an exclusive group with vehType: those that keep a route of
    // that type from opening.
    void
    holders(size_t vehType, Route const *except, std::vector<Route *> &out);

    // The first empty route of the given vehicle type, or nullptr if every
    // route of that type is in use.
    Route *emptyRoute(size_t vehType);

    // Converts the given solution into our node-based representation.
    void load(ex_vrp::Solution const &solution);

    // Converts from our representation to a proper solution.
    ex_vrp::Solution unload() const;

    // Inserts the given node into the solution - either in its neighbourhood,
    // or in an empty route, if improving or required. Returns true if the node
    // was successfully inserted, false otherwise. Updating the search space and
    // inserted route is left to the calling code. A shipment delivery whose
    // pickup is not routed brings the pickup along; mark both promising.
    bool insert(Route::Node *node,
                SearchSpace const &searchSpace,
                CostEvaluator const &costEvaluator,
                bool required);
};
}  // namespace ex_vrp::search

#endif  // EX_VRP_SEARCH_SOLUTION_H
