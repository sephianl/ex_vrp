#ifndef EX_VRP_PAUSEWALK_H
#define EX_VRP_PAUSEWALK_H

#include "DriveClock.h"
#include "DurationSegment.h"
#include "DutyLimits.h"
#include "Measure.h"
#include "ProblemData.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <limits>

namespace ex_vrp
{
enum class PauseKind : uint8_t
{
    BREAK,
    REST
};

/**
 * What a vehicle type's breaks and daily rests answer to, as PauseWalk reads
 * it.
 */
struct PauseRules
{
    DutyLimits duty;
    BreakLimits breaks;
    Duration breakDuration;
    Duration restDuration;
    Duration workCarryIn;
    Duration driveCarryIn;  // Driving since the last break
    Duration workAfterEnd;

    [[nodiscard]] static PauseRules of(ProblemData::VehicleType const &type)
    {
        return {type.dutyLimits(),
                type.breakLimits(),
                type.breakDuration,
                type.restDuration,
                type.workCarryIn,
                type.driveCarryIn,
                type.workAfterEnd};
    }

    [[nodiscard]] Duration pauseDuration(PauseKind kind) const
    {
        return kind == PauseKind::REST ? restDuration : breakDuration;
    }
};

/**
 * Places a route's breaks and daily rests while walking it from its start, so
 * that pricing a route prices them where they fall (VRP-22).
 *
 * A duty period is the time between two rests, as EU 561/2006 art. 8(2)
 * bounds it (DutyLimits::duty), with the driving in it bounded by art. 6(1)
 * (DutyLimits::drive). The walk drives each leg until a break clock
 * (DriveClock) or the duty period runs out, and pauses there, part-way along
 * the leg if that is where it runs out: as late as possible. A break comes
 * where either break clock reaches its limit, a rest where the period's duty
 * or driving does; a rest resets the clocks too, and is taken instead of a
 * break that would push the period past its duty. On arrival, a rest comes
 * before a visit when that leaves less excess (one that would end past the
 * period's duty), or when the vehicle waits for it at least a rest's
 * duration (the rest then costs no time), and a break before a service that
 * would overrun the work clock.
 *
 * Each period is measured as a duration segment of its own: waiting before
 * its first visit lengthens the rest instead of counting as duty, as the law
 * allows (a rest lasts *at least* its duration), and waiting between two of
 * its visits is duty. That keeps the walk independent of the time the route
 * starts, so a walk resumed at a node from a cached state continues as the
 * full walk would. The route's own duration segment keeps the timeline, with
 * each pause as untimed service.
 *
 * Up to DutyLimits::maxReducedRests periods may run to reducedDuty (art.
 * 8(4)): the first ones that would otherwise rest for their duty. The route's
 * last period ends at its end depot, not at a rest, so it never does: when it
 * would end past the plain duty, the dutyAfterEnd included, a rest comes on
 * arrival there. Up to DutyLimits::maxExtendedDrives periods, the last one
 * included, may drive to extendedDrive (art. 6(1)): the first ones that
 * would otherwise rest for their driving. The first period takes the carries
 * in.
 *
 * Pauses already on a route (``fixed``) are kept: each is taken where the walk
 * would take its next pause, if that pause is of its kind and on its leg, and
 * at the leg's end otherwise. A walk's own pauses written onto the route are
 * so taken where it put them, and walking the route again gives the same.
 *
 * What no pause fixes, such as a service longer than a period, is counted as
 * duty excess and clock overrun, as the route's time warp.
 */
class PauseWalk
{
public:
    // Everything the rest of the walk depends on. Two walks of one route in
    // equal states at a node walk the rest of it alike.
    struct State
    {
        DurationSegment period;       // Since the last rest, measured alone
        Duration periodDrive = 0;     // Driving since the last rest
        Duration clockDrive = 0;      // Driving since the last break or rest
        Duration clockWork = 0;       // Work since the last break or rest
        uint8_t reducedUsed = 0;      // Periods that ran to reducedDuty
        uint8_t extendedUsed = 0;     // Periods that drove extendedDrive
        bool periodReduced = false;   // Whether this one runs to it
        bool periodExtended = false;  // Whether this one drives that long
        bool firstPeriod = true;      // Whether it takes the carries in
        bool located = false;         // Whether it holds a located node

        bool operator==(State const &other) const
        {
            return periodDrive == other.periodDrive
                   && clockDrive == other.clockDrive
                   && clockWork == other.clockWork
                   && reducedUsed == other.reducedUsed
                   && periodReduced == other.periodReduced
                   && extendedUsed == other.extendedUsed
                   && periodExtended == other.periodExtended
                   && firstPeriod == other.firstPeriod
                   && located == other.located
                   && samePeriod(period, other.period);
        }

    private:
        [[nodiscard]] static bool samePeriod(DurationSegment const &one,
                                             DurationSegment const &other)
        {
            return one.duration() == other.duration()
                   && one.timeWarp() == other.timeWarp()
                   && one.startEarly() == other.startEarly()
                   && one.startLate() == other.startLate()
                   && one.drive() == other.drive()
                   && one.releaseTime() == other.releaseTime();
        }
    };

    // What no pause fixes, kept apart from the state: a walk resumed from a
    // cached state adds the rest of the route's to its own.
    struct Excess
    {
        Duration duty = 0;   // Duty and driving past the period's limits
        Duration drive = 0;  // Driving past the drive clock's limit
        Duration work = 0;   // Work past the work clock's limit

        [[nodiscard]] Duration total() const { return duty + drive + work; }

        Excess &operator+=(Excess const &other)
        {
            duty += other.duty;
            drive += other.drive;
            work += other.work;
            return *this;
        }

        Excess &operator-=(Excess const &other)
        {
            duty -= other.duty;
            drive -= other.drive;
            work -= other.work;
            return *this;
        }
    };

private:
    State state_;
    Excess excess_;
    size_t numRests_ = 0;
    size_t numBreaks_ = 0;

    [[nodiscard]] static Duration room(Duration used, Duration limit)
    {
        return used < limit ? limit - used : Duration(0);
    }

    [[nodiscard]] static Duration over(Duration used, Duration limit)
    {
        return used > limit ? used - limit : Duration(0);
    }

    [[nodiscard]] static DurationSegment untimed(Duration duration)
    {
        return {duration, 0, 0, std::numeric_limits<Duration>::max(), 0};
    }

    [[nodiscard]] inline Duration onDuty(DurationSegment const &period,
                                         PauseRules const &rules) const;

    [[nodiscard]] inline Duration dutyLimit(PauseRules const &rules) const;

    [[nodiscard]] inline bool mayReduce(PauseRules const &rules) const;

    [[nodiscard]] inline Duration driveLimit(PauseRules const &rules) const;

    [[nodiscard]] inline bool mayExtend(PauseRules const &rules) const;

    inline void drive(Duration amount);

    inline void closeClocks(PauseRules const &rules);

    inline void closePeriod(PauseRules const &rules, bool last);

    inline void takeBreak(PauseRules const &rules);

    inline void takeRest(PauseRules const &rules);

    // Where along the rest of the leg the next pause falls, and its kind;
    // reducing the period first when that alone moves the rest past the leg.
    struct Next
    {
        Duration at;
        PauseKind kind = PauseKind::BREAK;
    };

    inline Next next(Duration remaining, PauseRules const &rules);

public:
    /**
     * Starts the walk at the start depot, whose duration segment is given.
     */
    inline void start(DurationSegment const &depot, PauseRules const &rules);

    /**
     * Drives a leg of ``edge``, taking the ``numFixed`` pauses at ``fixed``
     * that sit on it, in order, and any the walk needs. ``onPause(kind, at,
     * fixed)`` is called for each, ``at`` being the driving into the leg
     * before it, and ``fixed`` whether it is the next of ``fixed``.
     */
    template <typename OnPause>
    void leg(Duration edge,
             PauseKind const *fixed,
             size_t numFixed,
             PauseRules const &rules,
             OnPause &&onPause);

    /**
     * Arrives at a located node with duration segment ``node``, doing
     * ``work`` of the work clock's quantity there. ``atEnd`` says whether it
     * is the end depot, which closes the last period. Pauses taken before the
     * visit are reported as in leg(), at ``edge``.
     */
    template <typename OnPause>
    void arrive(DurationSegment const &node,
                Duration work,
                bool atEnd,
                Duration edge,
                PauseRules const &rules,
                OnPause &&onPause);

    /**
     * Whether the clocks and the period's driving leave room for ``travel``
     * more driving and ``service`` more work without a pause: the part of
     * passes() that needs no duration segment.
     */
    [[nodiscard]] bool
    clocksPass(Duration travel, Duration service, PauseRules const &rules) const
    {
        return state_.clockDrive + travel <= rules.breaks.drive
               && state_.clockWork + travel + service <= rules.breaks.work
               && state_.periodDrive + travel <= driveLimit(rules);
    }

    /**
     * Whether the walk takes no pause and no rest on a stretch of legs and
     * visits that ends with the walk's period ``period``, drives ``travel``
     * and works ``service`` at its visits, so that passThrough() walks it.
     * The period must gain no time warp: then its duty only grows along the
     * stretch, and is largest at its end, and every wait at a visit is part
     * of the stretch's waiting, which must stay short of a rest.
     */
    [[nodiscard]] bool passes(DurationSegment const &period,
                              Duration travel,
                              Duration service,
                              PauseRules const &rules) const
    {
        if (!clocksPass(travel, service, rules)
            || period.timeWarp() != state_.period.timeWarp()
            || state_.period.duration() < state_.period.timeWarp())
            return false;

        auto const waited
            = period.duration() - state_.period.duration() - travel - service;
        return waited < rules.restDuration
               && onDuty(period, rules)
                      <= std::min(dutyLimit(rules), rules.duty.duty);
    }

    /**
     * Walks a stretch passes() admits: what leg() and arrive() do node by
     * node, with ``period`` the walk's period at its end.
     */
    void passThrough(DurationSegment const &period,
                     Duration travel,
                     Duration service)
    {
        state_.period = period;
        state_.periodDrive += travel;
        state_.clockDrive += travel;
        state_.clockWork += travel + service;
        state_.located = true;
    }

    /**
     * Resumes the walk from a cached state, with no excess yet.
     */
    void resume(State const &state)
    {
        state_ = state;
        excess_ = {};
        numRests_ = 0;
        numBreaks_ = 0;
    }

    /**
     * The least the pauses still to come last, with ``drive`` left to drive
     * from here. The walk pauses wherever the drive clock or the period's
     * driving runs out, so each period drives at most its longest limit and
     * each stretch between two pauses at most the drive clock's.
     */
    [[nodiscard]] Duration pauseFloor(Duration drive,
                                      PauseRules const &rules) const
    {
        return pauseFloor(state_, drive, rules);
    }

    /**
     * pauseFloor() of a walk in the given state, as a route caches it.
     */
    [[nodiscard]] static Duration
    pauseFloor(State const &state, Duration drive, PauseRules const &rules)
    {
        auto const needed = [&](Duration used, Duration limit)
        {
            if (limit <= 0 || limit == std::numeric_limits<Duration>::max())
                return Duration(0);

            auto const excess = over(used + drive, limit);
            return (excess + limit - Duration(1)) / limit;
        };

        auto const rests
            = needed(state.periodDrive,
                     std::max(rules.duty.drive, rules.duty.extendedDrive));
        auto const pauses
            = std::max(needed(state.clockDrive, rules.breaks.drive), rests);
        auto const shortest = std::min(rules.restDuration, rules.breakDuration);
        return rests * (rules.restDuration - shortest) + pauses * shortest;
    }

    [[nodiscard]] State const &state() const { return state_; }
    [[nodiscard]] Excess const &excess() const { return excess_; }
    [[nodiscard]] size_t numRests() const { return numRests_; }
    [[nodiscard]] size_t numBreaks() const { return numBreaks_; }
};

Duration PauseWalk::onDuty(DurationSegment const &period,
                           PauseRules const &rules) const
{
    auto const net = period.duration() - period.timeWarp();
    return std::max<Duration>(net, 0)
           + (state_.firstPeriod ? rules.duty.dutyCarryIn : Duration(0));
}

Duration PauseWalk::dutyLimit(PauseRules const &rules) const
{
    return state_.periodReduced ? rules.duty.reducedDuty : rules.duty.duty;
}

bool PauseWalk::mayReduce(PauseRules const &rules) const
{
    return !state_.periodReduced
           && state_.reducedUsed < rules.duty.maxReducedRests
           && rules.duty.reducedDuty > rules.duty.duty;
}

Duration PauseWalk::driveLimit(PauseRules const &rules) const
{
    return state_.periodExtended ? rules.duty.extendedDrive : rules.duty.drive;
}

bool PauseWalk::mayExtend(PauseRules const &rules) const
{
    return !state_.periodExtended
           && state_.extendedUsed < rules.duty.maxExtendedDrives
           && rules.duty.extendedDrive > rules.duty.drive;
}

void PauseWalk::drive(Duration amount)
{
    if (amount == 0)
        return;

    state_.period = DurationSegment::merge(amount, state_.period, {});
    state_.periodDrive += amount;
    state_.clockDrive += amount;
    state_.clockWork += amount;
}

void PauseWalk::closeClocks(PauseRules const &rules)
{
    excess_.drive += over(state_.clockDrive, rules.breaks.drive);
    excess_.work += over(state_.clockWork, rules.breaks.work);
    state_.clockDrive = 0;
    state_.clockWork = 0;
}

void PauseWalk::closePeriod(PauseRules const &rules, bool last)
{
    // The last period takes the duty after the end, and ends at the end depot
    // rather than at a rest, so it answers to the plain limit.
    auto const afterEnd = last ? rules.duty.dutyAfterEnd : Duration(0);
    auto const limit = last ? rules.duty.duty : dutyLimit(rules);
    excess_.duty += over(onDuty(state_.period, rules) + afterEnd, limit)
                    + over(state_.periodDrive, driveLimit(rules));
}

void PauseWalk::takeBreak(PauseRules const &rules)
{
    closeClocks(rules);
    state_.period = DurationSegment::merge(
        0, state_.period, untimed(rules.breakDuration));
    ++numBreaks_;
}

void PauseWalk::takeRest(PauseRules const &rules)
{
    closeClocks(rules);
    closePeriod(rules, false);

    if (state_.periodReduced)
        ++state_.reducedUsed;

    if (state_.periodExtended)
        ++state_.extendedUsed;

    state_.period = {};
    state_.periodDrive = 0;
    state_.periodReduced = false;
    state_.periodExtended = false;
    state_.firstPeriod = false;
    state_.located = false;
    ++numRests_;
}

PauseWalk::Next PauseWalk::next(Duration remaining, PauseRules const &rules)
{
    for (;;)
    {
        auto const duty = onDuty(state_.period, rules);
        auto const dutyRoom = room(duty, dutyLimit(rules));
        auto const driveRoom = room(state_.periodDrive, driveLimit(rules));
        auto const breakRoom
            = std::min(room(state_.clockDrive, rules.breaks.drive),
                       room(state_.clockWork, rules.breaks.work));
        auto const restRoom = std::min(dutyRoom, driveRoom);

        if (restRoom <= breakRoom)
        {
            // The period runs out first. If its duty is what ends it on this
            // leg, a period that may still run to the reduced limit does; if
            // its driving is, one that may still drive the extended limit.
            if (restRoom < remaining && dutyRoom <= driveRoom
                && mayReduce(rules))
            {
                state_.periodReduced = true;
                continue;
            }

            if (restRoom < remaining && driveRoom <= dutyRoom
                && mayExtend(rules))
            {
                state_.periodExtended = true;
                continue;
            }

            return {restRoom, PauseKind::REST};
        }

        // A break that would push the period past its duty is a rest.
        auto const afterBreak = breakRoom + rules.breakDuration;
        if (afterBreak > dutyRoom && breakRoom < remaining)
        {
            if (mayReduce(rules) && duty + afterBreak <= rules.duty.reducedDuty)
            {
                state_.periodReduced = true;
                continue;
            }

            return {breakRoom, PauseKind::REST};
        }

        return {breakRoom, PauseKind::BREAK};
    }
}

void PauseWalk::start(DurationSegment const &depot, PauseRules const &rules)
{
    state_ = {};
    state_.period = depot;
    state_.periodDrive = rules.duty.driveCarryIn;
    state_.clockDrive = rules.driveCarryIn;
    state_.clockWork = rules.workCarryIn;
    state_.located = true;
    excess_ = {};
    numRests_ = 0;
    numBreaks_ = 0;
}

template <typename OnPause>
void PauseWalk::leg(Duration edge,
                    PauseKind const *fixed,
                    size_t numFixed,
                    PauseRules const &rules,
                    OnPause &&onPause)
{
    Duration driven = 0;
    size_t taken = 0;

    for (;;)
    {
        auto const remaining = edge - driven;
        if (taken == numFixed && remaining == 0)
            return;

        auto const pause = next(remaining, rules);

        Duration at;
        PauseKind kind;
        bool const takesFixed
            = taken != numFixed
              && (pause.kind == fixed[taken] || pause.at >= remaining);
        if (takesFixed)
        {
            at = std::min(pause.at, remaining);
            kind = fixed[taken++];
        }
        else if (pause.at >= remaining)
        {
            drive(remaining);
            return;
        }
        else
        {
            at = pause.at;
            kind = pause.kind;
        }

        drive(at);
        driven += at;

        if (kind == PauseKind::REST)
            takeRest(rules);
        else
            takeBreak(rules);

        onPause(kind, driven, takesFixed);
    }
}

template <typename OnPause>
void PauseWalk::arrive(DurationSegment const &node,
                       Duration work,
                       bool atEnd,
                       Duration edge,
                       PauseRules const &rules,
                       OnPause &&onPause)
{
    auto const afterEnd = atEnd ? rules.duty.dutyAfterEnd : Duration(0);
    auto visit = DurationSegment::merge(0, state_.period, node);

    // The limit a period with the given duty answers to, running it to the
    // reduced limit when it must and may. The last period may not: it does
    // not end at a rest.
    auto const limitFor = [&](Duration duty, bool last)
    {
        auto const reducible
            = !last && (state_.periodReduced || mayReduce(rules));
        return reducible && duty > rules.duty.duty ? rules.duty.reducedDuty
                                                   : rules.duty.duty;
    };

    auto const reduceFor = [&](Duration duty, bool last)
    {
        if (limitFor(duty, last) > rules.duty.duty)
            state_.periodReduced = true;
    };

    auto const rest = [&]()
    {
        reduceFor(onDuty(state_.period, rules), false);
        takeRest(rules);
        onPause(PauseKind::REST, edge, false);
        visit = DurationSegment::merge(0, state_.period, node);
    };

    // A rest before the visit is free when the vehicle waits at least as
    // long, and otherwise worth taking when it leaves less excess: the
    // period so far, ended at the rest, and the visit opening the next.
    auto const wait
        = visit.duration() - state_.period.duration() - node.duration();
    // Splitting the period at a rest never overruns less than nothing, so
    // only a visit that overruns the period may be better off after a rest.
    auto const split = [&]()
    {
        auto const before = onDuty(state_.period, rules);
        auto const beforeLimit = limitFor(before, false);
        size_t const usedAfter
            = state_.reducedUsed + (beforeLimit > rules.duty.duty ? 1 : 0);
        auto const nextReducible
            = !atEnd && usedAfter < rules.duty.maxReducedRests;
        auto const alone
            = std::max<Duration>(node.duration() - node.timeWarp(), 0)
              + afterEnd;
        return over(before, beforeLimit)
               + over(alone,
                      nextReducible ? rules.duty.reducedDuty : rules.duty.duty);
    };

    if (state_.located)
    {
        if (wait >= rules.restDuration)
            rest();
        else
        {
            auto const joined = onDuty(visit, rules) + afterEnd;
            auto const keep = over(joined, limitFor(joined, atEnd));
            if (keep > 0 && split() < keep)
                rest();
        }
    }

    // A break before the service that would overrun the work clock, or a
    // rest when the break would push the period past its duty.
    if (work > 0 && state_.clockWork > 0
        && state_.clockWork + work > rules.breaks.work)
    {
        auto const paused = DurationSegment::merge(
            0, state_.period, untimed(rules.breakDuration));
        auto const pausedVisit = DurationSegment::merge(0, paused, node);
        auto const duty = onDuty(pausedVisit, rules) + afterEnd;
        if (state_.located && duty > limitFor(duty, atEnd))
            rest();
        else
        {
            takeBreak(rules);
            onPause(PauseKind::BREAK, edge, false);
            visit = pausedVisit;
        }
    }

    reduceFor(onDuty(visit, rules) + afterEnd, atEnd);
    state_.period = visit;
    state_.clockWork += work;
    state_.located = true;

    if (atEnd)
    {
        closeClocks(rules);
        closePeriod(rules, true);
    }
}

/**
 * A route's duration segment with the pauses PauseWalk places in it, folded
 * from the start depot one located node at a time. Pauses have no time window,
 * so where along its leg one falls changes no time, only the clocks and
 * periods: the segment takes each one at its leg's start.
 */
class RestedFold
{
    PauseWalk walk_;
    DurationSegment ds_;        // Up to the last committed node
    DurationSegment before_;    // ds_ and the pauses on the leg after it
    DurationSegment reload_;    // That node's segment, when it reloads
    bool afterReload_ = false;  // Whether the last committed node reloads

public:
    /**
     * Starts the fold at the start depot, whose segment is given.
     */
    void start(DurationSegment const &depot, PauseRules const &rules)
    {
        walk_.start(depot, rules);
        ds_ = depot;
        afterReload_ = false;
    }

    /**
     * Resumes the fold from a node a cached fold committed: its walk state
     * there, the route's segment as the fold left it there, and the node's
     * own segment, which opens the next trip when it is a reload depot.
     */
    void resume(PauseWalk::State const &state,
                DurationSegment const &ds,
                DurationSegment const &node,
                bool reload)
    {
        walk_.resume(state);
        ds_ = ds;
        reload_ = node;
        afterReload_ = reload;
    }

    /**
     * Drives the leg of ``edge`` into the next located node and arrives
     * there (see PauseWalk), without yet adding the node to the segment, so
     * that the caller can compare the walk's state first.
     */
    template <typename OnPause>
    void arrive(Duration edge,
                PauseKind const *fixed,
                size_t numFixed,
                DurationSegment const &node,
                Duration work,
                bool atEnd,
                PauseRules const &rules,
                OnPause &&onPause)
    {
        // A reload depot ends its trip on arrival and opens the next one with
        // its service, in its time window, as search::Route's durBefore.
        before_ = afterReload_
                      ? DurationSegment::merge(0, ds_.finaliseBack(), reload_)
                      : ds_;
        auto const add = [&](PauseKind kind, Duration at, bool isFixed)
        {
            before_
                = DurationSegment::merge(0,
                                         before_,
                                         {rules.pauseDuration(kind),
                                          0,
                                          0,
                                          std::numeric_limits<Duration>::max(),
                                          0});
            onPause(kind, at, isFixed);
        };

        walk_.leg(edge, fixed, numFixed, rules, add);
        walk_.arrive(node, work, atEnd, edge, rules, add);
    }

    /**
     * Adds the node arrive() arrived at, ``reload`` saying whether it is a
     * reload depot, which ends a trip: then only the travel there joins this
     * trip, and the depot's segment opens the next.
     */
    void commit(Duration edge, DurationSegment const &node, bool reload)
    {
        if (reload)
        {
            ds_ = DurationSegment::merge(edge, before_, {});
            reload_ = node;
        }
        else
            ds_ = DurationSegment::merge(edge, before_, node);

        afterReload_ = reload;
    }

    /**
     * Walks a stretch of ``travel`` and ``service`` in one go when no pause
     * or rest falls in it (PauseWalk::passes()): ``stretch`` is the duration
     * segment of its nodes and inner legs, and ``edge`` the leg into it.
     * Returns whether it did; if not, nothing changed.
     */
    bool pass(Duration edge,
              DurationSegment const &stretch,
              Duration travel,
              Duration service,
              PauseRules const &rules)
    {
        assert(!afterReload_);
        auto const period
            = DurationSegment::merge(edge, walk_.state().period, stretch);
        if (!walk_.passes(period, travel, service, rules))
            return false;

        walk_.passThrough(period, travel, service);
        ds_ = DurationSegment::merge(edge, ds_, stretch);
        return true;
    }

    template <typename OnPause>
    void visit(Duration edge,
               PauseKind const *fixed,
               size_t numFixed,
               DurationSegment const &node,
               Duration work,
               bool reload,
               bool atEnd,
               PauseRules const &rules,
               OnPause &&onPause)
    {
        arrive(edge, fixed, numFixed, node, work, atEnd, rules, onPause);
        commit(edge, node, reload);
    }

    [[nodiscard]] PauseWalk const &walk() const { return walk_; }

    // Up to the last committed node.
    [[nodiscard]] DurationSegment const &duration() const { return ds_; }

    // Up to the node arrive() arrived at, without it.
    [[nodiscard]] DurationSegment const &beforeNode() const { return before_; }

    [[nodiscard]] bool afterReload() const { return afterReload_; }
};
}  // namespace ex_vrp

#endif  // EX_VRP_PAUSEWALK_H
