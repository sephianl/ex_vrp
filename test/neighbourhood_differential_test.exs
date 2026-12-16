defmodule ExVrp.NeighbourhoodDifferentialTest do
  @moduledoc """
  Holds both neighbourhoods, `ExVrp.Neighbourhood` in Elixir and the solver's own
  (`ExVrp.Native.build_neighbours_nif/1`), to a proximity computed here from the model's
  specification rather than ported from either implementation.

  Proximity of clients i and j is the cheapest edge cost over the vehicle types (unit distance
  cost times distance plus unit duration cost times duration, both from the type's profile),
  plus 0.2 times the least wait and 1.0 times the least time warp of visiting j right after i
  (with the shortest duration over all profiles), made symmetric by taking the smaller of the
  two directions. Prizes play no part. Members of one client group rank after every other
  client: the solver supports only mutually exclusive groups, so two members are never both
  visited.

  Clients at exactly the same proximity may be listed in either order, and either may make the
  cut, so a row is checked as a valid nearest-k list: the right length, distinct clients other
  than itself, proximities in ascending order, and the same proximities as the k smallest.

  The random properties draw small models over every input proximity reads, plus models of over
  51 clients so the solver's 50-neighbour cut has to choose, and models of over 256 clients with
  a group whose members sit in different blocks of the solver's 256-by-256 pricing. The
  exhaustive test walks every
  combination of boundary values: windows at zero, at the horizon, closed (early equal to late)
  and open (`:infinity`), service at zero and at the horizon, all-zero and all-horizon matrices,
  zero unit costs, two profiles, and with and without a group.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Test.Support.BoundaryGenerators

  alias ExVrp.Model
  alias ExVrp.Native
  alias ExVrp.Neighbourhood

  @moduletag :nif_required

  @int_max 9_223_372_036_854_775_807
  @solver_neighbours 50
  @group_rank 1.0e300
  @boundary_horizon 1_000

  property "both neighbourhoods are valid nearest-k lists on random small models" do
    check all(spec <- spec_gen(2..8), max_runs: 200) do
      assert_valid_neighbourhoods(spec)
    end
  end

  property "both neighbourhoods are valid nearest-k lists when the cut has to choose" do
    check all(spec <- spec_gen(52..58), max_runs: 10) do
      assert_valid_neighbourhoods(spec)
    end
  end

  property "both neighbourhoods are valid nearest-k lists across the solver's blocks of 256 clients" do
    check all(spec <- spec_gen(257..300), max_runs: 3) do
      assert_valid_neighbourhoods(%{spec | group: {:exclusive, [1, length(spec.clients)]}})
    end
  end

  test "both neighbourhoods are valid nearest-k lists at every combination of boundary values" do
    failures =
      boundary_specs()
      |> Task.async_stream(&spec_failures/1, ordered: false, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, spec_failures} -> spec_failures end)

    assert failures == [], failure_report(failures)
  end

  defp assert_valid_neighbourhoods(spec) do
    failures = spec_failures(spec)
    assert failures == [], failure_report(failures)
  end

  defp spec_failures(spec), do: Enum.map(neighbourhood_failures(spec), &{&1, spec})

  defp failure_report(failures) do
    shown = failures |> Enum.take(20) |> Enum.map_join("\n", &inspect(&1, limit: :infinity))
    "#{length(failures)} invalid rows, first 20:\n#{shown}"
  end

  defp neighbourhood_failures(spec) do
    {:ok, problem_data} = spec |> build_model() |> Model.to_problem_data()
    proximity = oracle_proximity(spec)

    Enum.flat_map(
      [elixir: Neighbourhood.compute_neighbours(problem_data), solver: Native.build_neighbours_nif(problem_data)],
      fn {implementation, rows} -> row_failures(implementation, rows, spec, proximity) end
    )
  end

  defp row_failures(implementation, rows, spec, proximity) do
    clients = client_locations(spec)
    k = min(@solver_neighbours, length(clients) - 1)

    rows
    |> Enum.with_index()
    |> Enum.reject(fn {row, location} -> valid_row?(row, location, clients, k, proximity) end)
    |> Enum.map(fn {row, location} -> %{implementation: implementation, location: location, row: row} end)
  end

  defp valid_row?(row, 0 = _depot, _clients, _k, _proximity), do: row == []

  defp valid_row?(row, location, clients, k, proximity) do
    candidates = List.delete(clients, location)
    values = Enum.map(row, &Map.fetch!(proximity, {location, &1}))
    nearest = candidates |> Enum.map(&Map.fetch!(proximity, {location, &1})) |> Enum.sort() |> Enum.take(k)

    length(row) == k and row -- candidates == [] and Enum.uniq(row) == row and ascending?(values) and
      all_close?(values, nearest)
  end

  defp ascending?(values) do
    values |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, b] -> a <= b or close?(a, b) end)
  end

  defp all_close?(values, expected), do: values |> Enum.zip_with(expected, &close?/2) |> Enum.all?()

  defp close?(a, b), do: abs(a - b) <= 1.0e-9 * Enum.max([1.0, abs(a), abs(b)])

  defp client_locations(%{clients: clients}), do: Enum.to_list(1..length(clients))

  defp oracle_proximity(spec) do
    clients = client_locations(spec)
    exclusive_pairs = exclusive_pairs(spec)

    for i <- clients, j <- clients, i != j, into: %{} do
      {{i, j}, pair_proximity(spec, i, j, exclusive_pairs)}
    end
  end

  defp pair_proximity(spec, i, j, exclusive_pairs) do
    if MapSet.member?(exclusive_pairs, {i, j}),
      do: @group_rank,
      else: min(directed_proximity(spec, i, j), directed_proximity(spec, j, i))
  end

  defp directed_proximity(spec, from, to) do
    from_client = Enum.at(spec.clients, from - 1)
    to_client = Enum.at(spec.clients, to - 1)
    min_duration = spec.durations |> Enum.map(&cell(&1, from, to)) |> Enum.min()
    late_from = latest(from_client.tw_late)
    late_to = latest(to_client.tw_late)

    wait = max(to_client.tw_early - min_duration - from_client.service - late_from, 0)
    time_warp = max(from_client.tw_early + from_client.service + min_duration - late_to, 0)

    cheapest_edge(spec, from, to) + 0.2 * wait + 1.0 * time_warp
  end

  defp cheapest_edge(spec, from, to) do
    spec.vehicle_types
    |> Enum.map(fn type ->
      type.unit_distance_cost * cell(Enum.at(spec.distances, type.profile), from, to) +
        type.unit_duration_cost * cell(Enum.at(spec.durations, type.profile), from, to)
    end)
    |> Enum.min()
  end

  defp latest(:infinity), do: @int_max
  defp latest(late), do: late

  defp cell(matrix, from, to), do: matrix |> Enum.at(from) |> Enum.at(to)

  defp exclusive_pairs(%{group: {:exclusive, members}}) do
    for i <- members, j <- members, i != j, into: MapSet.new(), do: {i, j}
  end

  defp exclusive_pairs(_spec), do: MapSet.new()

  defp build_model(spec) do
    {model, group} = add_group(Model.add_depot(Model.new(), []), spec.group)

    spec.clients
    |> Enum.with_index(1)
    |> Enum.reduce(model, fn {client, location}, acc ->
      Model.add_client(acc, client_options(client, location, spec.group, group))
    end)
    |> add_vehicle_types(spec.vehicle_types)
    |> Model.set_distance_matrices(spec.distances)
    |> Model.set_duration_matrices(spec.durations)
  end

  defp add_group(model, :none), do: {model, nil}

  defp add_group(model, {:exclusive, _members}), do: Model.add_client_group(model, required: false)

  defp client_options(client, location, group_spec, group) do
    base = [
      delivery: [1],
      tw_early: client.tw_early,
      tw_late: client.tw_late,
      service_duration: client.service,
      prize: client.prize
    ]

    base ++ group_options(location, group_spec, group)
  end

  defp group_options(_location, :none, _group), do: []

  defp group_options(location, {_kind, members}, group) do
    if location in members, do: [group: group, required: false], else: []
  end

  defp add_vehicle_types(model, types) do
    Enum.reduce(types, model, fn type, acc ->
      Model.add_vehicle_type(acc,
        num_available: 1,
        capacity: [100],
        unit_distance_cost: type.unit_distance_cost,
        unit_duration_cost: type.unit_duration_cost,
        profile: type.profile
      )
    end)
  end

  defp spec_gen(num_clients) do
    gen all(
          horizon <- member_of([1, 60, 1_000, 1_048_576]),
          count <- integer_with_bounds(num_clients),
          num_profiles <- integer(1..3),
          clients <- list_of(client_gen(horizon), length: count),
          distances <- list_of(matrix_gen(count + 1, horizon), length: num_profiles),
          durations <- list_of(matrix_gen(count + 1, horizon), length: num_profiles),
          vehicle_types <- list_of(vehicle_type_gen(num_profiles), min_length: 1, max_length: 3),
          group <- group_gen(count)
        ) do
      %{clients: clients, distances: distances, durations: durations, vehicle_types: vehicle_types, group: group}
    end
  end

  defp client_gen(horizon) do
    gen all(
          tw_early <- integer_with_bounds(0..horizon),
          tw_late <- one_of([constant(:infinity), map(integer_with_bounds(0..horizon), &(tw_early + &1))]),
          service <- integer_with_bounds(0..horizon),
          prize <- member_of([0, 1, 1_000_000_000])
        ) do
      %{tw_early: tw_early, tw_late: tw_late, service: service, prize: prize}
    end
  end

  defp matrix_gen(size, horizon) do
    gen all(cells <- list_of(integer_with_bounds(0..horizon), length: size * size)) do
      cells
      |> Enum.chunk_every(size)
      |> Enum.with_index()
      |> Enum.map(fn {row, from} -> List.replace_at(row, from, 0) end)
    end
  end

  defp vehicle_type_gen(num_profiles) do
    gen all(
          unit_distance_cost <- integer_with_bounds(0..3),
          unit_duration_cost <- integer_with_bounds(0..3),
          profile <- integer(0..(num_profiles - 1))
        ) do
      %{unit_distance_cost: unit_distance_cost, unit_duration_cost: unit_duration_cost, profile: profile}
    end
  end

  defp group_gen(count) do
    members =
      map(uniq_list_of(integer(1..count), min_length: 2, max_length: min(count, 3), max_tries: 100), &Enum.sort/1)

    one_of([constant(:none), map(members, &{:exclusive, &1})])
  end

  defp boundary_specs do
    for clients <- boundary_client_triples(),
        {distances, durations} <- boundary_matrices(),
        vehicle_types <- boundary_vehicle_types(length(distances) - 1),
        group <- [:none, {:exclusive, [1, 2]}] do
      %{clients: clients, distances: distances, durations: durations, vehicle_types: vehicle_types, group: group}
    end
  end

  defp boundary_client_triples do
    clients =
      for tw_early <- [0, @boundary_horizon],
          tw_late <- [:closed, :infinity],
          service <- [0, @boundary_horizon] do
        %{tw_early: tw_early, tw_late: closed_or_open(tw_late, tw_early), service: service, prize: 0}
      end

    for a <- clients, b <- clients, c <- clients, do: [a, b, c]
  end

  defp closed_or_open(:closed, tw_early), do: tw_early
  defp closed_or_open(:infinity, _tw_early), do: :infinity

  defp boundary_matrices do
    zero = boundary_matrix(&uniform_cell(&1, &2, 0))
    full = boundary_matrix(&uniform_cell(&1, &2, @boundary_horizon))
    line = boundary_matrix(&abs(&1 - &2))
    one_way = boundary_matrix(&one_way_cell/2)

    [{[zero], [zero]}, {[full], [full]}, {[line], [zero]}, {[zero], [line]}, {[line, one_way], [one_way, line]}]
  end

  defp boundary_matrix(cell), do: for(from <- 0..3, do: for(to <- 0..3, do: cell.(from, to)))

  defp uniform_cell(location, location, _value), do: 0
  defp uniform_cell(_from, _to, value), do: value

  defp one_way_cell(from, to) when to > from, do: to - from
  defp one_way_cell(from, to), do: 2 * (from - to)

  defp boundary_vehicle_types(last_profile) do
    [
      [%{unit_distance_cost: 1, unit_duration_cost: 0, profile: 0}],
      [%{unit_distance_cost: 0, unit_duration_cost: 1, profile: 0}],
      [%{unit_distance_cost: 0, unit_duration_cost: 0, profile: 0}],
      [
        %{unit_distance_cost: 1, unit_duration_cost: 0, profile: 0},
        %{unit_distance_cost: 0, unit_duration_cost: 1, profile: last_profile}
      ]
    ]
  end
end
