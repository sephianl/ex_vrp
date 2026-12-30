#include "PerturbationManager.h"
#include "primitives.h"

#include <algorithm>
#include <cassert>
#include <stdexcept>
#include <vector>

using ex_vrp::search::PerturbationManager;
using ex_vrp::search::PerturbationParams;

namespace
{
enum class PerturbType
{
    REMOVE,
    INSERT
};
}  // namespace

PerturbationParams::PerturbationParams(size_t minPerturbations,
                                       size_t maxPerturbations)
    : minPerturbations(minPerturbations), maxPerturbations(maxPerturbations)
{
    if (minPerturbations > maxPerturbations)
        throw std::invalid_argument(
            "min_perturbations must be <= max_perturbations.");
}

PerturbationManager::PerturbationManager(PerturbationParams params)
    : params_(params), numPerturbations_(params_.minPerturbations)
{
}

size_t PerturbationManager::numPerturbations() const
{
    return numPerturbations_;
}

void PerturbationManager::shuffle(RandomNumberGenerator &rng)
{
    auto const range = params_.maxPerturbations - params_.minPerturbations;
    numPerturbations_ = params_.minPerturbations + rng.randint(range + 1);
}

void PerturbationManager::perturb(Solution &solution,
                                  SearchSpace &searchSpace,
                                  CostEvaluator const &costEvaluator) const
{
    size_t movesLeft = numPerturbations_;

    if (!movesLeft)  // nothing to do
        return;

    // Clear the set of promising nodes. Perturbation determines the initial
    // set of promising nodes for further (local search) improvement.
    searchSpace.unmarkAllPromising();

    // Nothing reads a route between removals, so a route is updated once,
    // before the next insertion evaluates it or when perturbation ends.
    std::vector<Route *> removedFrom;
    auto const updateRemovedFrom = [&]()
    {
        for (auto *route : removedFrom)
            route->update();

        removedFrom.clear();
    };

    DynamicBitset perturbed = {solution.nodes.size()};
    auto const perturb = [&](auto *node, PerturbType action)
    {
        // This node has already been touched by a previous perturbation, so
        // we skip it here.
        if (perturbed[node->client()])
            return;

        // Remove if node is in a route and we are currently removing.
        auto *route = node->route();
        if (route && action == PerturbType::REMOVE)
        {
            searchSpace.markPromising(node);
            route->removeWithDependents(node->idx());
            if (std::find(removedFrom.begin(), removedFrom.end(), route)
                == removedFrom.end())
                removedFrom.push_back(route);
        }
        // Insert if node is not in a route and we are currently inserting.
        else if (!route && action == PerturbType::INSERT)
        {
            updateRemovedFrom();
            if (solution.insert(node, searchSpace, costEvaluator, true))
            {
                node->route()->update();
                searchSpace.markPromising(node);
            }
        }
        else  // no-op
            return;

        perturbed[node->client()] = true;
        movesLeft--;
    };

    // We do numPerturbations if we can. We perturb the local neighbourhood of
    // randomly selected clients U: if U is in the solution, we remove it and
    // its neighbours, while if it is not, we try to insert instead. Each
    // removal or insertion counts as one perturbation.
    auto const perturbNeighbourhoods = [&]()
    {
        for (auto const uClient : searchSpace.clientOrder())
        {
            auto *U = &solution.nodes[uClient];
            auto action
                = U->route() ? PerturbType::REMOVE : PerturbType::INSERT;
            perturb(U, action);

            if (!movesLeft)
                return;

            for (auto const vClient : searchSpace.neighboursOf(U->client()))
            {
                auto *V = &solution.nodes[vClient];
                perturb(V, action);

                if (!movesLeft)
                    return;
            }
        }
    };

    perturbNeighbourhoods();
    updateRemovedFrom();
}
