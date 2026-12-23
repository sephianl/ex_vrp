/**
 * ExVrp NIF - Elixir bindings for PyVRP C++ core
 *
 * Uses the Fine library for ergonomic C++ to Elixir interop.
 */

#include <fine.hpp>

#include "ex_vrp/CostEvaluator.h"
#include "ex_vrp/DutySegment.h"
#include "ex_vrp/DynamicBitset.h"
#include "ex_vrp/LoadSegment.h"
#include "ex_vrp/ProblemData.h"
#include "ex_vrp/RandomNumberGenerator.h"
#include "ex_vrp/Solution.h"
#include "ex_vrp/search/Exchange.h"
#include "ex_vrp/search/LocalSearch.h"
#include "ex_vrp/search/PerturbationManager.h"
#include "ex_vrp/search/RelocateShipment.h"
#include "ex_vrp/search/RelocateWithDepot.h"
#include "ex_vrp/search/SwapRoutes.h"
#include "ex_vrp/search/SwapTails.h"
#include "ex_vrp/search/primitives.h"

#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <numeric>
#include <optional>
#include <set>
#include <sstream>
#include <string>
#include <tuple>
#include <type_traits>
#include <variant>
#include <vector>

using namespace ex_vrp;

// Portable wrapper for enif_get_int64. On macOS (both ARM64 and x86_64), the
// NIF API macro maps enif_get_int64 to enif_get_long (which takes `long*`),
// but int64_t may be `long long` depending on the platform. Both are 64-bit,
// but the compiler rejects the type mismatch. The `long` intermediate is safe
// on all platforms where this NIF API exists (long is always 64-bit there).
static inline int nif_get_int64(ErlNifEnv *env, ERL_NIF_TERM term, int64_t *ip)
{
    long tmp;
    int ret = enif_get_int64(env, term, &tmp);
    if (ret)
        *ip = static_cast<int64_t>(tmp);
    return ret;
}

// nif_get_int64, reading the atom :infinity as the largest value, which
// leaves a limit unbounded.
static inline void
nif_get_int64_or_infinity(ErlNifEnv *env, ERL_NIF_TERM term, int64_t *ip)
{
    char buf[32];
    if (enif_get_atom(env, term, buf, sizeof(buf), ERL_NIF_LATIN1))
    {
        if (std::string(buf) == "infinity")
            *ip = std::numeric_limits<int64_t>::max();
        return;
    }

    nif_get_int64(env, term, ip);
}

// Reads an index into one of the problem's lists, throwing when the term is
// not a non-negative integer, so that a bad index is an error instead of a
// default or an unread value.
static size_t get_index(ErlNifEnv *env, ERL_NIF_TERM term, char const *field)
{
    int64_t result;
    if (!nif_get_int64(env, term, &result) || result < 0)
        throw std::invalid_argument(std::string("Expected non-negative "
                                                "integer index for ")
                                    + field);

    return static_cast<size_t>(result);
}

// Reads a required non-negative integer field from an Elixir map, throwing
// when the key is missing or the value does not decode.
static size_t get_map_uint(ErlNifEnv *env, ERL_NIF_TERM map, char const *field)
{
    ERL_NIF_TERM value;
    ERL_NIF_TERM key = enif_make_atom(env, field);
    int64_t result;
    if (!enif_get_map_value(env, map, key, &value)
        || !nif_get_int64(env, value, &result) || result < 0)
        throw std::invalid_argument(std::string("Expected non-negative "
                                                "integer field ")
                                    + field);

    return static_cast<size_t>(result);
}

// Reads a required integer field from an Elixir map, throwing when the key
// is missing or the value does not decode.
static int64_t
get_map_int64(ErlNifEnv *env, ERL_NIF_TERM map, char const *field)
{
    ERL_NIF_TERM value;
    ERL_NIF_TERM key = enif_make_atom(env, field);
    int64_t result;
    if (!enif_get_map_value(env, map, key, &value)
        || !nif_get_int64(env, value, &result))
        throw std::invalid_argument(std::string("Expected integer field ")
                                    + field);

    return result;
}

// Forward declarations
std::string decode_binary_to_string([[maybe_unused]] ErlNifEnv *env,
                                    ERL_NIF_TERM term);

// -----------------------------------------------------------------------------
// Resource Types
// -----------------------------------------------------------------------------

// Wrap ProblemData in a shared_ptr for resource management
struct ProblemDataResource
{
    std::shared_ptr<ProblemData> data;

    explicit ProblemDataResource(std::shared_ptr<ProblemData> d)
        : data(std::move(d))
    {
    }
};

// Wrap Solution for resource management
struct SolutionResource
{
    Solution solution;
    std::shared_ptr<ProblemData> problemData;  // Keep problem data alive

    SolutionResource(Solution s, std::shared_ptr<ProblemData> pd)
        : solution(std::move(s)), problemData(std::move(pd))
    {
    }
};

// Wrap CostEvaluator for resource management
struct CostEvaluatorResource
{
    CostEvaluator evaluator;

    CostEvaluatorResource(std::vector<double> loadPenalties,
                          double twPenalty,
                          double distPenalty)
        : evaluator(std::move(loadPenalties), twPenalty, distPenalty)
    {
    }
};

// Forward declaration
struct SearchRouteData;

// Shared data for search::Route - allows nodes to keep the route alive
// Member order matters for destruction: route is destroyed first (calls
// clear()), then ownedNodes is destroyed (deletes nodes). This ensures nodes
// are alive when Route::~Route() iterates over them.
struct SearchRouteData
{
    std::shared_ptr<ProblemData> problemData;  // Keep problem data alive
    std::vector<std::unique_ptr<search::Route::Node>>
        ownedNodes;  // Nodes we own
    std::unique_ptr<search::Route>
        route;  // Destroyed first (reverse declaration order)

    SearchRouteData(std::unique_ptr<search::Route> r,
                    std::shared_ptr<ProblemData> pd)
        : problemData(std::move(pd)), route(std::move(r))
    {
    }

    // Default destructor is fine - members destroyed in reverse order:
    // 1. route destroyed -> Route::~Route() calls clear(), nodes still alive
    // 2. ownedNodes destroyed -> nodes deleted
    // 3. problemData destroyed
};

// Wrap search::Route for resource management
struct SearchRouteResource
{
    std::shared_ptr<SearchRouteData> data;

    SearchRouteResource(std::unique_ptr<search::Route> r,
                        std::shared_ptr<ProblemData> pd)
        : data(std::make_shared<SearchRouteData>(std::move(r), std::move(pd)))
    {
    }

    // Convenience accessors
    search::Route *route() { return data->route.get(); }
    std::shared_ptr<ProblemData> &problemData() { return data->problemData; }
    std::vector<std::unique_ptr<search::Route::Node>> &ownedNodes()
    {
        return data->ownedNodes;
    }
};

// Wrap search::Route::Node for resource management
struct SearchNodeResource
{
    search::Route::Node
        *node;   // Pointer to node (may be owned by route or by us)
    bool owned;  // Whether we own this node
    std::shared_ptr<ProblemData> problemData;  // Keep problem data alive
    std::shared_ptr<SearchRouteData>
        parentRoute;  // Keep parent route alive (if node is from a route)

    // Constructor for standalone nodes (owned by us)
    SearchNodeResource(search::Route::Node *n,
                       bool o,
                       std::shared_ptr<ProblemData> pd)
        : node(n), owned(o), problemData(std::move(pd)), parentRoute(nullptr)
    {
    }

    // Constructor for nodes from a route (keeps route alive)
    SearchNodeResource(search::Route::Node *n,
                       std::shared_ptr<SearchRouteData> parent)
        : node(n),
          owned(false),
          problemData(parent->problemData),
          parentRoute(std::move(parent))
    {
    }

    SearchNodeResource(SearchNodeResource const &) = delete;
    SearchNodeResource &operator=(SearchNodeResource const &) = delete;

    ~SearchNodeResource()
    {
        if (owned && node)
        {
            delete node;
        }
    }
};

// Wrap Exchange operators for resource management
template <size_t N, size_t M> struct ExchangeOperatorResource
{
    std::unique_ptr<search::Exchange<N, M>> op;
    std::shared_ptr<ProblemData> problemData;

    ExchangeOperatorResource(std::unique_ptr<search::Exchange<N, M>> o,
                             std::shared_ptr<ProblemData> pd)
        : op(std::move(o)), problemData(std::move(pd))
    {
    }
};

// Wrap SwapRoutes operator
struct SwapRoutesResource
{
    std::unique_ptr<search::SwapRoutes> op;
    std::shared_ptr<ProblemData> problemData;

    SwapRoutesResource(std::unique_ptr<search::SwapRoutes> o,
                       std::shared_ptr<ProblemData> pd)
        : op(std::move(o)), problemData(std::move(pd))
    {
    }
};

// Wrap SwapTails operator
struct SwapTailsResource
{
    std::unique_ptr<search::SwapTails> op;
    std::shared_ptr<ProblemData> problemData;

    SwapTailsResource(std::unique_ptr<search::SwapTails> o,
                      std::shared_ptr<ProblemData> pd)
        : op(std::move(o)), problemData(std::move(pd))
    {
    }
};

// Wrap RelocateWithDepot operator
struct RelocateWithDepotResource
{
    std::unique_ptr<search::RelocateWithDepot> op;
    std::shared_ptr<ProblemData> problemData;

    RelocateWithDepotResource(std::unique_ptr<search::RelocateWithDepot> o,
                              std::shared_ptr<ProblemData> pd)
        : op(std::move(o)), problemData(std::move(pd))
    {
    }
};

// Wrap RandomNumberGenerator for resource management
struct RNGResource
{
    RandomNumberGenerator rng;

    explicit RNGResource(uint32_t seed) : rng(seed) {}
    explicit RNGResource(std::array<uint32_t, 4> state) : rng(state) {}
};

// Wrap DynamicBitset for resource management
struct DynamicBitsetResource
{
    DynamicBitset bitset;

    explicit DynamicBitsetResource(size_t numBits) : bitset(numBits) {}
    explicit DynamicBitsetResource(DynamicBitset b) : bitset(std::move(b)) {}
};

// Wrap DurationSegment for resource management
struct DurationSegmentResource
{
    DurationSegment segment;

    DurationSegmentResource() : segment() {}
    explicit DurationSegmentResource(const DurationSegment &s) : segment(s) {}
};

// Wrap LoadSegment for resource management
struct LoadSegmentResource
{
    LoadSegment segment;

    LoadSegmentResource() : segment() {}
    explicit LoadSegmentResource(const LoadSegment &s) : segment(s) {}
};

// Wrap LocalSearch for resource management - allows reuse across iterations
struct LocalSearchResource
{
    std::shared_ptr<ProblemData> problemData;

    // Owned data
    search::PerturbationParams perturbParams;
    search::PerturbationManager perturbManager;
    search::SearchSpace::Neighbours neighbours;

    // Persistent RNG - reused across all calls like PyVRP does
    RandomNumberGenerator rng;

    // Owned operators (keep them alive)
    std::unique_ptr<search::Exchange<1, 0>> exchange10;
    std::unique_ptr<search::Exchange<2, 0>> exchange20;
    std::unique_ptr<search::Exchange<1, 1>> exchange11;
    std::unique_ptr<search::Exchange<2, 1>> exchange21;
    std::unique_ptr<search::Exchange<2, 2>> exchange22;
    std::unique_ptr<search::SwapTails> swapTails;
    std::unique_ptr<search::RelocateWithDepot> relocateDepot;
    std::unique_ptr<search::RelocateShipment> relocateShipment;
    std::unique_ptr<search::SwapRoutes> swapRoutes;

    // The local search object (must be last - uses references to above)
    std::unique_ptr<search::LocalSearch> ls;

    LocalSearchResource(std::shared_ptr<ProblemData> pd,
                        search::SearchSpace::Neighbours n,
                        uint32_t seed)
        : problemData(std::move(pd)),
          perturbParams(1, 25),
          perturbManager(perturbParams),
          neighbours(std::move(n)),
          rng(seed),
          exchange10(std::make_unique<search::Exchange<1, 0>>(*problemData)),
          exchange20(std::make_unique<search::Exchange<2, 0>>(*problemData)),
          exchange11(std::make_unique<search::Exchange<1, 1>>(*problemData)),
          exchange21(std::make_unique<search::Exchange<2, 1>>(*problemData)),
          exchange22(std::make_unique<search::Exchange<2, 2>>(*problemData))
    {
        auto &data = *problemData;

        // Create LocalSearch
        ls = std::make_unique<search::LocalSearch>(
            data, neighbours, perturbManager);

        // Add default operators matching PyVRP
        ls->addNodeOperator(*exchange10);
        ls->addNodeOperator(*exchange20);
        ls->addNodeOperator(*exchange11);
        ls->addNodeOperator(*exchange21);
        ls->addNodeOperator(*exchange22);

        if (search::supports<search::SwapTails>(data))
        {
            swapTails = std::make_unique<search::SwapTails>(data);
            ls->addNodeOperator(*swapTails);
        }

        if (search::supports<search::RelocateWithDepot>(data))
        {
            relocateDepot = std::make_unique<search::RelocateWithDepot>(data);
            ls->addNodeOperator(*relocateDepot);
        }

        if (search::supports<search::RelocateShipment>(data))
        {
            relocateShipment = std::make_unique<search::RelocateShipment>(
                data, ls->neighbours());
            ls->addNodeOperator(*relocateShipment);
        }

        // SwapStar used to go here. It was measured on the full benchmark
        // corpus and removed in 0.9.0 -- no instance improved, and iteration
        // throughput fell 13% overall and up to 90% on the large ones. See the
        // 0.9.0 CHANGELOG entry for the numbers and for the one configuration
        // the experiment never tried (a bounded per-pass timeout).
        if (search::supports<search::SwapRoutes>(data))
        {
            swapRoutes = std::make_unique<search::SwapRoutes>(data);
            ls->addRouteOperator(*swapRoutes);
        }
    }
};

// Type aliases for templated operator resources (macros don't like angle
// brackets)
using Exchange10Resource = ExchangeOperatorResource<1, 0>;
using Exchange11Resource = ExchangeOperatorResource<1, 1>;
using Exchange20Resource = ExchangeOperatorResource<2, 0>;
using Exchange21Resource = ExchangeOperatorResource<2, 1>;
using Exchange22Resource = ExchangeOperatorResource<2, 2>;
using Exchange30Resource = ExchangeOperatorResource<3, 0>;
using Exchange31Resource = ExchangeOperatorResource<3, 1>;
using Exchange32Resource = ExchangeOperatorResource<3, 2>;
using Exchange33Resource = ExchangeOperatorResource<3, 3>;

FINE_RESOURCE(ProblemDataResource);
FINE_RESOURCE(SolutionResource);
FINE_RESOURCE(CostEvaluatorResource);
FINE_RESOURCE(SearchRouteResource);
FINE_RESOURCE(SearchNodeResource);
FINE_RESOURCE(Exchange10Resource);
FINE_RESOURCE(Exchange11Resource);
FINE_RESOURCE(Exchange20Resource);
FINE_RESOURCE(Exchange21Resource);
FINE_RESOURCE(Exchange22Resource);
FINE_RESOURCE(Exchange30Resource);
FINE_RESOURCE(Exchange31Resource);
FINE_RESOURCE(Exchange32Resource);
FINE_RESOURCE(Exchange33Resource);
FINE_RESOURCE(SwapRoutesResource);
FINE_RESOURCE(SwapTailsResource);
FINE_RESOURCE(RelocateWithDepotResource);
FINE_RESOURCE(RNGResource);
FINE_RESOURCE(DynamicBitsetResource);
FINE_RESOURCE(DurationSegmentResource);
FINE_RESOURCE(LoadSegmentResource);
FINE_RESOURCE(LocalSearchResource);

// -----------------------------------------------------------------------------
// Forward Declarations: Helper Functions
// -----------------------------------------------------------------------------

static bool get_number_as_double([[maybe_unused]] ErlNifEnv *env,
                                 ERL_NIF_TERM term,
                                 double *out);

static bool
prepare_node_transfer(fine::ResourcePtr<SearchRouteResource> &route_resource,
                      fine::ResourcePtr<SearchNodeResource> &node_resource);

static void
complete_node_transfer(fine::ResourcePtr<SearchRouteResource> &route_resource,
                       fine::ResourcePtr<SearchNodeResource> &node_resource,
                       bool transfer_from_old_route);

static void reconcile_route_ownership_impl(
    search::Route *route1,
    search::Route *route2,
    std::vector<std::unique_ptr<search::Route::Node>> &owned1,
    std::vector<std::unique_ptr<search::Route::Node>> &owned2);

static void reconcile_route_ownership(
    fine::ResourcePtr<SearchRouteResource> &route1_resource,
    fine::ResourcePtr<SearchRouteResource> &route2_resource);

static void
reconcile_route_ownership(std::shared_ptr<SearchRouteData> &route1_data,
                          std::shared_ptr<SearchRouteData> &route2_data);

// -----------------------------------------------------------------------------
// Helper: Decode Elixir structs to C++ types
// -----------------------------------------------------------------------------

// Decode a single client from Elixir map
ProblemData::Client decode_client([[maybe_unused]] ErlNifEnv *env,
                                  ERL_NIF_TERM term)
{
    std::vector<int64_t> delivery_vec, pickup_vec;
    int64_t service_duration = 0;
    int64_t tw_early = 0;
    int64_t tw_late = std::numeric_limits<int64_t>::max();
    int64_t release_time = 0;
    int64_t prize = 0;
    bool required = true;
    bool is_break = false;
    bool is_rest = false;
    std::optional<size_t> group = std::nullopt;

    ERL_NIF_TERM key, value;
    ErlNifMapIterator iter;

    if (!enif_map_iterator_create(env, term, &iter, ERL_NIF_MAP_ITERATOR_FIRST))
    {
        throw std::runtime_error("Expected map for client");
    }

    while (enif_map_iterator_get_pair(env, &iter, &key, &value))
    {
        char atom_buf[256];
        if (enif_get_atom(env, key, atom_buf, sizeof(atom_buf), ERL_NIF_LATIN1))
        {
            std::string key_str(atom_buf);

            if (key_str == "delivery")
            {
                // Decode list of integers
                unsigned len;
                if (enif_get_list_length(env, value, &len))
                {
                    delivery_vec.resize(len);
                    ERL_NIF_TERM head, tail = value;
                    for (unsigned i = 0; i < len; i++)
                    {
                        enif_get_list_cell(env, tail, &head, &tail);
                        int64_t v = 0;
                        nif_get_int64(env, head, &v);
                        delivery_vec[i] = v;
                    }
                }
            }
            else if (key_str == "pickup")
            {
                unsigned len;
                if (enif_get_list_length(env, value, &len))
                {
                    pickup_vec.resize(len);
                    ERL_NIF_TERM head, tail = value;
                    for (unsigned i = 0; i < len; i++)
                    {
                        enif_get_list_cell(env, tail, &head, &tail);
                        int64_t v = 0;
                        nif_get_int64(env, head, &v);
                        pickup_vec[i] = v;
                    }
                }
            }
            else if (key_str == "service_duration")
            {
                nif_get_int64(env, value, &service_duration);
            }
            else if (key_str == "tw_early")
            {
                nif_get_int64(env, value, &tw_early);
            }
            else if (key_str == "tw_late")
            {
                // Check for :infinity atom
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        tw_late = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &tw_late);
                }
            }
            else if (key_str == "release_time")
            {
                nif_get_int64(env, value, &release_time);
            }
            else if (key_str == "prize")
            {
                nif_get_int64(env, value, &prize);
            }
            else if (key_str == "required")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    required = (std::string(buf) == "true");
                }
            }
            else if (key_str == "is_break")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    is_break = (std::string(buf) == "true");
                }
            }
            else if (key_str == "is_rest")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    is_rest = (std::string(buf) == "true");
                }
            }
            else if (key_str == "group")
            {
                // Check for nil
                char buf[32];
                if (!enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1)
                    || std::string(buf) != "nil")
                {
                    group = get_index(env, value, "client group");
                }
            }
        }
        enif_map_iterator_next(env, &iter);
    }
    enif_map_iterator_destroy(env, &iter);

    // Convert multi-dimensional to single value (PyVRP uses vectors now)
    std::vector<Load> delivery_loads, pickup_loads;
    for (auto d : delivery_vec)
        delivery_loads.push_back(Load(d));
    for (auto p : pickup_vec)
        pickup_loads.push_back(Load(p));

    // If empty, use defaults
    if (delivery_loads.empty())
        delivery_loads.push_back(Load(0));
    if (pickup_loads.empty())
        pickup_loads.push_back(Load(0));

    return ProblemData::Client(std::move(delivery_loads),
                               std::move(pickup_loads),
                               Duration(service_duration),
                               Duration(tw_early),
                               Duration(tw_late),
                               Duration(release_time),
                               Cost(prize),
                               required,
                               group,
                               std::string(""),  // name
                               is_break,
                               is_rest);
}

// Decode a single depot from Elixir map
ProblemData::Depot decode_depot([[maybe_unused]] ErlNifEnv *env,
                                ERL_NIF_TERM term)
{
    int64_t service_duration = 0;
    int64_t reload_cost = 0;
    int64_t tw_early = 0;
    int64_t tw_late = std::numeric_limits<int64_t>::max();

    ERL_NIF_TERM key, value;
    ErlNifMapIterator iter;

    if (!enif_map_iterator_create(env, term, &iter, ERL_NIF_MAP_ITERATOR_FIRST))
    {
        throw std::runtime_error("Expected map for depot");
    }

    while (enif_map_iterator_get_pair(env, &iter, &key, &value))
    {
        char atom_buf[256];
        if (enif_get_atom(env, key, atom_buf, sizeof(atom_buf), ERL_NIF_LATIN1))
        {
            std::string key_str(atom_buf);

            if (key_str == "service_duration")
            {
                nif_get_int64(env, value, &service_duration);
            }
            else if (key_str == "reload_cost")
            {
                nif_get_int64(env, value, &reload_cost);
            }
            else if (key_str == "tw_early")
            {
                nif_get_int64(env, value, &tw_early);
            }
            else if (key_str == "tw_late")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        tw_late = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &tw_late);
                }
            }
        }
        enif_map_iterator_next(env, &iter);
    }
    enif_map_iterator_destroy(env, &iter);

    return ProblemData::Depot(Duration(tw_early),
                              Duration(tw_late),
                              Duration(service_duration),
                              Cost(reload_cost));
}

// Decode a single vehicle type from Elixir map
ProblemData::VehicleType decode_vehicle_type([[maybe_unused]] ErlNifEnv *env,
                                             ERL_NIF_TERM term,
                                             size_t num_dims)
{
    int64_t num_available = 1;
    std::vector<int64_t> capacity_vec;
    int64_t start_depot = 0;
    int64_t end_depot = 0;
    int64_t fixed_cost = 0;
    int64_t tw_early = 0;
    int64_t tw_late = std::numeric_limits<int64_t>::max();
    int64_t shift_duration = std::numeric_limits<int64_t>::max();
    int64_t overtime_start = std::numeric_limits<int64_t>::max();
    int64_t max_distance = std::numeric_limits<int64_t>::max();
    int64_t max_distance_per_trip = std::numeric_limits<int64_t>::max();
    int64_t max_drive = std::numeric_limits<int64_t>::max();
    int64_t max_drive_between_breaks = std::numeric_limits<int64_t>::max();
    int64_t break_duration = 0;
    int64_t max_work_between_breaks = std::numeric_limits<int64_t>::max();
    int64_t drive_carry_in = 0;
    int64_t work_carry_in = 0;
    int64_t work_after_end = 0;
    int64_t rest_duration = 0;
    int64_t max_duty_period = std::numeric_limits<int64_t>::max();
    int64_t max_duty_drive = std::numeric_limits<int64_t>::max();
    int64_t duty_carry_in = 0;
    int64_t duty_drive_carry_in = 0;
    int64_t duty_after_end = 0;
    int64_t reduced_max_duty_period = -1;  // Unset (nil): max_duty_period
    int64_t max_reduced_rests = 0;
    int64_t extended_max_duty_drive = -1;  // Unset (nil): max_duty_drive
    int64_t max_extended_drives = 0;
    int64_t extended_drive_start = std::numeric_limits<int64_t>::max();
    int64_t unit_extended_drive_cost = 0;
    int64_t unit_distance_cost = 1;
    int64_t unit_duration_cost = 0;
    int64_t profile = 0;
    std::optional<int64_t> max_duration = std::nullopt;
    std::optional<int64_t> start_late = std::nullopt;
    int64_t unit_overtime_cost = 0;
    std::vector<int64_t> reload_depots_vec;
    int64_t max_reloads = std::numeric_limits<int64_t>::max();
    std::vector<int64_t> initial_load_vec;
    std::vector<std::pair<int64_t, int64_t>> forbidden_windows_raw;
    std::string name;

    ERL_NIF_TERM key, value;
    ErlNifMapIterator iter;

    if (!enif_map_iterator_create(env, term, &iter, ERL_NIF_MAP_ITERATOR_FIRST))
    {
        throw std::runtime_error("Expected map for vehicle_type");
    }

    while (enif_map_iterator_get_pair(env, &iter, &key, &value))
    {
        char atom_buf[256];
        if (enif_get_atom(env, key, atom_buf, sizeof(atom_buf), ERL_NIF_LATIN1))
        {
            std::string key_str(atom_buf);

            if (key_str == "num_available")
            {
                nif_get_int64(env, value, &num_available);
            }
            else if (key_str == "capacity")
            {
                // Handle list or single value
                unsigned len;
                if (enif_get_list_length(env, value, &len))
                {
                    capacity_vec.resize(len);
                    ERL_NIF_TERM head, tail = value;
                    for (unsigned i = 0; i < len; i++)
                    {
                        enif_get_list_cell(env, tail, &head, &tail);
                        int64_t v = 0;
                        nif_get_int64(env, head, &v);
                        capacity_vec[i] = v;
                    }
                }
            }
            else if (key_str == "start_depot")
            {
                start_depot = static_cast<int64_t>(
                    get_index(env, value, "start_depot"));
            }
            else if (key_str == "end_depot")
            {
                end_depot
                    = static_cast<int64_t>(get_index(env, value, "end_depot"));
            }
            else if (key_str == "fixed_cost")
            {
                nif_get_int64(env, value, &fixed_cost);
            }
            else if (key_str == "tw_early")
            {
                nif_get_int64(env, value, &tw_early);
            }
            else if (key_str == "tw_late")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        tw_late = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &tw_late);
                }
            }
            else if (key_str == "shift_duration")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        shift_duration = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &shift_duration);
                }
            }
            else if (key_str == "overtime_start")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        overtime_start = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &overtime_start);
                }
            }
            else if (key_str == "max_distance")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        max_distance = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &max_distance);
                }
            }
            else if (key_str == "max_distance_per_trip")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        max_distance_per_trip
                            = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &max_distance_per_trip);
                }
            }
            else if (key_str == "max_drive")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        max_drive = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &max_drive);
                }
            }
            else if (key_str == "max_drive_between_breaks")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        max_drive_between_breaks
                            = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &max_drive_between_breaks);
                }
            }
            else if (key_str == "max_work_between_breaks")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        max_work_between_breaks
                            = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &max_work_between_breaks);
                }
            }
            else if (key_str == "drive_carry_in")
            {
                nif_get_int64(env, value, &drive_carry_in);
            }
            else if (key_str == "work_carry_in")
            {
                nif_get_int64(env, value, &work_carry_in);
            }
            else if (key_str == "work_after_end")
            {
                nif_get_int64(env, value, &work_after_end);
            }
            else if (key_str == "break_duration")
            {
                nif_get_int64(env, value, &break_duration);
            }
            else if (key_str == "duty_rule" && enif_is_map(env, value))
            {
                // An ExVrp.DutyRule; nil leaves every rest field unset.
                auto const read = [&](char const *field, int64_t *out)
                {
                    ERL_NIF_TERM fieldValue;
                    if (enif_get_map_value(env,
                                           value,
                                           enif_make_atom(env, field),
                                           &fieldValue))
                        nif_get_int64_or_infinity(env, fieldValue, out);
                };

                read("rest_duration", &rest_duration);
                read("max_duty", &max_duty_period);
                read("max_drive", &max_duty_drive);
                read("duty_carry_in", &duty_carry_in);
                read("drive_carry_in", &duty_drive_carry_in);
                read("duty_after_end", &duty_after_end);
                read("reduced_max_duty", &reduced_max_duty_period);
                read("max_reduced_rests", &max_reduced_rests);
                read("extended_max_drive", &extended_max_duty_drive);
                read("max_extended_drives", &max_extended_drives);
            }
            else if (key_str == "unit_distance_cost")
            {
                nif_get_int64(env, value, &unit_distance_cost);
            }
            else if (key_str == "unit_duration_cost")
            {
                nif_get_int64(env, value, &unit_duration_cost);
            }
            else if (key_str == "profile")
            {
                profile
                    = static_cast<int64_t>(get_index(env, value, "profile"));
            }
            else if (key_str == "max_duration")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                        max_duration = std::numeric_limits<int64_t>::max();
                }
                else
                {
                    int64_t parsed = 0;
                    nif_get_int64(env, value, &parsed);
                    max_duration = parsed;
                }
            }
            else if (key_str == "unit_overtime_cost")
            {
                nif_get_int64(env, value, &unit_overtime_cost);
            }
            else if (key_str == "start_late" && enif_is_number(env, value))
            {
                int64_t parsed = 0;
                nif_get_int64(env, value, &parsed);
                start_late = parsed;
            }
            else if (key_str == "extended_drive" && enif_is_map(env, value))
            {
                // An ExVrp.ExtendedDrive; nil prices no driving.
                ERL_NIF_TERM fieldValue;
                if (enif_get_map_value(
                        env, value, enif_make_atom(env, "start"), &fieldValue))
                    nif_get_int64(env, fieldValue, &extended_drive_start);

                if (enif_get_map_value(env,
                                       value,
                                       enif_make_atom(env, "unit_cost"),
                                       &fieldValue))
                    nif_get_int64(env, fieldValue, &unit_extended_drive_cost);
            }
            else if (key_str == "reload_depots")
            {
                unsigned len;
                if (enif_get_list_length(env, value, &len))
                {
                    reload_depots_vec.resize(len);
                    ERL_NIF_TERM head, tail = value;
                    for (unsigned i = 0; i < len; i++)
                    {
                        enif_get_list_cell(env, tail, &head, &tail);
                        reload_depots_vec[i] = static_cast<int64_t>(
                            get_index(env, head, "reload_depots"));
                    }
                }
            }
            else if (key_str == "max_reloads")
            {
                char buf[32];
                if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    if (std::string(buf) == "infinity")
                    {
                        max_reloads = std::numeric_limits<int64_t>::max();
                    }
                }
                else
                {
                    nif_get_int64(env, value, &max_reloads);
                }
            }
            else if (key_str == "initial_load")
            {
                unsigned len;
                if (enif_get_list_length(env, value, &len))
                {
                    initial_load_vec.resize(len);
                    ERL_NIF_TERM head, tail = value;
                    for (unsigned i = 0; i < len; i++)
                    {
                        enif_get_list_cell(env, tail, &head, &tail);
                        int64_t v = 0;
                        nif_get_int64(env, head, &v);
                        initial_load_vec[i] = v;
                    }
                }
            }
            else if (key_str == "forbidden_windows")
            {
                unsigned len;
                if (enif_get_list_length(env, value, &len))
                {
                    forbidden_windows_raw.reserve(len);
                    ERL_NIF_TERM head, tail = value;
                    for (unsigned i = 0; i < len; i++)
                    {
                        enif_get_list_cell(env, tail, &head, &tail);
                        int arity;
                        const ERL_NIF_TERM *elems;
                        if (enif_get_tuple(env, head, &arity, &elems)
                            && arity == 2)
                        {
                            int64_t start = 0, end = 0;
                            nif_get_int64(env, elems[0], &start);
                            nif_get_int64(env, elems[1], &end);
                            forbidden_windows_raw.push_back({start, end});
                        }
                    }
                }
            }
            else if (key_str == "name")
            {
                name = decode_binary_to_string(env, value);
            }
        }
        enif_map_iterator_next(env, &iter);
    }
    enif_map_iterator_destroy(env, &iter);

    // Convert capacity to vector<Load>
    std::vector<Load> capacity_loads;
    capacity_loads.reserve(std::max(capacity_vec.size(), num_dims));
    for (auto c : capacity_vec)
        capacity_loads.push_back(Load(c));

    // Ensure capacity has the right number of dimensions
    while (capacity_loads.size() < num_dims)
        capacity_loads.push_back(Load(0));

    // Convert initial_load to vector<Load>
    std::vector<Load> initial_loads;
    initial_loads.reserve(initial_load_vec.size());
    for (auto l : initial_load_vec)
        initial_loads.push_back(Load(l));

    // Convert reload_depots to vector<size_t>
    std::vector<size_t> reload_depots;
    reload_depots.reserve(reload_depots_vec.size());
    for (auto d : reload_depots_vec)
        reload_depots.push_back(static_cast<size_t>(d));

    // Convert forbidden_windows to vector<pair<Duration, Duration>>
    std::vector<std::pair<Duration, Duration>> forbidden_windows;
    forbidden_windows.reserve(forbidden_windows_raw.size());
    for (auto const &[s, e] : forbidden_windows_raw)
        forbidden_windows.push_back({Duration(s), Duration(e)});

    if (num_available < 0)
        throw std::invalid_argument("num_available must be >= 0.");

    return ProblemData::VehicleType(
        static_cast<size_t>(num_available),
        std::move(capacity_loads),
        static_cast<size_t>(start_depot),
        static_cast<size_t>(end_depot),
        Cost(fixed_cost),
        Duration(tw_early),
        Duration(tw_late),
        Duration(shift_duration),
        Distance(max_distance),
        Cost(unit_distance_cost),
        Cost(unit_duration_cost),
        static_cast<size_t>(profile),
        start_late ? std::optional<Duration>(Duration(*start_late))
                   : std::nullopt,
        std::move(initial_loads),
        std::move(reload_depots),
        static_cast<size_t>(max_reloads),
        max_duration ? std::optional<Duration>(Duration(*max_duration))
                     : std::nullopt,
        Cost(unit_overtime_cost),
        std::move(name),
        std::move(forbidden_windows),
        Duration(overtime_start),
        Distance(max_distance_per_trip),
        Duration(max_drive),
        Duration(max_drive_between_breaks),
        Duration(break_duration),
        Duration(max_work_between_breaks),
        Duration(drive_carry_in),
        Duration(work_carry_in),
        Duration(work_after_end),
        Duration(rest_duration),
        Duration(max_duty_period),
        Duration(max_duty_drive),
        Duration(duty_carry_in),
        Duration(duty_drive_carry_in),
        Duration(duty_after_end),
        Duration(extended_drive_start),
        Cost(unit_extended_drive_cost),
        reduced_max_duty_period < 0
            ? std::nullopt
            : std::optional<Duration>(Duration(reduced_max_duty_period)),
        static_cast<size_t>(max_reduced_rests),
        extended_max_duty_drive < 0
            ? std::nullopt
            : std::optional<Duration>(Duration(extended_max_duty_drive)),
        static_cast<size_t>(max_extended_drives));
}

static_assert(std::endian::native == std::endian::little,
              "Matrix binaries are little-endian int64s, copied as they are");

// Measures arrive as binaries of little-endian int64s and are copied straight
// into the solver's storage, which holds for any measure that is one int64.
template <typename T>
constexpr bool copies_from_int64_binary
    = sizeof(T) == sizeof(int64_t) && std::is_trivially_copyable_v<T>;

// Decodes a binary of little-endian int64s into `count` measures. Throws when
// the binary holds any other number.
template <typename T>
std::vector<T> decode_int64_binary(ErlNifBinary const &bin, size_t count)
{
    static_assert(copies_from_int64_binary<T>);

    if (bin.size != count * sizeof(int64_t))
        throw std::invalid_argument(
            "Matrix binary holds " + std::to_string(bin.size / sizeof(int64_t))
            + " values, expected " + std::to_string(count));

    std::vector<T> data(count);
    std::memcpy(data.data(), bin.data, bin.size);
    return data;
}

// Decodes a list of integers into measures.
template <typename T>
std::vector<T> decode_int64_list(ErlNifEnv *env, ERL_NIF_TERM term)
{
    unsigned length;
    if (!enif_get_list_length(env, term, &length))
        throw std::invalid_argument("Expected a matrix row as a list or "
                                    "binary");

    std::vector<T> data;
    data.reserve(length);

    ERL_NIF_TERM head, tail = term;
    while (enif_get_list_cell(env, tail, &head, &tail))
    {
        int64_t val = 0;
        nif_get_int64(env, head, &val);
        data.push_back(T(val));
    }

    return data;
}

// Decodes one matrix row, given as a list of integers or as a binary of
// `num_locations` little-endian int64s.
template <typename T>
std::vector<T>
decode_matrix_row(ErlNifEnv *env, ERL_NIF_TERM term, size_t num_locations)
{
    ErlNifBinary bin;
    if (enif_inspect_binary(env, term, &bin))
        return decode_int64_binary<T>(bin, num_locations);

    return decode_int64_list<T>(env, term);
}

// Decodes a square matrix over `num_locations` locations, given as a nested
// list of rows or as one binary of little-endian int64s in row-major order.
// The binary is copied, never walked, so it is the cheap form for large
// matrices.
template <typename T>
Matrix<T> decode_matrix(ErlNifEnv *env, ERL_NIF_TERM term, size_t num_locations)
{
    ErlNifBinary bin;
    if (enif_inspect_binary(env, term, &bin))
        return Matrix<T>(
            decode_int64_binary<T>(bin, num_locations * num_locations),
            num_locations,
            num_locations);

    unsigned num_rows;
    if (!enif_get_list_length(env, term, &num_rows) || num_rows == 0)
        return Matrix<T>();

    ERL_NIF_TERM head, tail = term;
    enif_get_list_cell(env, tail, &head, &tail);

    unsigned num_cols;
    if (!enif_get_list_length(env, head, &num_cols) || num_cols == 0)
        return Matrix<T>();

    std::vector<T> data;
    data.reserve(static_cast<size_t>(num_rows) * num_cols);

    tail = term;
    for (unsigned r = 0; r < num_rows; r++)
    {
        enif_get_list_cell(env, tail, &head, &tail);

        ERL_NIF_TERM cell_head, cell_tail = head;
        for (unsigned c = 0; c < num_cols; c++)
        {
            enif_get_list_cell(env, cell_tail, &cell_head, &cell_tail);
            int64_t val = 0;
            nif_get_int64(env, cell_head, &val);
            data.push_back(T(val));
        }
    }

    return Matrix<T>(std::move(data), num_rows, num_cols);
}

// Decodes a list of `%{matrix: index, override_row: nil | {row, distances,
// durations}}` maps, one per routing profile.
std::vector<ProblemData::Profile>
decode_profiles(ErlNifEnv *env, ERL_NIF_TERM term, size_t num_locations)
{
    unsigned length;
    if (!enif_get_list_length(env, term, &length))
        throw std::invalid_argument("Expected list for profiles");

    std::vector<ProblemData::Profile> profiles;
    profiles.reserve(length);

    ERL_NIF_TERM head, tail = term;
    while (enif_get_list_cell(env, tail, &head, &tail))
    {
        ProblemData::Profile profile;
        profile.matrix = get_map_uint(env, head, "matrix");

        ERL_NIF_TERM override_term;
        ERL_NIF_TERM key = enif_make_atom(env, "override_row");
        if (!enif_get_map_value(env, head, key, &override_term)
            || enif_is_identical(override_term, enif_make_atom(env, "nil")))
        {
            profiles.push_back(std::move(profile));
            continue;
        }

        int arity;
        ERL_NIF_TERM const *elements;
        int64_t row;
        if (!enif_get_tuple(env, override_term, &arity, &elements) || arity != 3
            || !nif_get_int64(env, elements[0], &row) || row < 0)
            throw std::invalid_argument("Expected override_row as nil or "
                                        "{row, distances, durations}");

        profile.overrideRow = static_cast<size_t>(row);
        profile.distanceRow
            = decode_matrix_row<Distance>(env, elements[1], num_locations);
        profile.durationRow
            = decode_matrix_row<Duration>(env, elements[2], num_locations);

        profiles.push_back(std::move(profile));
    }

    return profiles;
}

// Decode Elixir binary to std::string
std::string decode_binary_to_string([[maybe_unused]] ErlNifEnv *env,
                                    ERL_NIF_TERM term)
{
    ErlNifBinary bin;
    if (enif_inspect_binary(env, term, &bin))
    {
        return std::string(reinterpret_cast<char *>(bin.data), bin.size);
    }
    // Try as iolist (which includes charlists)
    if (enif_inspect_iolist_as_binary(env, term, &bin))
    {
        return std::string(reinterpret_cast<char *>(bin.data), bin.size);
    }
    return "";
}

// Decode a ClientGroup from Elixir map
ProblemData::ClientGroup decode_client_group([[maybe_unused]] ErlNifEnv *env,
                                             ERL_NIF_TERM term)
{
    std::vector<size_t> clients;
    bool required = true;
    std::string name = "";

    ERL_NIF_TERM key, value;

    // Get clients list
    key = enif_make_atom(env, "clients");
    if (enif_get_map_value(env, term, key, &value))
    {
        unsigned len;
        if (enif_get_list_length(env, value, &len))
        {
            clients.reserve(len);
            ERL_NIF_TERM head, tail = value;
            for (unsigned i = 0; i < len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                clients.push_back(get_index(env, head, "group client"));
            }
        }
    }

    // Get required
    key = enif_make_atom(env, "required");
    if (enif_get_map_value(env, term, key, &value))
    {
        char atom_buf[16];
        if (enif_get_atom(
                env, value, atom_buf, sizeof(atom_buf), ERL_NIF_LATIN1))
        {
            required = (std::string(atom_buf) == "true");
        }
    }

    // Get name
    key = enif_make_atom(env, "name");
    if (enif_get_map_value(env, term, key, &value))
    {
        name = decode_binary_to_string(env, value);
    }

    return ProblemData::ClientGroup(clients, required, name);
}

// Decode a SameVehicleGroup from Elixir map
ProblemData::SameVehicleGroup
decode_same_vehicle_group([[maybe_unused]] ErlNifEnv *env, ERL_NIF_TERM term)
{
    std::vector<size_t> clients;
    std::string name = "";

    ERL_NIF_TERM key, value;

    // Get clients list
    key = enif_make_atom(env, "clients");
    if (enif_get_map_value(env, term, key, &value))
    {
        unsigned len;
        if (enif_get_list_length(env, value, &len))
        {
            clients.reserve(len);
            ERL_NIF_TERM head, tail = value;
            for (unsigned i = 0; i < len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                clients.push_back(get_index(env, head, "group client"));
            }
        }
    }

    // Get name
    key = enif_make_atom(env, "name");
    if (enif_get_map_value(env, term, key, &value))
    {
        name = decode_binary_to_string(env, value);
    }

    return ProblemData::SameVehicleGroup(clients, name);
}

// Decode a Shipment from an Elixir %ExVrp.Shipment{} map
ProblemData::Shipment decode_shipment(ErlNifEnv *env, ERL_NIF_TERM term)
{
    auto const pickup = get_map_uint(env, term, "pickup");
    auto const delivery = get_map_uint(env, term, "delivery");

    ERL_NIF_TERM amount_term;
    ERL_NIF_TERM key = enif_make_atom(env, "amount");
    if (!enif_get_map_value(env, term, key, &amount_term))
        throw std::invalid_argument("Shipment missing amount field");

    std::vector<Load> amount;
    ERL_NIF_TERM head, tail = amount_term;
    while (enif_get_list_cell(env, tail, &head, &tail))
    {
        int64_t value;
        if (!nif_get_int64(env, head, &value))
            throw std::invalid_argument("Shipment amount must be integers");

        amount.push_back(Load(value));
    }

    return ProblemData::Shipment(pickup, delivery, std::move(amount));
}

// -----------------------------------------------------------------------------
// NIF Functions
// -----------------------------------------------------------------------------

/**
 * Create ProblemData from Elixir Model struct.
 */
fine::Ok<fine::ResourcePtr<ProblemDataResource>>
create_problem_data([[maybe_unused]] ErlNifEnv *env, fine::Term model_term)
{
    // Decode the model map
    ERL_NIF_TERM clients_term, depots_term, vehicle_types_term;
    ERL_NIF_TERM distance_matrices_term, duration_matrices_term;

    ERL_NIF_TERM key;

    // Get clients
    key = enif_make_atom(env, "clients");
    if (!enif_get_map_value(env, model_term, key, &clients_term))
    {
        throw std::runtime_error("Model missing clients field");
    }

    // Get depots
    key = enif_make_atom(env, "depots");
    if (!enif_get_map_value(env, model_term, key, &depots_term))
    {
        throw std::runtime_error("Model missing depots field");
    }

    // Get vehicle types
    key = enif_make_atom(env, "vehicle_types");
    if (!enif_get_map_value(env, model_term, key, &vehicle_types_term))
    {
        throw std::runtime_error("Model missing vehicle_types field");
    }

    // Get distance matrices (optional)
    key = enif_make_atom(env, "distance_matrices");
    bool has_dist_matrices
        = enif_get_map_value(env, model_term, key, &distance_matrices_term);

    // Get duration matrices (optional)
    key = enif_make_atom(env, "duration_matrices");
    bool has_dur_matrices
        = enif_get_map_value(env, model_term, key, &duration_matrices_term);

    // Get profiles (optional)
    ERL_NIF_TERM profiles_term;
    key = enif_make_atom(env, "profiles");
    bool has_profiles
        = enif_get_map_value(env, model_term, key, &profiles_term);

    // Get client groups (optional)
    ERL_NIF_TERM client_groups_term;
    key = enif_make_atom(env, "client_groups");
    bool has_client_groups
        = enif_get_map_value(env, model_term, key, &client_groups_term);

    // Get same vehicle groups (optional)
    ERL_NIF_TERM same_vehicle_groups_term;
    key = enif_make_atom(env, "same_vehicle_groups");
    bool has_same_vehicle_groups
        = enif_get_map_value(env, model_term, key, &same_vehicle_groups_term);

    // Get penalties (optional)
    ERL_NIF_TERM penalties_term;
    key = enif_make_atom(env, "penalties");
    bool has_penalties
        = enif_get_map_value(env, model_term, key, &penalties_term);

    // Get vehicle locks (optional)
    ERL_NIF_TERM locks_term;
    key = enif_make_atom(env, "vehicle_locks");
    bool has_locks = enif_get_map_value(env, model_term, key, &locks_term);

    // Get vehicle lock groups (optional)
    ERL_NIF_TERM lock_groups_term;
    key = enif_make_atom(env, "vehicle_lock_groups");
    bool has_lock_groups
        = enif_get_map_value(env, model_term, key, &lock_groups_term);

    // Get exclusive vehicle groups (optional)
    ERL_NIF_TERM exclusive_groups_term;
    key = enif_make_atom(env, "exclusive_vehicle_groups");
    bool has_exclusive_groups
        = enif_get_map_value(env, model_term, key, &exclusive_groups_term);

    // Get forbidden locations (optional)
    ERL_NIF_TERM forbidden_term;
    key = enif_make_atom(env, "forbidden");
    bool has_forbidden
        = enif_get_map_value(env, model_term, key, &forbidden_term);

    // Get shipments (optional)
    ERL_NIF_TERM shipments_term;
    key = enif_make_atom(env, "shipments");
    bool has_shipments
        = enif_get_map_value(env, model_term, key, &shipments_term);

    // Decode depots
    std::vector<ProblemData::Depot> depots;
    unsigned depots_len;
    enif_get_list_length(env, depots_term, &depots_len);
    depots.reserve(depots_len);

    ERL_NIF_TERM head, tail = depots_term;
    for (unsigned i = 0; i < depots_len; i++)
    {
        enif_get_list_cell(env, tail, &head, &tail);
        depots.push_back(decode_depot(env, head));
    }

    // Decode clients
    std::vector<ProblemData::Client> clients;
    unsigned clients_len;
    enif_get_list_length(env, clients_term, &clients_len);
    clients.reserve(clients_len);

    size_t num_dims = 1;  // Default dimension count

    tail = clients_term;
    for (unsigned i = 0; i < clients_len; i++)
    {
        enif_get_list_cell(env, tail, &head, &tail);
        auto client = decode_client(env, head);
        if (i == 0)
        {
            // Use first client's delivery dimension count as reference
            // (PyVRP requires consistent dimensions)
        }
        clients.push_back(std::move(client));
    }

    if (!clients.empty())
    {
        num_dims = clients[0].delivery.size();
    }

    // Decode vehicle types
    std::vector<ProblemData::VehicleType> vehicle_types;
    unsigned vt_len;
    enif_get_list_length(env, vehicle_types_term, &vt_len);
    vehicle_types.reserve(vt_len);

    tail = vehicle_types_term;
    for (unsigned i = 0; i < vt_len; i++)
    {
        enif_get_list_cell(env, tail, &head, &tail);
        vehicle_types.push_back(decode_vehicle_type(env, head, num_dims));
    }

    size_t const num_locations = depots.size() + clients.size();

    // Create matrices
    std::vector<Matrix<Distance>> dist_matrices;
    std::vector<Matrix<Duration>> dur_matrices;

    if (has_dist_matrices)
    {
        unsigned dm_len;
        enif_get_list_length(env, distance_matrices_term, &dm_len);
        if (dm_len > 0)
        {
            tail = distance_matrices_term;
            for (unsigned i = 0; i < dm_len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                dist_matrices.push_back(
                    decode_matrix<Distance>(env, head, num_locations));
            }
        }
    }

    if (has_dur_matrices)
    {
        unsigned dm_len;
        enif_get_list_length(env, duration_matrices_term, &dm_len);
        if (dm_len > 0)
        {
            tail = duration_matrices_term;
            for (unsigned i = 0; i < dm_len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                dur_matrices.push_back(
                    decode_matrix<Duration>(env, head, num_locations));
            }
        }
    }

    // Decode client groups
    std::vector<ProblemData::ClientGroup> client_groups;
    if (has_client_groups)
    {
        unsigned groups_len;
        if (enif_get_list_length(env, client_groups_term, &groups_len)
            && groups_len > 0)
        {
            client_groups.reserve(groups_len);
            tail = client_groups_term;
            for (unsigned i = 0; i < groups_len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                client_groups.push_back(decode_client_group(env, head));
            }
        }
    }

    // Decode same vehicle groups
    std::vector<ProblemData::SameVehicleGroup> same_vehicle_groups;
    if (has_same_vehicle_groups)
    {
        unsigned groups_len;
        if (enif_get_list_length(env, same_vehicle_groups_term, &groups_len)
            && groups_len > 0)
        {
            same_vehicle_groups.reserve(groups_len);
            tail = same_vehicle_groups_term;
            for (unsigned i = 0; i < groups_len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                same_vehicle_groups.push_back(
                    decode_same_vehicle_group(env, head));
            }
        }
    }

    std::vector<ProblemData::Shipment> shipments;
    if (has_shipments)
    {
        tail = shipments_term;
        while (enif_get_list_cell(env, tail, &head, &tail))
            shipments.push_back(decode_shipment(env, head));
    }

    std::vector<ProblemData::Profile> profiles;
    if (has_profiles)
        profiles = decode_profiles(env, profiles_term, num_locations);

    // Decode penalties: one list of per-location costs per profile. An empty
    // list is the caller declining the feature; anything else that does not
    // decode is an error, never a silent fallback to "no penalties".
    std::vector<std::vector<Cost>> penalties;
    if (has_penalties)
    {
        unsigned num_profiles;
        if (!enif_get_list_length(env, penalties_term, &num_profiles))
            throw std::invalid_argument("Expected list for penalties");

        penalties.reserve(num_profiles);
        tail = penalties_term;
        for (unsigned p = 0; p < num_profiles; p++)
        {
            enif_get_list_cell(env, tail, &head, &tail);

            std::vector<Cost> profile_penalties;
            profile_penalties.reserve(num_locations);

            ERL_NIF_TERM cost_head, cost_tail = head;
            while (enif_get_list_cell(env, cost_tail, &cost_head, &cost_tail))
            {
                ErlNifSInt64 value;
                if (!enif_get_int64(env, cost_head, &value) || value < 0)
                    throw std::invalid_argument(
                        "Penalty must be a non-negative integer");

                profile_penalties.push_back(Cost(value));
            }

            penalties.push_back(std::move(profile_penalties));
        }
    }

    // Decode vehicle locks: a list of %{location, vehicle_type, price} maps,
    // spread into one optional lock per location. Empty means no locks.
    std::vector<std::optional<ProblemData::VehicleLock>> locks;
    if (has_locks)
    {
        unsigned num_locks;
        if (!enif_get_list_length(env, locks_term, &num_locks))
            throw std::invalid_argument("Expected list for vehicle_locks");

        if (num_locks > 0)
            locks.resize(num_locations);

        tail = locks_term;
        for (unsigned idx = 0; idx < num_locks; idx++)
        {
            enif_get_list_cell(env, tail, &head, &tail);

            auto const location = get_map_uint(env, head, "location");
            auto const vehicle_type = get_map_uint(env, head, "vehicle_type");
            auto const price = get_map_int64(env, head, "price");

            if (location >= num_locations || price < 0)
                throw std::invalid_argument("Invalid vehicle lock");

            locks[location].emplace(
                ProblemData::VehicleLock{vehicle_type, Cost(price)});
        }
    }

    // Decode vehicle lock groups: disjoint lists of vehicle type indices,
    // spread into one group id per vehicle type. A group's id is its smallest
    // member, and a type in no group keeps its own index, so ids never clash.
    // Empty means every vehicle type is its own group.
    std::vector<size_t> lock_groups;
    if (has_lock_groups)
    {
        unsigned num_groups;
        if (!enif_get_list_length(env, lock_groups_term, &num_groups))
            throw std::invalid_argument(
                "Expected list for vehicle_lock_groups");

        if (num_groups > 0)
        {
            lock_groups.resize(vehicle_types.size());
            std::iota(lock_groups.begin(), lock_groups.end(), size_t{0});
        }

        std::vector<bool> grouped(vehicle_types.size(), false);
        tail = lock_groups_term;
        for (unsigned idx = 0; idx < num_groups; idx++)
        {
            enif_get_list_cell(env, tail, &head, &tail);

            std::vector<size_t> members;
            ERL_NIF_TERM member_head, member_tail = head;
            while (enif_get_list_cell(
                env, member_tail, &member_head, &member_tail))
            {
                unsigned long member;
                if (!enif_get_ulong(env, member_head, &member)
                    || member >= vehicle_types.size() || grouped[member])
                    throw std::invalid_argument("Invalid vehicle lock group");

                grouped[member] = true;
                members.push_back(member);
            }

            if (members.empty())
                throw std::invalid_argument("Invalid vehicle lock group");

            auto const group
                = *std::min_element(members.begin(), members.end());
            for (auto const member : members)
                lock_groups[member] = group;
        }
    }

    // Decode exclusive vehicle groups: lists of vehicle type indices, which
    // may overlap. ProblemData refuses empty groups and bad indices.
    std::vector<std::vector<size_t>> exclusive_groups;
    if (has_exclusive_groups)
    {
        unsigned num_groups;
        if (!enif_get_list_length(env, exclusive_groups_term, &num_groups))
            throw std::invalid_argument(
                "Expected list for exclusive_vehicle_groups");

        exclusive_groups.reserve(num_groups);
        tail = exclusive_groups_term;
        for (unsigned idx = 0; idx < num_groups; idx++)
        {
            enif_get_list_cell(env, tail, &head, &tail);

            std::vector<size_t> members;
            ERL_NIF_TERM member_head, member_tail = head;
            if (!enif_is_list(env, member_tail))
                throw std::invalid_argument("Invalid exclusive vehicle group");

            while (enif_get_list_cell(
                env, member_tail, &member_head, &member_tail))
            {
                unsigned long member;
                if (!enif_get_ulong(env, member_head, &member))
                    throw std::invalid_argument(
                        "Invalid exclusive vehicle group");

                members.push_back(member);
            }

            exclusive_groups.push_back(std::move(members));
        }
    }

    // Decode forbidden: one list of location indices per profile, inverted
    // into an allowed-set bitset.
    std::vector<DynamicBitset> allowed;
    if (has_forbidden)
    {
        unsigned num_profiles;
        if (!enif_get_list_length(env, forbidden_term, &num_profiles))
            throw std::invalid_argument(
                "Expected list for forbidden locations");

        allowed.reserve(num_profiles);
        tail = forbidden_term;
        for (unsigned p = 0; p < num_profiles; p++)
        {
            enif_get_list_cell(env, tail, &head, &tail);

            DynamicBitset profile_allowed(num_locations);
            profile_allowed.set();

            ERL_NIF_TERM idx_head, idx_tail = head;
            while (enif_get_list_cell(env, idx_tail, &idx_head, &idx_tail))
            {
                unsigned long location;
                if (!enif_get_ulong(env, idx_head, &location))
                    throw std::invalid_argument(
                        "Forbidden location must be an integer");

                // A depot index is rejected rather than dropped. Forbidding
                // one cannot be honoured — a vehicle starts and ends at its
                // depot regardless — so accepting it would hand the caller a
                // restriction that silently does nothing.
                if (location < depots.size())
                    throw std::invalid_argument("Cannot forbid a depot");

                if (location >= num_locations)
                    throw std::invalid_argument(
                        "Forbidden location out of range");

                profile_allowed[location] = false;
            }

            allowed.push_back(std::move(profile_allowed));
        }
    }

    // Create ProblemData
    auto problem_data
        = std::make_shared<ProblemData>(std::move(clients),
                                        std::move(depots),
                                        std::move(vehicle_types),
                                        std::move(dist_matrices),
                                        std::move(dur_matrices),
                                        std::move(client_groups),
                                        std::move(same_vehicle_groups),
                                        std::move(penalties),
                                        std::move(allowed),
                                        std::move(locks),
                                        std::move(profiles),
                                        std::move(shipments),
                                        std::move(lock_groups),
                                        std::move(exclusive_groups));

    return fine::Ok(fine::make_resource<ProblemDataResource>(problem_data));
}

FINE_NIF(create_problem_data, 0);

// The largest of a binary matrix's little-endian int64 cells, or 0 for an
// empty one: what Model.validate/1 bounds a matrix by, without reading every
// cell into Elixir terms.
int64_t matrix_binary_max_nif(ErlNifEnv *env, fine::Term binary_term)
{
    ErlNifBinary bin;
    if (!enif_inspect_binary(env, binary_term, &bin)
        || bin.size % sizeof(int64_t) != 0)
        throw std::invalid_argument("Expected a binary of int64 cells");

    int64_t largest = 0;
    for (size_t offset = 0; offset != bin.size; offset += sizeof(int64_t))
    {
        int64_t cell;
        std::memcpy(&cell, bin.data + offset, sizeof(cell));
        largest = std::max(largest, cell);
    }

    return largest;
}

FINE_NIF(matrix_binary_max_nif, ERL_NIF_DIRTY_JOB_CPU_BOUND);

/**
 * Get solution total distance.
 */
int64_t solution_distance([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SolutionResource> solution_resource)
{
    return static_cast<int64_t>(solution_resource->solution.distance());
}

FINE_NIF(solution_distance, 0);

/**
 * Get solution total duration.
 */
int64_t solution_duration([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SolutionResource> solution_resource)
{
    return static_cast<int64_t>(solution_resource->solution.duration());
}

FINE_NIF(solution_duration, 0);

/**
 * Check if solution is feasible.
 */
bool solution_is_feasible([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SolutionResource> solution_resource)
{
    return solution_resource->solution.isFeasible();
}

FINE_NIF(solution_is_feasible, 0);

/**
 * Check if solution is group feasible.
 *
 * Covers BOTH group constraints at once: the mutually exclusive client groups a
 * disjunctive time window expands into, and the same-vehicle groups that keep a
 * set of clients on one route. A false here does not say which was broken —
 * call solution_num_same_vehicle_violations to tell them apart.
 */
bool solution_is_group_feasible(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource)
{
    return solution_resource->solution.isGroupFeasible();
}

FINE_NIF(solution_is_group_feasible, 0);

/**
 * How many same-vehicle groups the solution splits across routes.
 *
 * Zero alongside an infeasible isGroupFeasible means the violation is a client
 * group, not a same-vehicle one.
 */
int64_t solution_num_same_vehicle_violations(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource)
{
    return static_cast<int64_t>(
        solution_resource->solution.numSameVehicleViolations());
}

FINE_NIF(solution_num_same_vehicle_violations, 0);

/**
 * Number of routes beyond the one each exclusive vehicle group allows.
 */
int64_t solution_num_exclusive_violations(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource)
{
    return static_cast<int64_t>(
        solution_resource->solution.numExclusiveViolations());
}

FINE_NIF(solution_num_exclusive_violations, 0);

/**
 * Check if solution is complete.
 */
bool solution_is_complete([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SolutionResource> solution_resource)
{
    return solution_resource->solution.isComplete();
}

FINE_NIF(solution_is_complete, 0);

/**
 * Get number of routes in solution.
 */
int64_t
solution_num_routes([[maybe_unused]] ErlNifEnv *env,
                    fine::ResourcePtr<SolutionResource> solution_resource)
{
    return static_cast<int64_t>(solution_resource->solution.numRoutes());
}

FINE_NIF(solution_num_routes, 0);

/**
 * Get number of clients in solution.
 */
int64_t
solution_num_clients([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<SolutionResource> solution_resource)
{
    return static_cast<int64_t>(solution_resource->solution.numClients());
}

FINE_NIF(solution_num_clients, 0);

/**
 * Get routes from solution as list of client index lists.
 */
fine::Term
solution_routes([[maybe_unused]] ErlNifEnv *env,
                fine::ResourcePtr<SolutionResource> solution_resource)
{
    auto &solution = solution_resource->solution;
    auto const &data = *solution_resource->problemData;

    auto const &routes = solution.routes();
    std::vector<ERL_NIF_TERM> route_terms;
    route_terms.reserve(routes.size());

    for (auto const &route : routes)
    {
        std::vector<ERL_NIF_TERM> client_terms;

        for (auto const &visit : route.visits())
        {
            // visits() returns client indices (already 0-based, relative to
            // clients). Breaks are the solver's own and never shown.
            if (!data.isBreak(visit))
                client_terms.push_back(
                    enif_make_int64(env, static_cast<int64_t>(visit)));
        }

        route_terms.push_back(enif_make_list_from_array(
            env, client_terms.data(), client_terms.size()));
    }

    return fine::Term(
        enif_make_list_from_array(env, route_terms.data(), route_terms.size()));
}

FINE_NIF(solution_routes, 0);

/**
 * Get routes from solution as, per route, its trips: a list of
 * %{start_depot: depot, clients: [client, ...]} maps. The inverse of the
 * {:trips, ...} warm-start form, where only the first trip starts at the
 * vehicle type's start depot and every later one at a reload depot. Unlike
 * the other listings this keeps break clients, so a rebuild from it keeps the
 * route's breaks.
 */
fine::Term solution_trips([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SolutionResource> solution_resource)
{
    auto &solution = solution_resource->solution;

    ERL_NIF_TERM keys[]
        = {enif_make_atom(env, "start_depot"), enif_make_atom(env, "clients")};

    auto const &routes = solution.routes();
    std::vector<ERL_NIF_TERM> route_terms;
    route_terms.reserve(routes.size());

    for (auto const &route : routes)
    {
        std::vector<ERL_NIF_TERM> trip_terms;
        trip_terms.reserve(route.numTrips());

        for (auto const &trip : route.trips())
        {
            std::vector<ERL_NIF_TERM> client_terms;
            client_terms.reserve(trip.size());

            for (auto const client : trip)
                client_terms.push_back(
                    enif_make_int64(env, static_cast<int64_t>(client)));

            ERL_NIF_TERM values[] = {
                enif_make_int64(env, static_cast<int64_t>(trip.startDepot())),
                enif_make_list_from_array(
                    env, client_terms.data(), client_terms.size())};

            ERL_NIF_TERM trip_term;
            enif_make_map_from_arrays(env, keys, values, 2, &trip_term);
            trip_terms.push_back(trip_term);
        }

        route_terms.push_back(enif_make_list_from_array(
            env, trip_terms.data(), trip_terms.size()));
    }

    return fine::Term(
        enif_make_list_from_array(env, route_terms.data(), route_terms.size()));
}

FINE_NIF(solution_trips, 0);

/**
 * Get unassigned client indices from solution.
 */
fine::Term
solution_unassigned([[maybe_unused]] ErlNifEnv *env,
                    fine::ResourcePtr<SolutionResource> solution_resource)
{
    auto &solution = solution_resource->solution;
    auto const &neighbours = solution.neighbours();
    auto const &data = *solution_resource->problemData;
    auto const numDepots = data.numDepots();

    std::vector<ERL_NIF_TERM> unassigned;

    // neighbours vector is indexed by location (depots first, then clients)
    // A None/nullopt entry means the location is unassigned
    // We only care about unassigned clients (indices >= numDepots), and not
    // about breaks: those are the solver's own, and a spare one is no loss.
    for (size_t i = numDepots; i < neighbours.size(); ++i)
    {
        if (!neighbours[i].has_value() && !data.isBreak(i))
        {
            unassigned.push_back(enif_make_int64(env, static_cast<int64_t>(i)));
        }
    }

    return fine::Term(
        enif_make_list_from_array(env, unassigned.data(), unassigned.size()));
}

FINE_NIF(solution_unassigned, 0);

/**
 * Get distance of a specific route in the solution.
 */
int64_t
solution_route_distance([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SolutionResource> solution_resource,
                        int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;  // Invalid index
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].distance());
}

FINE_NIF(solution_route_distance, 0);

/**
 * Get duration of a specific route in the solution.
 */
int64_t
solution_route_duration([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SolutionResource> solution_resource,
                        int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].duration());
}

FINE_NIF(solution_route_duration, 0);

/**
 * Get delivery load of a specific route in the solution.
 */
fine::Term
solution_route_delivery([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SolutionResource> solution_resource,
                        int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return fine::Term(enif_make_list(env, 0));
    }

    auto const &delivery = routes[static_cast<size_t>(route_idx)].delivery();
    std::vector<ERL_NIF_TERM> terms;
    terms.reserve(delivery.size());

    for (auto load : delivery)
    {
        terms.push_back(enif_make_int64(env, static_cast<int64_t>(load)));
    }

    return fine::Term(
        enif_make_list_from_array(env, terms.data(), terms.size()));
}

FINE_NIF(solution_route_delivery, 0);

/**
 * Get pickup load of a specific route in the solution.
 */
fine::Term
solution_route_pickup([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SolutionResource> solution_resource,
                      int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return fine::Term(enif_make_list(env, 0));
    }

    auto const &pickup = routes[static_cast<size_t>(route_idx)].pickup();
    std::vector<ERL_NIF_TERM> terms;
    terms.reserve(pickup.size());

    for (auto load : pickup)
    {
        terms.push_back(enif_make_int64(env, static_cast<int64_t>(load)));
    }

    return fine::Term(
        enif_make_list_from_array(env, terms.data(), terms.size()));
}

FINE_NIF(solution_route_pickup, 0);

/**
 * Check if a specific route in the solution is feasible.
 */
bool solution_route_is_feasible(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return false;
    }

    return routes[static_cast<size_t>(route_idx)].isFeasible();
}

FINE_NIF(solution_route_is_feasible, 0);

/**
 * Get excess load of a specific route in the solution.
 */
fine::Term solution_route_excess_load(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return fine::Term(enif_make_list(env, 0));
    }

    auto const &excess = routes[static_cast<size_t>(route_idx)].excessLoad();
    std::vector<ERL_NIF_TERM> terms;
    terms.reserve(excess.size());

    for (auto load : excess)
    {
        terms.push_back(enif_make_int64(env, static_cast<int64_t>(load)));
    }

    return fine::Term(
        enif_make_list_from_array(env, terms.data(), terms.size()));
}

FINE_NIF(solution_route_excess_load, 0);

/**
 * Get time warp of a specific route in the solution.
 */
int64_t
solution_route_time_warp([[maybe_unused]] ErlNifEnv *env,
                         fine::ResourcePtr<SolutionResource> solution_resource,
                         int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].timeWarp());
}

FINE_NIF(solution_route_time_warp, 0);

/**
 * Get excess distance of a specific route in the solution.
 */
int64_t solution_route_excess_distance(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].excessDistance());
}

FINE_NIF(solution_route_excess_distance, 0);

/**
 * Get overtime of a specific route in the solution.
 */
int64_t
solution_route_overtime([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SolutionResource> solution_resource,
                        int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].overtime());
}

FINE_NIF(solution_route_overtime, 0);

/**
 * Get drive excess (travel past max_drive) of a specific route in the
 * solution.
 */
int64_t solution_route_drive_excess(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].driveExcess());
}

FINE_NIF(solution_route_drive_excess, 0);

/**
 * Get drive clock excess (travel past max_drive_between_breaks) of a specific
 * route in the solution.
 */
int64_t solution_route_clock_excess(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].clockExcess());
}

FINE_NIF(solution_route_clock_excess, 0);

/**
 * Get working-time clock excess (work past max_work_between_breaks) of a
 * specific route in the solution.
 */
int64_t solution_route_work_clock_excess(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].workClockExcess());
}

FINE_NIF(solution_route_work_clock_excess, 0);

/**
 * Get duty excess (duty past max_duty_period plus driving past
 * max_duty_drive, over the duty periods between rests) of a specific route in
 * the solution.
 */
int64_t solution_route_duty_excess(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].dutyExcess());
}

FINE_NIF(solution_route_duty_excess, 0);

// Test-only drive clock NIFs. A token is {:leg, drive}, a drive to the next
// real node; {:stop, service}, service at the real node reached last (or the
// start node); or :break, a break on the leg after it. Routes start and end
// at a real node. Both clocks fold together under a drive and a work limit:
// the drive clock ignores service, the work clock counts it.
namespace
{
using ClockToken = std::variant<std::tuple<fine::Atom, int64_t>, fine::Atom>;

std::optional<Duration> legDrive(ClockToken const &token)
{
    if (auto const *leg = std::get_if<std::tuple<fine::Atom, int64_t>>(&token))
        if (std::get<0>(*leg) == "leg")
            return Duration(std::get<1>(*leg));

    return std::nullopt;
}

// Service of a stop token, counted only by the work clock; nullopt otherwise.
std::optional<Duration> stopService(ClockToken const &token)
{
    if (auto const *stop = std::get_if<std::tuple<fine::Atom, int64_t>>(&token))
        if (std::get<0>(*stop) == "stop")
            return Duration(std::get<1>(*stop));

    return std::nullopt;
}

// Adds a real node's own work to clocks ending at that node. Breaks already
// counted in trailRun sit on the next leg, so the work still precedes them.
void addWork(BreakClocks &clocks, Duration work)
{
    clocks.work.tail += work;
    if (clocks.work.resets == 0)
        clocks.work.head += work;
}

// Folds tokens [begin, end) onto `clocks`, which end at a real node.
BreakClocks foldTokens(std::vector<ClockToken> const &tokens,
                       size_t begin,
                       size_t end,
                       BreakLimits limits,
                       BreakClocks clocks = {})
{
    for (size_t idx = begin; idx != end; ++idx)
        if (auto const drive = legDrive(tokens[idx]))
            clocks = BreakClocks::merge(clocks, *drive, {}, limits);
        else if (auto const service = stopService(tokens[idx]))
            addWork(clocks, *service);
        else
            clocks.addTrailRun(1);

    return clocks;
}

using ClockAnswer = std::tuple<int64_t, int64_t>;  // {overrun, missing}

// {drive, work}
using ClocksAnswer = std::tuple<ClockAnswer, ClockAnswer>;

ClockAnswer answer(DriveClock const &clock, Duration limit)
{
    return {static_cast<int64_t>(clock.overrun(limit).get()),
            static_cast<int64_t>(clock.missing(limit))};
}

ClocksAnswer answer(BreakClocks const &clocks, BreakLimits limits)
{
    return {answer(clocks.drive, limits.drive),
            answer(clocks.work, limits.work)};
}

// Taken as a Term and decoded here, since fine cannot decode into a const
// reference and cppcheck flags a by-value vector.
std::vector<ClockToken> decodeTokens(ErlNifEnv *env, fine::Term term)
{
    return fine::decode<std::vector<ClockToken>>(env, term);
}
}  // namespace

ClocksAnswer drive_clock_fold_nif(ErlNifEnv *env,
                                  fine::Term tokensTerm,
                                  int64_t driveLimit,
                                  int64_t workLimit)
{
    auto const tokens = decodeTokens(env, tokensTerm);
    BreakLimits const limits = {driveLimit, workLimit};
    return answer(foldTokens(tokens, 0, tokens.size(), limits), limits);
}

FINE_NIF(drive_clock_fold_nif, 0);

// Folds tokens [0, split) and [split, end) separately, then merges the two
// over the leg joining them, as SegmentBefore and SegmentAfter are merged.
ClocksAnswer drive_clock_fold_split_nif(ErlNifEnv *env,
                                        fine::Term tokensTerm,
                                        int64_t split,
                                        int64_t driveLimit,
                                        int64_t workLimit)
{
    auto const tokens = decodeTokens(env, tokensTerm);
    BreakLimits const limits = {driveLimit, workLimit};
    auto const mid = std::min(static_cast<size_t>(std::max<int64_t>(split, 0)),
                              tokens.size());
    auto first = foldTokens(tokens, 0, mid, limits);

    // Segments split between real nodes, never inside one: stops before the
    // joining leg belong to the first part's last node. The second part's
    // leading breaks sit on the joining leg, which is its first leg token; its
    // fold starts at the real node that leg reaches.
    size_t leadRun = 0;
    for (auto joining = mid; joining != tokens.size(); ++joining)
        if (auto const edge = legDrive(tokens[joining]))
        {
            BreakClocks lead;
            lead.addLeadRun(leadRun);
            auto const second
                = foldTokens(tokens, joining + 1, tokens.size(), limits, lead);

            return answer(BreakClocks::merge(first, *edge, second, limits),
                          limits);
        }
        else if (auto const service = stopService(tokens[joining]))
            addWork(first, *service);
        else
            leadRun++;

    // No leg after the split, so no second real node: nothing to merge.
    return answer(first, limits);
}

FINE_NIF(drive_clock_fold_split_nif, 0);

// The spec's rule, walked the way a driver takes it: along a leg carrying
// breaks, drive until either clock reaches its limit (or the leg ends), take a
// break, which stops both clocks, and repeat for each break the leg carries;
// whatever is left of the leg starts the next stretches. Travel counts on
// both clocks, each stop's service on the work clock only; breaks before the
// first leg sit on it.
ClocksAnswer drive_clock_brute_nif(ErlNifEnv *env,
                                   fine::Term tokensTerm,
                                   int64_t driveLimit,
                                   int64_t workLimit)
{
    struct Clock
    {
        int64_t limit = 0;
        int64_t stretch = 0;
        int64_t overrun = 0;
        int64_t missing = 0;

        // Ends the open stretch, counting its overrun and the breaks it
        // lacks: the smallest m with stretch <= (m + 1) * limit.
        void close()
        {
            overrun += std::max<int64_t>(stretch - limit, 0);
            for (int64_t m = 1; stretch > m * limit; ++m)
                missing++;
            stretch = 0;
        }

        [[nodiscard]] int64_t room() const
        {
            return std::max<int64_t>(limit - stretch, 0);
        }
    };

    auto const tokens = decodeTokens(env, tokensTerm);
    Clock drive = {.limit = driveLimit};
    Clock work = {.limit = workLimit};
    int64_t breaks = 0;

    for (auto const &token : tokens)
    {
        if (auto const service = stopService(token))
        {
            work.stretch += static_cast<int64_t>(service->get());
            continue;
        }

        auto const leg = legDrive(token);
        if (!leg)
        {
            breaks++;
            continue;
        }

        auto left = static_cast<int64_t>(leg->get());
        for (; breaks != 0; --breaks)
        {
            auto const driven = std::clamp<int64_t>(
                std::min(drive.room(), work.room()), 0, left);
            left -= driven;
            drive.stretch += driven;
            work.stretch += driven;
            drive.close();
            work.close();
        }

        drive.stretch += left;
        work.stretch += left;
    }

    drive.close();
    work.close();
    return {{drive.overrun, drive.missing}, {work.overrun, work.missing}};
}

FINE_NIF(drive_clock_brute_nif, 0);

// Test-only duty segment NIF. A token is {:visit, ds} or {:pause, ds}, with ds
// {duration, time_warp, start_early, start_late, release_time}, or :rest.
// travel[k] is the edge from the k-th visit to the next. The tokens merge as
// the binary tree `splits` describes: at depth d, a range of n > 1 tokens
// splits after splits[d] % (n - 1) + 1 of them. Each merge travels from the
// left part's last visit to the right part's first, or not at all when either
// part has none, as Proposal does for segments without a location.
namespace
{
using DurationFields = std::tuple<int64_t, int64_t, int64_t, int64_t, int64_t>;
using DutyToken
    = std::variant<std::tuple<fine::Atom, DurationFields>, fine::Atom>;
using DutyLimitFields = std::tuple<int64_t,
                                   int64_t,
                                   int64_t,
                                   int64_t,
                                   int64_t,
                                   int64_t,
                                   int64_t,
                                   int64_t,
                                   int64_t>;

struct DutyLeaf
{
    DutySegment segment;
    bool located = false;
};

DutyLeaf dutyLeaf(DutyToken const &token)
{
    auto const *node
        = std::get_if<std::tuple<fine::Atom, DurationFields>>(&token);
    if (node == nullptr)
        return {DutySegment::rest(), false};

    auto const [duration, timeWarp, early, late, release] = std::get<1>(*node);
    DurationSegment const segment = {duration, timeWarp, early, late, release};
    if (std::get<0>(*node) == "visit")
        return {DutySegment::visit(segment), true};

    return {DutySegment::pause(segment), false};
}

struct DutyFold
{
    DutySegment segment;
    std::optional<size_t> firstVisit;
    std::optional<size_t> lastVisit;
};

struct DutyTree
{
    DutyTree(std::vector<DutyLeaf> const &leaves,
             std::vector<size_t> const &visitIndex,
             std::vector<int64_t> const &travel,
             std::vector<int64_t> const &splits,
             DutyLimits const &limits)
        : leaves(leaves),
          visitIndex(visitIndex),
          travel(travel),
          splits(splits),
          limits(limits)
    {
    }

    std::vector<DutyLeaf> const &leaves;
    std::vector<size_t> const &visitIndex;
    std::vector<int64_t> const &travel;
    std::vector<int64_t> const &splits;
    DutyLimits limits;

    [[nodiscard]] DutyFold fold(size_t begin, size_t end, size_t depth) const
    {
        if (end - begin == 1)
        {
            std::optional<size_t> visit;
            if (leaves[begin].located)
                visit = visitIndex[begin];

            return {leaves[begin].segment, visit, visit};
        }

        auto const split
            = depth < splits.size() ? static_cast<size_t>(splits[depth]) : 0;
        auto const mid = begin + split % (end - begin - 1) + 1;
        auto const left = fold(begin, mid, depth + 1);
        auto const right = fold(mid, end, depth + 1);
        Duration const edge = left.lastVisit && right.firstVisit
                                  ? Duration(travel[*left.lastVisit])
                                  : Duration(0);

        return {DutySegment::merge(edge, left.segment, right.segment, limits),
                left.firstVisit ? left.firstVisit : right.firstVisit,
                right.lastVisit ? right.lastVisit : left.lastVisit};
    }
};
}  // namespace

std::tuple<int64_t, int64_t> duty_segment_cost_nif(ErlNifEnv *env,
                                                   fine::Term tokensTerm,
                                                   fine::Term travelTerm,
                                                   fine::Term splitsTerm,
                                                   DutyLimitFields limitFields)
{
    auto const tokens = fine::decode<std::vector<DutyToken>>(env, tokensTerm);
    auto const travel = fine::decode<std::vector<int64_t>>(env, travelTerm);
    auto const splits = fine::decode<std::vector<int64_t>>(env, splitsTerm);
    auto const [duty,
                drive,
                dutyCarryIn,
                driveCarryIn,
                dutyAfterEnd,
                reducedDuty,
                maxReducedRests,
                extendedDrive,
                maxExtendedDrives]
        = limitFields;
    if (reducedDuty < duty || maxReducedRests < 0
        || static_cast<size_t>(maxReducedRests) > DutyLimits::MAX_REDUCED_RESTS)
        throw std::invalid_argument("duty_segment_cost_nif: bad reduced rests");

    if (extendedDrive < drive || maxExtendedDrives < 0
        || static_cast<size_t>(maxExtendedDrives)
               > DutyLimits::MAX_EXTENDED_DRIVES)
        throw std::invalid_argument(
            "duty_segment_cost_nif: bad extended drives");

    DutyLimits const limits = {duty,
                               drive,
                               dutyCarryIn,
                               driveCarryIn,
                               dutyAfterEnd,
                               reducedDuty,
                               static_cast<size_t>(maxReducedRests),
                               extendedDrive,
                               static_cast<size_t>(maxExtendedDrives)};

    if (tokens.empty())
        throw std::invalid_argument("duty_segment_cost_nif: no tokens");

    std::vector<DutyLeaf> leaves;
    std::vector<size_t> visitIndex;
    size_t visits = 0;
    for (auto const &token : tokens)
    {
        leaves.push_back(dutyLeaf(token));
        visitIndex.push_back(visits);
        if (leaves.back().located)
            visits++;
    }

    if (travel.size() + 1 < visits)
        throw std::invalid_argument("duty_segment_cost_nif: travel too short");

    DutyTree const tree = {leaves, visitIndex, travel, splits, limits};
    auto const cost = tree.fold(0, tokens.size(), 0).segment.cost(limits);
    return {static_cast<int64_t>(cost.excess.get()),
            static_cast<int64_t>(cost.missing)};
}

FINE_NIF(duty_segment_cost_nif, 0);

/**
 * Check if a specific route has excess load.
 */
bool solution_route_has_excess_load(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return false;
    }

    return routes[static_cast<size_t>(route_idx)].hasExcessLoad();
}

FINE_NIF(solution_route_has_excess_load, 0);

/**
 * Check if a specific route has time warp.
 */
bool solution_route_has_time_warp(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return false;
    }

    return routes[static_cast<size_t>(route_idx)].hasTimeWarp();
}

FINE_NIF(solution_route_has_time_warp, 0);

/**
 * Check if a specific route has excess distance.
 */
bool solution_route_has_excess_distance(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return false;
    }

    return routes[static_cast<size_t>(route_idx)].hasExcessDistance();
}

FINE_NIF(solution_route_has_excess_distance, 0);

/**
 * Get vehicle type of a specific route.
 */
int64_t solution_route_vehicle_type(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return -1;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].vehicleType());
}

FINE_NIF(solution_route_vehicle_type, 0);

/**
 * Get start depot of a specific route.
 */
int64_t solution_route_start_depot(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return -1;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].startDepot());
}

FINE_NIF(solution_route_start_depot, 0);

/**
 * Get end depot of a specific route.
 */
int64_t
solution_route_end_depot([[maybe_unused]] ErlNifEnv *env,
                         fine::ResourcePtr<SolutionResource> solution_resource,
                         int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return -1;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].endDepot());
}

FINE_NIF(solution_route_end_depot, 0);

/**
 * Get number of trips in a specific route.
 */
int64_t
solution_route_num_trips([[maybe_unused]] ErlNifEnv *env,
                         fine::ResourcePtr<SolutionResource> solution_resource,
                         int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].numTrips());
}

FINE_NIF(solution_route_num_trips, 0);

/**
 * Get start time of a specific route.
 */
int64_t
solution_route_start_time([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SolutionResource> solution_resource,
                          int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].startTime());
}

FINE_NIF(solution_route_start_time, 0);

/**
 * Get end time of a specific route.
 */
int64_t
solution_route_end_time([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SolutionResource> solution_resource,
                        int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].endTime());
}

FINE_NIF(solution_route_end_time, 0);

/**
 * Get slack of a specific route.
 */
int64_t
solution_route_slack([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<SolutionResource> solution_resource,
                     int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(routes[static_cast<size_t>(route_idx)].slack());
}

FINE_NIF(solution_route_slack, 0);

/**
 * Get service duration of a specific route.
 */
int64_t solution_route_service_duration(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].serviceDuration());
}

FINE_NIF(solution_route_service_duration, 0);

/**
 * Get travel duration of a specific route.
 */
int64_t solution_route_travel_duration(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].travelDuration());
}

FINE_NIF(solution_route_travel_duration, 0);

/**
 * Get wait duration of a specific route.
 */
int64_t solution_route_wait_duration(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].waitDuration());
}

FINE_NIF(solution_route_wait_duration, 0);

/**
 * Get distance cost of a specific route.
 */
int64_t solution_route_distance_cost(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].distanceCost());
}

FINE_NIF(solution_route_distance_cost, 0);

/**
 * Get duration cost of a specific route.
 */
int64_t solution_route_duration_cost(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].durationCost());
}

FINE_NIF(solution_route_duration_cost, 0);

/**
 * Get reload cost of a specific route.
 */
int64_t solution_route_reload_cost(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].reloadCost());
}

FINE_NIF(solution_route_reload_cost, 0);

/**
 * Get prizes collected on a specific route.
 */
int64_t
solution_route_prizes([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SolutionResource> solution_resource,
                      int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return 0;
    }

    return static_cast<int64_t>(
        routes[static_cast<size_t>(route_idx)].prizes());
}

FINE_NIF(solution_route_prizes, 0);

/**
 * Get visits of a specific route (client indices).
 */
fine::Term
solution_route_visits([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SolutionResource> solution_resource,
                      int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return fine::Term(enif_make_list(env, 0));
    }

    auto const &data = *solution_resource->problemData;
    auto const &visits = routes[static_cast<size_t>(route_idx)].visits();
    std::vector<ERL_NIF_TERM> terms;
    terms.reserve(visits.size());

    for (auto client : visits)
    {
        if (!data.isBreak(client))  // the solver's own, never shown
            terms.push_back(enif_make_int64(env, static_cast<int64_t>(client)));
    }

    return fine::Term(
        enif_make_list_from_array(env, terms.data(), terms.size()));
}

FINE_NIF(solution_route_visits, 0);

/**
 * Get the schedule of a route (list of ScheduledVisit).
 * Returns a list of tuples: {location, trip, start_service, end_service,
 * wait_duration, time_warp}
 */
fine::Term
solution_route_schedule([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SolutionResource> solution_resource,
                        int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return fine::Term(enif_make_list(env, 0));
    }

    auto const &data = *solution_resource->problemData;
    auto const &schedule = routes[static_cast<size_t>(route_idx)].schedule();
    std::vector<ERL_NIF_TERM> terms;
    terms.reserve(schedule.size());

    for (auto const &visit : schedule)
    {
        if (data.isBreak(visit.location))  // the solver's own, never shown
            continue;

        // Create a tuple: {location, trip, start_service, end_service,
        // wait_duration, time_warp}
        ERL_NIF_TERM tuple = enif_make_tuple6(
            env,
            enif_make_int64(env, static_cast<int64_t>(visit.location)),
            enif_make_int64(env, static_cast<int64_t>(visit.trip)),
            enif_make_int64(env, static_cast<int64_t>(visit.startService)),
            enif_make_int64(env, static_cast<int64_t>(visit.endService)),
            enif_make_int64(env, static_cast<int64_t>(visit.waitDuration)),
            enif_make_int64(env, static_cast<int64_t>(visit.timeWarp)));
        terms.push_back(tuple);
    }

    return fine::Term(
        enif_make_list_from_array(env, terms.data(), terms.size()));
}

FINE_NIF(solution_route_schedule, 0);

/**
 * Get the breaks on a route, which its schedule leaves out.
 * Returns a list of tuples:
 * {visits_before, trip, start_service, end_service, is_rest}, where
 * visits_before counts the route's visits before the break.
 */
fine::Term
solution_route_breaks([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SolutionResource> solution_resource,
                      int64_t route_idx)
{
    auto &solution = solution_resource->solution;
    auto const &routes = solution.routes();

    if (route_idx < 0 || static_cast<size_t>(route_idx) >= routes.size())
    {
        return fine::Term(enif_make_list(env, 0));
    }

    auto const &data = *solution_resource->problemData;
    auto const &schedule = routes[static_cast<size_t>(route_idx)].schedule();
    std::vector<ERL_NIF_TERM> terms;
    size_t visitsBefore = 0;

    for (auto const &visit : schedule)
    {
        if (visit.location < data.numDepots())  // start, reload or end depot
            continue;

        if (!data.isBreak(visit.location))
        {
            visitsBefore++;
            continue;
        }

        ERL_NIF_TERM tuple = enif_make_tuple5(
            env,
            enif_make_int64(env, static_cast<int64_t>(visitsBefore)),
            enif_make_int64(env, static_cast<int64_t>(visit.trip)),
            enif_make_int64(env, static_cast<int64_t>(visit.startService)),
            enif_make_int64(env, static_cast<int64_t>(visit.endService)),
            enif_make_atom(env,
                           data.isRest(visit.location) ? "true" : "false"));
        terms.push_back(tuple);
    }

    return fine::Term(
        enif_make_list_from_array(env, terms.data(), terms.size()));
}

FINE_NIF(solution_route_breaks, 0);

/**
 * Get the total fixed vehicle cost of the solution.
 */
int64_t solution_fixed_vehicle_cost(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource)
{
    auto &solution = solution_resource->solution;
    return static_cast<int64_t>(solution.fixedVehicleCost());
}

FINE_NIF(solution_fixed_vehicle_cost, 0);

/**
 * Get the total location penalty cost of the solution.
 */
int64_t
solution_penalty_cost([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SolutionResource> solution_resource)
{
    auto &solution = solution_resource->solution;
    return static_cast<int64_t>(solution.penaltyCost());
}

FINE_NIF(solution_penalty_cost, 0);

/**
 * Get the vehicle-lock share of the solution's penalty cost.
 */
int64_t
solution_lock_cost([[maybe_unused]] ErlNifEnv *env,
                   fine::ResourcePtr<SolutionResource> solution_resource)
{
    return static_cast<int64_t>(solution_resource->solution.lockCost());
}

FINE_NIF(solution_lock_cost, 0);

/**
 * Get the number of visits the visiting route's own profile forbids.
 */
int64_t solution_num_forbidden_visits(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource)
{
    auto &solution = solution_resource->solution;
    return static_cast<int64_t>(solution.numForbiddenVisits());
}

FINE_NIF(solution_num_forbidden_visits, 0);

/**
 * Get the number of shipments whose pickup is visited but not their delivery.
 */
int64_t solution_num_pickups_without_delivery(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource)
{
    auto const &neighbours = solution_resource->solution.neighbours();
    auto const &shipments = solution_resource->problemData->shipments();

    return std::count_if(shipments.begin(),
                         shipments.end(),
                         [&](auto const &shipment)
                         {
                             return neighbours[shipment.pickup].has_value()
                                    && !neighbours[shipment.delivery];
                         });
}

FINE_NIF(solution_num_pickups_without_delivery, 0);

// -----------------------------------------------------------------------------
// CostEvaluator
// -----------------------------------------------------------------------------

/**
 * Create a CostEvaluator from options (map).
 */
fine::Ok<fine::ResourcePtr<CostEvaluatorResource>>
create_cost_evaluator_nif([[maybe_unused]] ErlNifEnv *env, fine::Term opts_term)
{
    std::vector<double> load_penalties;
    double tw_penalty = 1.0;
    double dist_penalty = 1.0;

    ERL_NIF_TERM key, value;

    // Get load_penalties
    key = enif_make_atom(env, "load_penalties");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        unsigned len;
        if (enif_get_list_length(env, value, &len))
        {
            load_penalties.reserve(len);
            ERL_NIF_TERM head, tail = value;
            for (unsigned i = 0; i < len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                double v = 0.0;
                if (!get_number_as_double(env, head, &v))
                {
                    throw std::runtime_error(
                        "load_penalties must be a list of numbers");
                }
                load_penalties.push_back(v);
            }
        }
    }

    // Get tw_penalty
    key = enif_make_atom(env, "tw_penalty");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        if (!get_number_as_double(env, value, &tw_penalty))
        {
            throw std::runtime_error("tw_penalty must be a number");
        }
    }

    // Get dist_penalty
    key = enif_make_atom(env, "dist_penalty");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        if (!get_number_as_double(env, value, &dist_penalty))
        {
            throw std::runtime_error("dist_penalty must be a number");
        }
    }

    // Validate: penalties must be non-negative
    for (auto p : load_penalties)
    {
        if (p < 0)
        {
            throw std::runtime_error("Load penalties must be non-negative");
        }
    }
    if (tw_penalty < 0 || dist_penalty < 0)
    {
        throw std::runtime_error("Penalties must be non-negative");
    }

    return fine::Ok(fine::make_resource<CostEvaluatorResource>(
        std::move(load_penalties), tw_penalty, dist_penalty));
}

FINE_NIF(create_cost_evaluator_nif, 0);

/**
 * Compute penalised cost of solution.
 */
int64_t solution_penalised_cost(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return static_cast<int64_t>(evaluator_resource->evaluator.penalisedCost(
        solution_resource->solution));
}

FINE_NIF(solution_penalised_cost, 0);

/**
 * Compute cost of solution (max for infeasible).
 */
fine::Term
solution_cost([[maybe_unused]] ErlNifEnv *env,
              fine::ResourcePtr<SolutionResource> solution_resource,
              fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    auto cost = evaluator_resource->evaluator.cost(solution_resource->solution);
    if (cost == std::numeric_limits<Cost>::max())
    {
        return fine::Term(enif_make_atom(env, "infinity"));
    }
    return fine::Term(enif_make_int64(env, static_cast<int64_t>(cost)));
}

FINE_NIF(solution_cost, 0);

// -----------------------------------------------------------------------------
// Random Solution
// -----------------------------------------------------------------------------

/**
 * Create a random solution.
 */
fine::Ok<fine::ResourcePtr<SolutionResource>> create_random_solution_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    fine::Term opts_term)
{
    auto &problem_data = problem_resource->data;

    // Parse options
    int64_t seed = 42;

    ERL_NIF_TERM key, value;
    key = enif_make_atom(env, "seed");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        nif_get_int64(env, value, &seed);
    }

    // Create RNG
    RandomNumberGenerator rng(static_cast<uint32_t>(seed));

    // Create random solution
    Solution solution(*problem_data, rng);

    return fine::Ok(fine::make_resource<SolutionResource>(std::move(solution),
                                                          problem_data));
}

FINE_NIF(create_random_solution_nif, 0);

/**
 * Create a solution from explicit routes.
 * Routes is a list of lists of client IDs (size_t values).
 */
fine::Ok<fine::ResourcePtr<SolutionResource>> create_solution_from_routes_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    fine::Term routes_term)
{
    auto &problem_data = problem_resource->data;

    // Parse routes: list of lists of integers
    std::vector<std::vector<size_t>> routes;

    unsigned num_routes;
    if (!enif_get_list_length(env, routes_term, &num_routes))
    {
        throw std::runtime_error("Expected list for routes");
    }

    routes.reserve(num_routes);

    ERL_NIF_TERM route_head, route_tail = routes_term;
    for (unsigned i = 0; i < num_routes; i++)
    {
        if (!enif_get_list_cell(env, route_tail, &route_head, &route_tail))
        {
            throw std::runtime_error("Failed to get route from list");
        }

        // Each route is a list of client IDs
        std::vector<size_t> route;
        unsigned route_len;
        if (!enif_get_list_length(env, route_head, &route_len))
        {
            throw std::runtime_error("Expected list for route");
        }

        route.reserve(route_len);

        ERL_NIF_TERM client_head, client_tail = route_head;
        for (unsigned j = 0; j < route_len; j++)
        {
            if (!enif_get_list_cell(
                    env, client_tail, &client_head, &client_tail))
            {
                throw std::runtime_error("Failed to get client from route");
            }

            int64_t client_id;
            if (!nif_get_int64(env, client_head, &client_id))
            {
                throw std::runtime_error("Expected integer for client ID");
            }
            route.push_back(static_cast<size_t>(client_id));
        }

        routes.push_back(std::move(route));
    }

    // Create solution from routes
    Solution solution(*problem_data, routes);

    return fine::Ok(fine::make_resource<SolutionResource>(std::move(solution),
                                                          problem_data));
}

FINE_NIF(create_solution_from_routes_nif, 0);

// Decodes a warm-start list of client IDs, rejecting any ID that names a
// depot or a location the problem does not have.
static std::vector<size_t> decode_warm_start_clients(ErlNifEnv *env,
                                                     ProblemData const &data,
                                                     ERL_NIF_TERM clients_term)
{
    unsigned route_len;
    if (!enif_get_list_length(env, clients_term, &route_len))
    {
        throw std::runtime_error("Expected list for client_ids");
    }

    auto const num_depots = data.numDepots();
    auto const num_locations = data.numLocations();

    std::vector<size_t> visits;
    visits.reserve(route_len);

    ERL_NIF_TERM client_head, client_tail = clients_term;
    for (unsigned j = 0; j < route_len; j++)
    {
        if (!enif_get_list_cell(env, client_tail, &client_head, &client_tail))
        {
            throw std::runtime_error("Failed to get client from route");
        }

        int64_t client_id;
        if (!nif_get_int64(env, client_head, &client_id))
        {
            throw std::runtime_error("Expected integer for client ID");
        }
        if (client_id < static_cast<int64_t>(num_depots)
            || static_cast<size_t>(client_id) >= num_locations)
        {
            std::ostringstream msg;
            msg << "client_id " << client_id << " is out of range (expected ["
                << num_depots << ", " << num_locations << "))";
            throw std::invalid_argument(msg.str());
        }
        visits.push_back(static_cast<size_t>(client_id));
    }

    return visits;
}

// Reads a trip's reload depot: nil for the first trip, which leaves from the
// vehicle type's start depot, and a depot the vehicle type may reload at for
// every later one. The Trip constructor alone would also accept the vehicle's
// start or end depot here, which is not a reload the vehicle type allows.
static std::optional<size_t>
decode_reload_depot(ErlNifEnv *env,
                    ProblemData::VehicleType const &vehicle_type,
                    ERL_NIF_TERM trip_term,
                    size_t trip_idx)
{
    ERL_NIF_TERM value;
    if (!enif_get_map_value(
            env, trip_term, enif_make_atom(env, "reload_depot"), &value))
    {
        throw std::invalid_argument("Each trip needs a reload_depot key");
    }

    bool const is_nil = enif_is_identical(value, enif_make_atom(env, "nil"));

    if (trip_idx == 0)
    {
        if (!is_nil)
        {
            throw std::invalid_argument(
                "The first trip starts at the vehicle type's start depot, so "
                "its reload_depot must be nil");
        }

        return std::nullopt;
    }

    int64_t depot;
    if (is_nil || !nif_get_int64(env, value, &depot) || depot < 0)
    {
        throw std::invalid_argument(
            "Every trip after the first needs a non-negative reload_depot");
    }

    auto const &reloads = vehicle_type.reloadDepots;
    if (std::find(reloads.begin(), reloads.end(), static_cast<size_t>(depot))
        == reloads.end())
    {
        std::ostringstream msg;
        msg << "reload depot " << depot
            << " is not one of the vehicle type's reload_depots";
        throw std::invalid_argument(msg.str());
    }

    return static_cast<size_t>(depot);
}

// Builds a route from a warm start's `[%{reload_depot:, clients:}, ...]`
// trips. Each trip ends where the next one starts, and the last trip at the
// vehicle type's end depot, so the route the search receives carries the
// seed's reloads rather than one load it was never sized for.
static Route decode_warm_start_trips(ErlNifEnv *env,
                                     ProblemData const &data,
                                     ERL_NIF_TERM trips_term,
                                     size_t vehicle_type)
{
    auto const &vehData = data.vehicleType(vehicle_type);

    unsigned num_trips;
    if (!enif_get_list_length(env, trips_term, &num_trips))
    {
        throw std::runtime_error("Expected list for trips");
    }

    if (num_trips > vehData.maxTrips())
    {
        std::ostringstream msg;
        msg << num_trips << " trips exceed the vehicle type's "
            << vehData.maxTrips() << " (max_reloads + 1)";
        throw std::invalid_argument(msg.str());
    }

    std::vector<std::optional<size_t>> start_depots;
    std::vector<std::vector<size_t>> trip_visits;
    start_depots.reserve(num_trips);
    trip_visits.reserve(num_trips);

    ERL_NIF_TERM trip_head, trip_tail = trips_term;
    for (unsigned idx = 0; idx < num_trips; idx++)
    {
        if (!enif_get_list_cell(env, trip_tail, &trip_head, &trip_tail))
        {
            throw std::runtime_error("Failed to get trip from list");
        }

        ERL_NIF_TERM clients_term;
        if (!enif_is_map(env, trip_head)
            || !enif_get_map_value(
                env, trip_head, enif_make_atom(env, "clients"), &clients_term))
        {
            throw std::invalid_argument(
                "Each trip must be a %{reload_depot:, clients:} map");
        }

        start_depots.push_back(
            decode_reload_depot(env, vehData, trip_head, idx));
        trip_visits.push_back(
            decode_warm_start_clients(env, data, clients_term));
    }

    std::vector<Trip> trips;
    trips.reserve(num_trips);

    for (size_t idx = 0; idx + 1 < num_trips; ++idx)
        trips.emplace_back(data,
                           std::move(trip_visits[idx]),
                           vehicle_type,
                           start_depots[idx],
                           start_depots[idx + 1]);

    if (num_trips > 0)
        trips.emplace_back(data,
                           std::move(trip_visits.back()),
                           vehicle_type,
                           start_depots.back(),
                           std::nullopt);

    return Route(data, std::move(trips), vehicle_type);
}

/**
 * Create a solution from explicit routes with vehicle types.
 *
 * Routes is a list of {vehicle_type, visits} 2-tuples. Each route is
 * constructed with the given vehicle type, allowing warm-starting
 * heterogeneous-fleet problems where the default
 * `create_solution_from_routes_nif` (which assigns all routes to vehicle
 * type 0) is insufficient.
 *
 * `visits` is either a flat list of client IDs, which is one trip, or
 * `{:trips, [%{reload_depot: depot | nil, clients: [client_id, ...]}, ...]}`,
 * where the first trip's reload_depot is nil and every later trip names the
 * reload depot it leaves from.
 */
fine::Ok<fine::ResourcePtr<SolutionResource>>
create_solution_from_routes_with_types_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    fine::Term routes_term)
{
    auto &problem_data = problem_resource->data;

    unsigned num_routes;
    if (!enif_get_list_length(env, routes_term, &num_routes))
    {
        throw std::runtime_error("Expected list for routes");
    }

    std::vector<Route> routes;
    routes.reserve(num_routes);

    ERL_NIF_TERM route_head, route_tail = routes_term;
    for (unsigned i = 0; i < num_routes; i++)
    {
        if (!enif_get_list_cell(env, route_tail, &route_head, &route_tail))
        {
            throw std::runtime_error("Failed to get route from list");
        }

        int arity;
        const ERL_NIF_TERM *tuple_elems;
        if (!enif_get_tuple(env, route_head, &arity, &tuple_elems)
            || arity != 2)
        {
            throw std::runtime_error(
                "Each route must be a {vehicle_type, client_ids} 2-tuple");
        }

        int64_t vehicle_type_raw;
        if (!nif_get_int64(env, tuple_elems[0], &vehicle_type_raw)
            || vehicle_type_raw < 0)
        {
            throw std::runtime_error("Expected non-negative vehicle_type");
        }
        if (static_cast<size_t>(vehicle_type_raw)
            >= problem_data->numVehicleTypes())
        {
            std::ostringstream msg;
            msg << "vehicle_type " << vehicle_type_raw
                << " is out of range (have " << problem_data->numVehicleTypes()
                << " vehicle types)";
            throw std::invalid_argument(msg.str());
        }

        auto const vehicle_type = static_cast<size_t>(vehicle_type_raw);

        int trips_arity;
        const ERL_NIF_TERM *trips_elems;
        if (enif_get_tuple(env, tuple_elems[1], &trips_arity, &trips_elems)
            && trips_arity == 2
            && enif_is_identical(trips_elems[0], enif_make_atom(env, "trips")))
        {
            routes.push_back(decode_warm_start_trips(
                env, *problem_data, trips_elems[1], vehicle_type));
        }
        else
        {
            routes.emplace_back(
                *problem_data,
                decode_warm_start_clients(env, *problem_data, tuple_elems[1]),
                vehicle_type);
        }

        // Only a vehicle type with limits between breaks takes a break: on
        // any other it lengthens the route and resets nothing.
        if (!problem_data->vehicleType(vehicle_type).hasBreakRule())
            for (auto const &trip : routes.back().trips())
                for (auto const client : trip)
                    if (problem_data->isBreak(client))
                    {
                        std::ostringstream msg;
                        msg << "vehicle_type " << vehicle_type
                            << " has no limit between breaks, so it cannot "
                               "take a break";
                        throw std::invalid_argument(msg.str());
                    }
    }

    Solution solution(*problem_data, std::move(routes));

    return fine::Ok(fine::make_resource<SolutionResource>(std::move(solution),
                                                          problem_data));
}

FINE_NIF(create_solution_from_routes_with_types_nif, 0);

/**
 * Get the number of load dimensions from ProblemData.
 */
int64_t problem_data_num_load_dims(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return static_cast<int64_t>(problem_resource->data->numLoadDimensions());
}

FINE_NIF(problem_data_num_load_dims, 0);

/**
 * Get the number of clients from ProblemData.
 */
int64_t problem_data_num_clients(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return static_cast<int64_t>(problem_resource->data->numClients());
}

FINE_NIF(problem_data_num_clients, 0);

namespace
{
// The location indices of the break clients whose isRest equals rests.
std::vector<int64_t> pauseClients(ProblemData const &data, bool rests)
{
    std::vector<int64_t> clients;
    for (size_t client = data.numDepots(); client != data.numLocations();
         ++client)
        if (data.isBreak(client) && data.isRest(client) == rests)
            clients.push_back(static_cast<int64_t>(client));

    return clients;
}
}  // namespace

/**
 * The break clients' location indices, in order. Rest clients are left out:
 * they are not interchangeable with breaks.
 */
std::vector<int64_t> problem_data_break_clients(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return pauseClients(*problem_resource->data, false);
}

FINE_NIF(problem_data_break_clients, 0);

/**
 * The rest clients' location indices, in order.
 */
std::vector<int64_t> problem_data_rest_clients(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return pauseClients(*problem_resource->data, true);
}

FINE_NIF(problem_data_rest_clients, 0);

/**
 * Get the number of depots from ProblemData.
 */
int64_t
problem_data_num_depots([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return static_cast<int64_t>(problem_resource->data->numDepots());
}

FINE_NIF(problem_data_num_depots, 0);

/**
 * Get the total number of locations (depots + clients) from ProblemData.
 */
int64_t problem_data_num_locations(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return static_cast<int64_t>(problem_resource->data->numLocations());
}

FINE_NIF(problem_data_num_locations, 0);

/**
 * Get the number of vehicle types from ProblemData.
 */
int64_t problem_data_num_vehicle_types(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return static_cast<int64_t>(problem_resource->data->numVehicleTypes());
}

FINE_NIF(problem_data_num_vehicle_types, 0);

/**
 * Get the total number of vehicles from ProblemData.
 */
int64_t problem_data_num_vehicles(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return static_cast<int64_t>(problem_resource->data->numVehicles());
}

FINE_NIF(problem_data_num_vehicles, 0);

// Check if problem data has time windows
bool problem_data_has_time_windows_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return problem_resource->data->hasTimeWindows();
}

FINE_NIF(problem_data_has_time_windows_nif, 0);

// Get number of profiles (distance/duration matrices)
int64_t problem_data_num_profiles_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return static_cast<int64_t>(problem_resource->data->numProfiles());
}

FINE_NIF(problem_data_num_profiles_nif, 0);

// -----------------------------------------------------------------------------
// ProblemData - Data Extraction for Neighbourhood Computation
// -----------------------------------------------------------------------------

/**
 * Get all client data needed for neighbourhood computation.
 * Returns: [{tw_early, tw_late, service_duration, prize, is_break}, ...]
 */
std::vector<std::tuple<int64_t, int64_t, int64_t, int64_t, bool>>
problem_data_clients_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto const &clients = problem_resource->data->clients();
    std::vector<std::tuple<int64_t, int64_t, int64_t, int64_t, bool>> result;
    result.reserve(clients.size());

    for (auto const &client : clients)
    {
        result.emplace_back(static_cast<int64_t>(client.twEarly),
                            static_cast<int64_t>(client.twLate),
                            static_cast<int64_t>(client.serviceDuration),
                            static_cast<int64_t>(client.prize),
                            client.isBreak);
    }

    return result;
}

FINE_NIF(problem_data_clients_nif, 0);

/**
 * Get distance matrix for a specific profile.
 * Returns nested list [[int, ...], ...]
 */
std::vector<std::vector<int64_t>> problem_data_distance_matrix_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    int64_t profile)
{
    auto const &matrix
        = problem_resource->data->distanceMatrix(static_cast<size_t>(profile));
    size_t n = problem_resource->data->numLocations();

    std::vector<std::vector<int64_t>> result(n);
    for (size_t i = 0; i < n; ++i)
    {
        result[i].reserve(n);
        for (size_t j = 0; j < n; ++j)
        {
            result[i].push_back(static_cast<int64_t>(matrix(i, j)));
        }
    }

    return result;
}

FINE_NIF(problem_data_distance_matrix_nif, 0);

/**
 * Get duration matrix for a specific profile.
 * Returns nested list [[int, ...], ...]
 */
std::vector<std::vector<int64_t>> problem_data_duration_matrix_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    int64_t profile)
{
    auto const &matrix
        = problem_resource->data->durationMatrix(static_cast<size_t>(profile));
    size_t n = problem_resource->data->numLocations();

    std::vector<std::vector<int64_t>> result(n);
    for (size_t i = 0; i < n; ++i)
    {
        result[i].reserve(n);
        for (size_t j = 0; j < n; ++j)
        {
            result[i].push_back(static_cast<int64_t>(matrix(i, j)));
        }
    }

    return result;
}

FINE_NIF(problem_data_duration_matrix_nif, 0);

template <typename Item>
void push_distinct(std::vector<Item> &items, Item const &item)
{
    if (std::find(items.begin(), items.end(), item) == items.end())
        items.push_back(item);
}

/**
 * The distinct rows `row_of` gives over all profiles. Profiles built on one
 * matrix return the same row pointer unless one replaces that row, so a loop
 * over these rows costs as many passes as there are matrices, not profiles.
 */
template <typename RowOf> auto distinct_rows(size_t num_profiles, RowOf row_of)
{
    std::vector<decltype(row_of(0))> rows;
    for (size_t profile = 0; profile != num_profiles; ++profile)
        push_distinct(rows, row_of(profile));

    return rows;
}

/**
 * Mean over all location pairs, the diagonal included, of the cheapest edge
 * cost any vehicle type's cost profile gives it, its shortest distance and its
 * shortest duration over all routing profiles, for PenaltyManager.init_from/2.
 * Returns: {mean_edge_cost, mean_distance, mean_duration}
 *
 * Sums are exact 128-bit integers, divided as doubles, as Elixir's integer
 * arithmetic and / give them: the same penalties as computing it in Elixir,
 * where pulling every matrix out as lists took most of a large solve's setup.
 */
std::tuple<double, double, double> problem_data_mean_edge_measures(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto const &data = *problem_resource->data;
    auto const numLocations = data.numLocations();
    auto const numProfiles = data.numProfiles();

    std::vector<std::tuple<int64_t, int64_t, size_t>> costProfiles;
    for (auto const &vt : data.vehicleTypes())
        costProfiles.emplace_back(static_cast<int64_t>(vt.unitDistanceCost),
                                  static_cast<int64_t>(vt.unitDurationCost),
                                  vt.profile);

    std::sort(costProfiles.begin(), costProfiles.end());
    costProfiles.erase(std::unique(costProfiles.begin(), costProfiles.end()),
                       costProfiles.end());

    __int128 costSum = 0;
    __int128 distanceSum = 0;
    __int128 durationSum = 0;

    for (size_t from = 0; from != numLocations; ++from)
    {
        std::vector<
            std::tuple<int64_t, int64_t, Distance const *, Duration const *>>
            costRows;
        for (auto const &[unitDistance, unitDuration, profile] : costProfiles)
            push_distinct(costRows,
                          {unitDistance,
                           unitDuration,
                           data.distanceMatrix(profile).row(from),
                           data.durationMatrix(profile).row(from)});

        auto const distanceRows
            = distinct_rows(numProfiles,
                            [&](size_t profile)
                            { return data.distanceMatrix(profile).row(from); });
        auto const durationRows
            = distinct_rows(numProfiles,
                            [&](size_t profile)
                            { return data.durationMatrix(profile).row(from); });

        for (size_t to = 0; to != numLocations; ++to)
        {
            auto const edgeCost = [to](auto const &costRow)
            {
                auto const [unitDistance, unitDuration, distances, durations]
                    = costRow;

                return static_cast<__int128>(unitDistance)
                           * static_cast<int64_t>(distances[to])
                       + static_cast<__int128>(unitDuration)
                             * static_cast<int64_t>(durations[to]);
            };

            auto cheapest = edgeCost(costRows.front());
            for (auto const &costRow : costRows)
                cheapest = std::min(cheapest, edgeCost(costRow));

            auto shortestDistance = static_cast<int64_t>(distanceRows[0][to]);
            for (auto const *distances : distanceRows)
                shortestDistance = std::min(
                    shortestDistance, static_cast<int64_t>(distances[to]));

            auto shortestDuration = static_cast<int64_t>(durationRows[0][to]);
            for (auto const *durations : durationRows)
                shortestDuration = std::min(
                    shortestDuration, static_cast<int64_t>(durations[to]));

            costSum += cheapest;
            distanceSum += shortestDistance;
            durationSum += shortestDuration;
        }
    }

    auto const numPairs = static_cast<double>(numLocations * numLocations);

    return {static_cast<double>(costSum) / numPairs,
            static_cast<double>(distanceSum) / numPairs,
            static_cast<double>(durationSum) / numPairs};
}

FINE_NIF(problem_data_mean_edge_measures, 0);

/**
 * Get vehicle type cost info for neighbourhood computation.
 * Returns: [{unit_distance_cost, unit_duration_cost, profile}, ...]
 */
std::vector<std::tuple<int64_t, int64_t, int64_t>>
problem_data_vehicle_types_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto const &vehicleTypes = problem_resource->data->vehicleTypes();
    std::vector<std::tuple<int64_t, int64_t, int64_t>> result;
    result.reserve(vehicleTypes.size());

    for (auto const &vt : vehicleTypes)
    {
        result.emplace_back(static_cast<int64_t>(vt.unitDistanceCost),
                            static_cast<int64_t>(vt.unitDurationCost),
                            static_cast<int64_t>(vt.profile));
    }

    return result;
}

FINE_NIF(problem_data_vehicle_types_nif, 0);

/**
 * Get client groups for neighbourhood computation.
 * Returns: [{[client_indices], mutually_exclusive}, ...]
 */
std::vector<std::tuple<std::vector<int64_t>, bool>>
problem_data_groups_nif([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto const &groups = problem_resource->data->groups();
    std::vector<std::tuple<std::vector<int64_t>, bool>> result;
    result.reserve(groups.size());

    for (auto const &group : groups)
    {
        std::vector<int64_t> clients(group.clients().begin(),
                                     group.clients().end());
        result.emplace_back(std::move(clients), group.mutuallyExclusive);
    }

    return result;
}

FINE_NIF(problem_data_groups_nif, 0);

// -----------------------------------------------------------------------------
// LocalSearch
// -----------------------------------------------------------------------------

namespace
{
using NeighbourCandidate = std::pair<double, size_t>;

constexpr size_t PROXIMITY_BLOCK = 256;

/**
 * What the clients' proximities read: per client location, the distinct
 * (unit costs, distance row, duration row) its vehicle types price edges with
 * and the distinct duration rows over all profiles; and per location, time
 * window and service duration. Depot entries stay empty.
 */
struct ProximityInputs
{
    std::vector<
        std::vector<std::tuple<Cost, Cost, Distance const *, Duration const *>>>
        costRows;
    std::vector<std::vector<Duration const *>> durationRows;
    std::vector<double> early;
    std::vector<double> late;
    std::vector<double> service;
};

ProximityInputs proximity_inputs(ProblemData const &data)
{
    std::set<std::tuple<Cost, Cost, size_t>> edgeCostTypes;
    for (auto const &vt : data.vehicleTypes())
        edgeCostTypes.insert(
            {vt.unitDistanceCost, vt.unitDurationCost, vt.profile});

    auto const numLocs = data.numLocations();
    ProximityInputs inputs;
    inputs.costRows.resize(numLocs);
    inputs.durationRows.resize(numLocs);
    inputs.early.resize(numLocs);
    inputs.late.resize(numLocs);
    inputs.service.resize(numLocs);

    for (size_t loc = data.numDepots(); loc != numLocs; ++loc)
    {
        for (auto const &[unitDist, unitDur, profile] : edgeCostTypes)
            push_distinct(inputs.costRows[loc],
                          {unitDist,
                           unitDur,
                           data.distanceMatrix(profile).row(loc),
                           data.durationMatrix(profile).row(loc)});

        inputs.durationRows[loc]
            = distinct_rows(data.numProfiles(),
                            [&](size_t profile)
                            { return data.durationMatrix(profile).row(loc); });

        ProblemData::Client const &client = data.location(loc);
        inputs.early[loc] = static_cast<double>(client.twEarly.get());
        inputs.late[loc] = static_cast<double>(client.twLate.get());
        inputs.service[loc] = static_cast<double>(client.serviceDuration.get());
    }

    return inputs;
}

/**
 * Fills `tile` (rows by PROXIMITY_BLOCK columns) with the directed proximity
 * from each location in [rowBegin, rowEnd) to each in [colBegin, colEnd),
 * following Vidal et al. (2013): the cheapest edge cost over all vehicle
 * types, plus the weighted minimum wait and time warp over the shortest
 * duration of any profile. Each row is filled one matrix row at a time, so the
 * inner loops read contiguous memory.
 *
 * Unlike PyVRP, prizes are left out: a prize is a property of the destination
 * alone, so within one prize class it shifts every candidate equally, while
 * across classes a gap far above any edge cost (Zelo's zone-restricted clients
 * carry 3.3x the prize of the rest, a gap of ~8e9 against ~1e8 edges) pushes
 * every high-prize client into every neighbour list, wherever it is.
 */
void fill_proximity_tile(ProximityInputs const &inputs,
                         size_t rowBegin,
                         size_t rowEnd,
                         size_t colBegin,
                         size_t colEnd,
                         double weightWaitTime,
                         double weightTimeWarp,
                         std::vector<double> &tile)
{
    std::array<double, PROXIMITY_BLOCK> minDur{};
    auto const width = colEnd - colBegin;

    for (size_t from = rowBegin; from != rowEnd; ++from)
    {
        auto *proximity = tile.data() + (from - rowBegin) * PROXIMITY_BLOCK;
        std::fill(proximity, proximity + width, 0.0);

        auto const &costRows = inputs.costRows[from];
        for (size_t idx = 0; idx != costRows.size(); ++idx)
        {
            auto const &[unitDist, unitDur, distRow, durRow] = costRows[idx];
            auto const distCost = static_cast<double>(unitDist.get());
            auto const durCost = static_cast<double>(unitDur.get());
            auto const cost = [&](size_t col)
            {
                auto const to = colBegin + col;
                return distCost * static_cast<double>(distRow[to].get())
                       + durCost * static_cast<double>(durRow[to].get());
            };

            if (idx == 0)
                for (size_t col = 0; col != width; ++col)
                    proximity[col] = cost(col);
            else
                for (size_t col = 0; col != width; ++col)
                    proximity[col] = std::min(proximity[col], cost(col));
        }

        auto const &durationRows = inputs.durationRows[from];
        for (size_t col = 0; col != width; ++col)
            minDur[col]
                = static_cast<double>(durationRows[0][colBegin + col].get());
        for (auto const *durRow : durationRows)
            for (size_t col = 0; col != width; ++col)
                minDur[col] = std::min(
                    minDur[col],
                    static_cast<double>(durRow[colBegin + col].get()));

        auto const fromEarly = inputs.early[from];
        auto const fromLate = inputs.late[from];
        auto const fromService = inputs.service[from];
        for (size_t col = 0; col != width; ++col)
        {
            auto const to = colBegin + col;
            double const minWait
                = inputs.early[to] - minDur[col] - fromService - fromLate;
            if (minWait > 0)
                proximity[col] += weightWaitTime * minWait;

            double const minTimeWarp
                = fromEarly + fromService + minDur[col] - inputs.late[to];
            if (minTimeWarp > 0)
                proximity[col] += weightTimeWarp * minTimeWarp;
        }
    }
}

constexpr size_t NO_EXCLUSIVE_GROUP = std::numeric_limits<size_t>::max();

/**
 * Per location, the mutually exclusive group its client belongs to, or
 * NO_EXCLUSIVE_GROUP.
 */
std::vector<size_t> exclusive_groups(ProblemData const &data)
{
    std::vector<size_t> groups(data.numLocations(), NO_EXCLUSIVE_GROUP);
    for (size_t idx = 0; idx != data.numGroups(); ++idx)
        if (data.group(idx).mutuallyExclusive)
            for (auto const client : data.group(idx))
                groups[client] = idx;

    return groups;
}

/**
 * Offers a candidate to a max-heap that keeps the `capacity` smallest
 * (proximity, location) pairs offered so far. Equal proximities order by
 * location, so the heap ends with exactly the pairs a full sort puts first.
 */
void offer_neighbour(std::vector<NeighbourCandidate> &heap,
                     size_t capacity,
                     NeighbourCandidate const &candidate)
{
    if (heap.size() < capacity)
    {
        heap.push_back(candidate);
        std::push_heap(heap.begin(), heap.end());
    }
    else if (capacity != 0 && candidate < heap.front())
    {
        std::pop_heap(heap.begin(), heap.end());
        heap.back() = candidate;
        std::push_heap(heap.begin(), heap.end());
    }
}
}  // namespace

/**
 * Compute proximity-based neighbours matching PyVRP's compute_neighbours: each
 * client's `numNeighbours` nearest other clients by proximity, nearest first,
 * equal proximities by location. Depots and breaks neither have nor are
 * neighbours, and clients of one mutually exclusive group rank behind every
 * other client for each other, since only one of them is ever visited.
 *
 * Client locations are visited in square blocks: each pair of blocks fills one
 * tile of proximities per direction, then offers every pair in it to both
 * clients' bounded heaps. Memory grows with the number of clients times
 * `numNeighbours` instead of with its square, and both tiles' matrix rows stay
 * in cache while they are read.
 */
ex_vrp::search::SearchSpace::Neighbours
build_neighbours(ProblemData const &data,
                 size_t numNeighbours = 50,
                 double weightWaitTime = 0.2,
                 double weightTimeWarp = 1.0,
                 bool symmetricProximity = true)
{
    auto const numLocs = data.numLocations();
    auto const numDepots = data.numDepots();
    ex_vrp::search::SearchSpace::Neighbours neighbours(numLocs);

    auto const inputs = proximity_inputs(data);
    auto const exclusiveGroup = exclusive_groups(data);

    std::vector<bool> isCandidate(numLocs, false);
    size_t numCandidates = 0;
    for (size_t loc = numDepots; loc != numLocs; ++loc)
    {
        isCandidate[loc] = !data.isBreak(loc);
        numCandidates += isCandidate[loc];
    }

    auto const capacity = std::min(numNeighbours, numCandidates - 1);
    std::vector<std::vector<NeighbourCandidate>> heaps(numLocs);

    std::vector<double> forward(PROXIMITY_BLOCK * PROXIMITY_BLOCK);
    std::vector<double> backward(PROXIMITY_BLOCK * PROXIMITY_BLOCK);

    auto const offerPair
        = [&](size_t first, double outgoing, size_t second, double incoming)
    {
        if (!isCandidate[first] || !isCandidate[second])
            return;

        if (symmetricProximity)
            outgoing = incoming = std::min(outgoing, incoming);

        if (exclusiveGroup[first] != NO_EXCLUSIVE_GROUP
            && exclusiveGroup[first] == exclusiveGroup[second])
            outgoing = incoming = std::numeric_limits<double>::max();

        offer_neighbour(heaps[first], capacity, {outgoing, second});
        offer_neighbour(heaps[second], capacity, {incoming, first});
    };

    for (size_t rowBegin = numDepots; rowBegin < numLocs;
         rowBegin += PROXIMITY_BLOCK)
        for (size_t colBegin = rowBegin; colBegin < numLocs;
             colBegin += PROXIMITY_BLOCK)
        {
            auto const rowEnd = std::min(rowBegin + PROXIMITY_BLOCK, numLocs);
            auto const colEnd = std::min(colBegin + PROXIMITY_BLOCK, numLocs);
            auto const diagonal = rowBegin == colBegin;

            fill_proximity_tile(inputs,
                                rowBegin,
                                rowEnd,
                                colBegin,
                                colEnd,
                                weightWaitTime,
                                weightTimeWarp,
                                forward);

            auto const &reverse = diagonal ? forward : backward;
            if (!diagonal)
                fill_proximity_tile(inputs,
                                    colBegin,
                                    colEnd,
                                    rowBegin,
                                    rowEnd,
                                    weightWaitTime,
                                    weightTimeWarp,
                                    backward);

            for (size_t row = rowBegin; row != rowEnd; ++row)
                for (size_t col = std::max(row + 1, colBegin); col < colEnd;
                     ++col)
                    offerPair(row,
                              forward[(row - rowBegin) * PROXIMITY_BLOCK
                                      + (col - colBegin)],
                              col,
                              reverse[(col - colBegin) * PROXIMITY_BLOCK
                                      + (row - rowBegin)]);
        }

    for (size_t loc = numDepots; loc != numLocs; ++loc)
    {
        auto &heap = heaps[loc];
        std::sort_heap(heap.begin(), heap.end());
        for (auto const &[proximity, neighbour] : heap)
            neighbours[loc].push_back(neighbour);
    }

    return neighbours;
}

/**
 * The neighbourhood the solver builds, with its default parameters.
 */
std::vector<std::vector<int64_t>>
build_neighbours_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    std::vector<std::vector<int64_t>> result;
    for (auto const &list : build_neighbours(*problem_resource->data))
        result.emplace_back(list.begin(), list.end());

    return result;
}

FINE_NIF(build_neighbours_nif, 0);

/**
 * Perform local search on a solution.
 */
fine::Ok<fine::ResourcePtr<SolutionResource>>
local_search_nif([[maybe_unused]] ErlNifEnv *env,
                 fine::ResourcePtr<SolutionResource> solution_resource,
                 fine::ResourcePtr<ProblemDataResource> problem_resource,
                 fine::ResourcePtr<CostEvaluatorResource> evaluator_resource,
                 fine::Term opts_term)
{
    auto &problem_data = *problem_resource->data;
    auto &cost_evaluator = evaluator_resource->evaluator;

    // Parse options
    bool exhaustive = false;
    int64_t seed = 42;

    ERL_NIF_TERM key, value;
    key = enif_make_atom(env, "exhaustive");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        char buf[32];
        if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
        {
            exhaustive = (std::string(buf) == "true");
        }
    }
    key = enif_make_atom(env, "seed");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        nif_get_int64(env, value, &seed);
    }

    // Build neighbourhood
    auto neighbours = build_neighbours(problem_data);

    // Create perturbation manager with default params
    ex_vrp::search::PerturbationParams perturbParams(1, 25);
    ex_vrp::search::PerturbationManager perturbManager(perturbParams);

    // Create local search
    ex_vrp::search::LocalSearch ls(problem_data, neighbours, perturbManager);

    // Add node operators - matching PyVRP's default NODE_OPERATORS
    ex_vrp::search::Exchange<1, 0> relocate(problem_data);   // RELOCATE
    ex_vrp::search::Exchange<2, 0> relocate2(problem_data);  // 2-RELOCATE
    ex_vrp::search::Exchange<1, 1> swap11(problem_data);     // SWAP(1,1)
    ex_vrp::search::Exchange<2, 1> swap21(problem_data);     // SWAP(2,1)
    ex_vrp::search::Exchange<2, 2> swap22(problem_data);     // SWAP(2,2)
    ex_vrp::search::SwapTails swapTails(problem_data);       // SWAP-TAILS

    ls.addNodeOperator(relocate);
    ls.addNodeOperator(relocate2);
    ls.addNodeOperator(swap11);
    ls.addNodeOperator(swap21);
    ls.addNodeOperator(swap22);
    if (ex_vrp::search::supports<ex_vrp::search::SwapTails>(problem_data))
    {
        ls.addNodeOperator(swapTails);
    }

    // RelocateWithDepot only if supported (needs reload depots)
    std::unique_ptr<ex_vrp::search::RelocateWithDepot> relocateDepot;
    if (ex_vrp::search::supports<ex_vrp::search::RelocateWithDepot>(
            problem_data))
    {
        relocateDepot
            = std::make_unique<ex_vrp::search::RelocateWithDepot>(problem_data);
        ls.addNodeOperator(*relocateDepot);
    }

    std::unique_ptr<ex_vrp::search::RelocateShipment> relocateShipment;
    if (ex_vrp::search::supports<ex_vrp::search::RelocateShipment>(
            problem_data))
    {
        relocateShipment = std::make_unique<ex_vrp::search::RelocateShipment>(
            problem_data, ls.neighbours());
        ls.addNodeOperator(*relocateShipment);
    }

    // Note: PyVRP's default ROUTE_OPERATORS is empty

    // Create RNG and shuffle (like Python's __call__ does)
    RandomNumberGenerator rng(static_cast<uint32_t>(seed));
    ls.shuffle(rng);

    // Run local search (operator() = perturbation + search + intensify loop)
    Solution improved
        = ls(solution_resource->solution, cost_evaluator, exhaustive);

    return fine::Ok(fine::make_resource<SolutionResource>(
        std::move(improved), problem_resource->data));
}

FINE_NIF(local_search_nif, ERL_NIF_DIRTY_JOB_CPU_BOUND);

/**
 * Perform search-only local search (no perturbation).
 *
 * This matches PyVRP's ls.search() method which is used for the initial
 * solution. Unlike local_search_nif (which calls operator() with perturbation),
 * this calls the search() method directly after shuffling.
 *
 * PyVRP: init = ls.search(Solution(data, []), pm.max_cost_evaluator())
 */
fine::Ok<fine::ResourcePtr<SolutionResource>> local_search_search_only_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource,
    fine::Term opts_term)
{
    auto &problem_data = *problem_resource->data;
    auto &cost_evaluator = evaluator_resource->evaluator;

    // Parse options
    int64_t seed = 42;

    ERL_NIF_TERM key, value;
    key = enif_make_atom(env, "seed");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        nif_get_int64(env, value, &seed);
    }

    // Build neighbourhood
    auto neighbours = build_neighbours(problem_data);

    // Create perturbation manager (won't be used but required for LocalSearch
    // constructor)
    ex_vrp::search::PerturbationParams perturbParams(1, 25);
    ex_vrp::search::PerturbationManager perturbManager(perturbParams);

    // Create local search
    ex_vrp::search::LocalSearch ls(problem_data, neighbours, perturbManager);

    // Add node operators - matching PyVRP's default NODE_OPERATORS:
    // Exchange10, Exchange20, Exchange11, Exchange21, Exchange22, SwapTails,
    // RelocateWithDepot Note: PyVRP's default ROUTE_OPERATORS is empty, so we
    // don't add SwapRoutes here
    ex_vrp::search::Exchange<1, 0> relocate(problem_data);   // RELOCATE
    ex_vrp::search::Exchange<2, 0> relocate2(problem_data);  // 2-RELOCATE
    ex_vrp::search::Exchange<1, 1> swap11(problem_data);     // SWAP(1,1)
    ex_vrp::search::Exchange<2, 1> swap21(problem_data);     // SWAP(2,1)
    ex_vrp::search::Exchange<2, 2> swap22(problem_data);     // SWAP(2,2)
    ex_vrp::search::SwapTails swapTails(problem_data);       // SWAP-TAILS

    ls.addNodeOperator(relocate);
    ls.addNodeOperator(relocate2);
    ls.addNodeOperator(swap11);
    ls.addNodeOperator(swap21);
    ls.addNodeOperator(swap22);
    // SwapTails.supports() returns true if numVehicles > 1
    if (ex_vrp::search::supports<ex_vrp::search::SwapTails>(problem_data))
    {
        ls.addNodeOperator(swapTails);
    }

    // RelocateWithDepot only if supported (needs reload depots)
    std::unique_ptr<ex_vrp::search::RelocateWithDepot> relocateDepot;
    if (ex_vrp::search::supports<ex_vrp::search::RelocateWithDepot>(
            problem_data))
    {
        relocateDepot
            = std::make_unique<ex_vrp::search::RelocateWithDepot>(problem_data);
        ls.addNodeOperator(*relocateDepot);
    }

    std::unique_ptr<ex_vrp::search::RelocateShipment> relocateShipment;
    if (ex_vrp::search::supports<ex_vrp::search::RelocateShipment>(
            problem_data))
    {
        relocateShipment = std::make_unique<ex_vrp::search::RelocateShipment>(
            problem_data, ls.neighbours());
        ls.addNodeOperator(*relocateShipment);
    }

    // Note: PyVRP's default ROUTE_OPERATORS is empty - don't add
    // SwapRoutes

    // Create RNG and shuffle (like Python's ls.search() does)
    RandomNumberGenerator rng(static_cast<uint32_t>(seed));
    ls.shuffle(rng);

    // Run search-only (no perturbation) - this is what PyVRP uses for initial
    // solution
    Solution improved = ls.search(solution_resource->solution, cost_evaluator);

    return fine::Ok(fine::make_resource<SolutionResource>(
        std::move(improved), problem_resource->data));
}

FINE_NIF(local_search_search_only_nif, ERL_NIF_DIRTY_JOB_CPU_BOUND);

// -----------------------------------------------------------------------------
// Configurable Local Search - allows specifying which operators to use
// -----------------------------------------------------------------------------

/**
 * Perform local search with specific operators.
 *
 * Options:
 * - :node_operators - list of atom operator names: [:exchange10, :exchange11,
 * ...]
 * - :route_operators - list of atom operator names: [:swap_routes]
 * - :exhaustive - boolean (default false)
 */
fine::Ok<fine::ResourcePtr<SolutionResource>> local_search_with_operators_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource,
    fine::Term opts_term)
{
    auto &problem_data = *problem_resource->data;
    auto &cost_evaluator = evaluator_resource->evaluator;

    // Parse options
    bool exhaustive = false;
    int64_t seed = 42;
    std::vector<std::string> node_ops;
    std::vector<std::string> route_ops;

    ERL_NIF_TERM key, value;

    // Parse exhaustive option
    key = enif_make_atom(env, "exhaustive");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        char buf[32];
        if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
        {
            exhaustive = (std::string(buf) == "true");
        }
    }

    // Parse seed option
    key = enif_make_atom(env, "seed");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        nif_get_int64(env, value, &seed);
    }

    // Parse node_operators list
    key = enif_make_atom(env, "node_operators");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        unsigned len;
        if (enif_get_list_length(env, value, &len))
        {
            ERL_NIF_TERM head, tail = value;
            for (unsigned i = 0; i < len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                char buf[64];
                if (enif_get_atom(env, head, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    node_ops.push_back(std::string(buf));
                }
            }
        }
    }

    // Parse route_operators list
    key = enif_make_atom(env, "route_operators");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        unsigned len;
        if (enif_get_list_length(env, value, &len))
        {
            ERL_NIF_TERM head, tail = value;
            for (unsigned i = 0; i < len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                char buf[64];
                if (enif_get_atom(env, head, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    route_ops.push_back(std::string(buf));
                }
            }
        }
    }

    // Build neighbourhood
    auto neighbours = build_neighbours(problem_data);

    // Create perturbation manager with default params
    ex_vrp::search::PerturbationParams perturbParams(1, 25);
    ex_vrp::search::PerturbationManager perturbManager(perturbParams);

    // Create local search
    ex_vrp::search::LocalSearch ls(problem_data, neighbours, perturbManager);

    // Create operators (kept alive in vectors)
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<1, 0>>> exchange10_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<1, 1>>> exchange11_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<2, 0>>> exchange20_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<2, 1>>> exchange21_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<2, 2>>> exchange22_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 0>>> exchange30_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 1>>> exchange31_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 2>>> exchange32_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 3>>> exchange33_ops;
    std::vector<std::unique_ptr<ex_vrp::search::SwapTails>> swap_tails_ops;
    std::vector<std::unique_ptr<ex_vrp::search::RelocateWithDepot>>
        relocate_depot_ops;
    std::vector<std::unique_ptr<ex_vrp::search::RelocateShipment>>
        relocate_shipment_ops;
    std::vector<std::unique_ptr<ex_vrp::search::SwapRoutes>> swap_routes_ops;

    // Add specified node operators
    for (const auto &op_name : node_ops)
    {
        if (op_name == "exchange10" || op_name == "relocate")
        {
            exchange10_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<1, 0>>(problem_data));
            ls.addNodeOperator(*exchange10_ops.back());
        }
        else if (op_name == "exchange11" || op_name == "swap11")
        {
            exchange11_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<1, 1>>(problem_data));
            ls.addNodeOperator(*exchange11_ops.back());
        }
        else if (op_name == "exchange20" || op_name == "relocate2")
        {
            exchange20_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<2, 0>>(problem_data));
            ls.addNodeOperator(*exchange20_ops.back());
        }
        else if (op_name == "exchange21" || op_name == "swap21")
        {
            exchange21_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<2, 1>>(problem_data));
            ls.addNodeOperator(*exchange21_ops.back());
        }
        else if (op_name == "exchange22" || op_name == "swap22")
        {
            exchange22_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<2, 2>>(problem_data));
            ls.addNodeOperator(*exchange22_ops.back());
        }
        else if (op_name == "exchange30" || op_name == "relocate3")
        {
            exchange30_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 0>>(problem_data));
            ls.addNodeOperator(*exchange30_ops.back());
        }
        else if (op_name == "exchange31" || op_name == "swap31")
        {
            exchange31_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 1>>(problem_data));
            ls.addNodeOperator(*exchange31_ops.back());
        }
        else if (op_name == "exchange32" || op_name == "swap32")
        {
            exchange32_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 2>>(problem_data));
            ls.addNodeOperator(*exchange32_ops.back());
        }
        else if (op_name == "exchange33" || op_name == "swap33")
        {
            exchange33_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 3>>(problem_data));
            ls.addNodeOperator(*exchange33_ops.back());
        }
        else if (op_name == "swap_tails")
        {
            swap_tails_ops.push_back(
                std::make_unique<ex_vrp::search::SwapTails>(problem_data));
            ls.addNodeOperator(*swap_tails_ops.back());
        }
        else if (op_name == "relocate_with_depot")
        {
            relocate_depot_ops.push_back(
                std::make_unique<ex_vrp::search::RelocateWithDepot>(
                    problem_data));
            ls.addNodeOperator(*relocate_depot_ops.back());
        }
        else if (op_name == "relocate_shipment")
        {
            relocate_shipment_ops.push_back(
                std::make_unique<ex_vrp::search::RelocateShipment>(
                    problem_data, ls.neighbours()));
            ls.addNodeOperator(*relocate_shipment_ops.back());
        }
    }

    // Add specified route operators
    for (const auto &op_name : route_ops)
    {
        if (op_name == "swap_routes")
        {
            swap_routes_ops.push_back(
                std::make_unique<ex_vrp::search::SwapRoutes>(problem_data));
            ls.addRouteOperator(*swap_routes_ops.back());
        }
    }

    // Create RNG and shuffle (like PyVRP's LocalSearch.__call__ does)
    RandomNumberGenerator rng(static_cast<uint32_t>(seed));
    ls.shuffle(rng);

    // Run local search
    Solution improved
        = ls(solution_resource->solution, cost_evaluator, exhaustive);

    return fine::Ok(fine::make_resource<SolutionResource>(
        std::move(improved), problem_resource->data));
}

FINE_NIF(local_search_with_operators_nif, ERL_NIF_DIRTY_JOB_CPU_BOUND);

// -----------------------------------------------------------------------------
// Operator Statistics Query - returns statistics for each operator after search
// -----------------------------------------------------------------------------

/**
 * Get statistics from local search with specific operators.
 * Returns a map with operator stats: %{moves: n, improving: n, updates: n}
 */
fine::Term local_search_stats_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SolutionResource> solution_resource,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource,
    fine::Term opts_term)
{
    auto &problem_data = *problem_resource->data;
    auto &cost_evaluator = evaluator_resource->evaluator;

    // Parse options
    bool exhaustive = false;
    std::vector<std::string> node_ops;
    std::vector<std::string> route_ops;

    ERL_NIF_TERM key, value;

    key = enif_make_atom(env, "exhaustive");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        char buf[32];
        if (enif_get_atom(env, value, buf, sizeof(buf), ERL_NIF_LATIN1))
        {
            exhaustive = (std::string(buf) == "true");
        }
    }

    key = enif_make_atom(env, "node_operators");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        unsigned len;
        if (enif_get_list_length(env, value, &len))
        {
            ERL_NIF_TERM head, tail = value;
            for (unsigned i = 0; i < len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                char buf[64];
                if (enif_get_atom(env, head, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    node_ops.push_back(std::string(buf));
                }
            }
        }
    }

    key = enif_make_atom(env, "route_operators");
    if (enif_get_map_value(env, opts_term, key, &value))
    {
        unsigned len;
        if (enif_get_list_length(env, value, &len))
        {
            ERL_NIF_TERM head, tail = value;
            for (unsigned i = 0; i < len; i++)
            {
                enif_get_list_cell(env, tail, &head, &tail);
                char buf[64];
                if (enif_get_atom(env, head, buf, sizeof(buf), ERL_NIF_LATIN1))
                {
                    route_ops.push_back(std::string(buf));
                }
            }
        }
    }

    // Build neighbourhood
    auto neighbours = build_neighbours(problem_data);

    // Create perturbation manager with default params
    ex_vrp::search::PerturbationParams perturbParams(1, 25);
    ex_vrp::search::PerturbationManager perturbManager(perturbParams);

    // Create local search
    ex_vrp::search::LocalSearch ls(problem_data, neighbours, perturbManager);

    // Track operators for stats collection
    std::vector<std::pair<std::string, ex_vrp::search::NodeOperator *>>
        node_operator_ptrs;
    std::vector<std::pair<std::string, ex_vrp::search::RouteOperator *>>
        route_operator_ptrs;

    // Create and add operators
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<1, 0>>> exchange10_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<1, 1>>> exchange11_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<2, 0>>> exchange20_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<2, 1>>> exchange21_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<2, 2>>> exchange22_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 0>>> exchange30_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 1>>> exchange31_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 2>>> exchange32_ops;
    std::vector<std::unique_ptr<ex_vrp::search::Exchange<3, 3>>> exchange33_ops;
    std::vector<std::unique_ptr<ex_vrp::search::SwapTails>> swap_tails_ops;
    std::vector<std::unique_ptr<ex_vrp::search::RelocateWithDepot>>
        relocate_depot_ops;
    std::vector<std::unique_ptr<ex_vrp::search::RelocateShipment>>
        relocate_shipment_ops;
    std::vector<std::unique_ptr<ex_vrp::search::SwapRoutes>> swap_routes_ops;

    for (const auto &op_name : node_ops)
    {
        if (op_name == "exchange10" || op_name == "relocate")
        {
            exchange10_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<1, 0>>(problem_data));
            ls.addNodeOperator(*exchange10_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange10_ops.back().get()});
        }
        else if (op_name == "exchange11" || op_name == "swap11")
        {
            exchange11_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<1, 1>>(problem_data));
            ls.addNodeOperator(*exchange11_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange11_ops.back().get()});
        }
        else if (op_name == "exchange20" || op_name == "relocate2")
        {
            exchange20_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<2, 0>>(problem_data));
            ls.addNodeOperator(*exchange20_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange20_ops.back().get()});
        }
        else if (op_name == "exchange21" || op_name == "swap21")
        {
            exchange21_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<2, 1>>(problem_data));
            ls.addNodeOperator(*exchange21_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange21_ops.back().get()});
        }
        else if (op_name == "exchange22" || op_name == "swap22")
        {
            exchange22_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<2, 2>>(problem_data));
            ls.addNodeOperator(*exchange22_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange22_ops.back().get()});
        }
        else if (op_name == "exchange30" || op_name == "relocate3")
        {
            exchange30_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 0>>(problem_data));
            ls.addNodeOperator(*exchange30_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange30_ops.back().get()});
        }
        else if (op_name == "exchange31" || op_name == "swap31")
        {
            exchange31_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 1>>(problem_data));
            ls.addNodeOperator(*exchange31_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange31_ops.back().get()});
        }
        else if (op_name == "exchange32" || op_name == "swap32")
        {
            exchange32_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 2>>(problem_data));
            ls.addNodeOperator(*exchange32_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange32_ops.back().get()});
        }
        else if (op_name == "exchange33" || op_name == "swap33")
        {
            exchange33_ops.push_back(
                std::make_unique<ex_vrp::search::Exchange<3, 3>>(problem_data));
            ls.addNodeOperator(*exchange33_ops.back());
            node_operator_ptrs.push_back(
                {op_name, exchange33_ops.back().get()});
        }
        else if (op_name == "swap_tails")
        {
            swap_tails_ops.push_back(
                std::make_unique<ex_vrp::search::SwapTails>(problem_data));
            ls.addNodeOperator(*swap_tails_ops.back());
            node_operator_ptrs.push_back(
                {op_name, swap_tails_ops.back().get()});
        }
        else if (op_name == "relocate_with_depot")
        {
            relocate_depot_ops.push_back(
                std::make_unique<ex_vrp::search::RelocateWithDepot>(
                    problem_data));
            ls.addNodeOperator(*relocate_depot_ops.back());
            node_operator_ptrs.push_back(
                {op_name, relocate_depot_ops.back().get()});
        }
        else if (op_name == "relocate_shipment")
        {
            relocate_shipment_ops.push_back(
                std::make_unique<ex_vrp::search::RelocateShipment>(
                    problem_data, ls.neighbours()));
            ls.addNodeOperator(*relocate_shipment_ops.back());
            node_operator_ptrs.push_back(
                {op_name, relocate_shipment_ops.back().get()});
        }
    }

    for (const auto &op_name : route_ops)
    {
        if (op_name == "swap_routes")
        {
            swap_routes_ops.push_back(
                std::make_unique<ex_vrp::search::SwapRoutes>(problem_data));
            ls.addRouteOperator(*swap_routes_ops.back());
            route_operator_ptrs.push_back(
                {op_name, swap_routes_ops.back().get()});
        }
    }

    // Run local search
    ls(solution_resource->solution, cost_evaluator, exhaustive);

    // Get LocalSearch statistics
    auto const &ls_stats = ls.statistics();

    // Build result map
    ERL_NIF_TERM result_map = enif_make_new_map(env);

    // Add local search stats
    ERL_NIF_TERM ls_stats_map = enif_make_new_map(env);
    enif_make_map_put(
        env,
        ls_stats_map,
        enif_make_atom(env, "num_moves"),
        enif_make_int64(env, static_cast<int64_t>(ls_stats.numMoves)),
        &ls_stats_map);
    enif_make_map_put(
        env,
        ls_stats_map,
        enif_make_atom(env, "num_improving"),
        enif_make_int64(env, static_cast<int64_t>(ls_stats.numImproving)),
        &ls_stats_map);
    enif_make_map_put(
        env,
        ls_stats_map,
        enif_make_atom(env, "num_updates"),
        enif_make_int64(env, static_cast<int64_t>(ls_stats.numUpdates)),
        &ls_stats_map);

    enif_make_map_put(env,
                      result_map,
                      enif_make_atom(env, "local_search"),
                      ls_stats_map,
                      &result_map);

    // Build operator stats list
    std::vector<ERL_NIF_TERM> op_stats_list;

    for (const auto &[name, op] : node_operator_ptrs)
    {
        auto const &stats = op->statistics();
        ERL_NIF_TERM op_map = enif_make_new_map(env);
        enif_make_map_put(env,
                          op_map,
                          enif_make_atom(env, "name"),
                          enif_make_atom(env, name.c_str()),
                          &op_map);
        enif_make_map_put(
            env,
            op_map,
            enif_make_atom(env, "num_evaluations"),
            enif_make_int64(env, static_cast<int64_t>(stats.numEvaluations)),
            &op_map);
        enif_make_map_put(
            env,
            op_map,
            enif_make_atom(env, "num_applications"),
            enif_make_int64(env, static_cast<int64_t>(stats.numApplications)),
            &op_map);
        op_stats_list.push_back(op_map);
    }

    for (const auto &[name, op] : route_operator_ptrs)
    {
        auto const &stats = op->statistics();
        ERL_NIF_TERM op_map = enif_make_new_map(env);
        enif_make_map_put(env,
                          op_map,
                          enif_make_atom(env, "name"),
                          enif_make_atom(env, name.c_str()),
                          &op_map);
        enif_make_map_put(
            env,
            op_map,
            enif_make_atom(env, "num_evaluations"),
            enif_make_int64(env, static_cast<int64_t>(stats.numEvaluations)),
            &op_map);
        enif_make_map_put(
            env,
            op_map,
            enif_make_atom(env, "num_applications"),
            enif_make_int64(env, static_cast<int64_t>(stats.numApplications)),
            &op_map);
        op_stats_list.push_back(op_map);
    }

    enif_make_map_put(env,
                      result_map,
                      enif_make_atom(env, "operators"),
                      enif_make_list_from_array(
                          env, op_stats_list.data(), op_stats_list.size()),
                      &result_map);

    return fine::Term(result_map);
}

FINE_NIF(local_search_stats_nif, 0);

// -----------------------------------------------------------------------------
// Persistent LocalSearch Resource NIFs
// -----------------------------------------------------------------------------

/**
 * Create a persistent LocalSearch resource.
 *
 * This pre-computes neighbours and creates all operators once, avoiding the
 * O(n²) cost on every iteration. The resource can be reused across iterations.
 *
 * The seed initializes the RNG which is stored and reused across calls,
 * matching PyVRP's behavior where one RNG is created at algorithm start.
 */
fine::ResourcePtr<LocalSearchResource>
create_local_search_nif([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<ProblemDataResource> problem_resource,
                        int64_t seed)
{
    auto &problem_data = *problem_resource->data;

    // Build neighbours (the expensive O(n²) computation)
    auto neighbours = build_neighbours(problem_data);

    return fine::make_resource<LocalSearchResource>(
        problem_resource->data,
        std::move(neighbours),
        static_cast<uint32_t>(seed));
}

FINE_NIF(create_local_search_nif, ERL_NIF_DIRTY_JOB_CPU_BOUND);

/**
 * Run local search using a persistent LocalSearch resource.
 *
 * This avoids recreating neighbours and operators on each call.
 * Uses the stored RNG which advances across calls (matching PyVRP).
 */
fine::Ok<fine::ResourcePtr<SolutionResource>> local_search_run_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<LocalSearchResource> ls_resource,
    fine::ResourcePtr<SolutionResource> solution_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource,
    int64_t timeout_ms,
    bool exhaustive)
{
    auto &cost_evaluator = evaluator_resource->evaluator;

    // Shuffle using stored RNG (like Python's __call__ does)
    // The RNG state advances, matching PyVRP's behavior
    ls_resource->ls->shuffle(ls_resource->rng);

    // Run local search (operator() = perturbation + search + intensify loop).
    // exhaustive=true skips perturbation, matching PyVRP's exhaustive_on_best.
    Solution improved = (*ls_resource->ls)(
        solution_resource->solution, cost_evaluator, exhaustive, timeout_ms);

    return fine::Ok(fine::make_resource<SolutionResource>(
        std::move(improved), ls_resource->problemData));
}

FINE_NIF(local_search_run_nif, ERL_NIF_DIRTY_JOB_CPU_BOUND);

/**
 * Run search-only (no perturbation) using a persistent LocalSearch resource.
 *
 * Used for initial solution construction.
 * Uses the stored RNG which advances across calls (matching PyVRP).
 */
fine::Ok<fine::ResourcePtr<SolutionResource>> local_search_search_run_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<LocalSearchResource> ls_resource,
    fine::ResourcePtr<SolutionResource> solution_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource,
    int64_t timeout_ms)
{
    auto &cost_evaluator = evaluator_resource->evaluator;

    // Shuffle using stored RNG
    ls_resource->ls->shuffle(ls_resource->rng);

    // Run search only (no perturbation), with optional timeout
    Solution improved = ls_resource->ls->search(
        solution_resource->solution, cost_evaluator, timeout_ms);

    return fine::Ok(fine::make_resource<SolutionResource>(
        std::move(improved), ls_resource->problemData));
}

FINE_NIF(local_search_search_run_nif, ERL_NIF_DIRTY_JOB_CPU_BOUND);

// -----------------------------------------------------------------------------
// search::Route NIFs
// -----------------------------------------------------------------------------

// Create a new search::Route
fine::ResourcePtr<SearchRouteResource>
create_search_route_nif([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<ProblemDataResource> problem_resource,
                        int64_t idx,
                        int64_t vehicle_type)
{
    auto &data = *problem_resource->data;
    auto route = std::make_unique<search::Route>(
        data, static_cast<size_t>(idx), static_cast<size_t>(vehicle_type));

    return fine::make_resource<SearchRouteResource>(std::move(route),
                                                    problem_resource->data);
}

FINE_NIF(create_search_route_nif, 0);

// Get route index
int64_t
search_route_idx_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->idx());
}

FINE_NIF(search_route_idx_nif, 0);

// Get route vehicle type
int64_t search_route_vehicle_type_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->vehicleType());
}

FINE_NIF(search_route_vehicle_type_nif, 0);

// Get number of clients
int64_t search_route_num_clients_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->numClients());
}

FINE_NIF(search_route_num_clients_nif, 0);

// Get number of depots
int64_t search_route_num_depots_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->numDepots());
}

FINE_NIF(search_route_num_depots_nif, 0);

// Get number of trips
int64_t search_route_num_trips_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->numTrips());
}

FINE_NIF(search_route_num_trips_nif, 0);

// Get max trips
int64_t search_route_max_trips_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->maxTrips());
}

FINE_NIF(search_route_max_trips_nif, 0);

// Get route size (total nodes including depots)
int64_t
search_route_size_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->size());
}

FINE_NIF(search_route_size_nif, 0);

// Check if route is empty
bool search_route_empty_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return route_resource->route()->empty();
}

FINE_NIF(search_route_empty_nif, 0);

// Check if route is feasible
bool search_route_is_feasible_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return route_resource->route()->isFeasible();
}

FINE_NIF(search_route_is_feasible_nif, 0);

// Check if route has excess load
bool search_route_has_excess_load_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return route_resource->route()->hasExcessLoad();
}

FINE_NIF(search_route_has_excess_load_nif, 0);

// Check if route has excess distance
bool search_route_has_excess_distance_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return route_resource->route()->hasExcessDistance();
}

FINE_NIF(search_route_has_excess_distance_nif, 0);

// Check if route has time warp
bool search_route_has_time_warp_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return route_resource->route()->hasTimeWarp();
}

FINE_NIF(search_route_has_time_warp_nif, 0);

// Get route distance
int64_t
search_route_distance_nif([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->distance());
}

FINE_NIF(search_route_distance_nif, 0);

// Get route duration
int64_t
search_route_duration_nif([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->duration());
}

FINE_NIF(search_route_duration_nif, 0);

// Get route time warp
int64_t search_route_time_warp_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->timeWarp());
}

FINE_NIF(search_route_time_warp_nif, 0);

// Get route time warp with drive excess (a penalty, not a timeline shift)
// excluded
int64_t search_route_timeline_time_warp_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->timelineTimeWarp());
}

FINE_NIF(search_route_timeline_time_warp_nif, 0);

// Get the breaks the route still lacks, as priced in its duration
int64_t search_route_virtual_breaks_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->virtualBreaks());
}

FINE_NIF(search_route_virtual_breaks_nif, 0);

// Get route overtime
int64_t
search_route_overtime_nif([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->overtime());
}

FINE_NIF(search_route_overtime_nif, 0);

// Get route excess distance
int64_t search_route_excess_distance_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->excessDistance());
}

FINE_NIF(search_route_excess_distance_nif, 0);

// Get route load (as list)
std::vector<int64_t>
search_route_load_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SearchRouteResource> route_resource)
{
    auto const &load = route_resource->route()->load();
    std::vector<int64_t> result(load.begin(), load.end());
    return result;
}

FINE_NIF(search_route_load_nif, 0);

// Get route excess load (as list)
std::vector<int64_t> search_route_excess_load_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    auto const &excess = route_resource->route()->excessLoad();
    std::vector<int64_t> result(excess.begin(), excess.end());
    return result;
}

FINE_NIF(search_route_excess_load_nif, 0);

// Get route capacity (as list)
std::vector<int64_t>
search_route_capacity_nif([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SearchRouteResource> route_resource)
{
    auto const &capacity = route_resource->route()->capacity();
    std::vector<int64_t> result(capacity.begin(), capacity.end());
    return result;
}

FINE_NIF(search_route_capacity_nif, 0);

// Get route start depot
int64_t search_route_start_depot_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->startDepot());
}

FINE_NIF(search_route_start_depot_nif, 0);

// Get route end depot
int64_t search_route_end_depot_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->endDepot());
}

FINE_NIF(search_route_end_depot_nif, 0);

// Get fixed vehicle cost
int64_t search_route_fixed_vehicle_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->fixedVehicleCost());
}

FINE_NIF(search_route_fixed_vehicle_cost_nif, 0);

// Get distance cost
int64_t search_route_distance_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->distanceCost());
}

FINE_NIF(search_route_distance_cost_nif, 0);

// Get duration cost
int64_t search_route_duration_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->durationCost());
}

FINE_NIF(search_route_duration_cost_nif, 0);

// Get unit distance cost
int64_t search_route_unit_distance_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->unitDistanceCost());
}

FINE_NIF(search_route_unit_distance_cost_nif, 0);

// Get unit duration cost
int64_t search_route_unit_duration_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->unitDurationCost());
}

FINE_NIF(search_route_unit_duration_cost_nif, 0);

// Get profile
int64_t
search_route_profile_nif([[maybe_unused]] ErlNifEnv *env,
                         fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->profile());
}

FINE_NIF(search_route_profile_nif, 0);

// Get node at index
fine::ResourcePtr<SearchNodeResource>
search_route_get_node_nif([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<SearchRouteResource> route_resource,
                          int64_t idx)
{
    auto *node = (*route_resource->route())[static_cast<size_t>(idx)];
    // Node is owned by route - use constructor that keeps route alive
    return fine::make_resource<SearchNodeResource>(node, route_resource->data);
}

FINE_NIF(search_route_get_node_nif, 0);

// Append node to route
fine::Atom
search_route_append_nif([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SearchRouteResource> route_resource,
                        fine::ResourcePtr<SearchNodeResource> node_resource)
{
    bool needs_transfer = prepare_node_transfer(route_resource, node_resource);
    route_resource->route()->push_back(node_resource->node);
    complete_node_transfer(route_resource, node_resource, needs_transfer);
    return fine::Atom("ok");
}

FINE_NIF(search_route_append_nif, 0);

// Insert node at index
fine::Atom
search_route_insert_nif([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SearchRouteResource> route_resource,
                        int64_t idx,
                        fine::ResourcePtr<SearchNodeResource> node_resource)
{
    bool needs_transfer = prepare_node_transfer(route_resource, node_resource);
    route_resource->route()->insert(static_cast<size_t>(idx),
                                    node_resource->node);
    complete_node_transfer(route_resource, node_resource, needs_transfer);
    return fine::Atom("ok");
}

FINE_NIF(search_route_insert_nif, 0);

// Remove node at index
fine::Atom
search_route_remove_nif([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SearchRouteResource> route_resource,
                        int64_t idx)
{
    route_resource->route()->remove(static_cast<size_t>(idx));
    return fine::Atom("ok");
}

FINE_NIF(search_route_remove_nif, 0);

// Clear route
fine::Atom
search_route_clear_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<SearchRouteResource> route_resource)
{
    route_resource->route()->clear();
    return fine::Atom("ok");
}

FINE_NIF(search_route_clear_nif, 0);

// Update route (recompute statistics)
fine::Atom
search_route_update_nif([[maybe_unused]] ErlNifEnv *env,
                        fine::ResourcePtr<SearchRouteResource> route_resource)
{
    route_resource->route()->update();
    return fine::Atom("ok");
}

FINE_NIF(search_route_update_nif, 0);

// Static swap nodes - handles all ownership scenarios:
// 1. Both in different routes: swap ownership between routes
// 2. One in route, one standalone: transfer standalone to route, route node
// becomes standalone
// 3. Both standalone: swap owned flags
// 4. Same route: no ownership change needed
fine::Atom
search_route_swap_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SearchNodeResource> first_resource,
                      fine::ResourcePtr<SearchNodeResource> second_resource)
{
    // Get parent routes before swap (null for standalone nodes)
    auto first_parent = first_resource->parentRoute;
    auto second_parent = second_resource->parentRoute;
    bool first_was_owned = first_resource->owned;
    bool second_was_owned = second_resource->owned;

    // Perform the PyVRP swap (swaps nodes in routes' internal vectors and node
    // metadata)
    search::Route::swap(first_resource->node, second_resource->node);

    // Now handle ownership transfer based on where nodes came from and are
    // going After PyVRP swap: first_resource->node is now where second was,
    // second is where first was

    // Case: same parent (including both null) - no ownership transfer needed
    if (first_parent.get() == second_parent.get())
    {
        return fine::Atom("ok");
    }

    // Case: first was in a route, second was standalone (owned)
    if (first_parent && !second_parent && second_was_owned)
    {
        // second node goes into first's route, first node becomes standalone
        // Transfer second's ownership to first_parent
        first_parent->ownedNodes.push_back(
            std::unique_ptr<search::Route::Node>(second_resource->node));
        second_resource->owned = false;
        second_resource->parentRoute = first_parent;

        // first node is now standalone (second had no route)
        // Need to extract first from first_parent's ownedNodes
        auto &nodes = first_parent->ownedNodes;
        for (auto it = nodes.begin(); it != nodes.end(); ++it)
        {
            if (it->get() == first_resource->node)
            {
                [[maybe_unused]] auto *ptr = it->release();
                nodes.erase(it);
                break;
            }
        }
        first_resource->owned = true;
        first_resource->parentRoute = nullptr;
        return fine::Atom("ok");
    }

    // Case: second was in a route, first was standalone (owned)
    if (second_parent && !first_parent && first_was_owned)
    {
        // first node goes into second's route, second node becomes standalone
        // Transfer first's ownership to second_parent
        second_parent->ownedNodes.push_back(
            std::unique_ptr<search::Route::Node>(first_resource->node));
        first_resource->owned = false;
        first_resource->parentRoute = second_parent;

        // second node is now standalone (first had no route)
        // Need to extract second from second_parent's ownedNodes
        auto &nodes = second_parent->ownedNodes;
        for (auto it = nodes.begin(); it != nodes.end(); ++it)
        {
            if (it->get() == second_resource->node)
            {
                [[maybe_unused]] auto *ptr = it->release();
                nodes.erase(it);
                break;
            }
        }
        second_resource->owned = true;
        second_resource->parentRoute = nullptr;
        return fine::Atom("ok");
    }

    // Case: both in different routes - swap ownership between routes
    if (first_parent && second_parent)
    {
        std::unique_ptr<search::Route::Node> first_owned_ptr;
        std::unique_ptr<search::Route::Node> second_owned_ptr;

        // Extract first node from its old parent's ownedNodes
        auto &first_nodes = first_parent->ownedNodes;
        for (auto it = first_nodes.begin(); it != first_nodes.end(); ++it)
        {
            if (it->get() == first_resource->node)
            {
                first_owned_ptr = std::move(*it);
                first_nodes.erase(it);
                break;
            }
        }

        // Extract second node from its old parent's ownedNodes
        auto &second_nodes = second_parent->ownedNodes;
        for (auto it = second_nodes.begin(); it != second_nodes.end(); ++it)
        {
            if (it->get() == second_resource->node)
            {
                second_owned_ptr = std::move(*it);
                second_nodes.erase(it);
                break;
            }
        }

        // Transfer ownership to new parents (nodes swapped routes)
        if (first_owned_ptr)
        {
            second_nodes.push_back(std::move(first_owned_ptr));
        }
        if (second_owned_ptr)
        {
            first_nodes.push_back(std::move(second_owned_ptr));
        }

        // Update parent references (swap them)
        first_resource->parentRoute = second_parent;
        second_resource->parentRoute = first_parent;
        return fine::Atom("ok");
    }

    // Case: both standalone - just swap owned flags (both should be true, no
    // change) Nothing to do - both remain owned by their respective
    // SearchNodeResources

    return fine::Atom("ok");
}

FINE_NIF(search_route_swap_nif, 0);

// Get shift duration
int64_t search_route_shift_duration_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->shiftDuration());
}

FINE_NIF(search_route_shift_duration_nif, 0);

// Get max duration
int64_t search_route_max_duration_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->maxDuration());
}

FINE_NIF(search_route_max_duration_nif, 0);

// Get overtime start
int64_t search_route_overtime_start_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->overtimeStart());
}

FINE_NIF(search_route_overtime_start_nif, 0);

// Get unit overtime cost
int64_t search_route_unit_overtime_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return static_cast<int64_t>(route_resource->route()->unitOvertimeCost());
}

FINE_NIF(search_route_unit_overtime_cost_nif, 0);

// Check if route has distance cost
bool search_route_has_distance_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return route_resource->route()->hasDistanceCost();
}

FINE_NIF(search_route_has_distance_cost_nif, 0);

// Check if route has duration cost
bool search_route_has_duration_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource)
{
    return route_resource->route()->hasDurationCost();
}

FINE_NIF(search_route_has_duration_cost_nif, 0);

// Get distance between two indices (with optional profile)
int64_t search_route_dist_between_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource,
    int64_t start,
    int64_t end,
    int64_t profile)
{
    auto &route = *route_resource->route();
    size_t p = (profile < 0) ? route.profile() : static_cast<size_t>(profile);
    return static_cast<int64_t>(
        route.between(static_cast<size_t>(start), static_cast<size_t>(end))
            .distance(p));
}

FINE_NIF(search_route_dist_between_nif, 0);

// Get distance at specific index
int64_t
search_route_dist_at_nif([[maybe_unused]] ErlNifEnv *env,
                         fine::ResourcePtr<SearchRouteResource> route_resource,
                         int64_t idx,
                         int64_t profile)
{
    auto &route = *route_resource->route();
    size_t p = (profile < 0) ? route.profile() : static_cast<size_t>(profile);
    return static_cast<int64_t>(route.at(static_cast<size_t>(idx)).distance(p));
}

FINE_NIF(search_route_dist_at_nif, 0);

// Get distance before index
int64_t search_route_dist_before_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource,
    int64_t idx)
{
    auto &route = *route_resource->route();
    return static_cast<int64_t>(
        route.before(static_cast<size_t>(idx)).distance(route.profile()));
}

FINE_NIF(search_route_dist_before_nif, 0);

// Get distance after index
int64_t search_route_dist_after_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchRouteResource> route_resource,
    int64_t idx)
{
    auto &route = *route_resource->route();
    return static_cast<int64_t>(
        route.after(static_cast<size_t>(idx)).distance(route.profile()));
}

FINE_NIF(search_route_dist_after_nif, 0);

// -----------------------------------------------------------------------------
// search::Route::Node NIFs
// -----------------------------------------------------------------------------

// Create a new Node
fine::ResourcePtr<SearchNodeResource>
create_search_node_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<ProblemDataResource> problem_resource,
                       int64_t loc)
{
    auto *node = new search::Route::Node(static_cast<size_t>(loc));
    return fine::make_resource<SearchNodeResource>(node,
                                                   true,  // We own this node
                                                   problem_resource->data);
}

FINE_NIF(create_search_node_nif, 0);

// Get node's location (client)
int64_t
search_node_client_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return static_cast<int64_t>(node_resource->node->client());
}

FINE_NIF(search_node_client_nif, 0);

// Get node's index in route
int64_t search_node_idx_nif([[maybe_unused]] ErlNifEnv *env,
                            fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return static_cast<int64_t>(node_resource->node->idx());
}

FINE_NIF(search_node_idx_nif, 0);

// Get node's trip
int64_t
search_node_trip_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return static_cast<int64_t>(node_resource->node->trip());
}

FINE_NIF(search_node_trip_nif, 0);

// Check if node is a depot
bool search_node_is_depot_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return node_resource->node->isDepot();
}

FINE_NIF(search_node_is_depot_nif, 0);

// Check if node is start depot
bool search_node_is_start_depot_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return node_resource->node->isStartDepot();
}

FINE_NIF(search_node_is_start_depot_nif, 0);

// Check if node is end depot
bool search_node_is_end_depot_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return node_resource->node->isEndDepot();
}

FINE_NIF(search_node_is_end_depot_nif, 0);

// Check if node is reload depot
bool search_node_is_reload_depot_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return node_resource->node->isReloadDepot();
}

FINE_NIF(search_node_is_reload_depot_nif, 0);

// Check if node has a route assigned
bool search_node_has_route_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchNodeResource> node_resource)
{
    return node_resource->node->route() != nullptr;
}

FINE_NIF(search_node_has_route_nif, 0);

// -----------------------------------------------------------------------------
// Exchange Operator NIFs
// -----------------------------------------------------------------------------

// Create Exchange10 (relocate) operator
fine::ResourcePtr<Exchange10Resource>
create_exchange10_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<1, 0>>(data);
    return fine::make_resource<Exchange10Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange10_nif, 0);

// Create Exchange11 (swap) operator
fine::ResourcePtr<Exchange11Resource>
create_exchange11_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<1, 1>>(data);
    return fine::make_resource<Exchange11Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange11_nif, 0);

// Create Exchange20 operator
fine::ResourcePtr<Exchange20Resource>
create_exchange20_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<2, 0>>(data);
    return fine::make_resource<Exchange20Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange20_nif, 0);

// Create Exchange21 operator
fine::ResourcePtr<Exchange21Resource>
create_exchange21_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<2, 1>>(data);
    return fine::make_resource<Exchange21Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange21_nif, 0);

// Create Exchange22 operator
fine::ResourcePtr<Exchange22Resource>
create_exchange22_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<2, 2>>(data);
    return fine::make_resource<Exchange22Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange22_nif, 0);

// Create Exchange30 operator
fine::ResourcePtr<Exchange30Resource>
create_exchange30_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<3, 0>>(data);
    return fine::make_resource<Exchange30Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange30_nif, 0);

// Create Exchange31 operator
fine::ResourcePtr<Exchange31Resource>
create_exchange31_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<3, 1>>(data);
    return fine::make_resource<Exchange31Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange31_nif, 0);

// Create Exchange32 operator
fine::ResourcePtr<Exchange32Resource>
create_exchange32_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<3, 2>>(data);
    return fine::make_resource<Exchange32Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange32_nif, 0);

// Create Exchange33 operator
fine::ResourcePtr<Exchange33Resource>
create_exchange33_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::Exchange<3, 3>>(data);
    return fine::make_resource<Exchange33Resource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_exchange33_nif, 0);

// The search never starts an Exchange segment at a reload depot, so Exchange's
// own depot check, kept cheap for the search, lets such a segment through: a
// reload depot carries the next trip's number. The NIF can hand it one, so it
// refuses that move here.
template <size_t N, size_t M>
int64_t evaluate_exchange(search::Exchange<N, M> &op,
                          search::Route::Node *U,
                          search::Route::Node *V,
                          CostEvaluator const &costEvaluator)
{
    if (U->isReloadDepot() || (M > 0 && V->isReloadDepot()))
        return 0;

    return static_cast<int64_t>(op.evaluate(U, V, costEvaluator));
}

// Exchange10 evaluate
int64_t exchange10_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange10Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange10_evaluate_nif, 0);

// Exchange10 apply
fine::Atom
exchange10_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange10Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange10_apply_nif, 0);

// Exchange11 evaluate
int64_t exchange11_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange11Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange11_evaluate_nif, 0);

// Exchange11 apply
fine::Atom
exchange11_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange11Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange11_apply_nif, 0);

// Exchange20 evaluate
int64_t exchange20_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange20Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange20_evaluate_nif, 0);

// Exchange20 apply
fine::Atom
exchange20_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange20Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange20_apply_nif, 0);

// Exchange21 evaluate
int64_t exchange21_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange21Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange21_evaluate_nif, 0);

// Exchange21 apply
fine::Atom
exchange21_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange21Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange21_apply_nif, 0);

// Exchange22 evaluate
int64_t exchange22_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange22Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange22_evaluate_nif, 0);

// Exchange22 apply
fine::Atom
exchange22_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange22Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange22_apply_nif, 0);

// Exchange30 evaluate
int64_t exchange30_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange30Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange30_evaluate_nif, 0);

// Exchange30 apply
fine::Atom
exchange30_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange30Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange30_apply_nif, 0);

// Exchange31 evaluate
int64_t exchange31_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange31Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange31_evaluate_nif, 0);

// Exchange31 apply
fine::Atom
exchange31_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange31Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange31_apply_nif, 0);

// Exchange32 evaluate
int64_t exchange32_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange32Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange32_evaluate_nif, 0);

// Exchange32 apply
fine::Atom
exchange32_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange32Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange32_apply_nif, 0);

// Exchange33 evaluate
int64_t exchange33_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<Exchange33Resource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return evaluate_exchange(*op_resource->op,
                             u_resource->node,
                             v_resource->node,
                             evaluator_resource->evaluator);
}

FINE_NIF(exchange33_evaluate_nif, 0);

// Exchange33 apply
fine::Atom
exchange33_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<Exchange33Resource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(exchange33_apply_nif, 0);

// Create SwapRoutes operator
fine::ResourcePtr<SwapRoutesResource>
create_swap_routes_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::SwapRoutes>(data);
    return fine::make_resource<SwapRoutesResource>(std::move(op),
                                                   problem_resource->data);
}

FINE_NIF(create_swap_routes_nif, 0);

// SwapRoutes evaluate (takes two Routes, not Nodes)
int64_t swap_routes_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SwapRoutesResource> op_resource,
    fine::ResourcePtr<SearchRouteResource> route1_resource,
    fine::ResourcePtr<SearchRouteResource> route2_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return static_cast<int64_t>(
        op_resource->op->evaluate(route1_resource->route(),
                                  route2_resource->route(),
                                  evaluator_resource->evaluator));
}

FINE_NIF(swap_routes_evaluate_nif, 0);

// SwapRoutes apply (takes two Routes) - reconciles ownership after apply
fine::Atom
swap_routes_apply_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<SwapRoutesResource> op_resource,
                      fine::ResourcePtr<SearchRouteResource> route1_resource,
                      fine::ResourcePtr<SearchRouteResource> route2_resource)
{
    op_resource->op->apply(route1_resource->route(), route2_resource->route());
    reconcile_route_ownership(route1_resource, route2_resource);
    return fine::Atom("ok");
}

FINE_NIF(swap_routes_apply_nif, 0);

// Create SwapTails operator
fine::ResourcePtr<SwapTailsResource>
create_swap_tails_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::SwapTails>(data);
    return fine::make_resource<SwapTailsResource>(std::move(op),
                                                  problem_resource->data);
}

FINE_NIF(create_swap_tails_nif, 0);

// Create RelocateWithDepot operator
fine::ResourcePtr<RelocateWithDepotResource> create_relocate_with_depot_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    auto &data = *problem_resource->data;
    auto op = std::make_unique<search::RelocateWithDepot>(data);
    return fine::make_resource<RelocateWithDepotResource>(
        std::move(op), problem_resource->data);
}

FINE_NIF(create_relocate_with_depot_nif, 0);

// SwapTails evaluate
int64_t swap_tails_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SwapTailsResource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return static_cast<int64_t>(op_resource->op->evaluate(
        u_resource->node, v_resource->node, evaluator_resource->evaluator));
}

FINE_NIF(swap_tails_evaluate_nif, 0);

// SwapTails apply - reconciles ownership after apply using parent routes from
// nodes
fine::Atom
swap_tails_apply_nif([[maybe_unused]] ErlNifEnv *env,
                     fine::ResourcePtr<SwapTailsResource> op_resource,
                     fine::ResourcePtr<SearchNodeResource> u_resource,
                     fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);

    // Reconcile ownership if both nodes have parent routes
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(swap_tails_apply_nif, 0);

// RelocateWithDepot evaluate
int64_t relocate_with_depot_evaluate_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<RelocateWithDepotResource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return static_cast<int64_t>(op_resource->op->evaluate(
        u_resource->node, v_resource->node, evaluator_resource->evaluator));
}

FINE_NIF(relocate_with_depot_evaluate_nif, 0);

// RelocateWithDepot apply
fine::Atom relocate_with_depot_apply_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<RelocateWithDepotResource> op_resource,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchNodeResource> v_resource)
{
    op_resource->op->apply(u_resource->node, v_resource->node);
    if (u_resource->parentRoute && v_resource->parentRoute)
    {
        reconcile_route_ownership(u_resource->parentRoute,
                                  v_resource->parentRoute);
    }
    return fine::Atom("ok");
}

FINE_NIF(relocate_with_depot_apply_nif, 0);

// Check if RelocateWithDepot is supported for the given problem data
bool relocate_with_depot_supports_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<ProblemDataResource> problem_resource)
{
    return ex_vrp::search::supports<ex_vrp::search::RelocateWithDepot>(
        *problem_resource->data);
}

FINE_NIF(relocate_with_depot_supports_nif, 0);

// Helper function to create search route from visits
fine::ResourcePtr<SearchRouteResource>
make_search_route_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<ProblemDataResource> problem_resource,
                      std::vector<int64_t> visits,
                      int64_t idx,
                      int64_t vehicle_type)
{
    auto &data = *problem_resource->data;

    auto route_resource = fine::make_resource<SearchRouteResource>(
        std::make_unique<search::Route>(
            data, static_cast<size_t>(idx), static_cast<size_t>(vehicle_type)),
        problem_resource->data);

    // Create and append nodes for each client visit
    for (int64_t loc : visits)
    {
        auto node
            = std::make_unique<search::Route::Node>(static_cast<size_t>(loc));
        route_resource->route()->push_back(node.get());
        route_resource->ownedNodes().push_back(std::move(node));
    }

    route_resource->route()->update();
    return route_resource;
}

FINE_NIF(make_search_route_nif, 0);

// -----------------------------------------------------------------------------
// Primitive Cost Functions
// -----------------------------------------------------------------------------

// insert_cost: delta cost of inserting U after V
int64_t
insert_cost_nif([[maybe_unused]] ErlNifEnv *env,
                fine::ResourcePtr<SearchNodeResource> u_resource,
                fine::ResourcePtr<SearchNodeResource> v_resource,
                fine::ResourcePtr<ProblemDataResource> problem_resource,
                fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return static_cast<int64_t>(
        search::insertCost(u_resource->node,
                           v_resource->node,
                           *problem_resource->data,
                           evaluator_resource->evaluator));
}

FINE_NIF(insert_cost_nif, 0);

// insert_trip_cost: delta cost of opening a new trip (reload depot at idx,
// then U) in the given route
int64_t insert_trip_cost_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<SearchNodeResource> u_resource,
    fine::ResourcePtr<SearchRouteResource> route_resource,
    int64_t depot,
    int64_t idx,
    fine::ResourcePtr<ProblemDataResource> problem_resource,
    fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    auto const &data = *problem_resource->data;
    auto *route = route_resource->route();

    if (!route)
        throw std::invalid_argument("route resource holds no route");

    // Both indices come straight from Elixir, and the asserts that guard them
    // downstream are compiled out by -DNDEBUG in release builds. An
    // out-of-range depot reinterprets a Client as a Depot; an out-of-range idx
    // walks off the route. Either one segfaults the BEAM.
    if (depot < 0 || static_cast<size_t>(depot) >= data.numDepots())
        throw std::invalid_argument("depot is out of range");

    if (idx < 1 || static_cast<size_t>(idx) >= route->size())
        throw std::invalid_argument("idx must be in [1, route size)");

    return static_cast<int64_t>(
        search::insertTripCost(u_resource->node,
                               route,
                               static_cast<size_t>(depot),
                               static_cast<size_t>(idx),
                               data,
                               evaluator_resource->evaluator));
}

FINE_NIF(insert_trip_cost_nif, 0);

// remove_cost: delta cost of removing U from its route
int64_t
remove_cost_nif([[maybe_unused]] ErlNifEnv *env,
                fine::ResourcePtr<SearchNodeResource> u_resource,
                fine::ResourcePtr<ProblemDataResource> problem_resource,
                fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return static_cast<int64_t>(
        search::removeCost(u_resource->node,
                           *problem_resource->data,
                           evaluator_resource->evaluator));
}

FINE_NIF(remove_cost_nif, 0);

// inplace_cost: delta cost of inserting U in place of V
int64_t
inplace_cost_nif([[maybe_unused]] ErlNifEnv *env,
                 fine::ResourcePtr<SearchNodeResource> u_resource,
                 fine::ResourcePtr<SearchNodeResource> v_resource,
                 fine::ResourcePtr<ProblemDataResource> problem_resource,
                 fine::ResourcePtr<CostEvaluatorResource> evaluator_resource)
{
    return static_cast<int64_t>(
        search::inplaceCost(u_resource->node,
                            v_resource->node,
                            *problem_resource->data,
                            evaluator_resource->evaluator));
}

FINE_NIF(inplace_cost_nif, 0);

// -----------------------------------------------------------------------------
// RandomNumberGenerator NIFs
// -----------------------------------------------------------------------------

// Create RNG from seed
fine::ResourcePtr<RNGResource>
create_rng_from_seed_nif([[maybe_unused]] ErlNifEnv *env, uint64_t seed)
{
    return fine::make_resource<RNGResource>(static_cast<uint32_t>(seed));
}

FINE_NIF(create_rng_from_seed_nif, 0);

// Create RNG from state (4-element list)
fine::Ok<fine::ResourcePtr<RNGResource>>
create_rng_from_state_nif([[maybe_unused]] ErlNifEnv *env,
                          std::vector<uint64_t> state_vec)
{
    if (state_vec.size() != 4)
    {
        throw std::runtime_error("RNG state must have exactly 4 elements");
    }
    std::array<uint32_t, 4> state = {static_cast<uint32_t>(state_vec[0]),
                                     static_cast<uint32_t>(state_vec[1]),
                                     static_cast<uint32_t>(state_vec[2]),
                                     static_cast<uint32_t>(state_vec[3])};
    return fine::Ok(fine::make_resource<RNGResource>(state));
}

FINE_NIF(create_rng_from_state_nif, 0);

// Get min value (static method - returns 0)
uint64_t rng_min_nif([[maybe_unused]] ErlNifEnv *env)
{
    return static_cast<uint64_t>(RandomNumberGenerator::min());
}

FINE_NIF(rng_min_nif, 0);

// Get max value (static method - returns UINT32_MAX)
uint64_t rng_max_nif([[maybe_unused]] ErlNifEnv *env)
{
    return static_cast<uint64_t>(RandomNumberGenerator::max());
}

FINE_NIF(rng_max_nif, 0);

// Call RNG to get next random uint32 - returns {new_rng, value}
std::tuple<fine::ResourcePtr<RNGResource>, uint64_t>
rng_call_nif([[maybe_unused]] ErlNifEnv *env,
             fine::ResourcePtr<RNGResource> rng_resource)
{
    // Create a new RNG resource with copy of state
    auto new_rng = fine::make_resource<RNGResource>(rng_resource->rng.state());
    uint32_t value = new_rng->rng();
    return std::make_tuple(new_rng, static_cast<uint64_t>(value));
}

FINE_NIF(rng_call_nif, 0);

// Get random float in [0, 1] - returns {new_rng, value}
std::tuple<fine::ResourcePtr<RNGResource>, double>
rng_rand_nif([[maybe_unused]] ErlNifEnv *env,
             fine::ResourcePtr<RNGResource> rng_resource)
{
    // Create a new RNG resource with copy of state
    auto new_rng = fine::make_resource<RNGResource>(rng_resource->rng.state());
    double value = new_rng->rng.rand();
    return std::make_tuple(new_rng, value);
}

FINE_NIF(rng_rand_nif, 0);

// Get random int in [0, high) - returns {new_rng, value}
std::tuple<fine::ResourcePtr<RNGResource>, uint64_t>
rng_randint_nif([[maybe_unused]] ErlNifEnv *env,
                fine::ResourcePtr<RNGResource> rng_resource,
                uint64_t high)
{
    // Create a new RNG resource with copy of state
    auto new_rng = fine::make_resource<RNGResource>(rng_resource->rng.state());
    uint32_t value = new_rng->rng.randint(static_cast<uint32_t>(high));
    return std::make_tuple(new_rng, static_cast<uint64_t>(value));
}

FINE_NIF(rng_randint_nif, 0);

// Get current state as 4-element list
std::vector<uint64_t> rng_state_nif([[maybe_unused]] ErlNifEnv *env,
                                    fine::ResourcePtr<RNGResource> rng_resource)
{
    auto &state = rng_resource->rng.state();
    return std::vector<uint64_t>{state[0], state[1], state[2], state[3]};
}

FINE_NIF(rng_state_nif, 0);

// -----------------------------------------------------------------------------
// DynamicBitset NIFs
// -----------------------------------------------------------------------------

// Create a new bitset with the given number of bits
fine::ResourcePtr<DynamicBitsetResource>
create_dynamic_bitset_nif([[maybe_unused]] ErlNifEnv *env, uint64_t num_bits)
{
    return fine::make_resource<DynamicBitsetResource>(
        static_cast<size_t>(num_bits));
}

FINE_NIF(create_dynamic_bitset_nif, 0);

// Get the size (length) of the bitset
uint64_t
dynamic_bitset_len_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    return static_cast<uint64_t>(bitset_resource->bitset.size());
}

FINE_NIF(dynamic_bitset_len_nif, 0);

// Get a bit at the given index
bool dynamic_bitset_get_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource,
    uint64_t idx)
{
    return bitset_resource->bitset[static_cast<size_t>(idx)];
}

FINE_NIF(dynamic_bitset_get_nif, 0);

// Set a bit at the given index - returns new bitset (immutable interface)
fine::ResourcePtr<DynamicBitsetResource> dynamic_bitset_set_bit_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource,
    uint64_t idx,
    bool value)
{
    // Create a copy of the bitset
    auto new_bitset
        = fine::make_resource<DynamicBitsetResource>(bitset_resource->bitset);
    new_bitset->bitset[static_cast<size_t>(idx)] = value;
    return new_bitset;
}

FINE_NIF(dynamic_bitset_set_bit_nif, 0);

// Check if all bits are set
bool dynamic_bitset_all_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    return bitset_resource->bitset.all();
}

FINE_NIF(dynamic_bitset_all_nif, 0);

// Check if any bit is set
bool dynamic_bitset_any_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    return bitset_resource->bitset.any();
}

FINE_NIF(dynamic_bitset_any_nif, 0);

// Check if no bits are set
bool dynamic_bitset_none_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    return bitset_resource->bitset.none();
}

FINE_NIF(dynamic_bitset_none_nif, 0);

// Count the number of set bits
uint64_t dynamic_bitset_count_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    return static_cast<uint64_t>(bitset_resource->bitset.count());
}

FINE_NIF(dynamic_bitset_count_nif, 0);

// Set all bits to 1 - returns new bitset (immutable interface)
fine::ResourcePtr<DynamicBitsetResource> dynamic_bitset_set_all_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    auto new_bitset
        = fine::make_resource<DynamicBitsetResource>(bitset_resource->bitset);
    new_bitset->bitset.set();
    return new_bitset;
}

FINE_NIF(dynamic_bitset_set_all_nif, 0);

// Reset all bits to 0 - returns new bitset (immutable interface)
fine::ResourcePtr<DynamicBitsetResource> dynamic_bitset_reset_all_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    auto new_bitset
        = fine::make_resource<DynamicBitsetResource>(bitset_resource->bitset);
    new_bitset->bitset.reset();
    return new_bitset;
}

FINE_NIF(dynamic_bitset_reset_all_nif, 0);

// Bitwise OR - returns new bitset
fine::ResourcePtr<DynamicBitsetResource>
dynamic_bitset_or_nif([[maybe_unused]] ErlNifEnv *env,
                      fine::ResourcePtr<DynamicBitsetResource> a_resource,
                      fine::ResourcePtr<DynamicBitsetResource> b_resource)
{
    DynamicBitset result = a_resource->bitset | b_resource->bitset;
    return fine::make_resource<DynamicBitsetResource>(std::move(result));
}

FINE_NIF(dynamic_bitset_or_nif, 0);

// Bitwise AND - returns new bitset
fine::ResourcePtr<DynamicBitsetResource>
dynamic_bitset_and_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<DynamicBitsetResource> a_resource,
                       fine::ResourcePtr<DynamicBitsetResource> b_resource)
{
    DynamicBitset result = a_resource->bitset & b_resource->bitset;
    return fine::make_resource<DynamicBitsetResource>(std::move(result));
}

FINE_NIF(dynamic_bitset_and_nif, 0);

// Bitwise XOR - returns new bitset
fine::ResourcePtr<DynamicBitsetResource>
dynamic_bitset_xor_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<DynamicBitsetResource> a_resource,
                       fine::ResourcePtr<DynamicBitsetResource> b_resource)
{
    DynamicBitset result = a_resource->bitset ^ b_resource->bitset;
    return fine::make_resource<DynamicBitsetResource>(std::move(result));
}

FINE_NIF(dynamic_bitset_xor_nif, 0);

// Bitwise NOT - returns new bitset
fine::ResourcePtr<DynamicBitsetResource>
dynamic_bitset_not_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<DynamicBitsetResource> bitset_resource)
{
    DynamicBitset result = ~bitset_resource->bitset;
    return fine::make_resource<DynamicBitsetResource>(std::move(result));
}

FINE_NIF(dynamic_bitset_not_nif, 0);

// Equality check
bool dynamic_bitset_eq_nif([[maybe_unused]] ErlNifEnv *env,
                           fine::ResourcePtr<DynamicBitsetResource> a_resource,
                           fine::ResourcePtr<DynamicBitsetResource> b_resource)
{
    return a_resource->bitset == b_resource->bitset;
}

FINE_NIF(dynamic_bitset_eq_nif, 0);

// -----------------------------------------------------------------------------
// DurationSegment NIFs
// -----------------------------------------------------------------------------

// Create a DurationSegment from raw parameters
fine::ResourcePtr<DurationSegmentResource>
create_duration_segment_nif([[maybe_unused]] ErlNifEnv *env,
                            int64_t duration,
                            int64_t time_warp,
                            int64_t start_early,
                            int64_t start_late,
                            int64_t release_time,
                            int64_t cum_duration,
                            int64_t cum_time_warp,
                            int64_t prev_end_late)
{
    DurationSegment seg{Duration{duration},
                        Duration{time_warp},
                        Duration{start_early},
                        Duration{start_late},
                        Duration{release_time},
                        Duration{cum_duration},
                        Duration{cum_time_warp},
                        Duration{prev_end_late}};
    return fine::make_resource<DurationSegmentResource>(seg);
}

FINE_NIF(create_duration_segment_nif, 0);

// Static merge of two segments with edge duration
fine::ResourcePtr<DurationSegmentResource>
duration_segment_merge_nif([[maybe_unused]] ErlNifEnv *env,
                           int64_t edge_duration,
                           fine::ResourcePtr<DurationSegmentResource> first,
                           fine::ResourcePtr<DurationSegmentResource> second)
{
    DurationSegment merged = DurationSegment::merge(
        Duration{edge_duration}, first->segment, second->segment);
    return fine::make_resource<DurationSegmentResource>(merged);
}

FINE_NIF(duration_segment_merge_nif, 0);

// Get the duration
int64_t
duration_segment_duration_nif([[maybe_unused]] ErlNifEnv *env,
                              fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.duration());
}

FINE_NIF(duration_segment_duration_nif, 0);

// Get the drive time
int64_t
duration_segment_drive_nif([[maybe_unused]] ErlNifEnv *env,
                           fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.drive());
}

FINE_NIF(duration_segment_drive_nif, 0);

// Get the drive time past a cap
int64_t duration_segment_drive_excess_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DurationSegmentResource> seg,
    int64_t max_drive)
{
    return static_cast<int64_t>(seg->segment.driveExcess(Duration{max_drive}));
}

FINE_NIF(duration_segment_drive_excess_nif, 0);

// Get the time warp (optionally with max_duration constraint)
int64_t
duration_segment_time_warp_nif([[maybe_unused]] ErlNifEnv *env,
                               fine::ResourcePtr<DurationSegmentResource> seg,
                               int64_t max_duration)
{
    return static_cast<int64_t>(seg->segment.timeWarp(Duration{max_duration}));
}

FINE_NIF(duration_segment_time_warp_nif, 0);

// Get start_early
int64_t
duration_segment_start_early_nif([[maybe_unused]] ErlNifEnv *env,
                                 fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.startEarly());
}

FINE_NIF(duration_segment_start_early_nif, 0);

// Get start_late
int64_t
duration_segment_start_late_nif([[maybe_unused]] ErlNifEnv *env,
                                fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.startLate());
}

FINE_NIF(duration_segment_start_late_nif, 0);

// Get end_early
int64_t
duration_segment_end_early_nif([[maybe_unused]] ErlNifEnv *env,
                               fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.endEarly());
}

FINE_NIF(duration_segment_end_early_nif, 0);

// Get end_late
int64_t
duration_segment_end_late_nif([[maybe_unused]] ErlNifEnv *env,
                              fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.endLate());
}

FINE_NIF(duration_segment_end_late_nif, 0);

// Get prev_end_late
int64_t duration_segment_prev_end_late_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.prevEndLate());
}

FINE_NIF(duration_segment_prev_end_late_nif, 0);

// Get release_time
int64_t duration_segment_release_time_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.releaseTime());
}

FINE_NIF(duration_segment_release_time_nif, 0);

// Get slack
int64_t
duration_segment_slack_nif([[maybe_unused]] ErlNifEnv *env,
                           fine::ResourcePtr<DurationSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.slack());
}

FINE_NIF(duration_segment_slack_nif, 0);

// Finalise at the back - returns new segment
fine::ResourcePtr<DurationSegmentResource> duration_segment_finalise_back_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DurationSegmentResource> seg)
{
    DurationSegment finalised = seg->segment.finaliseBack();
    return fine::make_resource<DurationSegmentResource>(finalised);
}

FINE_NIF(duration_segment_finalise_back_nif, 0);

// Finalise at the front - returns new segment
fine::ResourcePtr<DurationSegmentResource> duration_segment_finalise_front_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<DurationSegmentResource> seg)
{
    DurationSegment finalised = seg->segment.finaliseFront();
    return fine::make_resource<DurationSegmentResource>(finalised);
}

FINE_NIF(duration_segment_finalise_front_nif, 0);

// -----------------------------------------------------------------------------
// LoadSegment NIFs
// -----------------------------------------------------------------------------

// Create a LoadSegment from raw parameters
fine::ResourcePtr<LoadSegmentResource>
create_load_segment_nif([[maybe_unused]] ErlNifEnv *env,
                        int64_t delivery,
                        int64_t pickup,
                        int64_t load,
                        int64_t excess_load)
{
    LoadSegment seg{
        Load{delivery}, Load{pickup}, Load{load}, Load{excess_load}};
    return fine::make_resource<LoadSegmentResource>(seg);
}

FINE_NIF(create_load_segment_nif, 0);

// Static merge of two segments
fine::ResourcePtr<LoadSegmentResource>
load_segment_merge_nif([[maybe_unused]] ErlNifEnv *env,
                       fine::ResourcePtr<LoadSegmentResource> first,
                       fine::ResourcePtr<LoadSegmentResource> second)
{
    LoadSegment merged = LoadSegment::merge(first->segment, second->segment);
    return fine::make_resource<LoadSegmentResource>(merged);
}

FINE_NIF(load_segment_merge_nif, 0);

// Finalise the segment with a capacity
fine::ResourcePtr<LoadSegmentResource>
load_segment_finalise_nif([[maybe_unused]] ErlNifEnv *env,
                          fine::ResourcePtr<LoadSegmentResource> seg,
                          int64_t capacity)
{
    LoadSegment finalised = seg->segment.finalise(Load{capacity});
    return fine::make_resource<LoadSegmentResource>(finalised);
}

FINE_NIF(load_segment_finalise_nif, 0);

// Get delivery amount
int64_t load_segment_delivery_nif([[maybe_unused]] ErlNifEnv *env,
                                  fine::ResourcePtr<LoadSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.delivery());
}

FINE_NIF(load_segment_delivery_nif, 0);

// Get pickup amount
int64_t load_segment_pickup_nif([[maybe_unused]] ErlNifEnv *env,
                                fine::ResourcePtr<LoadSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.pickup());
}

FINE_NIF(load_segment_pickup_nif, 0);

// Get load
int64_t load_segment_load_nif([[maybe_unused]] ErlNifEnv *env,
                              fine::ResourcePtr<LoadSegmentResource> seg)
{
    return static_cast<int64_t>(seg->segment.load());
}

FINE_NIF(load_segment_load_nif, 0);

// Get excess load with capacity constraint
int64_t load_segment_excess_load_nif([[maybe_unused]] ErlNifEnv *env,
                                     fine::ResourcePtr<LoadSegmentResource> seg,
                                     int64_t capacity)
{
    return static_cast<int64_t>(seg->segment.excessLoad(Load{capacity}));
}

FINE_NIF(load_segment_excess_load_nif, 0);

// -----------------------------------------------------------------------------
// PerturbationManager NIFs
// -----------------------------------------------------------------------------

struct PerturbationManagerResource
{
    ex_vrp::search::PerturbationParams params;
    ex_vrp::search::PerturbationManager manager;

    PerturbationManagerResource(size_t min_perturbations,
                                size_t max_perturbations)
        : params(min_perturbations, max_perturbations), manager(params)
    {
    }
};

FINE_RESOURCE(PerturbationManagerResource);

// Create a PerturbationManager with given params
fine::ResourcePtr<PerturbationManagerResource>
create_perturbation_manager_nif([[maybe_unused]] ErlNifEnv *env,
                                int64_t min_perturbations,
                                int64_t max_perturbations)
{
    if (min_perturbations > max_perturbations)
    {
        throw std::invalid_argument(
            "min_perturbations must be <= max_perturbations.");
    }
    return fine::make_resource<PerturbationManagerResource>(
        static_cast<size_t>(min_perturbations),
        static_cast<size_t>(max_perturbations));
}

FINE_NIF(create_perturbation_manager_nif, 0);

// Get min_perturbations
int64_t perturbation_manager_min_perturbations_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<PerturbationManagerResource> pm)
{
    return static_cast<int64_t>(pm->params.minPerturbations);
}

FINE_NIF(perturbation_manager_min_perturbations_nif, 0);

// Get max_perturbations
int64_t perturbation_manager_max_perturbations_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<PerturbationManagerResource> pm)
{
    return static_cast<int64_t>(pm->params.maxPerturbations);
}

FINE_NIF(perturbation_manager_max_perturbations_nif, 0);

// Get num_perturbations
int64_t perturbation_manager_num_perturbations_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<PerturbationManagerResource> pm)
{
    return static_cast<int64_t>(pm->manager.numPerturbations());
}

FINE_NIF(perturbation_manager_num_perturbations_nif, 0);

// Shuffle to pick a new random number of perturbations
fine::ResourcePtr<PerturbationManagerResource> perturbation_manager_shuffle_nif(
    [[maybe_unused]] ErlNifEnv *env,
    fine::ResourcePtr<PerturbationManagerResource> pm,
    fine::ResourcePtr<RNGResource> rng)
{
    pm->manager.shuffle(rng->rng);
    return pm;
}

FINE_NIF(perturbation_manager_shuffle_nif, 0);

// -----------------------------------------------------------------------------
// Helper Function Implementations
// -----------------------------------------------------------------------------

// Get a number (double or int) as double
static bool get_number_as_double([[maybe_unused]] ErlNifEnv *env,
                                 ERL_NIF_TERM term,
                                 double *out)
{
    if (enif_get_double(env, term, out))
    {
        return true;
    }
    int64_t int_val;
    if (nif_get_int64(env, term, &int_val))
    {
        *out = static_cast<double>(int_val);
        return true;
    }
    return false;
}

// Prepare node for transfer to a new route.
// Must be called BEFORE adding node to new route.
// Returns true if ownership transfer from old route is needed.
static bool
prepare_node_transfer(fine::ResourcePtr<SearchRouteResource> &route_resource,
                      fine::ResourcePtr<SearchNodeResource> &node_resource)
{
    auto *target_data = route_resource->data.get();

    if (node_resource->owned)
    {
        // Standalone node - will transfer ownership after add
        return false;
    }

    if (node_resource->parentRoute
        && node_resource->parentRoute.get() != target_data)
    {
        // Node is from a different route - remove from old route first
        auto *old_route = node_resource->parentRoute->route.get();
        if (old_route && node_resource->node->route() == old_route)
        {
            old_route->remove(node_resource->node->idx());
        }
        return true;  // Ownership transfer needed
    }

    return false;  // Already in this route or no parent
}

// Complete node ownership transfer after adding to route.
static void
complete_node_transfer(fine::ResourcePtr<SearchRouteResource> &route_resource,
                       fine::ResourcePtr<SearchNodeResource> &node_resource,
                       bool transfer_from_old_route)
{
    if (node_resource->owned)
    {
        // Standalone node - transfer ownership to route
        route_resource->ownedNodes().push_back(
            std::unique_ptr<search::Route::Node>(node_resource->node));
        node_resource->owned = false;
    }
    else if (transfer_from_old_route && node_resource->parentRoute)
    {
        // Move ownership from old route's ownedNodes to new
        auto &old_nodes = node_resource->parentRoute->ownedNodes;
        for (auto it = old_nodes.begin(); it != old_nodes.end(); ++it)
        {
            if (it->get() == node_resource->node)
            {
                route_resource->ownedNodes().push_back(std::move(*it));
                old_nodes.erase(it);
                break;
            }
        }
    }

    // Update parent reference
    node_resource->parentRoute = route_resource->data;
}

// Core implementation for reconciling node ownership after route operations.
// After PyVRP operations move nodes between routes, this ensures our ownedNodes
// vectors match what's actually in each route's PyVRP node list.
static void reconcile_route_ownership_impl(
    search::Route *route1,
    search::Route *route2,
    std::vector<std::unique_ptr<search::Route::Node>> &owned1,
    std::vector<std::unique_ptr<search::Route::Node>> &owned2)
{
    // Build sets of which nodes are in which PyVRP route (excluding depots)
    std::set<search::Route::Node *> in_route1, in_route2;
    for (size_t i = 1; i < route1->size() - 1; ++i)
    {
        auto *node = (*route1)[i];
        if (!node->isDepot())
        {
            in_route1.insert(node);
        }
    }
    for (size_t i = 1; i < route2->size() - 1; ++i)
    {
        auto *node = (*route2)[i];
        if (!node->isDepot())
        {
            in_route2.insert(node);
        }
    }

    // Find and collect nodes that need to move between ownership vectors
    std::vector<std::unique_ptr<search::Route::Node>> to_move_to_2;
    for (auto it = owned1.begin(); it != owned1.end();)
    {
        if (in_route2.count(it->get()) > 0)
        {
            to_move_to_2.push_back(std::move(*it));
            it = owned1.erase(it);
        }
        else
        {
            ++it;
        }
    }

    std::vector<std::unique_ptr<search::Route::Node>> to_move_to_1;
    for (auto it = owned2.begin(); it != owned2.end();)
    {
        if (in_route1.count(it->get()) > 0)
        {
            to_move_to_1.push_back(std::move(*it));
            it = owned2.erase(it);
        }
        else
        {
            ++it;
        }
    }

    // Transfer ownership
    for (auto &node : to_move_to_2)
    {
        owned2.push_back(std::move(node));
    }
    for (auto &node : to_move_to_1)
    {
        owned1.push_back(std::move(node));
    }
}

// Overload for route-based operations (SwapRoutes)
static void reconcile_route_ownership(
    fine::ResourcePtr<SearchRouteResource> &route1_resource,
    fine::ResourcePtr<SearchRouteResource> &route2_resource)
{
    reconcile_route_ownership_impl(route1_resource->route(),
                                   route2_resource->route(),
                                   route1_resource->ownedNodes(),
                                   route2_resource->ownedNodes());
}

// Overload for node-based operations (Exchange, SwapTails)
static void
reconcile_route_ownership(std::shared_ptr<SearchRouteData> &route1_data,
                          std::shared_ptr<SearchRouteData> &route2_data)
{
    if (!route1_data || !route2_data)
        return;
    reconcile_route_ownership_impl(route1_data->route.get(),
                                   route2_data->route.get(),
                                   route1_data->ownedNodes,
                                   route2_data->ownedNodes);
}

// -----------------------------------------------------------------------------
// Module Initialization
// -----------------------------------------------------------------------------

FINE_INIT("Elixir.ExVrp.Native");
