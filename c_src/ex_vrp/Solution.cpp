#include "Solution.h"
#include "DurationSegment.h"
#include "DynamicBitset.h"

#include <algorithm>
#include <cstring>
#include <fstream>
#include <numeric>
#include <unordered_map>

using ex_vrp::Cost;
using ex_vrp::Distance;
using ex_vrp::Duration;
using ex_vrp::Load;
using ex_vrp::Route;
using ex_vrp::Solution;

using Client = size_t;
using Routes = std::vector<Route>;
using Neighbours = std::vector<std::optional<std::pair<Client, Client>>>;

void Solution::evaluate(ProblemData const &data)
{
    Cost allPrizes = 0;
    for (auto const &client : data.clients())
        allPrizes += client.prize;

    excessLoad_ = std::vector<Load>(data.numLoadDimensions(), 0);
    for (auto const &route : routes_)
    {
        // Whole solution statistics.
        numClients_ += route.numClients();  // breaks are the solver's own
        prizes_ += route.prizes();
        distance_ += route.distance();
        distanceCost_ += route.distanceCost();
        duration_ += route.duration();
        overtime_ += route.overtime();
        durationCost_ += route.durationCost();
        excessDistance_ += route.excessDistance();
        timeWarp_ += route.timeWarp();
        fixedVehicleCost_ += data.vehicleType(route.vehicleType()).fixedCost;
        reloadCost_ += route.reloadCost();
        penaltyCost_ += route.penaltyCost();
        lockCost_ += route.lockCost();
        numForbiddenVisits_ += route.numForbiddenVisits();

        auto const &excessLoad = route.excessLoad();
        for (size_t dim = 0; dim != data.numLoadDimensions(); ++dim)
            excessLoad_[dim] += excessLoad[dim];
    }

    uncollectedPrizes_ = allPrizes - prizes_;
}

bool Solution::empty() const { return numClients() == 0 && numRoutes() == 0; }

size_t Solution::numRoutes() const { return routes_.size(); }

size_t Solution::numTrips() const
{
    return std::accumulate(routes_.begin(),
                           routes_.end(),
                           0,
                           [](size_t count, auto const &route)
                           { return count + route.numTrips(); });
}

size_t Solution::numClients() const { return numClients_; }

size_t Solution::numMissingClients() const { return numMissingClients_; }

Routes const &Solution::routes() const { return routes_; }

Neighbours const &Solution::neighbours() const { return neighbours_; }

bool Solution::isFeasible() const
{
    // clang-format off
    return !hasExcessLoad()
        && !hasTimeWarp()
        && !hasExcessDistance()
        && isComplete()
        && isGroupFeasible()
        && numExclusiveViolations_ == 0;
    // clang-format on
}

bool Solution::isGroupFeasible() const { return isGroupFeas_; }

size_t Solution::numSameVehicleViolations() const { return numSVGViolations_; }

size_t Solution::numExclusiveViolations() const
{
    return numExclusiveViolations_;
}

bool Solution::isComplete() const { return numMissingClients_ == 0; }

bool Solution::hasExcessLoad() const
{
    return std::any_of(excessLoad_.begin(),
                       excessLoad_.end(),
                       [](auto const excess) { return excess > 0; });
}

bool Solution::hasExcessDistance() const { return excessDistance_ > 0; }

bool Solution::hasTimeWarp() const { return timeWarp_ > 0; }

Distance Solution::distance() const { return distance_; }

Cost Solution::distanceCost() const { return distanceCost_; }

Duration Solution::duration() const { return duration_; }

Duration Solution::overtime() const { return overtime_; }

Cost Solution::durationCost() const { return durationCost_; }

std::vector<Load> const &Solution::excessLoad() const { return excessLoad_; }

Distance Solution::excessDistance() const { return excessDistance_; }

Cost Solution::fixedVehicleCost() const { return fixedVehicleCost_; }

Cost Solution::reloadCost() const { return reloadCost_; }

Cost Solution::penaltyCost() const { return penaltyCost_; }

Cost Solution::lockCost() const { return lockCost_; }

size_t Solution::numForbiddenVisits() const { return numForbiddenVisits_; }

Cost Solution::prizes() const { return prizes_; }

Cost Solution::uncollectedPrizes() const { return uncollectedPrizes_; }

Duration Solution::timeWarp() const { return timeWarp_; }

void Solution::makeNeighbours()
{
    for (auto const &route : routes_)
        for (auto const &trip : route.trips())
        {
            auto const startDepot = trip.startDepot();
            auto const endDepot = trip.endDepot();

            for (size_t idx = 0; idx != trip.size(); ++idx)
                neighbours_[trip[idx]] = {
                    idx == 0 ? startDepot : trip[idx - 1],               // pred
                    idx == trip.size() - 1 ? endDepot : trip[idx + 1]};  // succ
        }
}

bool Solution::operator==(Solution const &other) const
{
    // clang-format off
    bool const attributeChecks = distance_ == other.distance_
                              && duration_ == other.duration_
                              && distanceCost_ == other.distanceCost_
                              && durationCost_ == other.durationCost_
                              && timeWarp_ == other.timeWarp_
                              && isGroupFeas_ == other.isGroupFeas_
                              && routes_.size() == other.routes_.size()
                              && neighbours_ == other.neighbours_;
    // clang-format on

    if (!attributeChecks)
        return false;

    // The visits are the same for both solutions, but the vehicle
    // assignments need not be. We check this via a mapping from the first
    // client in each route to the vehicle type of that route. We need to
    // base this on the visits since the route order can differ between
    // solutions.
    std::unordered_map<Client, VehicleType> client2vehType;
    for (auto const &route : routes_)
        client2vehType[route[0]] = route.vehicleType();

    for (auto const &route : other.routes_)
        if (client2vehType[route[0]] != route.vehicleType())
            return false;

    return true;
}

Solution::Solution(ProblemData const &data, RandomNumberGenerator &rng)
    : neighbours_(data.numLocations(), std::nullopt)
{
    // Add all required and randomly selected optional clients.
    std::vector<size_t> clients;
    clients.reserve(data.numClients());
    for (size_t idx = data.numDepots(); idx != data.numLocations(); ++idx)
    {
        ProblemData::Client const &clientData = data.location(idx);
        if (clientData.isBreak)  // placed by local search, never at random
            continue;

        if (data.isShipmentDelivery(idx))  // follows its pickup, see below
            continue;

        if (clientData.required || rng.rand() < 0.5)
            clients.push_back(idx);
    }

    // Shuffle clients to create random routes.
    rng.shuffle(clients.begin(), clients.end());

    // Distribute clients evenly over the routes: the total number of
    // clients per vehicle, with an adjustment in case the division is not
    // perfect and there are not enough vehicles for single-client routes.
    auto const numVehicles = data.numVehicles();
    auto const numClients = clients.size();
    auto const perVehicle = std::max<size_t>(numClients / numVehicles, 1);
    auto const adjustment
        = numClients > numVehicles && numClients % numVehicles != 0;
    auto const perRoute = perVehicle + adjustment;
    auto const numRoutes = (numClients + perRoute - 1) / perRoute;

    std::vector<std::vector<Client>> routes(numRoutes);
    for (size_t idx = 0; idx != numClients; ++idx)
        routes[idx / perRoute].push_back(clients[idx]);

    // A delivery goes at the end of its pickup's route, so after it, on the
    // route's only trip.
    for (auto &route : routes)
        for (size_t idx = 0, size = route.size(); idx != size; ++idx)
        {
            if (!data.isShipmentPickup(route[idx]))
                continue;

            auto const delivery = data.shipmentPartner(route[idx]);
            ProblemData::Client const &deliveryData = data.location(delivery);
            if (deliveryData.required || rng.rand() < 0.5)
                route.push_back(delivery);
        }

    std::vector<size_t> vehTypes;
    vehTypes.reserve(data.numVehicles());
    for (size_t vehType = 0; vehType != data.numVehicleTypes(); ++vehType)
    {
        auto const numAvailable = data.vehicleType(vehType).numAvailable;
        std::fill_n(std::back_inserter(vehTypes), numAvailable, vehType);
    }

    if (data.numVehicleTypes() > 1)
        // Shuffle vehicle types when there is more than one. This ensures
        // some additional diversity in the initial solutions, which
        // sometimes (e.g. with heterogeneous fleet VRP) matters for
        // consistent convergence.
        rng.shuffle(vehTypes.begin(), vehTypes.end());

    if (data.hasExclusiveGroups())
    {
        // Keep, in shuffled order, only vehicles whose exclusive groups are
        // still free, and fold the routes that are left without a vehicle
        // into the kept ones. Whole routes are appended, so a delivery stays
        // after its pickup.
        std::vector<bool> taken(data.exclusiveGroups().size(), false);
        auto const isFree = [&](size_t vehType)
        {
            auto const &groups = data.exclusiveGroupsOf(vehType);
            return std::none_of(groups.begin(),
                                groups.end(),
                                [&](size_t group) { return taken[group]; });
        };

        std::vector<size_t> usable;
        for (auto const vehType : vehTypes)
            if (isFree(vehType))
            {
                usable.push_back(vehType);
                for (auto const group : data.exclusiveGroupsOf(vehType))
                    taken[group] = true;
            }

        for (size_t idx = usable.size(); idx < routes.size(); ++idx)
        {
            auto &into = routes[idx % usable.size()];
            into.insert(into.end(), routes[idx].begin(), routes[idx].end());
        }

        if (routes.size() > usable.size())
            routes.resize(usable.size());

        vehTypes = std::move(usable);
    }

    routes_.reserve(routes.size());
    for (size_t idx = 0; idx != routes.size(); idx++)
        routes_.emplace_back(data, routes[idx], vehTypes[idx]);

    *this = Solution(data, routes_);
}

Solution::Solution(ProblemData const &data,
                   std::vector<std::vector<Client>> const &routes)
{
    Routes transformedRoutes;
    transformedRoutes.reserve(routes.size());
    for (auto const &visits : routes)
        transformedRoutes.emplace_back(data, visits, 0);

    *this = Solution(data, transformedRoutes);
}

Solution::Solution(ProblemData const &data, std::vector<Route> routes)
    : routes_(std::move(routes)), neighbours_(data.numLocations(), std::nullopt)
{
    if (routes_.size() > data.numVehicles())
    {
        auto const msg = "Number of routes must not exceed number of vehicles.";
        throw std::runtime_error(msg);
    }

    DynamicBitset isVisited(data.numLocations());
    std::vector<size_t> usedVehicles(data.numVehicleTypes(), 0);
    for (auto const &route : routes_)
    {
        if (route.empty())
            throw std::runtime_error("Solution should not have empty routes.");

        usedVehicles[route.vehicleType()]++;
        for (auto const client : route)
        {
            if (isVisited[client])  // client is also visited by an earlier
            {                       // route if this is true
                std::ostringstream msg;
                msg << "Client " << client << " is visited more than once.";
                throw std::runtime_error(msg.str());
            }

            isVisited[client] = true;
        }
    }

    for (size_t client = data.numDepots(); client != data.numLocations();
         ++client)
        if (!isVisited[client])  // we need to check if the client visit
        {                        // is required if this is true
            ProblemData::Client const &clientData = data.location(client);
            numMissingClients_ += clientData.required;
        }

    for (auto const &group : data.groups())
    {
        // The solution is feasible w.r.t. this client group if exactly one
        // of the clients in the group is in the solution. When the group is
        // not required, we relax this to at most one client.
        assert(group.mutuallyExclusive);
        auto const inSol = [&](auto client) { return isVisited[client]; };
        auto const numInSol = std::count_if(group.begin(), group.end(), inSol);
        isGroupFeas_ &= group.required ? numInSol == 1 : numInSol <= 1;
    }

    // Build client-to-route mapping for same-vehicle group checks.
    std::vector<std::optional<size_t>> clientRoute(data.numLocations());
    for (size_t routeIdx = 0; routeIdx != routes_.size(); ++routeIdx)
        for (auto const client : routes_[routeIdx])
            clientRoute[client] = routeIdx;

    for (auto const &group : data.sameVehicleGroups())
    {
        // The solution is feasible w.r.t. this same-vehicle group if all
        // visited clients in the group are on routes that share the same
        // vehicle name (allowing different shifts of the same vehicle), or
        // if names are not available, they must be on the same route.
        std::optional<size_t> expectedRoute = std::nullopt;
        char const *expectedVehicleName = nullptr;
        for (auto const client : group)
        {
            if (!isVisited[client])
                continue;  // Client not in solution, skip

            auto const routeIdx = clientRoute[client].value();
            auto const vehType = routes_[routeIdx].vehicleType();
            auto const *vehicleName = data.vehicleType(vehType).name;

            if (!expectedRoute.has_value())
            {
                expectedRoute = routeIdx;
                expectedVehicleName = vehicleName;
            }
            else
            {
                // Check if both vehicles have the same non-empty name.
                bool const hasNames = expectedVehicleName && vehicleName
                                      && expectedVehicleName[0] != '\0'
                                      && vehicleName[0] != '\0';

                if (hasNames)
                {
                    // Names are available: allow different routes if same name
                    if (std::strcmp(expectedVehicleName, vehicleName) != 0)
                    {
                        isGroupFeas_ = false;  // Different vehicle names
                        numSVGViolations_++;
                        break;
                    }
                }
                else
                {
                    // No names: fall back to same-route constraint
                    if (clientRoute[client] != expectedRoute)
                    {
                        isGroupFeas_ = false;  // Different routes
                        numSVGViolations_++;
                        break;
                    }
                }
            }
        }
    }

    for (size_t vehType = 0; vehType != data.numVehicleTypes(); vehType++)
        if (usedVehicles[vehType] > data.vehicleType(vehType).numAvailable)
        {
            std::ostringstream msg;
            auto const numAvailable = data.vehicleType(vehType).numAvailable;
            msg << "Used more than " << numAvailable << " vehicles of type "
                << vehType << '.';
            throw std::runtime_error(msg.str());
        }

    for (auto const &group : data.exclusiveGroups())
    {
        size_t numUsed = 0;
        for (auto const vehType : group)
            numUsed += usedVehicles[vehType];

        numExclusiveViolations_ += numUsed > 1 ? numUsed - 1 : 0;
    }

    makeNeighbours();
    evaluate(data);
}

std::ostream &operator<<(std::ostream &out, Solution const &sol)
{
    auto const &routes = sol.routes();

    for (size_t idx = 0; idx != routes.size(); ++idx)
        out << "Route #" << idx + 1 << ": " << routes[idx] << '\n';

    return out;
}
