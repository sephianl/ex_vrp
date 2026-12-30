#ifndef EX_VRP_SEARCH_RELOCATEWITHDEPOT_H
#define EX_VRP_SEARCH_RELOCATEWITHDEPOT_H

#include "LocalSearchOperator.h"

namespace ex_vrp::search
{
/**
 * RelocateWithDepot(data: ProblemData)
 *
 * Tests if inserting a reload depot while relocating :math:`U` after :math:`V`
 * results in an improving move. Concretely, this operator implements the second
 * and third insertion scheme of Francois et al. [1]_.
 *
 * References
 * ----------
 * .. [1] Francois, V., Y. Arda, and Y. Crama (2019). Adaptive Large
 *        Neighborhood Search for Multitrip Vehicle Routing with Time Windows.
 *        *Transportation Science*, 53(6): 1706 - 1730.
 *        https://doi.org/10.1287/trsc.2019.0909.
 */
class RelocateWithDepot : public NodeOperator
{
    using NodeOperator::NodeOperator;

    enum class MoveType
    {
        DEPOT_U,   // V -> depot -> U (relocate U after V, depot before U)
        U_DEPOT,   // V -> U -> depot (relocate U after V, depot after U)
        IN_PLACE,  // Insert depot between V and n(V) without relocation
    };

    struct Move
    {
        Cost cost = std::numeric_limits<Cost>::max();
        MoveType type = MoveType::DEPOT_U;
        size_t depot = 0;
    };

    Move move_;

    // U taken off its route, priced once per U across its V's.
    RemovalDelta<1> removal_;

    // Evaluates moves where a reload depot is inserted before U, as
    // V -> depot -> U.
    template <typename Features>
    void evalDepotBefore(Features features,
                         Cost fixedCost,
                         Route::Node *U,
                         Route::Node *V,
                         CostEvaluator const &costEvaluator);

    // Evaluates moves where a reload depot is inserted after U, as
    // V -> U -> depot.
    template <typename Features>
    void evalDepotAfter(Features features,
                        Cost fixedCost,
                        Route::Node *U,
                        Route::Node *V,
                        CostEvaluator const &costEvaluator);

    // Evaluates in-place depot insertion between consecutive clients V and
    // n(V). This is a pure depot insertion without relocating any client.
    template <typename Features>
    void evalInPlaceDepot(Features features,
                          Route::Node *V,
                          CostEvaluator const &costEvaluator);

    // The depot-before and depot-after moves, as their checks allow.
    template <typename Features>
    void evalDepotMoves(Features features,
                        Cost fixedCost,
                        Route::Node *U,
                        Route::Node *V,
                        CostEvaluator const &costEvaluator);

    // The best evaluated move's cost, or 0 when no move was evaluated.
    Cost bestCost() const;

public:
    Cost evaluate(Route::Node *U,
                  Route::Node *V,
                  CostEvaluator const &costEvaluator) override;

    void apply(Route::Node *U, Route::Node *V) const override;

    void init(ex_vrp::Solution const &solution) override
    {
        NodeOperator::init(solution);
        removal_.clear();
    }

    bool keepsShipments(Route::Node *U, Route::Node *V) const override;

    // Only U relocates; V stays put and merely marks the insertion point.
    size_t spanV() const override { return 0; }
};

template <> bool supports<RelocateWithDepot>(ProblemData const &data);
}  // namespace ex_vrp::search

#endif  // EX_VRP_SEARCH_RELOCATEWITHDEPOT_H
