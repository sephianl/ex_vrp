defmodule ExVrp.MoveOracle do
  @moduledoc """
  Applies a search move to freshly built search routes and measures what it changed, with a cost
  model the move's own evaluation does not share.

  A plan is a model's `problem_data`, a cost evaluator and routes as `{vehicle_type, visits}`,
  where a depot inside `visits` is a reload. Every move gets its own copy of the routes, built by
  `ExVrp.Native.make_search_route_nif/4`, since applying one changes them in place.

  The cost after a move is not read back from the search routes. Their visits are rebuilt as an
  `ExVrp` solution, whose penalised cost comes from the non-search `Route`.
  """

  alias ExVrp.Native

  @doc "Builds the plan's routes as search routes, in order."
  def search_routes(%{data: data, routes: routes}) do
    routes
    |> Enum.with_index()
    |> Enum.map(fn {{vehicle_type, visits}, idx} -> Native.make_search_route_nif(data, visits, idx, vehicle_type) end)
  end

  @doc "The penalised cost of a solution made of these search routes' visits."
  def penalised_cost(%{data: data, evaluator: evaluator}, search_routes) do
    routes =
      search_routes
      |> Enum.reject(&Native.search_route_empty_nif/1)
      |> Enum.map(&{Native.search_route_vehicle_type_nif(&1), warm_start_visits(&1)})

    {:ok, solution} = Native.create_solution_from_routes_with_types(data, routes)
    Native.solution_penalised_cost(solution, evaluator)
  end

  @doc "Recomputes every search route after a move changed them."
  def update_all(search_routes), do: Enum.each(search_routes, &Native.search_route_update_nif/1)

  @doc "Node `idx` of route `route_idx`."
  def node(search_routes, {route_idx, idx}),
    do: Native.search_route_get_node_nif(Enum.at(search_routes, route_idx), idx)

  @doc "Every `{route_idx, idx}` of a client in the plan's routes."
  def client_positions(%{routes: routes} = plan) do
    for {{_vehicle_type, visits}, route_idx} <- Enum.with_index(routes),
        {location, offset} <- Enum.with_index(visits, 1),
        location >= plan.num_depots,
        do: {route_idx, offset}
  end

  @doc "Every `{route_idx, idx}` a node can follow: each route's start depot and its visits."
  def anchor_positions(%{routes: routes}) do
    for {{_vehicle_type, visits}, route_idx} <- Enum.with_index(routes),
        offset <- 0..length(visits),
        do: {route_idx, offset}
  end

  @doc """
  Every anchor position but a reload depot: what the search hands `SwapTails` as V, a client or
  a start depot. `SwapTails::evaluate` asserts as much.
  """
  def anchor_positions_without_reload_depots(%{routes: routes} = plan) do
    for {{_vehicle_type, visits}, route_idx} <- Enum.with_index(routes),
        {location, offset} <- Enum.with_index([:start_depot | visits]),
        location == :start_depot or location >= plan.num_depots,
        do: {route_idx, offset}
  end

  @doc "The clients no route of the plan visits."
  def unrouted_clients(%{routes: routes} = plan) do
    routed = MapSet.new(for {_vehicle_type, visits} <- routes, location <- visits, do: location)
    Enum.reject(plan.num_depots..(plan.num_locations - 1)//1, &MapSet.member?(routed, &1))
  end

  defp warm_start_visits(search_route) do
    search_route
    |> inner_nodes()
    |> Enum.reduce([%{reload_depot: nil, clients: []}], &add_to_trips/2)
    |> Enum.map(&%{&1 | clients: Enum.reverse(&1.clients)})
    |> Enum.reverse()
    |> as_visits()
  end

  defp inner_nodes(search_route) do
    for idx <- 1..(Native.search_route_size_nif(search_route) - 2)//1 do
      node = Native.search_route_get_node_nif(search_route, idx)
      {visit_kind(Native.search_node_is_reload_depot_nif(node)), Native.search_node_client_nif(node)}
    end
  end

  defp visit_kind(true = _reload_depot), do: :reload
  defp visit_kind(false = _reload_depot), do: :client

  defp add_to_trips({:reload, depot}, trips), do: [%{reload_depot: depot, clients: []} | trips]
  defp add_to_trips({:client, client}, [trip | trips]), do: [%{trip | clients: [client | trip.clients]} | trips]

  defp as_visits([%{clients: clients}]), do: clients
  defp as_visits(trips), do: {:trips, trips}
end
