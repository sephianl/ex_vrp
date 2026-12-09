# Solves one SolverForge delivery-scale instance with ExVrp and writes the routes and search
# trace as JSON. See README.md.
#
#   mix run dev/delivery_scale/solve_exvrp.exs <instance.json.gz> <budget_s> <seed> <out.json> [max_no_improvement]

Logger.configure(level: :info)

defmodule DeliveryScale.ExVrp do
  @moduledoc false
  def run([instance_path, budget_s, seed, out_path | max_no_improvement]) do
    document = instance_path |> File.read!() |> :zlib.gunzip() |> Jason.decode!()
    {matrix_ms, matrix} = :timer.tc(fn -> travel_matrix(document) end, :millisecond)
    IO.puts("travel matrix built in #{matrix_ms} ms, outside the budget")

    model = build_model(document, matrix)
    {trace, on_progress} = progress_trace()

    {wall_ms, {:ok, result}} =
      :timer.tc(
        fn ->
          ExVrp.solve(
            model,
            [
              stop: ExVrp.StoppingCriteria.max_runtime(String.to_integer(budget_s)),
              seed: String.to_integer(seed),
              num_starts: 1,
              on_progress: on_progress
            ] ++ ils_params(max_no_improvement)
          )
        end,
        :millisecond
      )

    summary = %{
      solver: "ExVrp",
      variant: variant(max_no_improvement),
      instance: document["name"],
      seed: String.to_integer(seed),
      budget_s: String.to_integer(budget_s),
      wall_ms: wall_ms,
      search_ms: result.runtime,
      iterations: result.num_iterations,
      stats: Map.new(result.stats || %{}),
      feasible: result.best.is_feasible,
      distance: result.best.distance,
      num_routes: length(result.best.routes)
    }

    IO.inspect(summary)

    record = Map.merge(summary, %{routes: delivery_ids(result.best, document), progress: progress(trace)})
    File.write!(out_path, Jason.encode!(record))
  end

  def travel_matrix(document) do
    coordinates = Enum.map([document["depot"] | document["deliveries"]], &{&1["x"], &1["y"]})

    coordinates
    |> Task.async_stream(&travel_row(&1, coordinates), ordered: true, timeout: :infinity)
    |> Enum.map(fn {:ok, row} -> row end)
    |> IO.iodata_to_binary()
  end

  defp travel_row({x1, y1}, coordinates) do
    for {x2, y2} <- coordinates, into: <<>> do
      dx = x2 - x1
      dy = y2 - y1
      <<floor(:math.sqrt(dx * dx + dy * dy) / 10.0 + 0.5)::signed-little-64>>
    end
  end

  defp build_model(document, matrix) do
    fleet =
      ExVrp.Model.new()
      |> ExVrp.Model.add_depot([])
      |> ExVrp.Model.add_vehicle_type(
        num_available: document["vehicle_count"],
        capacity: [document["capacity"]],
        time_windows: [{document["departure_time"], 10_000_000}],
        start_late: document["departure_time"]
      )

    document["deliveries"]
    |> Enum.reduce(fleet, &add_delivery/2)
    |> ExVrp.Model.set_distance_matrices([matrix])
    |> ExVrp.Model.set_duration_matrices([matrix])
  end

  defp add_delivery(delivery, model) do
    ExVrp.Model.add_client(model,
      delivery: [delivery["demand"]],
      service_duration: delivery["service"],
      tw_early: delivery["min_start"],
      tw_late: delivery["max_end"] - delivery["service"]
    )
  end

  defp ils_params([]), do: []

  defp ils_params([max_no_improvement]),
    do: [ils_params: %ExVrp.IteratedLocalSearch.Params{max_no_improvement: String.to_integer(max_no_improvement)}]

  defp variant([]), do: "default"
  defp variant([max_no_improvement]), do: "max_no_improvement=#{max_no_improvement}"

  defp progress_trace do
    started_ms = System.monotonic_time(:millisecond)
    trace = :ets.new(:trace, [:public, :duplicate_bag])
    {trace, fn report -> :ets.insert(trace, {System.monotonic_time(:millisecond) - started_ms, report}) end}
  end

  defp progress(trace) do
    trace
    |> :ets.tab2list()
    |> Enum.sort()
    |> Enum.map(fn {t_ms, report} ->
      report
      |> Map.take([:stage, :iteration, :best_distance, :restarts])
      |> Map.put(:t_ms, t_ms)
    end)
  end

  defp delivery_ids(best, document) do
    ids = document["deliveries"] |> Enum.map(& &1["id"]) |> List.to_tuple()
    for route <- best.routes, do: Enum.map(route, &elem(ids, &1 - 1))
  end
end

# In a process of its own, as ExVrp before 9c079c8 did not run a single start in one: called
# from a process with a large heap it grew to 9 GB at 10,000 clients, and baselines got
# OOM-killed.
fn -> DeliveryScale.ExVrp.run(System.argv()) end |> Task.async() |> Task.await(:infinity)
