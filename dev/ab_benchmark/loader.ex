defmodule ExVrp.ABBenchmark.Loader do
  @moduledoc """
  Loads a corpus entry into an `ExVrp.ABBenchmark.Instance`: the model, and the
  penalty bounds it has to be solved under. VRPLIB entries go through `ExVrp.Read`;
  ETF entries are base64-decoded, deserialized, and migrated so fields added after
  capture get default values.

  A production capture is either a bare `ExVrp.Model` or a map holding the model and
  the `ExVrp.PenaltyManager.Params` Zelo solved it with. The bounds belong to the
  capture because they follow its cost scale: Zelo models are priced in micro-euros,
  where the default ceiling of 100 000 per unit of time warp makes a vehicle's fixed
  cost worth hours of lateness, so solving such a model under the defaults measures
  a regime production never runs in. Only the bounds are taken from it: Zelo sets
  nothing else, so the rest of a capture's params are the defaults of the release that
  captured it, and the A/B has to measure this release's. A bare model is solved under
  the defaults. A capture of
  Zelo adding orders to a planned day also holds the routes it started from
  (`:initial_routes`), since that solve only ever starts from them.

  ETF deserialization runs without `[:safe]` on purpose: these are trusted,
  repo-local production model snapshots that legitimately carry atoms not yet
  loaded in a fresh VM, which `[:safe]` would reject.

  A `:production_breaks` entry is its production snapshot with the same limits
  between breaks on every vehicle type. The snapshots' durations are seconds.
  A `:production_shipments` entry is its snapshot with some clients paired into
  shipments: each pair's delivery takes its load from the pickup rather than
  the depot.
  """

  alias ExVrp.ABBenchmark.Corpus
  alias ExVrp.ABBenchmark.Instance
  alias ExVrp.Model
  alias ExVrp.PenaltyManager
  alias ExVrp.Read

  @break_limits [break_duration: 1_800, max_drive_between_breaks: 14_400, max_work_between_breaks: 18_000]
  @shipment_every 10

  @spec load(Corpus.Entry.t()) :: Instance.t()
  def load(%Corpus.Entry{kind: :vrplib, path: path, round_func: rf}) do
    %Instance{model: Read.read(path, round_func: rf)}
  end

  def load(%Corpus.Entry{kind: :etf, variant: :production_breaks, path: path}) do
    path
    |> load_etf()
    |> Map.update!(:model, &with_break_limits/1)
  end

  def load(%Corpus.Entry{kind: :etf, variant: :production_shipments, path: path}) do
    path
    |> load_etf()
    |> Map.update!(:model, &with_shipments/1)
  end

  def load(%Corpus.Entry{kind: :etf, path: path}), do: load_etf(path)

  defp with_break_limits(model) do
    Map.update!(model, :vehicle_types, fn vehicle_types -> Enum.map(vehicle_types, &struct!(&1, @break_limits)) end)
  end

  # Every tenth client picks up the next one's delivery: that client's load now
  # travels from the first to the second instead of from the depot. Pairs that
  # a client group, or a required delivery after an optional pickup, would make
  # invalid are left as they are.
  defp with_shipments(%{clients: clients} = model) do
    pairs =
      0..(length(clients) - 2)//@shipment_every
      |> Enum.map(&{&1, &1 + 1})
      |> Enum.filter(fn {pickup, delivery} -> pairable?(Enum.at(clients, pickup), Enum.at(clients, delivery)) end)

    Enum.reduce(pairs, model, fn {pickup, delivery}, acc ->
      amount = Enum.at(acc.clients, delivery).delivery

      acc
      |> Map.update!(:clients, &List.update_at(&1, delivery, fn client -> %{client | delivery: zeros(amount)} end))
      |> Model.add_shipment(pickup, delivery, amount)
    end)
  end

  defp pairable?(%{group: nil, is_break: false} = pickup, %{group: nil, is_break: false} = delivery),
    do: pickup.required or not delivery.required

  defp pairable?(_pickup, _delivery), do: false

  defp zeros(amount), do: Enum.map(amount, fn _dim -> 0 end)

  defp load_etf(path) do
    path
    |> File.read!()
    |> Base.decode64!()
    |> :erlang.binary_to_term()
    |> to_instance()
  end

  defp to_instance(%{model: model, penalty_params: %{__struct__: PenaltyManager.Params} = penalty_params} = capture) do
    %Instance{
      model: migrate_model(model),
      penalty_params: %PenaltyManager.Params{
        min_penalty: penalty_params.min_penalty,
        max_penalty: penalty_params.max_penalty
      },
      initial_routes: Map.get(capture, :initial_routes)
    }
  end

  defp to_instance(%{__struct__: Model} = model), do: %Instance{model: migrate_model(model)}

  defp migrate_model(%{__struct__: Model} = model) do
    model
    |> restruct()
    |> Map.update!(:vehicle_types, fn vts ->
      Enum.map(vts, &(&1 |> restruct() |> unset_start_late_before_its_window()))
    end)
    |> Map.update!(:clients, fn cs -> Enum.map(cs, &restruct/1) end)
    |> Map.update!(:depots, fn ds -> Enum.map(ds, &restruct/1) end)
    |> Map.update!(:client_groups, fn cgs -> Enum.map(cgs, &restruct/1) end)
    |> Map.update!(:same_vehicle_groups, fn svgs -> Enum.map(svgs, &restruct/1) end)
  end

  defp restruct(%{__struct__: module} = s), do: struct(module, Map.from_struct(s))

  # Before 0.22.0 `:start_late` defaulted to 0 and never reached the core, so a capture from then
  # carries 0 meaning "not set": a latest start before the window opens, which the core rejects.
  defp unset_start_late_before_its_window(%{start_late: start_late, tw_early: tw_early} = vehicle_type)
       when is_integer(start_late) and start_late < tw_early, do: %{vehicle_type | start_late: nil}

  defp unset_start_late_before_its_window(vehicle_type), do: vehicle_type
end
