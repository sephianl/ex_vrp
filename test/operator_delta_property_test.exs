defmodule ExVrp.OperatorDeltaPropertyTest do
  @moduledoc """
  Holds every move operator and cost primitive the NIF exposes to its own claim: the delta its
  evaluation returns is what applying the move changes the solution's penalised cost by.

  `ExVrp.MoveOracle` applies each move to fresh search routes and prices the result through the
  non-search `Route`, so the check does not trust the cost model it tests.

  Operators price with an early exit: once the partial delta stops being negative they return
  it, so a positive delta is a lower bound on the true change, and an improving (negative) one
  must be exact. A zero delta means the move is not defined there, and it is not applied. The
  primitives (`insert_cost`, `remove_cost`, `inplace_cost`) are exact.

  Two parts: StreamData properties over random small plans, and every combination of boundary
  values on tiny routes. Every failing move is collected, so one run prints them all.

  Plans have up to two load dimensions, client time windows and release times, reload depots,
  a depot time window and reload service, prizes, optional clients, two vehicle types, distance
  limits, and shifts with latest starts, shift and maximum durations and overtime.

  Not covered: RelocateShipment, which the NIF does not expose; shipments, since the search
  refuses a move that splits one (`keepsShipments`) before applying it and the NIF does not
  expose that check; client groups, which no operator prices; forbidden windows, which the
  search prices inexactly by design; breaks.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Test.Support.BoundaryGenerators

  alias ExVrp.Model
  alias ExVrp.MoveOracle
  alias ExVrp.Native

  @moduletag :nif_required

  @node_operators [
    exchange10: {&Native.create_exchange10_nif/1, &Native.exchange10_evaluate_nif/4, &Native.exchange10_apply_nif/3},
    exchange11: {&Native.create_exchange11_nif/1, &Native.exchange11_evaluate_nif/4, &Native.exchange11_apply_nif/3},
    exchange20: {&Native.create_exchange20_nif/1, &Native.exchange20_evaluate_nif/4, &Native.exchange20_apply_nif/3},
    exchange21: {&Native.create_exchange21_nif/1, &Native.exchange21_evaluate_nif/4, &Native.exchange21_apply_nif/3},
    exchange22: {&Native.create_exchange22_nif/1, &Native.exchange22_evaluate_nif/4, &Native.exchange22_apply_nif/3},
    exchange30: {&Native.create_exchange30_nif/1, &Native.exchange30_evaluate_nif/4, &Native.exchange30_apply_nif/3},
    exchange31: {&Native.create_exchange31_nif/1, &Native.exchange31_evaluate_nif/4, &Native.exchange31_apply_nif/3},
    exchange32: {&Native.create_exchange32_nif/1, &Native.exchange32_evaluate_nif/4, &Native.exchange32_apply_nif/3},
    exchange33: {&Native.create_exchange33_nif/1, &Native.exchange33_evaluate_nif/4, &Native.exchange33_apply_nif/3},
    swap_tails: {&Native.create_swap_tails_nif/1, &Native.swap_tails_evaluate_nif/4, &Native.swap_tails_apply_nif/3},
    relocate_with_depot:
      {&Native.create_relocate_with_depot_nif/1, &Native.relocate_with_depot_evaluate_nif/4,
       &Native.relocate_with_depot_apply_nif/3}
  ]

  describe "random plans" do
    property "every operator's improving delta is exact, and no other underestimates" do
      check all(plan <- plan(), max_runs: 300) do
        assert move_failures(plan) == []
      end
    end

    property "insert_cost, remove_cost and inplace_cost are exact" do
      check all(plan <- plan(), max_runs: 300) do
        assert primitive_failures(plan) == []
      end
    end
  end

  describe "boundary values" do
    test "every operator on every combination of boundary values" do
      assert on_every_boundary_plan(&move_failures/1) == []
    end

    test "every primitive on every combination of boundary values" do
      assert on_every_boundary_plan(&primitive_failures/1) == []
    end
  end

  defp on_every_boundary_plan(failures) do
    boundary_axes()
    |> Task.async_stream(&failures.(boundary_plan(&1)), ordered: false, timeout: :infinity)
    |> Enum.flat_map(fn {:ok, found} -> found end)
  end

  defp move_failures(plan) do
    node_moves =
      for {name, operator} <- @node_operators,
          u <- MoveOracle.client_positions(plan),
          v <- anchor_positions(name, plan),
          failure = node_move_failure(plan, name, operator, u, v),
          do: failure

    route_moves =
      for r1 <- route_indices(plan),
          r2 <- route_indices(plan),
          failure = swap_routes_failure(plan, r1, r2),
          do: failure

    node_moves ++ route_moves
  end

  defp primitive_failures(plan) do
    inserts =
      for u <- MoveOracle.unrouted_clients(plan),
          v <- MoveOracle.anchor_positions(plan),
          failure = insert_failure(plan, u, v),
          do: failure

    removals = for u <- MoveOracle.client_positions(plan), failure = remove_failure(plan, u), do: failure

    replacements =
      for u <- MoveOracle.unrouted_clients(plan),
          v <- MoveOracle.client_positions(plan),
          failure = inplace_failure(plan, u, v),
          do: failure

    inserts ++ removals ++ replacements
  end

  defp anchor_positions(:swap_tails, plan), do: MoveOracle.anchor_positions_without_reload_depots(plan)
  defp anchor_positions(_operator, plan), do: MoveOracle.anchor_positions(plan)

  defp route_indices(%{routes: routes}), do: Enum.to_list(0..(length(routes) - 1)//1)

  defp node_move_failure(plan, name, {create, evaluate, apply}, u_position, v_position) do
    routes = MoveOracle.search_routes(plan)
    before = MoveOracle.penalised_cost(plan, routes)
    op = create.(plan.data)
    u = MoveOracle.node(routes, u_position)
    v = MoveOracle.node(routes, v_position)
    delta = evaluate.(op, u, v, plan.evaluator)

    delta
    |> operator_verdict(fn ->
      :ok = apply.(op, u, v)
      MoveOracle.update_all(routes)
      MoveOracle.penalised_cost(plan, routes) - before
    end)
    |> describe_failure(plan, {name, u_position, v_position})
  end

  defp swap_routes_failure(plan, r1, r2) do
    routes = MoveOracle.search_routes(plan)
    before = MoveOracle.penalised_cost(plan, routes)
    op = Native.create_swap_routes_nif(plan.data)
    route1 = Enum.at(routes, r1)
    route2 = Enum.at(routes, r2)
    delta = Native.swap_routes_evaluate_nif(op, route1, route2, plan.evaluator)

    delta
    |> operator_verdict(fn ->
      :ok = Native.swap_routes_apply_nif(op, route1, route2)
      MoveOracle.update_all(routes)
      MoveOracle.penalised_cost(plan, routes) - before
    end)
    |> describe_failure(plan, {:swap_routes, r1, r2})
  end

  defp insert_failure(plan, client, {route_idx, idx} = v_position) do
    routes = MoveOracle.search_routes(plan)
    before = MoveOracle.penalised_cost(plan, routes)
    u = Native.create_search_node_nif(plan.data, client)
    delta = Native.insert_cost_nif(u, MoveOracle.node(routes, v_position), plan.data, plan.evaluator)

    delta
    |> primitive_verdict(fn ->
      :ok = Native.search_route_insert_nif(Enum.at(routes, route_idx), idx + 1, u)
      MoveOracle.update_all(routes)
      MoveOracle.penalised_cost(plan, routes) - before
    end)
    |> describe_failure(plan, {:insert_cost, client, v_position})
  end

  defp remove_failure(plan, {route_idx, idx} = u_position) do
    routes = MoveOracle.search_routes(plan)
    before = MoveOracle.penalised_cost(plan, routes)
    delta = Native.remove_cost_nif(MoveOracle.node(routes, u_position), plan.data, plan.evaluator)

    delta
    |> primitive_verdict(fn ->
      :ok = Native.search_route_remove_nif(Enum.at(routes, route_idx), idx)
      MoveOracle.update_all(routes)
      MoveOracle.penalised_cost(plan, routes) - before
    end)
    |> describe_failure(plan, {:remove_cost, u_position})
  end

  defp inplace_failure(plan, client, {route_idx, idx} = v_position) do
    routes = MoveOracle.search_routes(plan)
    before = MoveOracle.penalised_cost(plan, routes)
    u = Native.create_search_node_nif(plan.data, client)
    delta = Native.inplace_cost_nif(u, MoveOracle.node(routes, v_position), plan.data, plan.evaluator)

    delta
    |> primitive_verdict(fn ->
      route = Enum.at(routes, route_idx)
      :ok = Native.search_route_remove_nif(route, idx)
      :ok = Native.search_route_insert_nif(route, idx, u)
      MoveOracle.update_all(routes)
      MoveOracle.penalised_cost(plan, routes) - before
    end)
    |> describe_failure(plan, {:inplace_cost, client, v_position})
  end

  defp operator_verdict(0 = _delta, _apply_and_measure), do: :ok
  defp operator_verdict(delta, apply_and_measure), do: applied_operator_verdict(delta, apply_and_measure.())

  defp applied_operator_verdict(delta, actual) when delta < 0 and delta == actual, do: :ok
  defp applied_operator_verdict(delta, actual) when delta > 0 and actual >= delta, do: :ok
  defp applied_operator_verdict(delta, actual), do: {:wrong, delta, actual}

  defp primitive_verdict(0 = _delta, _apply_and_measure), do: :ok
  defp primitive_verdict(delta, apply_and_measure), do: applied_primitive_verdict(delta, apply_and_measure.())

  defp applied_primitive_verdict(delta, actual) when delta == actual, do: :ok
  defp applied_primitive_verdict(delta, actual), do: {:wrong, delta, actual}

  defp describe_failure(:ok, _plan, _move), do: nil

  defp describe_failure({:wrong, delta, actual}, plan, move),
    do: %{move: move, evaluated: delta, applied: actual, routes: plan.routes, input: plan.input}

  defp plan do
    gen all(
          num_dims <- integer_with_bounds(1..2),
          num_clients <- integer_with_bounds(2..7),
          clients <- list_of(client(num_dims), length: num_clients),
          depot <- depot(),
          vehicle_types <- list_of(vehicle_type(num_dims, depot[:tw_early]), min_length: 1, max_length: 2),
          distances <- matrix(num_clients + 1),
          durations <- matrix(num_clients + 1),
          routes <- routes(num_clients, vehicle_types),
          penalties <- penalties(num_dims)
        ) do
      build_plan(
        %{clients: clients, depot: depot, vehicle_types: vehicle_types, matrices: {distances, durations}},
        routes,
        penalties,
        :random
      )
    end
  end

  defp client(num_dims) do
    gen all(
          delivery <- list_of(integer_with_bounds(0..10), length: num_dims),
          pickup <- list_of(integer_with_bounds(0..10), length: num_dims),
          service <- integer_with_bounds(0..5),
          {tw_early, tw_late} <- client_window(),
          release_time <- one_of([constant(0), time_before(tw_late)]),
          prize <- integer_with_bounds(0..60),
          required <- boolean()
        ) do
      [
        delivery: delivery,
        pickup: pickup,
        service_duration: service,
        tw_early: tw_early,
        tw_late: tw_late,
        release_time: release_time,
        prize: prize,
        required: required
      ]
    end
  end

  defp depot do
    gen all(
          {tw_early, tw_late} <- client_window(),
          service <- integer_with_bounds(0..5)
        ) do
      [tw_early: tw_early, tw_late: tw_late, service_duration: service]
    end
  end

  defp time_before(:infinity = _tw_late), do: integer_with_bounds(0..40)
  defp time_before(tw_late), do: integer_with_bounds(0..min(tw_late, 40))

  defp client_window do
    one_of([
      constant({0, :infinity}),
      bind(integer_with_bounds(0..40), fn early -> map(integer_with_bounds(0..40), &{early, early + &1}) end)
    ])
  end

  defp vehicle_type(num_dims, depot_opening) do
    gen all(
          capacity <- list_of(integer_with_bounds(0..20), length: num_dims),
          unit_distance_cost <- integer_with_bounds(0..2),
          unit_duration_cost <- integer_with_bounds(0..2),
          fixed_cost <- integer_with_bounds(0..20),
          reload_depots <- member_of([[], [0]]),
          max_distance <- one_of([constant(:infinity), integer_with_bounds(0..60)]),
          shift <- shift(depot_opening)
        ) do
      [
        num_available: 3,
        capacity: capacity,
        unit_distance_cost: unit_distance_cost,
        unit_duration_cost: unit_duration_cost,
        fixed_cost: fixed_cost,
        reload_depots: reload_depots,
        max_distance: max_distance
      ] ++ shift
    end
  end

  defp shift(depot_opening) do
    one_of([
      constant([]),
      gen all(
            tw_late <- one_of([constant(:infinity), integer_with_bounds(max(depot_opening, 1)..120)]),
            start_late <- one_of([constant(nil), time_before(tw_late)]),
            shift_duration <- integer_with_bounds(0..80),
            overtime_allowance <- integer_with_bounds(0..40),
            unit_overtime_cost <- integer_with_bounds(0..2)
          ) do
        [
          time_windows: [{0, tw_late}],
          start_late: start_late,
          shift_duration: shift_duration,
          max_duration: shift_duration + overtime_allowance,
          unit_overtime_cost: unit_overtime_cost
        ]
      end
    ])
  end

  defp matrix(size) do
    map(list_of(list_of(integer_with_bounds(0..20), length: size), length: size), &zero_diagonal/1)
  end

  defp zero_diagonal(rows) do
    for {row, i} <- Enum.with_index(rows), do: List.replace_at(row, i, 0)
  end

  defp routes(num_clients, vehicle_types) do
    gen all(
          slots <- list_of(integer(0..3), length: num_clients),
          order <- map(constant(Enum.to_list(1..num_clients)), &Enum.shuffle/1),
          route_types <- list_of(integer(0..(length(vehicle_types) - 1)), length: 3),
          reloads <- list_of(boolean(), length: num_clients)
        ) do
      for route <- 0..2 do
        vehicle_type = Enum.at(route_types, route)
        reloads_allowed = Keyword.fetch!(Enum.at(vehicle_types, vehicle_type), :reload_depots) != []
        {vehicle_type, route_visits(order, slots, reloads, route, reloads_allowed)}
      end
    end
  end

  defp route_visits(order, slots, reloads, route, reloads_allowed) do
    order
    |> Enum.filter(&(Enum.at(slots, &1 - 1) == route))
    |> Enum.with_index()
    |> Enum.flat_map(fn {client, position} ->
      reload_before(position > 0 and reloads_allowed and Enum.at(reloads, client - 1)) ++ [client]
    end)
  end

  defp reload_before(true = _reload), do: [0]
  defp reload_before(false = _reload), do: []

  defp penalties(num_dims) do
    gen all(
          load_penalties <- list_of(integer_with_bounds(0..30), length: num_dims),
          tw_penalty <- integer_with_bounds(0..30),
          dist_penalty <- integer_with_bounds(0..30)
        ) do
      [
        load_penalties: Enum.map(load_penalties, &(&1 * 1.0)),
        tw_penalty: tw_penalty * 1.0,
        dist_penalty: dist_penalty * 1.0
      ]
    end
  end

  defp build_plan(
         %{clients: clients, depot: depot, vehicle_types: vehicle_types, matrices: {distances, durations}} = instance,
         routes,
         penalties,
         axes
       ) do
    model =
      clients
      |> Enum.reduce(Model.add_depot(Model.new(), depot), &Model.add_client(&2, &1))
      |> add_vehicle_types(vehicle_types)
      |> Model.set_distance_matrices([distances])
      |> Model.set_duration_matrices([durations])

    {:ok, data} = Model.to_problem_data(model)
    {:ok, evaluator} = Native.create_cost_evaluator(penalties)

    %{
      data: data,
      evaluator: evaluator,
      routes: routes,
      num_depots: 1,
      num_locations: length(clients) + 1,
      input: %{axes: axes, instance: instance, penalties: penalties}
    }
  end

  defp add_vehicle_types(model, vehicle_types), do: Enum.reduce(vehicle_types, model, &Model.add_vehicle_type(&2, &1))

  @boundary_scale [0, 10]
  @boundary_loads [:empty, :at_capacity, :over_capacity]
  @boundary_windows [:open, :exactly_met, :missed]
  @boundary_fleets [:one_type, :two_types]
  @boundary_reloads [false, true]
  @boundary_depots [:open, :windowed]
  @boundary_shapes [
    {[1], []},
    {[1, 2], []},
    {[1, 2, 3], []},
    {[1], [2]},
    {[1, 2], [3]},
    {[1, 0, 2], [3]},
    {[1, 0, 2, 0, 3], []}
  ]

  defp boundary_axes do
    for scale <- @boundary_scale,
        load <- @boundary_loads,
        window <- @boundary_windows,
        fleet <- @boundary_fleets,
        reload <- @boundary_reloads,
        depot <- @boundary_depots,
        shape <- @boundary_shapes,
        valid_shape?(shape, reload),
        do: %{scale: scale, load: load, window: window, fleet: fleet, reload: reload, depot: depot, shape: shape}
  end

  defp valid_shape?({route1, _route2}, reload), do: reload or 0 not in route1

  defp boundary_plan(%{shape: {route1, route2}} = axes) do
    instance = %{
      clients: Enum.map(1..3, &boundary_client(&1, axes)),
      depot: boundary_depot(axes),
      vehicle_types: boundary_vehicle_types(axes),
      matrices: {boundary_matrix(axes.scale), boundary_matrix(axes.scale)}
    }

    routes = [{0, route1}, {second_type(axes.fleet), route2}]
    build_plan(instance, routes, [load_penalties: [7.0], tw_penalty: 3.0, dist_penalty: 5.0], axes)
  end

  defp second_type(:one_type), do: 0
  defp second_type(:two_types), do: 1

  defp boundary_client(client, %{load: load, window: window, scale: scale}) do
    {tw_early, tw_late} = boundary_window(window, client * scale)

    [
      delivery: [boundary_demand(load)],
      service_duration: 0,
      tw_early: tw_early,
      tw_late: tw_late,
      prize: 5,
      required: client != 3
    ]
  end

  defp boundary_depot(%{depot: :open}), do: []

  defp boundary_depot(%{depot: :windowed, scale: scale}),
    do: [tw_early: 2 * scale, tw_late: 4 * scale, service_duration: 2]

  defp boundary_demand(:empty), do: 0
  defp boundary_demand(:at_capacity), do: 3
  defp boundary_demand(:over_capacity), do: 4

  defp boundary_window(:open, _arrival), do: {0, :infinity}
  defp boundary_window(:exactly_met, arrival), do: {arrival, arrival}
  defp boundary_window(:missed, _arrival), do: {0, 0}

  defp boundary_vehicle_types(%{fleet: fleet, reload: reload}) do
    base = [
      num_available: 2,
      capacity: [9],
      unit_distance_cost: 1,
      reload_depots: boundary_reload_depots(reload),
      max_distance: 25
    ]

    boundary_fleet(fleet, base)
  end

  defp boundary_reload_depots(true = _reload), do: [0]
  defp boundary_reload_depots(false = _reload), do: []

  defp boundary_fleet(:one_type, base), do: [base]

  defp boundary_fleet(:two_types, base),
    do: [base, Keyword.merge(base, capacity: [3], fixed_cost: 4, unit_duration_cost: 1)]

  defp boundary_matrix(scale) do
    for i <- 0..3, do: for(j <- 0..3, do: scale * abs(i - j) + boundary_asymmetry(scale, i, j))
  end

  defp boundary_asymmetry(0 = _scale, _i, _j), do: 0
  defp boundary_asymmetry(_scale, i, j) when i > j, do: 1
  defp boundary_asymmetry(_scale, _i, _j), do: 0
end
