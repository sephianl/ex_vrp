#ifndef EX_VRP_SEARCH_LOCALSEARCHOPERATOR_H
#define EX_VRP_SEARCH_LOCALSEARCHOPERATOR_H

#include "../Solution.h"  // ex_vrp::Solution
#include "CostEvaluator.h"
#include "Measure.h"
#include "ProblemData.h"
#include "Route.h"

namespace ex_vrp::search
{
/**
 * Simple data structure that tracks statistics about the number of times
 * an operator was evaluated and applied.
 *
 * Attributes
 * ----------
 * num_evaluations
 *     Number of evaluated moves.
 * num_applications
 *     Number of applied, improving moves.
 */
struct OperatorStatistics
{
    size_t numEvaluations = 0;
    size_t numApplications = 0;
};

template <typename Arg> class LocalSearchOperator
{
    // Can only be specialised into either a Node or Route operator; there
    // are no other types that are expected to work.
    static_assert(std::is_same<Arg, Route::Node>::value
                  || std::is_same<Arg, Route>::value);

protected:
    ProblemData const &data;
    mutable OperatorStatistics stats_;

public:
    /**
     * Determines the cost delta of applying this operator to the arguments.
     * If the cost delta is negative, this is an improving move.
     * <br />
     * The contract is as follows: if the cost delta is negative, that is the
     * true cost delta of this move. As such, improving moves are fully
     * evaluated. The operator, however, is free to return early if it knows
     * the move will never be good: that is, when it determines the cost delta
     * cannot become negative at all. In that case, the returned (non-negative)
     * cost delta does not constitute a full evaluation.
     */
    virtual Cost evaluate(Arg *U, Arg *V, CostEvaluator const &costEvaluator)
        = 0;

    /**
     * Applies this operator to the given arguments. For improvements, should
     * only be called if <code>evaluate()</code> returns a negative delta cost.
     */
    // TODO remove arguments - always applies to most recently evaluated pair.
    virtual void apply(Arg *U, Arg *V) const = 0;

    /**
     * Called once after loading the solution to improve. This can be used to
     * e.g. update local operator state.
     */
    virtual void init([[maybe_unused]] ex_vrp::Solution const &solution)
    {
        stats_ = {};  // reset call statistics
    };

    /**
     * Returns evaluation and application statistics collected since the last
     * solution initialisation.
     */
    OperatorStatistics const &statistics() const { return stats_; }

    /**
     * Returns whether this operator moves entire route tails (everything
     * after U and V) rather than just individual clients. Used by
     * LocalSearch to apply broader same-vehicle-group constraint checks.
     */
    virtual bool affectsEntireTail() const { return false; }

    /**
     * Returns whether applying the move last evaluated for U and V keeps every
     * routed shipment delivery after its pickup on one trip. LocalSearch asks
     * only about improving moves on problems with shipments, so that no other
     * evaluation pays for the check. Operators that cannot split a shipment
     * keep the default.
     */
    virtual bool keepsShipments([[maybe_unused]] Arg *U,
                                [[maybe_unused]] Arg *V) const
    {
        return true;
    }

    /**
     * Number of consecutive nodes this operator moves off U's route, starting
     * at U itself. Zero means U's route keeps all its nodes. LocalSearch uses
     * this to know which nodes cross to the other route, and thus which ones
     * have to clear that route's reachability predicate.
     *
     * Only meaningful when U and V sit on different routes, and ignored
     * entirely when :meth:`~affects_entire_tail` holds.
     */
    virtual size_t spanU() const { return 1; }

    /**
     * Number of consecutive nodes this operator moves off V's route, starting
     * at V itself. See :meth:`~span_u`.
     */
    virtual size_t spanV() const { return 1; }

    LocalSearchOperator(ProblemData const &data) : data(data) {};
    virtual ~LocalSearchOperator() = default;
};

/**
 * Node operator base class.
 */
using NodeOperator = LocalSearchOperator<Route::Node>;

/**
 * Route operator base class.
 */
class RouteOperator : public LocalSearchOperator<Route>
{
    using LocalSearchOperator::LocalSearchOperator;

public:
    /**
     * Called when a route has been changed. Can be used to update caches, but
     * the implementation should be fast: this is called every time something
     * changes!
     */
    virtual void update([[maybe_unused]] Route *U) {};
};

/**
 * The exact cost delta of taking the N nodes from U off its route. A node
 * operator evaluates one U against each of its neighbours V in turn, and for
 * every V on another route that U's route is the same proposal, so it is
 * priced once, exactly, while the route and the cost evaluator stay as they
 * are. Adding it to a delta and pricing V's proposal alone sums the same
 * terms as pricing the two proposals together.
 */
template <size_t N> class RemovalDelta
{
    Route const *route_ = nullptr;
    size_t numUpdates_ = 0;
    size_t idx_ = 0;
    CostEvaluator const *costEvaluator_ = nullptr;
    Cost delta_ = 0;

public:
    void clear() { route_ = nullptr; }

    Cost operator()(Route::Node const *U, CostEvaluator const &costEvaluator)
    {
        auto const *route = U->route();
        if (route != route_ || route->numUpdates() != numUpdates_
            || U->idx() != idx_ || &costEvaluator != costEvaluator_)
        {
            route_ = route;
            numUpdates_ = route->numUpdates();
            idx_ = U->idx();
            costEvaluator_ = &costEvaluator;
            delta_ = 0;
            costEvaluator.deltaCost<true>(
                delta_,
                Route::Proposal(route->before(U->idx() - 1),
                                route->after(U->idx() + N)));
        }

        return delta_;
    }
};

/**
 * Helper template function that may be specialised to determine if an operator
 * can find improving moves for the given data instance.
 */
template <typename Op> bool supports([[maybe_unused]] ProblemData const &data)
{
    return true;
}
}  // namespace ex_vrp::search

#endif  // EX_VRP_SEARCH_LOCALSEARCHOPERATOR_H
