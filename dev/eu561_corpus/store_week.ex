defmodule ExVrp.EU561Corpus.StoreWeek do
  @moduledoc """
  The deliveries of an `ExVrp.EU561Corpus` week: which store takes a delivery on which day, how
  much, and for how long the truck stands there.

  Most stores take one to three deliveries a week, Monday busiest and Thursday quietest, so a
  store's deliveries on different days share a location. Now and then a store has two
  deliveries on the same day. Demands are small next to a truck's capacity.
  """

  alias ExVrp.EU561Corpus.Draw

  @type delivery :: %{store: non_neg_integer(), day: 0..3, demand: pos_integer(), service: pos_integer()}

  @days [{0, 31}, {1, 29}, {2, 22}, {3, 18}]
  @deliveries_per_store [{1, 68}, {2, 24}, {3, 8}]
  @same_day_twin_share 0.01
  @demand_success 0.13
  @max_demand 35
  @service_seconds 1_200
  @long_service_seconds 2_400
  @long_service_share 0.005

  @doc "Exactly `count` deliveries, drawn store by store from store 0 up, and how many stores they take."
  @spec deliveries(Draw.state(), pos_integer()) :: {[delivery()], pos_integer(), Draw.state()}
  def deliveries(state, count), do: draw_stores(state, count, count, 0, [])

  defp draw_stores(state, count, missing, stores, drawn) when missing <= 0,
    do: {drawn |> Enum.reverse() |> Enum.take(count), stores, state}

  defp draw_stores(state, count, missing, store, drawn) do
    {deliveries, state} = store_deliveries(store, state)
    draw_stores(state, count, missing - length(deliveries), store + 1, Enum.reverse(deliveries, drawn))
  end

  defp store_deliveries(store, state) do
    {visits, state} = Draw.weighted(state, @deliveries_per_store)
    {days, state} = Draw.weighted_distinct(state, @days, visits)
    days |> Enum.sort() |> Enum.flat_map_reduce(state, &day_deliveries(store, &1, &2))
  end

  defp day_deliveries(store, day, state) do
    {twin?, state} = Draw.chance?(state, @same_day_twin_share)
    {first, state} = delivery(store, day, state)
    with_twin(twin?, first, store, day, state)
  end

  defp with_twin(false = _twin, first, _store, _day, state), do: {[first], state}

  defp with_twin(true, first, store, day, state) do
    {twin, state} = delivery(store, day, state)
    {[first, twin], state}
  end

  defp delivery(store, day, state) do
    {demand, state} = Draw.geometric(state, @demand_success, @max_demand)
    {long?, state} = Draw.chance?(state, @long_service_share)
    {%{store: store, day: day, demand: demand, service: service(long?)}, state}
  end

  defp service(true = _long), do: @long_service_seconds
  defp service(false), do: @service_seconds
end
