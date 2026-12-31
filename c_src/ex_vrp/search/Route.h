#ifndef EX_VRP_SEARCH_ROUTE_H
#define EX_VRP_SEARCH_ROUTE_H

#include "../Route.h"  // ex_vrp::Route
#include "DriveClock.h"
#include "DurationSegment.h"
#include "LoadSegment.h"
#include "PauseWalk.h"
#include "ProblemData.h"

#include <algorithm>
#include <array>
#include <cassert>
#include <concepts>
#include <cstdint>
#include <iosfwd>
#include <utility>

namespace ex_vrp::search
{
/**
 * A segment's travel distance, split at the trip boundaries inside it.
 *
 * ``head`` runs from the segment's start to its first internal reload depot,
 * ``tail`` from its last internal reload depot to the segment's end, and
 * ``excess`` is the already-clipped excess of every trip lying wholly inside
 * the segment. A segment with no internal boundary has ``split == false``,
 * carries its entire distance in ``head``, and leaves ``tail`` and ``excess``
 * at zero.
 *
 * Head and tail stay unclipped on purpose. Both are partial trips that keep
 * growing as segments are concatenated, so only the fold in
 * ``Proposal::tripExcessDistance`` knows when either one finally closes.
 * ``distance()`` cannot answer this: it is a plain prefix-sum subtraction that
 * discards trip identity, which is exactly what makes it cheap.
 */
struct TripDistance
{
    Distance head = 0;
    Distance excess = 0;
    Distance tail = 0;
    bool split = false;
};

// This defines the minimal interface required for a segment of visits.
// Break clients have no location. A segment holding only breaks reports
// hasLocation() == false, and its first() and last() must not be used in edge
// lookups; any other segment's first() and last() are its first and last
// non-break locations. clocks() is only called under a break rule; its work
// clock is the drive clock plus each real node's service.
template <typename T>
concept Segment = requires(T arg,
                           size_t profile,
                           size_t vehicleType,
                           size_t dimension,
                           BreakLimits limits) {
    { arg.route() };
    { arg.hasLocation() } -> std::same_as<bool>;
    { arg.first() } -> std::same_as<size_t>;
    { arg.last() } -> std::same_as<size_t>;
    { arg.size() } -> std::same_as<size_t>;
    { arg.numBreaks() } -> std::same_as<size_t>;
    { arg.startsAtReloadDepot() } -> std::same_as<bool>;
    { arg.endsAtReloadDepot() } -> std::same_as<bool>;
    { arg.distance(profile) } -> std::convertible_to<Distance>;
    { arg.tripDistance(profile) } -> std::convertible_to<TripDistance>;
    { arg.penalty(profile, vehicleType) } -> std::convertible_to<Cost>;
    {
        arg.duration(profile, vehicleType)
    } -> std::convertible_to<DurationSegment>;
    { arg.clocks(profile, limits) } -> std::convertible_to<BreakClocks>;
    { arg.load(dimension) } -> std::convertible_to<LoadSegment>;
};

// What a Route::BasicProposal knows of the model at compile time. An operator
// that evaluates many moves picks one once per evaluation, from
// ProblemData::isBreakFree(), so that each copy of its folds holds only the
// code its models run, and inlines all of it.
namespace features
{
// Any model, decided at run time; the break folds stay out of line so that
// they cost break-free models nothing. For callers outside the hot path.
struct Any
{
    static constexpr bool breakFree = false;
    static constexpr bool inlineBreaks = false;
};

// A model without breaks and without break or rest rules.
struct BreakFree
{
    static constexpr bool breakFree = true;
    static constexpr bool inlineBreaks = false;
};

// A model with breaks or break or rest rules: its folds inline the break
// lookups, which nearly every proposal on such a model runs.
struct Pauses
{
    static constexpr bool breakFree = false;
    static constexpr bool inlineBreaks = true;
};
}  // namespace features

// Calls `fn` with the features for `data`: pattern matching on the model,
// once, so that everything `fn` instantiates knows them at compile time.
template <typename Fn>
[[gnu::always_inline]] inline decltype(auto)
withFeatures(ProblemData const &data, Fn &&fn)
{
    if (data.isBreakFree())
        return fn(features::BreakFree{});

    return fn(features::Pauses{});
}

// Continues `clocks`, which start where the route does, over the edge into a
// located segment. A segment that can hold reset legs walks them from the
// stretches it continues; any other is one stretch, which merges exactly.
template <Segment T>
BreakClocks extendClocks(T const &segment,
                         BreakClocks const &clocks,
                         Duration edge,
                         size_t profile,
                         BreakLimits limits)
{
    if constexpr (requires {
                      segment.extendClocks(clocks, edge, profile, limits);
                  })
        return segment.extendClocks(clocks, edge, profile, limits);
    else
    {
        auto const next = segment.clocks(profile, limits);
        assert(next.drive.resets == 0 && next.work.resets == 0);
        return BreakClocks::merge(clocks, edge, next, limits);
    }
}

namespace detail
{
template <class Tuple, std::size_t... Indices>
auto constexpr reverse_impl(Tuple &&tuple, std::index_sequence<Indices...>)
{
    return std::make_tuple(std::get<sizeof...(Indices) - 1 - Indices>(
        std::forward<Tuple>(tuple))...);
}

template <class Tuple> auto constexpr reverse(Tuple &&tuple)
{
    auto constexpr size = std::tuple_size_v<std::remove_reference_t<Tuple>>;
    auto constexpr indices = std::make_index_sequence<size>{};
    return reverse_impl(tuple, indices);
}
}  // namespace detail

/**
 * This ``Route`` class supports fast delta cost computations and in-place
 * modification. It can be used to implement move evaluations.
 *
 * A ``Route`` object tracks a full route, including the depots. The clients
 * and depots on the route can be accessed using ``Route::operator[]`` on a
 * ``route`` object.
 *
 * .. note::
 *
 *    Modifications to the ``Route`` object do not immediately propagate to its
 *    statistics like time window, load and distance data. To make that happen,
 *    ``Route::update()`` must be called!
 */
class Route
{
public:
    /**
     * A break or rest PauseWalk places on a route under a rest rule: on the
     * leg into node ``idx``, after driving ``at`` of it. ``fixed`` says
     * whether a pause node already on the route is taken there.
     */
    struct Pause
    {
        size_t idx = 0;
        Duration at;
        PauseKind kind = PauseKind::BREAK;
        bool fixed = false;
    };

private:
    // A proposal's pause walk (Proposal::walkPauses()). The segments hand it
    // their nodes in order (their walk()): a route's stretch as span(), others
    // node by node. Out of line, so that every Proposal type shares one copy
    // of the walk instead of inlining its own.
    class ProposalWalk
    {
    public:
        // A Proposal's prune (see Proposal::duration()), called through a
        // pointer so that the walk is one function for every prune type.
        struct Prune
        {
            void const *prune = nullptr;
            bool (*call)(void const *prune, Cost cost, Duration timeWarp)
                = nullptr;

            [[nodiscard]] bool operator()(Cost cost, Duration timeWarp) const
            {
                return call(prune, cost, timeWarp);
            }
        };

        // The proposal past one of its segments, without pauses, and the
        // travel into it from that segment's last node, as the proposal's
        // duration fold merged them. Unknown past a segment that ends at a
        // reload depot or has no location.
        struct Ahead
        {
            DurationSegment rest = {};
            Duration edge = 0;
            bool known = false;
        };

    private:
        Route const &proposed_;
        ProblemData const &data_;
        MatrixView<Duration> const &matrix_;
        Prune const prune_;
        Ahead const *ahead_;  // per segment of the proposal
        RestedFold fold_ = {};
        PauseWalk::Excess excess_ = {};  // of the head and the joined tail
        std::vector<PauseKind> fixed_ = {};
        std::pair<Cost, Duration> finished_ = {};  // once stopped_
        size_t last_ = 0;     // the location the walk is at
        size_t segment_ = 0;  // the segment handed over now
        size_t boundedPauses_ = std::numeric_limits<size_t>::max();
        bool started_ = false;
        bool stopped_ = false;
        bool lastSegment_ = false;

        void located(size_t location,
                     DurationSegment const &node,
                     Duration work,
                     bool reload);

        // Walks nodes `idx` on of the proposal's own route in one merge, as
        // far as no pause or rest falls and no node could join the route's
        // own walk (when `mayJoin`), but at most up to `end`; `edge` is the
        // leg into `idx`. Returns how many nodes it walked, none when fewer
        // than two qualify, as those are as cheap to walk one by one.
        size_t passStretch(Route const &route,
                           size_t idx,
                           size_t end,
                           Duration edge,
                           bool mayJoin);

        void pauseNode(size_t client);

        // The proposal keeps the route's nodes up to `end`: the walk resumes
        // from the route's own at its last located node, and the pauses after
        // it are taken as they are. When that node is `end`, the head with
        // its pauses joined to the rest bounds the proposal from below.
        void resume(Route const &route, size_t end);

        // Stops the walk with `bound` when the prune rules it out.
        bool pruned(std::pair<Cost, Duration> const &bound);

        // Offers the prune the bound on the proposal once the walk committed
        // node `idx` of `route`, the last of the segment handed over now
        // being `end`: the walk so far joined to the rest of that segment and
        // the segments after it, without their pauses. That bound only rises
        // when the walk takes a pause, so only then is it offered again.
        void boundWithin(Route const &route, size_t idx, size_t end);

        // boundWithin() once the walk committed the segment's last node.
        void boundPast();

        // Whether the walk took a pause since the last bound it offered, so
        // that a bound now may rule out what that one did not.
        [[nodiscard]] bool paused();

        // pruned() with the bound on a proposal made of `walked`, as the walk
        // priced it, and `ahead` past `edge` without its pauses, whose travel
        // and service take at least `aheadWork`, and which drives `drive`
        // more from the walk's state, and `excess` so far.
        bool prunedBefore(DurationSegment const &walked,
                          Duration edge,
                          DurationSegment const &ahead,
                          Duration aheadWork,
                          Duration drive,
                          Duration excess);

        // The proposal's (duration cost, time warp) with duration segment
        // `ds` and `excess` that no pause fixes.
        [[nodiscard]] std::pair<Cost, Duration>
        priced(DurationSegment const &ds, Duration excess) const;

    public:
        ProposalWalk(Route const &proposed, Prune prune, Ahead const *ahead);

        void client(size_t client);
        void reload(size_t depot);
        void pause(PauseKind kind, size_t count);
        void span(Route const &route, size_t start, size_t end);

        // Which of the proposal's segments is handed over next, and whether
        // it is the last.
        void setSegment(size_t segment, bool last)
        {
            segment_ = segment;
            lastSegment_ = last;
        }

        // Whether the walk is done before its last node: it joined the
        // route's own walk over the proposal's tail, or the prune ruled the
        // proposal out.
        [[nodiscard]] bool stopped() const { return stopped_; }

        // The proposal's (duration cost, time warp), once every segment was
        // handed over, or the bound the prune ruled it out on.
        [[nodiscard]] std::pair<Cost, Duration> cost();
    };

public:
    /**
     * A simple class that tracks a proposed route structure. This new structure
     * can be efficiently evaluated by calling appropriate member functions,
     * detailing the newly proposed route's statistics.
     *
     * .. note::
     *
     *    The member functions may shortcut if they detect that a particular
     *    statistic has no impact on the newly proposed route's cost.
     */
    template <typename Features, Segment... Segments> class BasicProposal
    {
        std::tuple<Segments...> segments_;

        // Every cost method asks, so the fold over segments_ runs once.
        bool empty_;

        // Whether any segment holds a break. Without one every segment is
        // located and its ends are its own nodes, so distance() and duration()
        // fold without the break lookups.
        bool withBreaks_;

        /**
         * Returns the number of depots and clients in the proposed route.
         */
        size_t size() const;

        // The folds behind distance() and duration(). Without breaks they
        // inline into their caller; the WithBreaks ones stay out of line, so
        // their lookups never count against the inlining of models without
        // breaks.
        template <bool WithBreaks>
        [[gnu::always_inline]] inline std::pair<Cost, Distance>
        foldDistance() const;

        template <bool WithBreaks, typename Prune>
        [[gnu::always_inline]] inline std::pair<Cost, Duration>
        foldDuration(Prune const &prune) const;

        [[gnu::noinline]] std::pair<Cost, Distance> distanceWithBreaks() const;
        template <typename Prune>
        [[gnu::noinline]] std::pair<Cost, Duration>
        durationWithBreaks(Prune const &prune) const;

        // Breaks across the segments, out of line for the same reason.
        [[gnu::noinline]] size_t countBreaks() const;

        /**
         * Returns whether the proposed route is empty.
         */
        bool empty() const { return empty_; }

        // The proposed route's clocks; empty without a break rule or clients.
        BreakClocks clocks() const;

        // Under a rest rule, the (duration cost, time warp) of the proposed
        // route with its breaks and rests where PauseWalk places them (see
        // Route::updatePauses()). Resumes from the route's own walk where the
        // proposal keeps its head, and takes the rest from the route's own
        // walk once the two agree on a node of the tail it keeps. Offers
        // ``prune`` lower bounds as it walks, as duration() does, from
        // ``ahead``: per segment, the proposal past it.
        template <typename Prune>
        [[gnu::noinline]] std::pair<Cost, Duration>
        walkPauses(Prune const &prune, ProposalWalk::Ahead const *ahead) const;

        // missingBreaks() past its rule check. Kept out of line, so that the
        // check inlines into duration() for models without a break rule.
        [[gnu::noinline]] size_t
        missingBreaksUnderRule(ProblemData::VehicleType const &vehType) const;

    public:
        // Every move evaluation builds a Proposal, so its constructor must not
        // become a call. GCC leaves the size and break folds out of line.
        [[gnu::always_inline]] inline BasicProposal(Segments &&...segments);

        /**
         * The proposal's route. This is the route associated with the first
         * and last segments, and determines the vehicle type and route profile
         * used when evaluating the proposal.
         */
        Route const *route() const;

        /**
         * Returns the (distance cost, excess distance) attributes of the
         * proposed route. The excess here is the whole route beyond
         * ``max_distance``; per-trip violations are reported separately by
         * ``tripExcessDistance()``.
         */
        [[gnu::always_inline]] inline std::pair<Cost, Distance>
        distance() const;

        /**
         * Returns the proposed route's distance in excess of
         * ``max_distance_per_trip``, summed over its trips. Inline, so that a
         * model without the cap pays one compare, not a call, on every
         * evaluation; the fold behind it stays out of line.
         */
        [[gnu::always_inline]] inline Distance tripExcessDistance() const;

        /**
         * Returns the total location penalty of the proposed route. A sum of
         * a few prefix lookups, forced inline with its fold: with the shipment
         * operators pricing it too, GCC moved it out of line, at about 1% of
         * every evaluation.
         */
        [[gnu::always_inline]] inline Cost penalty() const;

        /**
         * Returns the (duration cost, time warp) attributes of the proposed
         * route. Under a break rule alone, clock overrun is priced as the
         * missingBreaks() that would fix it, taken just before the end depot
         * (see Route::summarise()), not as time warp. Under a rest rule the
         * route's breaks and rests are where PauseWalk places them, and what
         * none fixes is time warp.
         */
        std::pair<Cost, Duration> duration() const;

        /**
         * duration(), except that under a break or rest rule it first offers
         * ``prune`` a lower bound on (duration cost, time warp): the same
         * with no missing break and no pause placed. When ``prune`` returns
         * true, that bound is returned instead, and the breaks and rests are
         * never folded. The bound never exceeds what duration() returns, so a
         * move it rules out is ruled out by duration() too.
         */
        template <typename Prune>
        std::pair<Cost, Duration> duration(Prune const &prune) const;

        /**
         * Returns the breaks the proposed route still lacks: per clock, the
         * stretches' ceil(stretch / limit) - 1, and the larger of the two
         * clocks, since a break resets both. Zero without a break rule.
         */
        size_t missingBreaks() const;

        /**
         * Returns the proposed route's driving in excess of
         * ``max_drive_between_breaks`` plus its work in excess of
         * ``max_work_between_breaks``, each summed over its stretches between
         * breaks. Zero without a break rule.
         */
        Duration clockOverrun() const;

        /**
         * Returns the excess load of the proposed route.
         */
        [[gnu::always_inline]] inline Load excessLoad(size_t dimension) const;

        /**
         * Returns a lower bound on the duration cost duration() returns: the
         * unit duration cost of the travel over every edge the proposed route
         * drives, plus its clients' service. Waiting, breaks, depot service,
         * missing breaks, overtime and time warp only add to that.
         */
        [[gnu::always_inline]] inline Cost durationFloorCost() const;

    private:
        template <bool WithBreaks>
        [[gnu::always_inline]] inline Duration foldFloor() const;

        [[gnu::noinline]] Duration foldFloorWithBreaks() const;

        [[gnu::noinline]] Distance foldTripExcessDistance() const;

        // countBreaks(), inline for models whose proposals all count.
        [[gnu::always_inline]] inline size_t sumBreaks() const;
    };

    // A proposal for any model; see features::Any.
    template <Segment... Segments>
    using Proposal = BasicProposal<features::Any, Segments...>;

    // A proposal whose folds know the model's features; see withFeatures().
    template <typename Features, Segment... Segments>
    [[gnu::always_inline]] static inline BasicProposal<Features, Segments...>
    propose(Features, Segments &&...segments)
    {
        return BasicProposal<Features, Segments...>(
            std::forward<Segments>(segments)...);
    }

    /**
     * Light wrapper class around a client or depot location. This class tracks
     * the route it is in, and the position and role it currently has in that
     * route.
     */
    class Node
    {
        friend class Route;

        // idx_ and trip_ are 32 bits, which no route outgrows, so that with
        // partner_ a node still takes 32 bytes: Solution::nodes is indexed by
        // location on every hot path, and a 40-byte stride costs a multiply.
        size_t loc_;     // Location represented by this node
        uint32_t idx_;   // Position in the route
        uint32_t trip_;  // Trip index.
        Route *route_;   // Indicates membership of a route, if any

        // The other half of this node's shipment, set once by
        // search::Solution; nullptr for a node outside any shipment.
        Node *partner_ = nullptr;

    public:
        Node(size_t loc);

        /**
         * Returns the other half of this node's shipment, or ``nullptr`` if
         * the node is in no shipment.
         */
        [[nodiscard]] inline Node *partner() const;

        /**
         * Pairs this node with the other half of its shipment.
         */
        void pairWith(Node *partner);

        /**
         * Returns the location represented by this node.
         */
        [[nodiscard]] inline size_t client() const;  // TODO rename to loc

        /**
         * Returns this node's position in a route. This value is ``0`` when
         * the node is *not* in a route.
         */
        [[nodiscard]] inline size_t idx() const;

        /**
         * Returns this node's assigned trip number.  This value is ``0`` when
         * the node is *not* in a route.
         */
        [[nodiscard]] inline size_t trip() const;

        /**
         * Returns the route this node is currently in. If the node is not in
         * a route, this returns ``None`` (C++: ``nullptr``).
         */
        [[nodiscard]] inline Route *route() const;

        /**
         * Returns whether this node is a depot.
         */
        [[nodiscard, gnu::always_inline]] inline bool isDepot() const;

        /**
         * Returns whether this node is a start depot.
         */
        [[nodiscard, gnu::always_inline]] inline bool isStartDepot() const;

        /**
         * Returns whether this node is an end depot.
         */
        [[nodiscard, gnu::always_inline]] inline bool isEndDepot() const;

        /**
         * Returns whether this node is a reload depot.
         */
        [[nodiscard, gnu::always_inline]] inline bool isReloadDepot() const;

        /**
         * Assigns the node to the given route, at the given index, in the
         * given trip.
         */
        void assign(Route *route, size_t idx, size_t trip);

        /**
         * Removes the node from its assigned route, if any.
         */
        void unassign();
    };

    /**
     * Forward iterator through the client nodes visited by this route.
     */
    class Iterator
    {
        std::vector<Node *> const *nodes_ = nullptr;
        size_t idx_ = 0;

        // Ensures we skip reload depots.
        void ensureValidIndex();

    public:
        using iterator_category = std::forward_iterator_tag;
        using difference_type = std::ptrdiff_t;
        using value_type = Node *;

        Iterator(std::vector<Node *> const &nodes, size_t idx);

        Iterator() = default;
        Iterator(Iterator const &other) = default;
        Iterator(Iterator &&other) = default;

        Iterator &operator=(Iterator const &other) = default;
        Iterator &operator=(Iterator &&other) = default;

        bool operator==(Iterator const &other) const;

        Node *operator*() const;

        Iterator operator++(int);
        Iterator &operator++();
    };

private:
    using LoadSegments = std::vector<LoadSegment>;

    /**
     * Class storing data related to the route segment starting at ``start``,
     * and ending at the end depot (inclusive).
     */
    class SegmentAfter
    {
        Route const &route_;
        size_t const start;

    public:
        [[gnu::always_inline]] inline Route const *route() const;

        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline bool hasLocation() const;
        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline size_t first() const;  // first non-break
        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline size_t last() const;  // end depot
        [[gnu::always_inline]] inline size_t size() const;
        [[gnu::always_inline]] inline size_t numBreaks() const;

        [[gnu::always_inline]] inline bool startsAtReloadDepot() const;
        [[gnu::always_inline]] inline bool endsAtReloadDepot() const;

        inline SegmentAfter(Route const &route, size_t start);
        template <bool WithBreaks = true>
        inline Distance distance(size_t profile) const;
        inline TripDistance tripDistance(size_t profile) const;
        inline Cost penalty(size_t profile, size_t vehicleType) const;
        template <bool WithBreaks = true>
        inline DurationSegment duration(size_t profile,
                                        size_t vehicleType) const;
        inline BreakClocks clocks(size_t profile, BreakLimits limits) const;
        inline BreakClocks extendClocks(BreakClocks const &clocks,
                                        Duration edge,
                                        size_t profile,
                                        BreakLimits limits) const;
        inline LoadSegment const &load(size_t dimension) const;

        // Travel over the segment's own edges plus its clients' service, a
        // floor on its duration (service only in another profile).
        [[gnu::always_inline]] inline Duration
        floorDuration(Route const *proposed) const;

        // Hands the segment's nodes to a Proposal's pause walk.
        template <typename Walker> void walk(Walker &walker) const
        {
            walker.span(route_, start, route_.nodes.size() - 1);
        }
    };

    /**
     * Class storing data related to the route segment starting at the start
     * depot, and ending at ``end`` (inclusive).
     */
    class SegmentBefore
    {
        Route const &route_;
        size_t const end;

    public:
        [[gnu::always_inline]] inline Route const *route() const;

        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline bool hasLocation() const;
        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline size_t first() const;  // start depot
        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline size_t last() const;  // last non-break
        [[gnu::always_inline]] inline size_t size() const;
        [[gnu::always_inline]] inline size_t numBreaks() const;

        [[gnu::always_inline]] inline bool startsAtReloadDepot() const;
        [[gnu::always_inline]] inline bool endsAtReloadDepot() const;

        inline SegmentBefore(Route const &route, size_t end);
        template <bool WithBreaks = true>
        inline Distance distance(size_t profile) const;
        inline TripDistance tripDistance(size_t profile) const;
        inline Cost penalty(size_t profile, size_t vehicleType) const;
        template <bool WithBreaks = true>
        inline DurationSegment duration(size_t profile,
                                        size_t vehicleType) const;
        inline BreakClocks clocks(size_t profile, BreakLimits limits) const;
        inline LoadSegment const &load(size_t dimension) const;
        [[gnu::always_inline]] inline Duration
        floorDuration(Route const *proposed) const;

        // Hands the segment's nodes to a Proposal's pause walk.
        template <typename Walker> void walk(Walker &walker) const
        {
            walker.span(route_, 0, end);
        }

    private:
        template <ClockQuantity Quantity> inline DriveClock clockOver() const;
    };

    /**
     * Class storing data related to the route segment starting at ``start``,
     * and ending at ``end`` (inclusive). The segment must consist of a single
     * trip, possibly including its ending depot. A reload depot opens the trip
     * after it, so a segment ending at one only arrives there: the Proposal
     * fold adds the depot's service and window to what follows.
     */
    class SegmentBetween
    {
        Route const &route_;
        size_t const start;
        size_t const end;

        template <bool WithBreaks>
        inline DurationSegment foldDuration(size_t profile,
                                            size_t vehicleType) const;

        template <bool WithBreaks>
        [[gnu::noinline]] DurationSegment
        durationIntoReload(size_t profile, size_t vehicleType) const;

        // penalty()'s slow path, summed node by node. Kept out of line, so
        // the prefix-sum fast path that nearly every call takes needs few
        // registers, and so a short prologue.
        [[gnu::noinline]] Cost recomputePenalty(size_t profile,
                                                size_t vehicleType) const;

        // distance()'s slow path, for another profile, likewise.
        template <bool WithBreaks>
        [[gnu::noinline]] Distance recomputeDistance(size_t profile,
                                                     size_t firstReal) const;

    public:
        [[gnu::always_inline]] inline Route const *route() const;

        template <bool WithBreaks = true>  // false if it holds only breaks
        [[gnu::always_inline]] inline bool hasLocation() const;
        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline size_t first() const;  // first non-break
        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline size_t last() const;  // last non-break
        [[gnu::always_inline]] inline size_t size() const;
        [[gnu::always_inline]] inline size_t numBreaks() const;

        [[gnu::always_inline]] inline bool startsAtReloadDepot() const;
        [[gnu::always_inline]] inline bool endsAtReloadDepot() const;

        inline SegmentBetween(Route const &route, size_t start, size_t end);
        template <bool WithBreaks = true>
        [[gnu::always_inline]] inline Distance distance(size_t profile) const;
        inline TripDistance tripDistance(size_t profile) const;
        [[gnu::always_inline]] inline Cost penalty(size_t profile,
                                                   size_t vehicleType) const;
        template <bool WithBreaks = true>
        inline DurationSegment duration(size_t profile,
                                        size_t vehicleType) const;

        // duration() over a route that holds breaks, out of line so the
        // break-free case stays small enough to inline.
        [[gnu::noinline]] DurationSegment
        durationWithBreaks(size_t profile, size_t vehicleType) const;

        // Operator segments are a few nodes long, so folding beats prefix
        // lookups that would only hold for this route's own profile and limit.
        BreakClocks clocks(size_t profile, BreakLimits limits) const
        {
            return route_.foldClocks(start, end, profile, limits);
        }
        BreakClocks extendClocks(BreakClocks const &clocks,
                                 Duration edge,
                                 size_t profile,
                                 BreakLimits limits) const
        {
            return route_.extendFold(clocks, edge, start, end, profile, limits);
        }

        inline LoadSegment load(size_t dimension) const;
        [[gnu::always_inline]] inline Duration
        floorDuration(Route const *proposed) const;

        // Hands the segment's nodes to a Proposal's pause walk.
        template <typename Walker> void walk(Walker &walker) const
        {
            walker.span(route_, start, end);
        }
    };

    ProblemData const &data;

    ProblemData::VehicleType const &vehicleType_;
    size_t const idx_;

    // hasDurationCost(), asked on every move evaluation. It depends only on
    // the problem and the vehicle type, so it is worked out once.
    bool const hasDurationCost_;

    // hasDurationBound(), asked by every move that bounds its duration cost
    // from below before folding it. Without a unit duration cost that bound
    // is always zero, so it is not worth working out.
    bool const hasDurationBound_;

    // Whether the vehicle type limits drive or work between breaks, for the
    // same reason: Proposal::duration() asks on every evaluation.
    bool const hasBreakRule_;

    // Whether the vehicle type limits its duty periods, so its routes may
    // need rests. A rest rule comes with a break rule (ProblemData checks).
    bool const hasRestRule_;

    // The least a break or rest node lasts on this route's vehicle type, for
    // Proposal::durationFloorCost(): its break duration, or the shorter of
    // its break and rest durations when the problem has rest clients.
    Duration pauseFloor_ = 0;

    [[nodiscard]] static bool
    durationCostApplies(ProblemData const &data,
                        ProblemData::VehicleType const &vehicleType);

    Distance distance_;  // Separately cached cost components
    Cost distanceCost_;
    Cost penaltyCost_;
    Distance excessDistance_;
    Duration duration_;
    Duration overtime_ = 0;
    Cost durationCost_;
    Duration timeWarp_;
    Duration durationExcess_ = 0;    // Past max_duration, folded into timeWarp_
    Duration driveExcess_ = 0;       // Travel past max_drive, likewise
    Duration totalClockExcess_ = 0;  // Drive + work clock overrun, likewise
    size_t virtualBreaks_ = 0;       // missing breaks priced in duration_
    Duration totalDutyExcess_ = 0;   // What no pause fixes, likewise
    Cost reloadCost_;

    // DurationSegment-only values (before forbidden window corrections).
    // Used for consistent delta evaluation in local search, since
    // Proposal::duration() also uses DurationSegment without forbidden windows.
    Cost durationCostDS_;
    Duration timeWarpDS_;

    // What delta evaluation takes off for this route when it carries no
    // excess load, distance or (DS-only) time warp: then every infeasibility
    // penalty is zero, whatever the penalties are, and only these three
    // objective terms remain.
    Cost deltaBaseCost_ = 0;
    bool hasDeltaExcess_ = false;

    // How many times update() has run, so a cache of something derived from
    // the route's visits can tell whether it is still current.
    size_t numUpdates_ = 0;

    std::vector<Node> depots_;  // start, end, and reload depots (in that order)

    // Break and client nodes on this route, kept as nodes come and go, like
    // depots_, so numClients() is right between updates too, and empty() is
    // a single load for the loops that ask it of every route.
    size_t numBreaks_ = 0;
    size_t numClients_ = 0;

    // Whether the last update() saw a break node. Without one, locs_ is
    // visits and nextReal_ the identity, so the segments skip both lookups.
    bool hasBreaks_ = false;

    // Whether the last update() saw a reload depot. Without one no node of the
    // route can be one, so the segments answer their reload questions without
    // asking the node, which every load and duration proposal does per segment.
    bool hasReloads_ = false;

    // Travel time over every edge of the route, and the service time of its
    // clients, as of the last update(). Waiting, breaks and depot service only
    // add to a route's duration, so the two together bound it from below.
    Duration travel_ = 0;
    Duration clientService_ = 0;

    // The same two up to and including each node: travel over the edges into
    // nodes 1..idx, and service of the clients among nodes 0..idx.
    std::vector<Duration> travelTo_;
    std::vector<Duration> serviceTo_;

    std::vector<Node *> nodes;   // Nodes in this route, including depots
    std::vector<size_t> visits;  // Locations in this route, incl. depots

    // nextReal_ and locs_ at idx, without the lookup on a route whose last
    // update() saw no break, where they are the identity and visits. Without
    // WithBreaks the caller knows idx is no break, so neither is looked up.
    template <bool WithBreaks> [[nodiscard]] size_t realAt(size_t idx) const
    {
        return WithBreaks && hasBreaks_ ? nextReal_[idx] : idx;
    }

    template <bool WithBreaks> [[nodiscard]] size_t locAt(size_t idx) const
    {
        return WithBreaks && hasBreaks_ ? locs_[idx] : visits[idx];
    }

    // The travel into node idx, from the located node at or before idx - 1,
    // in the given profile. In the route's own profile that is a difference
    // of travelTo_, which the route's folds read in order, rather than a
    // matrix entry on a row of its own.
    [[nodiscard]] Duration legInto(size_t idx, size_t profile) const
    {
        if (profile == this->profile())
            return travelTo_[idx] - travelTo_[idx - 1];

        return data.durationMatrix(profile)(locAt<true>(idx - 1),
                                            locAt<true>(idx));
    }

    std::vector<Distance> cumDist;  // Dist of start -> node (incl.)

    // Node index at which each trip begins, plus a final entry for the end
    // depot, so trip t spans nodes [tripBounds_[t], tripBounds_[t + 1]]. With
    // no reload depots this is just {0, end}, i.e. one trip.
    std::vector<size_t> tripBounds_;

    // Inclusive prefix sum of each trip's excess over max_distance_per_trip:
    // tripExcess_[t] is the excess of trips [0, t). Lets a segment price the
    // whole trips it spans without walking them.
    std::vector<Distance> tripExcess_;

    // What each clock has counted (see clocks_ below).
    struct ClockPrefix
    {
        std::vector<Duration> cum;
        std::vector<Duration> close;
        std::vector<Duration> start;
        std::vector<Duration> excess;
        std::vector<size_t> need;
    };

    template <ClockQuantity Quantity>
    [[nodiscard]] ClockPrefix const &clockPrefix() const
    {
        return clocks_[static_cast<size_t>(Quantity)];
    }

    // A real node of this route, as both clocks count it.
    [[nodiscard]] inline BreakClocks nodeClocks(size_t idx) const;

    // The duration of nodes [start, end] on this route's own profile, merged
    // from durSpans_: what folding them node by node gives, in at most a
    // logarithmic number of merges. Breaks travel as locAt() places them.
    [[nodiscard]] DurationSegment durationOver(size_t start, size_t end) const;

    // Below this many nodes, folding is as cheap as combining spans.
    static constexpr size_t MIN_SPANNED_NODES = 8;

    void updateDurationSpans() const;

    // Folds the clocks over nodes [start, end] from scratch, for another
    // profile or vehicle type, or for checking the prefix structures.
    [[nodiscard]] inline BreakClocks foldClocks(size_t start,
                                                size_t end,
                                                size_t profile,
                                                BreakLimits limits) const;

    // Continues `clocks` over the edge into nodes [start, end], folding them.
    [[nodiscard]] inline BreakClocks extendFold(BreakClocks const &clocks,
                                                Duration edge,
                                                size_t start,
                                                size_t end,
                                                size_t profile,
                                                BreakLimits limits) const;

    // Continues `clocks`, which end at the non-break node `pos`, over nodes
    // (pos, end] one by one.
    [[nodiscard]] inline BreakClocks foldOn(BreakClocks clocks,
                                            size_t pos,
                                            size_t end,
                                            size_t profile,
                                            BreakLimits limits) const;

    // Continues `clocks`, which end at the non-break node `pos`, over nodes
    // (pos, end] on this route's own profile and vehicle type: what foldOn()
    // gives, merging only at the reset legs and adding the stretches between
    // them from the prefix structures.
    [[nodiscard]] inline BreakClocks
    walkClocksBetween(BreakClocks clocks, size_t pos, size_t end) const;

    // Continues `clocks`, which end at the non-break node `pos`, to the end
    // depot over this route's own profile and vehicle type: through each reset
    // leg until both stretches match this route's, then from the prefix
    // structures.
    [[nodiscard]] inline BreakClocks walkClocksAfter(BreakClocks clocks,
                                                     size_t pos) const;

    // This whole route's clocks; empty without a break rule or clients.
    [[nodiscard]] inline BreakClocks wholeClocks() const;

    // Under a rest rule, the route's walk (PauseWalk) as of the last update(),
    // per node idx: the walk's state once it visited idx, the route's
    // duration segment with the walk's pauses over [0, idx] and over
    // [idx, end] (the pauses on the leg into idx in the first only), and the
    // excess no pause fixes over [0, idx]. Only located nodes' entries are
    // read. A proposal resumes from the first and joins the rest.
    PauseRules const pauseRules_;
    std::vector<PauseWalk::State> walkAt_;
    std::vector<DurationSegment> restedBefore_;
    std::vector<DurationSegment> restedAfter_;
    std::vector<PauseWalk::Excess> excessTo_;
    std::vector<Pause> pauses_;

    // Walks the route (PauseWalk), building the structures above, and returns
    // its duration segment with the walk's pauses. The walk resumes at the
    // last located node before ``from``, as nothing before it changed.
    DurationSegment updatePauses(size_t from);

    // The first position insert(), remove() or swap() changed since the last
    // update(): every prefix structure before it still holds, so update()
    // rebuilds them from there. Suffix structures are always rebuilt.
    size_t dirtyFrom_ = 0;

    // Marks the route changed from position ``idx`` on.
    void touch(size_t idx)
    {
        dirtyFrom_ = std::min(dirtyFrom_, idx);
        spansCleanBefore_ = std::min(spansCleanBefore_, idx);
    }

    struct DurationSummary
    {
        Duration duration;
        Duration timeWarp;
        Duration durationExcess;
        Duration endTime;
    };

    // Duration, time warp and end time of a route whose duration segment is
    // `ds`, with `extra` of missing break time taken just before the end
    // depot: it lengthens the route (max duration, shift, overtime) and is
    // late past `latestEnd`. It pushes no client, so it cannot see waiting it
    // might fill or windows it might break; BreakRepair's real breaks can.
    // The net duration past `maxDuration` is time warp too, but a penalty
    // only: the vehicle still ends when it arrives, so the end time leaves
    // it out.
    // Shared by update() and Proposal::duration(), so deltas stay exact.
    // Every evaluation of a model without a break rule passes no extra, so
    // that case stays small enough to inline and the rest is out of line.
    [[nodiscard, gnu::always_inline]] static DurationSummary
    summarise(DurationSegment const &ds,
              Duration maxDuration,
              Duration extra,
              Duration latestEnd)
    {
        if (extra > 0)
            return summariseWithBreaks(ds, maxDuration, extra, latestEnd);

        auto const duration = ds.duration();
        auto const timelineWarp = ds.timeWarp();
        auto const timeWarp = ds.timeWarp(maxDuration);
        return {duration,
                timeWarp,
                timeWarp - timelineWarp,
                ds.startEarly() + duration - timelineWarp};
    }

    // A lower bound on the (duration cost, time warp) Proposal::duration()
    // prices for a route whose duration segment is ``ds`` once breaks and
    // rests that ``ds`` lacks are added, and ``excess`` that no pause fixes:
    // pauses only lengthen the route and its time warp. ``floor`` is another
    // lower bound on its duration. Overtime counts only when it counts
    // duration, since pauses can move the end time either way.
    [[nodiscard]] std::pair<Cost, Duration> durationBound(
        DurationSegment const &ds, Duration excess, Duration floor) const
    {
        auto const &vehType = vehicleTypeData();
        auto const duration = std::max(ds.duration(), floor);
        auto const overtime
            = vehType.overtimeStart == std::numeric_limits<Duration>::max()
                  ? vehType.overtime(0, duration)
                  : Duration(0);
        auto const cost = unitDurationCost() * static_cast<Cost>(duration)
                          + unitOvertimeCost() * static_cast<Cost>(overtime)
                          + vehType.extendedDriveCost(ds.drive());
        return std::make_pair(cost,
                              ds.timeWarp(maxDuration())
                                  + ds.driveExcess(maxDrive()) + excess);
    }

    [[nodiscard]] static DurationSummary
    summariseWithBreaks(DurationSegment ds,
                        Duration maxDuration,
                        Duration extra,
                        Duration latestEnd);

    // Number of reset legs, when the clock structures are built.
    [[nodiscard]] inline size_t numResets() const;

    // Builds locs_, nextReal_ and cumBreaks_. update() calls it on every route
    // of a problem with break clients: the clocks walk them on any route whose
    // segments a break rule's route evaluates, which can be one without a rule
    // or breaks of its own. Problems without breaks never read them.
    void updateBreakLookups();

    // Builds the clock structures (resetBounds_ to clocks_); a no-op without a
    // break rule.
    void updateClocks();

    // cum for the clock over the given quantity.
    template <ClockQuantity Quantity> void updateCum();

    // excess and need for the clock over the given quantity, once its close
    // and start are in.
    template <ClockQuantity Quantity> void updateStretches();

    // Trip a node belongs to, as an index into tripBounds_. Node::trip() is
    // not that index for the end depot: clear() assigns it trip 1 on an empty
    // route and every reload bumps it, so it always sits one past the last
    // trip. Everything else -- clients, and reload depots, which belong to the
    // trip they begin -- indexes tripBounds_ directly.
    [[nodiscard]] inline size_t tripOf(size_t idx) const;

    // Exclusive prefix sum of per-location penalties: cumPenalty[i] is the
    // penalty of nodes [0, i), so nodes [a, b] inclusive cost
    // cumPenalty[b + 1] - cumPenalty[a]. Length is nodes.size() + 1.
    std::vector<Cost> cumPenalty;

    // Bit p is set when profile p allows every client currently on this route,
    // and so could take them all. Left fully set on instances that forbid
    // nothing, where it is never read.
    DynamicBitset transferableProfiles_;

    // Load data, for each load dimension. These vectors form matrices, where
    // the rows index the load dimension, and the columns the nodes.
    std::vector<LoadSegments> loadAt;      // Load data at each node
    std::vector<LoadSegments> loadAfter;   // Load of node -> end (incl)
    std::vector<LoadSegments> loadBefore;  // Load of start -> node (incl)

    // Per dimension: the deliveries of nodes [0, idx) at idx, and whether
    // every node only delivers (no pickup, its load its delivery). Then a
    // stretch's load is its deliveries, which SegmentBetween::load() reads
    // off these sums instead of merging node by node.
    std::vector<std::vector<Load>> cumDelivery_;
    std::vector<char> deliveriesOnly_;

    std::vector<Load> load_;        // Route loads (for each dimension)
    std::vector<Load> excessLoad_;  // Route excess load (for each dimension)

    // ProblemData::loadedDimensions(), copied next to the load data every move
    // evaluation reads anyway: reaching it through data costs an instance with
    // nothing to skip about 1% more instructions.
    std::vector<size_t> const loadedDimensions_;

    std::vector<DurationSegment> durAt;      // Duration data at each node
    std::vector<DurationSegment> durAfter;   // Dur of node -> end (incl.)
    std::vector<DurationSegment> durBefore;  // Dur of start -> node (incl.)

    // durSpans_[k][idx] merges the 2^(k + 1) nodes from idx onwards on this
    // route's own profile. Most segments an operator builds are a node or two,
    // but the few long ones, the middle of an intra-route move, would
    // otherwise take most of the folding work. They are built on the first
    // lookup after an update, so a route no long segment reads, or an
    // instance that never prices duration, does not pay for them.
    mutable std::vector<std::vector<DurationSegment>> durSpans_;
    mutable bool durSpansStale_ = true;

    // Spans over positions before this one held no change since durSpans_
    // was last built, so updateDurationSpans() keeps them.
    mutable size_t spansCleanBefore_ = 0;

    // Break lookups and clocks follow every member a move evaluation reads,
    // so on routes without breaks they stay off the cache lines it touches.

    // cumBreaks_[idx] is the number of breaks among nodes [0, idx), so it has
    // one entry more than there are nodes. Segments count theirs from it.
    std::vector<size_t> cumBreaks_;

    // Location each node takes in edge lookups: its own, except that a break
    // takes that of the nearest non-break node before it. Prefix structures
    // (cumDist, durBefore) walk these, so a break's edges are matrix(i, i) = 0
    // in and matrix(i, j) out.
    std::vector<size_t> locs_;

    // Index of the first non-break node at or after each index. Always found,
    // since the end depot is never a break. Suffix structures (durAfter) and
    // segments starting at a break measure from here, so they never reach
    // back past their own start for a location.
    std::vector<size_t> nextReal_;

    // Clock prefix structures, built only while the vehicle type has a break
    // rule. A "reset leg" is a leg between two non-break nodes that carries
    // breaks; stretch r runs from reset leg r (stretch 0 from the start depot)
    // to the start of reset leg r + 1, or to the end depot. Entries 1..m
    // describe the m reset legs; entry 0 is the start depot. Where the reset
    // legs are is shared by both clocks:
    //
    // - resetBounds_: index of the non-break node each reset leg arrives at,
    //   bracketed by 0 and nodes.size() - 1.
    // - legBreaks_: number of breaks on each reset leg.
    // - stretchOf_: number of reset legs arriving at or before each node.
    std::vector<size_t> resetBounds_;
    std::vector<size_t> legBreaks_;
    std::vector<bool> legRests_;  // whether each reset leg holds a rest

    // cumRests_[idx] is the number of rests among nodes [0, idx), like
    // cumBreaks_.
    std::vector<size_t> cumRests_;

    // Whether nodes [from, to) hold a rest: a leg that does is driven after
    // it (BreakPlacement::withRest).
    [[nodiscard]] bool holdsRest(size_t from, size_t to) const
    {
        return hasBreaks_ && cumRests_[to] > cumRests_[from];
    }
    std::vector<size_t> stretchOf_;

    // What each clock has counted, both built under a break rule, since a
    // break's place on its leg reads both (BreakPlacement):
    //
    // - cum: quantity of start -> node (incl.), over locs_; each node's own
    //   clockAt() included, so the carries sit at index 0 and the end depot.
    // - close: cum where each reset leg's first break falls, i.e. where the
    //   stretch before it ends.
    // - start: cum from which the stretch after each reset leg counts: the
    //   leg's end, less the drive left after its last break and less the
    //   arrival node's own quantity.
    // - excess: excess[r] is the clipped excess of the closed stretches
    //   [1, r).
    // - need: need[r] is the breaks those same stretches lack.
    std::array<ClockPrefix, 2> clocks_;  // indexed by ClockQuantity

    // openShipments_[idx] counts the shipments on board between nodes idx and
    // idx + 1: picked up at or before idx and delivered after it on this
    // route. Built only when the problem has shipments.
    std::vector<size_t> openShipments_;

    void updateOpenShipments();

    [[nodiscard]] bool isShipmentClosedSlow(size_t first, size_t last) const;

    [[nodiscard]] bool
    keepsShipmentOrderSlow(size_t first, size_t last, size_t after) const;

#ifndef NDEBUG
    // When debug assertions are enabled, we use this flag to check whether
    // the statistics are still in sync with the route's nodes list. Statistics
    // are only updated after calling ``update()``. If that function has not
    // yet been called after inserting or removing nodes, this flag is active,
    // and asserts on statistics getters will fail.
    bool dirty = false;
#endif

public:
    /**
     * Route index.
     */
    [[nodiscard]] inline size_t idx() const;

    /**
     * @return The client or depot node at the given ``idx``.
     */
    [[nodiscard]] inline Node *operator[](size_t idx);
    [[nodiscard]] inline Node const *operator[](size_t idx) const;

    [[nodiscard]] Iterator begin() const;
    [[nodiscard]] Iterator end() const;

    /**
     * Tests if this route is feasible.
     *
     * @return true if the route is feasible, false otherwise.
     */
    [[nodiscard]] inline bool isFeasible() const;

    /**
     * Determines whether this route is load-feasible.
     *
     * @return true if the route exceeds the capacity, false otherwise.
     */
    [[nodiscard]] inline bool hasExcessLoad() const;

    /**
     * Determines whether this route is distance-feasible.
     *
     * @return true if the route exceeds the maximum distance constraint, false
     *         otherwise.
     */
    [[nodiscard]] inline bool hasExcessDistance() const;

    /**
     * Determines whether this route is time-feasible.
     *
     * @return true if the route has time warp, false otherwise.
     */
    [[nodiscard]] inline bool hasTimeWarp() const;

    /**
     * Total loads on this route.
     */
    [[nodiscard]] inline std::vector<Load> const &load() const;

    /**
     * Pickup or delivery loads in excess of the vehicle's capacity.
     */
    [[nodiscard]] inline std::vector<Load> const &excessLoad() const;

    /**
     * Travel distance in excess of the assigned vehicle type's maximum
     * distance constraint.
     */
    [[nodiscard]] inline Distance excessDistance() const;

    /**
     * Capacity of the vehicle servicing this route.
     */
    [[nodiscard]] inline std::vector<Load> const &capacity() const;

    /**
     * The problem's loaded dimensions: the only ones in which this route can
     * exceed its capacity. See ProblemData::loadedDimensions().
     */
    [[nodiscard]] inline std::vector<size_t> const &loadedDimensions() const;

    /**
     * @return The location index of this route's starting depot.
     */
    [[nodiscard]] inline size_t startDepot() const;

    /**
     * @return The location index of this route's ending depot.
     */
    [[nodiscard]] inline size_t endDepot() const;

    /**
     * @return The fixed cost of the vehicle servicing this route.
     */
    [[nodiscard]] inline Cost fixedVehicleCost() const;

    /**
     * @return Total distance travelled on this route.
     */
    [[nodiscard]] inline Distance distance() const;

    // What a route keeps of itself when it drops the nodes strictly between
    // two of them, and the edges into and out of those: see kept().
    struct Kept
    {
        Distance distance;   // Over the edges left
        Duration travel;     // Over the edges left
        Duration service;    // Of the clients left
        Duration duration;   // The least the nodes left last, waiting included
        size_t headEnd = 0;  // Location the kept head ends at
        size_t tailStart = 0;  // Location the kept tail starts at
        size_t tailIdx = 0;    // Index of the node the kept tail starts at
    };

    /**
     * What this route keeps when it drops the nodes strictly between ``from``
     * and ``to`` and the edges around them, as a proposal that splices a
     * segment in between them does: the splice runs from ``headEnd`` to
     * ``tailStart``. A break has no location of its own, so on a route with
     * breaks the head ends where the last located node at or before ``from``
     * is, and the tail starts at the first located node at or after ``to``,
     * at ``tailIdx``: the breaks before it then count as dropped, which only
     * lowers the floor, though the proposal keeps them. A caller that knows
     * the route holds no break passes ``WithBreaks = false`` to skip those
     * lookups. Under a rest rule its duration is no floor: see
     * restedFloor(); under a break rule without one, see pausedFloor().
     */
    template <bool WithBreaks = true>
    [[nodiscard]] inline Kept kept(size_t from, size_t to) const;

    /**
     * Under a rest rule, the least a proposal lasts that keeps this route's
     * nodes up to ``from`` and from ``to`` on, and splices in between them
     * ``work`` of travel and service, ``drive`` of it travel. The kept head
     * lasts what the route's walk made of it, pauses included; the rest only
     * its travel and service, since the pauses the proposal's walk places
     * there may take the place of its waiting, plus the least those pauses
     * last (PauseWalk::pauseFloor()). Only for routes without breaks or
     * reloads.
     */
    [[nodiscard, gnu::noinline]] Duration
    restedFloor(size_t from, size_t to, Duration work, Duration drive) const;

    /**
     * @return Whether this route's vehicle type has a rest rule, whose walk
     *         places the route's breaks and rests.
     */
    [[nodiscard]] bool hasRestRule() const { return hasRestRule_; }

    /**
     * @return Whether this route's vehicle type has a break rule, which
     *         without a rest rule prices the breaks a route lacks (see
     *         pausedFloor()).
     */
    [[nodiscard]] bool hasBreakRule() const { return hasBreakRule_; }

    /**
     * Under a break rule without a rest rule, the least a proposal lasts that
     * keeps no more breaks than this route holds, and travels ``travel`` and
     * serves ``service`` of clients in all: those, plus the breaks it lacks.
     * Each break lets a clock run at most its limit further (each further one
     * on a leg a spacing no longer than either limit), so a proposal with Q
     * of a clock in all, carry-ins included, needs ceil(Q / limit) - 1 of
     * them. A real break may fill waiting and cost nothing, but the search
     * price charges every missing one as a break's length taken before the
     * end depot (summarise()), on top of the route's own duration.
     */
    [[nodiscard, gnu::noinline]] Duration pausedFloor(Duration travel,
                                                      Duration service) const;

    /**
     * The edges and clients along nodes [first, last] of this route, which
     * another route on the same profile splicing them in drives as they are.
     * Its duration is their travel and service. Only for nodes that hold no
     * break.
     */
    [[nodiscard]] inline Kept stretch(size_t first, size_t last) const;

    /**
     * Whether a floor built on kept() can rule out a proposal on this route:
     * the route carries no excess that the proposal might shed, which would
     * leave the floor too low to rule anything out. Under a break rule
     * without a rest rule the floor counts the breaks the proposal needs
     * (pausedFloor()), on routes without reloads, the only ones its checker
     * build covered; under a rest rule it counts the pauses the walk must
     * take (restedFloor()), except with reloads, which the walk finalises at,
     * or with break nodes, which the walk's cached state leaves out (a rest
     * rule's route holds them only until BreakRepair strips them).
     * Floors that read the route's nodes as locations, rather than through
     * kept(), and count no missing break check floorsByLocation() instead.
     */
    [[nodiscard]] inline bool floorsProposals() const;

    /**
     * Whether a floor that reads this route's nodes as their own locations
     * and counts no missing break can rule out a proposal on it:
     * floorsProposals(), and the route holds no break and is under no break
     * rule without a rest rule.
     */
    [[nodiscard]] inline bool floorsByLocation() const;

    /**
     * Whether a proposal on this route prices its duration by merging its
     * segments' duration segments and nothing more: the route holds no breaks
     * or reloads and is under no break or rest rule, so priceDuration() of
     * that merge is what Proposal::duration() returns.
     */
    [[nodiscard]] inline bool mergesDuration() const;

    /**
     * Whether this route's vehicle type caps distance, in total or per trip,
     * so that a proposal's distance can carry an excess penalty.
     */
    [[nodiscard]] inline bool capsDistance() const;

    /**
     * The (duration cost, time warp) of a proposal on this route whose merged
     * duration segment is ``ds``, with ``extra`` the duration of the breaks
     * it lacks, placed before ``latestEnd`` (see summarise()). The one price
     * Proposal::duration() and the operators' own merges share.
     */
    [[nodiscard, gnu::always_inline]] inline std::pair<Cost, Duration>
    priceDuration(DurationSegment const &ds,
                  Duration extra,
                  Duration latestEnd) const;

    /**
     * @return Cost of the distance travelled on this route.
     */
    [[nodiscard]] inline Cost distanceCost() const;

    /**
     * @return Total penalty cost of the locations visited on this route.
     */
    [[nodiscard]] inline Cost penaltyCost() const;

    /**
     * @return Whether the given profile allows every client on this route, and
     *         so could take them all.
     */
    [[nodiscard]] inline bool mayTransferTo(size_t profile) const;

    /**
     * @return Cost per unit of distance travelled on this route.
     */
    [[nodiscard]] inline Cost unitDistanceCost() const;

    /**
     * Returns true if this route has distance-related cost components, either
     * via the objective or via penalised constraints. False otherwise.
     */
    [[nodiscard]] inline bool hasDistanceCost() const;

    /**
     * @return The duration of this route.
     */
    [[nodiscard]] inline Duration duration() const;

    /**
     * @return Overtime of this route.
     */
    [[nodiscard]] inline Duration overtime() const;

    /**
     * @return Cost of this route's duration, including overtime.
     */
    [[nodiscard]] inline Cost durationCost() const;

    /**
     * @return Total reload cost incurred on this route.
     */
    [[nodiscard]] inline Cost reloadCost() const;

    /**
     * @return Cost per unit of duration travelled on this route.
     */
    [[nodiscard]] inline Cost unitDurationCost() const;

    /**
     * @return Cost per unit of overtime on this route.
     */
    [[nodiscard]] inline Cost unitOvertimeCost() const;

    /**
     * Returns true if this route has duration-related cost components, either
     * via the objective or via penalised constraints. False otherwise.
     */
    [[nodiscard]] inline bool hasDurationCost() const;

    /**
     * Returns true if this route's duration costs something per unit, so that
     * a lower bound on a proposal's duration gives a non-zero lower bound on
     * its duration cost. False otherwise, for example when duration only
     * matters through time windows.
     */
    [[nodiscard]] inline bool hasDurationBound() const;

    /**
     * Whether the route visits a reload depot, as of the last update().
     */
    [[nodiscard]] inline bool hasReloads() const;

    /**
     * Travel time over every edge of the route, in its profile's duration
     * matrix, as of the last update().
     */
    [[nodiscard]] inline Duration travel() const;

    /**
     * Total service time of the route's clients, as of the last update().
     */
    [[nodiscard]] inline Duration clientService() const;

    /**
     * Travel over the route's edges up to the node at idx, as of the last
     * update().
     */
    [[nodiscard]] inline Duration travelTo(size_t idx) const;

    /**
     * Service time of the route's clients up to and including the node at
     * idx, as of the last update().
     */
    [[nodiscard]] inline Duration clientServiceTo(size_t idx) const;

    /**
     * @return The (soft) maximum shift duration that the vehicle servicing this
     *         route supports. This may optionally be extended with overtime.
     */
    [[nodiscard]] inline Duration shiftDuration() const;

    /**
     * @return The vehicle type data backing this route, used for rules that
     *         depend on more than one of its fields (such as overtime).
     */
    [[nodiscard]] inline ProblemData::VehicleType const &
    vehicleTypeData() const;

    /**
     * @return The (hard) maximum route duration that the vehicle servicing
     *         this route supports.
     */
    [[nodiscard]] inline Duration maxDuration() const;

    /**
     * @return The maximum total travel duration, across trips, that the
     *         vehicle servicing this route supports.
     */
    [[nodiscard]] inline Duration maxDrive() const;

    /**
     * @return The contracted end of shift past which work counts as overtime,
     *         or the maximum representable duration when unset.
     */
    [[nodiscard]] inline Duration overtimeStart() const;

    /**
     * @return The maximum whole-route distance, summed over every trip, that
     *         the vehicle servicing this route supports.
     */
    [[nodiscard]] inline Distance maxDistance() const;

    /**
     * @return The maximum distance of any single trip that the vehicle
     *         servicing this route supports. Independent of maxDistance().
     */
    [[nodiscard]] inline Distance maxDistancePerTrip() const;

    /**
     * @return Total time warp on this route, as the search prices it: clock
     *         overrun is not part of it, but the virtualBreaks() that would
     *         fix it lengthen duration() and can be late at the end depot.
     */
    [[nodiscard]] inline Duration timeWarp() const;

    /**
     * @return The part of timeWarp() that is an actual shift along the
     *         timeline, for deriving clock times. Excludes penalty-only
     *         terms folded into timeWarp() that do not move when the route
     *         starts or ends (today, net duration past maxDuration(), drive
     *         excess past maxDrive() and duty excess).
     */
    [[nodiscard]] inline Duration timelineTimeWarp() const;

    /**
     * @return The breaks this route still lacks, priced in duration() and
     *         timeWarp() until BreakRepair places real ones.
     */
    [[nodiscard]] inline size_t virtualBreaks() const;

    /**
     * @return The true drive and work clock overrun on this route, summed.
     *         Without a rest rule not part of timeWarp() (see
     *         virtualBreaks()); ex_vrp::Route counts it as time warp, apart
     *         as clockExcess() (drive) and workClockExcess(). Under a rest
     *         rule only what no break fixes, which totalDutyExcess() holds.
     */
    [[nodiscard]] inline Duration totalClockExcess() const;

    /**
     * @return Under a rest rule, what no pause PauseWalk places fixes: duty
     *         and driving past a period's limits, and clock overrun, such as
     *         a service longer than a period. Part of timeWarp(), as
     *         ex_vrp::Route counts it. Zero without a rest rule.
     */
    [[nodiscard]] inline Duration totalDutyExcess() const;

    /**
     * @return Under a rest rule, this route's breaks and rests in order, as
     *         its duration is priced with them; empty otherwise. Moves price
     *         them the same way, so writing the walk's own pauses onto the
     *         route (LocalSearch does when it hands a solution back) changes
     *         neither its cost nor where they fall.
     */
    [[nodiscard]] inline std::vector<Pause> const &pauses() const;

    /**
     * @return The location node ``idx`` takes in edge lookups: its own, or,
     *         for a break, that of the nearest non-break node before it.
     */
    [[nodiscard]] inline size_t location(size_t idx) const;

    /**
     * @return The location of node ``idx`` as of the last update(), break or
     *         not: ``(*this)[idx]->client()``, read off the route's own array
     *         instead of the node, which lives elsewhere in memory.
     */
    [[nodiscard, gnu::always_inline]] inline size_t visit(size_t idx) const
    {
        assert(!dirty && idx < visits.size());
        return visits[idx];
    }

    /**
     * @return The quantity node ``idx`` does itself: service for work (none
     *         on a break), plus the carries at the start and end depots.
     */
    template <ClockQuantity Quantity>
    [[nodiscard]] inline Duration clockAt(size_t idx) const;

    /**
     * @return Duration cost computed from DurationSegment only (without
     *         forbidden window corrections). Used for consistent delta
     *         evaluation in local search.
     */
    [[nodiscard]] inline Cost durationCostDS() const;

    /**
     * @return Time warp computed from DurationSegment only (without
     *         forbidden window corrections). Used for consistent delta
     *         evaluation in local search.
     */
    [[nodiscard]] inline Duration timeWarpDS() const;

    /**
     * @return Distance, penalty and DS-only duration cost together: what delta
     *         evaluation takes off for this route when it has no excess.
     */
    [[nodiscard]] inline Cost deltaBaseCost() const;

    /**
     * @return Whether this route carries excess load, excess distance or
     *         DS-only time warp, so that delta evaluation must price them.
     */
    [[nodiscard]] inline bool hasDeltaExcess() const;

    /**
     * @return How many times this route has been updated. Changes whenever
     *         its visits may have.
     */
    [[nodiscard]] inline size_t numUpdates() const;

#ifndef NDEBUG
    /**
     * @return Whether nodes were inserted or removed since the last
     *         ``update()``, so the statistics, ``numUpdates()`` among them,
     *         are stale. Debug builds only: use it inside ``assert``.
     */
    [[nodiscard]] bool isDirty() const { return dirty; }
#endif

    /**
     * @return The routing profile of the vehicle servicing this route.
     */
    [[nodiscard]] inline size_t profile() const;

    /**
     * @return Whether the vehicle servicing this route has forbidden windows.
     */
    [[nodiscard]] inline bool hasForbiddenWindows() const;

    /**
     * True if this route has no client visits, false otherwise.
     */
    [[nodiscard]] inline bool empty() const;

    /**
     * Number of clients and depots on this route.
     */
    [[nodiscard]] inline size_t size() const;

    /**
     * Number of clients in this route. Breaks are not clients: a route that
     * holds only breaks is empty().
     */
    [[nodiscard]] inline size_t numClients() const;

    /**
     * Number of breaks in this route.
     */
    [[nodiscard]] inline size_t numBreaks() const;

    /**
     * Whether goods of a shipment are on board between the node at ``idx`` and
     * the next one: its pickup is at or before ``idx``, its delivery after.
     * Cutting the route there, by a reload depot or a tail swap, would split
     * the shipment.
     */
    [[nodiscard]] inline bool carriesShipmentAfter(size_t idx) const;

    /**
     * Whether nodes ``[first, last]`` can move together without splitting a
     * shipment: every node in it whose partner is on a route has that partner
     * in it too. Always true without shipments.
     */
    [[nodiscard]] inline bool isShipmentClosed(size_t first, size_t last) const;

    /**
     * Whether nodes ``[first, last]`` can move to directly after the node at
     * ``after``, on this route and trip, with every pickup still before its
     * delivery. Halves whose partner moves along always are. Always true
     * without shipments.
     */
    [[nodiscard]] inline bool
    keepsShipmentOrder(size_t first, size_t last, size_t after) const;

    /**
     * Returns the number of start, end, and reload depots in this route.
     */
    [[nodiscard]] inline size_t numDepots() const;

    /**
     * Returns the number of trips in this route.
     */
    [[nodiscard]] inline size_t numTrips() const;

    /**
     * Returns the maximum number of allowed trips for this route.
     */
    [[nodiscard]] inline size_t maxTrips() const;

    /**
     * Returns an object that can be queried for data associated with the node
     * at idx.
     */
    [[nodiscard]] inline SegmentBetween at(size_t idx) const;

    /**
     * Returns an object that can be queried for data associated with the
     * segment starting at start.
     */
    [[nodiscard]] inline SegmentAfter after(size_t start) const;

    /**
     * Returns an object that can be queried for data associated with the
     * segment ending at end.
     */
    [[nodiscard]] inline SegmentBefore before(size_t end) const;

    /**
     * Returns an object that can be queried for data associated with the
     * segment between [start, end].
     */
    [[nodiscard]] inline SegmentBetween between(size_t start, size_t end) const;

    /**
     * @return This route's vehicle type.
     */
    [[nodiscard, gnu::always_inline]] inline size_t vehicleType() const;

    /**
     * Clears all clients on this route. After calling this method, ``empty()``
     * returns true.
     */
    void clear();

    /**
     * Reserves capacity for at least given ``size`` number of nodes (depots
     * and clients).
     */
    void reserve(size_t size);

    /**
     * Inserts the given node before index ``idx``. Assumes the given index is
     * valid. Depot nodes are copied into internal memory, but of client nodes
     * no ownership is taken.
     */
    void insert(size_t idx, Node *node);

    /**
     * Appends the given node pointer at the end of the route. Depot nodes are
     * copied into internal memory, but of client nodes no ownership is taken.
     */
    void push_back(Node *node);

    /**
     * Removes the node at ``idx`` from the route. Start and end depots cannot
     * be removed.
     */
    void remove(size_t idx);

    /**
     * Removes the node at ``idx``, and with it the delivery of its shipment if
     * the node is a pickup whose delivery is on this route: a delivery is
     * never visited without its pickup. Use this rather than remove() for any
     * client that may be a pickup.
     */
    void removeWithDependents(size_t idx);

    /**
     * Swaps the given nodes.
     */
    static void swap(Node *first, Node *second);

    /**
     * Updates this route. To be called after swapping nodes/changing the
     * solution.
     */
    void update();

    bool operator==(Route const &other) const;
    bool operator==(ex_vrp::Route const &other) const;

    Route(ProblemData const &data, size_t idx, size_t vehicleType);
    ~Route();
};

/**
 * Convenience method accessing the node directly before the argument.
 */
inline Route::Node *p(Route::Node *node)
{
    auto &route = *node->route();
    return route[node->idx() - 1];
}

inline Route::Node const *p(Route::Node const *node)
{
    auto const &route = *node->route();
    return route[node->idx() - 1];
}

/**
 * Convenience method accessing the node directly after the argument.
 */
inline Route::Node *n(Route::Node *node)
{
    auto &route = *node->route();
    return route[node->idx() + 1];
}

inline Route::Node const *n(Route::Node const *node)
{
    auto const &route = *node->route();
    return route[node->idx() + 1];
}

size_t Route::Node::client() const { return loc_; }

Route::Node *Route::Node::partner() const { return partner_; }

size_t Route::Node::idx() const { return idx_; }

size_t Route::Node::trip() const { return trip_; }

Route *Route::Node::route() const { return route_; }

bool Route::Node::isDepot() const
{
    return isStartDepot() || isEndDepot() || isReloadDepot();
}

bool Route::Node::isStartDepot() const
{
    return route_ && this == &route_->depots_[0];
}

bool Route::Node::isEndDepot() const
{
    return route_ && this == &route_->depots_[1];
}

bool Route::Node::isReloadDepot() const
{
    // clang-format off
    return route_
        && loc_ < route_->data.numDepots()
        && !isStartDepot()
        && !isEndDepot();
    // clang-format on
}

Route::SegmentAfter::SegmentAfter(Route const &route, size_t start)
    : route_(route), start(start)
{
    assert(start < route.size());
}

Route::SegmentBefore::SegmentBefore(Route const &route, size_t end)
    : route_(route), end(end)
{
    assert(end < route.size());
}

Route::SegmentBetween::SegmentBetween(Route const &route,
                                      size_t start,
                                      size_t end)
    : route_(route), start(start), end(end)
{
    assert(start <= end && end < route.size());

    // The segment must consist of a single trip only, possibly including the
    // depot that begins the next trip (and ends this one). So the difference
    // in trips is at most one.
    assert(route[end]->trip() - route[start]->trip() <= route[end]->isDepot());
}

template <bool WithBreaks>
Distance Route::SegmentAfter::distance([[maybe_unused]] size_t profile) const
{
    assert(profile == route_.profile());
    auto const firstReal = route_.realAt<WithBreaks>(start);
    return {route_.cumDist.back() - route_.cumDist[firstReal]};
}

TripDistance
Route::SegmentAfter::tripDistance([[maybe_unused]] size_t profile) const
{
    assert(profile == route_.profile());

    auto const last = route_.numTrips() - 1;
    auto const trip = route_.tripOf(start);
    auto const startDist = route_.cumDist[route_.realAt<true>(start)];

    if (trip == last)  // then the segment stays inside a single trip
        return {route_.cumDist.back() - startDist, 0, 0, false};

    return {route_.cumDist[route_.tripBounds_[trip + 1]] - startDist,
            route_.tripExcess_[last] - route_.tripExcess_[trip + 1],
            route_.cumDist.back() - route_.cumDist[route_.tripBounds_[last]],
            true};
}

Cost Route::SegmentAfter::penalty([[maybe_unused]] size_t profile,
                                  [[maybe_unused]] size_t vehicleType) const
{
    assert(profile == route_.profile());
    assert(vehicleType == route_.vehicleType());
    assert(start < route_.cumPenalty.size());
    return route_.cumPenalty.back() - route_.cumPenalty[start];
}

template <bool WithBreaks>
DurationSegment
Route::SegmentAfter::duration([[maybe_unused]] size_t profile,
                              [[maybe_unused]] size_t vehicleType) const
{
    assert(profile == route_.profile());
    assert(vehicleType == route_.vehicleType());
    return route_.durAfter[start];
}

BreakClocks
Route::SegmentAfter::clocks([[maybe_unused]] size_t profile,
                            [[maybe_unused]] BreakLimits limits) const
{
    assert(profile == route_.profile());
    assert(limits.drive == route_.vehicleType_.maxDriveBetweenBreaks);
    assert(limits.work == route_.vehicleType_.maxWorkBetweenBreaks);

    // Breaks from start up to the first non-break node sit on the leg into
    // this segment, and the segment counts from that node's own quantity.
    // Alone, the segment is a route of its own: its first stretches start
    // there, so the reset legs after it are walked rather than read.
    auto const firstReal = route_.nextReal_[start];
    auto first = route_.nodeClocks(firstReal);
    first.addLeadRun(firstReal - start, route_.holdsRest(start, firstReal));
    return route_.walkClocksAfter(first, firstReal);
}

BreakClocks Route::SegmentAfter::extendClocks(BreakClocks const &clocks,
                                              Duration edge,
                                              [[maybe_unused]] size_t profile,
                                              BreakLimits limits) const
{
    assert(profile == route_.profile());
    assert(limits.drive == route_.vehicleType_.maxDriveBetweenBreaks);
    assert(limits.work == route_.vehicleType_.maxWorkBetweenBreaks);

    auto const firstReal = route_.nextReal_[start];
    auto arrival = route_.nodeClocks(firstReal);
    arrival.addLeadRun(firstReal - start, route_.holdsRest(start, firstReal));
    auto const joined = BreakClocks::merge(clocks, edge, arrival, limits);
    return route_.walkClocksAfter(joined, firstReal);
}

LoadSegment const &Route::SegmentAfter::load(size_t dimension) const
{
    return route_.loadAfter[dimension][start];
}

template <bool WithBreaks>
Distance Route::SegmentBefore::distance([[maybe_unused]] size_t profile) const
{
    assert(profile == route_.profile());
    return route_.cumDist[end];
}

TripDistance
Route::SegmentBefore::tripDistance([[maybe_unused]] size_t profile) const
{
    assert(profile == route_.profile());

    auto const trip = route_.tripOf(end);

    if (trip == 0)  // then the segment stays inside a single trip
        return {route_.cumDist[end], 0, 0, false};

    return {route_.cumDist[route_.tripBounds_[1]],
            route_.tripExcess_[trip] - route_.tripExcess_[1],
            route_.cumDist[end] - route_.cumDist[route_.tripBounds_[trip]],
            true};
}

Cost Route::SegmentBefore::penalty([[maybe_unused]] size_t profile,
                                   [[maybe_unused]] size_t vehicleType) const
{
    assert(profile == route_.profile());
    assert(vehicleType == route_.vehicleType());
    // cumPenalty is an exclusive prefix of length nodes.size() + 1, so the
    // penalty of nodes [0, end] is cumPenalty[end + 1]. The +1 is load-bearing
    // and differs from cumDist, which is an inclusive prefix indexed directly.
    assert(end + 1 < route_.cumPenalty.size());
    return route_.cumPenalty[end + 1];
}

template <bool WithBreaks>
DurationSegment
Route::SegmentBefore::duration([[maybe_unused]] size_t profile,
                               [[maybe_unused]] size_t vehicleType) const
{
    assert(profile == route_.profile());
    assert(vehicleType == route_.vehicleType());
    return route_.durBefore[end];
}

BreakClocks
Route::SegmentBefore::clocks([[maybe_unused]] size_t profile,
                             [[maybe_unused]] BreakLimits limits) const
{
    assert(profile == route_.profile());
    assert(limits.drive == route_.vehicleType_.maxDriveBetweenBreaks);
    assert(limits.work == route_.vehicleType_.maxWorkBetweenBreaks);
    return {clockOver<ClockQuantity::Drive>(),
            clockOver<ClockQuantity::Work>()};
}

template <ClockQuantity Quantity>
DriveClock Route::SegmentBefore::clockOver() const
{
    // A break at end has cum and stretchOf_ equal to the non-break node before
    // it, so only trailRun differs: the breaks from that node up to end, which
    // sit on reset leg `inside + 1`. cum[0] holds the carry-in.
    auto const &prefix = route_.clockPrefix<Quantity>();
    auto const inside = route_.stretchOf_[end];
    auto const drive = prefix.cum[end];

    DriveClock clock = {.head = drive, .tail = drive, .resets = inside};

    if (route_.data.isBreak(route_.visits[end]))
    {
        auto const arrival = route_.resetBounds_[inside + 1];
        auto const legStart = arrival - route_.legBreaks_[inside + 1] - 1;
        clock.trailRun = end - legStart;
        clock.trailRest = route_.holdsRest(legStart + 1, end + 1);
    }

    if (inside > 0)
    {
        clock.head = prefix.close[1];
        clock.tail = drive - prefix.start[inside];
        clock.excess = prefix.excess[inside];
        clock.need = prefix.need[inside];
    }

    return clock;
}

LoadSegment const &Route::SegmentBefore::load(size_t dimension) const
{
    return route_.loadBefore[dimension][end];
}

Route const *Route::SegmentBefore::route() const { return &route_; }

template <bool WithBreaks> bool Route::SegmentBefore::hasLocation() const
{
    return true;
}

template <bool WithBreaks> size_t Route::SegmentBefore::first() const
{
    return route_.visits.front();
}

template <bool WithBreaks> size_t Route::SegmentBefore::last() const
{
    return route_.locAt<WithBreaks>(end);
}

size_t Route::SegmentBefore::size() const { return end + 1; }

size_t Route::SegmentBefore::numBreaks() const
{
    return route_.hasBreaks_ ? route_.cumBreaks_[end + 1] : 0;
}

bool Route::SegmentBefore::startsAtReloadDepot() const { return false; }
bool Route::SegmentBefore::endsAtReloadDepot() const
{
    return route_.hasReloads_ && route_.nodes[end]->isReloadDepot();
}

Route const *Route::SegmentAfter::route() const { return &route_; }

template <bool WithBreaks> bool Route::SegmentAfter::hasLocation() const
{
    return true;
}

template <bool WithBreaks> size_t Route::SegmentAfter::first() const
{
    return route_.visits[route_.realAt<WithBreaks>(start)];
}

template <bool WithBreaks> size_t Route::SegmentAfter::last() const
{
    return route_.visits.back();
}

size_t Route::SegmentAfter::size() const { return route_.size() - start; }

size_t Route::SegmentAfter::numBreaks() const
{
    return route_.hasBreaks_
               ? route_.cumBreaks_.back() - route_.cumBreaks_[start]
               : 0;
}

bool Route::SegmentAfter::startsAtReloadDepot() const
{
    return route_.hasReloads_ && route_.nodes[start]->isReloadDepot();
}
bool Route::SegmentAfter::endsAtReloadDepot() const { return false; }

Route const *Route::SegmentBetween::route() const { return &route_; }

template <bool WithBreaks> bool Route::SegmentBetween::hasLocation() const
{
    return route_.realAt<WithBreaks>(start) <= end;
}

template <bool WithBreaks> size_t Route::SegmentBetween::first() const
{
    assert(hasLocation());
    return route_.visits[route_.realAt<WithBreaks>(start)];
}

template <bool WithBreaks> size_t Route::SegmentBetween::last() const
{
    // With a non-break node in the segment, the nearest one at or before end
    // lies inside it, so the backward alias does not escape the segment.
    assert(hasLocation());
    return route_.locAt<WithBreaks>(end);
}

size_t Route::SegmentBetween::size() const { return end - start + 1; }

size_t Route::SegmentBetween::numBreaks() const
{
    return route_.hasBreaks_
               ? route_.cumBreaks_[end + 1] - route_.cumBreaks_[start]
               : 0;
}

bool Route::SegmentBetween::startsAtReloadDepot() const
{
    return route_.hasReloads_ && route_.nodes[start]->isReloadDepot();
}
bool Route::SegmentBetween::endsAtReloadDepot() const
{
    return route_.hasReloads_ && route_.nodes[end]->isReloadDepot();
}

template <bool WithBreaks>
Distance Route::SegmentBetween::distance(size_t profile) const
{
    if (!hasLocation<WithBreaks>())
        return 0;

    // Leading breaks are skipped: the edge into them belongs to whatever
    // precedes the segment, and is added by the Proposal fold.
    auto const firstReal = route_.realAt<WithBreaks>(start);

    if (profile != route_.profile())  // then we have to compute the distance
        return recomputeDistance<WithBreaks>(profile, firstReal);

    auto const startDist = route_.cumDist[firstReal];
    auto const endDist = route_.cumDist[end];

    assert(startDist <= endDist);
    return endDist - startDist;
}

template <bool WithBreaks>
Distance Route::SegmentBetween::recomputeDistance(size_t profile,
                                                  size_t firstReal) const
{
    auto const &mat = route_.data.distanceMatrix(profile);
    Distance distance = 0;

    for (size_t step = firstReal; step != end; ++step)
    {
        auto const from = route_.locAt<WithBreaks>(step);
        auto const to = route_.locAt<WithBreaks>(step + 1);
        assert(!route_.data.isBreak(from) && !route_.data.isBreak(to));
        distance += mat(from, to);
    }

    return distance;
}

TripDistance Route::SegmentBetween::tripDistance(size_t profile) const
{
    // A SegmentBetween is a single trip by construction -- at most it also
    // carries the depot that ends it, which is a boundary at the edge rather
    // than inside. So it never splits, and endsAtReloadDepot() is what tells
    // the fold that the trip closes here.
    return {distance(profile), 0, 0, false};
}

Cost Route::SegmentBetween::penalty(size_t profile, size_t vehicleType) const
{
    // SegmentBetween is the segment type that crosses routes, and therefore
    // profiles and vehicle types, so it is the one that must be able to
    // recompute. Note the inclusive bound: penalties are node-additive. A
    // vehicle type change only matters when some location is locked and the
    // type leaves its lock group, so an instance without locks, or a move
    // within a lock group, keeps the prefix-sum fast path across types.
    auto const lockChanges
        = route_.data.hasVehicleLocks() && vehicleType != route_.vehicleType()
          && route_.data.lockGroup(vehicleType)
                 != route_.data.lockGroup(route_.vehicleType());

    // Profiles that differ only in a depot row charge the same penalties, so
    // the prefix sums still hold across them.
    auto const penaltiesChange
        = profile != route_.profile()
          && !route_.data.samePenalties(profile, route_.profile());

    if (penaltiesChange || lockChanges)
        return recomputePenalty(profile, vehicleType);

    assert(start < route_.cumPenalty.size());
    assert(end + 1 < route_.cumPenalty.size());
    return route_.cumPenalty[end + 1] - route_.cumPenalty[start];
}

template <bool WithBreaks>
DurationSegment Route::SegmentBetween::duration(size_t profile,
                                                size_t vehicleType) const
{
    if (endsAtReloadDepot())
        return durationIntoReload<WithBreaks>(profile, vehicleType);

    return foldDuration<WithBreaks>(profile, vehicleType);
}

template <bool WithBreaks>
DurationSegment
Route::SegmentBetween::durationIntoReload(size_t profile,
                                          size_t vehicleType) const
{
    if (start == end)
        return {};

    SegmentBetween const upToDepot(route_, start, end - 1);
    auto const ds
        = upToDepot.template foldDuration<WithBreaks>(profile, vehicleType);

    if (!upToDepot.template hasLocation<WithBreaks>())
        return ds;

    auto const &mat = route_.data.durationMatrix(profile);
    auto const into
        = mat(upToDepot.template last<WithBreaks>(), route_.visits[end]);
    return DurationSegment::merge(into, ds, {});
}

template <bool WithBreaks>
DurationSegment Route::SegmentBetween::foldDuration(size_t profile,
                                                    size_t vehicleType) const
{
    auto const &mat = route_.data.durationMatrix(profile);

    // A short stretch without breaks is its own nodes and legs on any route,
    // breaks elsewhere or not: the one or few clients most operators move.
    auto const breakFree = numBreaks() == 0;
    auto const spanned = end - start + 1 >= MIN_SPANNED_NODES;
    if (WithBreaks && route_.hasBreaks_ && (!breakFree || spanned))
        return durationWithBreaks(profile, vehicleType);

    // On a route with breaks this fold travels to the breaks' own locations,
    // which the spans do not.
    if (!route_.hasBreaks_ && profile == route_.profile() && spanned)
        return route_.durationOver(start, end);

    auto durSegment = route_.durAt[start];
    for (size_t step = start; step != end; ++step)
        durSegment = DurationSegment::merge(
            breakFree ? route_.legInto(step + 1, profile)
                      : mat(route_.visits[step], route_.visits[step + 1]),
            durSegment,
            route_.durAt[step + 1]);

    return durSegment;
}

LoadSegment Route::SegmentBetween::load(size_t dimension) const
{
    if (route_.deliveriesOnly_[dimension])
    {
        auto const &cum = route_.cumDelivery_[dimension];
        auto const delivery = cum[end + 1] - cum[start];
        return {delivery, 0, delivery, 0};
    }

    auto const &loads = route_.loadAt[dimension];

    auto loadSegment = loads[start];
    for (size_t step = start; step != end; ++step)
        loadSegment = LoadSegment::merge(loadSegment, loads[step + 1]);

    return loadSegment;
}

bool Route::isFeasible() const
{
    assert(!dirty);
    return !hasExcessLoad() && !hasTimeWarp() && !hasExcessDistance();
}

bool Route::hasExcessLoad() const
{
    assert(!dirty);
    return std::any_of(excessLoad_.begin(),
                       excessLoad_.end(),
                       [](auto const excess) { return excess > 0; });
}

bool Route::hasExcessDistance() const
{
    assert(!dirty);
    return excessDistance() > 0;
}

bool Route::hasTimeWarp() const
{
    assert(!dirty);
    return timeWarp() > 0;
}

size_t Route::idx() const { return idx_; }

Route::Node *Route::operator[](size_t idx)
{
    assert(idx < nodes.size());
    return nodes[idx];
}

Route::Node const *Route::operator[](size_t idx) const
{
    assert(idx < nodes.size());
    return nodes[idx];
}

std::vector<Load> const &Route::load() const
{
    assert(!dirty);
    return load_;
}

std::vector<Load> const &Route::excessLoad() const
{
    assert(!dirty);
    return excessLoad_;
}

Distance Route::excessDistance() const
{
    assert(!dirty);
    return excessDistance_;
}

std::vector<Load> const &Route::capacity() const
{
    return vehicleType_.capacity;
}

std::vector<size_t> const &Route::loadedDimensions() const
{
    return loadedDimensions_;
}

size_t Route::startDepot() const { return vehicleType_.startDepot; }

size_t Route::endDepot() const { return vehicleType_.endDepot; }

Cost Route::fixedVehicleCost() const { return vehicleType_.fixedCost; }

Distance Route::distance() const
{
    assert(!dirty);
    return distance_;
}

template <bool WithBreaks> Route::Kept Route::kept(size_t from, size_t to) const
{
    assert(!dirty && from < to && to < visits.size());
    assert(WithBreaks || !hasBreaks_);

    // The prefix sums run over located nodes, a break counting as the one
    // before it, so cut at a break the tail would count the edge into it.
    auto const tail = realAt<WithBreaks>(to);
    return {cumDist[from] + (distance_ - cumDist[tail]),
            travelTo_[from] + (travel_ - travelTo_[tail]),
            clientService_ - (serviceTo_[tail - 1] - serviceTo_[from]),
            durBefore[from].durationFloor() + durAfter[tail].durationFloor(),
            locAt<WithBreaks>(from),
            visits[tail],
            tail};
}

Route::Kept Route::stretch(size_t first, size_t last) const
{
    assert(!dirty && 0 < first && first <= last);
    assert(!hasBreaks_ || cumBreaks_[last + 1] == cumBreaks_[first]);
    auto const travel = travelTo_[last] - travelTo_[first];
    auto const service = serviceTo_[last] - serviceTo_[first - 1];
    return {cumDist[last] - cumDist[first],
            travel,
            service,
            travel + service,
            visits[first],
            visits[last],
            last};
}

bool Route::mergesDuration() const
{
    assert(!dirty);
    return !hasBreaks_ && !hasReloads_ && !hasBreakRule_ && !hasRestRule_;
}

bool Route::capsDistance() const
{
    return maxDistance() != std::numeric_limits<Distance>::max()
           || maxDistancePerTrip() != std::numeric_limits<Distance>::max();
}

std::pair<Cost, Duration> Route::priceDuration(DurationSegment const &ds,
                                               Duration extra,
                                               Duration latestEnd) const
{
    auto const summary = summarise(ds, maxDuration(), extra, latestEnd);
    auto const overtime
        = vehicleType_.overtime(summary.endTime, summary.duration);
    auto const cost = unitDurationCost() * static_cast<Cost>(summary.duration)
                      + unitOvertimeCost() * static_cast<Cost>(overtime)
                      + vehicleType_.extendedDriveCost(ds.drive());
    // Drive excess is penalty-only, so it joins the time warp only after
    // endTime and overtime are derived above.
    return std::make_pair(cost, summary.timeWarp + ds.driveExcess(maxDrive()));
}

bool Route::floorsProposals() const
{
    assert(!dirty);
    return !hasDeltaExcess_ && !((hasRestRule_ || hasBreakRule_) && hasReloads_)
           && !(hasRestRule_ && hasBreaks_);
}

bool Route::floorsByLocation() const
{
    return floorsProposals() && !hasBreaks_ && (!hasBreakRule_ || hasRestRule_);
}

Cost Route::distanceCost() const
{
    assert(!dirty);
    return distanceCost_;
}

Cost Route::penaltyCost() const
{
    assert(!dirty);
    return penaltyCost_;
}

bool Route::mayTransferTo(size_t profile) const
{
    assert(!dirty);
    assert(profile < transferableProfiles_.size());
    return transferableProfiles_[profile];
}

Cost Route::unitDistanceCost() const { return vehicleType_.unitDistanceCost; }

bool Route::hasDistanceCost() const
{
    // Every distance constraint must be named here. This gates whether
    // CostEvaluator::deltaCost prices distance at all, so a cap missing from
    // this disjunction is a cap local search never sees: it will create and
    // worsen violations for free. That is the bug fixed for overtime in
    // v0.8.0, and max_distance_per_trip is exposed to it in the most likely
    // configuration of all -- a per-trip cap with max_distance left unset.
    return unitDistanceCost() != 0
           || maxDistance() != std::numeric_limits<Distance>::max()
           || maxDistancePerTrip() != std::numeric_limits<Distance>::max();
}

Duration Route::duration() const
{
    assert(!dirty);
    return duration_;
}

Duration Route::overtime() const
{
    assert(!dirty);
    return overtime_;
}

Cost Route::durationCost() const
{
    assert(!dirty);
    return durationCost_;
}

Cost Route::reloadCost() const
{
    assert(!dirty);
    return reloadCost_;
}

Cost Route::unitDurationCost() const { return vehicleType_.unitDurationCost; }

Cost Route::unitOvertimeCost() const { return vehicleType_.unitOvertimeCost; }

bool Route::hasDurationCost() const { return hasDurationCost_; }

bool Route::hasDurationBound() const { return hasDurationBound_; }

bool Route::hasReloads() const { return hasReloads_; }

Duration Route::travel() const { return travel_; }

Duration Route::clientService() const { return clientService_; }

Duration Route::travelTo(size_t idx) const { return travelTo_[idx]; }

Duration Route::clientServiceTo(size_t idx) const { return serviceTo_[idx]; }

Duration Route::shiftDuration() const { return vehicleType_.shiftDuration; }

ProblemData::VehicleType const &Route::vehicleTypeData() const
{
    return vehicleType_;
}

Duration Route::maxDuration() const { return vehicleType_.maxDuration; }

Duration Route::maxDrive() const { return vehicleType_.maxDrive; }

size_t Route::numResets() const
{
    assert(resetBounds_.size() >= 2);
    return resetBounds_.size() - 2;
}

template <ClockQuantity Quantity> Duration Route::clockAt(size_t idx) const
{
    if constexpr (Quantity == ClockQuantity::Drive)
        return idx == 0 ? vehicleType_.driveCarryIn : 0;
    else
    {
        if (idx == 0)
            return vehicleType_.workCarryIn;

        if (idx == nodes.size() - 1)
            return vehicleType_.workAfterEnd;

        auto const loc = visits[idx];
        if (loc < data.numDepots())  // reload depot
            return static_cast<ProblemData::Depot const &>(data.location(loc))
                .serviceDuration;

        ProblemData::Client const &client = data.location(loc);
        return client.serviceDuration;  // zero for a break (see Client)
    }
}

BreakClocks Route::nodeClocks(size_t idx) const
{
    return BreakClocks::node(clockAt<ClockQuantity::Drive>(idx),
                             clockAt<ClockQuantity::Work>(idx));
}

BreakClocks Route::foldClocks(size_t start,
                              size_t end,
                              size_t profile,
                              BreakLimits limits) const
{
    // Breaks before the first non-break node sit on the leg into the segment,
    // and breaks after the last on the leg out of it: the fold only counts
    // them, as leadRun and trailRun.
    BreakClocks clocks;
    auto const firstReal = nextReal_[start];
    if (firstReal > end)
    {
        auto const rest = holdsRest(start, end + 1);
        clocks.addLeadRun(end - start + 1, rest);
        clocks.addTrailRun(end - start + 1, rest);
        return clocks;
    }

    clocks = nodeClocks(firstReal);
    clocks.addLeadRun(firstReal - start, holdsRest(start, firstReal));
    return foldOn(clocks, firstReal, end, profile, limits);
}

BreakClocks Route::extendFold(BreakClocks const &clocks,
                              Duration edge,
                              size_t start,
                              size_t end,
                              size_t profile,
                              BreakLimits limits) const
{
    auto const firstReal = nextReal_[start];
    assert(firstReal <= end);

    auto arrival = nodeClocks(firstReal);
    arrival.addLeadRun(firstReal - start, holdsRest(start, firstReal));
    auto const joined = BreakClocks::merge(clocks, edge, arrival, limits);

    // The prefix structures hold this route's own profile and limits, and
    // exist only under its break rule.
    auto const ownLimits = vehicleType_.breakLimits();
    if (profile == this->profile() && vehicleType_.hasBreakRule()
        && limits.drive == ownLimits.drive && limits.work == ownLimits.work)
        return walkClocksBetween(joined, firstReal, end);

    return foldOn(joined, firstReal, end, profile, limits);
}

BreakClocks
Route::walkClocksBetween(BreakClocks clocks, size_t pos, size_t end) const
{
    auto const limits = vehicleType_.breakLimits();
    auto const &drive = clockPrefix<ClockQuantity::Drive>();
    auto const &work = clockPrefix<ClockQuantity::Work>();
    auto const numResets = this->numResets();

    auto const extend = [](DriveClock &clock, Duration quantity)
    {
        clock.tail += quantity;
        if (clock.resets == 0)
            clock.head += quantity;
    };

    auto r = stretchOf_[pos] + 1;
    for (; r <= numResets && resetBounds_[r] <= end; ++r)
    {
        // As in walkClocksAfter(): the leg leaves the non-break node before
        // its breaks, and its travel is the last edge.
        auto const idx = resetBounds_[r];
        auto const legStart = idx - legBreaks_[r] - 1;
        auto const arrival = nodeClocks(idx);
        auto const edge
            = drive.cum[idx] - drive.cum[idx - 1] - arrival.drive.head;

        extend(clocks.drive, drive.cum[legStart] - drive.cum[pos]);
        extend(clocks.work, work.cum[legStart] - work.cum[pos]);
        clocks.addTrailRun(legBreaks_[r], legRests_[r]);
        clocks = BreakClocks::merge(clocks, edge, arrival, limits);
        pos = idx;
    }

    // The next reset leg ends past the segment, so the segment ends inside
    // it: on its real nodes, or on breaks waiting for the leg's travel.
    auto const lastReal
        = legBreaks_[r] > 0 ? std::min(end, resetBounds_[r] - legBreaks_[r] - 1)
                            : end;

    extend(clocks.drive, drive.cum[lastReal] - drive.cum[pos]);
    extend(clocks.work, work.cum[lastReal] - work.cum[pos]);
    clocks.addTrailRun(end - lastReal, holdsRest(lastReal + 1, end + 1));
    return clocks;
}

BreakClocks Route::foldOn(BreakClocks clocks,
                          size_t pos,
                          size_t end,
                          size_t profile,
                          BreakLimits limits) const
{
    for (size_t idx = pos + 1; idx <= end; ++idx)
    {
        if (data.isBreak(visits[idx]))
            clocks.addTrailRun(1, data.isRest(visits[idx]));
        else
            clocks = BreakClocks::merge(
                clocks, legInto(idx, profile), nodeClocks(idx), limits);
    }

    return clocks;
}

BreakClocks Route::walkClocksAfter(BreakClocks clocks, size_t pos) const
{
    auto const limits = vehicleType_.breakLimits();
    auto const &drive = clockPrefix<ClockQuantity::Drive>();
    auto const &work = clockPrefix<ClockQuantity::Work>();
    auto const numResets = this->numResets();

    auto const extend = [](DriveClock &clock, Duration quantity)
    {
        clock.tail += quantity;
        if (clock.resets == 0)
            clock.head += quantity;
    };

    // A stretch decides everything after it, so once both are this route's
    // own from reset leg r on, the rest of the route is too.
    auto const jump
        = [numResets](DriveClock &clock, ClockPrefix const &prefix, size_t r)
    {
        clock.excess += prefix.excess[numResets] - prefix.excess[r];
        clock.need += prefix.need[numResets] - prefix.need[r];
        clock.resets += numResets - r;
        clock.tail = prefix.cum.back() - prefix.start[numResets];
    };

    for (auto r = stretchOf_[pos] + 1; r <= numResets; ++r)
    {
        // Breaks alias to the node before them, so the leg leaves the
        // non-break node before its breaks, and its travel is the last edge.
        auto const idx = resetBounds_[r];
        auto const legStart = idx - legBreaks_[r] - 1;
        auto const arrival = nodeClocks(idx);
        auto const edge
            = drive.cum[idx] - drive.cum[idx - 1] - arrival.drive.head;

        extend(clocks.drive, drive.cum[legStart] - drive.cum[pos]);
        extend(clocks.work, work.cum[legStart] - work.cum[pos]);
        clocks.addTrailRun(legBreaks_[r], legRests_[r]);
        clocks = BreakClocks::merge(clocks, edge, arrival, limits);
        pos = idx;

        if (clocks.drive.tail == drive.cum[idx] - drive.start[r]
            && clocks.work.tail == work.cum[idx] - work.start[r])
        {
            jump(clocks.drive, drive, r);
            jump(clocks.work, work, r);
            return clocks;
        }
    }

    extend(clocks.drive, drive.cum.back() - drive.cum[pos]);
    extend(clocks.work, work.cum.back() - work.cum[pos]);
    return clocks;
}

BreakClocks Route::wholeClocks() const
{
    if (!vehicleType_.hasBreakRule() || empty())
        return {};  // as Proposal::clocks(), which skips empty routes

    auto const last = SegmentBefore(*this, nodes.size() - 1);
    return last.clocks(profile(), vehicleType_.breakLimits());
}

Duration Route::overtimeStart() const { return vehicleType_.overtimeStart; }

Distance Route::maxDistance() const { return vehicleType_.maxDistance; }

Distance Route::maxDistancePerTrip() const
{
    return vehicleType_.maxDistancePerTrip;
}

size_t Route::tripOf(size_t idx) const
{
    return std::min(nodes[idx]->trip(), numTrips() - 1);
}

Duration Route::timeWarp() const
{
    assert(!dirty);
    return timeWarp_;
}

Duration Route::timelineTimeWarp() const
{
    assert(!dirty);
    return timeWarp_ - durationExcess_ - driveExcess_ - totalDutyExcess_;
}

size_t Route::virtualBreaks() const
{
    assert(!dirty);
    return virtualBreaks_;
}

Duration Route::totalClockExcess() const
{
    assert(!dirty);
    return totalClockExcess_;
}

Duration Route::totalDutyExcess() const
{
    assert(!dirty);
    return totalDutyExcess_;
}

std::vector<Route::Pause> const &Route::pauses() const
{
    assert(!dirty);
    return pauses_;
}

size_t Route::location(size_t idx) const
{
    assert(!dirty);
    assert(idx < visits.size());
    return locAt<true>(idx);
}

Cost Route::durationCostDS() const
{
    assert(!dirty);
    return durationCostDS_;
}

Duration Route::timeWarpDS() const
{
    assert(!dirty);
    return timeWarpDS_;
}

Cost Route::deltaBaseCost() const
{
    assert(!dirty);
    return deltaBaseCost_;
}

bool Route::hasDeltaExcess() const
{
    assert(!dirty);
    return hasDeltaExcess_;
}

size_t Route::numUpdates() const { return numUpdates_; }

size_t Route::profile() const { return vehicleType_.profile; }

size_t Route::vehicleType() const
{
    auto const &vehicleTypes = data.vehicleTypes();
    return std::distance(&vehicleTypes[0], &vehicleType_);
}

bool Route::hasForbiddenWindows() const
{
    return !vehicleType_.forbiddenWindows.empty();
}

bool Route::empty() const { return numClients() == 0; }

size_t Route::size() const { return nodes.size(); }

size_t Route::numClients() const
{
    assert(numClients_ == size() - numDepots() - numBreaks_);
    return numClients_;
}

size_t Route::numBreaks() const { return numBreaks_; }

bool Route::carriesShipmentAfter(size_t idx) const
{
    assert(!dirty);
    return data.hasShipments() && openShipments_[idx] > 0;
}

bool Route::isShipmentClosed(size_t first, size_t last) const
{
    return !data.hasShipments() || isShipmentClosedSlow(first, last);
}

bool Route::keepsShipmentOrder(size_t first, size_t last, size_t after) const
{
    return !data.hasShipments() || keepsShipmentOrderSlow(first, last, after);
}

size_t Route::numDepots() const { return depots_.size(); }

size_t Route::numTrips() const { return depots_.size() - 1; }

size_t Route::maxTrips() const { return vehicleType_.maxTrips(); }

Route::SegmentBetween Route::at(size_t idx) const
{
    assert(!dirty);
    return {*this, idx, idx};
}

Route::SegmentAfter Route::after(size_t start) const
{
    assert(!dirty);
    return {*this, start};
}

Route::SegmentBefore Route::before(size_t end) const
{
    assert(!dirty);
    return {*this, end};
}

Route::SegmentBetween Route::between(size_t start, size_t end) const
{
    assert(!dirty);
    return {*this, start, end};
}

template <typename Features, Segment... Segments>
Route::BasicProposal<Features, Segments...>::BasicProposal(
    Segments &&...segments)
    : segments_(std::forward<Segments>(segments)...)
{
    static_assert(sizeof...(Segments) > 0, "Proposal cannot be empty.");

    // Empty if the proposal holds only the start and end depot, and breaks:
    // those are placed for clients, so without clients they go too.
    size_t numBreaks = 0;
    if constexpr (Features::inlineBreaks)
        numBreaks = sumBreaks();
    else if constexpr (!Features::breakFree)
        numBreaks = route()->data.hasBreaks() ? countBreaks() : 0;

    empty_ = size() - numBreaks == 2;
    withBreaks_ = numBreaks > 0;

    [[maybe_unused]] auto &&first = std::get<0>(segments_);
    [[maybe_unused]] auto &&last = std::get<sizeof...(Segments) - 1>(segments_);
    assert(first.route() == last.route());  // must start and end at same route

    [[maybe_unused]] auto const *route = this->route();
    assert(first.first() == route->startDepot());  // must start at route start
    assert(last.last() == route->endDepot());      // must end at route end
}

template <typename Features, Segment... Segments>
size_t Route::BasicProposal<Features, Segments...>::size() const
{
    return std::apply([](auto &&...args) { return (args.size() + ...); },
                      segments_);
}

template <typename Features, Segment... Segments>
size_t Route::BasicProposal<Features, Segments...>::countBreaks() const
{
    return sumBreaks();
}

template <typename Features, Segment... Segments>
size_t Route::BasicProposal<Features, Segments...>::sumBreaks() const
{
    return [&]<size_t... Idx>(std::index_sequence<Idx...>)
               __attribute__((always_inline))
    {
        return (std::get<Idx>(segments_).numBreaks() + ...);
    }(std::index_sequence_for<Segments...>{});
}

template <typename Features, Segment... Segments>
Route const *Route::BasicProposal<Features, Segments...>::route() const
{
    return std::get<0>(segments_).route();
}

template <typename Features, Segment... Segments>
std::pair<Cost, Distance>
Route::BasicProposal<Features, Segments...>::distance() const
{
    if (empty())
        return std::make_pair(0, 0);

    if constexpr (Features::breakFree)
        return foldDistance<false>();
    else if constexpr (Features::inlineBreaks)
        return withBreaks_ ? foldDistance<true>() : foldDistance<false>();
    else
        return withBreaks_ ? distanceWithBreaks() : foldDistance<false>();
}

template <typename Features, Segment... Segments>
std::pair<Cost, Distance>
Route::BasicProposal<Features, Segments...>::distanceWithBreaks() const
{
    return foldDistance<true>();
}

template <typename Features, Segment... Segments>
template <bool WithBreaks>
std::pair<Cost, Distance>
Route::BasicProposal<Features, Segments...>::foldDistance() const
{
    auto const &data = route()->data;
    auto const unitDistanceCost = route()->unitDistanceCost();
    auto const maxDistance = route()->maxDistance();
    auto const profile = route()->profile();
    auto const &matrix = data.distanceMatrix(profile);
    auto const &durations = data.durationMatrix(profile);

    auto const fn = [&](auto &&segment, auto &&...args)
    {
        auto distance = segment.template distance<WithBreaks>(profile);
        auto last = segment.template last<WithBreaks>();

        auto const merge = [&](auto const &self, auto &&other, auto &&...args)
        {
            // A segment of only breaks has no distance and no location, so
            // the edge runs from `last` straight to the next located segment.
            if (other.template hasLocation<WithBreaks>())
            {
                auto const first = other.template first<WithBreaks>();
                assert(!data.isBreak(last) && !data.isBreak(first));

                // The duration floor and fold read the same edge next, from a
                // matrix as large and as cold as this one.
                __builtin_prefetch(durations.row(last) + first);
                distance += matrix(last, first)
                            + other.template distance<WithBreaks>(profile);
                last = other.template last<WithBreaks>();
            }

            if constexpr (sizeof...(args) != 0)
                self(self, std::forward<decltype(args)>(args)...);
        };

        merge(merge, std::forward<decltype(args)>(args)...);

        auto const excess = std::max<Distance>(distance - maxDistance, 0);
        auto const cost = unitDistanceCost * static_cast<Cost>(distance);
        return std::make_pair(cost, excess);
    };

    return std::apply(fn, segments_);
}

template <typename Features, Segment... Segments>
Distance Route::BasicProposal<Features, Segments...>::tripExcessDistance() const
{
    // Checked before empty(), which folds size() over the whole segment pack.
    // hasDistanceCost() is true for anyone paying per unit of distance, so
    // deltaCost reaches this on every evaluation, and for every model that
    // leaves the cap unset the answer is a single load and compare away.
    if (route()->maxDistancePerTrip() == std::numeric_limits<Distance>::max())
        return 0;

    return foldTripExcessDistance();
}

template <typename Features, Segment... Segments>
Distance
Route::BasicProposal<Features, Segments...>::foldTripExcessDistance() const
{
    if (empty())
        return 0;

    auto const maxPerTrip = route()->maxDistancePerTrip();
    auto const &data = route()->data;
    auto const profile = route()->profile();
    auto const &matrix = data.distanceMatrix(profile);

    auto const clip = [&](Distance distance)
    { return std::max<Distance>(distance - maxPerTrip, 0); };

    auto const fn = [&](auto &&segment, auto &&...args)
    {
        // `head` is the first trip and `tail` the one still open at the right
        // edge; before the first boundary is seen the two are the same trip
        // and only `head` is used. Both stay unclipped until the fold ends,
        // because either can still grow when the next segment is appended.
        auto acc = segment.tripDistance(profile);

        auto const close = [&]  // the open trip ends here
        {
            if (acc.split)
                acc.excess += clip(acc.tail);

            acc.split = true;
            acc.tail = 0;
        };

        auto const extend = [&](Distance distance)
        { (acc.split ? acc.tail : acc.head) += distance; };

        auto const append = [&](TripDistance const &next)
        {
            extend(next.head);

            if (!next.split)
                return;

            close();  // `next`'s first boundary closes the open trip
            acc.excess += next.excess;
            acc.tail = next.tail;
        };

        auto last = segment.last();
        if (segment.endsAtReloadDepot())
            close();

        auto const merge = [&](auto const &self, auto &&other, auto &&...args)
        {
            // The edge into a reload depot is the closing leg of the trip that
            // ends there, not the opening leg of the next one, so it is added
            // before the boundary closes. This matches update(), where trip t
            // measures cumDist[bounds[t + 1]] - cumDist[bounds[t]] and so
            // carries its own arrival edge. A segment of only breaks adds
            // nothing and cannot hold a boundary, so `last` carries through.
            if (other.hasLocation())
            {
                assert(!data.isBreak(last) && !data.isBreak(other.first()));
                extend(matrix(last, other.first()));

                if (other.startsAtReloadDepot())
                    close();

                append(other.tripDistance(profile));
                last = other.last();
            }

            if constexpr (sizeof...(args) != 0)
            {
                // Only when the segment is more than the depot itself, which
                // already closed the trip above. Mirrors Proposal::excessLoad.
                if (other.endsAtReloadDepot() && other.size() > 1)
                    close();

                self(self, std::forward<decltype(args)>(args)...);
            }
        };

        merge(merge, std::forward<decltype(args)>(args)...);

        return acc.excess + clip(acc.head) + (acc.split ? clip(acc.tail) : 0);
    };

    return std::apply(fn, segments_);
}

template <typename Features, Segment... Segments>
Cost Route::BasicProposal<Features, Segments...>::penalty() const
{
    if (!route()->data.hasPenaltyChannel() || empty())
        return 0;

    auto const profile = route()->profile();
    auto const vehicleType = route()->vehicleType();

    // Penalties and locks are node-additive, so unlike distance there is no
    // cross-edge term between consecutive segments and this is a plain fold.
    // Folded over indices rather than through std::apply, whose invoke GCC
    // keeps out of line once the segments' penalty() inline into the fold.
    return [&]<size_t... Idx>(std::index_sequence<Idx...>)
               __attribute__((always_inline))
    {
        return (std::get<Idx>(segments_).penalty(profile, vehicleType) + ...);
    }(std::index_sequence_for<Segments...>{});
}

template <typename Features, Segment... Segments>
std::pair<Cost, Duration>
Route::BasicProposal<Features, Segments...>::duration() const
{
    return duration([](Cost, Duration) { return false; });
}

template <typename Features, Segment... Segments>
template <typename Prune>
std::pair<Cost, Duration>
Route::BasicProposal<Features, Segments...>::duration(Prune const &prune) const
{
    if (empty())
        return std::make_pair(0, 0);

    if constexpr (Features::breakFree)
        return foldDuration<false>(prune);

    // A break rule prices the breaks a route lacks, so it takes the break
    // fold too, even without a break in any segment.
    if (!withBreaks_ && !route()->hasBreakRule_)
        return foldDuration<false>(prune);

    if constexpr (Features::inlineBreaks)
        return foldDuration<true>(prune);
    else
        return durationWithBreaks(prune);
}

template <typename Features, Segment... Segments>
template <typename Prune>
std::pair<Cost, Duration>
Route::BasicProposal<Features, Segments...>::durationWithBreaks(
    Prune const &prune) const
{
    return foldDuration<true>(prune);
}

template <typename Features, Segment... Segments>
template <bool WithBreaks, typename Prune>
std::pair<Cost, Duration>
Route::BasicProposal<Features, Segments...>::foldDuration(
    [[maybe_unused]] Prune const &prune) const
{
    auto const &data = route()->data;
    auto const &vehType = route()->vehicleTypeData();
    auto const profile = route()->profile();
    auto const vehicleType = route()->vehicleType();
    auto const &matrix = data.durationMatrix(profile);

    // Finalising is expensive with duration segments. However, finaliseFront is
    // significantly less expensive than finaliseBack. To use it, we iterate the
    // segments in reverse (right to left, rather than default left to right).
    auto const fn = [&](auto &&segment, auto &&...args)
    {
        auto ds = segment.template duration<WithBreaks>(profile, vehicleType);
        auto first = segment.template first<WithBreaks>();

        if (segment.startsAtReloadDepot())
            ds = ds.finaliseFront();

        [[maybe_unused]] std::array<ProposalWalk::Ahead, sizeof...(Segments)>
            ahead;
        auto const merge = [&](auto const &self, auto &&other, auto &&...args)
        {
            // A segment of only breaks has no edge and cannot end at a reload
            // depot, so it merges in directly and `first` carries through to
            // the next located segment on the left.
            auto const hasLocation = other.template hasLocation<WithBreaks>();
            assert(!hasLocation
                   || (!data.isBreak(other.template last<WithBreaks>())
                       && !data.isBreak(first)));
            Duration edgeDur
                = hasLocation ? matrix(other.template last<WithBreaks>(), first)
                              : 0;

            if (other.endsAtReloadDepot())
            {
                // Travel to the reload depot and finalise there, so a release
                // time on ds holds the vehicle at the depot before its service
                // starts. No segment ending at a reload depot holds the
                // depot's service or window: they open the trip after it.
                ProblemData::Depot const &depot
                    = data.location(other.template last<WithBreaks>());
                ds = DurationSegment::merge(
                         edgeDur, DurationSegment::reload(depot), ds)
                         .finaliseFront();
                edgeDur = 0;  // we are already there!
            }

            // The proposal past this segment, which `args` precede, bounds it
            // from below once the pause walk has walked this far.
            if constexpr (WithBreaks)
                if (route()->hasRestRule_ && hasLocation
                    && !other.endsAtReloadDepot())
                    ahead[sizeof...(args)] = {ds, edgeDur, true};

            ds = DurationSegment::merge(
                edgeDur,
                other.template duration<WithBreaks>(profile, vehicleType),
                ds);
            if (hasLocation)
                first = other.template first<WithBreaks>();

            if constexpr (sizeof...(args) != 0)
            {
                if (other.startsAtReloadDepot() && other.size() > 1)
                    // Only when the segment contains more than just the depot.
                    // Checking for size speeds up the common case of a reload
                    // depot insertion.
                    ds = ds.finaliseFront();

                self(self, std::forward<decltype(args)>(args)...);
            }
        };

        merge(merge, std::forward<decltype(args)>(args)...);

        // Missing breaks only exist under a break rule, which duration()
        // sends to the WithBreaks fold; without one they are known to be
        // none. Pricing them only lengthens the route and its time warp, so
        // the route without them bounds the cost from below: duration cost,
        // overtime when it counts duration, the drive cost and time warp. A
        // move that bound rules out needs neither clocks nor pauses folded.
        Duration extra = 0;
        Duration latestEnd = 0;
        if constexpr (WithBreaks)
        {
            auto const bound = route()->durationBound(ds, 0, 0);
            if (prune(bound.first, bound.second))
                return bound;

            // Under a rest rule the walk places every break and rest, so
            // none is missing: the bound above holds, as pauses only lengthen
            // the route and its time warp.
            if (route()->hasRestRule_)
                return walkPauses(prune, ahead.data());

            extra = static_cast<Duration>(missingBreaks())
                    * vehType.breakDuration;
            latestEnd = extra > 0 ? route()->durAt.back().startLate() : 0;
        }

        return route()->priceDuration(ds, extra, latestEnd);
    };

    return std::apply(fn, detail::reverse(segments_));
}

// On its own route the segment's duration segment is what the proposal fold
// merges, waiting and breaks included; elsewhere only its service is certain.
Duration Route::SegmentAfter::floorDuration(Route const *proposed) const
{
    if (proposed == &route_)
        return route_.durAfter[start].durationFloor();

    return route_.clientService_
           - (start == 0 ? Duration(0) : route_.serviceTo_[start - 1]);
}

Duration Route::SegmentBefore::floorDuration(Route const *proposed) const
{
    if (proposed == &route_)
        return route_.durBefore[end].durationFloor();

    return route_.serviceTo_[end];
}

// Travel over the segment's edges, its clients' service, and its breaks and
// rests at the least they last on the proposed route's vehicle type.
Duration Route::SegmentBetween::floorDuration(Route const *proposed) const
{
    auto const pauses
        = static_cast<Duration>(numBreaks()) * proposed->pauseFloor_;
    if (!hasLocation<true>())  // only breaks, which are no clients
        return pauses;

    auto const service
        = route_.serviceTo_[end]
          - (start == 0 ? Duration(0) : route_.serviceTo_[start - 1]);
    if (proposed->profile() != route_.profile())
        return service + pauses;

    auto const firstReal = route_.realAt<true>(start);
    return route_.travelTo_[end] - route_.travelTo_[firstReal] + service
           + pauses;
}

template <typename Features, Segment... Segments>
Cost Route::BasicProposal<Features, Segments...>::durationFloorCost() const
{
    auto const *route = this->route();
    if (!route->hasDurationBound_ || empty())
        return 0;

    auto const floor = [&]
    {
        if constexpr (Features::breakFree)
            return foldFloor<false>();
        else if constexpr (Features::inlineBreaks)
            return withBreaks_ ? foldFloor<true>() : foldFloor<false>();
        else
            return withBreaks_ ? foldFloorWithBreaks() : foldFloor<false>();
    }();
    return route->unitDurationCost() * static_cast<Cost>(floor);
}

template <typename Features, Segment... Segments>
Duration
Route::BasicProposal<Features, Segments...>::foldFloorWithBreaks() const
{
    return foldFloor<true>();
}

template <typename Features, Segment... Segments>
template <bool WithBreaks>
Duration Route::BasicProposal<Features, Segments...>::foldFloor() const
{
    auto const *proposed = route();
    auto const &matrix = proposed->data.durationMatrix(proposed->profile());

    auto const own = [&](auto const &segment) -> Duration
    {
        if constexpr (requires { segment.floorDuration(proposed); })
            return segment.floorDuration(proposed);
        else
            return 0;
    };

    // The edges foldDuration() travels: from each located segment's last
    // node to the next located segment's first.
    auto const fn = [&](auto &&segment, auto &&...args)
    {
        Duration total = own(segment);
        auto last = segment.template last<WithBreaks>();

        auto const merge = [&](auto const &self, auto &&other, auto &&...args)
        {
            if (other.template hasLocation<WithBreaks>())
            {
                total += matrix(last, other.template first<WithBreaks>());
                last = other.template last<WithBreaks>();
            }

            total += own(other);

            if constexpr (sizeof...(args) != 0)
                self(self, std::forward<decltype(args)>(args)...);
        };

        merge(merge, std::forward<decltype(args)>(args)...);
        return total;
    };

    return std::apply(fn, segments_);
}

template <typename Features, Segment... Segments>
template <typename Prune>
std::pair<Cost, Duration>
Route::BasicProposal<Features, Segments...>::walkPauses(
    Prune const &prune, ProposalWalk::Ahead const *ahead) const
{
    ProposalWalk::Prune const erased{
        &prune,
        [](void const *erasedPrune, Cost cost, Duration timeWarp)
        { return (*static_cast<Prune const *>(erasedPrune))(cost, timeWarp); }};
    ProposalWalk walk(*route(), erased, ahead);

    std::apply(
        [&](auto const &...segments)
        {
            size_t index = 0;
            auto const step = [&](auto const &segment)
            {
                walk.setSegment(index, index + 1 == sizeof...(segments));
                ++index;
                if (!walk.stopped())
                    segment.walk(walk);
            };

            (step(segments), ...);
        },
        segments_);

    return walk.cost();
}

template <typename Features, Segment... Segments>
Duration Route::BasicProposal<Features, Segments...>::clockOverrun() const
{
    return clocks().overrun(route()->vehicleTypeData().breakLimits());
}

template <typename Features, Segment... Segments>
size_t Route::BasicProposal<Features, Segments...>::missingBreaks() const
{
    auto const &vehType = route()->vehicleTypeData();
    if (!vehType.hasBreakRule())  // models without one pay a load and compare
        return 0;

    return missingBreaksUnderRule(vehType);
}

template <typename Features, Segment... Segments>
size_t Route::BasicProposal<Features, Segments...>::missingBreaksUnderRule(
    ProblemData::VehicleType const &vehType) const
{
    return clocks().missing(vehType.breakLimits());
}

template <typename Features, Segment... Segments>
BreakClocks Route::BasicProposal<Features, Segments...>::clocks() const
{
    // Checked first, as in tripExcessDistance(): models without a break rule
    // pay one load and compare.
    auto const &vehType = route()->vehicleTypeData();
    if (!vehType.hasBreakRule())
        return {};

    if (empty())
        return {};

    auto const &data = route()->data;
    auto const profile = route()->profile();
    auto const limits = vehType.breakLimits();
    auto const &matrix = data.durationMatrix(profile);

    // The carries come in with the first and last segments, which are the
    // route's own start and end (see Route::clockAt()).
    auto const fn = [&](auto &&segment, auto &&...args)
    {
        assert(segment.hasLocation());  // starts at the start depot
        auto clocks = segment.clocks(profile, limits);
        auto last = segment.last();

        auto const merge = [&](auto const &self, auto &&other, auto &&...args)
        {
            // A segment of only breaks has no location: its breaks join the
            // leg from `last` to the next located segment.
            if (other.hasLocation())
            {
                assert(!data.isBreak(last) && !data.isBreak(other.first()));
                auto const edge = matrix(last, other.first());
                clocks = extendClocks(other, clocks, edge, profile, limits);
                last = other.last();
            }
            else
            {
                auto const pauses = other.clocks(profile, limits).drive;
                clocks.addTrailRun(pauses.trailRun, pauses.trailRest);
            }

            if constexpr (sizeof...(args) != 0)
                self(self, std::forward<decltype(args)>(args)...);
        };

        merge(merge, std::forward<decltype(args)>(args)...);
        return clocks;
    };

    return std::apply(fn, segments_);
}

template <typename Features, Segment... Segments>
Load Route::BasicProposal<Features, Segments...>::excessLoad(
    size_t dimension) const
{
    if (empty())
        return 0;

    auto const &capacities = route()->capacity();
    auto const capacity = capacities[dimension];

    auto const fn = [&](auto &&segment, auto &&...args)
    {
        auto ls = segment.load(dimension);
        if (segment.endsAtReloadDepot())
            ls = ls.finalise(capacity);

        auto const merge = [&](auto const &self, auto &&other, auto &&...args)
        {
            if (other.startsAtReloadDepot())
                ls = ls.finalise(capacity);

            ls = LoadSegment::merge(ls, other.load(dimension));

            if constexpr (sizeof...(args) != 0)
            {
                if (other.endsAtReloadDepot() && other.size() > 1)
                    // Only when the segment contains more than just the depot.
                    // Checking for size speeds up the common case of a reload
                    // depot insertion.
                    ls = ls.finalise(capacity);

                self(self, std::forward<decltype(args)>(args)...);
            }
        };

        merge(merge, std::forward<decltype(args)>(args)...);
        return ls.excessLoad(capacity);
    };

    return std::apply(fn, segments_);
}
}  // namespace ex_vrp::search

// Outputs a route into a given ostream in human-readable format
std::ostream &operator<<(std::ostream &out, ex_vrp::search::Route const &route);

std::ostream &operator<<(std::ostream &out,  // for debugging
                         ex_vrp::search::Route::Node const &node);

#endif  // EX_VRP_SEARCH_ROUTE_H
