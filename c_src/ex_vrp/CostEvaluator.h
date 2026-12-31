#ifndef EX_VRP_COSTEVALUATOR_H
#define EX_VRP_COSTEVALUATOR_H

#include "Measure.h"
#include "Solution.h"

#include <cassert>
#include <concepts>
#include <limits>
#include <tuple>
#include <utility>
#include <vector>

namespace ex_vrp
{
// The following methods must be implemented for a type to be evaluatable by
// the CostEvaluator.
template <typename T>
concept CostEvaluatable = requires(T arg) {
    { arg.distanceCost() } -> std::same_as<Cost>;
    { arg.durationCost() } -> std::same_as<Cost>;
    { arg.penaltyCost() } -> std::same_as<Cost>;
    { arg.fixedVehicleCost() } -> std::same_as<Cost>;
    { arg.excessLoad() } -> std::convertible_to<std::vector<Load>>;
    { arg.excessDistance() } -> std::same_as<Distance>;
    { arg.timeWarp() } -> std::same_as<Duration>;
    { arg.empty() } -> std::same_as<bool>;
    { arg.isFeasible() } -> std::same_as<bool>;
};

// If, additionally, methods related to optional clients and prize collecting
// are implemented we can also take that aspect into account. See the
// CostEvaluator implementation for details.
template <typename T>
concept PrizeCostEvaluatable = CostEvaluatable<T> && requires(T arg) {
    { arg.uncollectedPrizes() } -> std::same_as<Cost>;
};

// Same-vehicle group violations can be penalized when the type exposes them.
template <typename T>
concept SVGCostEvaluatable = CostEvaluatable<T> && requires(T arg) {
    { arg.numSameVehicleViolations() } -> std::same_as<size_t>;
};

// Exclusive vehicle group violations, likewise, when the type exposes them.
template <typename T>
concept ExclusiveCostEvaluatable = CostEvaluatable<T> && requires(T arg) {
    { arg.numExclusiveViolations() } -> std::same_as<size_t>;
};

// The following methods must be available before a type's delta cost can be
// evaluated by the CostEvaluator.
template <typename T>
concept DeltaCostEvaluatable = requires(T arg, size_t dimension) {
    { arg.route() };
    { arg.distance() } -> std::convertible_to<std::pair<Cost, Distance>>;
    { arg.tripExcessDistance() } -> std::convertible_to<Distance>;
    { arg.duration() } -> std::convertible_to<std::pair<Cost, Duration>>;
    { arg.penalty() } -> std::same_as<Cost>;
    { arg.excessLoad(dimension) } -> std::same_as<Load>;
};

/**
 * CostEvaluator(
 *     load_penalties: list[float],
 *     tw_penalty: float,
 *     dist_penalty: float,
 * )
 *
 * Creates a CostEvaluator instance.
 *
 * This class stores various penalty terms, and can be used to determine the
 * costs of certain constraint violations.
 *
 * Parameters
 * ----------
 * load_penalties
 *    The penalty terms (one for each load dimension) for each unit of load in
 *    excess of the vehicle capacity.
 * tw_penalty
 *    The penalty for each unit of time warp.
 * dist_penalty
 *    The penalty for each unit of distance in excess of the vehicle's maximum
 *    distance constraint.
 *
 * Raises
 * ------
 * ValueError
 *     When any of the given penalty terms are negative.
 */
/**
 * The most any one penalty term costs. A violation times its weight is a
 * double; past ``INT64_MAX`` casting it back is undefined behaviour, and on
 * x86 it gives ``INT64_MIN``, so a hugely infeasible solution would score as
 * the cheapest there is. Each term saturates here instead: 2^50 still dwarfs
 * any real cost, and leaves room for 2^13 saturated terms before their int64
 * sum could overflow.
 */
inline constexpr int64_t MAX_PENALTY = int64_t{1} << 50;

/**
 * A violation's product with its weight as a cost, saturated at
 * ``MAX_PENALTY``.
 */
[[nodiscard, gnu::always_inline]] inline Cost saturatedPenalty(double product)
{
    return product < static_cast<double>(MAX_PENALTY)
               ? static_cast<Cost>(product)
               : Cost(MAX_PENALTY);
}

class CostEvaluator
{
    std::vector<double> loadPenalties_;  // per load dimension
    double twPenalty_;
    double distPenalty_;

    /**
     * Computes the cost penalty incurred from the given excess loads. This is
     * a convenient shorthand for calling ``loadPenalty`` for each dimension.
     */
    [[nodiscard]] inline Cost
    excessLoadPenalties(std::vector<Load> const &excessLoads) const;

    /**
     * The same sum over only the given dimensions. A dimension nothing loads
     * has no excess, so summing ``ProblemData::loadedDimensions()`` gives the
     * same cost as summing them all.
     */
    [[nodiscard]] inline Cost
    excessLoadPenalties(std::vector<Load> const &excessLoads,
                        std::vector<size_t> const &dimensions) const;

public:
    CostEvaluator(std::vector<double> loadPenalties,
                  double twPenalty,
                  double distPenalty);

    /**
     * Computes the total excess load penalty for the given load and vehicle
     * capacity, and dimension.
     */
    [[nodiscard]] inline Cost
    loadPenalty(Load load, Load capacity, size_t dimension) const;

    /**
     * Computes the time warp penalty for the given time warp.
     */
    [[nodiscard]] inline Cost twPenalty(Duration timeWarp) const;

    /**
     * Computes the total excess distance penalty for the given distance.
     */
    [[nodiscard]] inline Cost distPenalty(Distance distance,
                                          Distance maxDistance) const;

    /**
     * Computes the excess distance penalty for the given excess distance.
     */
    [[nodiscard]] inline Cost excessDistPenalty(Distance excessDistance) const;

    /**
     * Computes a smoothed objective (penalised cost) for a given solution.
     */
    // The docstring above is written for Python, where we only expose this
    // method for Solution.
    template <CostEvaluatable T>
    [[nodiscard]] Cost penalisedCost(T const &arg) const;

    /**
     * Hand-waving some details, each solution consists of a set of non-empty
     * routes :math:`\mathcal{R}`. Each route :math:`R \in \mathcal{R}` can be
     * represented as a sequence of edges, starting and ending at a depot. A
     * route :math:`R` has an assigned vehicle type that equips the route with
     * fixed vehicle cost :math:`f_R`, and unit distance, duration and overtime
     * costs :math:`c^\text{distance}_R`, :math:`c^\text{duration}_R`,
     * :math:`c^\text{overtime}_R`, respectively. Let
     * :math:`V_R = \{i : (i, j) \in R \}` be the set of locations visited by
     * route :math:`R`, and :math:`d_R`, :math:`t_R`, and :math:`o_R` the total
     * route distance, duration, and overtime, respectively. The objective value
     * is then given by
     *
     * .. math::
     *
     *    \sum_{R \in \mathcal{R}}
     *      \left[
     *          f_R + c^\text{distance}_R d_R
     *              + c^\text{duration}_R t_R
     *              + c^\text{overtime}_R o_R
     *      \right]
     *    + \sum_{i \in V} p_i - \sum_{R \in \mathcal{R}} \sum_{i \in V_R} p_i,
     *
     * where the first part lists each route's fixed, distance, duration and
     * overtime costs, respectively, and the second part the uncollected prizes
     * of unvisited clients.
     *
     * .. note::
     *
     *    The above cost computation only holds for feasible solutions. If the
     *    solution argument is *infeasible*, we return a very large number.
     *    If that is not what you want, consider calling :meth:`penalised_cost`
     *    instead.
     */
    // The docstring above is written for Python, where we only expose this
    // method for the Solution class.
    template <CostEvaluatable T> [[nodiscard]] Cost cost(T const &arg) const;

    /**
     * Evaluates the cost delta of the given route proposal, and writes the
     * resulting cost delta to the ``out`` parameter. The evaluation can be
     * exact, if the relevant template argument is set. Else it may shortcut
     * once it determines that the proposal does not constitute an improving
     * move. Optionally, several aspects of the evaluation may be skipped.
     *
     * The return value indicates whether the evaluation was exact or not.
     *
     * ``durationBound`` is a lower bound on the proposal's duration cost that
     * the caller worked out cheaply. The shortcuts count it before the
     * duration is folded, so a move whose distance, penalties, load and least
     * possible duration already rule it out never pays for that fold. It must
     * never exceed the duration cost the fold would return; zero is always
     * safe.
     */
    template <bool exact = false,
              bool skipLoad = false,
              typename... Args,
              template <typename...> class T>
        requires(DeltaCostEvaluatable<T<Args...>>)
    bool deltaCost(Cost &out,
                   T<Args...> const &proposal,
                   Cost durationBound = 0) const;

    /**
     * Evaluates the cost delta of the given route proposals, and writes the
     * resulting cost delta to the ``out`` parameter. The evaluation can be
     * exact, if the relevant template argument is set. Else it may shortcut
     * once it determines that the proposals do not constitute an improving
     * move. Optionally, several aspects of the evaluation may be skipped.
     *
     * The return value indicates whether the evaluation was exact or not.
     *
     * ``durationBound`` bounds both proposals' duration cost together from
     * below; see the single-route overload.
     */
    template <bool exact = false,
              bool skipLoad = false,
              typename... uArgs,
              typename... vArgs,
              template <typename...> class T>
        requires(DeltaCostEvaluatable<T<uArgs...>>
                 && DeltaCostEvaluatable<T<vArgs...>>)
    bool deltaCost(Cost &out,
                   T<uArgs...> const &uProposal,
                   T<vArgs...> const &vProposal,
                   Cost durationBound = 0) const;

    /**
     * A lower bound on what deltaCost() adds to ``out`` for a proposal on
     * ``route`` that drives ``distance``, lasts at least ``duration`` and
     * charges at least ``penalty``: the route's cost taken off, the
     * proposal's distance cost, penalty and least duration cost added, and
     * none of the excess, load, overtime or time warp terms, which only add.
     * An operator that works these out from a few lookups can rule a move out
     * without building the proposal.
     */
    template <bool skipLoad = false, typename Route>
    [[nodiscard, gnu::always_inline]] inline Cost deltaFloor(Route const *route,
                                                             Distance distance,
                                                             Duration duration,
                                                             Cost penalty) const
    {
        Cost out = penalty;
        if (!route->empty())
            subtractRouteCost<skipLoad>(out, route);

        if (route->hasDistanceCost())
            out += route->unitDistanceCost() * static_cast<Cost>(distance);

        if (route->hasDurationBound())
            out += route->unitDurationCost() * static_cast<Cost>(duration);

        return out;
    }

private:
    // Whether `out` plus the duration bound already rules the move out. When it
    // does, the bound joins `out`, so the caller still reads a delta that is
    // not improving.
    [[nodiscard]] static inline bool ruledOut(Cost &out, Cost durationBound);

    // The prune a proposal's duration() takes: whether `out` plus the given
    // lower bound on its duration cost and time warp already rules the move
    // out. Everything still to come adds to `out`, so the move cannot
    // improve. Never prunes an exact evaluation.
    template <bool exact> [[nodiscard]] auto pruneFrom(Cost const &out) const
    {
        if constexpr (exact)
            return [](Cost, Duration) { return false; };
        else
            return [&out, this](Cost cost, Duration timeWarp)
            { return out + cost + twPenalty(timeWarp) >= 0; };
    }

    // Takes a non-empty route's current cost off `out`, as delta evaluation
    // sees it. A route without excess has every penalty at zero, so its cost
    // is the sum the route keeps, one subtraction instead of six terms.
    template <bool skipLoad, typename Route>
    [[gnu::always_inline]] inline void
    subtractRouteCost(Cost &out, Route const *route) const;
};

template <bool skipLoad, typename Route>
void CostEvaluator::subtractRouteCost(Cost &out, Route const *route) const
{
    if (!route->hasDeltaExcess())
    {
        out -= route->deltaBaseCost();
        return;
    }

    out -= route->distanceCost();
    out -= route->penaltyCost();
    out -= excessDistPenalty(route->excessDistance());

    if constexpr (!skipLoad)
        out -= excessLoadPenalties(route->excessLoad(),
                                   route->loadedDimensions());

    // Use DS-only values: proposal.duration() returns DurationSegment values
    // without forbidden window awareness, so the subtracted route cost must
    // also be DS-only to keep the delta consistent.
    out -= route->durationCostDS();
    out -= twPenalty(route->timeWarpDS());
}

bool CostEvaluator::ruledOut(Cost &out, Cost durationBound)
{
    if (out + durationBound < 0)
        return false;

    out += durationBound;
    return true;
}

Cost CostEvaluator::excessLoadPenalties(
    std::vector<Load> const &excessLoads) const
{
    assert(excessLoads.size() == loadPenalties_.size());

    Cost cost = 0;
    for (size_t dim = 0; dim != loadPenalties_.size(); ++dim)
        if (excessLoads[dim] != 0)  // mostly none, and 0 * penalty is 0
            cost += saturatedPenalty(loadPenalties_[dim]
                                     * excessLoads[dim].get());

    return cost;
}

Cost CostEvaluator::excessLoadPenalties(
    std::vector<Load> const &excessLoads,
    std::vector<size_t> const &dimensions) const
{
    assert(excessLoads.size() == loadPenalties_.size());

    Cost cost = 0;
    for (auto const dim : dimensions)
        if (excessLoads[dim] != 0)  // mostly none, and 0 * penalty is 0
            cost += saturatedPenalty(loadPenalties_[dim]
                                     * excessLoads[dim].get());

    return cost;
}

Cost CostEvaluator::loadPenalty(Load load,
                                Load capacity,
                                size_t dimension) const
{
    assert(dimension < loadPenalties_.size());
    auto const excessLoad = std::max<Load>(load - capacity, 0);

    // Penalties are finite, so no excess costs exactly nothing; skipping the
    // multiplication and its conversion on the common case changes no result.
    if (excessLoad == 0)
        return 0;

    return saturatedPenalty(excessLoad.get() * loadPenalties_[dimension]);
}

Cost CostEvaluator::twPenalty([[maybe_unused]] Duration timeWarp) const
{
    if (timeWarp == 0)  // as in loadPenalty
        return 0;

    return saturatedPenalty(timeWarp.get() * twPenalty_);
}

Cost CostEvaluator::distPenalty(Distance distance, Distance maxDistance) const
{
    auto const excessDistance = std::max<Distance>(distance - maxDistance, 0);
    return excessDistPenalty(excessDistance);
}

Cost CostEvaluator::excessDistPenalty(Distance excessDistance) const
{
    if (excessDistance == 0)  // as in loadPenalty
        return 0;

    return saturatedPenalty(excessDistance.get() * distPenalty_);
}

template <CostEvaluatable T>
Cost CostEvaluator::penalisedCost(T const &arg) const
{
    if (arg.empty())
    {
        if constexpr (PrizeCostEvaluatable<T>)
            return arg.uncollectedPrizes();
        return 0;
    }

    // Standard objective plus infeasibility-related penalty terms.
    //
    // Mind the name collision: penaltyCost() is a real objective term in
    // micro-euros that survives on a feasible solution, whereas twPenalty,
    // loadPenalty and distPenalty are infeasibility penalties that vanish on
    // one. That distinction is what lets cost() - penaltyCost() be read back
    // as the plan's real monetary cost.
    auto const cost = arg.distanceCost() + arg.durationCost()
                      + arg.penaltyCost() + arg.fixedVehicleCost()
                      + arg.reloadCost() + excessLoadPenalties(arg.excessLoad())
                      + twPenalty(arg.timeWarp())
                      + distPenalty(arg.excessDistance(), 0);

    Cost total = cost;

    if constexpr (PrizeCostEvaluatable<T>)
        total += arg.uncollectedPrizes();

    // Penalize same-vehicle group violations heavily — each violation means
    // SVG members are split across routes. Use a large fixed penalty per
    // violation to give the solver a strong gradient toward SVG feasibility.
    if constexpr (SVGCostEvaluatable<T>)
        total += Cost(arg.numSameVehicleViolations() * 500'000);

    // The search never shares an exclusive group, so a violation can only
    // come in with a solution handed to it, such as a warm start. Priced as a
    // same-vehicle split, so such a solution is left as soon as it can be.
    if constexpr (ExclusiveCostEvaluatable<T>)
        total += Cost(arg.numExclusiveViolations() * 500'000);

    return total;
}

template <CostEvaluatable T> Cost CostEvaluator::cost(T const &arg) const
{
    // Penalties are zero when the solution is feasible, so we can fall back to
    // penalised cost in that case.
    return arg.isFeasible() ? penalisedCost(arg)
                            : std::numeric_limits<Cost>::max();
}

template <bool exact,
          bool skipLoad,
          typename... Args,
          template <typename...> class T>
    requires(DeltaCostEvaluatable<T<Args...>>)
bool CostEvaluator::deltaCost(Cost &out,
                              T<Args...> const &proposal,
                              Cost durationBound) const
{
    auto const *route = proposal.route();
    if (!route->empty())
        subtractRouteCost<skipLoad>(out, route);

    if (route->hasDistanceCost())
    {
        auto const [cost, excess] = proposal.distance();
        out += cost;
        out += excessDistPenalty(excess + proposal.tripExcessDistance());
    }

    // Added alongside distance rather than at the end, so that the shortcuts
    // below see it. Penalties are non-negative, so leaving it until last would
    // hold `out` below its true value and weaken every prune in proportion to
    // how large the penalties are. Needs no hasPenaltyCost() gate: an empty
    // route has zero penalty cost, and an empty proposal returns zero.
    out += proposal.penalty();

    // Unless the caller's own bound already rules the move out, the bound is
    // raised to the proposal's duration floor, which counts waiting and breaks
    // where the operators' travel-and-service bounds do not, so a move that
    // cannot improve stops before the load and duration folds.
    if constexpr (!exact && requires { proposal.durationFloorCost(); })
        if (out + durationBound < 0)
            durationBound
                = std::max(durationBound, proposal.durationFloorCost());

    if constexpr (!skipLoad)
    {
        for (auto const dim : route->loadedDimensions())
        {
            if constexpr (!exact)
                if (ruledOut(out, durationBound))
                    return false;

            out += loadPenalty(proposal.excessLoad(dim), 0, dim);
        }
    }

    // Only a bound can rule the move out here: without one, `out` was already
    // checked above, and only on loaded dimensions.
    if constexpr (!exact)
        if (durationBound > 0 && ruledOut(out, durationBound))
            return false;

    if (route->hasDurationCost())
    {
        auto const [cost, timeWarp] = proposal.duration(pruneFrom<exact>(out));
        if constexpr (requires { proposal.durationFloorCost(); })
            assert(proposal.durationFloorCost() <= cost);
        out += cost;
        out += twPenalty(timeWarp);
    }

    return true;
}

template <bool exact,
          bool skipLoad,
          typename... uArgs,
          typename... vArgs,
          template <typename...> class T>
    requires(DeltaCostEvaluatable<T<uArgs...>>
             && DeltaCostEvaluatable<T<vArgs...>>)
bool CostEvaluator::deltaCost(Cost &out,
                              T<uArgs...> const &uProposal,
                              T<vArgs...> const &vProposal,
                              Cost durationBound) const
{
    auto const *uRoute = uProposal.route();
    if (!uRoute->empty())
        subtractRouteCost<skipLoad>(out, uRoute);

    auto const *vRoute = vProposal.route();
    if (!vRoute->empty())
        subtractRouteCost<skipLoad>(out, vRoute);

    if (uRoute->hasDistanceCost())
    {
        auto const [cost, excess] = uProposal.distance();
        out += cost;
        out += excessDistPenalty(excess + uProposal.tripExcessDistance());
    }

    if (vRoute->hasDistanceCost())
    {
        auto const [cost, excess] = vProposal.distance();
        out += cost;
        out += excessDistPenalty(excess + vProposal.tripExcessDistance());
    }

    // Added before the shortcuts below rather than at the end; see the
    // single-route overload for why.
    out += uProposal.penalty() + vProposal.penalty();

    // As in the single-route overload. V's floor is kept apart, as the least
    // its duration still adds while U's is folded.
    [[maybe_unused]] Cost vFloor = 0;
    if constexpr (!exact && requires { uProposal.durationFloorCost(); })
        if (out + durationBound < 0)
        {
            vFloor = vProposal.durationFloorCost();
            durationBound = std::max(durationBound,
                                     uProposal.durationFloorCost() + vFloor);
        }

    if constexpr (!skipLoad)
    {
        for (auto const dim : uRoute->loadedDimensions())
        {
            if constexpr (!exact)
                if (ruledOut(out, durationBound))
                    return false;

            out += loadPenalty(uProposal.excessLoad(dim), 0, dim);
        }

        for (auto const dim : vRoute->loadedDimensions())
        {
            if constexpr (!exact)
                if (ruledOut(out, durationBound))
                    return false;

            out += loadPenalty(vProposal.excessLoad(dim), 0, dim);
        }
    }

    if constexpr (!exact)
        if (ruledOut(out, durationBound))
            return false;

    // The least V's duration still adds while U's is folded: its floor, and,
    // once U's own bound leaves the move open, V's duration with none of its
    // missing breaks and rests priced (what its duration() offers a prune).
    // That bound counts V's waiting and time warp, which the floor does not,
    // so U's breaks and duty need no fold when V's lateness rules the move
    // out.
    [[maybe_unused]] Cost vLeast = vFloor;
    [[maybe_unused]] bool vBounded = !vRoute->hasDurationCost();
    auto const uPrune = [&](Cost cost, Duration timeWarp)
    {
        if constexpr (exact)
            return false;
        else
        {
            auto const withU = out + cost + twPenalty(timeWarp);
            if (withU + vLeast >= 0 || vBounded)
                return withU + vLeast >= 0;

            vBounded = true;
            auto const [vCost, vTimeWarp]
                = vProposal.duration([](Cost, Duration) { return true; });
            vLeast = std::max(vLeast, vCost + twPenalty(vTimeWarp));
            return withU + vLeast >= 0;
        }
    };

    if (uRoute->hasDurationCost())
    {
        auto const [cost, timeWarp] = uProposal.duration(uPrune);
        if constexpr (requires { uProposal.durationFloorCost(); })
            assert(uProposal.durationFloorCost() <= cost);
        out += cost;
        out += twPenalty(timeWarp);
    }

    if constexpr (!exact)
        if (vLeast > 0 && ruledOut(out, vLeast))
            return false;

    if (vRoute->hasDurationCost())
    {
        auto const [cost, timeWarp] = vProposal.duration(pruneFrom<exact>(out));
        if constexpr (requires { vProposal.durationFloorCost(); })
            assert(vProposal.durationFloorCost() <= cost);
        out += cost;
        out += twPenalty(timeWarp);
    }

    return true;
}
}  // namespace ex_vrp

#endif  // EX_VRP_COSTEVALUATOR_H
