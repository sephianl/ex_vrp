#include "Route.h"

#include <algorithm>
#include <bit>
#include <cmath>
#include <numbers>
#include <optional>
#include <ostream>
#include <utility>

using ex_vrp::ClockQuantity;
using ex_vrp::search::Route;

Route::Node::Node(size_t loc) : loc_(loc), idx_(0), trip_(0), route_(nullptr) {}

void Route::Node::assign(Route *route, size_t idx, size_t trip)
{
    idx_ = static_cast<uint32_t>(idx);
    trip_ = static_cast<uint32_t>(trip);
    route_ = route;
}

void Route::Node::unassign()
{
    idx_ = 0;
    trip_ = 0;
    route_ = nullptr;
}

ex_vrp::Cost Route::SegmentBetween::recomputePenalty(size_t profile,
                                                     size_t vehicleType) const
{
    auto const &pen = route_.data.penalties(profile);
    ex_vrp::Cost penalty = 0;

    for (size_t step = start; step <= end; ++step)
    {
        auto const location = route_.visits[step];
        penalty
            += pen[location] + route_.data.lockPenalty(vehicleType, location);
    }

    return penalty;
}

void Route::Node::pairWith(Node *partner) { partner_ = partner; }

Route::Iterator::Iterator(std::vector<Node *> const &nodes, size_t idx)
    : nodes_(&nodes), idx_(idx)
{
    ensureValidIndex();
}

void Route::Iterator::ensureValidIndex()
{
    // size() - 1 is the index of the end depot, and what's returned by
    // Route::end() - we must not exceed it.
    while (idx_ < nodes_->size() - 1 && operator*() -> isReloadDepot())
        idx_++;  // skip any intermediate reload depots

    assert(0 < idx_ && idx_ < nodes_->size());
}

bool Route::Iterator::operator==(Iterator const &other) const
{
    return nodes_ == other.nodes_ && idx_ == other.idx_;
}

Route::Node *Route::Iterator::operator*() const { return (*nodes_)[idx_]; }

Route::Iterator Route::Iterator::operator++(int)
{
    auto tmp = *this;
    ++*this;
    return tmp;
}

Route::Iterator &Route::Iterator::operator++()
{
    idx_++;
    ensureValidIndex();
    return *this;
}

Route::Route(ProblemData const &data, size_t idx, size_t vehicleType)
    : data(data),
      vehicleType_(data.vehicleType(vehicleType)),
      idx_(idx),
      hasDurationCost_(durationCostApplies(data, vehicleType_)),
      hasDurationBound_(hasDurationCost_ && vehicleType_.unitDurationCost > 0),
      hasBreakRule_(vehicleType_.hasBreakRule()),
      hasRestRule_(vehicleType_.hasRestRule()),
      reloadCost_(0),
      pauseRules_(PauseRules::of(vehicleType_)),
      transferableProfiles_(data.numProfiles()),
      loadAt(data.numLoadDimensions()),
      loadAfter(data.numLoadDimensions()),
      loadBefore(data.numLoadDimensions()),
      cumDelivery_(data.numLoadDimensions()),
      deliveriesOnly_(data.numLoadDimensions(), 0),
      load_(data.numLoadDimensions()),
      excessLoad_(data.numLoadDimensions()),
      loadedDimensions_(data.loadedDimensions())
{
    pauseFloor_ = vehicleType_.breakDuration;
    for (size_t loc = data.numDepots(); loc != data.numLocations(); ++loc)
        if (data.isBreak(loc) && data.isRest(loc))
        {
            pauseFloor_ = std::min(pauseFloor_, vehicleType_.restDuration);
            break;
        }

    clear();
}

Route::~Route() { clear(); }

Route::Iterator Route::begin() const { return Iterator(nodes, 1); }

Route::Iterator Route::end() const { return Iterator(nodes, nodes.size() - 1); }

void Route::clear()
{
    if (nodes.size() == 2)  // then the route is already empty and we have
        return;             // nothing to do.

    for (auto *node : nodes)        // only unassign if in route; node may not
        if (node->route() == this)  // be if it's been assigned to another route
            node->unassign();       // while loading a new solution into the LS

    nodes.clear();
    depots_.clear();
    numBreaks_ = 0;
    numClients_ = 0;

    depots_.emplace_back(vehicleType_.startDepot);
    depots_.emplace_back(vehicleType_.endDepot);

    for (size_t idx : {0, 1})
    {
        nodes.push_back(&depots_[idx]);
        depots_[idx].assign(this, idx, idx);
    }

    touch(0);
    update();
    assert(empty());
}

void Route::reserve(size_t size) { nodes.reserve(size); }

void Route::insert(size_t idx, Node *node)
{
    assert(0 < idx && idx < nodes.size());
    auto const isDepot = node->client() < data.numDepots();

    if (isDepot)  // is depot, so we need to insert a copy into our own memory
    {
        if (depots_.size() == depots_.capacity())  // then we reallocate and
        {                                          // must update references
            depots_.reserve(depots_.size() + 1);
            for (auto &depot : depots_)
                nodes[depot.idx()] = &depot;
        }

        node = &depots_.emplace_back(node->client());
    }

    if (numTrips() > maxTrips())
        throw std::invalid_argument("Vehicle cannot perform this many trips.");

    touch(idx);
    nodes.insert(nodes.begin() + idx, node);
    node->assign(this, idx, nodes[idx - 1]->trip());
    auto const isBreak = data.isBreak(node->client());
    numBreaks_ += isBreak;
    numClients_ += !isDepot && !isBreak;

    for (size_t after = idx; after != nodes.size(); ++after)
    {
        nodes[after]->idx_ = static_cast<uint32_t>(after);
        if (isDepot)  // then we need to bump each following trip index
            nodes[after]->trip_++;
    }
}

void Route::push_back(Node *node) { insert(nodes.size() - 1, node); }

void Route::removeWithDependents(size_t idx)
{
    auto const *partner = nodes[idx]->partner();
    if (partner && partner->route() == this
        && data.isShipmentPickup(nodes[idx]->client()))
    {
        assert(partner->idx() > idx);
        remove(partner->idx());
    }

    remove(idx);
}

void Route::remove(size_t idx)
{
    assert(0 < idx && idx < nodes.size() - 1);  // is not start or end depot
    assert(nodes[idx]->route() == this);        // must be in this route
    auto const isDepot = nodes[idx]->isReloadDepot();
    auto const isBreak = data.isBreak(nodes[idx]->client());
    numBreaks_ -= isBreak;
    numClients_ -= !isDepot && !isBreak;
    touch(idx);

    if (isDepot)
    {
        // We own this node - it's in our depots vector. We erase it, and then
        // update reload depot references that were invalidated by the erasure.
        auto const depotIdx = std::distance(depots_.data(), nodes[idx]);
        auto it = depots_.erase(depots_.begin() + depotIdx);
        for (; it != depots_.end(); ++it)
            nodes[it->idx()] = &*it;
    }
    else
        // We do not own this node, so we only unassign it.
        nodes[idx]->unassign();

    nodes.erase(nodes.begin() + idx);  // remove dangling pointer
    for (auto after = idx; after != nodes.size(); ++after)
    {
        nodes[after]->idx_ = static_cast<uint32_t>(after);
        if (isDepot)  // then we need to decrease each following trip index
            nodes[after]->trip_--;
    }

#ifndef NDEBUG
    dirty = true;
#endif
}

void Route::swap(Node *first, Node *second)
{
    assert(!first->isDepot() && !second->isDepot());

    // Each route loses one node and gains the other.
    auto const recount = [](Node const *leaving, Node const *arriving)
    {
        if (auto *route = leaving->route_)
        {
            auto const leavingBreak = route->data.isBreak(leaving->client());
            auto const arrivingBreak = route->data.isBreak(arriving->client());
            route->numBreaks_
                = route->numBreaks_ - leavingBreak + arrivingBreak;
            route->numClients_
                = route->numClients_ - !leavingBreak + !arrivingBreak;
        }
    };

    recount(first, second);
    recount(second, first);

    // TODO specialise std::swap for Node
    if (first->route_)
    {
        first->route_->touch(first->idx_);
        first->route_->nodes[first->idx_] = second;
    }

    if (second->route_)
    {
        second->route_->touch(second->idx_);
        second->route_->nodes[second->idx_] = first;
    }

    std::swap(first->route_, second->route_);
    std::swap(first->idx_, second->idx_);
    std::swap(first->trip_, second->trip_);

#ifndef NDEBUG
    if (first->route_)
        first->route_->dirty = true;

    if (second->route_)
        second->route_->dirty = true;
#endif
}

bool Route::durationCostApplies(ProblemData const &data,
                                ProblemData::VehicleType const &vehicleType)
{
    // Overtime is reachable either from a contracted end of shift, or from a
    // finite nominal shift the route can be costed for running past. Missing
    // the latter would leave delta evaluation blind to overtime whenever the
    // hard cap is unbounded.
    auto const unbounded = std::numeric_limits<Duration>::max();
    auto const hasOvertimeCost = vehicleType.unitOvertimeCost != 0
                                 && (vehicleType.overtimeStart != unbounded
                                     || vehicleType.shiftDuration != unbounded);

    // clang-format off
    return data.hasTimeWindows()
        || vehicleType.unitDurationCost != 0
        || hasOvertimeCost
        || vehicleType.pricesExtendedDrive()
        || vehicleType.maxDuration != unbounded
        || vehicleType.maxDrive != unbounded
        || vehicleType.hasBreakRule();
    // clang-format on
}

void Route::updateOpenShipments()
{
    openShipments_.resize(nodes.size());

    size_t open = 0;
    for (size_t idx = 0; idx != nodes.size(); ++idx)
    {
        auto const *partner = nodes[idx]->partner();
        if (partner && partner->route() == this)
        {
            if (data.isShipmentPickup(nodes[idx]->client()))
                open++;
            else
                open--;
        }

        openShipments_[idx] = open;
    }
}

bool Route::isShipmentClosedSlow(size_t first, size_t last) const
{
    for (size_t idx = first; idx <= last; ++idx)
    {
        auto const *partner = nodes[idx]->partner();
        if (!partner || !partner->route())
            continue;

        if (partner->route() != this || partner->idx() < first
            || partner->idx() > last)
            return false;
    }

    return true;
}

bool Route::keepsShipmentOrderSlow(size_t first,
                                   size_t last,
                                   size_t after) const
{
    for (size_t idx = first; idx <= last; ++idx)
    {
        auto const *partner = nodes[idx]->partner();
        if (!partner || partner->route() != this)
            continue;

        auto const at = partner->idx();
        if (first <= at && at <= last)
            continue;

        auto const isPickup = data.isShipmentPickup(nodes[idx]->client());
        if (isPickup ? after >= at : after < at)
            return false;
    }

    return true;
}

void Route::updateBreakLookups()
{
    // Break aliasing. The start and end depots are never breaks, so locs_[0]
    // and nextReal_.back() are their own indices and both walks stay inside.
    locs_.resize(nodes.size());
    locs_[0] = visits[0];
    for (size_t idx = 1; idx != nodes.size(); ++idx)
        locs_[idx] = data.isBreak(visits[idx]) ? locs_[idx - 1] : visits[idx];

    nextReal_.resize(nodes.size());
    nextReal_.back() = nodes.size() - 1;
    for (size_t idx = nodes.size() - 1; idx != 0; --idx)
        nextReal_[idx - 1]
            = data.isBreak(visits[idx - 1]) ? nextReal_[idx] : idx - 1;

    cumBreaks_.resize(nodes.size() + 1);
    cumBreaks_[0] = 0;
    for (size_t idx = 0; idx != nodes.size(); ++idx)
        cumBreaks_[idx + 1] = cumBreaks_[idx] + data.isBreak(visits[idx]);

    assert(cumBreaks_.back() == numBreaks_);

    cumRests_.resize(nodes.size() + 1);
    cumRests_[0] = 0;
    for (size_t idx = 0; idx != nodes.size(); ++idx)
        cumRests_[idx + 1] = cumRests_[idx] + data.isRest(visits[idx]);
}

void Route::updateClocks()
{
    if (!vehicleType_.hasBreakRule())
        return;  // nothing reads the structures without a break rule

    auto const size = nodes.size();

    resetBounds_.assign(1, 0);
    legBreaks_.assign(1, 0);
    legRests_.assign(1, false);

    stretchOf_.resize(size);
    stretchOf_[0] = 0;

    size_t breaks = 0;
    bool rests = false;
    for (size_t idx = 1; idx != size; ++idx)
    {
        if (data.isBreak(visits[idx]))
        {
            breaks++;
            rests = rests || data.isRest(visits[idx]);
        }
        else if (breaks > 0)  // then idx ends a leg carrying breaks
        {
            resetBounds_.push_back(idx);
            legBreaks_.push_back(breaks);
            legRests_.push_back(rests);
            breaks = 0;
            rests = false;
        }

        stretchOf_[idx] = resetBounds_.size() - 1;
    }

    resetBounds_.push_back(size - 1);
    legBreaks_.push_back(0);
    legRests_.push_back(false);

    updateCum<ClockQuantity::Drive>();
    updateCum<ClockQuantity::Work>();

    // A reset leg's breaks fall where the first of the stretches it continues
    // reaches its limit, so each leg reads both clocks' starts before it.
    auto const limits = vehicleType_.breakLimits();
    auto &drive = clocks_[static_cast<size_t>(ClockQuantity::Drive)];
    auto &work = clocks_[static_cast<size_t>(ClockQuantity::Work)];
    drive.close.assign(1, 0);
    drive.start.assign(1, 0);
    work.close.assign(1, 0);
    work.start.assign(1, 0);

    for (size_t r = 1; r <= numResets(); ++r)
    {
        // Breaks alias to the node before them, so cum[idx - 1] is where the
        // leg begins, and the leg's own travel is the last edge.
        auto const idx = resetBounds_[r];
        auto const ownDrive = clockAt<ClockQuantity::Drive>(idx);
        auto const ownWork = clockAt<ClockQuantity::Work>(idx);
        auto const edge = drive.cum[idx] - drive.cum[idx - 1] - ownDrive;
        auto const driveStretch = drive.cum[idx - 1] - drive.start[r - 1];
        auto const workStretch = work.cum[idx - 1] - work.start[r - 1];
        auto const leg
            = BreakPlacement::along(driveStretch, workStretch, edge, limits)
                  .withRest(legRests_[r]);

        auto const place
            = [&](ClockPrefix &prefix, Duration stretch, Duration own)
        {
            auto const across
                = DriveClock::acrossBreaks(stretch, edge, legBreaks_[r], leg);
            prefix.close.push_back(prefix.start[r - 1] + across.closed);
            prefix.start.push_back(prefix.cum[idx] - own - across.after);
        };

        place(drive, driveStretch, ownDrive);
        place(work, workStretch, ownWork);
    }

    updateStretches<ClockQuantity::Drive>();
    updateStretches<ClockQuantity::Work>();

#ifndef NDEBUG
    // The prefix answers must match a plain fold over the same nodes, and
    // the route cut before any non-break node must extend back to the whole.
    if (size < 20)
    {
        auto const &durations = data.durationMatrix(profile());
        auto const whole = foldClocks(0, size - 1, profile(), limits);
        for (size_t idx = 0; idx != size; ++idx)
        {
            auto const before
                = SegmentBefore(*this, idx).clocks(profile(), limits);
            assert(before == foldClocks(0, idx, profile(), limits));
            assert(SegmentAfter(*this, idx).clocks(profile(), limits)
                   == foldClocks(idx, size - 1, profile(), limits));

            auto const next = idx + 1;
            if (next != size && !data.isBreak(visits[next]))
                assert(SegmentAfter(*this, next)
                           .extendClocks(before,
                                         durations(locs_[idx], visits[next]),
                                         profile(),
                                         limits)
                       == whole);
        }
    }
#endif
}

template <ClockQuantity Quantity> void Route::updateCum()
{
    // Each node's own quantity is part of cum, so the carry-in sits in cum[0]
    // and every SegmentBefore sees it; the work after the end sits in
    // cum.back(), where every SegmentAfter sees it.
    auto const &durations = data.durationMatrix(profile());
    auto const size = nodes.size();
    auto &cum = clocks_[static_cast<size_t>(Quantity)].cum;

    cum.resize(size);
    cum[0] = clockAt<Quantity>(0);
    for (size_t idx = 1; idx != size; ++idx)
        cum[idx] = cum[idx - 1] + durations(locs_[idx - 1], locs_[idx])
                   + clockAt<Quantity>(idx);
}

template <ClockQuantity Quantity> void Route::updateStretches()
{
    // Stretch r, for 1 <= r < m, is closed on both sides by reset legs.
    auto const limit = vehicleType_.breakLimit(Quantity);
    auto const numResets = this->numResets();
    auto &[cum, close, start, excess, need]
        = clocks_[static_cast<size_t>(Quantity)];

    excess.assign(numResets + 1, 0);
    need.assign(numResets + 1, 0);
    for (size_t r = 2; r <= numResets; ++r)
    {
        auto const stretch = close[r] - start[r - 1];
        excess[r] = excess[r - 1] + DriveClock::clip(stretch, limit);
        need[r] = need[r - 1] + DriveClock::needOf(stretch, limit);
    }
}

void Route::updateDurationSpans() const
{
    durSpansStale_ = false;

    auto const &mat = data.durationMatrix(profile());
    auto const size = nodes.size();

    size_t levels = 0;
    while ((size_t{2} << levels) <= size)
        ++levels;

    durSpans_.resize(levels);
    for (size_t level = 0; level != levels; ++level)
    {
        auto const half = size_t{1} << level;
        auto const &halves = level == 0 ? durAt : durSpans_[level - 1];
        auto &spans = durSpans_[level];

        // A span ending before the first change since the last build holds.
        auto const width = 2 * half - 1;
        auto const clean
            = spansCleanBefore_ > width ? spansCleanBefore_ - width : size_t(0);
        auto const kept = std::min(clean, spans.size());

        spans.resize(size - 2 * half + 1);
        for (size_t idx = kept; idx < spans.size(); ++idx)
            spans[idx] = DurationSegment::merge(
                mat(locAt<true>(idx + half - 1), locAt<true>(idx + half)),
                halves[idx],
                halves[idx + half]);
    }

    spansCleanBefore_ = std::numeric_limits<size_t>::max();
}

ex_vrp::DurationSegment Route::durationOver(size_t start, size_t end) const
{
    if (durSpansStale_)
        updateDurationSpans();

    auto const &mat = data.durationMatrix(profile());
    auto const spanAt = [&](size_t idx, size_t width) -> DurationSegment const &
    {
        auto const level = std::bit_width(width) - 1;
        return level == 0 ? durAt[idx] : durSpans_[level - 1][idx];
    };

    auto remaining = end - start + 1;
    auto width = std::bit_floor(remaining);
    auto merged = spanAt(start, width);
    auto pos = start + width;
    remaining -= width;

    while (remaining != 0)
    {
        width = std::bit_floor(remaining);
        merged = DurationSegment::merge(
            mat(locAt<true>(pos - 1), locAt<true>(pos)),
            merged,
            spanAt(pos, width));
        pos += width;
        remaining -= width;
    }

    return merged;
}

ex_vrp::DurationSegment
Route::SegmentBetween::durationWithBreaks(size_t profile,
                                          size_t vehicleType) const
{
    auto const &mat = route_.data.durationMatrix(profile);

    // durAt holds this route's break and rest durations. Evaluated for a
    // vehicle type whose break or rest lasts differently, the segment's
    // breaks and rests take that type's durations, as they would once moved
    // there.
    auto const &otherType = route_.data.vehicleType(vehicleType);
    auto const swapBreaks
        = otherType.breakDuration != route_.vehicleType_.breakDuration
          || otherType.restDuration != route_.vehicleType_.restDuration;

    // Edges up to the first non-break node are skipped, as in distance(): the
    // Proposal fold travels into the segment's first() before its leading
    // breaks. That order is timing-neutral, since a break has no window.
    auto const firstReal = route_.nextReal_[start];

    // From the first real node on, the fold below is what the route's spans
    // hold, as long as the breaks keep this route's durations.
    if (profile == route_.profile() && !swapBreaks && firstReal < end
        && end - firstReal >= MIN_SPANNED_NODES)
    {
        auto lead = route_.durAt[start];
        for (size_t step = start; step != firstReal; ++step)
            lead = DurationSegment::merge(0, lead, route_.durAt[step + 1]);

        auto const into
            = mat(route_.locs_[firstReal], route_.locs_[firstReal + 1]);
        return DurationSegment::merge(
            into, lead, route_.durationOver(firstReal + 1, end));
    }

    DurationSegment const breakDS(
        otherType.breakDuration, 0, 0, std::numeric_limits<Duration>::max(), 0);
    DurationSegment const restDS(
        otherType.restDuration, 0, 0, std::numeric_limits<Duration>::max(), 0);

    auto const at = [&](size_t idx) -> DurationSegment const &
    {
        auto const client = route_.visits[idx];
        if (swapBreaks && route_.data.isBreak(client))
            return route_.data.isRest(client) ? restDS : breakDS;

        return route_.durAt[idx];
    };

    auto durSegment = at(start);

    for (size_t step = start; step != end; ++step)
    {
        Duration edge = 0;
        if (step >= firstReal)
        {
            assert(!route_.data.isBreak(route_.locs_[step])
                   && !route_.data.isBreak(route_.locs_[step + 1]));
            edge = route_.legInto(step + 1, profile);
        }

        durSegment = DurationSegment::merge(edge, durSegment, at(step + 1));
    }

    return durSegment;
}

ex_vrp::Duration
Route::restedFloor(size_t from, size_t to, Duration work, Duration drive) const
{
    assert(!dirty && hasRestRule_ && !hasBreaks_ && !hasReloads_);
    assert(from < to && to < visits.size());

    auto const tailTravel = travel_ - travelTo_[to];
    auto const tailService = clientService_ - serviceTo_[to - 1];
    return restedBefore_[from].durationFloor() + tailTravel + tailService + work
           + PauseWalk::pauseFloor(
               walkAt_[from], drive + tailTravel, pauseRules_);
}

ex_vrp::Duration Route::pausedFloor(Duration travel, Duration service) const
{
    assert(!dirty && hasBreakRule_ && !hasRestRule_);

    auto const &vehType = vehicleType_;
    auto const drive = vehType.driveCarryIn + travel;
    auto const work
        = vehType.workCarryIn + travel + service + vehType.workAfterEnd;
    auto const needed
        = std::max(DriveClock::needOf(drive, vehType.maxDriveBetweenBreaks),
                   DriveClock::needOf(work, vehType.maxWorkBetweenBreaks));
    auto const missing = needed > numBreaks_ ? needed - numBreaks_ : 0;

    return travel + service
           + static_cast<Duration>(missing) * vehType.breakDuration;
}

ex_vrp::DurationSegment Route::updatePauses(size_t from)
{
    auto const size = nodes.size();
    walkAt_.resize(size);
    restedBefore_.resize(size);
    restedAfter_.resize(size);
    excessTo_.resize(size);

    // The walk up to the last located node before `from` saw no change, so it
    // resumes there, with that node's pauses and every one before it kept.
    // A resumed walk counts its excess afresh, so the kept excess is added.
    size_t last = from == 0 ? 0 : from - 1;
    while (last != 0 && data.isBreak(visits[last]))
        --last;

    RestedFold fold;
    PauseWalk::Excess kept = {};
    if (last == 0)
    {
        fold.start(durAt[0], pauseRules_);
        walkAt_[0] = fold.walk().state();
        restedBefore_[0] = durAt[0];
        excessTo_[0] = {};
        pauses_.clear();
    }
    else
    {
        fold.resume(walkAt_[last],
                    restedBefore_[last],
                    durAt[last],
                    nodes[last]->isReloadDepot());
        kept = excessTo_[last];
        while (!pauses_.empty() && pauses_.back().idx > last)
            pauses_.pop_back();
    }

    // Pause nodes on the route are kept where they are (see PauseWalk). Each
    // takes the location of the located node before it, so the travel into a
    // located node is the difference of travelTo_ since the last one.
    std::vector<PauseKind> fixed;
    for (size_t idx = last + 1; idx != size; ++idx)
    {
        auto const client = visits[idx];
        if (data.isBreak(client))
        {
            fixed.push_back(data.isRest(client) ? PauseKind::REST
                                                : PauseKind::BREAK);
            continue;
        }

        auto const edge = travelTo_[idx] - travelTo_[last];
        auto const onPause = [&](PauseKind kind, Duration at, bool isFixed)
        { pauses_.push_back({idx, at, kind, isFixed}); };

        fold.visit(edge,
                   fixed.data(),
                   fixed.size(),
                   durAt[idx],
                   clockAt<ClockQuantity::Work>(idx),
                   nodes[idx]->isReloadDepot(),
                   idx == size - 1,
                   pauseRules_,
                   onPause);

        walkAt_[idx] = fold.walk().state();
        restedBefore_[idx] = fold.duration();
        excessTo_[idx] = kept;
        excessTo_[idx] += fold.walk().excess();
        fixed.clear();
        last = idx;
    }

    // From the end, as durAfter, with each leg's pauses before the node the
    // leg arrives at.
    restedAfter_[size - 1] = durAt[size - 1];
    auto pause = pauses_.size();
    size_t next = size - 1;
    for (size_t idx = size - 1; idx-- != 0;)
    {
        if (data.isBreak(visits[idx]))
            continue;

        auto after = nodes[next]->isReloadDepot()
                         ? restedAfter_[next].finaliseFront()
                         : restedAfter_[next];

        for (; pause != 0 && pauses_[pause - 1].idx == next; --pause)
            after = DurationSegment::merge(
                0,
                {pauseRules_.pauseDuration(pauses_[pause - 1].kind),
                 0,
                 0,
                 std::numeric_limits<Duration>::max(),
                 0},
                after);

        restedAfter_[idx] = DurationSegment::merge(
            travelTo_[next] - travelTo_[idx], durAt[idx], after);
        next = idx;
    }

    return fold.duration();
}

namespace
{
// A proposal's walk prices it, so it reports no pause.
struct IgnorePause
{
    void operator()(ex_vrp::PauseKind, ex_vrp::Duration, bool) const {}
};
}  // namespace

Route::ProposalWalk::ProposalWalk(Route const &proposed,
                                  Prune prune,
                                  Ahead const *ahead)
    : proposed_(proposed),
      data_(proposed.data),
      matrix_(proposed.data.durationMatrix(proposed.profile())),
      prune_(prune),
      ahead_(ahead)
{
}

bool Route::ProposalWalk::paused()
{
    auto const &walk = fold_.walk();
    auto const pauses = walk.numRests() + walk.numBreaks();
    if (pauses == boundedPauses_)
        return false;

    boundedPauses_ = pauses;
    return true;
}

void Route::ProposalWalk::boundPast()
{
    auto const &ahead = ahead_[segment_];
    if (!ahead.known || fold_.afterReload() || !paused())
        return;

    prunedBefore(fold_.duration(),
                 ahead.edge,
                 ahead.rest,
                 ahead.rest.drive(),
                 ahead.edge + ahead.rest.drive(),
                 excess_.total() + fold_.walk().excess().total());
}

void Route::ProposalWalk::boundWithin(Route const &route,
                                      size_t idx,
                                      size_t end)
{
    if (idx == end)
    {
        boundPast();
        return;
    }

    // The rest of the segment as its route's own duration segment, which
    // takes a reload depot or break node otherwise than the walk does, and
    // holds for this route's own profile only.
    auto const &ahead = ahead_[segment_];
    if (!ahead.known || route.hasReloads_ || route.hasBreaks_
        || route.profile() != proposed_.profile() || !paused())
        return;

    auto const rest = DurationSegment::merge(
        ahead.edge, route.durationOver(idx + 1, end), ahead.rest);
    auto const edge = matrix_(route.visits[idx], route.visits[idx + 1]);
    auto const service = route.serviceTo_[end] - route.serviceTo_[idx];
    prunedBefore(fold_.duration(),
                 edge,
                 rest,
                 rest.drive() + service,
                 edge + rest.drive(),
                 excess_.total() + fold_.walk().excess().total());
}

bool Route::ProposalWalk::pruned(std::pair<Cost, Duration> const &bound)
{
    if (!prune_(bound.first, bound.second))
        return false;

    finished_ = bound;
    stopped_ = true;
    return true;
}

void Route::ProposalWalk::located(size_t location,
                                  DurationSegment const &node,
                                  Duration work,
                                  bool reload)
{
    fold_.visit(matrix_(last_, location),
                fixed_.data(),
                fixed_.size(),
                node,
                work,
                reload,
                false,
                proposed_.pauseRules_,
                IgnorePause{});
    fixed_.clear();
    last_ = location;
    boundPast();
}

void Route::ProposalWalk::client(size_t client)
{
    ProblemData::Client const &clientData = data_.location(client);
    located(client, {clientData}, clientData.serviceDuration, false);
}

void Route::ProposalWalk::reload(size_t depot)
{
    ProblemData::Depot const &depotData = data_.location(depot);
    located(depot,
            DurationSegment::reload(depotData),
            depotData.serviceDuration,
            true);
}

void Route::ProposalWalk::pause(PauseKind kind, size_t count)
{
    fixed_.insert(fixed_.end(), count, kind);
}

void Route::ProposalWalk::pauseNode(size_t client)
{
    pause(data_.isRest(client) ? PauseKind::REST : PauseKind::BREAK, 1);
}

void Route::ProposalWalk::resume(Route const &route, size_t end)
{
    assert(&route == &proposed_);
    auto at = end;
    while (data_.isBreak(route.visits[at]))
        --at;

    fold_.resume(route.walkAt_[at],
                 route.restedBefore_[at],
                 route.durAt[at],
                 route.nodes[at]->isReloadDepot());
    excess_ = route.excessTo_[at];
    last_ = route.visits[at];
    for (auto idx = at + 1; idx <= end; ++idx)
        pauseNode(route.visits[idx]);

    started_ = true;

    if (at == end)
        boundPast();
}

bool Route::ProposalWalk::prunedBefore(DurationSegment const &walked,
                                       Duration edge,
                                       DurationSegment const &ahead,
                                       Duration aheadWork,
                                       Duration drive,
                                       Duration excess)
{
    auto const floor = walked.durationFloor() + edge + aheadWork
                       + fold_.walk().pauseFloor(drive, proposed_.pauseRules_);
    return pruned(proposed_.durationBound(
        DurationSegment::merge(edge, walked, ahead), excess, floor));
}

void Route::ProposalWalk::span(Route const &route, size_t start, size_t end)
{
    if (!started_)
    {
        assert(start == 0);
        resume(route, end);
        return;
    }

    // On the proposal's own route a node's segment, work and legs are its
    // own. A tail of it that the proposal ends with walks on as the route's
    // own walk once the two agree on a node. Until then, the tail without
    // the pauses still ahead bounds the proposal from below, as the rest of
    // any other segment does (boundWithin()).
    auto const own = &route == &proposed_;
    auto const endIdx = route.nodes.size() - 1;
    auto const mayJoin = own && lastSegment_ && end == endIdx;
    auto prev = endIdx + 1;  // the last located node of this span

    for (auto idx = start; idx <= end; ++idx)
    {
        auto const location = route.visits[idx];
        if (data_.isBreak(location))
        {
            pauseNode(location);
            continue;
        }

        auto const edge = own && prev <= endIdx
                              ? route.travelTo_[idx] - route.travelTo_[prev]
                              : matrix_(last_, location);

        if (own && fixed_.empty() && !fold_.afterReload() && !route.hasBreaks_)
            if (auto const passed = passStretch(route, idx, end, edge, mayJoin))
            {
                idx += passed - 1;
                last_ = route.visits[idx];
                prev = idx;

                if (!mayJoin)
                {
                    boundWithin(route, idx, end);
                    if (stopped_)
                        return;
                }

                continue;
            }

        auto const &node = route.durAt[idx];
        auto const reload = route.nodes[idx]->isReloadDepot();

        fold_.arrive(edge,
                     fixed_.data(),
                     fixed_.size(),
                     node,
                     route.clockAt<ClockQuantity::Work>(idx),
                     own && idx == endIdx,
                     proposed_.pauseRules_,
                     IgnorePause{});
        fixed_.clear();

        if (mayJoin)
        {
            auto const &walk = fold_.walk();
            auto const tail = [&](std::vector<DurationSegment> const &after)
            { return reload ? after[idx].finaliseFront() : after[idx]; };

            if (walk.state() == route.walkAt_[idx])
            {
                excess_ += walk.excess();
                excess_ += route.excessTo_[endIdx];
                excess_ -= route.excessTo_[idx];
                finished_ = priced(
                    DurationSegment::merge(
                        edge, fold_.beforeNode(), tail(route.restedAfter_)),
                    excess_.total());
                stopped_ = true;
                return;
            }

            if (paused())
            {
                auto const travel
                    = route.travelTo_[endIdx] - route.travelTo_[idx];
                auto const service
                    = route.clientService_ - route.serviceTo_[idx - 1];
                if (prunedBefore(fold_.beforeNode(),
                                 edge,
                                 tail(route.durAfter),
                                 travel + service,
                                 travel,
                                 excess_.total() + walk.excess().total()))
                    return;
            }
        }

        fold_.commit(edge, node, reload);
        last_ = location;
        prev = idx;

        if (!mayJoin)
        {
            boundWithin(route, idx, end);
            if (stopped_)
                return;
        }
    }
}

size_t Route::ProposalWalk::passStretch(
    Route const &route, size_t idx, size_t end, Duration edge, bool mayJoin)
{
    assert(idx > 0);
    auto const &walk = fold_.walk();
    auto const &state = walk.state();
    auto const &rules = proposed_.pauseRules_;

    // Up to the end depot, which closes the last period, and short of any
    // reload depot, which the stretch's duration segment cannot hold.
    auto const last = std::min(end, route.nodes.size() - 2);
    auto const travelFrom = route.travelTo_[idx];
    auto const serviceFrom = route.serviceTo_[idx - 1];
    auto const travelTo
        = [&](size_t to) { return edge + route.travelTo_[to] - travelFrom; };
    auto const serviceTo
        = [&](size_t to) { return route.serviceTo_[to] - serviceFrom; };

    // A join needs equal states, and so equal driving in the period, which
    // without a pause grows along the stretch exactly as the route's own.
    auto stop = idx;
    while (stop <= last && !route.nodes[stop]->isReloadDepot()
           && walk.clocksPass(travelTo(stop), serviceTo(stop), rules)
           && !(mayJoin
                && route.walkAt_[stop].periodDrive
                       == state.periodDrive + travelTo(stop)))
        ++stop;

    // Duty, waiting and time warp need the stretch's duration segment, and
    // only grow with it, so a stretch that fails is halved until one passes.
    for (auto through = stop - 1; through > idx && stop > idx;
         through = idx + (through - idx) / 2)
        if (fold_.pass(edge,
                       route.durationOver(idx, through),
                       travelTo(through),
                       serviceTo(through),
                       rules))
            return through - idx + 1;

    return 0;
}

std::pair<ex_vrp::Cost, ex_vrp::Duration> Route::ProposalWalk::cost()
{
    if (stopped_)
        return finished_;

    excess_ += fold_.walk().excess();
    return priced(fold_.duration(), excess_.total());
}

std::pair<ex_vrp::Cost, ex_vrp::Duration>
Route::ProposalWalk::priced(DurationSegment const &ds, Duration excess) const
{
    auto const &vehType = proposed_.vehicleTypeData();
    auto const summary = summarise(ds, proposed_.maxDuration(), 0, 0);
    auto const overtime = vehType.overtime(summary.endTime, summary.duration);
    auto const cost
        = proposed_.unitDurationCost() * static_cast<Cost>(summary.duration)
          + proposed_.unitOvertimeCost() * static_cast<Cost>(overtime)
          + vehType.extendedDriveCost(ds.drive());

    return std::make_pair(
        cost, summary.timeWarp + ds.driveExcess(proposed_.maxDrive()) + excess);
}

Route::DurationSummary Route::summariseWithBreaks(DurationSegment ds,
                                                  Duration maxDuration,
                                                  Duration extra,
                                                  Duration latestEnd)
{
    assert(extra > 0);

    // Lateness is the time warp of ending by latestEnd once the pauses are
    // taken, merged on as a segment, rather than read off ds.startEarly():
    // on a segment with time warp, the earliest start depends on how its
    // nodes were grouped, so a route and a proposal for it disagreed. The
    // net duration past maxDuration does not move the end, so it is taken
    // below, net of this lateness, and no minute is charged twice.
    DurationSegment const breaks(
        extra, 0, 0, std::numeric_limits<Duration>::max(), 0);
    DurationSegment const end(0, 0, 0, latestEnd, 0);
    ds = DurationSegment::merge(0, ds, breaks);
    auto const late
        = DurationSegment::merge(0, ds, end).timeWarp() - ds.timeWarp();

    auto const duration = ds.duration();
    auto const timelineWarp = ds.timeWarp() + late;
    auto const netDuration = duration - timelineWarp;
    auto const durationExcess
        = netDuration > maxDuration ? netDuration - maxDuration : 0;
    return {duration,
            timelineWarp + durationExcess,
            durationExcess,
            ds.startEarly() + duration - timelineWarp};
}

void Route::update()
{
    ++numUpdates_;

    // Prefix structures hold up to the first position that changed. The end
    // depot is always rebuilt, which makes an update with no change cheap.
    auto const from = std::min(dirtyFrom_, nodes.size() - 1);
    auto const firstStep = std::max<size_t>(from, 1);
    dirtyFrom_ = std::numeric_limits<size_t>::max();

    visits.resize(nodes.size());
    for (size_t idx = from; idx != nodes.size(); ++idx)
        visits[idx] = nodes[idx]->client();

    hasBreaks_ = numBreaks_ > 0;
    if (data.hasBreaks())
        updateBreakLookups();

    if (data.hasShipments())
        updateOpenShipments();

    // Distance.
    auto const &distMat = data.distanceMatrix(profile());

    cumDist.resize(nodes.size());
    cumDist[0] = 0;
    for (size_t idx = firstStep; idx != nodes.size(); ++idx)
    {
        auto const from = locAt<true>(idx - 1);
        auto const to = locAt<true>(idx);
        assert(!data.isBreak(from) && !data.isBreak(to));
        cumDist[idx] = cumDist[idx - 1] + distMat(from, to);
    }

    // Travel and client service, which together bound the duration of any
    // proposal built from this route's edges from below.
    auto const &durMat = data.durationMatrix(profile());

    // Kept as prefix sums too, for proposals that keep only a route's head.
    travelTo_.resize(nodes.size());
    serviceTo_.resize(nodes.size());

    travel_ = from == 0 ? Duration(0) : travelTo_[from - 1];
    clientService_ = from == 0 ? Duration(0) : serviceTo_[from - 1];
    for (size_t idx = from; idx != nodes.size(); ++idx)
    {
        if (idx != 0)
            travel_ += durMat(locAt<true>(idx - 1), locAt<true>(idx));

        auto const loc = nodes[idx]->client();
        if (loc >= data.numDepots() && !data.isBreak(loc))
        {
            ProblemData::Client const &client = data.location(loc);
            clientService_ += client.serviceDuration;
        }

        travelTo_[idx] = travel_;
        serviceTo_[idx] = clientService_;
    }

    // Trip boundaries, and each trip's excess over the per-trip distance cap.
    // A reload depot both ends one trip and starts the next, so it appears
    // once here, as the bound the two trips share.
    tripBounds_.clear();
    tripBounds_.push_back(0);
    for (size_t idx = 1; idx + 1 != nodes.size(); ++idx)
        if (nodes[idx]->isReloadDepot())
            tripBounds_.push_back(idx);
    tripBounds_.push_back(nodes.size() - 1);

    // The start and end depots are never reload depots, so every reload depot
    // on the route is a bound between them.
    hasReloads_ = tripBounds_.size() > 2;

    tripExcess_.resize(tripBounds_.size());
    tripExcess_[0] = 0;
    for (size_t trip = 0; trip + 1 != tripBounds_.size(); ++trip)
    {
        auto const distance
            = cumDist[tripBounds_[trip + 1]] - cumDist[tripBounds_[trip]];

        tripExcess_[trip + 1]
            = tripExcess_[trip]
              + std::max<Distance>(distance - maxDistancePerTrip(), 0);
    }

    // Penalties. Note the differing shapes: cumDist is edge-additive and
    // inclusive of length nodes.size(), whereas cumPenalty is node-additive
    // and an exclusive prefix of length nodes.size() + 1. Depot penalties and
    // locks are zero, so including depots in the sum is harmless. The prefix
    // is for this route's own profile and vehicle type; segments evaluated
    // for another route recompute (see SegmentBetween::penalty).
    auto const &penalties = data.penalties(profile());

    cumPenalty.resize(nodes.size() + 1);
    cumPenalty[0] = 0;
    for (size_t idx = from; idx != nodes.size(); ++idx)
        cumPenalty[idx + 1] = cumPenalty[idx] + penalties[visits[idx]]
                              + data.lockPenalty(vehicleType(), visits[idx]);

    // Which profiles could take this route's clients wholesale. The clearing
    // pass only runs when the instance forbids something, so an instance that
    // forbids nothing — every instance, by default — keeps the all-ones answer
    // for the price of one word.
    transferableProfiles_.set();

    if (auto const &masks = data.allowedProfileMasks(); !masks.empty())
    {
        // One AND per client instead of one test per client and profile.
        auto common = ~uint64_t{0};
        for (auto const *node : *this)
            common &= masks[node->client()];

        for (size_t p = 0; p != data.numProfiles(); ++p)
            if (!((common >> p) & 1))
                transferableProfiles_[p] = false;
    }
    else if (data.hasForbiddenLocations())
        for (size_t p = 0; p != data.numProfiles(); ++p)
            for (auto const *node : *this)
                if (!data.isAllowed(p, node->client()))
                {
                    transferableProfiles_[p] = false;
                    break;
                }

    // Duration.
    durAt.resize(nodes.size());

    ProblemData::Depot const &start = data.location(startDepot());
    DurationSegment const vehStart(vehicleType_, vehicleType_.startLate);
    DurationSegment const depotStart(start);
    durAt[0] = DurationSegment::merge(0, vehStart, depotStart);

    ProblemData::Depot const &end = data.location(endDepot());
    DurationSegment const depotEnd(end);
    DurationSegment const vehEnd(vehicleType_, vehicleType_.twLate);
    durAt[nodes.size() - 1] = DurationSegment::merge(0, depotEnd, vehEnd);

    for (size_t idx = firstStep; idx < nodes.size() - 1; ++idx)
    {
        auto const *node = nodes[idx];

        if (data.isBreak(node->client()))
            // A break lasts this vehicle type's break duration, in no window.
            durAt[idx] = DurationSegment(
                data.pauseDuration(vehicleType_, node->client()),
                0,
                0,
                std::numeric_limits<Duration>::max(),
                0);
        else if (!node->isReloadDepot())
        {
            ProblemData::Client const &client = data.location(node->client());
            durAt[idx] = {client};
        }
        else
        {
            ProblemData::Depot const &depot = data.location(node->client());
            durAt[idx] = DurationSegment::reload(depot);
        }
    }

    durSpansStale_ = true;

    auto const &durations = data.durationMatrix(profile());

    // A reload depot opens the trip after it, as it does in durAfter: the
    // prefix up to it ends on arrival there, and its service and window join
    // the next trip once this one is finalised.
    durBefore.resize(nodes.size());
    durBefore[0] = durAt[0];
    for (size_t idx = firstStep; idx != nodes.size(); ++idx)
    {
        auto const prev = idx - 1;
        auto const before
            = nodes[prev]->isReloadDepot()
                  ? DurationSegment::merge(
                        0, durBefore[prev].finaliseBack(), durAt[prev])
                  : durBefore[prev];

        auto const from = locAt<true>(prev);
        auto const to = locAt<true>(idx);
        assert(!data.isBreak(from) && !data.isBreak(to));
        auto const edgeDur = durations(from, to);
        DurationSegment const at
            = nodes[idx]->isReloadDepot() ? DurationSegment{} : durAt[idx];
        durBefore[idx] = DurationSegment::merge(edgeDur, before, at);
    }

    // A suffix must not look back past its own start for a location, so here
    // a break takes the location of the nearest non-break node *after* it:
    // its outgoing edge is zero, and the node before it drives on to that
    // location. That moves the drive to before the break rather than after,
    // which is timing-neutral since a break has no time window, and matches
    // how Proposal::duration() travels into a segment's first() before any
    // leading breaks.

    durAfter.resize(nodes.size());
    durAfter[nodes.size() - 1] = durAt[nodes.size() - 1];
    for (size_t next = nodes.size() - 1; next != 0; --next)
    {
        auto const idx = next - 1;
        auto const after = nodes[next]->isReloadDepot()
                               ? durAfter[next].finaliseFront()
                               : durAfter[next];

        auto const from = visits[realAt<true>(idx)];
        auto const to = visits[realAt<true>(next)];
        assert(!data.isBreak(from) && !data.isBreak(to));
        auto const edgeDur = durations(from, to);
        durAfter[idx] = DurationSegment::merge(edgeDur, durAt[idx], after);
    }

    updateClocks();

    // An empty route is not driven, so it takes no rest; proposals that fill
    // it still resume from its walk.
    auto const walked = hasRestRule_ && !empty();
    auto const rested = hasRestRule_ ? updatePauses(from) : DurationSegment();
    if (!walked)
        pauses_.clear();

    // Load. A dimension nothing loads holds only empty segments, so its load
    // and excess stay at the zero they start at, and nothing reads its
    // segments: delta evaluation asks only about loaded dimensions.
    for (auto const dim : loadedDimensions_)
    {
        auto const capacity = vehicleType_.capacity[dim];

        loadAt[dim].resize(nodes.size());
        loadAt[dim][0] = {vehicleType_, dim};  // initial load
        loadAt[dim][nodes.size() - 1] = {};

        for (size_t idx = firstStep; idx < nodes.size() - 1; ++idx)
            loadAt[dim][idx] = nodes[idx]->isReloadDepot()
                                   ? LoadSegment{}
                                   : LoadSegment{data, visits[idx], dim};

        cumDelivery_[dim].resize(nodes.size() + 1);
        cumDelivery_[dim][0] = 0;
        deliveriesOnly_[dim] = true;
        for (size_t idx = 0; idx != nodes.size(); ++idx)
        {
            auto const &node = loadAt[dim][idx];
            cumDelivery_[dim][idx + 1]
                = cumDelivery_[dim][idx] + node.delivery();
            deliveriesOnly_[dim] = deliveriesOnly_[dim] && node.pickup() == 0
                                   && node.delivery() >= 0
                                   && node.load() == node.delivery();
        }

        loadBefore[dim].resize(nodes.size());
        loadBefore[dim][0] = loadAt[dim][0];
        for (size_t idx = firstStep; idx != nodes.size(); ++idx)
        {
            auto const prev = idx - 1;
            if (nodes[prev]->isReloadDepot())
                loadBefore[dim][idx] = LoadSegment::merge(
                    loadBefore[dim][prev].finalise(capacity), loadAt[dim][idx]);
            else
                loadBefore[dim][idx] = LoadSegment::merge(loadBefore[dim][prev],
                                                          loadAt[dim][idx]);
        }

        load_[dim] = 0;
        excessLoad_[dim]
            = loadBefore[dim][nodes.size() - 1].excessLoad(capacity);
        for (auto it = depots_.begin() + 1; it != depots_.end(); ++it)
            load_[dim] += loadBefore[dim][it->idx()].load();

        loadAfter[dim].resize(nodes.size());
        loadAfter[dim][nodes.size() - 1] = loadAt[dim][nodes.size() - 1];
        for (size_t idx = nodes.size() - 1; idx != 0; --idx)
        {
            auto const prev = idx - 1;
            if (nodes[idx]->isReloadDepot())
                loadAfter[dim][prev] = LoadSegment::merge(
                    loadAt[dim][prev], loadAfter[dim][idx].finalise(capacity));
            else
                loadAfter[dim][prev] = LoadSegment::merge(loadAt[dim][prev],
                                                          loadAfter[dim][idx]);
        }
    }

    // These cost components are separately cached as well because they are
    // requested *a lot*.
    distance_ = cumDist.back();
    excessDistance_
        = std::max<Distance>(distance_ - maxDistance(), 0) + tripExcess_.back();
    distanceCost_ = unitDistanceCost() * static_cast<Cost>(distance_);
    penaltyCost_ = cumPenalty.back();

    // Clock overrun is priced as the breaks that would fix it, as in
    // Proposal::duration(); the true overrun is kept for BreakRepair. Under a
    // rest rule the walk placed every break and rest, so none is virtual, and
    // what none fixes is time warp, as in ex_vrp::Route.
    totalDutyExcess_ = 0;
    if (walked)
    {
        auto const &excess = excessTo_.back();
        totalClockExcess_ = excess.drive + excess.work;
        totalDutyExcess_ = excess.total();
        virtualBreaks_ = 0;
    }
    else
    {
        auto const clocks = wholeClocks();
        auto const limits = vehicleType_.breakLimits();
        totalClockExcess_ = clocks.overrun(limits);
        virtualBreaks_
            = vehicleType_.hasBreakRule() ? clocks.missing(limits) : 0;
    }

    auto const extra
        = static_cast<Duration>(virtualBreaks_) * vehicleType_.breakDuration;
    auto const summary = walked ? summarise(rested, maxDuration(), 0, 0)
                                : summarise(durAfter[0],
                                            maxDuration(),
                                            extra,
                                            durAt.back().startLate());

    duration_ = summary.duration;
    timeWarp_ = summary.timeWarp;
    durationExcess_ = summary.durationExcess;
    auto const driveExcess = durAfter[0].driveExcess(maxDrive());

    // Save DurationSegment-only values before forbidden window corrections.
    // Proposal::duration() also uses DurationSegment without forbidden window
    // awareness, so delta evaluation must subtract these DS-only values (not
    // the corrected ones) to keep the delta consistent. Drive excess is not a
    // shift along the timeline, so the DS-only end time and overtime below
    // come from the summary alone, and the excess is folded into timeWarpDS_
    // only afterwards, to match Proposal::duration().
    auto const durationDS = duration_;
    timeWarpDS_ = timeWarp_ + driveExcess + totalDutyExcess_;

    // Clock time at which the route ends. The DurationSegment view is the
    // right answer only while no forbidden window is in play; once one is, the
    // walk below tracks the real end time, and timeWarp_ picks up violation
    // penalties that are not shifts along the timeline and so must not be
    // subtracted from it.
    auto endTime = summary.endTime;

    // Account for forbidden time windows: the vehicle must be idle at the
    // depot during these periods, so no travel, service, or reloading may
    // occur.  We check at EVERY node (not just clients).
    //
    // Violations at non-depot locations (vehicle idle or serving at a client
    // during a forbidden window) are added to timeWarp_ so the solver treats
    // them as hard constraint violations, forcing a depot return.
    if (!vehicleType_.forbiddenWindows.empty())
    {
        auto const &durations = data.durationMatrix(profile());
        auto now = durAfter[0].startEarly();
        Duration totalForbiddenDelay = 0;
        Duration forbiddenTimeWarp = 0;

        for (size_t idx = 0; idx != nodes.size(); ++idx)
        {
            if (idx > 0)
            {
                auto const from = locAt<true>(idx - 1);
                auto const to = locAt<true>(idx);
                assert(!data.isBreak(from) && !data.isBreak(to));
                now += durations(from, to);
            }

            if (idx == nodes.size() - 1)  // missing breaks, as in summarise()
                now += extra;

            // Check forbidden window at every node (client, reload depot,
            // end depot) — not just clients.
            auto const advanced
                = advancePastForbidden(now, vehicleType_.forbiddenWindows);
            if (advanced != now)
            {
                auto const delay = advanced - now;
                if (nodes[idx]->isDepot() || nodes[idx]->isReloadDepot())
                {
                    if (idx > 0)
                    {
                        // Vehicle arrived at depot during forbidden window.
                        // It wasn't at the depot from fStart to now —
                        // violation.
                        for (auto const &[fStart, fEnd] :
                             vehicleType_.forbiddenWindows)
                        {
                            if (now >= fStart && now < fEnd)
                            {
                                forbiddenTimeWarp += now - fStart;
                                break;
                            }
                        }
                    }
                    totalForbiddenDelay += delay;
                }
                else
                    forbiddenTimeWarp += delay;
                now = advanced;
            }

            // Then advance past service/wait as appropriate.
            if (!nodes[idx]->isDepot() && !nodes[idx]->isReloadDepot())
            {
                ProblemData::Client const &client
                    = data.location(nodes[idx]->client());
                auto const arrivalTime = now;
                auto const wait
                    = client.twEarly > now ? client.twEarly - now : Duration(0);
                // durAt holds the service duration, or a break's duration.
                now += wait + durAt[idx].duration();

                // The vehicle is physically at this client from
                // arrivalTime until now (after service).  Any overlap
                // with a forbidden window is a constraint violation —
                // the vehicle should be at the depot instead.
                for (auto const &[fStart, fEnd] : vehicleType_.forbiddenWindows)
                {
                    auto const oStart = std::max(arrivalTime, fStart);
                    auto const oEnd = std::min(now, fEnd);
                    if (oStart < oEnd)
                        forbiddenTimeWarp += oEnd - oStart;
                }
            }
            else if (nodes[idx]->isReloadDepot())
            {
                ProblemData::Depot const &depot
                    = data.location(nodes[idx]->client());
                now = std::max(now, depot.twEarly) + depot.serviceDuration;

                // After reload service, the vehicle may now be in a
                // forbidden window.  Wait at the depot until it ends.
                auto const afterReload
                    = advancePastForbidden(now, vehicleType_.forbiddenWindows);
                if (afterReload != now)
                {
                    totalForbiddenDelay += afterReload - now;
                    now = afterReload;
                }

                // Lookahead: if the next node is a client, check whether
                // the vehicle would be present at that client's location
                // during a forbidden window (idle or serving).  If so,
                // wait at the depot instead.
                if (idx + 1 < nodes.size() && !nodes[idx + 1]->isDepot()
                    && !nodes[idx + 1]->isReloadDepot())
                {
                    auto const from = locAt<true>(idx);
                    auto const to = locAt<true>(idx + 1);
                    assert(!data.isBreak(from) && !data.isBreak(to));
                    auto const travel = durations(from, to);
                    auto const arrive = now + travel;
                    ProblemData::Client const &next
                        = data.location(nodes[idx + 1]->client());
                    auto const svcStart = std::max(arrive, next.twEarly);
                    auto const svcEnd = svcStart + durAt[idx + 1].duration();

                    for (auto const &[fStart, fEnd] :
                         vehicleType_.forbiddenWindows)
                    {
                        // Vehicle would be at the client during
                        // [fStart, fEnd): arriving/serving overlaps the
                        // forbidden window.
                        if (arrive < fEnd && svcEnd > fStart)
                        {
                            if (fEnd > now)
                            {
                                totalForbiddenDelay += fEnd - now;
                                now = fEnd;
                            }
                            break;
                        }
                    }
                }
            }
        }

        duration_ += totalForbiddenDelay;
        timeWarp_ += forbiddenTimeWarp;

        // The DS-based timeWarp_ was computed without forbidden delays.
        // If the delays push the vehicle's end time past twLate, the
        // additional excess must be added to timeWarp_.
        auto const dsEndTime = durAfter[0].startEarly() + durationDS;
        auto const dsEndExcess = dsEndTime > vehicleType_.twLate
                                     ? dsEndTime - vehicleType_.twLate
                                     : Duration(0);
        auto const actualEndExcess = now > vehicleType_.twLate
                                         ? now - vehicleType_.twLate
                                         : Duration(0);
        if (actualEndExcess > dsEndExcess)
            timeWarp_ += actualEndExcess - dsEndExcess;

        endTime = now;
    }

    timeWarp_ += driveExcess + totalDutyExcess_;
    driveExcess_ = driveExcess;

    // Waiting never changes how long the vehicle drove, so the DS-only and
    // the corrected duration cost price the same extended drive.
    auto const extendedDriveCost
        = vehicleType_.extendedDriveCost(durAfter[0].drive());

    overtime_ = vehicleType_.overtime(endTime, duration_);
    durationCost_ = unitDurationCost() * static_cast<Cost>(duration_)
                    + unitOvertimeCost() * static_cast<Cost>(overtime_)
                    + extendedDriveCost;

    auto const overtimeDS = vehicleType_.overtime(summary.endTime, durationDS);
    durationCostDS_ = unitDurationCost() * static_cast<Cost>(durationDS)
                      + unitOvertimeCost() * static_cast<Cost>(overtimeDS)
                      + extendedDriveCost;

    deltaBaseCost_ = distanceCost_ + penaltyCost_ + durationCostDS_;
    hasDeltaExcess_ = excessDistance_ != 0 || timeWarpDS_ != 0
                      || std::any_of(excessLoad_.begin(),
                                     excessLoad_.end(),
                                     [](Load excess) { return excess != 0; });

    // Calculate reload cost from all reload depots (excludes start/end depots)
    reloadCost_ = 0;
    for (size_t idx = 1; idx != nodes.size() - 1; ++idx)
    {
        if (nodes[idx]->isReloadDepot())
        {
            ProblemData::Depot const &depot
                = data.location(nodes[idx]->client());
            reloadCost_ += depot.reloadCost;
        }
    }

#ifndef NDEBUG
    dirty = false;
#endif
}

bool Route::operator==(Route const &other) const
{
    assert(!dirty && !other.dirty);

    // First compare simple attributes, since that's a quick and cheap check.
    // Only when these are the same we test if the visits are all equal.
    // clang-format off
    return distance_ == other.distance_
        && duration_ == other.duration_
        && timeWarp_ == other.timeWarp_
        && vehicleType_ == other.vehicleType_
        && visits == other.visits;
    // clang-format on
}

bool Route::operator==(ex_vrp::Route const &other) const
{
    assert(!dirty);

    // clang-format off
    bool const simpleChecks = distance_ == other.distance()
                              && duration_ == other.duration()
                              && timeWarp_ == other.timeWarp()
                              && vehicleType() == other.vehicleType()
                              && numTrips() == other.numTrips()
                              && size() - numDepots() == other.size();
    // clang-format on

    if (!simpleChecks)
        return false;

    size_t idx = 0;
    for (auto const &trip : other.trips())
    {
        if (trip.startDepot() != visits[idx++])
            return false;  // not the same reload depot

        for (auto const visit : trip)
            if (visit != visits[idx++])
                return false;
    }

    return true;
}

std::ostream &operator<<(std::ostream &out, Route const &route)
{
    for (size_t idx = 1; idx != route.size() - 1; ++idx)
    {
        if (idx != 1)
            out << ' ';

        if (route[idx]->isReloadDepot())
            out << '|';
        else
            out << *route[idx];
    }

    return out;
}

std::ostream &operator<<(std::ostream &out, Route::Node const &node)
{
    return out << node.client();
}
