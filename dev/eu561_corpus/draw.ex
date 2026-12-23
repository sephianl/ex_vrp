defmodule ExVrp.EU561Corpus.Draw do
  @moduledoc """
  Seeded random draws for `ExVrp.EU561Corpus`, threading an explicit `:rand` state so an
  instance depends on nothing but its seed. `:exsss` is fixed rather than the default
  algorithm, which an OTP release may change.
  """

  @type state :: :rand.state()

  @spec seed(non_neg_integer(), atom()) :: state()
  def seed(seed, stream), do: :rand.seed_s(:exsss, {seed, :erlang.phash2(stream), 561})

  @spec uniform(state(), float(), float()) :: {float(), state()}
  def uniform(state, low, high) do
    {value, state} = :rand.uniform_s(state)
    {low + value * (high - low), state}
  end

  @spec normal(state(), float()) :: {float(), state()}
  def normal(state, sigma) do
    {value, state} = :rand.normal_s(state)
    {value * sigma, state}
  end

  @spec chance?(state(), float()) :: {boolean(), state()}
  def chance?(state, probability) do
    {value, state} = :rand.uniform_s(state)
    {value < probability, state}
  end

  @doc "1 plus the number of failures before a success at `probability`, at most `cap`."
  @spec geometric(state(), float(), pos_integer()) :: {pos_integer(), state()}
  def geometric(state, probability, cap), do: count_failures(state, probability, cap, 1)

  defp count_failures(state, _probability, cap, count) when count >= cap, do: {cap, state}

  defp count_failures(state, probability, cap, count) do
    {success?, state} = chance?(state, probability)
    stop_or_count(success?, state, probability, cap, count)
  end

  defp stop_or_count(true, state, _probability, _cap, count), do: {count, state}
  defp stop_or_count(false, state, probability, cap, count), do: count_failures(state, probability, cap, count + 1)

  @doc "One of `weighted`'s values, `{value, weight}` pairs, drawn by weight."
  @spec weighted(state(), [{term(), number()}]) :: {term(), state()}
  def weighted(state, weighted) do
    total = Enum.sum_by(weighted, &elem(&1, 1))
    {point, state} = uniform(state, 0.0, total)
    {pick_at(weighted, point), state}
  end

  defp pick_at([{value, _weight}], _point), do: value
  defp pick_at([{value, weight} | _rest], point) when point < weight, do: value
  defp pick_at([{_value, weight} | rest], point), do: pick_at(rest, point - weight)

  @doc "`count` distinct values of `weighted`, each drawn by weight from those not yet taken."
  @spec weighted_distinct(state(), [{term(), number()}], non_neg_integer()) :: {[term()], state()}
  def weighted_distinct(state, _weighted, 0), do: {[], state}
  def weighted_distinct(state, [], _count), do: {[], state}

  def weighted_distinct(state, weighted, count) do
    {value, state} = weighted(state, weighted)
    {rest, state} = weighted_distinct(state, List.keydelete(weighted, value, 0), count - 1)
    {[value | rest], state}
  end
end
