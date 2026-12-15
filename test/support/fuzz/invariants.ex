defmodule ExVrp.Fuzz.Invariants do
  @moduledoc """
  Checks a solution against its model from first principles, not from the solver's own
  bookkeeping, and returns every violation as `{check, details}`.

  Visits, trips and vehicle types are read off the solution; everything they imply (who is
  missing, which group is broken, how far a route drives, how much load it carries, how late it
  runs) is recomputed here from the model and compared with what the solver reports.

  Time warp is recomputed only for routes this module can schedule exactly: one trip, no breaks,
  depots open all day. A route leaves at its vehicle's `tw_early`, or at its clients' latest
  release time when that is later, warped back to its latest start when it must; it waits for a
  client's window to open, warps back to its close when late, and is late at the end depot past
  the vehicle's `tw_late`. Starting any earlier never helps, so this is the least time warp.
  """

  alias ExVrp.Model
  alias ExVrp.Native

  @doc "Every violation of a solution of `model`, with `solver_output?` adding the solver's guarantees."
  def violations(model, solution_ref, cost_evaluator, solver_output?) do
    routes = routes(solution_ref)
    visited = Enum.flat_map(routes, &route_clients/1)
    facts = facts(model, routes, visited)

    Enum.concat([
      visit_violations(model, visited),
      completeness_violations(solution_ref, facts),
      group_violations(solution_ref, facts),
      shipment_violations(model, routes, solver_output?),
      forbidden_violations(model, routes, solution_ref, solver_output?),
      lock_violations(model, routes, solution_ref),
      fleet_violations(model, routes),
      Enum.flat_map(routes, &route_violations(model, &1, solution_ref)),
      feasibility_violations(model, routes, solution_ref, facts),
      cost_violations(solution_ref, cost_evaluator)
    ])
  end

  defp routes(solution_ref) do
    solution_ref
    |> Native.solution_trips()
    |> Enum.with_index()
    |> Enum.map(fn {trips, idx} ->
      %{idx: idx, trips: trips, vehicle_type: Native.solution_route_vehicle_type(solution_ref, idx)}
    end)
  end

  defp route_clients(route), do: Enum.flat_map(route.trips, & &1.clients)

  defp facts(model, routes, visited) do
    visited_set = MapSet.new(visited)
    route_of = for route <- routes, client <- route_clients(route), into: %{}, do: {client, route}

    %{
      visited: visited_set,
      route_of: route_of,
      missing: Enum.reject(required_locations(model), &MapSet.member?(visited_set, &1)),
      group_feasible: groups_feasible?(model, visited_set) and same_vehicle_feasible?(model, route_of)
    }
  end

  defp required_locations(model) do
    for {client, idx} <- Enum.with_index(model.clients, length(model.depots)), client.required, do: idx
  end

  defp groups_feasible?(model, visited) do
    num_depots = length(model.depots)

    model.client_groups
    |> Enum.with_index()
    |> Enum.all?(fn {group, group_idx} ->
      count = Enum.count(members(model, group_idx, num_depots), &MapSet.member?(visited, &1))
      if group.required, do: count == 1, else: count <= 1
    end)
  end

  defp members(model, group_idx, num_depots) do
    for {client, idx} <- Enum.with_index(model.clients, num_depots), client.group == group_idx, do: idx
  end

  defp same_vehicle_feasible?(model, route_of) do
    Enum.all?(model.same_vehicle_groups, fn group ->
      group.clients
      |> Enum.flat_map(&List.wrap(route_of[&1]))
      |> Enum.uniq_by(&same_vehicle_key(model, &1))
      |> length()
      |> Kernel.<=(1)
    end)
  end

  defp same_vehicle_key(model, route), do: vehicle_key(Enum.at(model.vehicle_types, route.vehicle_type).name, route)

  defp vehicle_key("", route), do: {:route, route.idx}
  defp vehicle_key(name, _route), do: {:name, name}

  defp visit_violations(model, visited) do
    duplicates = visited |> Enum.frequencies() |> Enum.filter(fn {_client, count} -> count > 1 end)
    first_client = length(model.depots)
    last_client = first_client + length(model.clients) - 1
    strays = Enum.reject(visited, &(&1 in first_client..last_client))

    flag(duplicates == [], :visited_twice, duplicates) ++ flag(strays == [], :not_a_client, strays)
  end

  defp completeness_violations(solution_ref, facts) do
    complete? = facts.missing == []
    flag(Native.solution_is_complete(solution_ref) == complete?, :complete_disagrees, facts.missing)
  end

  defp group_violations(solution_ref, facts) do
    flag(
      Native.solution_is_group_feasible(solution_ref) == facts.group_feasible,
      :group_feasible_disagrees,
      facts.group_feasible
    )
  end

  defp shipment_violations(_model, _routes, false = _solver_output?), do: []

  defp shipment_violations(model, routes, true) do
    positions =
      for route <- routes,
          {trip, trip_idx} <- Enum.with_index(route.trips),
          {client, pos} <- Enum.with_index(trip.clients),
          into: %{} do
        {client, {route.idx, trip_idx, pos}}
      end

    broken =
      for %{pickup: pickup, delivery: delivery} <- model.shipments,
          Map.has_key?(positions, delivery),
          not precedes?(positions[pickup], positions[delivery]),
          do: {pickup, delivery}

    flag(broken == [], :shipment_order, broken)
  end

  defp precedes?(nil, _delivery), do: false
  defp precedes?({route, trip, pickup_pos}, {route, trip, delivery_pos}), do: pickup_pos < delivery_pos
  defp precedes?(_pickup, _delivery), do: false

  defp forbidden_violations(model, routes, solution_ref, solver_output?) do
    count = Enum.sum_by(routes, &forbidden_visits(model, &1))
    reported = Native.solution_num_forbidden_visits(solution_ref)

    flag(reported == count, :forbidden_count, {reported, count}) ++
      flag(not solver_output? or count == 0, :forbidden_visited, count)
  end

  defp forbidden_visits(%Model{forbidden: []}, _route), do: 0

  defp forbidden_visits(model, route) do
    profile = Enum.at(model.vehicle_types, route.vehicle_type).profile
    forbidden = model.forbidden |> Enum.at(profile, []) |> MapSet.new()
    Enum.count(route_clients(route), &MapSet.member?(forbidden, &1))
  end

  defp lock_violations(model, routes, solution_ref) do
    type_of = for route <- routes, client <- route_clients(route), into: %{}, do: {client, route.vehicle_type}

    expected =
      model.vehicle_locks
      |> Enum.filter(&(Map.has_key?(type_of, &1.location) and type_of[&1.location] != &1.vehicle_type))
      |> Enum.sum_by(& &1.price)

    reported = Native.solution_lock_cost(solution_ref)
    flag(reported == expected, :lock_cost, {reported, expected})
  end

  defp fleet_violations(model, routes) do
    used = Enum.frequencies_by(routes, & &1.vehicle_type)

    over =
      for {vehicle_type, count} <- used,
          count > Enum.at(model.vehicle_types, vehicle_type).num_available,
          do: {vehicle_type, count}

    flag(over == [], :num_available, over)
  end

  defp route_violations(model, route, solution_ref) do
    vehicle_type = Enum.at(model.vehicle_types, route.vehicle_type)
    distance = route_distance(model, route, vehicle_type)
    excess_distance = excess_over(distance, vehicle_type.max_distance)
    excess_load = route_excess_load(model, route, vehicle_type)

    Enum.concat([
      reload_violations(route, vehicle_type),
      compare(:route_distance, route, Native.solution_route_distance(solution_ref, route.idx), distance),
      compare(
        :route_excess_distance,
        route,
        Native.solution_route_excess_distance(solution_ref, route.idx),
        excess_distance
      ),
      compare(:route_excess_load, route, Native.solution_route_excess_load(solution_ref, route.idx), excess_load),
      time_warp_violations(model, route, vehicle_type, solution_ref)
    ])
  end

  defp reload_violations(route, vehicle_type) do
    [first | reloads] = route.trips
    bad_reloads = Enum.reject(reloads, &(&1.start_depot in vehicle_type.reload_depots))

    flag(first.start_depot == vehicle_type.start_depot, :first_trip_depot, {route.idx, first.start_depot}) ++
      flag(bad_reloads == [], :reload_depot, {route.idx, bad_reloads}) ++
      flag(within?(length(reloads), vehicle_type.max_reloads), :max_reloads, {route.idx, length(reloads)})
  end

  defp within?(_count, :infinity), do: true
  defp within?(count, limit), do: count <= limit

  defp excess_over(_value, :infinity), do: 0
  defp excess_over(value, limit), do: max(value - limit, 0)

  defp route_distance(model, route, vehicle_type) do
    {:ok, matrix} = Model.distance_matrix(model, vehicle_type.profile)
    matrix = matrix |> Enum.map(&List.to_tuple/1) |> List.to_tuple()

    route
    |> path(vehicle_type)
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.sum_by(fn [from, to] -> elem(elem(matrix, from), to) end)
  end

  defp path(route, vehicle_type),
    do: Enum.flat_map(route.trips, &[&1.start_depot | &1.clients]) ++ [vehicle_type.end_depot]

  defp route_excess_load(model, route, vehicle_type) do
    dims = length(vehicle_type.capacity)
    signed = signed_shipment_loads(model)
    clients = List.to_tuple(model.clients)
    num_depots = length(model.depots)

    Enum.reduce(route.trips, List.duplicate(0, dims), fn trip, excess ->
      for {{dim_excess, capacity}, dim} <- Enum.with_index(Enum.zip(excess, vehicle_type.capacity)) do
        dim_excess + max(trip_peak(trip.clients, dim, clients, num_depots, signed) - capacity, 0)
      end
    end)
  end

  defp signed_shipment_loads(model) do
    Enum.reduce(model.shipments, %{}, fn %{pickup: pickup, delivery: delivery, amount: amount}, acc ->
      acc |> Map.put(pickup, amount) |> Map.put(delivery, Enum.map(amount, &(-&1)))
    end)
  end

  defp trip_peak(trip, dim, clients, num_depots, signed) do
    client = fn location -> elem(clients, location - num_depots) end
    start = Enum.sum_by(trip, &Enum.at(client.(&1).delivery, dim))

    trip
    |> Enum.scan(start, fn location, load ->
      data = client.(location)
      shipped = signed |> Map.get(location, []) |> Enum.at(dim, 0)
      load - Enum.at(data.delivery, dim) + Enum.at(data.pickup, dim) + shipped
    end)
    |> Enum.max(fn -> start end)
    |> max(start)
  end

  defp time_warp_violations(model, %{trips: [trip]} = route, vehicle_type, solution_ref) do
    expected = single_trip_time_warp(model, trip, vehicle_type)
    compare(:route_time_warp, route, Native.solution_route_time_warp(solution_ref, route.idx), expected)
  end

  defp time_warp_violations(_model, _route, _vehicle_type, _solution_ref), do: []

  defp single_trip_time_warp(model, trip, vehicle_type) do
    {:ok, durations} = Model.duration_matrix(model, vehicle_type.profile)
    durations = durations |> Enum.map(&List.to_tuple/1) |> List.to_tuple()
    clients = List.to_tuple(model.clients)
    num_depots = length(model.depots)
    visits = Enum.map(trip.clients, &elem(clients, &1 - num_depots))

    release = visits |> Enum.map(& &1.release_time) |> Enum.max(fn -> 0 end)
    latest_start = vehicle_type.start_late || vehicle_type.tw_late
    {start, start_warp} = clamp_late(max(vehicle_type.tw_early, release), latest_start)

    {arrival, warp, last} =
      trip.clients
      |> Enum.zip(visits)
      |> Enum.reduce({start, start_warp, trip.start_depot}, fn {location, visit}, {time, warp, previous} ->
        {served, late} =
          clamp_late(max(time + elem(elem(durations, previous), location), visit.tw_early), visit.tw_late)

        {served + visit.service_duration, warp + late, location}
      end)

    {_end, end_warp} = clamp_late(arrival + elem(elem(durations, last), vehicle_type.end_depot), vehicle_type.tw_late)
    warp + end_warp
  end

  defp clamp_late(time, :infinity), do: {time, 0}
  defp clamp_late(time, late) when time > late, do: {late, time - late}
  defp clamp_late(time, _late), do: {time, 0}

  defp feasibility_violations(model, routes, solution_ref, facts) do
    no_excess_load? = Enum.all?(routes, &(Enum.sum(Native.solution_route_excess_load(solution_ref, &1.idx)) == 0))
    no_time_warp? = Enum.all?(routes, &(Native.solution_route_time_warp(solution_ref, &1.idx) == 0))
    no_excess_distance? = Enum.all?(routes, &(route_excess_distance(model, &1) == 0))

    expected =
      no_excess_load? and no_time_warp? and no_excess_distance? and facts.missing == [] and facts.group_feasible

    flag(Native.solution_is_feasible(solution_ref) == expected, :feasible_disagrees, expected)
  end

  defp route_excess_distance(model, route) do
    vehicle_type = Enum.at(model.vehicle_types, route.vehicle_type)
    excess_over(route_distance(model, route, vehicle_type), vehicle_type.max_distance)
  end

  defp cost_violations(solution_ref, cost_evaluator) do
    feasible? = Native.solution_is_feasible(solution_ref)
    cost = Native.solution_cost(solution_ref, cost_evaluator)
    penalised = Native.solution_penalised_cost(solution_ref, cost_evaluator)

    flag(cost_consistent?(feasible?, cost, penalised), :cost, {feasible?, cost, penalised})
  end

  defp cost_consistent?(false = _feasible?, cost, _penalised), do: cost == :infinity
  defp cost_consistent?(true, cost, penalised), do: cost == penalised

  defp compare(_check, _route, same, same), do: []

  defp compare(check, route, reported, expected),
    do: [{check, %{route: route.idx, reported: reported, expected: expected}}]

  defp flag(true, _check, _details), do: []
  defp flag(false, check, details), do: [{check, details}]
end
