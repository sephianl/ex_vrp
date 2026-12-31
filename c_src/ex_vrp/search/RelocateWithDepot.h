#ifndef EX_VRP_SEARCH_RELOCATEWITHDEPOT_H
#define EX_VRP_SEARCH_RELOCATEWITHDEPOT_H

#include "LocalSearchOperator.h"

#include <type_traits>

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

    // CostEvaluator::deltaFloor() of the pair's moves, less the reload cost
    // and the legs around the depot, which differ by depot and move type: a
    // move whose floor reaches the best so far is never folded. Worked out
    // once per pair, and only when neither route holds breaks, whose nodes
    // are then all their own locations.
    struct DepotFloor
    {
        bool known = false;
        Cost base = 0;
        Cost unitDistance = 0;  // Zero when distance is not priced
        Cost unitDuration = 0;  // Zero when duration is not bounded
        size_t v = 0;           // The location the depot or U follows
        size_t u = 0;           // U's location
        size_t next = 0;        // The location after them
        MatrixView<Distance> const *distances = nullptr;  // V's profile
        MatrixView<Duration> const *durations = nullptr;  // V's profile
    };

    // The cost floor_ prices driving through `stops`, in order, from
    // floor_.v and on to floor_.next.
    template <typename... Stops> Cost legs(Stops... stops) const
    {
        auto const along = [&](auto const &matrix)
        {
            auto from = floor_.v;
            std::remove_cvref_t<decltype(matrix(from, from))> total = 0;
            ((total += matrix(from, stops), from = stops), ...);
            return total + matrix(from, floor_.next);
        };

        auto cost
            = floor_.unitDistance * static_cast<Cost>(along(*floor_.distances));
        if (floor_.unitDuration != 0)
            cost += floor_.unitDuration
                    * static_cast<Cost>(along(*floor_.durations));

        return cost;
    }

    DepotFloor floor_;

    // Sets floor_ for moving U after V, or for a depot alone after V when U
    // is already there.
    void setFloor(Cost fixedCost,
                  Route::Node *U,
                  Route::Node *V,
                  CostEvaluator const &costEvaluator);

    // Whether floor_ rules out a move whose legs() cost `legsCost`.
    bool ruledOut(Cost reloadCost, Cost legsCost) const;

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
