defmodule ExVrp.ABBenchmark.EU561Comparison do
  @moduledoc """
  Compares two refs' `mix bench.eu561` results: per size and rule mode, summed over the seeds
  both refs ran, the cost, clients planned, feasible seeds, the setup's time warp and clients
  kept, and the repair gap of rests and breaks.

  No run stops on the clock, so each count repeats exactly per seed and ref, and every delta is
  the code's, never noise. One seed's delta still says how this change moved one search path,
  which a change anywhere in the search reshuffles, so a cost change is a result or a warning
  but never fails the comparison. What does fail it: a size and mode that ran on the baseline
  and crashed or went missing on the candidate, and one with feasible seeds on the baseline and
  none on the candidate. Milliseconds are wall-clock and left out.

  A mode the baseline's solver lacks (`ExVrp.EU561Corpus.Fleet.supported?/1`) or crashed on is
  noted, and the candidate's run of it is not compared.
  """

  defmodule Row do
    @moduledoc false
    @type side :: %{
            cost: integer(),
            clients_planned: non_neg_integer(),
            clients: non_neg_integer(),
            feasible: non_neg_integer(),
            setup_time_warp: non_neg_integer(),
            setup_clients_planned: non_neg_integer(),
            rest_gap: {non_neg_integer(), non_neg_integer(), float()},
            break_gap: {non_neg_integer(), non_neg_integer(), float()}
          }
    @type t :: %__MODULE__{id: String.t(), seeds: pos_integer(), baseline: side(), candidate: side()}
    @enforce_keys [:id, :seeds, :baseline, :candidate]
    defstruct @enforce_keys
  end

  @type analysis :: %{rows: [Row.t()], missing: [String.t()], notes: [String.t()]}

  @warn_cost_threshold 0.01

  @doc "Compares the rows of every baseline result against those of every candidate result."
  @spec analyze([map()], [map()]) :: analysis()
  def analyze(baseline_results, candidate_results) do
    baseline = runs(baseline_results)
    candidate = runs(candidate_results)
    baseline_skipped = skipped(baseline_results)
    ids = baseline |> Map.keys() |> Kernel.++(Map.keys(candidate)) |> Enum.uniq() |> Enum.sort()

    reversed =
      Enum.reduce(ids, %{rows: [], missing: [], notes: []}, fn id, acc ->
        classify(id, Map.get(baseline, id, %{}), Map.get(candidate, id, %{}), Map.get(baseline_skipped, id), acc)
      end)

    Map.new(reversed, fn {key, list} -> {key, Enum.reverse(list)} end)
  end

  @spec hard_fails(analysis()) :: [String.t()]
  def hard_fails(%{rows: rows, missing: missing}) do
    missing ++
      for %Row{baseline: base, candidate: cand} = row <- rows, base.feasible > 0 and cand.feasible == 0 do
        "#{row.id}: regressed to infeasible (baseline #{base.feasible} feasible seeds, candidate 0)"
      end
  end

  @spec warnings([Row.t()]) :: [String.t()]
  def warnings(rows), do: Enum.flat_map(rows, &row_warnings/1)

  @doc "One line per size and mode whose counts changed, naming each change."
  @spec results([Row.t()]) :: [String.t()]
  def results(rows) do
    for row <- rows, changes = changes(row), changes != [] do
      "#{row.id}: #{Enum.join(changes, ", ")}"
    end
  end

  defp runs(results) do
    results
    |> Enum.flat_map(& &1["rows"])
    |> Enum.group_by(&"eu561 #{&1["size"]}/#{&1["mode"]}")
    |> Map.new(fn {id, rows} -> {id, Map.new(rows, &{&1["seed"], &1})} end)
  end

  defp skipped(results) do
    results
    |> Enum.flat_map(&Map.get(&1, "skipped", []))
    |> Map.new(&{"eu561 #{&1["size"]}/#{&1["mode"]}", &1["reason"]})
  end

  defp classify(id, base, cand, base_skip_reason, acc) when map_size(base) == 0 do
    note = "#{id}: #{base_absence(base_skip_reason)}, so the candidate's run is not compared"
    if map_size(cand) == 0, do: acc, else: %{acc | notes: [note | acc.notes]}
  end

  defp classify(id, base, cand, _base_skip_reason, acc) do
    base_ok = completed(base)
    cand_ok = completed(cand)
    lost = for {seed, _run} <- base_ok, not Map.has_key?(cand_ok, seed), do: seed
    errored = for {seed, _run} <- base, not Map.has_key?(base_ok, seed), do: seed
    paired = base_ok |> Map.keys() |> Enum.filter(&Map.has_key?(cand_ok, &1)) |> Enum.sort()

    acc
    |> add_missing(id, lost, cand)
    |> add_errored_note(id, errored)
    |> add_row(id, paired, base_ok, cand_ok)
  end

  defp base_absence(nil), do: "the baseline did not run it"
  defp base_absence(reason), do: "skipped on the baseline (#{reason})"

  defp completed(runs), do: for({seed, run} <- runs, not Map.has_key?(run, "error"), into: %{}, do: {seed, run})

  defp add_missing(acc, _id, [], _cand), do: acc

  defp add_missing(acc, id, seeds, cand) do
    errors = for seed <- seeds, error = get_in(cand, [seed, "error"]), do: error
    fail = "#{id}: ran on the baseline but not on the candidate for seeds #{inspect(seeds)}#{error_note(errors)}"
    %{acc | missing: [fail | acc.missing]}
  end

  defp error_note([]), do: " (did the candidate crash on it?)"
  defp error_note([error | _rest]), do: " (it raised: #{String.slice(error, 0, 200)})"

  defp add_errored_note(acc, _id, []), do: acc

  defp add_errored_note(acc, id, seeds),
    do: %{acc | notes: ["#{id}: the baseline raised on seeds #{inspect(seeds)}, so those are not compared" | acc.notes]}

  defp add_row(acc, _id, [], _base, _cand), do: acc

  defp add_row(acc, id, seeds, base, cand) do
    row = %Row{
      id: id,
      seeds: length(seeds),
      baseline: side(Enum.map(seeds, &base[&1])),
      candidate: side(Enum.map(seeds, &cand[&1]))
    }

    %{acc | rows: [row | acc.rows]}
  end

  defp side(runs) do
    %{
      cost: Enum.sum_by(runs, & &1["cost"]),
      clients_planned: Enum.sum_by(runs, & &1["clients_planned"]),
      clients: Enum.sum_by(runs, & &1["clients"]),
      feasible: Enum.count(runs, & &1["feasible"]),
      setup_time_warp: Enum.sum_by(runs, & &1["setup_time_warp"]),
      setup_clients_planned: Enum.sum_by(runs, & &1["setup_clients_planned"]),
      rest_gap: pause_gap(runs, "rests"),
      break_gap: pause_gap(runs, "breaks")
    }
  end

  defp pause_gap(runs, kind) do
    gaps = Enum.map(runs, & &1["repair_gap"][kind])
    pauses = Enum.sum_by(gaps, & &1["pauses"])
    seconds = Enum.sum_by(gaps, &(&1["seconds_per_pause"] * &1["pauses"]))
    {Enum.sum_by(gaps, & &1["mispriced"]), pauses, if(pauses == 0, do: 0.0, else: seconds / pauses)}
  end

  @spec cost_change(Row.t()) :: float() | nil
  def cost_change(%Row{baseline: %{cost: base}}) when base <= 0, do: nil
  def cost_change(%Row{baseline: %{cost: base}, candidate: %{cost: cand}}), do: (cand - base) / base

  defp row_warnings(%Row{baseline: base, candidate: cand} = row) do
    cost = cost_change(row)

    [
      {is_float(cost) and cost > @warn_cost_threshold,
       "#{row.id}: cost worsened #{fmt_pct(cost)} (threshold +1%; exact, but over #{row.seeds} seed(s))"},
      {cand.clients_planned < base.clients_planned,
       "#{row.id}: plans fewer clients (#{base.clients_planned} -> #{cand.clients_planned})"},
      {cand.feasible < base.feasible and cand.feasible > 0,
       "#{row.id}: fewer feasible seeds (#{base.feasible} -> #{cand.feasible} of #{row.seeds})"}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp changes(%Row{baseline: base, candidate: cand} = row) do
    [
      {base.cost != cand.cost, "cost #{fmt_pct(cost_change(row))}"},
      {base.clients_planned != cand.clients_planned, "planned #{base.clients_planned} -> #{cand.clients_planned}"},
      {base.feasible != cand.feasible, "feasible seeds #{base.feasible} -> #{cand.feasible}"},
      {base.setup_time_warp != cand.setup_time_warp,
       "setup time warp #{hours(base.setup_time_warp)} -> #{hours(cand.setup_time_warp)} h"},
      {base.setup_clients_planned != cand.setup_clients_planned,
       "setup kept #{base.setup_clients_planned} -> #{cand.setup_clients_planned}"},
      {base.rest_gap != cand.rest_gap, "rest gap #{fmt_gap(base.rest_gap)} -> #{fmt_gap(cand.rest_gap)}"},
      {base.break_gap != cand.break_gap, "break gap #{fmt_gap(base.break_gap)} -> #{fmt_gap(cand.break_gap)}"}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  @doc "A pause gap as `mispriced/pauses mean-hours h`."
  @spec fmt_gap({non_neg_integer(), non_neg_integer(), float()}) :: String.t()
  def fmt_gap({mispriced, pauses, seconds}), do: "#{mispriced}/#{pauses} #{hours(seconds)}h"

  @doc "Seconds as hours, to two decimals."
  @spec hours(number()) :: float()
  def hours(seconds), do: Float.round(seconds / 3600, 2)

  defp fmt_pct(nil), do: "n/a"
  defp fmt_pct(x) when x >= 0, do: "+#{Float.round(x * 100, 3)}%"
  defp fmt_pct(x), do: "#{Float.round(x * 100, 3)}%"
end
