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
 * One duty period's duty and driving, carries included: everything its cost
 * and its savings depend on. Two periods alike cost alike, so it does not
 * matter which of them takes an allowance. A period with a saving is never
 * empty: it is on duty or driving past a positive limit.
 */
struct PeriodLoad
{
    Duration onDuty = 0;
    Duration driving = 0;

    [[nodiscard]] bool empty() const { return onDuty == 0 && driving == 0; }

    [[nodiscard]] bool operator==(PeriodLoad const &other) const
    {
        return onDuty == other.onDuty && driving == other.driving;
    }

    // Any strict order would do: it only settles ties between savings.
    [[nodiscard]] bool operator>(PeriodLoad const &other) const
    {
        return onDuty > other.onDuty
               || (onDuty == other.onDuty && driving > other.driving);
    }
};

/**
 * What an allowance saves on a period: excess, and the rests the period then
 * no longer lacks. Savings order by excess, then by rests: a period that
 * saves rests saves excess too.
 */
struct DutySaving
{
    Duration excess = 0;
    size_t missing = 0;
};

/**
 * The allowances a period may take: running to DutyLimits::reducedDuty
 * before a reduced rest, and driving to DutyLimits::extendedDrive.
 */
enum class Allowance
{
    REDUCED,
    EXTENDED,
};

/**
 * How a period is priced against the limits, with or without allowances.
 */
struct PeriodPrice
{
    [[nodiscard]] static inline Duration pieces(Duration amount,
                                                Duration limit);

    // The pieces the period splits into, under these duty and drive limits.
    [[nodiscard]] static inline Duration
    needed(PeriodLoad const &load, Duration duty, Duration drive);

    // Its cost without allowances.
    [[nodiscard]] static inline DutyCost cost(PeriodLoad const &load,
                                              DutyLimits const &limits);

    // Whether the allowance saves anything on it.
    template <Allowance Kind>
    [[nodiscard]] static inline bool eligible(PeriodLoad const &load,
                                              DutyLimits const &limits);

    // What the allowance alone saves on it: the duty or the driving past
    // the plain limit, up to the extra the allowance gives, and the rests.
    template <Allowance Kind>
    [[nodiscard]] static inline DutySaving saving(PeriodLoad const &load,
                                                  DutyLimits const &limits);

    // The rests both allowances together save on it. Its excess saving is
    // the sum of each one's: the duty and the driving excess are separate.
    [[nodiscard]] static inline size_t bothMissing(PeriodLoad const &load,
                                                   DutyLimits const &limits);
};

/**
 * The periods an allowance saves the most on, largest saving first, as many
 * as a route may take that allowance. A route's chosen periods are its
 * largest savings, and the largest of a union are the largest of each part's
 * largest, so merging these keeps DutySegment associative: ties are broken
 * on the load, so only periods alike tie, and the kept loads are the same
 * however the route was merged. Fixed-size, so no merge allocates; unused
 * slots are empty, after the used ones.
 */
template <Allowance Kind, size_t SIZE> class LargestSavings
{
    PeriodLoad periods_[SIZE] = {};

public:
    inline void add(PeriodLoad const &load, DutyLimits const &limits);

    inline void add(LargestSavings const &other, DutyLimits const &limits);

    [[nodiscard]] inline PeriodLoad const &operator[](size_t idx) const;

    // How many of the largest are kept, up to ``count``.
    [[nodiscard]] inline size_t size(size_t count) const;
};

using ReducedSavings
    = LargestSavings<Allowance::REDUCED, DutyLimits::MAX_REDUCED_RESTS>;
using ExtendedSavings
    = LargestSavings<Allowance::EXTENDED, DutyLimits::MAX_EXTENDED_DRIVES>;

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
 * last, which ends at its end depot. Up to DutyLimits::maxExtendedDrives
 * periods, the last included, may drive to the extended limit (art. 6(1)).
 * Which ones is the cost's choice, for each allowance the periods it saves
 * the most excess on: a route's excess is every period's against the plain
 * limits, less each allowance's largest savings (DutySaving). The duty and
 * the driving excess are separate, so this is the least excess any choice
 * leaves. Its missing rests are each period's pieces against the limits its
 * allowances give it: a period chosen by both is priced against both. When
 * periods alike are chosen, one by each allowance, they count as one period
 * chosen by both, which lacks no more rests than the two would. Where
 * several choices leave the least excess, the one taken may lack more rests
 * than another; never when one leaves no excess, as no period then lacks a
 * rest. Closed
 * periods keep their largest savings (LargestSavings); head_ ends at a rest
 * once there is one, first_ always, and tail_ never, until a later rest
 * closes it.
 */
class DutySegment
{
    DurationSegment head_;      // Before the first rest; everything without one
    DurationSegment first_;     // Between the first two rests, if there are two
    DurationSegment tail_;      // After the last rest, if there is one
    DutyCost closed_;           // Every other period
    ReducedSavings reduced_;    // Their largest reduced-rest savings, if any
    ExtendedSavings extended_;  // Their largest extended-drive savings, if any
    uint32_t rests_ = 0;        // Boundaries: rests on one leg count once
    bool headLocated_ = false;  // Whether head_ holds more than pauses
    bool tailLocated_ = false;  // Whether tail_ holds more than pauses

    [[nodiscard]] static inline DurationSegment
    prepend(Duration edge, DurationSegment const &segment);

    // Ends the open last period at a rest, and opens the given one after it.
    inline void
    open(DurationSegment const &period, bool located, DutyLimits const &limits);

    [[nodiscard]] static inline PeriodLoad
    load(DurationSegment const &segment, Duration duty, Duration drive);

    // What the allowances save on the periods they choose.
    [[nodiscard]] static inline DutyCost chosen(ReducedSavings const &reduced,
                                                ExtendedSavings const &extended,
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
    inline void
    appendNode(Duration edge, DurationSegment const &segment, bool located);

    /**
     * What this segment's periods cost, as a whole route: the first period
     * takes the carries in, the last the duty after the end.
     */
    [[nodiscard]] inline DutyCost cost(DutyLimits const &limits) const;

    [[nodiscard]] inline size_t numRests() const;
};

Duration PeriodPrice::pieces(Duration amount, Duration limit)
{
    if (limit == std::numeric_limits<Duration>::max() || amount <= limit)
        return 1;

    return (amount.get() + limit.get() - 1) / limit.get();
}

Duration
PeriodPrice::needed(PeriodLoad const &load, Duration duty, Duration drive)
{
    return std::max(pieces(load.onDuty, duty), pieces(load.driving, drive));
}

DutyCost PeriodPrice::cost(PeriodLoad const &load, DutyLimits const &limits)
{
    auto const over = [](Duration amount, Duration limit)
    { return amount > limit ? amount - limit : Duration(0); };

    auto const needed = PeriodPrice::needed(load, limits.duty, limits.drive);
    return {over(load.onDuty, limits.duty) + over(load.driving, limits.drive),
            static_cast<size_t>(needed.get() - 1)};
}

template <Allowance Kind>
bool PeriodPrice::eligible(PeriodLoad const &load, DutyLimits const &limits)
{
    if constexpr (Kind == Allowance::REDUCED)
        return load.onDuty > limits.duty && limits.reducedDuty > limits.duty;
    else
        return load.driving > limits.drive
               && limits.extendedDrive > limits.drive;
}

template <Allowance Kind>
DutySaving PeriodPrice::saving(PeriodLoad const &load, DutyLimits const &limits)
{
    auto const plain = needed(load, limits.duty, limits.drive);

    if constexpr (Kind == Allowance::REDUCED)
    {
        auto const reduced = needed(load, limits.reducedDuty, limits.drive);
        return {std::min(load.onDuty, limits.reducedDuty) - limits.duty,
                static_cast<size_t>(plain.get() - reduced.get())};
    }
    else
    {
        auto const extended = needed(load, limits.duty, limits.extendedDrive);
        return {std::min(load.driving, limits.extendedDrive) - limits.drive,
                static_cast<size_t>(plain.get() - extended.get())};
    }
}

size_t PeriodPrice::bothMissing(PeriodLoad const &load,
                                DutyLimits const &limits)
{
    auto const plain = needed(load, limits.duty, limits.drive);
    auto const both = needed(load, limits.reducedDuty, limits.extendedDrive);
    return static_cast<size_t>(plain.get() - both.get());
}

template <Allowance Kind, size_t SIZE>
void LargestSavings<Kind, SIZE>::add(PeriodLoad const &load,
                                     DutyLimits const &limits)
{
    if (!PeriodPrice::eligible<Kind>(load, limits))
        return;

    auto const saving = PeriodPrice::saving<Kind>(load, limits);
    auto const beats = [&](PeriodLoad const &other)
    {
        if (other.empty())
            return true;

        auto const otherSaving = PeriodPrice::saving<Kind>(other, limits);
        if (saving.excess != otherSaving.excess)
            return saving.excess > otherSaving.excess;

        if (saving.missing != otherSaving.missing)
            return saving.missing > otherSaving.missing;

        return load > other;
    };

    if (!beats(periods_[SIZE - 1]))
        return;

    size_t idx = SIZE - 1;
    for (; idx > 0 && beats(periods_[idx - 1]); --idx)
        periods_[idx] = periods_[idx - 1];

    periods_[idx] = load;
}

template <Allowance Kind, size_t SIZE>
void LargestSavings<Kind, SIZE>::add(LargestSavings const &other,
                                     DutyLimits const &limits)
{
    for (auto const &load : other.periods_)
    {
        if (load.empty())
            break;

        add(load, limits);
    }
}

template <Allowance Kind, size_t SIZE>
PeriodLoad const &LargestSavings<Kind, SIZE>::operator[](size_t idx) const
{
    return periods_[idx];
}

template <Allowance Kind, size_t SIZE>
size_t LargestSavings<Kind, SIZE>::size(size_t count) const
{
    size_t size = 0;
    while (size != count && size != SIZE && !periods_[size].empty())
        ++size;

    return size;
}

DurationSegment DutySegment::prepend(Duration edge,
                                     DurationSegment const &segment)
{
    if (edge == 0)
        return segment;

    return DurationSegment::merge(edge, DurationSegment(), segment);
}

PeriodLoad
DutySegment::load(DurationSegment const &segment, Duration duty, Duration drive)
{
    auto const net = segment.duration() - segment.timeWarp();
    return {std::max<Duration>(net, 0) + duty, segment.drive() + drive};
}

DutyCost DutySegment::chosen(ReducedSavings const &reduced,
                             ExtendedSavings const &extended,
                             DutyLimits const &limits)
{
    DutyCost saved;

    auto const numReduced = reduced.size(limits.maxReducedRests);
    bool paired[DutyLimits::MAX_REDUCED_RESTS] = {};
    for (size_t idx = 0; idx != numReduced; ++idx)
        saved.excess
            += PeriodPrice::saving<Allowance::REDUCED>(reduced[idx], limits)
                   .excess;

    auto const numExtended = extended.size(limits.maxExtendedDrives);
    for (size_t idx = 0; idx != numExtended; ++idx)
    {
        auto const &period = extended[idx];
        auto const saving
            = PeriodPrice::saving<Allowance::EXTENDED>(period, limits);
        saved.excess += saving.excess;

        // A period alike that a reduced rest chose takes both allowances.
        size_t other = 0;
        while (other != numReduced
               && (paired[other] || !(reduced[other] == period)))
            ++other;

        if (other != numReduced)
        {
            paired[other] = true;
            saved.missing += PeriodPrice::bothMissing(period, limits);
        }
        else
            saved.missing += saving.missing;
    }

    for (size_t idx = 0; idx != numReduced; ++idx)
        if (!paired[idx])
            saved.missing
                += PeriodPrice::saving<Allowance::REDUCED>(reduced[idx], limits)
                       .missing;

    return saved;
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
            merged.reduced_.add(second.reduced_, limits);
        if (limits.maxExtendedDrives > 0)
            merged.extended_.add(second.extended_, limits);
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
        auto const closing = load(tail_, 0, 0);
        closed_ += PeriodPrice::cost(closing, limits);
        if (limits.maxReducedRests > 0)
            reduced_.add(closing, limits);
        if (limits.maxExtendedDrives > 0)
            extended_.add(closing, limits);
    }

    tail_ = next;
    tailLocated_ = located;
    ++rests_;
}

DutyCost DutySegment::cost(DutyLimits const &limits) const
{
    // One period ends at the end depot, so it cannot run to the reduced
    // limit, but it may drive to the extended one.
    if (rests_ == 0)
    {
        auto const only = load(head_,
                               limits.dutyCarryIn + limits.dutyAfterEnd,
                               limits.driveCarryIn);
        auto cost = PeriodPrice::cost(only, limits);
        if (limits.maxExtendedDrives > 0
            && PeriodPrice::eligible<Allowance::EXTENDED>(only, limits))
        {
            auto const saving
                = PeriodPrice::saving<Allowance::EXTENDED>(only, limits);
            cost -= {saving.excess, saving.missing};
        }

        return cost;
    }

    auto const head = load(head_, limits.dutyCarryIn, limits.driveCarryIn);
    auto cost = PeriodPrice::cost(head, limits);

    PeriodLoad first;
    if (rests_ >= 2)
    {
        first = load(first_, 0, 0);
        cost += PeriodPrice::cost(first, limits);
    }

    auto const tail = load(tail_, limits.dutyAfterEnd, 0);
    cost += closed_;
    cost += PeriodPrice::cost(tail, limits);

    if (limits.maxReducedRests == 0 && limits.maxExtendedDrives == 0)
        return cost;

    // Every period but the last ends at a rest. An empty first adds nothing
    // when there is no first_.
    auto reduced = reduced_;
    if (limits.maxReducedRests > 0)
    {
        reduced.add(head, limits);
        reduced.add(first, limits);
    }

    auto extended = extended_;
    if (limits.maxExtendedDrives > 0)
    {
        extended.add(head, limits);
        extended.add(first, limits);
        extended.add(tail, limits);
    }

    cost -= chosen(reduced, extended, limits);
    return cost;
}

size_t DutySegment::numRests() const { return rests_; }
}  // namespace ex_vrp

#endif  // EX_VRP_DUTYSEGMENT_H
