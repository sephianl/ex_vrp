defmodule ExVrp.Reference.DutySegment do
  @moduledoc """
  The duty periods of `c_src/ex_vrp/DutySegment.h` in pure Elixir, field for field and branch
  for branch, over `ExVrp.Reference.DurationSegment`, so that the NIF can be fuzzed against it
  and Lynx can prove its laws in Lean.

  Limits are the tuple of the C++ `DutyLimits`, `{duty, drive, duty_carry_in, drive_carry_in,
  duty_after_end, reduced_duty, max_reduced_rests, extended_drive, max_extended_drives}`, and a
  cost is `{excess, missing}`. As in the C++, only the fields a segment's rests make live are
  kept up to date: `first` once there are two rests, `tail` once there is one. Elixir integers
  do not overflow, so the model agrees with the NIF only where the C++'s `int64_t` sums stay in
  range.

  A period's load is `{on_duty, driving}`, carries included. `reduced` and `extended` hold the
  loads of the closed periods each allowance saves the most on, largest saving first, at most
  three and two, as `LargestSavings` does; each stays empty when its allowance's count is 0.
  """

  alias ExVrp.Reference.DurationSegment

  @int_max 9_223_372_036_854_775_807
  @unconstrained {0, 0, 0, @int_max, 0, 0, 0, @int_max, 0}
  @kept %{reduced: 3, extended: 2}

  defstruct head: @unconstrained,
            first: @unconstrained,
            tail: @unconstrained,
            closed: {0, 0},
            reduced: [],
            extended: [],
            rests: 0,
            head_located: false,
            tail_located: false

  @type t :: %__MODULE__{
          head: DurationSegment.t(),
          first: DurationSegment.t(),
          tail: DurationSegment.t(),
          closed: cost(),
          reduced: [load()],
          extended: [load()],
          rests: non_neg_integer(),
          head_located: boolean(),
          tail_located: boolean()
        }
  @type cost :: {integer(), integer()}
  @type load :: {integer(), integer()}
  @type allowance :: :reduced | :extended
  @type limits ::
          {integer(), integer(), integer(), integer(), integer(), integer(), non_neg_integer(), integer(),
           non_neg_integer()}

  @spec visit(DurationSegment.t()) :: t()
  def visit(segment), do: %__MODULE__{head: segment, head_located: true}

  @spec pause(DurationSegment.t()) :: t()
  def pause(segment), do: %__MODULE__{head: segment}

  @spec rest() :: t()
  def rest, do: %__MODULE__{rests: 1}

  @spec merge(integer(), t(), t(), limits()) :: t()
  def merge(edge, %__MODULE__{rests: 0} = first, %__MODULE__{rests: 0} = second, _limits) do
    %{
      first
      | head: DurationSegment.merge(edge, first.head, second.head),
        head_located: first.head_located or second.head_located
    }
  end

  def merge(edge, first, %__MODULE__{rests: 0} = second, _limits) do
    %{
      first
      | tail: DurationSegment.merge(edge, first.tail, second.head),
        tail_located: first.tail_located or second.head_located
    }
  end

  def merge(edge, first, second, limits) do
    {into, after_rest} = split_edge(edge, second.head_located)
    {ending, ending_located} = ending_period(first)
    closing = DurationSegment.merge(into, ending, second.head)
    closing_located = ending_located or second.head_located

    first
    |> close_into(closing, closing_located, after_rest, next_period(second), limits)
    |> append_rests(second, limits)
  end

  @spec cost(t(), limits()) :: cost()
  def cost(%__MODULE__{rests: 0, head: head}, limits) do
    {_duty, _drive, duty_carry_in, drive_carry_in, duty_after_end, _reduced, _count, _extended, _drives} = limits
    only = load(head, duty_carry_in + duty_after_end, drive_carry_in)

    subtract(price(only, limits), chosen([], keep([], :extended, only, limits), limits))
  end

  def cost(%__MODULE__{rests: rests, head: head, first: first, tail: tail, closed: closed} = segment, limits) do
    {_duty, _drive, duty_carry_in, drive_carry_in, duty_after_end, _reduced, _count, _extended, _drives} = limits
    head_load = load(head, duty_carry_in, drive_carry_in)
    first_load = first_load(rests, first)
    tail_load = load(tail, duty_after_end, 0)

    total =
      head_load
      |> price(limits)
      |> add(price(first_load, limits))
      |> add(closed)
      |> add(price(tail_load, limits))

    reduced = Enum.reduce([head_load, first_load], segment.reduced, &keep(&2, :reduced, &1, limits))
    extended = Enum.reduce([head_load, first_load, tail_load], segment.extended, &keep(&2, :extended, &1, limits))

    subtract(total, chosen(reduced, extended, limits))
  end

  @doc "A period's duty and driving, carries included."
  @spec load(DurationSegment.t(), integer(), integer()) :: load()
  def load(segment, duty, drive) do
    on_duty = max(DurationSegment.duration(segment) - DurationSegment.time_warp(segment), 0) + duty
    {on_duty, DurationSegment.drive(segment) + drive}
  end

  @doc "A period's cost against the plain limits."
  @spec price(load(), limits()) :: cost()
  def price({on_duty, driving} = load, limits) do
    {duty_limit, drive_limit, _duty_carry_in, _drive_carry_in, _duty_after_end, _reduced, _count, _extended, _drives} =
      limits

    {over(on_duty, duty_limit) + over(driving, drive_limit), needed(load, duty_limit, drive_limit) - 1}
  end

  @doc """
  What an allowance alone saves on a period: its duty or driving past the plain limit, up to the
  extra the allowance gives, and the rests it then no longer lacks.
  """
  @spec saving(allowance(), load(), limits()) :: cost()
  def saving(:reduced, {on_duty, _driving} = load, limits) do
    {duty_limit, drive_limit, _duty_carry_in, _drive_carry_in, _duty_after_end, reduced_limit, _count, _extended,
     _drives} = limits

    {min(on_duty, reduced_limit) - duty_limit,
     needed(load, duty_limit, drive_limit) - needed(load, reduced_limit, drive_limit)}
  end

  def saving(:extended, {_on_duty, driving} = load, limits) do
    {duty_limit, drive_limit, _duty_carry_in, _drive_carry_in, _duty_after_end, _reduced, _count, extended_limit,
     _drives} = limits

    {min(driving, extended_limit) - drive_limit,
     needed(load, duty_limit, drive_limit) - needed(load, duty_limit, extended_limit)}
  end

  @doc "The rests both allowances together save on a period."
  @spec both_missing(load(), limits()) :: integer()
  def both_missing(load, limits) do
    {duty_limit, drive_limit, _duty_carry_in, _drive_carry_in, _duty_after_end, reduced_limit, _count, extended_limit,
     _drives} = limits

    needed(load, duty_limit, drive_limit) - needed(load, reduced_limit, extended_limit)
  end

  @spec pieces(integer(), integer()) :: integer()
  def pieces(_amount, @int_max), do: 1
  def pieces(amount, limit) when amount <= limit, do: 1
  def pieces(amount, limit), do: div(amount + limit - 1, limit)

  defp needed({on_duty, driving}, duty_limit, drive_limit),
    do: max(pieces(on_duty, duty_limit), pieces(driving, drive_limit))

  defp over(amount, limit) when amount > limit, do: amount - limit
  defp over(_amount, _limit), do: 0

  defp add({excess, missing}, {more_excess, more_missing}), do: {excess + more_excess, missing + more_missing}
  defp subtract({excess, missing}, {less_excess, less_missing}), do: {excess - less_excess, missing - less_missing}

  defp count(:reduced, limits), do: elem(limits, 6)
  defp count(:extended, limits), do: elem(limits, 8)

  defp eligible?(:reduced, {on_duty, _driving}, limits),
    do: on_duty > elem(limits, 0) and elem(limits, 5) > elem(limits, 0)

  defp eligible?(:extended, {_on_duty, driving}, limits),
    do: driving > elem(limits, 1) and elem(limits, 7) > elem(limits, 1)

  # The loads an allowance saves the most on, largest first, no more than the C++ keeps. Ties
  # break on the load, so only loads alike tie.
  defp keep(loads, allowance, load, limits),
    do: keep(loads, allowance, load, limits, count(allowance, limits) > 0 and eligible?(allowance, load, limits))

  defp keep(loads, allowance, load, limits, true) do
    [load | loads]
    |> Enum.sort_by(&order(allowance, &1, limits), :desc)
    |> Enum.take(Map.fetch!(@kept, allowance))
  end

  defp keep(loads, _allowance, _load, _limits, false), do: loads

  defp order(allowance, {on_duty, driving} = load, limits) do
    {excess, missing} = saving(allowance, load, limits)
    {excess, missing, on_duty, driving}
  end

  # What the chosen periods save: each allowance's excess, and the rests of each period against
  # the limits its allowances give it. A load both chose counts once, with both.
  defp chosen(reduced, extended, limits) do
    chosen_reduced = Enum.take(reduced, count(:reduced, limits))
    chosen_extended = Enum.take(extended, count(:extended, limits))

    excess =
      Enum.sum(Enum.map(chosen_reduced, &elem(saving(:reduced, &1, limits), 0))) +
        Enum.sum(Enum.map(chosen_extended, &elem(saving(:extended, &1, limits), 0)))

    {extended_missing, unpaired} =
      Enum.reduce(chosen_extended, {0, chosen_reduced}, fn load, {missing, unpaired} ->
        pair(load, unpaired, missing, limits, load in unpaired)
      end)

    reduced_missing = Enum.sum(Enum.map(unpaired, &elem(saving(:reduced, &1, limits), 1)))
    {excess, extended_missing + reduced_missing}
  end

  defp pair(load, unpaired, missing, limits, true),
    do: {missing + both_missing(load, limits), List.delete(unpaired, load)}

  defp pair(load, unpaired, missing, limits, false), do: {missing + elem(saving(:extended, load, limits), 1), unpaired}

  defp first_load(rests, first) when rests >= 2, do: load(first, 0, 0)
  defp first_load(_rests, _first), do: {0, 0}

  defp split_edge(edge, true), do: {edge, 0}
  defp split_edge(edge, false), do: {0, edge}

  defp ending_period(%__MODULE__{rests: 0, head: head, head_located: located}), do: {head, located}
  defp ending_period(%__MODULE__{tail: tail, tail_located: located}), do: {tail, located}

  defp next_period(%__MODULE__{rests: rests, first: first}) when rests >= 2, do: {first, true}
  defp next_period(%__MODULE__{tail: tail, tail_located: located}), do: {tail, located}

  defp prepend(0, segment), do: segment
  defp prepend(edge, segment), do: DurationSegment.merge(edge, @unconstrained, segment)

  defp close_into(%__MODULE__{rests: 0} = merged, closing, closing_located, after_rest, {next, located}, limits) do
    open(%{merged | head: closing, head_located: closing_located}, prepend(after_rest, next), located, limits)
  end

  defp close_into(merged, closing, false, after_rest, {next, located}, _limits) do
    %{merged | tail: DurationSegment.merge(after_rest, closing, next), tail_located: located}
  end

  defp close_into(merged, closing, true, after_rest, {next, located}, limits) do
    open(%{merged | tail: closing, tail_located: true}, prepend(after_rest, next), located, limits)
  end

  defp append_rests(merged, %__MODULE__{rests: rests, tail: tail, tail_located: located} = second, limits)
       when rests >= 2 do
    opened = open(merged, tail, located, limits)

    %{
      opened
      | rests: opened.rests + rests - 2,
        closed: add(opened.closed, second.closed),
        reduced: Enum.reduce(second.reduced, opened.reduced, &keep(&2, :reduced, &1, limits)),
        extended: Enum.reduce(second.extended, opened.extended, &keep(&2, :extended, &1, limits))
    }
  end

  defp append_rests(merged, _second, _limits), do: merged

  defp open(%__MODULE__{rests: 1, tail: tail} = merged, next, located, _limits) do
    %{merged | first: tail, tail: next, tail_located: located, rests: 2}
  end

  defp open(%__MODULE__{rests: rests, tail: tail} = merged, next, located, limits) when rests >= 2 do
    closing = load(tail, 0, 0)

    %{
      merged
      | closed: add(merged.closed, price(closing, limits)),
        reduced: keep(merged.reduced, :reduced, closing, limits),
        extended: keep(merged.extended, :extended, closing, limits),
        tail: next,
        tail_located: located,
        rests: rests + 1
    }
  end

  defp open(%__MODULE__{rests: rests} = merged, next, located, _limits) do
    %{merged | tail: next, tail_located: located, rests: rests + 1}
  end
end
