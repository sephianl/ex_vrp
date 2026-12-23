defmodule ExVrp.Native do
  @moduledoc false

  @typedoc """
  Opaque accepted-input type for `create_problem_data/1`.

  Declared locally to avoid a `ExVrp.Native -> ExVrp.Model` compile-time edge;
  callers pass `%ExVrp.Model{}` structs in practice.
  """
  @type model_input :: struct()

  @typedoc """
  Opaque accepted-input type for one vehicle's visits in
  `create_solution_from_routes_with_types/2`.

  Declared locally to avoid a `ExVrp.Native -> ExVrp.Solution` edge; callers
  pass `t:ExVrp.Solution.warm_start_visits/0` in practice.
  """
  @type warm_start_visits :: list() | {:trips, list()}

  # NIF stubs call :erlang.nif_error/1 which Dialyzer infers as no_return().
  # The @nifs attribute generates nif_start primops in Core Erlang, but Dialyzer's
  # constraint solver still fails for complex NIF modules. Suppress until fixed in OTP.
  @dialyzer :no_return
  @nifs [
    # ProblemData
    create_problem_data: 1,
    # Solution
    solution_distance: 1,
    solution_duration: 1,
    solution_routes: 1,
    solution_trips: 1,
    solution_is_feasible: 1,
    solution_is_group_feasible: 1,
    solution_num_same_vehicle_violations: 1,
    solution_num_exclusive_violations: 1,
    solution_is_complete: 1,
    solution_num_routes: 1,
    solution_num_clients: 1,
    solution_unassigned: 1,
    # CostEvaluator
    create_cost_evaluator_nif: 1,
    solution_penalised_cost: 2,
    solution_cost: 2,
    # Random Solution
    create_random_solution_nif: 2,
    create_solution_from_routes_nif: 2,
    create_solution_from_routes_with_types_nif: 2,
    # ProblemData queries
    problem_data_num_load_dims: 1,
    problem_data_num_clients: 1,
    problem_data_break_clients: 1,
    problem_data_rest_clients: 1,
    problem_data_num_depots: 1,
    problem_data_num_locations: 1,
    problem_data_num_vehicle_types: 1,
    problem_data_num_vehicles: 1,
    problem_data_has_time_windows_nif: 1,
    problem_data_num_profiles_nif: 1,
    matrix_binary_max_nif: 1,
    # ProblemData extraction
    problem_data_clients_nif: 1,
    problem_data_distance_matrix_nif: 2,
    problem_data_duration_matrix_nif: 2,
    problem_data_vehicle_types_nif: 1,
    problem_data_mean_edge_measures: 1,
    problem_data_groups_nif: 1,
    build_neighbours_nif: 1,
    # LocalSearch (stateless)
    local_search_nif: 4,
    local_search_search_only_nif: 4,
    local_search_with_operators_nif: 4,
    local_search_stats_nif: 4,
    # LocalSearch (persistent resource)
    create_local_search_nif: 2,
    local_search_run_nif: 5,
    local_search_search_run_nif: 4,
    # Route stats via Solution
    solution_route_distance: 2,
    solution_route_duration: 2,
    solution_route_delivery: 2,
    solution_route_pickup: 2,
    solution_route_is_feasible: 2,
    solution_route_excess_load: 2,
    solution_route_time_warp: 2,
    solution_route_excess_distance: 2,
    solution_route_overtime: 2,
    solution_route_drive_excess: 2,
    solution_route_clock_excess: 2,
    solution_route_work_clock_excess: 2,
    solution_route_duty_excess: 2,
    solution_route_has_excess_load: 2,
    solution_route_has_time_warp: 2,
    solution_route_has_excess_distance: 2,
    solution_route_vehicle_type: 2,
    solution_route_start_depot: 2,
    solution_route_end_depot: 2,
    solution_route_num_trips: 2,
    solution_route_start_time: 2,
    solution_route_end_time: 2,
    solution_route_slack: 2,
    solution_route_service_duration: 2,
    solution_route_travel_duration: 2,
    solution_route_wait_duration: 2,
    solution_route_distance_cost: 2,
    solution_route_duration_cost: 2,
    solution_route_reload_cost: 2,
    solution_route_prizes: 2,
    solution_route_visits: 2,
    solution_route_schedule: 2,
    solution_route_breaks: 2,
    solution_fixed_vehicle_cost: 1,
    solution_penalty_cost: 1,
    solution_lock_cost: 1,
    solution_num_forbidden_visits: 1,
    solution_num_pickups_without_delivery: 1,
    # search::Route NIFs
    create_search_route_nif: 3,
    search_route_idx_nif: 1,
    search_route_vehicle_type_nif: 1,
    search_route_num_clients_nif: 1,
    search_route_num_depots_nif: 1,
    search_route_num_trips_nif: 1,
    search_route_max_trips_nif: 1,
    search_route_size_nif: 1,
    search_route_empty_nif: 1,
    search_route_is_feasible_nif: 1,
    search_route_has_excess_load_nif: 1,
    search_route_has_excess_distance_nif: 1,
    search_route_has_time_warp_nif: 1,
    search_route_distance_nif: 1,
    search_route_duration_nif: 1,
    search_route_time_warp_nif: 1,
    search_route_timeline_time_warp_nif: 1,
    search_route_virtual_breaks_nif: 1,
    search_route_overtime_nif: 1,
    search_route_excess_distance_nif: 1,
    search_route_load_nif: 1,
    search_route_excess_load_nif: 1,
    search_route_capacity_nif: 1,
    search_route_start_depot_nif: 1,
    search_route_end_depot_nif: 1,
    search_route_fixed_vehicle_cost_nif: 1,
    search_route_distance_cost_nif: 1,
    search_route_duration_cost_nif: 1,
    search_route_unit_distance_cost_nif: 1,
    search_route_unit_duration_cost_nif: 1,
    search_route_profile_nif: 1,
    search_route_get_node_nif: 2,
    search_route_append_nif: 2,
    search_route_insert_nif: 3,
    search_route_remove_nif: 2,
    search_route_clear_nif: 1,
    search_route_update_nif: 1,
    search_route_swap_nif: 2,
    search_route_shift_duration_nif: 1,
    search_route_max_duration_nif: 1,
    search_route_overtime_start_nif: 1,
    search_route_unit_overtime_cost_nif: 1,
    search_route_has_distance_cost_nif: 1,
    search_route_has_duration_cost_nif: 1,
    search_route_dist_between_nif: 4,
    search_route_dist_at_nif: 3,
    search_route_dist_before_nif: 2,
    search_route_dist_after_nif: 2,
    make_search_route_nif: 4,
    # search::Route::Node NIFs
    create_search_node_nif: 2,
    search_node_client_nif: 1,
    search_node_idx_nif: 1,
    search_node_trip_nif: 1,
    search_node_is_depot_nif: 1,
    search_node_is_start_depot_nif: 1,
    search_node_is_end_depot_nif: 1,
    search_node_is_reload_depot_nif: 1,
    search_node_has_route_nif: 1,
    # Exchange operators
    create_exchange10_nif: 1,
    create_exchange11_nif: 1,
    create_exchange20_nif: 1,
    create_exchange21_nif: 1,
    create_exchange22_nif: 1,
    create_exchange30_nif: 1,
    create_exchange31_nif: 1,
    create_exchange32_nif: 1,
    create_exchange33_nif: 1,
    exchange10_evaluate_nif: 4,
    exchange10_apply_nif: 3,
    exchange11_evaluate_nif: 4,
    exchange11_apply_nif: 3,
    exchange20_evaluate_nif: 4,
    exchange20_apply_nif: 3,
    exchange21_evaluate_nif: 4,
    exchange21_apply_nif: 3,
    exchange22_evaluate_nif: 4,
    exchange22_apply_nif: 3,
    exchange30_evaluate_nif: 4,
    exchange30_apply_nif: 3,
    exchange31_evaluate_nif: 4,
    exchange31_apply_nif: 3,
    exchange32_evaluate_nif: 4,
    exchange32_apply_nif: 3,
    exchange33_evaluate_nif: 4,
    exchange33_apply_nif: 3,
    # Route operators
    create_swap_routes_nif: 1,
    swap_routes_evaluate_nif: 4,
    swap_routes_apply_nif: 3,
    create_swap_tails_nif: 1,
    create_relocate_with_depot_nif: 1,
    swap_tails_evaluate_nif: 4,
    swap_tails_apply_nif: 3,
    relocate_with_depot_evaluate_nif: 4,
    relocate_with_depot_apply_nif: 3,
    relocate_with_depot_supports_nif: 1,
    # Primitive cost functions
    insert_cost_nif: 4,
    insert_trip_cost_nif: 6,
    remove_cost_nif: 3,
    inplace_cost_nif: 4,
    # RNG
    create_rng_from_seed_nif: 1,
    create_rng_from_state_nif: 1,
    rng_min_nif: 0,
    rng_max_nif: 0,
    rng_call_nif: 1,
    rng_rand_nif: 1,
    rng_randint_nif: 2,
    rng_state_nif: 1,
    # DynamicBitset
    create_dynamic_bitset_nif: 1,
    dynamic_bitset_len_nif: 1,
    dynamic_bitset_get_nif: 2,
    dynamic_bitset_set_bit_nif: 3,
    dynamic_bitset_all_nif: 1,
    dynamic_bitset_any_nif: 1,
    dynamic_bitset_none_nif: 1,
    dynamic_bitset_count_nif: 1,
    dynamic_bitset_set_all_nif: 1,
    dynamic_bitset_reset_all_nif: 1,
    dynamic_bitset_or_nif: 2,
    dynamic_bitset_and_nif: 2,
    dynamic_bitset_xor_nif: 2,
    dynamic_bitset_not_nif: 1,
    dynamic_bitset_eq_nif: 2,
    # DurationSegment
    create_duration_segment_nif: 8,
    duration_segment_merge_nif: 3,
    duration_segment_duration_nif: 1,
    duration_segment_drive_nif: 1,
    duration_segment_drive_excess_nif: 2,
    duration_segment_time_warp_nif: 2,
    # DriveClock (test-only)
    drive_clock_fold_nif: 3,
    drive_clock_fold_split_nif: 4,
    drive_clock_brute_nif: 3,
    # DutySegment (test-only)
    duty_segment_cost_nif: 4,
    duration_segment_start_early_nif: 1,
    duration_segment_start_late_nif: 1,
    duration_segment_end_early_nif: 1,
    duration_segment_end_late_nif: 1,
    duration_segment_prev_end_late_nif: 1,
    duration_segment_release_time_nif: 1,
    duration_segment_slack_nif: 1,
    duration_segment_finalise_back_nif: 1,
    duration_segment_finalise_front_nif: 1,
    # LoadSegment
    create_load_segment_nif: 4,
    load_segment_merge_nif: 2,
    load_segment_finalise_nif: 2,
    load_segment_delivery_nif: 1,
    load_segment_pickup_nif: 1,
    load_segment_load_nif: 1,
    load_segment_excess_load_nif: 2,
    # PerturbationManager
    create_perturbation_manager_nif: 2,
    perturbation_manager_min_perturbations_nif: 1,
    perturbation_manager_max_perturbations_nif: 1,
    perturbation_manager_num_perturbations_nif: 1,
    perturbation_manager_shuffle_nif: 2
  ]

  @on_load :load_nif

  @doc false
  def load_nif do
    path = :filename.join(:code.priv_dir(:ex_vrp), ~c"ex_vrp_nif")

    case :erlang.load_nif(path, 0) do
      :ok -> :ok
      {:error, {:reload, _message}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # ---------------------------------------------------------------------------
  # ProblemData
  # ---------------------------------------------------------------------------

  @doc """
  Creates a ProblemData resource from a Model.
  """
  @spec create_problem_data(model_input()) :: {:ok, reference()} | {:error, term()}
  def create_problem_data(_model), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  The largest cell of a binary matrix of little-endian int64s, or 0 for an empty one.
  """
  @spec matrix_binary_max_nif(binary()) :: integer()
  def matrix_binary_max_nif(_matrix), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Solution
  # ---------------------------------------------------------------------------

  @spec solution_distance(reference()) :: non_neg_integer()
  def solution_distance(_solution), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_duration(reference()) :: non_neg_integer()
  def solution_duration(_solution), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_routes(reference()) :: [[non_neg_integer()]]
  def solution_routes(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Per route, its trips: the depot each trip starts from and the clients it visits.

  `solution_routes/1` reports a route's clients without its trip boundaries; this keeps them. The
  shape is not the one a `{:trips, ...}` warm start takes back: each trip's key is `start_depot`,
  not `reload_depot`, and the first trip's `start_depot` is the vehicle type's actual start depot
  rather than `nil`. `ExVrp.Solution.warm_start/1` does that conversion.

  Unlike every other listing, this keeps break clients, so a rebuild from it keeps the breaks.
  """
  @spec solution_trips(reference()) :: [[%{start_depot: non_neg_integer(), clients: [non_neg_integer()]}]]
  def solution_trips(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_is_feasible(reference()) :: boolean()
  def solution_is_feasible(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_is_group_feasible(reference()) :: boolean()
  def solution_is_group_feasible(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_num_same_vehicle_violations(reference()) :: non_neg_integer()
  def solution_num_same_vehicle_violations(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_num_exclusive_violations(reference()) :: non_neg_integer()
  def solution_num_exclusive_violations(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_is_complete(reference()) :: boolean()
  def solution_is_complete(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_num_routes(reference()) :: non_neg_integer()
  def solution_num_routes(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_num_clients(reference()) :: non_neg_integer()
  def solution_num_clients(_solution_ref), do: :erlang.nif_error(:nif_not_loaded)

  @spec solution_unassigned(reference()) :: [non_neg_integer()]
  def solution_unassigned(_solution), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # CostEvaluator
  # ---------------------------------------------------------------------------

  @doc """
  Creates a CostEvaluator with penalty parameters.

  ## Options

  - `:load_penalties` - List of penalties for each load dimension (required)
  - `:tw_penalty` - Time window violation penalty (required)
  - `:dist_penalty` - Distance constraint violation penalty (required)
  """
  @spec create_cost_evaluator(keyword()) :: {:ok, reference()} | {:error, term()}
  def create_cost_evaluator(opts) when is_list(opts) do
    create_cost_evaluator_nif(Map.new(opts))
  end

  def create_cost_evaluator(opts) when is_map(opts) do
    create_cost_evaluator_nif(opts)
  end

  defp create_cost_evaluator_nif(_opts), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Computes the penalised cost of a solution (feasible or infeasible).
  """
  @spec solution_penalised_cost(reference(), reference()) :: non_neg_integer()
  def solution_penalised_cost(_solution, _cost_evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Computes the cost of a feasible solution. Returns max integer for infeasible.
  """
  @spec solution_cost(reference(), reference()) :: non_neg_integer() | :infinity
  def solution_cost(_solution, _cost_evaluator), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Random Solution
  # ---------------------------------------------------------------------------

  @doc """
  Creates a random solution for the given problem data.
  """
  @spec create_random_solution(reference(), keyword()) :: {:ok, reference()} | {:error, term()}
  def create_random_solution(problem_data, opts) when is_list(opts) do
    create_random_solution_nif(problem_data, Map.new(opts))
  end

  def create_random_solution(problem_data, opts) when is_map(opts) do
    create_random_solution_nif(problem_data, opts)
  end

  defp create_random_solution_nif(_problem_data, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Creates a solution from explicit routes.

  Routes is a list of lists of client IDs (integers).
  Client IDs are 1-indexed (depot is 0, clients start at 1).
  """
  @spec create_solution_from_routes(reference(), [[non_neg_integer()]]) ::
          {:ok, reference()} | {:error, term()}
  def create_solution_from_routes(problem_data, routes) do
    create_solution_from_routes_nif(problem_data, routes)
  end

  defp create_solution_from_routes_nif(_problem_data, _routes), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Creates a solution from explicit routes with vehicle types.

  Routes is a list of `{vehicle_type, visits}` 2-tuples. Each route is
  constructed with the given vehicle type, allowing warm-starting heterogeneous-fleet
  problems where `create_solution_from_routes/2` (which assigns all routes to vehicle
  type 0) is insufficient.

  `visits` is either a flat list of client IDs, which is a single trip, or
  `{:trips, [%{reload_depot: depot_idx | nil, clients: [client_id, ...]}, ...]}`: the
  first trip's `reload_depot` is `nil` (it starts at the vehicle type's start depot),
  and each later trip names the reload depot it starts from.

  Inputs are bounds-checked before constructing the underlying C++ solution:

  - Raises `ArgumentError` if `vehicle_type` is not in `[0, num_vehicle_types)`.
  - Raises `ArgumentError` if `client_id` is not in `[num_depots, num_locations)`
    (i.e. references a depot or a non-existent location).
  - Raises `ArgumentError` if a trip's `reload_depot` is not one of the vehicle
    type's `reload_depots`, if the first trip names one, or if there are more
    trips than the vehicle type's `max_reloads + 1`.
  - Raises `RuntimeError` for PyVRP-level structural violations such as
    duplicate clients across or within routes, or more routes than
    `num_available` for a vehicle type.

  Capacity overloads and time-window violations are *not* errors — the returned
  solution is simply marked infeasible. Use this as a warm-start; the solver
  will repair it via penalties.
  """
  @spec create_solution_from_routes_with_types(
          reference(),
          [{non_neg_integer(), warm_start_visits()}]
        ) :: {:ok, reference()} | {:error, term()}
  def create_solution_from_routes_with_types(problem_data, routes) do
    create_solution_from_routes_with_types_nif(problem_data, routes)
  end

  defp create_solution_from_routes_with_types_nif(_problem_data, _routes), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of load dimensions from ProblemData.
  """
  @spec problem_data_num_load_dims(reference()) :: non_neg_integer()
  def problem_data_num_load_dims(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of clients from ProblemData, the model's pool of break clients included
  (see `problem_data_break_clients/1`). A solution's `num_clients` leaves breaks out.
  """
  @spec problem_data_num_clients(reference()) :: non_neg_integer()
  def problem_data_num_clients(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  The location indices of the break clients `ExVrp.Model` adds, in order. Rest clients are left
  out (see `problem_data_rest_clients/1`).
  """
  @spec problem_data_break_clients(reference()) :: [non_neg_integer()]
  def problem_data_break_clients(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  The location indices of the rest clients, in order: break clients that last the rest duration.
  """
  @spec problem_data_rest_clients(reference()) :: [non_neg_integer()]
  def problem_data_rest_clients(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of depots from ProblemData.
  """
  @spec problem_data_num_depots(reference()) :: non_neg_integer()
  def problem_data_num_depots(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the total number of locations (depots + clients) from ProblemData.
  """
  @spec problem_data_num_locations(reference()) :: non_neg_integer()
  def problem_data_num_locations(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of vehicle types from ProblemData.
  """
  @spec problem_data_num_vehicle_types(reference()) :: non_neg_integer()
  def problem_data_num_vehicle_types(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the total number of vehicles (sum of all vehicle types) from ProblemData.
  """
  @spec problem_data_num_vehicles(reference()) :: non_neg_integer()
  def problem_data_num_vehicles(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Checks if the problem data has time windows (any non-default TW on clients/depots).
  """
  @spec problem_data_has_time_windows_nif(reference()) :: boolean()
  def problem_data_has_time_windows_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of profiles (distance/duration matrix sets).
  """
  @spec problem_data_num_profiles_nif(reference()) :: non_neg_integer()
  def problem_data_num_profiles_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # ProblemData - Data Extraction for Neighbourhood Computation
  # ---------------------------------------------------------------------------

  @doc """
  Gets all client data for neighbourhood computation.
  Returns list of {tw_early, tw_late, service_duration, prize, is_break} tuples.
  """
  @spec problem_data_clients_nif(reference()) ::
          [{integer(), integer(), integer(), integer(), boolean()}]
  def problem_data_clients_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the distance matrix for a specific profile.
  Returns a nested list of integers.
  """
  @spec problem_data_distance_matrix_nif(reference(), integer()) :: [[integer()]]
  def problem_data_distance_matrix_nif(_problem_data, _profile), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the duration matrix for a specific profile.
  Returns a nested list of integers.
  """
  @spec problem_data_duration_matrix_nif(reference(), integer()) :: [[integer()]]
  def problem_data_duration_matrix_nif(_problem_data, _profile), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets vehicle type cost info for neighbourhood computation.
  Returns list of {unit_distance_cost, unit_duration_cost, profile} tuples.
  """
  @spec problem_data_vehicle_types_nif(reference()) ::
          [{integer(), integer(), integer()}]
  def problem_data_vehicle_types_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Mean over all location pairs, the diagonal included, of the cheapest edge cost any vehicle
  type's `{unit_distance_cost, unit_duration_cost, profile}` gives it, of its shortest distance
  over all profiles, and of its shortest duration over all profiles. What
  `ExVrp.PenaltyManager.init_from/2` scales its first penalties by.
  """
  @spec problem_data_mean_edge_measures(reference()) :: {float(), float(), float()}
  def problem_data_mean_edge_measures(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets client groups for neighbourhood computation.
  Returns list of {[client_location_indices], mutually_exclusive} tuples.
  """
  @spec problem_data_groups_nif(reference()) :: [{[integer()], boolean()}]
  def problem_data_groups_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  The neighbourhood local search uses, one list of nearby clients per location.
  """
  @spec build_neighbours_nif(reference()) :: [[non_neg_integer()]]
  def build_neighbours_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # LocalSearch
  # ---------------------------------------------------------------------------

  @doc """
  Performs local search on a solution.

  ## Options

  - `:exhaustive` - Whether to run exhaustive search (default: false)
  """
  @spec local_search(reference(), reference(), reference(), keyword()) ::
          {:ok, reference()} | {:error, term()}
  def local_search(solution, problem_data, cost_evaluator, opts \\ [])

  def local_search(solution, problem_data, cost_evaluator, opts) when is_list(opts) do
    local_search_nif(solution, problem_data, cost_evaluator, Map.new(opts))
  end

  def local_search(solution, problem_data, cost_evaluator, opts) when is_map(opts) do
    local_search_nif(solution, problem_data, cost_evaluator, opts)
  end

  defp local_search_nif(_solution, _problem_data, _cost_evaluator, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Performs search-only local search (no perturbation).

  This matches PyVRP's `ls.search()` method which is used for the initial solution.
  Unlike `local_search/4` (which calls operator() with perturbation), this calls
  the search() method directly after shuffling.

  Used by Solver.solve/2 to create the initial solution:
  PyVRP: init = ls.search(Solution(data, []), pm.max_cost_evaluator())

  ## Options

  - `:seed` - Random seed for shuffling (default: 42)
  """
  @spec local_search_search_only(reference(), reference(), reference(), keyword()) ::
          {:ok, reference()} | {:error, term()}
  def local_search_search_only(solution, problem_data, cost_evaluator, opts \\ [])

  def local_search_search_only(solution, problem_data, cost_evaluator, opts) when is_list(opts) do
    local_search_search_only_nif(solution, problem_data, cost_evaluator, Map.new(opts))
  end

  def local_search_search_only(solution, problem_data, cost_evaluator, opts) when is_map(opts) do
    local_search_search_only_nif(solution, problem_data, cost_evaluator, opts)
  end

  defp local_search_search_only_nif(_solution, _problem_data, _cost_evaluator, _opts),
    do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Configurable LocalSearch with specific operators
  # ---------------------------------------------------------------------------

  @doc """
  Performs local search with specific operators.

  ## Options

  - `:node_operators` - List of operator names (atoms):
    - `:exchange10` / `:relocate` - Relocate a single node
    - `:exchange11` / `:swap11` - Swap two nodes
    - `:exchange20` / `:relocate2` - Relocate two consecutive nodes
    - `:exchange21` / `:swap21` - Exchange 2 nodes for 1
    - `:exchange22` / `:swap22` - Exchange 2 nodes for 2
    - `:exchange30` / `:relocate3` - Relocate three consecutive nodes
    - `:exchange31` / `:swap31` - Exchange 3 nodes for 1
    - `:exchange32` / `:swap32` - Exchange 3 nodes for 2
    - `:exchange33` / `:swap33` - Exchange 3 nodes for 3
    - `:swap_tails` - Swap route tails
    - `:relocate_with_depot` - Relocate with depot reload (multi-trip)
    - `:relocate_shipment` - Move a shipment's pickup and delivery to another route

  - `:route_operators` - List of route operator names:
    - `:swap_routes` - Swap entire routes

  - `:exhaustive` - Whether to run exhaustive search (default: false)
  """
  @spec local_search_with_operators(reference(), reference(), reference(), keyword()) ::
          {:ok, reference()} | {:error, term()}
  def local_search_with_operators(solution, problem_data, cost_evaluator, opts \\ [])

  def local_search_with_operators(solution, problem_data, cost_evaluator, opts) when is_list(opts) do
    local_search_with_operators_nif(solution, problem_data, cost_evaluator, Map.new(opts))
  end

  def local_search_with_operators(solution, problem_data, cost_evaluator, opts) when is_map(opts) do
    local_search_with_operators_nif(solution, problem_data, cost_evaluator, opts)
  end

  defp local_search_with_operators_nif(_solution, _problem_data, _cost_evaluator, _opts),
    do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Performs local search and returns operator statistics.

  Returns a map with:
  - `:local_search` - Map with `:num_moves`, `:num_improving`, `:num_updates`
  - `:operators` - List of maps with `:name`, `:num_evaluations`, `:num_applications`

  Same options as `local_search_with_operators/4`.
  """
  @spec local_search_stats(reference(), reference(), reference(), keyword()) :: map()
  def local_search_stats(solution, problem_data, cost_evaluator, opts \\ [])

  def local_search_stats(solution, problem_data, cost_evaluator, opts) when is_list(opts) do
    local_search_stats_nif(solution, problem_data, cost_evaluator, Map.new(opts))
  end

  def local_search_stats(solution, problem_data, cost_evaluator, opts) when is_map(opts) do
    local_search_stats_nif(solution, problem_data, cost_evaluator, opts)
  end

  defp local_search_stats_nif(_solution, _problem_data, _cost_evaluator, _opts), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Persistent LocalSearch Resource
  # ---------------------------------------------------------------------------

  @doc """
  Creates a persistent LocalSearch resource.

  This pre-computes neighbours (O(n²)) and creates all operators once.
  The resource can be reused across iterations for significant speedup.

  The seed initializes the RNG which is stored and reused across all calls,
  matching PyVRP's behavior where one RNG is created at algorithm start.

  ## Parameters

  - `problem_data` - Reference to the problem data
  - `seed` - Random seed for the RNG

  ## Returns

  Reference to the LocalSearch resource.
  """
  @spec create_local_search(reference(), integer()) :: reference()
  def create_local_search(problem_data, seed) do
    create_local_search_nif(problem_data, seed)
  end

  defp create_local_search_nif(_problem_data, _seed), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Runs local search using a persistent LocalSearch resource.

  This avoids recreating neighbours and operators on each call.
  Equivalent to Python's `ls(solution, cost_eval)` (with perturbation).

  Uses the stored RNG which advances across calls (matching PyVRP).

  ## Parameters

  - `local_search` - Reference to LocalSearch resource from `create_local_search/2`
  - `solution` - Reference to the current solution
  - `cost_evaluator` - Reference to the cost evaluator

  ## Returns

  `{:ok, improved_solution}` or `{:error, reason}`
  """
  @spec local_search_run(reference(), reference(), reference(), non_neg_integer(), boolean()) ::
          {:ok, reference()} | {:error, term()}
  def local_search_run(local_search, solution, cost_evaluator, timeout_ms \\ 0, exhaustive \\ false) do
    local_search_run_nif(local_search, solution, cost_evaluator, timeout_ms, exhaustive)
  end

  defp local_search_run_nif(_local_search, _solution, _cost_evaluator, _timeout_ms, _exhaustive),
    do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Runs search-only (no perturbation) using a persistent LocalSearch resource.

  Used for initial solution construction.
  Equivalent to Python's `ls.search(solution, cost_eval)`.

  Uses the stored RNG which advances across calls (matching PyVRP).

  ## Parameters

  - `local_search` - Reference to LocalSearch resource from `create_local_search/2`
  - `solution` - Reference to the current solution
  - `cost_evaluator` - Reference to the cost evaluator

  ## Returns

  `{:ok, improved_solution}` or `{:error, reason}`
  """
  @spec local_search_search_run(reference(), reference(), reference(), non_neg_integer()) ::
          {:ok, reference()} | {:error, term()}
  def local_search_search_run(local_search, solution, cost_evaluator, timeout_ms \\ 0) do
    local_search_search_run_nif(local_search, solution, cost_evaluator, timeout_ms)
  end

  defp local_search_search_run_nif(_local_search, _solution, _cost_evaluator, _timeout_ms),
    do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Route - via Solution reference + route index
  # ---------------------------------------------------------------------------

  @doc """
  Gets the distance of a specific route in a solution.
  """
  @spec solution_route_distance(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_distance(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the duration of a specific route in a solution.
  """
  @spec solution_route_duration(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_duration(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the delivery load of a specific route in a solution.
  """
  @spec solution_route_delivery(reference(), non_neg_integer()) :: [non_neg_integer()]
  def solution_route_delivery(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the pickup load of a specific route in a solution.
  """
  @spec solution_route_pickup(reference(), non_neg_integer()) :: [non_neg_integer()]
  def solution_route_pickup(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Checks if a specific route in a solution is feasible.
  """
  @spec solution_route_is_feasible(reference(), non_neg_integer()) :: boolean()
  def solution_route_is_feasible(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets excess load of a specific route (per dimension).
  """
  @spec solution_route_excess_load(reference(), non_neg_integer()) :: [non_neg_integer()]
  def solution_route_excess_load(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets time warp of a specific route.
  """
  @spec solution_route_time_warp(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_time_warp(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets excess distance of a specific route.
  """
  @spec solution_route_excess_distance(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_excess_distance(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets overtime of a specific route.
  """
  @spec solution_route_overtime(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_overtime(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets drive excess (travel past `:max_drive`) of a specific route.
  """
  @spec solution_route_drive_excess(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_drive_excess(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets drive clock excess (travel past `:max_drive_between_breaks`) of a
  specific route.
  """
  @spec solution_route_clock_excess(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_clock_excess(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets working-time clock excess (work past `:max_work_between_breaks`) of a
  specific route.
  """
  @spec solution_route_work_clock_excess(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_work_clock_excess(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets duty excess (duty past `duty_rule.max_duty` plus driving past `duty_rule.max_drive`, over
  the duty periods between rests) of a specific route.
  """
  @spec solution_route_duty_excess(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_duty_excess(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Checks if a specific route has excess load.
  """
  @spec solution_route_has_excess_load(reference(), non_neg_integer()) :: boolean()
  def solution_route_has_excess_load(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Checks if a specific route has time warp.
  """
  @spec solution_route_has_time_warp(reference(), non_neg_integer()) :: boolean()
  def solution_route_has_time_warp(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Checks if a specific route has excess distance.
  """
  @spec solution_route_has_excess_distance(reference(), non_neg_integer()) :: boolean()
  def solution_route_has_excess_distance(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the vehicle type of a specific route.
  """
  @spec solution_route_vehicle_type(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_vehicle_type(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the start depot of a specific route.
  """
  @spec solution_route_start_depot(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_start_depot(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the end depot of a specific route.
  """
  @spec solution_route_end_depot(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_end_depot(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of trips in a specific route.
  """
  @spec solution_route_num_trips(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_num_trips(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the start time of a specific route.
  """
  @spec solution_route_start_time(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_start_time(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the end time of a specific route.
  """
  @spec solution_route_end_time(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_end_time(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the slack time of a specific route.
  """
  @spec solution_route_slack(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_slack(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the service duration of a specific route.
  """
  @spec solution_route_service_duration(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_service_duration(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the travel duration of a specific route.
  """
  @spec solution_route_travel_duration(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_travel_duration(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the wait duration of a specific route.
  """
  @spec solution_route_wait_duration(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_wait_duration(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the distance cost of a specific route.
  """
  @spec solution_route_distance_cost(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_distance_cost(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the duration cost of a specific route.
  """
  @spec solution_route_duration_cost(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_duration_cost(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the reload cost of a specific route.
  """
  @spec solution_route_reload_cost(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_reload_cost(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the prizes collected on a specific route.
  """
  @spec solution_route_prizes(reference(), non_neg_integer()) :: non_neg_integer()
  def solution_route_prizes(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the visits (client indices) of a specific route.
  """
  @spec solution_route_visits(reference(), non_neg_integer()) :: [non_neg_integer()]
  def solution_route_visits(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Returns the schedule of a route as a list of ScheduledVisit tuples.

  Each tuple contains: {location, trip, start_service, end_service, wait_duration, time_warp}
  """
  @spec solution_route_schedule(reference(), non_neg_integer()) ::
          [
            {non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(),
             non_neg_integer()}
          ]
  def solution_route_schedule(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Returns the breaks of a route, which its schedule leaves out.

  Each tuple contains: {visits_before, trip, start_service, end_service, rest?}
  """
  @spec solution_route_breaks(reference(), non_neg_integer()) ::
          [{non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(), boolean()}]
  def solution_route_breaks(_solution, _route_idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Returns the total fixed vehicle cost of the solution.
  """
  @spec solution_fixed_vehicle_cost(reference()) :: non_neg_integer()
  def solution_fixed_vehicle_cost(_solution), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the solution's total penalty cost.
  """
  @spec solution_penalty_cost(reference()) :: integer()
  def solution_penalty_cost(_solution), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the vehicle-lock share of the solution's penalty cost.
  """
  @spec solution_lock_cost(reference()) :: non_neg_integer()
  def solution_lock_cost(_solution), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of visits the visiting route's own profile forbids.
  """
  @spec solution_num_forbidden_visits(reference()) :: non_neg_integer()
  def solution_num_forbidden_visits(_solution), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Gets the number of shipments whose pickup is visited but not their delivery.
  """
  @spec solution_num_pickups_without_delivery(reference()) :: non_neg_integer()
  def solution_num_pickups_without_delivery(_solution), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # search::Route NIFs (low-level search route manipulation)
  # ---------------------------------------------------------------------------

  @doc "Creates a new search route."
  def create_search_route_nif(_problem_data, _idx, _vehicle_type), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route index."
  def search_route_idx_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route vehicle type."
  def search_route_vehicle_type_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the number of clients in the route."
  def search_route_num_clients_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the number of depots in the route."
  def search_route_num_depots_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the number of trips in the route."
  def search_route_num_trips_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the max trips allowed for the route."
  def search_route_max_trips_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route size (total nodes including depots)."
  def search_route_size_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the route is empty."
  def search_route_empty_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the route is feasible."
  def search_route_is_feasible_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the route has excess load."
  def search_route_has_excess_load_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the route has excess distance."
  def search_route_has_excess_distance_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the route has time warp."
  def search_route_has_time_warp_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route distance."
  def search_route_distance_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route duration."
  def search_route_duration_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route time warp."
  def search_route_time_warp_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route time warp with drive excess (a penalty, not a timeline shift) excluded."
  def search_route_timeline_time_warp_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the breaks the route still lacks, which the search prices as their duration (test-only)."
  def search_route_virtual_breaks_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route overtime."
  def search_route_overtime_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route excess distance."
  def search_route_excess_distance_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route load (as list)."
  def search_route_load_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route excess load (as list)."
  def search_route_excess_load_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route capacity (as list)."
  def search_route_capacity_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route start depot."
  def search_route_start_depot_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route end depot."
  def search_route_end_depot_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the fixed vehicle cost."
  def search_route_fixed_vehicle_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the distance cost."
  def search_route_distance_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the duration cost."
  def search_route_duration_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the unit distance cost."
  def search_route_unit_distance_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the unit duration cost."
  def search_route_unit_duration_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route profile."
  def search_route_profile_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets a node at the given index."
  def search_route_get_node_nif(_route, _idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Appends a node to the route."
  def search_route_append_nif(_route, _node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Inserts a node at the given index."
  def search_route_insert_nif(_route, _idx, _node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Removes the node at the given index."
  def search_route_remove_nif(_route, _idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Clears the route."
  def search_route_clear_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Updates the route (recomputes statistics)."
  def search_route_update_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Swaps two nodes."
  def search_route_swap_nif(_node1, _node2), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route's shift duration."
  def search_route_shift_duration_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route's hard max duration."
  def search_route_max_duration_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route's contracted end of shift, past which work counts as overtime."
  def search_route_overtime_start_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the route's unit overtime cost."
  def search_route_unit_overtime_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the route has distance cost."
  def search_route_has_distance_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the route has duration cost."
  def search_route_has_duration_cost_nif(_route), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets distance between two indices. Profile -1 uses route's default."
  def search_route_dist_between_nif(_route, _start, _end, _profile), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets distance at specific index. Profile -1 uses route's default."
  def search_route_dist_at_nif(_route, _idx, _profile), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets distance before index."
  def search_route_dist_before_nif(_route, _idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets distance after index."
  def search_route_dist_after_nif(_route, _idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates a search route from a list of visits."
  def make_search_route_nif(_problem_data, _visits, _idx, _vehicle_type), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # search::Route::Node NIFs
  # ---------------------------------------------------------------------------

  @doc "Creates a new search node."
  def create_search_node_nif(_problem_data, _loc), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the node's location (client index)."
  def search_node_client_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the node's index in the route."
  def search_node_idx_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the node's trip index."
  def search_node_trip_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the node is a depot."
  def search_node_is_depot_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the node is a start depot."
  def search_node_is_start_depot_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the node is an end depot."
  def search_node_is_end_depot_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the node is a reload depot."
  def search_node_is_reload_depot_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if the node has a route assigned."
  def search_node_has_route_nif(_node), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Exchange Operator NIFs
  # ---------------------------------------------------------------------------

  @doc "Creates an Exchange10 (relocate) operator."
  def create_exchange10_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange11 (swap) operator."
  def create_exchange11_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange20 operator."
  def create_exchange20_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange21 operator."
  def create_exchange21_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange22 operator."
  def create_exchange22_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange30 operator."
  def create_exchange30_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange31 operator."
  def create_exchange31_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange32 operator."
  def create_exchange32_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an Exchange33 operator."
  def create_exchange33_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange10 move cost."
  def exchange10_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange10 move."
  def exchange10_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange11 move cost."
  def exchange11_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange11 move."
  def exchange11_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange20 move cost."
  def exchange20_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange20 move."
  def exchange20_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange21 move cost."
  def exchange21_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange21 move."
  def exchange21_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange22 move cost."
  def exchange22_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange22 move."
  def exchange22_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange30 move cost."
  def exchange30_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange30 move."
  def exchange30_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange31 move cost."
  def exchange31_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange31 move."
  def exchange31_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange32 move cost."
  def exchange32_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange32 move."
  def exchange32_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates Exchange33 move cost."
  def exchange33_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies Exchange33 move."
  def exchange33_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Route Operator NIFs (SwapRoutes, SwapTails, RelocateWithDepot)
  # ---------------------------------------------------------------------------

  @doc "Creates a SwapRoutes operator."
  def create_swap_routes_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates SwapRoutes move cost between two routes."
  def swap_routes_evaluate_nif(_op, _route1, _route2, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies SwapRoutes move between two routes."
  def swap_routes_apply_nif(_op, _route1, _route2), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates a SwapTails operator."
  def create_swap_tails_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates a RelocateWithDepot operator."
  def create_relocate_with_depot_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates SwapTails move cost."
  def swap_tails_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies SwapTails move."
  def swap_tails_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Evaluates RelocateWithDepot move cost."
  def relocate_with_depot_evaluate_nif(_op, _u, _v, _evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Applies RelocateWithDepot move."
  def relocate_with_depot_apply_nif(_op, _u, _v), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if RelocateWithDepot is supported for the given problem data."
  @spec relocate_with_depot_supports_nif(reference()) :: boolean()
  def relocate_with_depot_supports_nif(_problem_data), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # Primitive Cost Functions
  # ---------------------------------------------------------------------------

  @doc """
  Computes the delta cost of inserting node U after node V in V's route.

  Returns 0 if the move is not possible (e.g., inserting a depot).
  """
  def insert_cost_nif(_u_node, _v_node, _problem_data, _cost_evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Computes the delta cost of opening a new trip in `route`: the reload depot
  `depot` inserted at `idx`, and node U directly after it.

  The resulting route is the nodes before `idx`, then the depot, then U, then
  the nodes from `idx` onwards. Reload cost is included.
  """
  def insert_trip_cost_nif(_u_node, _route, _depot, _idx, _problem_data, _cost_evaluator),
    do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Computes the delta cost of removing node U from its route.

  Returns 0 if the move is not possible (e.g., removing a depot, node not in route).
  """
  def remove_cost_nif(_u_node, _problem_data, _cost_evaluator), do: :erlang.nif_error(:nif_not_loaded)

  @doc """
  Computes the delta cost of inserting node U in place of node V.

  U must not be in a route, V must be in a route.
  Returns 0 if the move is not possible.
  """
  def inplace_cost_nif(_u_node, _v_node, _problem_data, _cost_evaluator), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # RandomNumberGenerator NIFs
  # ---------------------------------------------------------------------------

  @doc "Creates an RNG from a seed."
  @spec create_rng_from_seed_nif(non_neg_integer()) :: reference()
  def create_rng_from_seed_nif(_seed), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Creates an RNG from a 4-element state list."
  @spec create_rng_from_state_nif([non_neg_integer()]) :: {:ok, reference()} | {:error, term()}
  def create_rng_from_state_nif(_state), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns the minimum value the RNG can produce (0)."
  @spec rng_min_nif() :: non_neg_integer()
  def rng_min_nif, do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns the maximum value the RNG can produce (2^32-1)."
  @spec rng_max_nif() :: non_neg_integer()
  def rng_max_nif, do: :erlang.nif_error(:nif_not_loaded)

  @doc "Generates the next random integer. Returns {new_rng, value}."
  @spec rng_call_nif(reference()) :: {reference(), non_neg_integer()}
  def rng_call_nif(_rng), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Generates a random float in [0, 1]. Returns {new_rng, value}."
  @spec rng_rand_nif(reference()) :: {reference(), float()}
  def rng_rand_nif(_rng), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Generates a random integer in [0, high). Returns {new_rng, value}."
  @spec rng_randint_nif(reference(), non_neg_integer()) :: {reference(), non_neg_integer()}
  def rng_randint_nif(_rng, _high), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the current RNG state as a 4-element list."
  @spec rng_state_nif(reference()) :: [non_neg_integer()]
  def rng_state_nif(_rng), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # DynamicBitset NIFs
  # ---------------------------------------------------------------------------

  @doc "Creates a DynamicBitset with the given number of bits."
  @spec create_dynamic_bitset_nif(non_neg_integer()) :: reference()
  def create_dynamic_bitset_nif(_num_bits), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns the size (length) of the bitset."
  @spec dynamic_bitset_len_nif(reference()) :: non_neg_integer()
  def dynamic_bitset_len_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the bit at the given index."
  @spec dynamic_bitset_get_nif(reference(), non_neg_integer()) :: boolean()
  def dynamic_bitset_get_nif(_bitset, _idx), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Sets the bit at the given index. Returns a new bitset."
  @spec dynamic_bitset_set_bit_nif(reference(), non_neg_integer(), boolean()) :: reference()
  def dynamic_bitset_set_bit_nif(_bitset, _idx, _value), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns true if all bits are set."
  @spec dynamic_bitset_all_nif(reference()) :: boolean()
  def dynamic_bitset_all_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns true if any bit is set."
  @spec dynamic_bitset_any_nif(reference()) :: boolean()
  def dynamic_bitset_any_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns true if no bits are set."
  @spec dynamic_bitset_none_nif(reference()) :: boolean()
  def dynamic_bitset_none_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns the number of set bits."
  @spec dynamic_bitset_count_nif(reference()) :: non_neg_integer()
  def dynamic_bitset_count_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Sets all bits to 1. Returns a new bitset."
  @spec dynamic_bitset_set_all_nif(reference()) :: reference()
  def dynamic_bitset_set_all_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Resets all bits to 0. Returns a new bitset."
  @spec dynamic_bitset_reset_all_nif(reference()) :: reference()
  def dynamic_bitset_reset_all_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Bitwise OR of two bitsets. Returns a new bitset."
  @spec dynamic_bitset_or_nif(reference(), reference()) :: reference()
  def dynamic_bitset_or_nif(_a, _b), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Bitwise AND of two bitsets. Returns a new bitset."
  @spec dynamic_bitset_and_nif(reference(), reference()) :: reference()
  def dynamic_bitset_and_nif(_a, _b), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Bitwise XOR of two bitsets. Returns a new bitset."
  @spec dynamic_bitset_xor_nif(reference(), reference()) :: reference()
  def dynamic_bitset_xor_nif(_a, _b), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Bitwise NOT of a bitset. Returns a new bitset."
  @spec dynamic_bitset_not_nif(reference()) :: reference()
  def dynamic_bitset_not_nif(_bitset), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Checks if two bitsets are equal."
  @spec dynamic_bitset_eq_nif(reference(), reference()) :: boolean()
  def dynamic_bitset_eq_nif(_a, _b), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # DurationSegment NIFs
  # ---------------------------------------------------------------------------

  @doc "Creates a DurationSegment from raw parameters."
  @spec create_duration_segment_nif(
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer()
        ) :: reference()
  def create_duration_segment_nif(
        _duration,
        _time_warp,
        _start_early,
        _start_late,
        _release_time,
        _cum_duration,
        _cum_time_warp,
        _prev_end_late
      ), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Merges two segments with an edge duration."
  @spec duration_segment_merge_nif(integer(), reference(), reference()) :: reference()
  def duration_segment_merge_nif(_edge_duration, _first, _second), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the duration of a segment."
  @spec duration_segment_duration_nif(reference()) :: integer()
  def duration_segment_duration_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the drive time of a segment."
  @spec duration_segment_drive_nif(reference()) :: integer()
  def duration_segment_drive_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the drive time of a segment past a cap."
  @spec duration_segment_drive_excess_nif(reference(), integer()) :: integer()
  def duration_segment_drive_excess_nif(_seg, _max_drive), do: :erlang.nif_error(:nif_not_loaded)

  @typedoc "A drive to the next real node, service at the last one, or a break on the leg after it."
  @type clock_token :: {:leg, non_neg_integer()} | {:stop, non_neg_integer()} | :break

  @typedoc "A clock's overrun past its limit, and the breaks its stretches still lack."
  @type clock_answer :: {overrun :: non_neg_integer(), missing :: non_neg_integer()}

  @typedoc "The drive clock's answer and the work clock's."
  @type clocks_answer :: {drive :: clock_answer(), work :: clock_answer()}

  @doc "Folds `BreakClocks` over a token route under a drive and a work limit (test-only)."
  @spec drive_clock_fold_nif([clock_token()], pos_integer(), pos_integer()) :: clocks_answer()
  def drive_clock_fold_nif(_tokens, _drive_limit, _work_limit), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Folds both sides of `split` separately, then merges them (test-only)."
  @spec drive_clock_fold_split_nif([clock_token()], non_neg_integer(), pos_integer(), pos_integer()) ::
          clocks_answer()
  def drive_clock_fold_split_nif(_tokens, _split, _drive_limit, _work_limit), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Walks a token route by the break rule directly (test-only)."
  @spec drive_clock_brute_nif([clock_token()], pos_integer(), pos_integer()) :: clocks_answer()
  def drive_clock_brute_nif(_tokens, _drive_limit, _work_limit), do: :erlang.nif_error(:nif_not_loaded)

  @typedoc "A visit or a break with its duration segment's fields, or a rest."
  @type duty_token ::
          {:visit | :pause, {integer(), integer(), integer(), integer(), integer()}} | :rest

  @doc """
  Merges `DutySegment`s of a token route as the binary tree `splits` describes, travelling
  `travel` between consecutive visits, and returns their `{excess, missing}` (test-only).
  The limits are `DutyLimits`' fields: `{duty, drive, duty_carry_in, drive_carry_in,
  duty_after_end, reduced_duty, max_reduced_rests, extended_drive, max_extended_drives}`.
  """
  @spec duty_segment_cost_nif(
          [duty_token()],
          [non_neg_integer()],
          [non_neg_integer()],
          {integer(), integer(), integer(), integer(), integer(), integer(), non_neg_integer(), integer(),
           non_neg_integer()}
        ) :: {integer(), integer()}
  def duty_segment_cost_nif(_tokens, _travel, _splits, _limits), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the time warp of a segment, optionally with max_duration constraint."
  @spec duration_segment_time_warp_nif(reference(), integer()) :: integer()
  def duration_segment_time_warp_nif(_seg, _max_duration), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the start_early of a segment."
  @spec duration_segment_start_early_nif(reference()) :: integer()
  def duration_segment_start_early_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the start_late of a segment."
  @spec duration_segment_start_late_nif(reference()) :: integer()
  def duration_segment_start_late_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the end_early of a segment."
  @spec duration_segment_end_early_nif(reference()) :: integer()
  def duration_segment_end_early_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the end_late of a segment."
  @spec duration_segment_end_late_nif(reference()) :: integer()
  def duration_segment_end_late_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the prev_end_late of a segment."
  @spec duration_segment_prev_end_late_nif(reference()) :: integer()
  def duration_segment_prev_end_late_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the release_time of a segment."
  @spec duration_segment_release_time_nif(reference()) :: integer()
  def duration_segment_release_time_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Gets the slack of a segment."
  @spec duration_segment_slack_nif(reference()) :: integer()
  def duration_segment_slack_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Finalises a segment at the back."
  @spec duration_segment_finalise_back_nif(reference()) :: reference()
  def duration_segment_finalise_back_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Finalises a segment at the front."
  @spec duration_segment_finalise_front_nif(reference()) :: reference()
  def duration_segment_finalise_front_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # LoadSegment NIFs
  # ---------------------------------------------------------------------------

  @doc "Creates a new LoadSegment from raw parameters."
  @spec create_load_segment_nif(integer(), integer(), integer(), integer()) :: reference()
  def create_load_segment_nif(_delivery, _pickup, _load, _excess_load), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Merges two LoadSegments."
  @spec load_segment_merge_nif(reference(), reference()) :: reference()
  def load_segment_merge_nif(_first, _second), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Finalises a LoadSegment with capacity."
  @spec load_segment_finalise_nif(reference(), integer()) :: reference()
  def load_segment_finalise_nif(_seg, _capacity), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns delivery amount."
  @spec load_segment_delivery_nif(reference()) :: integer()
  def load_segment_delivery_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns pickup amount."
  @spec load_segment_pickup_nif(reference()) :: integer()
  def load_segment_pickup_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns load."
  @spec load_segment_load_nif(reference()) :: integer()
  def load_segment_load_nif(_seg), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns excess load with capacity constraint."
  @spec load_segment_excess_load_nif(reference(), integer()) :: integer()
  def load_segment_excess_load_nif(_seg, _capacity), do: :erlang.nif_error(:nif_not_loaded)

  # ---------------------------------------------------------------------------
  # PerturbationManager NIFs
  # ---------------------------------------------------------------------------

  @doc "Creates a PerturbationManager with given min/max perturbations."
  @spec create_perturbation_manager_nif(integer(), integer()) :: reference()
  def create_perturbation_manager_nif(_min, _max), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns the min_perturbations parameter."
  @spec perturbation_manager_min_perturbations_nif(reference()) :: integer()
  def perturbation_manager_min_perturbations_nif(_pm), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns the max_perturbations parameter."
  @spec perturbation_manager_max_perturbations_nif(reference()) :: integer()
  def perturbation_manager_max_perturbations_nif(_pm), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Returns the current number of perturbations to apply."
  @spec perturbation_manager_num_perturbations_nif(reference()) :: integer()
  def perturbation_manager_num_perturbations_nif(_pm), do: :erlang.nif_error(:nif_not_loaded)

  @doc "Shuffles to pick a new random number of perturbations."
  @spec perturbation_manager_shuffle_nif(reference(), reference()) :: reference()
  def perturbation_manager_shuffle_nif(_pm, _rng), do: :erlang.nif_error(:nif_not_loaded)
end
