defmodule ExVrp.Fuzz.ModelSpec do
  @moduledoc """
  Small models for fuzzing the solver, described as plain maps so a failing case prints as data.

  A spec names clients by their zero-based client index and depots by their depot index; `build/1`
  turns it into an `ExVrp.Model`. Matrices are rounded Euclidean distances, scaled by `k + 1` for
  profile `k`, with durations equal to distances. Every spec this module produces is valid by
  construction: members of a mutually exclusive group are optional, a shipment's pickup is
  required when its delivery is, and no client plays two roles.

  `generator/0` draws random specs for StreamData, every integer through
  `Test.Support.BoundaryGenerators.integer_with_bounds/1` so the bounds come up often;
  `boundary_cases/0` enumerates every combination of one boundary value per feature switch on a
  three-client model; `corner_cases/0` sets every combination of the bounds of
  `numeric_ranges/0` on a two-client model.

  Only mutually exclusive client groups are generated. Depot time windows are never set: the
  search does not price them yet.
  """
  use ExUnitProperties

  import Test.Support.BoundaryGenerators

  alias ExVrp.Model

  @switches [
    shipment: [:none, :same_place, :apart],
    capacity: [:exact, :one_short],
    client_window: [:open, :pinned],
    release: [:none, :at_window_end],
    matrix: [:euclidean, :zero],
    fleet: [:one, :three],
    optional_zero_prize: [false, true],
    group: [:none, :single_optional, :required_pair],
    forbidden: [:none, :all_but_one_profile],
    same_vehicle: [:none, :all],
    reload: [:none, :once],
    vehicle_window: [:open, :tight_return, :start_pinned],
    lock: [:none, :free, :priced],
    max_distance: [:infinity, :zero]
  ]

  @doc "The boundary switches and their values, in the order `boundary_cases/0` varies them."
  def switches, do: @switches

  @doc "Every combination of one value per switch, as `{switch_values, spec}`."
  def boundary_cases do
    @switches
    |> Enum.reduce([[]], fn {switch, values}, combos ->
      for combo <- combos, value <- values, do: [{switch, value} | combo]
    end)
    |> Enum.map(fn combo -> {Enum.reverse(combo), boundary_spec(Map.new(combo))} end)
  end

  @numeric_ranges [
    demand: 0..12,
    capacity: 0..30,
    service: 0..20,
    window_start: 0..200,
    window_width: 0..200,
    release: 0..300,
    max_distance: 0..400,
    vehicle_start: 0..50,
    start_slack: 0..100
  ]

  @doc "The numeric ranges whose every corner `corner_cases/0` sets on a two-client model."
  def numeric_ranges, do: @numeric_ranges

  @doc "Every combination of the bounds of `numeric_ranges/0`, as `{corner, spec}`."
  def corner_cases, do: Enum.map(corners(@numeric_ranges), &{&1, &1 |> corner_spec() |> make_consistent()})

  defp corner_spec(corner) do
    client = %{
      delivery: [corner.demand],
      pickup: [0],
      service: corner.service,
      window: {corner.window_start, corner.window_start + corner.window_width},
      release: corner.release,
      required: true,
      prize: 100
    }

    vehicle_type = %{
      base_vehicle_type()
      | capacity: [corner.capacity],
        tw_early: corner.vehicle_start,
        start_late: corner.vehicle_start + corner.start_slack,
        max_distance: corner.max_distance
    }

    %{
      dims: 1,
      num_depots: 1,
      num_profiles: 1,
      clients: [client, client],
      vehicle_types: [vehicle_type],
      coordinates: [{0, 0}, {30, 40}, {60, 80}],
      shipments: [],
      groups: [],
      same_vehicle_groups: [],
      forbidden: [[]],
      locks: []
    }
  end

  @doc "Turns a spec into a model."
  def build(spec) do
    {model, group_of} = add_groups(depots(spec.num_depots), spec)

    model
    |> add_clients(spec, group_of)
    |> add_vehicle_types(spec)
    |> add_shipments(spec)
    |> add_same_vehicle_groups(spec)
    |> set_matrices(spec)
    |> set_forbidden(spec)
    |> set_locks(spec)
  end

  @doc "Random specs of two to eight clients mixing every feature `boundary_cases/0` switches."
  def generator do
    gen all(
          dims <- integer_with_bounds(1..2),
          num_depots <- integer_with_bounds(1..2),
          num_profiles <- integer_with_bounds(1..2),
          num_clients <- integer_with_bounds(2..8),
          clients <- list_of(client(dims), length: num_clients),
          vehicle_types <- list_of(vehicle_type(dims, num_depots, num_profiles), min_length: 1, max_length: 2),
          coordinates <- list_of(coordinate(), length: num_depots + num_clients),
          zero_matrix? <- frequency([{5, constant(false)}, {1, constant(true)}]),
          roles_seed <- integer_with_bounds(1..1_000_000)
        ) do
      %{
        dims: dims,
        num_depots: num_depots,
        num_profiles: num_profiles,
        clients: clients,
        vehicle_types: vehicle_types,
        coordinates: if(zero_matrix?, do: Enum.map(coordinates, fn _point -> {0, 0} end), else: coordinates)
      }
      |> assign_roles(roles_seed)
      |> make_consistent()
    end
  end

  defp client(dims) do
    gen all(
          delivery <- list_of(integer(0..12), length: dims),
          pickup <- list_of(frequency([{3, constant(0)}, {1, integer_with_bounds(0..8)}]), length: dims),
          service <- integer_with_bounds(0..20),
          window <- frequency([{2, constant(nil)}, {1, window()}]),
          release <- frequency([{3, constant(0)}, {1, integer_with_bounds(0..300)}]),
          required <- frequency([{3, constant(true)}, {1, constant(false)}]),
          prize <- integer_with_bounds(0..300)
        ) do
      %{
        delivery: delivery,
        pickup: pickup,
        service: service,
        window: window,
        release: release,
        required: required,
        prize: prize
      }
    end
  end

  defp window do
    gen all(early <- integer_with_bounds(0..200), width <- integer_with_bounds(0..200)) do
      {early, early + width}
    end
  end

  defp vehicle_type(dims, num_depots, num_profiles) do
    gen all(
          num_available <- integer_with_bounds(1..3),
          capacity <- list_of(integer(0..30), length: dims),
          tw_early <- integer_with_bounds(0..50),
          tw_late <- frequency([{2, constant(:infinity)}, {1, integer_with_bounds(50..600)}]),
          start_slack <- frequency([{2, constant(nil)}, {1, integer_with_bounds(0..100)}]),
          max_distance <- frequency([{3, constant(:infinity)}, {1, integer_with_bounds(0..400)}]),
          reload? <- boolean(),
          max_reloads <- member_of([:infinity, 0, 1, 2]),
          profile <- integer_with_bounds(0..(num_profiles - 1)),
          depot <- integer_with_bounds(0..(num_depots - 1)),
          fixed_cost <- integer_with_bounds(0..30),
          unit_duration_cost <- integer_with_bounds(0..1),
          name <- member_of(["", "shared"])
        ) do
      tw_late = later_of(tw_late, tw_early)

      %{
        num_available: num_available,
        capacity: capacity,
        tw_early: tw_early,
        tw_late: tw_late,
        start_late: start_late(start_slack, tw_early, tw_late),
        max_distance: max_distance,
        reload_depots: if(reload?, do: Enum.to_list(0..(num_depots - 1)), else: []),
        max_reloads: max_reloads,
        profile: profile,
        depot: depot,
        fixed_cost: fixed_cost,
        unit_duration_cost: unit_duration_cost,
        name: name
      }
    end
  end

  defp later_of(:infinity, _early), do: :infinity
  defp later_of(late, early), do: max(late, early + 1)

  defp start_late(nil, _early, _late), do: nil
  defp start_late(slack, early, :infinity), do: early + slack
  defp start_late(slack, early, late), do: min(early + slack, late)

  defp coordinate do
    gen all(x <- integer_with_bounds(0..50), y <- integer_with_bounds(0..50)) do
      {x, y}
    end
  end

  defp assign_roles(spec, seed) do
    :rand.seed(:exsss, {seed, 17, 29})
    num_clients = length(spec.clients)
    shuffled = Enum.shuffle(0..(num_clients - 1))
    {shipments, rest} = take_pairs(shuffled, Enum.random(0..div(num_clients, 2)))
    {grouped, rest} = Enum.split(rest, Enum.random(0..length(rest)))

    {same_vehicle, _rest} =
      Enum.split(Enum.shuffle(rest ++ Enum.flat_map(shipments, &Tuple.to_list/1)), Enum.random(0..2))

    num_vehicle_types = length(spec.vehicle_types)

    Map.merge(spec, %{
      shipments: Enum.map(shipments, fn {pickup, delivery} -> {pickup, delivery, random_amount(spec.dims)} end),
      groups: split_groups(grouped),
      same_vehicle_groups: if(same_vehicle == [], do: [], else: [same_vehicle]),
      forbidden:
        for(_profile <- 1..spec.num_profiles, do: Enum.filter(0..(num_clients - 1), fn _c -> :rand.uniform(6) == 1 end)),
      locks: random_locks(num_clients, num_vehicle_types)
    })
  end

  defp take_pairs(clients, count) do
    {paired, rest} = Enum.split(clients, 2 * count)
    {paired |> Enum.chunk_every(2) |> Enum.map(&List.to_tuple/1), rest}
  end

  defp random_amount(dims), do: for(_dim <- 1..dims, do: Enum.random(0..10))

  defp split_groups([]), do: []

  defp split_groups(clients) do
    {group, rest} = Enum.split(clients, Enum.random(1..length(clients)))
    [%{clients: group, required: :rand.uniform(2) == 1, mutually_exclusive: true} | split_groups(rest)]
  end

  defp random_locks(num_clients, num_vehicle_types) do
    for client <- 0..(num_clients - 1), :rand.uniform(5) == 1 do
      %{client: client, vehicle_type: Enum.random(0..(num_vehicle_types - 1)), price: Enum.random([0, 50, 5_000])}
    end
  end

  defp make_consistent(spec) do
    optional = spec.groups |> Enum.flat_map(& &1.clients) |> MapSet.new()

    required_pickups =
      for {pickup, delivery, _amount} <- spec.shipments, Enum.at(spec.clients, delivery).required, do: pickup

    clients =
      spec.clients
      |> Enum.with_index()
      |> Enum.map(fn {client, idx} -> consistent_client(client, idx in optional, idx in required_pickups) end)

    %{spec | clients: clients}
  end

  defp consistent_client(client, in_group?, required_pickup?) do
    %{
      client
      | release: released_by_window_end(client.release, client.window),
        required: required?(client.required, in_group?, required_pickup?)
    }
  end

  defp released_by_window_end(release, nil), do: release
  defp released_by_window_end(release, {_early, late}), do: min(release, late)

  defp required?(_required, true = _in_group?, _required_pickup?), do: false
  defp required?(_required, false, true = _required_pickup?), do: true
  defp required?(required, false, false), do: required

  defp boundary_spec(switches) do
    base = %{
      dims: 1,
      num_depots: 1,
      num_profiles: 1,
      clients: for(_client <- 1..3, do: base_client()),
      vehicle_types: [base_vehicle_type()],
      coordinates: [{0, 0}, {3, 4}, {6, 8}, {0, 5}],
      shipments: [],
      groups: [],
      same_vehicle_groups: [],
      forbidden: [[]],
      locks: []
    }

    @switches
    |> Enum.reduce(base, fn {switch, _values}, spec -> apply_switch(switch, Map.fetch!(switches, switch), spec) end)
    |> make_consistent()
  end

  defp base_client do
    %{delivery: [5], pickup: [0], service: 2, window: nil, release: 0, required: true, prize: 100}
  end

  defp base_vehicle_type do
    %{
      num_available: 1,
      capacity: [15],
      tw_early: 0,
      tw_late: :infinity,
      start_late: nil,
      max_distance: :infinity,
      reload_depots: [],
      max_reloads: :infinity,
      profile: 0,
      depot: 0,
      fixed_cost: 0,
      unit_duration_cost: 0,
      name: ""
    }
  end

  defp apply_switch(:capacity, :exact, spec), do: spec
  defp apply_switch(:capacity, :one_short, spec), do: update_vehicle_types(spec, &%{&1 | capacity: [14]})

  defp apply_switch(:client_window, :open, spec), do: spec
  defp apply_switch(:client_window, :pinned, spec), do: update_clients(spec, &%{&1 | window: {10, 10}})

  defp apply_switch(:release, :none, spec), do: spec
  defp apply_switch(:release, :at_window_end, spec), do: update_clients(spec, &%{&1 | release: window_end(&1.window)})

  defp apply_switch(:matrix, :euclidean, spec), do: spec

  defp apply_switch(:matrix, :zero, spec),
    do: %{spec | coordinates: Enum.map(spec.coordinates, fn _point -> {0, 0} end)}

  defp apply_switch(:fleet, :one, spec), do: spec
  defp apply_switch(:fleet, :three, spec), do: update_vehicle_types(spec, &%{&1 | num_available: 3})

  defp apply_switch(:optional_zero_prize, false, spec), do: spec

  defp apply_switch(:optional_zero_prize, true, spec), do: update_client(spec, 2, &%{&1 | required: false, prize: 0})

  defp apply_switch(:group, :none, spec), do: spec

  defp apply_switch(:group, :single_optional, spec),
    do: %{spec | groups: [%{clients: [0], required: false, mutually_exclusive: true}]}

  defp apply_switch(:group, :required_pair, spec),
    do: %{spec | groups: [%{clients: [0, 1], required: true, mutually_exclusive: true}]}

  defp apply_switch(:shipment, :none, spec), do: spec
  defp apply_switch(:shipment, :same_place, spec), do: add_boundary_shipment(spec, {3, 4})
  defp apply_switch(:shipment, :apart, spec), do: add_boundary_shipment(spec, {9, 9})

  defp apply_switch(:forbidden, :none, spec), do: spec

  defp apply_switch(:forbidden, :all_but_one_profile, spec) do
    num_clients = length(spec.clients)
    [vehicle_type] = Enum.take(spec.vehicle_types, 1)

    %{
      spec
      | num_profiles: 2,
        forbidden: [Enum.to_list(0..(num_clients - 1)), []],
        vehicle_types: [vehicle_type, %{vehicle_type | profile: 1}]
    }
  end

  defp apply_switch(:same_vehicle, :none, spec), do: spec

  defp apply_switch(:same_vehicle, :all, spec),
    do: %{spec | same_vehicle_groups: [Enum.to_list(0..(length(spec.clients) - 1))]}

  defp apply_switch(:reload, :none, spec), do: spec
  defp apply_switch(:reload, :once, spec), do: update_vehicle_types(spec, &%{&1 | reload_depots: [0], max_reloads: 1})

  defp apply_switch(:vehicle_window, :open, spec), do: spec
  defp apply_switch(:vehicle_window, :tight_return, spec), do: update_vehicle_types(spec, &%{&1 | tw_late: 20})

  defp apply_switch(:vehicle_window, :start_pinned, spec),
    do: update_vehicle_types(spec, &%{&1 | tw_early: 5, start_late: 5})

  defp apply_switch(:lock, :none, spec), do: spec
  defp apply_switch(:lock, :free, spec), do: %{spec | locks: [%{client: 1, vehicle_type: last_type(spec), price: 0}]}

  defp apply_switch(:lock, :priced, spec), do: %{spec | locks: [%{client: 1, vehicle_type: 0, price: 5_000}]}

  defp apply_switch(:max_distance, :infinity, spec), do: spec
  defp apply_switch(:max_distance, :zero, spec), do: update_vehicle_types(spec, &%{&1 | max_distance: 0})

  defp window_end(nil), do: 100
  defp window_end({_early, late}), do: late

  defp last_type(spec), do: length(spec.vehicle_types) - 1

  defp add_boundary_shipment(spec, delivery_point) do
    pickup = length(spec.clients)

    %{
      spec
      | clients: spec.clients ++ [base_client(), base_client()],
        coordinates: spec.coordinates ++ [{3, 4}, delivery_point],
        shipments: [{pickup, pickup + 1, [3]}]
    }
  end

  defp update_clients(spec, fun), do: %{spec | clients: Enum.map(spec.clients, fun)}
  defp update_client(spec, idx, fun), do: %{spec | clients: List.update_at(spec.clients, idx, fun)}
  defp update_vehicle_types(spec, fun), do: %{spec | vehicle_types: Enum.map(spec.vehicle_types, fun)}

  defp depots(num_depots),
    do: Enum.reduce(1..num_depots, Model.new(), fn _depot, model -> Model.add_depot(model, []) end)

  defp add_groups(model, spec), do: Enum.reduce(spec.groups, {model, %{}}, &add_group/2)

  defp add_group(group, {model, group_of}) do
    {model, group_idx} =
      Model.add_client_group(model, required: group.required, mutually_exclusive: group.mutually_exclusive)

    {model, Map.merge(group_of, Map.new(group.clients, &{&1, group_idx}))}
  end

  defp add_clients(model, spec, group_of) do
    spec.clients
    |> Enum.with_index()
    |> Enum.reduce(model, fn {client, idx}, acc -> Model.add_client(acc, client_options(client, group_of[idx])) end)
  end

  defp client_options(client, group) do
    {tw_early, tw_late} = client.window || {0, :infinity}

    [
      delivery: client.delivery,
      pickup: client.pickup,
      service_duration: client.service,
      tw_early: tw_early,
      tw_late: tw_late,
      release_time: client.release,
      required: client.required,
      prize: client.prize,
      group: group
    ]
  end

  defp add_vehicle_types(model, spec),
    do: Enum.reduce(spec.vehicle_types, model, &Model.add_vehicle_type(&2, vehicle_type_options(&1)))

  defp vehicle_type_options(vehicle_type) do
    base = [
      num_available: vehicle_type.num_available,
      capacity: vehicle_type.capacity,
      start_depot: vehicle_type.depot,
      end_depot: vehicle_type.depot,
      time_windows: [{vehicle_type.tw_early, vehicle_type.tw_late}],
      max_distance: vehicle_type.max_distance,
      reload_depots: vehicle_type.reload_depots,
      max_reloads: vehicle_type.max_reloads,
      profile: vehicle_type.profile,
      fixed_cost: vehicle_type.fixed_cost,
      unit_duration_cost: vehicle_type.unit_duration_cost,
      name: vehicle_type.name
    ]

    with_start_late(base, vehicle_type.start_late)
  end

  defp with_start_late(options, nil), do: options
  defp with_start_late(options, start_late), do: Keyword.put(options, :start_late, start_late)

  defp add_shipments(model, spec),
    do:
      Enum.reduce(spec.shipments, model, fn {pickup, delivery, amount}, acc ->
        Model.add_shipment(acc, pickup, delivery, amount)
      end)

  defp add_same_vehicle_groups(model, spec),
    do: Enum.reduce(spec.same_vehicle_groups, model, &Model.add_same_vehicle_group(&2, &1))

  defp set_matrices(model, spec) do
    base = for from <- spec.coordinates, do: for(to <- spec.coordinates, do: euclidean(from, to))
    matrices = for profile <- 0..(spec.num_profiles - 1), do: scale_matrix(base, profile + 1)

    model
    |> Model.set_distance_matrices(matrices)
    |> Model.set_duration_matrices(matrices)
  end

  defp scale_matrix(matrix, factor), do: Enum.map(matrix, fn row -> Enum.map(row, &(&1 * factor)) end)

  defp euclidean({x1, y1}, {x2, y2}), do: round(:math.sqrt((x2 - x1) ** 2 + (y2 - y1) ** 2))

  defp set_forbidden(model, %{forbidden: forbidden, num_depots: num_depots}) do
    Model.set_forbidden(model, Enum.map(forbidden, fn clients -> Enum.map(clients, &(&1 + num_depots)) end))
  end

  defp set_locks(model, %{locks: locks, num_depots: num_depots}) do
    Model.set_vehicle_locks(
      model,
      Enum.map(locks, &%{location: &1.client + num_depots, vehicle_type: &1.vehicle_type, price: &1.price})
    )
  end
end
