#ifndef EX_VRP_DUTYSEGMENT_H
#define EX_VRP_DUTYSEGMENT_H

#include "DurationSegment.h"
#include "DutyLimits.h"
#include "Measure.h"

#include <cstddef>
#include <cstdint>
#include <limits>

namespace ex_vrp
{
/**
 * What a route's duty periods cost: their duty and driving past the limits,
 * summed, and the rests that would fix them, as virtual rests are priced.
 */
struct DutyCost
{
    Duration excess = 0;
    size_t missing = 0;

    DutyCost &operator+=(DutyCost const &other)
    {
        excess += other.excess;
        missing += other.missing;
        return *this;
    }

    DutyCost &operator-=(DutyCost const &other)
    {
        excess -= other.excess;
        missing -= other.missing;
        return *this;
    }
};

/**
 * What running a period to the reduced limit (DutyLimits::reducedDuty) saves
 * on it: its duty past the plain limit, up to the extra a reduced period
 * allows, and the rests it then no longer lacks. Savings order by excess,
 * then by rests: a period that saves rests saves excess too.
 */
struct DutySaving
{
    Duration excess = 0;
    size_t missing = 0;

    [[nodiscard]] bool beats(DutySaving const &other) const
    {
        return excess > other.excess
               || (excess == other.excess && missing > other.missing);
    }
};

/**
 * The largest savings among some periods, largest first, as many as a route
 * may take reduced rests. A route's chosen periods are its largest savings,
 * and the largest of a union are the largest of each part's largest, so
 * merging these keeps DutySegment associative. Fixed-size, so no merge
 * allocates; unused slots save nothing.
 */
class DutySavings
{
    static constexpr size_t SIZE = DutyLimits::MAX_REDUCED_RESTS;

    DutySaving savings_[SIZE] = {};

public:
    inline void add(DutySaving const &saving)
    {
        if (!saving.beats(savings_[SIZE - 1]))
            return;

        size_t idx = SIZE - 1;
        for (; idx > 0 && saving.beats(savings_[idx - 1]); --idx)
            savings_[idx] = savings_[idx - 1];

        savings_[idx] = saving;
    }

    inline void add(DutySavings const &other)
    {
        // Largest first, and a saving of nothing changes nothing.
        for (auto const &saving : other.savings_)
        {
            if (saving.excess == 0)
                break;

            add(saving);
        }
    }

    // The sum of the ``count`` largest savings.
    [[nodiscard]] inline DutyCost best(size_t count) const
    {
        DutyCost total;
        for (size_t idx = 0; idx != count && idx != SIZE; ++idx)
        {
            total.excess += savings_[idx].excess;
            total.missing += savings_[idx].missing;
        }

        return total;
    }
};

/**
 * The duty periods of a stretch of route: the time between two rests (see
 * Client::isRest), as EU 561/2006 art. 8(2) bounds it, and the driving in
 * each, as art. 6(1) does.
 *
 * A rest is to a duty period what a reload depot is to a trip: the period
 * after it starts afresh. Each period is measured as a duration segment of
 * its own, so waiting before its first visit lengthens the rest instead of
 * counting as duty, as the law allows (a rest lasts *at least* its
 * duration). Waiting between two visits of a period is duty. The route's own
 * duration segment keeps the timeline, rests included, so a period that
 * cannot start as early as it would like shows as time warp there.
 *
 * Travel on a leg that holds a rest is driven after it, and rests on one
 * leg, with nothing located between them, are one boundary: a period holds
 * at least one located node, except a route's first and last. So the travel
 * into a segment whose first located node comes after a rest goes into the
 * period that node is in.
 *
 * The periods before the first rest and after the last are kept open, so
 * that segments can still be merged onto them. So is the one between the
 * first two rests, the one a segment's leading rests open, which takes the
 * travel into the segment. Every other period is closed, as the cost it
 * adds. Merging is associative, so a route's prefixes, suffixes and any
 * proposal built from them agree.
 *
 * Up to DutyLimits::maxReducedRests periods that end at a rest may run to
 * the reduced limit (EU 561/2006 art. 8(4)): every period but the route's
 * last, which ends at its end depot. Which ones is the cost's choice, the
 * periods it saves the most on: a route's excess is every period's against
 * the plain limit, less its largest savings (DutySaving). Its missing rests
 * are each period's pieces, a chosen one's against the reduced limit. Closed
 * periods keep their largest savings (DutySavings); head_ ends at a rest
 * once there is one, first_ always, and tail_ never, until a later rest
 * closes it.
 */
class DutySegment
{
    struct Period
    {
        DutyCost cost;
        DutySaving saving;  // Only when the limits allow reduced rests
    };

    DurationSegment head_;      // Before the first rest; everything without one
    DurationSegment first_;     // Between the first two rests, if there are two
    DurationSegment tail_;      // After the last rest, if there is one
    DutyCost closed_;           // Every other period
    DutySavings savings_;       // The largest savings among those, if any
    uint32_t rests_ = 0;        // Boundaries: rests on one leg count once
    bool headLocated_ = false;  // Whether head_ holds more than pauses
    bool tailLocated_ = false;  // Whether tail_ holds more than pauses

    [[nodiscard]] static inline DurationSegment
    prepend(Duration edge, DurationSegment const &segment);

    // Ends the open last period at a rest, and opens the given one after it.
    inline void
    open(DurationSegment const &period, bool located, DutyLimits const &limits);

    [[nodiscard]] static inline Duration pieces(Duration amount,
                                                Duration limit);

    [[nodiscard]] static inline Period period(DurationSegment const &segment,
                                              Duration duty,
                                              Duration drive,
                                              DutyLimits const &limits);

public:
    /**
     * A node with a location: a depot or a client, with its duration segment.
     */
    [[nodiscard]] static inline DutySegment
    visit(DurationSegment const &segment);

    /**
     * A break, which is duty without a location: travel on its leg still
     * goes after it.
     */
    [[nodiscard]] static inline DutySegment
    pause(DurationSegment const &segment);

    /**
     * A rest, which ends one duty period and starts the next.
     */
    [[nodiscard]] static inline DutySegment rest();

    /**
     * The given segments one after the other, with ``edge`` of travel from
     * the last located node of ``first`` to the first of ``second``.
     */
    [[nodiscard]] static inline DutySegment merge(Duration edge,
                                                  DutySegment const &first,
                                                  DutySegment const &second,
                                                  DutyLimits const &limits);

    /**
     * merge(edge, *this, second), in place: a fold appends each next segment
     * without copying what it has folded so far.
     */
    inline void
    append(Duration edge, DutySegment const &second, DutyLimits const &limits);

    /**
     * append(edge, visit(segment)) or, when ``located`` is false,
     * append(0, pause(segment)), without building that one-node segment: a
     * node fold appends a node at a time.
     */
    inline void appendNode(Duration edge,
                           DurationSegment const &segment,
                           bool located);

    /**
     * What this segment's periods cost, as a whole route: the first period
     * takes the carries in, the last the duty after the end.
     */
    [[nodiscard]] inline DutyCost cost(DutyLimits const &limits) const;

    [[nodiscard]] inline size_t numRests() const;
};

DurationSegment DutySegment::prepend(Duration edge,
                                     DurationSegment const &segment)
{
    if (edge == 0)
        return segment;

    return DurationSegment::merge(edge, DurationSegment(), segment);
}

Duration DutySegment::pieces(Duration amount, Duration limit)
{
    if (limit == std::numeric_limits<Duration>::max() || amount <= limit)
        return 1;

    return (amount.get() + limit.get() - 1) / limit.get();
}

DutySegment::Period DutySegment::period(DurationSegment const &segment,
                                        Duration duty,
                                        Duration drive,
                                        DutyLimits const &limits)
{
    auto const net = segment.duration() - segment.timeWarp();
    auto const onDuty = std::max<Duration>(net, 0) + duty;
    auto const driving = segment.drive() + drive;

    auto const over = [](Duration amount, Duration limit)
    { return amount > limit ? amount - limit : Duration(0); };

    auto const drivePieces = pieces(driving, limits.drive);
    auto const needed = std::max(pieces(onDuty, limits.duty), drivePieces);

    Period result = {{over(onDuty, limits.duty) + over(driving, limits.drive),
                      static_cast<size_t>(needed.get() - 1)},
                     {}};

    if (limits.maxReducedRests > 0 && onDuty > limits.duty)
    {
        auto const reduced
            = std::max(pieces(onDuty, limits.reducedDuty), drivePieces);
        result.saving = {std::min(onDuty, limits.reducedDuty) - limits.duty,
                         static_cast<size_t>(needed.get() - reduced.get())};
    }

    return result;
}

DutySegment DutySegment::visit(DurationSegment const &segment)
{
    DutySegment duty;
    duty.head_ = segment;
    duty.headLocated_ = true;
    return duty;
}

DutySegment DutySegment::pause(DurationSegment const &segment)
{
    DutySegment duty;
    duty.head_ = segment;
    return duty;
}

DutySegment DutySegment::rest()
{
    DutySegment duty;
    duty.rests_ = 1;
    return duty;
}

DutySegment DutySegment::merge(Duration edge,
                               DutySegment const &first,
                               DutySegment const &second,
                               DutyLimits const &limits)
{
    DutySegment merged = first;
    merged.append(edge, second, limits);
    return merged;
}

void DutySegment::append(Duration edge,
                         DutySegment const &second,
                         DutyLimits const &limits)
{
    // Every read of what is folded so far happens before it is overwritten,
    // so `first` and `merged` may be this same segment.
    DutySegment const &first = *this;
    DutySegment &merged = *this;

    if (second.rests_ == 0)
    {
        if (first.rests_ == 0)
        {
            merged.head_
                = DurationSegment::merge(edge, first.head_, second.head_);
            merged.headLocated_ = first.headLocated_ || second.headLocated_;
        }
        else
        {
            merged.tail_
                = DurationSegment::merge(edge, first.tail_, second.head_);
            merged.tailLocated_ = first.tailLocated_ || second.headLocated_;
        }

        return;
    }

    // The leg into second is driven after its leading pauses, so after its
    // first rest when nothing located comes before that.
    auto const into = second.headLocated_ ? edge : Duration(0);
    auto const after = second.headLocated_ ? Duration(0) : edge;

    // The period second's first rest ends, and the one it opens.
    auto const fromHead = first.rests_ == 0;
    auto const &ending = fromHead ? first.head_ : first.tail_;
    auto const endingLocated
        = fromHead ? first.headLocated_ : first.tailLocated_;
    auto const closing = DurationSegment::merge(into, ending, second.head_);
    auto const closingLocated = endingLocated || second.headLocated_;

    auto const &next = second.rests_ >= 2 ? second.first_ : second.tail_;
    auto const nextLocated = second.rests_ >= 2 || second.tailLocated_;

    if (fromHead)
    {
        merged.head_ = closing;
        merged.headLocated_ = closingLocated;
        merged.open(prepend(after, next), nextLocated, limits);
    }
    else if (!closingLocated)
    {
        // Nothing located since first's last rest: second's first rest is
        // the same boundary, and the pauses between join the period after.
        merged.tail_ = DurationSegment::merge(after, closing, next);
        merged.tailLocated_ = nextLocated;
    }
    else
    {
        merged.tail_ = closing;
        merged.tailLocated_ = true;
        merged.open(prepend(after, next), nextLocated, limits);
    }

    if (second.rests_ >= 2)
    {
        merged.open(second.tail_, second.tailLocated_, limits);
        merged.rests_ += second.rests_ - 2;
        merged.closed_ += second.closed_;
        if (limits.maxReducedRests > 0)
            merged.savings_.add(second.savings_);
    }
}

void DutySegment::appendNode(Duration edge,
                             DurationSegment const &segment,
                             bool located)
{
    if (rests_ == 0)
    {
        head_ = DurationSegment::merge(edge, head_, segment);
        headLocated_ = headLocated_ || located;
    }
    else
    {
        tail_ = DurationSegment::merge(edge, tail_, segment);
        tailLocated_ = tailLocated_ || located;
    }
}

void DutySegment::open(DurationSegment const &next,
                       bool located,
                       DutyLimits const &limits)
{
    if (rests_ == 1)
        first_ = tail_;
    else if (rests_ >= 2)
    {
        auto const closing = period(tail_, 0, 0, limits);
        closed_ += closing.cost;
        if (limits.maxReducedRests > 0)
            savings_.add(closing.saving);
    }

    tail_ = next;
    tailLocated_ = located;
    ++rests_;
}

DutyCost DutySegment::cost(DutyLimits const &limits) const
{
    // One period ends at the end depot, so it cannot run to the reduced
    // limit.
    if (rests_ == 0)
        return period(head_,
                      limits.dutyCarryIn + limits.dutyAfterEnd,
                      limits.driveCarryIn,
                      limits)
            .cost;

    auto const head
        = period(head_, limits.dutyCarryIn, limits.driveCarryIn, limits);
    auto cost = head.cost;

    Period first;
    if (rests_ >= 2)
    {
        first = period(first_, 0, 0, limits);
        cost += first.cost;
    }

    cost += closed_;
    cost += period(tail_, limits.dutyAfterEnd, 0, limits).cost;

    if (limits.maxReducedRests > 0)
    {
        // Every period but the last ends at a rest. first is no saving when
        // there is no first_.
        auto savings = savings_;
        savings.add(head.saving);
        savings.add(first.saving);
        cost -= savings.best(limits.maxReducedRests);
    }

    return cost;
}

size_t DutySegment::numRests() const { return rests_; }
}  // namespace ex_vrp

#endif  // EX_VRP_DUTYSEGMENT_H
