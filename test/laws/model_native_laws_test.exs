defmodule ExVrp.ModelNativeLawsTest do
  @moduledoc """
  Lean proofs that a model `ExVrp.Model.validate/1` accepts hands the solver only indices it can
  look up. The C++ trusts every index `ExVrp.Model.to_native_model/1` passes it, so one out of
  range is undefined behaviour, not an error.

  A client location is an integer at least the number of depots and below the number of
  locations.

    * every forbidden location is a client location;
    * every vehicle lock locks a client location to an existing vehicle type;
    * every vehicle lock group and every exclusive vehicle group is a non-empty list of existing
      vehicle types: integers from zero below the number of vehicle types;
    * every shipment picks up and delivers at client locations;
    * every same-vehicle group and every client group is a non-empty list of client locations;
    * every client names no group, or a client group: an integer from zero below the number of
      client groups;
    * every vehicle type starts, ends and reloads at depots: integers from zero below the number
      of depots;
    * every vehicle type's profile is an integer from zero below the number of routing profiles
      (the profiles, or else one per distance matrix), for a model with distance matrices, which
      `validate/1` requires.

  The solver also reads a cell for every pair of locations unchecked, so:

    * every distance and duration matrix is square at the number of locations: as lists, that
      many rows of that many cells (a list, or a binary of 8-byte cells); as a binary, that many
      squared 8-byte cells;
    * every matrix of list rows is zero on its diagonal, as `ExVrp.Matrix.row_at/2` reads it;
    * every binary matrix is zero on its diagonal, cell `i * n + i` for every location `i` below
      the number of locations `n`, for a model of fewer than `2^26` locations (where the float
      square root `ExVrp.Matrix.zero_diagonal?/1` takes the side from is exact);
    * every profile names a matrix from zero below the number of matrix pairs, and overrides no
      row, or a location's row with distance and duration cells that are one row of the matrix and
      zero on the diagonal;
    * the penalties are empty, or one list per routing profile (for a model with distance
      matrices) of one non-negative integer per location.

  The matrix, diagonal and penalty checks report a literal message, so these proofs rest on every
  later check keeping the errors it is handed (`Keeps` in `KeepsLemmas.lean`). The shipment and
  profile checks keep them only as a list, through `Enum.concat/2`'s and `Enum.reverse/2`'s list
  clauses, so the proofs also carry that every check returns a list from the `[]` `validate/1`
  starts from (`KeepsList` and `Lists`).

  `to_native_model/1` leaves these lists as they are, merges same-vehicle groups into unions of
  their clients, and only appends clients, so what holds for the validated model holds for the
  native one; `ExVrp.MatrixLawsTest` proves the padding keeps the matrices square.

  The cutoffs are error formatting, which `validate/1` reaches only to report an error,
  `Enumerable` for enumerables other than lists, maps, streams and ranges, and the NIF that
  scans a binary matrix for `ExVrp.Magnitudes`, whose check the laws only need to return the
  errors it is handed. The index checks interpolate the offending value, so on an input the laws
  cover each of them returns without an error. The lemmas are in `model_native_laws/`,
  `shared/enum_all/`, `shared/matrix_side/` and `shared/range_all/`.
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
    cutoff(&ExVrp.Native.matrix_binary_range_nif/1)
    termination_suffix(&:lists.seq_loop/4, ~LEAN"partial_fixpoint")
    termination_suffix(&Enum.take_every_list/3, ~LEAN"partial_fixpoint")
    termination_suffix(&Range.size/1, ~LEAN"partial_fixpoint")
    termination_suffix(&Enumerable.Range.member?/2, ~LEAN"partial_fixpoint")
    termination_suffix(&Enumerable.Range.slice/1, ~LEAN"partial_fixpoint")
    termination_suffix(&Enumerable.Range.slice/3, ~LEAN"partial_fixpoint")
    termination_suffix(&Enum.predicate_range/5, ~LEAN"partial_fixpoint")

    postlude(["model_native_laws", "shared/enum_all", "shared/matrix_side", "shared/range_all"])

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

    law(exclusive_vehicle_groups_within_range(model),
      requires: Model.validate(model) == :ok,
      ensures: exclusive_groups_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «exclusive_vehicle_groups_within_range:requires/1»] at h
      obtain ⟨_, hv, -⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, exclusive⟩ := validate_exclusive hv
      exact exclusive_step structured listed exclusive
      """
    )

    law(vehicle_lock_groups_within_range(model),
      requires: Model.validate(model) == :ok,
      ensures: lock_groups_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «vehicle_lock_groups_within_range:requires/1»] at h
      obtain ⟨_, hv, -⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, lock_grouped⟩ := validate_lock_groups hv
      exact lock_groups_step structured listed lock_grouped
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

    law(matrices_square_at_locations(model),
      requires: Model.validate(model) == :ok,
      ensures: matrices_square?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «matrices_square_at_locations:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, dimensioned, _, _, penalised⟩ := validate_late hv heq
      exact dimensions_step structured listed dimensioned
      """
    )

    law(list_matrix_diagonals_zero(model),
      requires: Model.validate(model) == :ok,
      ensures: list_diagonals_zero?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      refine ⟨bound, fun depth deep => ?_⟩
      have h := requires (depth + 2) (by omega)
      simp only [Lynx.apply_eq, «list_matrix_diagonals_zero:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, dimensioned, diagonals, profiled, _⟩ := validate_late hv heq
      simp only [Lynx.apply_eq, «list_matrix_diagonals_zero:ensures/1»]
      exact diagonals_step structured listed dimensioned diagonals
      """
    )

    law(binary_matrix_diagonals_zero(model),
      requires: Model.validate(model) == :ok and Model.num_locations(model) < 67_108_864,
      ensures: binary_diagonals_zero?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      refine ⟨bound + 1, fun depth deep => ?_⟩
      obtain ⟨D, rfl⟩ : ∃ D, depth = D + 1 := ⟨depth - 1, by omega⟩
      have h := requires (bound + 2) (by omega)
      simp only [Lynx.apply_eq, «binary_matrix_diagonals_zero:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨heq, small⟩ := (Lynx.Except.andAlso_eq_true _ _ _).1 heq
      obtain ⟨structured, listed, _, _, dimensioned, diagonals, _, _⟩ := validate_late hv heq
      simp only [Lynx.apply_eq, «binary_matrix_diagonals_zero:ensures/1»]
      exact binary_diagonals_step structured listed dimensioned diagonals small
      """
    )

    law(profiles_well_formed(model),
      requires: Model.validate(model) == :ok,
      ensures: profiles_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      refine ⟨bound, fun depth deep => ?_⟩
      have h := requires (depth + 2) (by omega)
      simp only [Lynx.apply_eq, «profiles_well_formed:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, dimensioned, diagonals, profiled, _⟩ := validate_late hv heq
      simp only [Lynx.apply_eq, «profiles_well_formed:ensures/1»]
      exact profiles_step structured listed profiled
      """
    )

    law(penalties_one_per_location(model),
      requires: Model.validate(model) == :ok,
      ensures: penalties_within?(model),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires (bound + 1) (by omega)
      simp only [Lynx.apply_eq, «penalties_one_per_location:requires/1»] at h
      obtain ⟨v, hv, heq⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 h
      obtain ⟨structured, listed, _, _, dimensioned, _, _, penalised⟩ := validate_late hv heq
      exact penalties_step structured listed penalised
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
        assert matrices_square_at_locations(model)
        assert list_matrix_diagonals_zero(model)
        assert binary_matrix_diagonals_zero(model)
        assert profiles_well_formed(model)
        assert penalties_one_per_location(model)
      end
    end
  end

  property "the native model of a generated model validate/1 accepts keeps every index in range" do
    check all(model <- model(), max_runs: 2_000) do
      if Model.validate(model) == :ok do
        native = Model.to_native_model(model)
        assert forbidden_within_clients?(native)
        assert locks_within?(native)
        assert shipments_within?(native)
        assert same_vehicle_groups_within?(native)
        assert client_groups_within?(native)
        assert vehicle_type_depots_within?(native)
        assert vehicle_type_profiles_within?(native)
        assert client_groups_named?(native)
        assert matrices_square?(native)
        assert list_diagonals_zero?(native)
        assert binary_diagonals_zero?(native)
        assert profiles_within?(native)
        assert penalties_within?(native)
      end
    end
  end

  defp model do
    gen all(
          num_depots <- integer(1..2),
          num_clients <- integer(0..3),
          num_types <- integer(1..2),
          indexed <- index_fields(num_depots + num_clients, num_types),
          matrices <- matrix_fields(num_depots + num_clients),
          breaks <- frequency([{2, constant([])}, {1, constant(max_drive_between_breaks: 100, break_duration: 10)}]),
          required <- boolean()
        ) do
      struct(
        %Model{
          depots: List.duplicate(%Depot{}, num_depots),
          clients: List.duplicate(%Client{delivery: [0], pickup: [0], required: required}, num_clients),
          vehicle_types: List.duplicate(struct(VehicleType, [num_available: 1, capacity: [1]] ++ breaks), num_types)
        },
        indexed ++ matrices
      )
    end
  end

  defp index_fields(num_locations, num_types) do
    gen all(
          locks <- maybe(list_of(lock(num_locations, num_types), max_length: 2)),
          forbidden <- maybe(list_of(list_of(index(num_locations), max_length: 2), length: 1)),
          shipments <- maybe(list_of(tuple({index(num_locations), index(num_locations)}), max_length: 2)),
          groups <- maybe(list_of(list_of(index(num_locations), max_length: 3), max_length: 2))
        ) do
      [
        vehicle_locks: locks,
        forbidden: forbidden,
        shipments: for({pickup, delivery} <- shipments, do: %Shipment{pickup: pickup, delivery: delivery, amount: [0]}),
        same_vehicle_groups: for(clients <- groups, do: %SameVehicleGroup{clients: clients})
      ]
    end
  end

  defp matrix_fields(num_locations) do
    gen all(
          distance_side <- side(num_locations),
          duration_side <- side(num_locations),
          distance_diagonal <- diagonal(),
          duration_diagonal <- diagonal(),
          profiles <- maybe(list_of(profile(num_locations), length: 1)),
          penalties <- maybe(list_of(penalty(num_locations), length: 1))
        ) do
      [
        distance_matrices: [square(distance_side, distance_diagonal)],
        duration_matrices: [Matrix.from_lists(square(duration_side, duration_diagonal))],
        profiles: profiles,
        penalties: penalties
      ]
    end
  end

  defp side(num_locations), do: frequency([{4, constant(num_locations)}, {1, integer(0..6)}])

  defp diagonal, do: frequency([{4, constant(0)}, {1, constant(1)}])

  defp square(side, diagonal), do: for(from <- 1..side//1, do: for(to <- 1..side//1, do: abs(from - to) + diagonal))

  defp profile(num_locations) do
    gen all(
          matrix <- one_of([constant(0), index(2)]),
          override_row <- one_of([constant(nil), override_row(num_locations), constant({0, [], []})])
        ) do
      %{matrix: matrix, override_row: override_row}
    end
  end

  defp override_row(num_locations) do
    gen all(
          row <- frequency([{4, integer(0..(num_locations - 1))}, {1, index(num_locations)}]),
          distances <- cells(num_locations, row),
          durations <- one_of([cells(num_locations, row), map(cells(num_locations, row), &cells_binary/1)])
        ) do
      {row, distances, durations}
    end
  end

  defp cells(num_locations, row) do
    gen all(size <- side(num_locations), diagonal <- diagonal()) do
      for cell <- 0..(size - 1)//1, do: if(cell == row, do: diagonal, else: cell + 1)
    end
  end

  defp cells_binary(cells), do: for(cell <- cells, into: <<>>, do: <<cell::signed-little-64>>)

  defp penalty(num_locations) do
    gen all(size <- side(num_locations), cost <- frequency([{4, constant(0)}, {1, constant(-1)}])) do
      List.duplicate(cost, size)
    end
  end

  defp lock(num_locations, num_types) do
    gen all(location <- index(num_locations), vehicle_type <- index(num_types)) do
      %{location: location, vehicle_type: vehicle_type, price: 0}
    end
  end

  defp maybe(generator), do: frequency([{2, constant([])}, {1, generator}])

  defp index(count), do: frequency([{6, integer(-1..count)}, {1, constant(1.0)}, {1, constant(:location)}])

  defp client_groups_named?(%Model{clients: clients, client_groups: groups}), do: groups_named?(clients, length(groups))

  defp groups_named?([], _count), do: true
  defp groups_named?([%{group: group} | rest], count), do: group_named?(group, count) and groups_named?(rest, count)
  defp groups_named?(_other, _count), do: false

  defp group_named?(nil, _count), do: true
  defp group_named?(group, count), do: index_within?(group, 0, count)

  defp matrices_square?(%Model{distance_matrices: [], duration_matrices: []}), do: true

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

  defp list_diagonals_zero?(%Model{distance_matrices: distances, duration_matrices: durations}),
    do: diagonals_zero?(distances) and diagonals_zero?(durations)

  defp diagonals_zero?([]), do: true
  defp diagonals_zero?([matrix | rest]) when is_list(matrix), do: diagonal_zero?(matrix, 0) and diagonals_zero?(rest)
  defp diagonals_zero?([_binary | rest]), do: diagonals_zero?(rest)
  defp diagonals_zero?(_other), do: false

  defp binary_diagonals_zero?(%Model{distance_matrices: distances, duration_matrices: durations} = model),
    do:
      binary_diagonals_zero?(distances, Model.num_locations(model)) and
        binary_diagonals_zero?(durations, Model.num_locations(model))

  defp binary_diagonals_zero?([], _size), do: true

  defp binary_diagonals_zero?([matrix | rest], size) when is_binary(matrix),
    do: binary_diagonal_zero?(matrix, size) and binary_diagonals_zero?(rest, size)

  defp binary_diagonals_zero?([_list | rest], size), do: binary_diagonals_zero?(rest, size)
  defp binary_diagonals_zero?(_other, _size), do: false

  defp binary_diagonal_zero?(matrix, size),
    do: Enum.all?(0..(size - 1)//1, &(Matrix.row_at(matrix, &1 * size + &1) == 0))

  defp diagonal_zero?([], _index), do: true
  defp diagonal_zero?([row | rows], index), do: Matrix.row_at(row, index) == 0 and diagonal_zero?(rows, index + 1)
  defp diagonal_zero?(_other, _index), do: false

  defp profiles_within?(%Model{profiles: []}), do: true

  defp profiles_within?(%Model{profiles: profiles, distance_matrices: distances, duration_matrices: durations} = model),
    do: all_profiles_within?(profiles, min(length(distances), length(durations)), Model.num_locations(model))

  defp all_profiles_within?([], _matrices, _size), do: true

  defp all_profiles_within?([%{matrix: matrix, override_row: override_row} | rest], matrices, size),
    do:
      index_within?(matrix, 0, matrices) and override_row_within?(override_row, size) and
        all_profiles_within?(rest, matrices, size)

  defp all_profiles_within?(_other, _matrices, _size), do: false

  defp override_row_within?(nil, _size), do: true

  defp override_row_within?({row, distances, durations}, size),
    do: index_within?(row, 0, size) and override_cells?(distances, row, size) and override_cells?(durations, row, size)

  defp override_row_within?(_other, _size), do: false

  defp override_cells?(cells, row, size), do: row_of?(cells, size) and Matrix.row_at(cells, row) == 0

  defp penalties_within?(%Model{penalties: []}), do: true

  defp penalties_within?(%Model{penalties: penalties} = model),
    do: penalty_count?(model) and penalty_rows?(penalties, Model.num_locations(model))

  defp penalty_count?(%Model{distance_matrices: []}), do: true
  defp penalty_count?(%Model{penalties: penalties} = model), do: length(penalties) == profile_count(model)

  defp penalty_rows?([], _size), do: true

  defp penalty_rows?([row | rows], size),
    do: is_list(row) and length(row) == size and costs?(row) and penalty_rows?(rows, size)

  defp penalty_rows?(_other, _size), do: false

  defp costs?([]), do: true
  defp costs?([cost | rest]), do: is_integer(cost) and cost >= 0 and costs?(rest)
  defp costs?(_other), do: false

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

  defp exclusive_groups_within?(%Model{exclusive_vehicle_groups: []}), do: true

  defp exclusive_groups_within?(%Model{exclusive_vehicle_groups: groups, vehicle_types: types}),
    do: type_groups_within?(groups, length(types))

  defp lock_groups_within?(%Model{vehicle_lock_groups: []}), do: true

  defp lock_groups_within?(%Model{vehicle_lock_groups: groups, vehicle_types: types}),
    do: type_groups_within?(groups, length(types))

  defp type_groups_within?([], _count), do: true

  defp type_groups_within?([[_first | _rest] = group | rest], count),
    do: within?(group, 0, count) and type_groups_within?(rest, count)

  defp type_groups_within?(_other, _count), do: false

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
