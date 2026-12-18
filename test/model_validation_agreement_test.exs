defmodule ExVrp.ModelValidationAgreementTest do
  @moduledoc """
  `ExVrp.Model.validate/1` and the solver agree on which models are solvable.

  Whatever a model holds, `validate/1` returns `:ok` or `{:error, reasons}` and never raises. A
  model it rejects gets the same error from `to_problem_data/1`. A model it accepts converts with
  `to_problem_data/1` and survives a few solver iterations, finishing in time, with a cost and a
  penalised cost that did not wrap around. `to_native_model/1` is never called on a rejected
  model: its docs say only to pass a model `validate/1` accepts.

  Two kinds of input, as bugs hide in both. Random models put a value of any shape in any field.
  The sweeps go through every combination of the boundary values of a few related fields at a
  time (`@numbers` for amounts and times, `indices/1` for indices, list shapes for dimensions),
  starting from one valid model, and list every combination that disagrees.

  A vehicle count stays at most 100 (`@vehicle_counts`, `random_vehicle_type/0`): `validate/1`
  accepts any positive count, and the solver allocates a route per vehicle, so a few million
  vehicles take seconds per iteration and 2^44 never returns. Where to bound it is an open
  question, not something this test settles.

  Random integers come from `Test.Support.BoundaryGenerators.integer_with_bounds/1`, so the ends
  of each range come up a third of the time; the values no range covers (`:infinity`, wrong
  types) are listed. The sweeps run on every core.

  `ExVrp.ModelNativeLawsTest` proves which indices an accepted model can hold and
  `ExVrp.MagnitudesTest` pins the overflow bounds; this test checks the two sides against each
  other.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Test.Support.BoundaryGenerators

  alias ExVrp.IteratedLocalSearch.Result
  alias ExVrp.Magnitudes
  alias ExVrp.Matrix
  alias ExVrp.Model
  alias ExVrp.PenaltyManager
  alias ExVrp.Solution

  @moduletag :nif_required
  @moduletag timeout: 300_000

  @int_max 9_223_372_036_854_775_807
  @max_value 17_592_186_044_416
  @numbers [-1, 0, 1, @max_value - 1, @max_value, @max_value + 1, @int_max, :infinity, 1.5, nil, :soon]
  @shapes [[], [1], [1, 2], 1, nil, :soon, %{}, {1, 2}]
  @vehicle_counts [-1, 0, 1, 2, 100, @int_max + 1, :infinity, 1.5, nil, :soon]
  @solve_timeout 30_000

  setup_all do
    assert Magnitudes.max_value() == @max_value
    :ok
  end

  describe "sweeps over every combination of boundary values" do
    test "a client's time window and release time" do
      assert_agree(sweep([client(0, :tw_early), client(0, :tw_late), client(0, :release_time)]))
    end

    test "a client's service against the depot's and the vehicle's horizons" do
      assert_agree(sweep([client(0, :service_duration), depot(0, :tw_late), vehicle(0, :shift_duration)]))
    end

    test "a client's delivery and pickup against the vehicle's capacity" do
      assert_agree(sweep([client_amount(0, :delivery), client_amount(0, :pickup), vehicle_capacity(0)]))
    end

    test "the shapes of the load dimensions" do
      shapes = [[], [0], [1], [@int_max], [1, 1]]

      assert_agree(
        sweep([
          {"client.delivery", shapes, &put_client(&1, 0, :delivery, &2)},
          {"client.pickup", shapes, &put_client(&1, 0, :pickup, &2)},
          {"vehicle.capacity", shapes, &put_vehicle(&1, 0, :capacity, &2)}
        ])
      )
    end

    test "an optional client's prize against the vehicle's fixed cost" do
      assert_agree(
        sweep([
          client(1, :prize),
          vehicle(0, :fixed_cost),
          {"client.required", [true, false], &put_client(&1, 1, :required, &2)}
        ])
      )
    end

    test "a vehicle's time window and latest start" do
      assert_agree(sweep([vehicle(0, :tw_early), vehicle(0, :tw_late), vehicle(0, :start_late)]))
    end

    test "a vehicle's overtime" do
      assert_agree(sweep([vehicle(0, :max_duration), vehicle(0, :unit_overtime_cost), vehicle(0, :overtime_start)]))
    end

    test "a vehicle's distance limits and distance cost" do
      assert_agree(
        sweep([vehicle(0, :max_distance), vehicle(0, :max_distance_per_trip), vehicle(0, :unit_distance_cost)])
      )
    end

    test "a vehicle's duration cost, reloads and count" do
      counts = {"vehicle0.num_available", @vehicle_counts, &put_vehicle(&1, 0, :num_available, &2)}
      assert_agree(sweep([vehicle(0, :unit_duration_cost), vehicle(0, :max_reloads), counts]))
    end

    test "a vehicle's drive limits" do
      assert_agree(sweep([vehicle(0, :max_drive), vehicle(0, :max_drive_between_breaks), vehicle(0, :break_duration)]))
    end

    test "a vehicle's work limits and carries" do
      assert_agree(
        sweep([vehicle(0, :max_work_between_breaks), vehicle(0, :work_carry_in), vehicle(0, :drive_carry_in)])
      )
    end

    test "a vehicle's forbidden window" do
      assert_agree(sweep([forbidden_window_edge(0), forbidden_window_edge(1)]))
    end

    test "a depot's time window and reload cost" do
      assert_agree(sweep([depot(0, :tw_early), depot(0, :tw_late), depot(0, :reload_cost)]))
    end

    test "a reload depot's service, under a vehicle that reloads" do
      reloading = put_vehicle(base_model(), 0, :reload_depots, [0])
      assert_agree(sweep([depot(0, :service_duration), vehicle(0, :max_reloads)], reloading))
    end

    test "a distance and a duration matrix cell, in list form" do
      assert_agree(sweep([matrix_cell(:distance_matrices), matrix_cell(:duration_matrices)]))
    end

    test "a distance matrix cell in binary form" do
      cells = Enum.filter(@numbers, &is_integer/1)
      assert_agree(sweep([{"binary distance cell", cells, &put_binary_distance_cell/2}]))
    end

    test "a penalty cell" do
      assert_agree(sweep([{"penalty cell", @numbers, &put_penalty_cell/2}]))
    end

    test "a vehicle type's depots and profile" do
      assert_agree(sweep([vehicle_index(:start_depot, 0), vehicle_index(:end_depot, 0), vehicle_index(:profile, 0)]))
    end

    test "a reload depot and a client group" do
      assert_agree(
        sweep([
          {"vehicle.reload_depots", indices(0), &put_vehicle(&1, 0, :reload_depots, [&2])},
          {"client.group", [nil | indices(0)], &put_grouped_client/2}
        ])
      )
    end

    test "a shipment's pickup and delivery" do
      assert_agree(sweep([shipment_end(:pickup), shipment_end(:delivery)]))
    end

    test "a vehicle lock and a forbidden client" do
      assert_agree(
        sweep([
          {"lock.location", indices(2), &put_lock(&1, :location, &2)},
          {"lock.vehicle_type", indices(0), &put_lock(&1, :vehicle_type, &2)},
          {"forbidden client", indices(2), &Model.set_forbidden(&1, [[&2]])}
        ])
      )
    end

    test "a same-vehicle group" do
      assert_agree(sweep([same_vehicle_member(0), same_vehicle_member(1)]))
    end

    test "the shapes of a shipment's amount, the vehicle's capacity and a shipped client's group" do
      assert_agree(
        sweep([
          {"shipment.amount", @shapes, &put_shipment(&1, :amount, &2)},
          {"vehicle.capacity", @shapes, &put_vehicle(&1, 0, :capacity, &2)},
          {"client.group", [nil, 0, 1.5, :soon], &put_grouped_client/2}
        ])
      )
    end

    test "the shape of a same-vehicle group's clients" do
      assert_agree(sweep([{"same_vehicle_groups clients", @shapes, &put_same_vehicle_clients/2}]))
    end
  end

  describe "random models" do
    property "of any shape: validate/1 never raises, and the solver agrees with its verdict" do
      check all(model <- random_model(), max_runs: 300) do
        assert disagreement(model) == nil
      end
    end

    property "within range: the solver agrees with validate/1, and solves what it accepts" do
      check all(model <- in_range_model(), max_runs: 300) do
        assert disagreement(model) == nil
      end
    end

    test "most models within range are accepted, so the property above reaches the solver" do
      accepted = in_range_model() |> Enum.take(300) |> Enum.count(&(Model.validate(&1) == :ok))
      assert accepted >= 100, "only #{accepted} of 300 models within range were accepted"
    end
  end

  defp assert_agree(cases) do
    failures =
      cases
      |> Task.async_stream(&labelled_disagreement/1, ordered: false, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, failure} -> failure end)

    assert failures == [], "#{length(failures)} of #{length(cases)} combinations disagree:\n#{format(failures)}"
  end

  defp labelled_disagreement({label, model}), do: model |> disagreement() |> labelled(label)

  defp labelled(nil, _label), do: []
  defp labelled(failure, label), do: [{label, failure}]

  defp format(failures), do: Enum.map_join(failures, "\n", &inspect(&1, limit: 20, printable_limit: 200))

  defp disagreement(model), do: model |> run(&Model.validate/1) |> verdict_disagreement(model)

  defp verdict_disagreement({:raised, error}, _model), do: {:validate_raised, error}
  defp verdict_disagreement({:returned, :ok}, model), do: accepted_disagreement(model)

  defp verdict_disagreement({:returned, {:error, [_reason | _more] = reasons} = error}, model),
    do: rejected_disagreement(reasons_are_strings(reasons), run(model, &Model.to_problem_data/1), error)

  defp verdict_disagreement({:returned, other}, _model), do: {:validate_returned, other}

  defp reasons_are_strings(reasons), do: Enum.all?(reasons, &is_binary/1)

  defp rejected_disagreement(false, _conversion, error), do: {:reasons_not_strings, error}
  defp rejected_disagreement(true, {:returned, error}, error), do: nil
  defp rejected_disagreement(true, conversion, _error), do: {:rejected_but_to_problem_data, conversion}

  defp accepted_disagreement(model), do: model |> run(&Model.to_problem_data/1) |> conversion_disagreement(model)

  defp conversion_disagreement({:returned, {:ok, problem_data}}, model) when is_reference(problem_data),
    do: model |> solve_briefly() |> solve_disagreement()

  defp conversion_disagreement(conversion, _model), do: {:accepted_but_to_problem_data, conversion}

  defp solve_briefly(model) do
    task = Task.async(fn -> run(model, &ExVrp.solve(&1, max_iterations: 3, seed: 1, num_starts: 1)) end)
    Task.yield(task, @solve_timeout) || Task.shutdown(task, :brutal_kill) || :timeout
  end

  defp solve_disagreement({:ok, {:returned, {:ok, %Result{} = result}}}), do: cost_disagreement(result)
  defp solve_disagreement({:ok, outcome}), do: {:accepted_but_solve, outcome}
  defp solve_disagreement(:timeout), do: {:accepted_but_solve, :timeout}
  defp solve_disagreement(exit), do: {:accepted_but_solve, exit}

  defp cost_disagreement(%Result{best: best} = result) do
    {:ok, evaluator} = best.problem_data |> PenaltyManager.init_from() |> PenaltyManager.max_cost_evaluator()
    costs = %{cost: Result.cost(result), penalised: Solution.penalised_cost(best, evaluator)}
    if unwrapped?(costs), do: nil, else: {:accepted_but_cost_wrapped, costs}
  end

  defp unwrapped?(%{cost: cost, penalised: penalised}),
    do: (cost == :infinity or (is_integer(cost) and cost >= 0)) and is_integer(penalised) and penalised >= 0

  defp run(model, fun) do
    {:returned, fun.(model)}
  rescue
    error -> {:raised, error}
  catch
    kind, reason -> {:raised, {kind, reason}}
  end

  defp sweep(axes, model \\ base_model()) do
    for values <- combinations(Enum.map(axes, &axis_values/1)) do
      {labels(axes, values), apply_axes(axes, values, model)}
    end
  end

  defp axis_values({_label, values, _put}), do: values

  defp combinations([]), do: [[]]
  defp combinations([values | rest]), do: for(value <- values, tail <- combinations(rest), do: [value | tail])

  defp labels(axes, values), do: Enum.zip_with(axes, values, fn {label, _values, _put}, value -> {label, value} end)

  defp apply_axes(axes, values, model),
    do: Enum.zip_reduce(axes, values, model, fn {_label, _values, put}, value, acc -> put.(acc, value) end)

  defp client(index, field), do: {"client#{index}.#{field}", @numbers, &put_client(&1, index, field, &2)}

  defp client_amount(index, field), do: {"client#{index}.#{field}", @numbers, &put_client(&1, index, field, [&2])}

  defp vehicle(index, field), do: {"vehicle#{index}.#{field}", @numbers, &put_vehicle(&1, index, field, &2)}

  defp vehicle_capacity(index), do: {"vehicle#{index}.capacity", @numbers, &put_vehicle(&1, index, :capacity, [&2])}

  defp vehicle_index(field, last), do: {"vehicle.#{field}", indices(last), &put_vehicle(&1, 0, field, &2)}

  defp depot(index, field), do: {"depot#{index}.#{field}", @numbers, &put_depot(&1, index, field, &2)}

  defp forbidden_window_edge(edge),
    do: {"vehicle.forbidden_windows edge #{edge}", @numbers, &put_forbidden_window_edge(&1, edge, &2)}

  defp matrix_cell(field), do: {"#{field} cell", @numbers, &put_list_cell(&1, field, &2)}

  defp shipment_end(field), do: {"shipment.#{field}", indices(2), &put_shipment(&1, field, &2)}

  defp same_vehicle_member(position),
    do: {"same_vehicle_groups member #{position}", indices(2), &put_same_vehicle_member(&1, position, &2)}

  defp indices(last), do: [-1, 0, last, last + 1, 1.5, nil, :soon]

  defp base_model do
    Model.new()
    |> Model.add_depot([])
    |> Model.add_vehicle_type(num_available: 1, capacity: [10])
    |> Model.add_client(delivery: [1])
    |> Model.add_client(delivery: [1], required: false, prize: 5)
    |> Model.set_distance_matrices([[[0, 2, 3], [2, 0, 1], [3, 1, 0]]])
    |> Model.set_duration_matrices([[[0, 2, 3], [2, 0, 1], [3, 1, 0]]])
  end

  defp put_client(%Model{clients: clients} = model, index, field, value),
    do: %{model | clients: List.update_at(clients, index, &Map.put(&1, field, value))}

  defp put_vehicle(%Model{vehicle_types: types} = model, index, field, value),
    do: %{model | vehicle_types: List.update_at(types, index, &Map.put(&1, field, value))}

  defp put_depot(%Model{depots: depots} = model, index, field, value),
    do: %{model | depots: List.update_at(depots, index, &Map.put(&1, field, value))}

  defp put_forbidden_window_edge(%Model{vehicle_types: [type | _rest]} = model, edge, value) do
    window = type.forbidden_windows |> List.first({100, 200}) |> put_elem(edge, value)
    put_vehicle(model, 0, :forbidden_windows, [window])
  end

  defp put_list_cell(model, field, value) do
    [matrix] = Map.fetch!(model, field)
    Map.put(model, field, [List.update_at(matrix, 0, &List.replace_at(&1, 1, value))])
  end

  defp put_binary_distance_cell(model, value),
    do: %{model | distance_matrices: [Matrix.from_lists([[0, value, 3], [2, 0, 1], [3, 1, 0]])]}

  defp put_penalty_cell(model, value), do: Model.set_penalties(model, [[0, value, 0]])

  defp put_grouped_client(model, nil), do: model

  defp put_grouped_client(model, group) do
    {model, _group} = Model.add_client_group(model, required: false)
    put_client(model, 1, :group, group)
  end

  defp put_shipment(%Model{shipments: []} = model, field, value),
    do: put_shipment(%{model | shipments: [%ExVrp.Shipment{pickup: 1, delivery: 2, amount: [1]}]}, field, value)

  defp put_shipment(%Model{shipments: [shipment]} = model, field, value),
    do: %{model | shipments: [Map.put(shipment, field, value)]}

  defp put_lock(%Model{vehicle_locks: []} = model, field, value),
    do: put_lock(%{model | vehicle_locks: [%{location: 1, vehicle_type: 0, price: 0}]}, field, value)

  defp put_lock(%Model{vehicle_locks: [lock]} = model, field, value),
    do: %{model | vehicle_locks: [Map.put(lock, field, value)]}

  defp put_same_vehicle_clients(model, clients),
    do: %{model | same_vehicle_groups: [%ExVrp.SameVehicleGroup{clients: clients}]}

  defp put_same_vehicle_member(%Model{same_vehicle_groups: []} = model, position, value),
    do:
      put_same_vehicle_member(
        %{model | same_vehicle_groups: [%ExVrp.SameVehicleGroup{clients: [1, 2]}]},
        position,
        value
      )

  defp put_same_vehicle_member(%Model{same_vehicle_groups: [group]} = model, position, value),
    do: %{model | same_vehicle_groups: [%{group | clients: List.replace_at(group.clients, position, value)}]}

  defp random_model do
    gen all(
          depots <- list_of(random_depot(), min_length: 1, max_length: 2),
          clients <- list_of(random_client(), max_length: 3),
          types <- list_of(random_vehicle_type(), min_length: 1, max_length: 2),
          num_locations = length(depots) + length(clients),
          matrices <- random_matrices(num_locations),
          relations <- random_relations(num_locations, length(types))
        ) do
      struct(%Model{depots: depots, clients: clients, vehicle_types: types}, matrices ++ relations)
    end
  end

  defp in_range_model do
    gen all(
          horizon <- member_of([10, 1_000, @max_value]),
          num_clients <- integer_with_bounds(0..4),
          depots <- list_of(in_range_depot(horizon), min_length: 1, max_length: 2),
          clients <- list_of(in_range_client(horizon), length: num_clients),
          types <- list_of(in_range_vehicle_type(horizon, length(depots)), min_length: 1, max_length: 2),
          num_locations = length(depots) + num_clients,
          distances <- in_range_matrix(num_locations, horizon),
          durations <- in_range_matrix(num_locations, horizon)
        ) do
      %Model{
        depots: depots,
        clients: clients,
        vehicle_types: types,
        distance_matrices: [distances],
        duration_matrices: [durations]
      }
    end
  end

  defp in_range_depot(horizon) do
    gen all(window <- in_range_window(horizon), reload_cost <- integer_with_bounds(0..horizon)) do
      {tw_early, tw_late} = window
      %ExVrp.Depot{tw_early: tw_early, tw_late: tw_late, reload_cost: reload_cost}
    end
  end

  defp in_range_client(horizon) do
    gen all(
          window <- in_range_window(horizon),
          service_duration <- integer_with_bounds(0..horizon),
          release_time <- integer_with_bounds(0..horizon),
          load <- integer_with_bounds(0..horizon),
          prize <- integer_with_bounds(0..horizon),
          required <- boolean()
        ) do
      {tw_early, tw_late} = window

      %ExVrp.Client{
        delivery: [load],
        tw_early: tw_early,
        tw_late: tw_late,
        service_duration: service_duration,
        release_time: min(release_time, limit_value(tw_late)),
        prize: prize,
        required: required
      }
    end
  end

  defp in_range_vehicle_type(horizon, num_depots) do
    gen all(
          num_available <- integer_with_bounds(1..3),
          capacity <- one_of([integer_with_bounds(0..horizon), constant(@int_max)]),
          window <- in_range_window(horizon),
          depots <- list_of(integer_with_bounds(0..(num_depots - 1)), length: 2),
          limits <- list_of(in_range_limit(horizon), length: 3),
          costs <- list_of(integer_with_bounds(0..3), length: 3)
        ) do
      {tw_early, tw_late} = window
      [start_depot, end_depot] = depots
      [shift_duration, max_distance, max_duration] = limits
      [fixed_cost, unit_distance_cost, unit_duration_cost] = costs

      %ExVrp.VehicleType{
        num_available: num_available,
        capacity: [capacity],
        tw_early: tw_early,
        tw_late: tw_late,
        start_depot: start_depot,
        end_depot: end_depot,
        shift_duration: shift_duration,
        max_distance: max_distance,
        max_duration: max_duration,
        fixed_cost: fixed_cost,
        unit_distance_cost: unit_distance_cost,
        unit_duration_cost: unit_duration_cost
      }
    end
  end

  defp in_range_window(horizon) do
    gen all(tw_early <- integer_with_bounds(0..horizon), tw_late <- in_range_limit(horizon)) do
      {tw_early, max_limit(tw_early, tw_late)}
    end
  end

  defp in_range_limit(horizon), do: one_of([constant(:infinity), integer_with_bounds(0..horizon)])

  defp max_limit(_tw_early, :infinity), do: :infinity
  defp max_limit(tw_early, tw_late), do: max(tw_early, tw_late)

  defp limit_value(:infinity), do: @int_max
  defp limit_value(limit), do: limit

  defp in_range_matrix(num_locations, horizon) do
    gen all(cells <- list_of(integer_with_bounds(0..horizon), length: num_locations * num_locations)) do
      for {row, from} <- cells |> Enum.chunk_every(num_locations) |> Enum.with_index() do
        List.replace_at(row, from, 0)
      end
    end
  end

  defp random_depot do
    gen all(
          tw_early <- value(),
          tw_late <- value(),
          service_duration <- value(),
          reload_cost <- value()
        ) do
      %ExVrp.Depot{tw_early: tw_early, tw_late: tw_late, service_duration: service_duration, reload_cost: reload_cost}
    end
  end

  defp random_client do
    gen all(
          delivery <- amounts(),
          pickup <- amounts(),
          times <- fixed_list([value(), value(), value(), value()]),
          prize <- value(),
          required <- one_of([boolean(), value()]),
          group <- one_of([constant(nil), integer_with_bounds(-1..2), value()])
        ) do
      [service_duration, tw_early, tw_late, release_time] = times

      %ExVrp.Client{
        delivery: delivery,
        pickup: pickup,
        service_duration: service_duration,
        tw_early: tw_early,
        tw_late: tw_late,
        release_time: release_time,
        prize: prize,
        required: required,
        group: group
      }
    end
  end

  defp random_vehicle_type do
    gen all(
          num_available <- one_of([integer_with_bounds(-1..3), filter(value(), &(not is_integer(&1)))]),
          capacity <- frequency([{6, list_of(cell(), max_length: 2)}, {1, value()}]),
          depots <- fixed_list([value(), value()]),
          reload_depots <- one_of([list_of(value(), max_length: 2), value()]),
          limits <- fixed_list(List.duplicate(value(), 8)),
          costs <- fixed_list(List.duplicate(value(), 4)),
          forbidden_windows <- list_of(tuple({value(), value()}), max_length: 2)
        ) do
      [start_depot, end_depot] = depots
      [tw_early, tw_late, shift_duration, max_distance, max_reloads, start_late, max_duration, overtime_start] = limits
      [fixed_cost, unit_distance_cost, unit_duration_cost, unit_overtime_cost] = costs

      %ExVrp.VehicleType{
        num_available: num_available,
        capacity: capacity,
        start_depot: start_depot,
        end_depot: end_depot,
        reload_depots: reload_depots,
        tw_early: tw_early,
        tw_late: tw_late,
        shift_duration: shift_duration,
        max_distance: max_distance,
        max_reloads: max_reloads,
        start_late: start_late,
        max_duration: max_duration,
        overtime_start: overtime_start,
        fixed_cost: fixed_cost,
        unit_distance_cost: unit_distance_cost,
        unit_duration_cost: unit_duration_cost,
        unit_overtime_cost: unit_overtime_cost,
        forbidden_windows: forbidden_windows
      }
    end
  end

  defp random_matrices(num_locations) do
    gen all(
          distances <- matrix(num_locations),
          durations <- matrix(num_locations),
          binary <- boolean()
        ) do
      [distance_matrices: [as_binary(distances, binary)], duration_matrices: [durations]]
    end
  end

  defp as_binary(rows, true) when is_list(rows) do
    if Enum.all?(
         rows,
         &(is_list(&1) and Enum.all?(&1, fn cell -> is_integer(cell) and cell in -@int_max..@int_max end))
       ),
       do: Matrix.from_lists(rows),
       else: rows
  end

  defp as_binary(rows, _binary), do: rows

  defp matrix(num_locations) do
    frequency([
      {6, list_of(list_of(cell(), length: num_locations), length: num_locations)},
      {1, list_of(list_of(cell(), max_length: num_locations + 1), max_length: num_locations + 1)},
      {1, value()}
    ])
  end

  defp cell, do: frequency([{8, integer_with_bounds(0..20)}, {2, value()}])

  defp random_relations(num_locations, num_types) do
    gen all(
          shipments <- list_of(random_shipment(num_locations), max_length: 2),
          same_vehicle_groups <- list_of(members(num_locations), max_length: 2),
          client_groups <- list_of(random_client_group(num_locations), max_length: 2),
          locks <- list_of(random_lock(num_locations, num_types), max_length: 2),
          forbidden <- one_of([constant([]), list_of(list_of(index(num_locations), max_length: 2), max_length: 2)]),
          penalties <- one_of([constant([]), list_of(list_of(cell(), length: num_locations), length: 1)])
        ) do
      [
        shipments: shipments,
        same_vehicle_groups: Enum.map(same_vehicle_groups, &%ExVrp.SameVehicleGroup{clients: &1}),
        client_groups: client_groups,
        vehicle_locks: locks,
        forbidden: forbidden,
        penalties: penalties
      ]
    end
  end

  defp random_shipment(num_locations) do
    gen all(
          pickup <- index(num_locations),
          delivery <- index(num_locations),
          amount <- frequency([{6, list_of(cell(), min_length: 1, max_length: 2)}, {1, value()}])
        ) do
      %ExVrp.Shipment{pickup: pickup, delivery: delivery, amount: amount}
    end
  end

  defp random_client_group(num_locations) do
    gen all(clients <- members(num_locations), required <- boolean()) do
      %ExVrp.ClientGroup{clients: clients, required: required, mutually_exclusive: not required}
    end
  end

  defp random_lock(num_locations, num_types) do
    gen all(location <- index(num_locations), vehicle_type <- index(num_types), price <- value()) do
      %{location: location, vehicle_type: vehicle_type, price: price}
    end
  end

  defp members(num_locations), do: frequency([{6, list_of(index(num_locations), max_length: 3)}, {1, value()}])

  defp index(count), do: frequency([{6, integer_with_bounds(-1..count)}, {1, value()}])

  defp amounts, do: frequency([{6, list_of(cell(), length: 1)}, {1, list_of(cell(), max_length: 2)}, {1, value()}])

  defp value do
    frequency([
      {6, member_of(@numbers)},
      {3, integer_with_bounds(0..1_000)},
      {1, integer_with_bounds((-@int_max - 1)..@int_max)},
      {1, float()},
      {1, string(:alphanumeric, max_length: 2)},
      {1, constant([])},
      {1, constant(%{})},
      {1, constant({1, 2})}
    ])
  end
end
