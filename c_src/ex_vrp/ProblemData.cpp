#include "ProblemData.h"

#include <algorithm>
#include <cstring>
#include <numeric>
#include <stdexcept>

using ex_vrp::Distance;
using ex_vrp::Duration;
using ex_vrp::Load;
using ex_vrp::Matrix;
using ex_vrp::ProblemData;

namespace
{
// Small local helper for what is essentially strdup() from the C23 standard,
// which my compiler does not (yet) have. See here for the actual recipe:
// https://stackoverflow.com/a/252802/4316405 (modified to use new instead of
// malloc). We do all this so we can use C-style strings, rather than C++'s
// std::string, which are much larger objects.
static char *duplicate(char const *src)
{
    char *dst = new char[std::strlen(src) + 1];  // space for src + null
    std::strcpy(dst, src);
    return dst;
}

// Pad vec1 with zeroes to the size of vec1 and vec2, whichever is larger.
auto &pad(auto &vec1, auto const &vec2)
{
    vec1.resize(std::max(vec1.size(), vec2.size()));
    return vec1;
}

bool isNegative(auto value) { return value < 0; }

// Small helper that determines if the time windows of a and b overlap.
bool hasTimeOverlap(auto const &a, auto const &b)
{
    // See https://stackoverflow.com/a/325964/4316405.
    return a.twEarly <= b.twLate && a.twLate >= b.twEarly;
}

bool hasTimeWindow(auto const &arg)
{
    auto const hasTw = arg.twEarly != 0
                       || arg.twLate != std::numeric_limits<Duration>::max();

    if constexpr (requires { arg.startLate; })
        return hasTw || arg.startLate != std::numeric_limits<Duration>::max();

    return hasTw;
}

// An empty penalty argument means "no penalties anywhere". Materialising that
// to full size here keeps every read site unconditional.
std::vector<std::vector<ex_vrp::Cost>>
normalisePenalties(std::vector<std::vector<ex_vrp::Cost>> penalties,
                   size_t numProfiles,
                   size_t numLocations)
{
    if (!penalties.empty())
        return penalties;

    // Deliberately parenthesised: the braced form would select the
    // initializer_list constructor and build a two-element vector.
    return std::vector<std::vector<ex_vrp::Cost>>(
        numProfiles, std::vector<ex_vrp::Cost>(numLocations, 0));
}

// For each profile, the first profile with exactly the same penalties, so
// that two profiles can be told to share them with one comparison.
std::vector<size_t>
penaltyClasses(std::vector<std::vector<ex_vrp::Cost>> const &penalties)
{
    std::vector<size_t> classes(penalties.size());
    for (size_t profile = 0; profile != penalties.size(); ++profile)
    {
        classes[profile] = profile;
        for (size_t other = 0; other != profile; ++other)
            if (penalties[other] == penalties[profile])
            {
                classes[profile] = classes[other];
                break;
            }
    }

    return classes;
}

bool anyPenalty(std::vector<std::vector<ex_vrp::Cost>> const &penalties)
{
    return std::any_of(penalties.begin(),
                       penalties.end(),
                       [](auto const &profile)
                       {
                           return std::any_of(profile.begin(),
                                              profile.end(),
                                              [](auto const penalty)
                                              { return penalty != 0; });
                       });
}

// An empty allowed argument means "everything is reachable".
std::vector<ex_vrp::DynamicBitset>
normaliseAllowed(std::vector<ex_vrp::DynamicBitset> allowed,
                 size_t numProfiles,
                 size_t numLocations)
{
    if (!allowed.empty())
        return allowed;

    ex_vrp::DynamicBitset all(numLocations);
    all.set();

    return std::vector<ex_vrp::DynamicBitset>(numProfiles, all);
}

// See ProblemData::allowedProfiles_.
std::vector<uint64_t>
transposeAllowed(std::vector<ex_vrp::DynamicBitset> const &allowed,
                 bool hasForbidden,
                 size_t numLocations)
{
    if (!hasForbidden || allowed.size() > 64)
        return {};

    std::vector<uint64_t> masks(numLocations, 0);
    for (size_t profile = 0; profile != allowed.size(); ++profile)
        for (size_t loc = 0; loc != numLocations; ++loc)
            if (loc < allowed[profile].size() && allowed[profile][loc])
                masks[loc] |= uint64_t{1} << profile;

    return masks;
}

// See ProblemData::isHardToPlace. Profiles are grouped into reachability
// classes by their allowed set first, so that profiles which differ only in
// matrices or penalties, such as one per departure hour, count once.
std::vector<bool>
hardToPlaceLocations(std::vector<ex_vrp::DynamicBitset> const &allowed,
                     bool hasForbidden,
                     size_t numDepots,
                     size_t numLocations)
{
    std::vector<bool> hard(numLocations, false);
    if (!hasForbidden)  // then every profile is in one class
        return hard;

    // One representative profile per reachability class.
    std::vector<size_t> classes;
    for (size_t profile = 0; profile != allowed.size(); ++profile)
        if (std::none_of(classes.begin(),
                         classes.end(),
                         [&](size_t other)
                         { return allowed[other] == allowed[profile]; }))
            classes.push_back(profile);

    if (classes.size() <= 2)
        return hard;

    for (size_t loc = numDepots; loc != numLocations; ++loc)
    {
        size_t reaching = 0;
        for (auto const profile : classes)
            if (allowed[profile][loc])
                reaching++;

        hard[loc] = reaching <= 2;
    }

    return hard;
}

// An empty profiles argument means one profile per matrix pair, replacing no
// row: what every model meant before profiles could share matrices.
std::vector<ProblemData::Profile>
normaliseProfiles(std::vector<ProblemData::Profile> profiles,
                  size_t numMatrices)
{
    if (!profiles.empty())
        return profiles;

    std::vector<ProblemData::Profile> oneEach(numMatrices);
    for (size_t matrix = 0; matrix != numMatrices; ++matrix)
        oneEach[matrix].matrix = matrix;

    return oneEach;
}

// Built before validate() runs, which rejects the profiles these views cannot
// serve. A profile naming a matrix that does not exist gets an empty one in
// the meantime, so that validate() reports it rather than this reading past
// the end.
template <typename T, typename Row>
std::vector<ex_vrp::MatrixView<T>>
profileViews(std::vector<ex_vrp::Matrix<T>> const &matrices,
             std::vector<ProblemData::Profile> const &profiles,
             Row const ProblemData::Profile::*row)
{
    static ex_vrp::Matrix<T> const missing;

    std::vector<ex_vrp::MatrixView<T>> views;
    views.reserve(profiles.size());

    for (auto const &profile : profiles)
    {
        auto const &base = profile.matrix < matrices.size()
                               ? matrices[profile.matrix]
                               : missing;
        views.emplace_back(base, profile.overrideRow, (profile.*row).data());
    }

    return views;
}

std::vector<bool> clientFlags(size_t numDepots,
                              std::vector<ProblemData::Client> const &clients,
                              bool const ProblemData::Client::*flag)
{
    std::vector<bool> flags(numDepots, false);
    for (auto const &client : clients)
        flags.push_back(client.*flag);

    return flags;
}

bool putsLoadIn(std::vector<ex_vrp::Load> const &loads, size_t dimension)
{
    return dimension < loads.size() && loads[dimension] != 0;
}

// Built before validate() runs, so a shipment naming a location that does not
// exist is skipped here and reported there. A location in two shipments keeps
// the last; validate() reports that too.
std::vector<size_t>
shipmentOfLocation(size_t numLocations,
                   std::vector<ProblemData::Shipment> const &shipments)
{
    std::vector<size_t> shipmentOf(numLocations,
                                   std::numeric_limits<size_t>::max());

    for (size_t idx = 0; idx != shipments.size(); ++idx)
        for (auto const location :
             {shipments[idx].pickup, shipments[idx].delivery})
            if (location < numLocations)
                shipmentOf[location] = idx;

    return shipmentOf;
}

std::vector<ex_vrp::Load>
signedShipmentLoads(size_t numLocations,
                    size_t numLoadDimensions,
                    std::vector<ProblemData::Shipment> const &shipments)
{
    if (shipments.empty())
        return {};

    std::vector<ex_vrp::Load> loads(numLocations * numLoadDimensions, 0);
    for (auto const &shipment : shipments)
    {
        if (shipment.pickup >= numLocations
            || shipment.delivery >= numLocations)
            continue;

        auto const numDims
            = std::min(numLoadDimensions, shipment.amount.size());
        for (size_t dim = 0; dim != numDims; ++dim)
        {
            loads[shipment.pickup * numLoadDimensions + dim]
                += shipment.amount[dim];
            loads[shipment.delivery * numLoadDimensions + dim]
                -= shipment.amount[dim];
        }
    }

    return loads;
}

std::vector<size_t>
dimensionsWithLoad(size_t numLoadDimensions,
                   std::vector<ProblemData::Client> const &clients,
                   std::vector<ProblemData::VehicleType> const &vehicleTypes,
                   std::vector<ProblemData::Shipment> const &shipments)
{
    auto const isLoaded = [&](size_t dimension)
    {
        return std::any_of(clients.begin(),
                           clients.end(),
                           [&](auto const &client)
                           {
                               return putsLoadIn(client.delivery, dimension)
                                      || putsLoadIn(client.pickup, dimension);
                           })
               || std::any_of(
                   vehicleTypes.begin(),
                   vehicleTypes.end(),
                   [&](auto const &type)
                   { return putsLoadIn(type.initialLoad, dimension); })
               || std::any_of(
                   shipments.begin(),
                   shipments.end(),
                   [&](auto const &shipment)
                   { return putsLoadIn(shipment.amount, dimension); });
    };

    std::vector<size_t> dimensions;
    for (size_t dimension = 0; dimension != numLoadDimensions; ++dimension)
        if (isLoaded(dimension))
            dimensions.push_back(dimension);

    return dimensions;
}

// For each vehicle type, the exclusive groups it is in. Out-of-range members
// are left for validate() to refuse.
std::vector<std::vector<size_t>>
typeExclusiveGroups(std::vector<std::vector<size_t>> const &groups,
                    size_t numVehicleTypes)
{
    if (groups.empty())
        return {};

    std::vector<std::vector<size_t>> ofType(numVehicleTypes);
    for (size_t group = 0; group != groups.size(); ++group)
        for (auto const vehType : groups[group])
            if (vehType < numVehicleTypes)
                ofType[vehType].push_back(group);

    return ofType;
}
}  // namespace

ProblemData::Client::Client(std::vector<Load> delivery,
                            std::vector<Load> pickup,
                            Duration serviceDuration,
                            Duration twEarly,
                            Duration twLate,
                            Duration releaseTime,
                            Cost prize,
                            bool required,
                            std::optional<size_t> group,
                            std::string name,
                            bool isBreak,
                            bool isRest)
    : serviceDuration(serviceDuration),
      twEarly(twEarly),
      twLate(twLate),
      delivery(pad(delivery, pickup)),
      pickup(pad(pickup, delivery)),
      releaseTime(releaseTime),
      prize(prize),
      required(required),
      group(group),
      name(duplicate(name.data())),
      isBreak(isBreak),
      isRest(isRest)
{
    assert(delivery.size() == pickup.size());

    if (std::any_of(delivery.begin(), delivery.end(), isNegative<Load>))
        throw std::invalid_argument("delivery amounts must be >= 0.");

    if (std::any_of(pickup.begin(), pickup.end(), isNegative<Load>))
        throw std::invalid_argument("pickup amounts must be >= 0.");

    if (serviceDuration < 0)
        throw std::invalid_argument("service_duration must be >= 0.");

    if (twEarly > twLate)
        throw std::invalid_argument("tw_early must be <= tw_late.");

    if (twEarly < 0)
        throw std::invalid_argument("tw_early must be >= 0.");

    if (releaseTime > twLate)
        throw std::invalid_argument("release_time must be <= tw_late");

    if (releaseTime < 0)
        throw std::invalid_argument("release_time must be >= 0.");

    if (prize < 0)
        throw std::invalid_argument("prize must be >= 0.");

    // Routes place a break next to the drive it splits in either order (see
    // search::Route::update()), which is only timing-neutral when the break
    // is a pure delay: no window to wait for or miss, and no release time.
    if (isBreak
        && (twEarly != 0 || twLate != std::numeric_limits<Duration>::max()
            || releaseTime != 0))
        throw std::invalid_argument(
            "break clients must not have a time window or release time.");

    // A break lasts its route's VehicleType::breakDuration. A service
    // duration here would be silently ignored, so it is refused instead.
    if (isBreak && serviceDuration != 0)
        throw std::invalid_argument(
            "break clients take their duration from the vehicle type's "
            "break_duration, not a service duration.");

    // A pool holds spares no route takes, and a required one left over would
    // count as missing forever.
    if (isBreak && required)
        throw std::invalid_argument("break clients must not be required.");

    // A rest is a kind of break: without the flag it would be a real client
    // with a location, which a rest never is.
    if (isRest && !isBreak)
        throw std::invalid_argument("rest clients must be break clients.");
}

ProblemData::Client::Client(Client const &client)
    : serviceDuration(client.serviceDuration),
      twEarly(client.twEarly),
      twLate(client.twLate),
      delivery(client.delivery),
      pickup(client.pickup),
      releaseTime(client.releaseTime),
      prize(client.prize),
      required(client.required),
      group(client.group),
      name(duplicate(client.name)),
      isBreak(client.isBreak),
      isRest(client.isRest)
{
}

ProblemData::Client::Client(Client &&client)
    : serviceDuration(client.serviceDuration),
      twEarly(client.twEarly),
      twLate(client.twLate),
      delivery(std::move(client.delivery)),
      pickup(std::move(client.pickup)),
      releaseTime(client.releaseTime),
      prize(client.prize),
      required(client.required),
      group(client.group),
      name(client.name),  // we can steal
      isBreak(client.isBreak),
      isRest(client.isRest)
{
    client.name = nullptr;  // stolen
}

ProblemData::Client::~Client() { delete[] name; }

bool ProblemData::Client::operator==(Client const &other) const
{
    // clang-format off
    return delivery == other.delivery
        && pickup == other.pickup
        && serviceDuration == other.serviceDuration
        && twEarly == other.twEarly
        && twLate == other.twLate
        && releaseTime == other.releaseTime
        && prize == other.prize
        && required == other.required
        && group == other.group
        && std::strcmp(name, other.name) == 0
        && isBreak == other.isBreak
        && isRest == other.isRest;
    // clang-format on
}

ProblemData::ClientGroup::ClientGroup(std::vector<size_t> clients,
                                      bool required,
                                      std::string name)
    : required(required), name(duplicate(name.data()))
{
    for (auto const client : clients)
        addClient(client);
}

ProblemData::ClientGroup::ClientGroup(ClientGroup const &group)
    : clients_(group.clients_),
      required(group.required),
      name(duplicate(group.name))
{
}

ProblemData::ClientGroup::ClientGroup(ClientGroup &&group)
    : clients_(std::move(group.clients_)),
      required(group.required),
      name(group.name)  // we can steal
{
    group.name = nullptr;  // stolen
}

bool ProblemData::ClientGroup::operator==(ClientGroup const &other) const
{
    // clang-format off
    return clients_ == other.clients_
        && required == other.required
        && mutuallyExclusive == other.mutuallyExclusive
        && std::strcmp(name, other.name) == 0;
    // clang-format on
}

ProblemData::ClientGroup::~ClientGroup() { delete[] name; }

bool ProblemData::ClientGroup::empty() const { return clients_.empty(); }

size_t ProblemData::ClientGroup::size() const { return clients_.size(); }

std::vector<size_t>::const_iterator ProblemData::ClientGroup::begin() const
{
    return clients_.begin();
}

std::vector<size_t>::const_iterator ProblemData::ClientGroup::end() const
{
    return clients_.end();
}

std::vector<size_t> const &ProblemData::ClientGroup::clients() const
{
    return clients_;
}

void ProblemData::ClientGroup::addClient(size_t client)
{
    if (std::find(clients_.begin(), clients_.end(), client) != clients_.end())
        throw std::invalid_argument("Client already in group.");

    clients_.push_back(client);
}

void ProblemData::ClientGroup::clear() { clients_.clear(); }

ProblemData::SameVehicleGroup::SameVehicleGroup(std::vector<size_t> clients,
                                                std::string name)
    : name(duplicate(name.data()))
{
    for (auto const client : clients)
        addClient(client);
}

ProblemData::SameVehicleGroup::SameVehicleGroup(SameVehicleGroup const &group)
    : clients_(group.clients_), name(duplicate(group.name))
{
}

ProblemData::SameVehicleGroup::SameVehicleGroup(SameVehicleGroup &&group)
    : clients_(std::move(group.clients_)), name(group.name)  // we can steal
{
    group.name = nullptr;  // stolen
}

bool ProblemData::SameVehicleGroup::operator==(
    SameVehicleGroup const &other) const
{
    // clang-format off
    return clients_ == other.clients_
        && std::strcmp(name, other.name) == 0;
    // clang-format on
}

ProblemData::SameVehicleGroup::~SameVehicleGroup() { delete[] name; }

bool ProblemData::SameVehicleGroup::empty() const { return clients_.empty(); }

size_t ProblemData::SameVehicleGroup::size() const { return clients_.size(); }

std::vector<size_t>::const_iterator ProblemData::SameVehicleGroup::begin() const
{
    return clients_.begin();
}

std::vector<size_t>::const_iterator ProblemData::SameVehicleGroup::end() const
{
    return clients_.end();
}

std::vector<size_t> const &ProblemData::SameVehicleGroup::clients() const
{
    return clients_;
}

void ProblemData::SameVehicleGroup::addClient(size_t client)
{
    if (std::find(clients_.begin(), clients_.end(), client) != clients_.end())
        throw std::invalid_argument("Client already in same-vehicle group.");

    clients_.push_back(client);
}

void ProblemData::SameVehicleGroup::clear() { clients_.clear(); }

ProblemData::Shipment::Shipment(size_t pickup,
                                size_t delivery,
                                std::vector<Load> amount)
    : pickup(pickup), delivery(delivery), amount(std::move(amount))
{
    if (pickup == delivery)
        throw std::invalid_argument(
            "Shipment pickup and delivery must differ.");

    if (std::any_of(this->amount.begin(), this->amount.end(), isNegative<Load>))
        throw std::invalid_argument("Shipment amounts must be >= 0.");
}

ProblemData::Depot::Depot(Duration twEarly,
                          Duration twLate,
                          Duration serviceDuration,
                          Cost reloadCost,
                          std::string name)
    : twEarly(twEarly),
      twLate(twLate),
      serviceDuration(serviceDuration),
      reloadCost(reloadCost),
      name(duplicate(name.data()))
{
    if (twEarly > twLate)
        throw std::invalid_argument("tw_early must be <= tw_late.");

    if (twEarly < 0)
        throw std::invalid_argument("tw_early must be >= 0.");

    if (serviceDuration < 0)
        throw std::invalid_argument("service_duration must be >= 0.");

    if (reloadCost < 0)
        throw std::invalid_argument("reload_cost must be >= 0.");
}

ProblemData::Depot::Depot(Depot const &depot)
    : twEarly(depot.twEarly),
      twLate(depot.twLate),
      serviceDuration(depot.serviceDuration),
      reloadCost(depot.reloadCost),
      name(duplicate(depot.name))
{
}

ProblemData::Depot::Depot(Depot &&depot)
    : twEarly(depot.twEarly),
      twLate(depot.twLate),
      serviceDuration(depot.serviceDuration),
      reloadCost(depot.reloadCost),
      name(depot.name)  // we can steal
{
    depot.name = nullptr;  // stolen
}

ProblemData::Depot::~Depot() { delete[] name; }

bool ProblemData::Depot::operator==(Depot const &other) const
{
    // clang-format off
    return twEarly == other.twEarly
        && twLate == other.twLate
        && serviceDuration == other.serviceDuration
        && reloadCost == other.reloadCost
        && std::strcmp(name, other.name) == 0;
    // clang-format on
}

ProblemData::VehicleType::VehicleType(
    size_t numAvailable,
    std::vector<Load> capacity,
    size_t startDepot,
    size_t endDepot,
    Cost fixedCost,
    Duration twEarly,
    Duration twLate,
    Duration shiftDuration,
    Distance maxDistance,
    Cost unitDistanceCost,
    Cost unitDurationCost,
    size_t profile,
    std::optional<Duration> startLate,
    std::vector<Load> initialLoad,
    std::vector<size_t> reloadDepots,
    size_t maxReloads,
    std::optional<Duration> maxDuration,
    Cost unitOvertimeCost,
    std::string name,
    std::vector<std::pair<Duration, Duration>> forbiddenWindows,
    Duration overtimeStart,
    Distance maxDistancePerTrip,
    Duration maxDrive,
    Duration maxDriveBetweenBreaks,
    Duration breakDuration,
    Duration maxWorkBetweenBreaks,
    Duration driveCarryIn,
    Duration workCarryIn,
    Duration workAfterEnd,
    Duration restDuration,
    Duration maxDutyPeriod,
    Duration maxDutyDrive,
    Duration dutyCarryIn,
    Duration dutyDriveCarryIn,
    Duration dutyAfterEnd,
    Duration extendedDriveStart,
    Cost unitExtendedDriveCost,
    std::optional<Duration> reducedMaxDutyPeriod,
    size_t maxReducedRests,
    std::optional<Duration> extendedMaxDutyDrive,
    size_t maxExtendedDrives)
    : numAvailable(numAvailable),
      startDepot(startDepot),
      endDepot(endDepot),
      capacity(pad(capacity, initialLoad)),
      twEarly(twEarly),
      twLate(twLate),
      shiftDuration(shiftDuration),
      maxDistance(maxDistance),
      maxDistancePerTrip(maxDistancePerTrip),
      fixedCost(fixedCost),
      unitDistanceCost(unitDistanceCost),
      unitDurationCost(unitDurationCost),
      profile(profile),
      startLate(startLate.value_or(twLate)),
      initialLoad(pad(initialLoad, capacity)),
      reloadDepots(reloadDepots),
      maxReloads(maxReloads),
      unitOvertimeCost(unitOvertimeCost),
      overtimeStart(overtimeStart),
      maxDuration(maxDuration.value_or(shiftDuration)),
      maxDrive(maxDrive),
      maxDriveBetweenBreaks(maxDriveBetweenBreaks),
      breakDuration(breakDuration),
      maxWorkBetweenBreaks(maxWorkBetweenBreaks),
      driveCarryIn(driveCarryIn),
      workCarryIn(workCarryIn),
      workAfterEnd(workAfterEnd),
      restDuration(restDuration),
      maxDutyPeriod(maxDutyPeriod),
      maxDutyDrive(maxDutyDrive),
      dutyCarryIn(dutyCarryIn),
      dutyDriveCarryIn(dutyDriveCarryIn),
      dutyAfterEnd(dutyAfterEnd),
      reducedMaxDutyPeriod(reducedMaxDutyPeriod.value_or(maxDutyPeriod)),
      maxReducedRests(maxReducedRests),
      extendedMaxDutyDrive(extendedMaxDutyDrive.value_or(maxDutyDrive)),
      maxExtendedDrives(maxExtendedDrives),
      extendedDriveStart(extendedDriveStart),
      unitExtendedDriveCost(unitExtendedDriveCost),
      forbiddenWindows(std::move(forbiddenWindows)),
      name(duplicate(name.data()))
{
    if (std::any_of(capacity.begin(), capacity.end(), isNegative<Load>))
        throw std::invalid_argument("capacity amounts must be >= 0.");

    if (twEarly > this->startLate)
        throw std::invalid_argument("tw_early must be <= start_late.");

    if (this->startLate > twLate)
        throw std::invalid_argument("start_late must be <= tw_late.");

    if (twEarly < 0)
        throw std::invalid_argument("tw_early must be >= 0.");

    if (shiftDuration < 0)
        throw std::invalid_argument("shift_duration must be >= 0.");

    if (maxDistance < 0)
        throw std::invalid_argument("max_distance must be >= 0.");

    if (maxDistancePerTrip < 0)
        throw std::invalid_argument("max_distance_per_trip must be >= 0.");

    if (fixedCost < 0)
        throw std::invalid_argument("fixed_cost must be >= 0.");

    if (unitDistanceCost < 0)
        throw std::invalid_argument("unit_distance_cost must be >= 0.");

    if (unitDurationCost < 0)
        throw std::invalid_argument("unit_duration_cost must be >= 0.");

    if (std::any_of(initialLoad.begin(), initialLoad.end(), isNegative<Load>))
        throw std::invalid_argument("initial load amounts must be >= 0.");

    for (size_t dim = 0; dim != initialLoad.size(); ++dim)
        if (initialLoad[dim] > capacity[dim])
            throw std::invalid_argument("initial load exceeds capacity.");

    if (this->maxDuration < 0)
        throw std::invalid_argument("max_duration must be >= 0.");

    if (this->maxDrive < 0)
        throw std::invalid_argument("max_drive must be >= 0.");

    if (maxDriveBetweenBreaks <= 0)
        throw std::invalid_argument("max_drive_between_breaks must be > 0.");

    if (maxWorkBetweenBreaks <= 0)
        throw std::invalid_argument("max_work_between_breaks must be > 0.");

    if (breakDuration < 0)
        throw std::invalid_argument("break_duration must be >= 0.");

    if (restDuration < 0)
        throw std::invalid_argument("rest_duration must be >= 0.");

    // A limit without a break to reset it, or a break with no limit to reset,
    // is a half-configured rule.
    if (hasBreakRule() != (breakDuration != 0))
        throw std::invalid_argument(
            "break_duration must be set exactly when a break limit is "
            "(max_drive_between_breaks or max_work_between_breaks).");

    if (driveCarryIn < 0 || workCarryIn < 0 || workAfterEnd < 0)
        throw std::invalid_argument(
            "drive_carry_in, work_carry_in and work_after_end must be >= 0.");

    if (maxDutyPeriod <= 0 || maxDutyDrive <= 0)
        throw std::invalid_argument(
            "max_duty_period and max_duty_drive must be > 0.");

    // A duty limit without a rest to end the period, or one without breaks
    // to place the rests among, is a half-configured rule: rests are placed
    // by the same repair as breaks, and reset the same clocks.
    if (hasRestRule() && (restDuration == 0 || !hasBreakRule()))
        throw std::invalid_argument(
            "max_duty_period or max_duty_drive needs a rest_duration and a "
            "break limit.");

    if (dutyCarryIn < 0 || dutyDriveCarryIn < 0 || dutyAfterEnd < 0)
        throw std::invalid_argument(
            "duty_carry_in, duty_drive_carry_in and duty_after_end must be "
            ">= 0.");

    if (this->reducedMaxDutyPeriod < maxDutyPeriod)
        throw std::invalid_argument(
            "reduced_max_duty_period must be >= max_duty_period.");

    if (maxReducedRests > DutyLimits::MAX_REDUCED_RESTS)
        throw std::invalid_argument("max_reduced_rests must be <= 3.");

    if (this->extendedMaxDutyDrive < maxDutyDrive)
        throw std::invalid_argument(
            "extended_max_duty_drive must be >= max_duty_drive.");

    if (maxExtendedDrives > DutyLimits::MAX_EXTENDED_DRIVES)
        throw std::invalid_argument("max_extended_drives must be <= 2.");

    if (unitOvertimeCost < 0)
        throw std::invalid_argument("unit_overtime_cost must be >= 0.");

    if (overtimeStart < 0)
        throw std::invalid_argument("overtime_start must be >= 0.");

    if (extendedDriveStart < 0)
        throw std::invalid_argument("extended_drive_start must be >= 0.");

    if (unitExtendedDriveCost < 0)
        throw std::invalid_argument("unit_extended_drive_cost must be >= 0.");

    for (auto const &[fStart, fEnd] : this->forbiddenWindows)
    {
        if (fStart >= fEnd)
            throw std::invalid_argument(
                "forbidden window start must be < end.");

        if (fStart < twEarly || fEnd > twLate)
            throw std::invalid_argument(
                "forbidden window must be within vehicle time window.");
    }
}

ProblemData::VehicleType::VehicleType(VehicleType const &vehicleType)
    : numAvailable(vehicleType.numAvailable),
      startDepot(vehicleType.startDepot),
      endDepot(vehicleType.endDepot),
      capacity(vehicleType.capacity),
      twEarly(vehicleType.twEarly),
      twLate(vehicleType.twLate),
      shiftDuration(vehicleType.shiftDuration),
      maxDistance(vehicleType.maxDistance),
      maxDistancePerTrip(vehicleType.maxDistancePerTrip),
      fixedCost(vehicleType.fixedCost),
      unitDistanceCost(vehicleType.unitDistanceCost),
      unitDurationCost(vehicleType.unitDurationCost),
      profile(vehicleType.profile),
      startLate(vehicleType.startLate),
      initialLoad(vehicleType.initialLoad),
      reloadDepots(vehicleType.reloadDepots),
      maxReloads(vehicleType.maxReloads),
      unitOvertimeCost(vehicleType.unitOvertimeCost),
      overtimeStart(vehicleType.overtimeStart),
      maxDuration(vehicleType.maxDuration),
      maxDrive(vehicleType.maxDrive),
      maxDriveBetweenBreaks(vehicleType.maxDriveBetweenBreaks),
      breakDuration(vehicleType.breakDuration),
      maxWorkBetweenBreaks(vehicleType.maxWorkBetweenBreaks),
      driveCarryIn(vehicleType.driveCarryIn),
      workCarryIn(vehicleType.workCarryIn),
      workAfterEnd(vehicleType.workAfterEnd),
      restDuration(vehicleType.restDuration),
      maxDutyPeriod(vehicleType.maxDutyPeriod),
      maxDutyDrive(vehicleType.maxDutyDrive),
      dutyCarryIn(vehicleType.dutyCarryIn),
      dutyDriveCarryIn(vehicleType.dutyDriveCarryIn),
      dutyAfterEnd(vehicleType.dutyAfterEnd),
      reducedMaxDutyPeriod(vehicleType.reducedMaxDutyPeriod),
      maxReducedRests(vehicleType.maxReducedRests),
      extendedMaxDutyDrive(vehicleType.extendedMaxDutyDrive),
      maxExtendedDrives(vehicleType.maxExtendedDrives),
      extendedDriveStart(vehicleType.extendedDriveStart),
      unitExtendedDriveCost(vehicleType.unitExtendedDriveCost),
      forbiddenWindows(vehicleType.forbiddenWindows),
      name(duplicate(vehicleType.name))
{
}

ProblemData::VehicleType::VehicleType(VehicleType &&vehicleType)
    : numAvailable(vehicleType.numAvailable),
      startDepot(vehicleType.startDepot),
      endDepot(vehicleType.endDepot),
      capacity(std::move(vehicleType.capacity)),
      twEarly(vehicleType.twEarly),
      twLate(vehicleType.twLate),
      shiftDuration(vehicleType.shiftDuration),
      maxDistance(vehicleType.maxDistance),
      maxDistancePerTrip(vehicleType.maxDistancePerTrip),
      fixedCost(vehicleType.fixedCost),
      unitDistanceCost(vehicleType.unitDistanceCost),
      unitDurationCost(vehicleType.unitDurationCost),
      profile(vehicleType.profile),
      startLate(vehicleType.startLate),
      initialLoad(std::move(vehicleType.initialLoad)),
      reloadDepots(std::move(vehicleType.reloadDepots)),
      maxReloads(vehicleType.maxReloads),
      unitOvertimeCost(vehicleType.unitOvertimeCost),
      overtimeStart(vehicleType.overtimeStart),
      maxDuration(vehicleType.maxDuration),
      maxDrive(vehicleType.maxDrive),
      maxDriveBetweenBreaks(vehicleType.maxDriveBetweenBreaks),
      breakDuration(vehicleType.breakDuration),
      maxWorkBetweenBreaks(vehicleType.maxWorkBetweenBreaks),
      driveCarryIn(vehicleType.driveCarryIn),
      workCarryIn(vehicleType.workCarryIn),
      workAfterEnd(vehicleType.workAfterEnd),
      restDuration(vehicleType.restDuration),
      maxDutyPeriod(vehicleType.maxDutyPeriod),
      maxDutyDrive(vehicleType.maxDutyDrive),
      dutyCarryIn(vehicleType.dutyCarryIn),
      dutyDriveCarryIn(vehicleType.dutyDriveCarryIn),
      dutyAfterEnd(vehicleType.dutyAfterEnd),
      reducedMaxDutyPeriod(vehicleType.reducedMaxDutyPeriod),
      maxReducedRests(vehicleType.maxReducedRests),
      extendedMaxDutyDrive(vehicleType.extendedMaxDutyDrive),
      maxExtendedDrives(vehicleType.maxExtendedDrives),
      extendedDriveStart(vehicleType.extendedDriveStart),
      unitExtendedDriveCost(vehicleType.unitExtendedDriveCost),
      forbiddenWindows(std::move(vehicleType.forbiddenWindows)),
      name(vehicleType.name)  // we can steal
{
    vehicleType.name = nullptr;  // stolen
}

ProblemData::VehicleType::~VehicleType() { delete[] name; }

size_t ProblemData::VehicleType::maxTrips() const
{
    // When maxReloads is at its maximum size, maxReloads + 1 wraps around to 0,
    // and then std::max() ensures we still return a reasonable value.
    return reloadDepots.empty() ? 1 : std::max(maxReloads, maxReloads + 1);
}

bool ProblemData::VehicleType::operator==(VehicleType const &other) const
{
    // clang-format off
    return numAvailable == other.numAvailable
        && capacity == other.capacity
        && startDepot == other.startDepot
        && endDepot == other.endDepot
        && fixedCost == other.fixedCost
        && twEarly == other.twEarly
        && twLate == other.twLate
        && shiftDuration == other.shiftDuration
        && maxDistance == other.maxDistance
        && maxDistancePerTrip == other.maxDistancePerTrip
        && unitDistanceCost == other.unitDistanceCost
        && unitDurationCost == other.unitDurationCost
        && profile == other.profile
        && startLate == other.startLate
        && initialLoad == other.initialLoad
        && reloadDepots == other.reloadDepots
        && maxReloads == other.maxReloads
        && maxDuration == other.maxDuration
        && maxDrive == other.maxDrive
        && maxDriveBetweenBreaks == other.maxDriveBetweenBreaks
        && breakDuration == other.breakDuration
        && maxWorkBetweenBreaks == other.maxWorkBetweenBreaks
        && driveCarryIn == other.driveCarryIn
        && workCarryIn == other.workCarryIn
        && workAfterEnd == other.workAfterEnd
        && restDuration == other.restDuration
        && maxDutyPeriod == other.maxDutyPeriod
        && maxDutyDrive == other.maxDutyDrive
        && dutyCarryIn == other.dutyCarryIn
        && dutyDriveCarryIn == other.dutyDriveCarryIn
        && dutyAfterEnd == other.dutyAfterEnd
        && reducedMaxDutyPeriod == other.reducedMaxDutyPeriod
        && maxReducedRests == other.maxReducedRests
        && extendedMaxDutyDrive == other.extendedMaxDutyDrive
        && maxExtendedDrives == other.maxExtendedDrives
        && unitOvertimeCost == other.unitOvertimeCost
        && overtimeStart == other.overtimeStart
        && extendedDriveStart == other.extendedDriveStart
        && unitExtendedDriveCost == other.unitExtendedDriveCost
        && forbiddenWindows == other.forbiddenWindows
        && std::strcmp(name, other.name) == 0;
    // clang-format on
}

std::vector<ProblemData::Client> const &ProblemData::clients() const
{
    return clients_;
}

std::vector<ProblemData::Depot> const &ProblemData::depots() const
{
    return depots_;
}

std::vector<ProblemData::ClientGroup> const &ProblemData::groups() const
{
    return groups_;
}

std::vector<ProblemData::SameVehicleGroup> const &
ProblemData::sameVehicleGroups() const
{
    return sameVehicleGroups_;
}

std::vector<std::vector<size_t>> const &ProblemData::exclusiveGroups() const
{
    return exclusiveGroups_;
}

std::vector<ProblemData::Shipment> const &ProblemData::shipments() const
{
    return shipments_;
}

std::vector<ProblemData::VehicleType> const &ProblemData::vehicleTypes() const
{
    return vehicleTypes_;
}

std::vector<Matrix<Distance>> const &ProblemData::distanceMatrices() const
{
    return dists_;
}

std::vector<Matrix<Duration>> const &ProblemData::durationMatrices() const
{
    return durs_;
}

std::vector<ProblemData::Profile> const &ProblemData::profiles() const
{
    return profiles_;
}

ProblemData::ClientGroup const &ProblemData::group(size_t group) const
{
    assert(group < groups_.size());
    return groups_[group];
}

ProblemData::SameVehicleGroup const &
ProblemData::sameVehicleGroup(size_t group) const
{
    assert(group < sameVehicleGroups_.size());
    return sameVehicleGroups_[group];
}

ProblemData::Shipment const &ProblemData::shipment(size_t shipment) const
{
    assert(shipment < shipments_.size());
    return shipments_[shipment];
}

ProblemData::VehicleType const &
ProblemData::vehicleType(size_t vehicleType) const
{
    assert(vehicleType < vehicleTypes_.size());
    return vehicleTypes_[vehicleType];
}

size_t ProblemData::numClients() const { return clients_.size(); }

size_t ProblemData::numDepots() const { return depots_.size(); }

size_t ProblemData::numGroups() const { return groups_.size(); }

size_t ProblemData::numSameVehicleGroups() const
{
    return sameVehicleGroups_.size();
}

size_t ProblemData::numShipments() const { return shipments_.size(); }

size_t ProblemData::numLocations() const { return numDepots() + numClients(); }

size_t ProblemData::numVehicleTypes() const { return vehicleTypes_.size(); }

size_t ProblemData::numVehicles() const { return numVehicles_; }

size_t ProblemData::numProfiles() const { return profiles_.size(); }

size_t ProblemData::numLoadDimensions() const { return numLoadDimensions_; }

void ProblemData::validateShipments() const
{
    for (size_t idx = 0; idx != numShipments(); ++idx)
    {
        auto const &shipment = shipments_[idx];

        for (auto const loc : {shipment.pickup, shipment.delivery})
        {
            if (loc < numDepots() || loc >= numLocations())
                throw std::out_of_range("Shipment references invalid client.");

            if (shipmentOf_[loc] != idx)
                throw std::invalid_argument(
                    "Client is in more than one shipment.");

            ProblemData::Client const &client = location(loc);
            if (client.isBreak)
                throw std::invalid_argument(
                    "Break clients cannot be in a shipment.");

            if (client.group && groups_[*client.group].mutuallyExclusive)
                throw std::invalid_argument(
                    "Shipment client in mutually exclusive group.");
        }

        if (shipment.amount.size() != numLoadDimensions_)
            throw std::invalid_argument(
                "Shipment has inconsistent amount size.");

        ProblemData::Client const &pickup = location(shipment.pickup);
        ProblemData::Client const &delivery = location(shipment.delivery);
        if (delivery.required && !pickup.required)
            throw std::invalid_argument(
                "Shipment with required delivery needs a required pickup.");
    }
}

void ProblemData::validate() const
{
    // Client checks.
    for (size_t idx = numDepots(); idx != numLocations(); ++idx)
    {
        ProblemData::Client const &client = location(idx);

        if (client.delivery.size() != numLoadDimensions_)
        {
            auto const *msg = "Client has inconsistent delivery size.";
            throw std::invalid_argument(msg);
        }

        if (client.pickup.size() != numLoadDimensions_)
        {
            auto const *msg = "Client has inconsistent pickup size.";
            throw std::invalid_argument(msg);
        }

        if (!client.group)
            continue;

        if (*client.group >= numGroups())
            throw std::out_of_range("Client references invalid group.");

        auto const &group = groups_[*client.group];
        if (std::find(group.begin(), group.end(), idx) == group.end())
        {
            auto const *msg = "Client not in the group it references.";
            throw std::invalid_argument(msg);
        }

        if (client.required && group.mutuallyExclusive)
        {
            auto const *msg = "Required client in mutually exclusive group.";
            throw std::invalid_argument(msg);
        }
    }

    // Depot checks.
    if (depots_.empty())
        throw std::invalid_argument("Expected at least one depot.");

    // Group checks.
    for (size_t idx = 0; idx != numGroups(); ++idx)
    {
        auto const &group = groups_[idx];

        if (group.empty())
            throw std::invalid_argument("Empty client group not understood.");

        for (auto const client : group)
        {
            if (client < numDepots() || client >= numLocations())
                throw std::out_of_range("Group references invalid client.");

            ProblemData::Client const &clientData = location(client);
            if (!clientData.group || *clientData.group != idx)
            {
                auto const *msg = "Group references client not in group.";
                throw std::invalid_argument(msg);
            }
        }
    }

    // Same-vehicle group checks.
    for (size_t idx = 0; idx != numSameVehicleGroups(); ++idx)
    {
        auto const &group = sameVehicleGroups_[idx];

        if (group.empty())
        {
            auto const *msg = "Empty same-vehicle group not understood.";
            throw std::invalid_argument(msg);
        }

        for (auto const client : group)
        {
            if (client < numDepots() || client >= numLocations())
            {
                auto const *msg
                    = "Same-vehicle group references invalid client.";
                throw std::out_of_range(msg);
            }
        }
    }

    validateShipments();

    // Vehicle type checks.
    if (vehicleTypes_.empty())
        throw std::invalid_argument("Expected at least one vehicle type.");

    for (auto const &vehicleType : vehicleTypes_)
    {
        if (vehicleType.capacity.size() != numLoadDimensions_)
        {
            auto const *msg = "Vehicle type has inconsistent capacity size.";
            throw std::invalid_argument(msg);
        }

        if (vehicleType.startDepot >= numDepots())
            throw std::out_of_range("Vehicle type has invalid start depot.");

        if (vehicleType.endDepot >= numDepots())
            throw std::out_of_range("Vehicle type has invalid end depot.");

        if (vehicleType.profile >= numProfiles())
            throw std::out_of_range("Vehicle type has invalid profile.");

        if (!hasTimeOverlap(depots_[vehicleType.startDepot], vehicleType))
            throw std::invalid_argument("Vehicle and its start depot have no "
                                        "overlapping time windows.");

        if (!hasTimeOverlap(depots_[vehicleType.endDepot], vehicleType))
            throw std::invalid_argument("Vehicle and its end depot have no "
                                        "overlapping time windows.");

        for (auto const depot : vehicleType.reloadDepots)
            if (depot >= numDepots())
                throw std::out_of_range("Vehicle has invalid reload depot.");
    }

    // Without break clients no route can take a break, and a route under a
    // break rule would be priced for breaks it can never get.
    auto const hasRule
        = [](auto const &vehType) { return vehType.hasBreakRule(); };
    auto const isBreak = [](auto const &client) { return client.isBreak; };
    if (std::any_of(vehicleTypes_.begin(), vehicleTypes_.end(), hasRule)
        && std::none_of(clients_.begin(), clients_.end(), isBreak))
        throw std::invalid_argument("A vehicle type has limits between breaks, "
                                    "but there are no break clients.");

    // Matrix checks.
    if (dists_.empty() || durs_.empty())
        throw std::invalid_argument("Need at least one distance and duration "
                                    "matrix.");

    if (dists_.size() != durs_.size())
        throw std::invalid_argument("Inconsistent number of distance and "
                                    "duration matrices.");

    auto const numLocs = numLocations();
    for (size_t idx = 0; idx != dists_.size(); ++idx)
    {
        auto const &dist = dists_[idx];
        auto const &dur = durs_[idx];

        if (dist.numRows() != numLocs || dist.numCols() != numLocs)
            throw std::invalid_argument("Distance matrix shape does not match "
                                        "the problem size.");

        if (dur.numRows() != numLocs || dur.numCols() != numLocs)
            throw std::invalid_argument("Duration matrix shape does not match "
                                        "the problem size.");
    }

    // A profile's diagonal is checked through its view, so it holds for the
    // matrices as every profile actually reads them, override rows included.
    for (size_t profile = 0; profile != numProfiles(); ++profile)
    {
        auto const &[matrix, overrideRow, distRow, durRow] = profiles_[profile];

        if (matrix >= dists_.size())
            throw std::out_of_range("Profile has invalid matrix.");

        if (overrideRow && *overrideRow >= numLocs)
            throw std::out_of_range("Profile has invalid override row.");

        if (overrideRow
            && (distRow.size() != numLocs || durRow.size() != numLocs))
            throw std::invalid_argument("Profile override row size does not "
                                        "match the problem size.");

        auto const &dist = distViews_[profile];
        auto const &dur = durViews_[profile];
        for (size_t loc = 0; loc != numLocs; ++loc)
        {
            if (dist(loc, loc) != 0)
                throw std::invalid_argument("Distance matrix diagonals must be "
                                            "all zero.");

            if (dur(loc, loc) != 0)
                throw std::invalid_argument("Duration matrix diagonals must be "
                                            "all zero.");
        }
    }

    // Penalty and allowed-set checks.
    if (penalties_.size() != numProfiles())
        throw std::invalid_argument("Expected one penalty vector per profile.");

    if (allowed_.size() != numProfiles())
        throw std::invalid_argument("Expected one allowed set per profile.");

    for (size_t profile = 0; profile != numProfiles(); ++profile)
    {
        if (penalties_[profile].size() != numLocations())
            throw std::invalid_argument("Penalty vector shape does not match "
                                        "the problem size.");

        // Exact route evaluation sums penalties over a trip's clients, while
        // the search layer's cumPenalty prefix runs over every visit, depots
        // included. The two agree only if depots are free, so require it here
        // rather than leave the divergence latent. Use Depot::reloadCost to
        // price a reload.
        for (size_t depot = 0; depot != numDepots(); ++depot)
            if (penalties_[profile][depot] != 0)
                throw std::invalid_argument("Depot penalties must be zero.");

        // DynamicBitset rounds its size up to a multiple of its block size, so
        // this is a lower bound rather than an exact match.
        if (allowed_[profile].size() < numLocations())
            throw std::invalid_argument("Allowed set shape does not match the "
                                        "problem size.");
    }

    // Vehicle lock checks.
    if (!locks_.empty())
    {
        if (locks_.size() != numLocations())
            throw std::invalid_argument("Lock vector shape does not match the "
                                        "problem size.");

        for (size_t loc = 0; loc != numDepots(); ++loc)
            if (locks_[loc].has_value())
                throw std::invalid_argument("Depots cannot be locked.");

        for (auto const &lock : locks_)
            if (lock && lock->vehicleType >= numVehicleTypes())
                throw std::invalid_argument("Vehicle lock has invalid vehicle "
                                            "type.");
    }

    if (!lockGroups_.empty() && lockGroups_.size() != numVehicleTypes())
        throw std::invalid_argument("Lock group vector shape does not match "
                                    "the number of vehicle types.");

    for (auto const &group : exclusiveGroups_)
    {
        if (group.empty())
            throw std::invalid_argument("Exclusive group should not be empty.");

        for (auto const vehType : group)
            if (vehType >= numVehicleTypes())
                throw std::invalid_argument("Exclusive group has invalid "
                                            "vehicle type.");

        std::vector<size_t> sorted = group;
        std::sort(sorted.begin(), sorted.end());
        if (std::adjacent_find(sorted.begin(), sorted.end()) != sorted.end())
            throw std::invalid_argument("Exclusive group lists a vehicle type "
                                        "more than once.");
    }
}

ProblemData::ProblemData(std::vector<Client> clients,
                         std::vector<Depot> depots,
                         std::vector<VehicleType> vehicleTypes,
                         std::vector<Matrix<Distance>> distMats,
                         std::vector<Matrix<Duration>> durMats,
                         std::vector<ClientGroup> groups,
                         std::vector<SameVehicleGroup> sameVehicleGroups,
                         std::vector<std::vector<Cost>> penalties,
                         std::vector<DynamicBitset> allowed,
                         std::vector<std::optional<VehicleLock>> locks,
                         std::vector<Profile> profiles,
                         std::vector<Shipment> shipments,
                         std::vector<size_t> lockGroups,
                         std::vector<std::vector<size_t>> exclusiveGroups)
    : dists_(std::move(distMats)),
      durs_(std::move(durMats)),
      profiles_(normaliseProfiles(std::move(profiles), dists_.size())),
      distViews_(profileViews(dists_, profiles_, &Profile::distanceRow)),
      durViews_(profileViews(durs_, profiles_, &Profile::durationRow)),
      clients_(std::move(clients)),
      depots_(std::move(depots)),
      vehicleTypes_(std::move(vehicleTypes)),
      groups_(std::move(groups)),
      sameVehicleGroups_(std::move(sameVehicleGroups)),
      shipments_(std::move(shipments)),
      penalties_(normalisePenalties(std::move(penalties),
                                    profiles_.size(),
                                    clients_.size() + depots_.size())),
      penaltyClass_(penaltyClasses(penalties_)),
      locks_(std::move(locks)),
      lockGroups_(std::move(lockGroups)),
      hasPenaltyChannel_(!locks_.empty() || anyPenalty(penalties_)),
      exclusiveGroups_(std::move(exclusiveGroups)),
      typeExclusiveGroups_(
          typeExclusiveGroups(exclusiveGroups_, vehicleTypes_.size())),
      allowed_(normaliseAllowed(std::move(allowed),
                                profiles_.size(),
                                clients_.size() + depots_.size())),
      // normaliseAllowed and the NIF both set every bit before clearing the
      // forbidden ones, padding included, so a fully-permissive set is all().
      hasForbidden_(std::any_of(allowed_.begin(),
                                allowed_.end(),
                                [](DynamicBitset const &set)
                                { return !set.all(); })),
      allowedProfiles_(transposeAllowed(
          allowed_, hasForbidden_, clients_.size() + depots_.size())),
      hardToPlace_(hardToPlaceLocations(allowed_,
                                        hasForbidden_,
                                        depots_.size(),
                                        clients_.size() + depots_.size())),
      numVehicles_(std::accumulate(vehicleTypes_.begin(),
                                   vehicleTypes_.end(),
                                   0,
                                   [](auto sum, VehicleType const &type)
                                   { return sum + type.numAvailable; })),
      numLoadDimensions_(
          clients_.empty()
              // If there are no clients we look at the vehicle types. If both
              // are empty we default to 0. Clients have pickups and deliveries
              // but the client constructor already ensures those are of equal
              // size (within a single client).
              ? (vehicleTypes_.empty() ? 0 : vehicleTypes_[0].capacity.size())
              : clients_[0].delivery.size()),
      hasTimeWindows_(
          std::any_of(clients_.begin(), clients_.end(), hasTimeWindow<Client>)
          || std::any_of(depots_.begin(), depots_.end(), hasTimeWindow<Depot>)
          || std::any_of(vehicleTypes_.begin(),
                         vehicleTypes_.end(),
                         hasTimeWindow<VehicleType>)),
      isBreak_(clientFlags(depots_.size(), clients_, &Client::isBreak)),
      isRest_(clientFlags(depots_.size(), clients_, &Client::isRest)),
      hasBreaks_(std::find(isBreak_.begin(), isBreak_.end(), true)
                 != isBreak_.end()),
      isBreakFree_(!hasBreaks_
                   && std::none_of(vehicleTypes_.begin(),
                                   vehicleTypes_.end(),
                                   [](VehicleType const &vehicleType)
                                   {
                                       return vehicleType.hasBreakRule()
                                              || vehicleType.hasRestRule();
                                   })),
      shipmentOf_(
          shipmentOfLocation(depots_.size() + clients_.size(), shipments_)),
      shipmentLoads_(signedShipmentLoads(
          depots_.size() + clients_.size(), numLoadDimensions_, shipments_)),
      loadedDimensions_(dimensionsWithLoad(
          numLoadDimensions_, clients_, vehicleTypes_, shipments_))
{
    validate();
}
