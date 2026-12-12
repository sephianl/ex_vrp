defmodule ExVrp.ModelNativeLawsTest do
  @moduledoc """
  Lean proofs that a model `ExVrp.Model.validate/1` accepts hands the solver only indices it can
  look up. The C++ trusts every index `ExVrp.Model.to_native_model/1` passes it, so one out of
  range is undefined behaviour, not an error.

  A client location is an integer at least the number of depots and below the number of
  locations.

    * every forbidden location is a client location;
    * every vehicle lock locks a client location to an existing vehicle type;
    * every shipment picks up and delivers at client locations;
    * every same-vehicle group and every client group is a non-empty list of client locations;
    * every client names no group, or a client group: an integer from zero below the number of
      client groups;
    * every vehicle type starts, ends and reloads at depots: integers from zero below the number
      of depots;
    * every vehicle type's profile is an integer from zero below the number of routing profiles
      (the profiles, or else one per distance matrix), for a model with distance matrices, which
      `validate/1` requires.

  The property also checks, unproven, that every distance and duration matrix of an accepted
  model is square at the number of locations (as lists, that many rows of that many cells; as a
  binary, that many squared 8-byte cells), since the solver reads a cell for every pair of
  locations unchecked. The matrix checks report a literal message, so a proof needs every later
  check to keep the errors it is handed.

  `to_native_model/1` leaves these lists as they are, merges same-vehicle groups into unions of
  their clients, and only appends clients, so what holds for the validated model holds for the
  native one; `ExVrp.MatrixLawsTest` proves the padding keeps the matrices square.

  The cutoffs are error formatting, which `validate/1` reaches only to report an error,
  `Enumerable` for enumerables other than lists, maps, streams and ranges, and the NIF that
  scans a binary matrix for `ExVrp.Magnitudes`, whose check the laws only need to return the
  errors it is handed. The checks that
  report an error interpolate the offending value, so on an input the laws cover every check
  returns without one. The lemmas are in `model_native_laws/` and `shared/enum_all/`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.Client
  alias ExVrp.Depot
  alias ExVrp.Matrix
  alias ExVrp.Model
  alias ExVrp.SameVehicleGroup
  alias ExVrp.Shipment
  alias ExVrp.VehicleType

  @moduletag timeout: to_timeout(minute: 5)

  laws "validated indices" do
    cutoff_impls(Enumerable, except: [List, Map, Stream, Range])
    cutoff(&String.Chars.to_string/1)
    cutoff(&Kernel.inspect/1)
    cutoff(&Kernel.inspect/2)
    cutoff(&Enum.EmptyError.exception/1)
    cutoff(&ArgumentError.exception/1)
    cutoff(&IO.warn/1)
    cutoff(&ExVrp.Native.matrix_binary_max_nif/1)
    termination_suffix(&:lists.seq_loop/4, ~LEAN"partial_fixpoint")
    termination_suffix(&Enum.take_every_list/3, ~LEAN"partial_fixpoint")
    termination_suffix(&Range.size/1, ~LEAN"partial_fixpoint")
    termination_suffix(&Enumerable.Range.member?/2, ~LEAN"partial_fixpoint")
    termination_suffix(&Enumerable.Range.slice/1, ~LEAN"partial_fixpoint")
    termination_suffix(&Enumerable.Range.slice/3, ~LEAN"partial_fixpoint")

    postlude(["model_native_laws", "shared/enum_all"])

    law(forbidden_within_clients(model),
      requires: Model.validate(model) == :ok,
      ensures: forbidden_within_clients?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «forbidden_within_clients:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, _, _, _, _, _, _, _, _, _, _, _, _, _, _, forbidden⟩ := validate_tail hv heq
      exact forbidden_step structured forbidden
      """
    )

    law(vehicle_locks_within_range(model),
      requires: Model.validate(model) == :ok,
      ensures: locks_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «vehicle_locks_within_range:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, _, _, _, _, _, _, _, _, _, _, locked, _⟩ := validate_tail hv heq
      exact locks_step structured (locks_listed listed) locked
      """
    )

    law(shipments_within_clients(model),
      requires: Model.validate(model) == :ok,
      ensures: shipments_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «shipments_within_clients:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, _, _, _, _, _, _, _, _, shipped, _, _, _⟩ := validate_tail hv heq
      exact shipments_step structured listed shipped
      """
    )

    law(same_vehicle_groups_within_clients(model),
      requires: Model.validate(model) == :ok,
      ensures: same_vehicle_groups_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «same_vehicle_groups_within_clients:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, _, _, _, _, _, _, _, same_vehicle, _, _, _, _⟩ := validate_tail hv heq
      exact same_vehicle_step structured listed same_vehicle
      """
    )

    law(client_groups_within_clients(model),
      requires: Model.validate(model) == :ok,
      ensures: client_groups_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «client_groups_within_clients:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, _, _, _, _, _, grouped, _, _, _, _, _, _⟩ := validate_tail hv heq
      exact client_groups_step structured listed grouped
      """
    )

    law(vehicle_type_depots_within_range(model),
      requires: Model.validate(model) == :ok,
      ensures: vehicle_type_depots_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «vehicle_type_depots_within_range:requires/1»] at h
      obtain ⟨v, hv, -⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, _, _, depots, reloads, _⟩ := validate_vehicle_types hv
      exact vehicle_depots_step structured listed depots reloads
      """
    )

    law(vehicle_type_profiles_within_range(model),
      requires: Model.validate(model) == :ok,
      ensures: vehicle_type_profiles_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «vehicle_type_profiles_within_range:requires/1»] at h
      obtain ⟨v, hv, -⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, _, _, _, _, profiled⟩ := validate_vehicle_types hv
      exact vehicle_profiles_step structured listed profiled
      """
    )

    law(clients_name_existing_groups(model),
      requires: Model.validate(model) == :ok,
      ensures: client_groups_named?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «clients_name_existing_groups:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, _, _, _, _, _, _, members, _, _, _, _, _⟩ := validate_tail hv heq
      exact membership_step structured listed members
      """
    )
  end

  property "the laws hold for generated models validate/1 accepts" do
    check all(model <- model(), max_runs: 2_000) do
      if Model.validate(model) == :ok do
        assert forbidden_within_clients(model)
        assert vehicle_locks_within_range(model)
        assert shipments_within_clients(model)
        assert same_vehicle_groups_within_clients(model)
        assert client_groups_within_clients(model)
        assert vehicle_type_depots_within_range(model)
        assert vehicle_type_profiles_within_range(model)
        assert clients_name_existing_groups(model)
        assert matrices_square?(model)
      end
    end
  end

  defp model do
    gen all(
          num_depots <- integer(1..2),
          num_clients <- integer(0..3),
          num_types <- integer(1..2),
          num_locations = num_depots + num_clients,
          locks <- list_of(lock(num_locations, num_types), max_length: 2),
          forbidden <- one_of([constant([]), list_of(list_of(index(num_locations), max_length: 2), length: 1)]),
          shipments <- list_of(tuple({index(num_locations), index(num_locations)}), max_length: 2),
          groups <- list_of(list_of(index(num_locations), max_length: 3), max_length: 2),
          distance_side <- side(num_locations),
          duration_side <- side(num_locations)
        ) do
      %Model{
        depots: List.duplicate(%Depot{}, num_depots),
        clients: List.duplicate(%Client{delivery: [0], pickup: [0]}, num_clients),
        vehicle_types: List.duplicate(%VehicleType{num_available: 1, capacity: [1]}, num_types),
        distance_matrices: [square(distance_side)],
        duration_matrices: [Matrix.from_lists(square(duration_side))],
        vehicle_locks: locks,
        forbidden: forbidden,
        shipments: for({pickup, delivery} <- shipments, do: %Shipment{pickup: pickup, delivery: delivery, amount: [0]}),
        same_vehicle_groups: for(clients <- groups, do: %SameVehicleGroup{clients: clients})
      }
    end
  end

  defp side(num_locations), do: frequency([{4, constant(num_locations)}, {1, integer(0..6)}])

  defp square(side), do: for(from <- 1..side//1, do: for(to <- 1..side//1, do: abs(from - to)))

  defp lock(num_locations, num_types) do
    gen all(location <- index(num_locations), vehicle_type <- index(num_types)) do
      %{location: location, vehicle_type: vehicle_type, price: 0}
    end
  end

  defp index(count), do: one_of([integer(-1..count), constant(1.0), constant(:location)])

  defp client_groups_named?(%Model{clients: clients, client_groups: groups}),
    do: groups_named?(clients, length(groups))

  defp groups_named?([], _count), do: true
  defp groups_named?([%{group: group} | rest], count), do: group_named?(group, count) and groups_named?(rest, count)
  defp groups_named?(_other, _count), do: false

  defp group_named?(nil, _count), do: true
  defp group_named?(group, count), do: index_within?(group, 0, count)

  defp matrices_square?(%Model{distance_matrices: distances, duration_matrices: durations} = model),
    do: squares?(distances, Model.num_locations(model)) and squares?(durations, Model.num_locations(model))

  defp squares?([], _size), do: true
  defp squares?([matrix | rest], size), do: square_at?(matrix, size) and squares?(rest, size)
  defp squares?(_other, _size), do: false

  defp square_at?(matrix, size) when is_binary(matrix), do: byte_size(matrix) == size * size * 8
  defp square_at?(matrix, size) when is_list(matrix), do: length(matrix) == size and rows_of?(matrix, size)
  defp square_at?(_other, _size), do: false

  defp rows_of?([], _size), do: true
  defp rows_of?([row | rows], size), do: row_of?(row, size) and rows_of?(rows, size)
  defp rows_of?(_other, _size), do: false

  defp row_of?(row, size) when is_binary(row), do: byte_size(row) == size * 8
  defp row_of?(row, size) when is_list(row), do: length(row) == size
  defp row_of?(_other, _size), do: false

  defp same_vehicle_groups_within?(%Model{same_vehicle_groups: []}), do: true

  defp same_vehicle_groups_within?(%Model{same_vehicle_groups: groups, depots: depots} = model),
    do: groups_within?(groups, length(depots), Model.num_locations(model))

  defp vehicle_type_profiles_within?(%Model{distance_matrices: []}), do: true

  defp vehicle_type_profiles_within?(%Model{vehicle_types: types} = model),
    do: type_profiles_within?(types, profile_count(model))

  defp profile_count(%Model{profiles: [_first | _rest] = profiles}), do: length(profiles)
  defp profile_count(%Model{distance_matrices: matrices}), do: length(matrices)

  defp type_profiles_within?([], _count), do: true

  defp type_profiles_within?([%{profile: profile} | rest], count),
    do: index_within?(profile, 0, count) and type_profiles_within?(rest, count)

  defp type_profiles_within?(_other, _count), do: false

  defp vehicle_type_depots_within?(%Model{vehicle_types: types, depots: depots}),
    do: type_depots_within?(types, length(depots))

  defp type_depots_within?([], _count), do: true

  defp type_depots_within?([%{start_depot: start, end_depot: stop, reload_depots: reloads} | rest], count),
    do:
      index_within?(start, 0, count) and index_within?(stop, 0, count) and within?(reloads, 0, count) and
        type_depots_within?(rest, count)

  defp type_depots_within?(_other, _count), do: false

  defp client_groups_within?(%Model{client_groups: []}), do: true

  defp client_groups_within?(%Model{client_groups: groups, depots: depots} = model),
    do: groups_within?(groups, length(depots), Model.num_locations(model))

  defp groups_within?([], _first, _stop), do: true

  defp groups_within?([%{clients: [_first_client | _other_clients] = clients} | rest], first, stop),
    do: within?(clients, first, stop) and groups_within?(rest, first, stop)

  defp groups_within?(_other, _first, _stop), do: false

  defp shipments_within?(%Model{shipments: []}), do: true

  defp shipments_within?(%Model{shipments: shipments, depots: depots} = model),
    do: all_shipments_within?(shipments, length(depots), Model.num_locations(model))

  defp all_shipments_within?([], _first, _stop), do: true

  defp all_shipments_within?([%{pickup: pickup, delivery: delivery} | rest], first, stop),
    do:
      index_within?(pickup, first, stop) and index_within?(delivery, first, stop) and
        all_shipments_within?(rest, first, stop)

  defp all_shipments_within?(_other, _first, _stop), do: false

  defp locks_within?(%Model{vehicle_locks: []}), do: true

  defp locks_within?(%Model{vehicle_locks: locks, depots: depots, vehicle_types: types} = model),
    do: all_locks_within?(locks, length(depots), Model.num_locations(model), length(types))

  defp all_locks_within?([], _first, _stop, _types), do: true

  defp all_locks_within?([%{location: location, vehicle_type: type} | rest], first, stop, types),
    do:
      index_within?(location, first, stop) and index_within?(type, 0, types) and
        all_locks_within?(rest, first, stop, types)

  defp all_locks_within?(_other, _first, _stop, _types), do: false

  defp forbidden_within_clients?(%Model{forbidden: []}), do: true

  defp forbidden_within_clients?(%Model{forbidden: forbidden, depots: depots} = model),
    do: rows_within?(forbidden, length(depots), Model.num_locations(model))

  defp rows_within?([], _first, _stop), do: true
  defp rows_within?([row | rows], first, stop), do: within?(row, first, stop) and rows_within?(rows, first, stop)
  defp rows_within?(_other, _first, _stop), do: false

  defp within?([], _first, _stop), do: true
  defp within?([index | rest], first, stop), do: index_within?(index, first, stop) and within?(rest, first, stop)
  defp within?(_other, _first, _stop), do: false

  defp index_within?(index, first, stop), do: is_integer(index) and index >= first and index < stop
end
