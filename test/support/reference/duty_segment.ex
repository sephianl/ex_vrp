defmodule ExVrp.Reference.DutySegment do
  @moduledoc """
  The duty periods of `c_src/ex_vrp/DutySegment.h` in pure Elixir, field for field and branch
  for branch, over `ExVrp.Reference.DurationSegment`, so that the NIF can be fuzzed against it
  and Lynx can prove its laws in Lean.

  Limits are the tuple of the C++ `DutyLimits`, `{duty, drive, duty_carry_in, drive_carry_in,
  duty_after_end, reduced_duty, max_reduced_rests}`, and a cost is `{excess, missing}`. As in
  the C++, only the fields a segment's rests make live are kept up to date: `first` once there
  are two rests, `tail` once there is one. Elixir integers do not overflow, so the model agrees
  with the NIF only where the C++'s `int64_t` sums stay in range.

  `savings` holds the largest savings of the closed periods, `{excess, missing}`, largest first
  and at most three, as `DutySavings` does; it stays empty when `max_reduced_rests` is 0.
  """

  alias ExVrp.Reference.DurationSegment

  @int_max 9_223_372_036_854_775_807
  @unconstrained {0, 0, 0, @int_max, 0, 0, 0, @int_max, 0}
  @max_reduced_rests 3

  defstruct head: @unconstrained,
            first: @unconstrained,
            tail: @unconstrained,
            closed: {0, 0},
            savings: [],
            rests: 0,
            head_located: false,
            tail_located: false

  @type t :: %__MODULE__{
          head: DurationSegment.t(),
          first: DurationSegment.t(),
          tail: DurationSegment.t(),
          closed: cost(),
          savings: [cost()],
          rests: non_neg_integer(),
          head_located: boolean(),
          tail_located: boolean()
        }
  @type cost :: {integer(), integer()}
  @type limits :: {integer(), integer(), integer(), integer(), integer(), integer(), non_neg_integer()}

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
    {_duty, _drive, duty_carry_in, drive_carry_in, duty_after_end, _reduced, _count} = limits
    {cost, _saving} = period(head, duty_carry_in + duty_after_end, drive_carry_in, limits)
    cost
  end

  def cost(%__MODULE__{rests: rests, head: head, first: first, tail: tail, closed: closed, savings: savings}, limits) do
    {_duty, _drive, duty_carry_in, drive_carry_in, duty_after_end, _reduced, count} = limits
    {head_cost, head_saving} = period(head, duty_carry_in, drive_carry_in, limits)
    {first_cost, first_saving} = first_period(rests, first, limits)
    {tail_cost, _saving} = period(tail, duty_after_end, 0, limits)

    total = head_cost |> add(first_cost) |> add(closed) |> add(tail_cost)
    chosen = savings |> keep_saving(head_saving, count) |> keep_saving(first_saving, count) |> best(count)
    subtract(total, chosen)
  end

  @doc """
  A period's cost, and what running it to the reduced limit saves on it: its duty past the
  plain limit, up to the extra the reduced one allows, and the rests it then no longer lacks.
  """
  @spec period(DurationSegment.t(), integer(), integer(), limits()) :: {cost(), cost()}
  def period(segment, duty, drive, limits) do
    {duty_limit, drive_limit, _duty_carry_in, _drive_carry_in, _duty_after_end, reduced_limit, count} = limits
    on_duty = max(DurationSegment.duration(segment) - DurationSegment.time_warp(segment), 0) + duty
    driving = DurationSegment.drive(segment) + drive
    drive_pieces = pieces(driving, drive_limit)
    needed = max(pieces(on_duty, duty_limit), drive_pieces)
    cost = {over(on_duty, duty_limit) + over(driving, drive_limit), needed - 1}

    {cost, saving(count, on_duty, duty_limit, reduced_limit, drive_pieces, needed)}
  end

  defp saving(count, on_duty, duty_limit, reduced_limit, drive_pieces, needed)
       when count > 0 and on_duty > duty_limit do
    reduced = max(pieces(on_duty, reduced_limit), drive_pieces)
    {min(on_duty, reduced_limit) - duty_limit, needed - reduced}
  end

  defp saving(_count, _on_duty, _duty_limit, _reduced_limit, _drive_pieces, _needed), do: {0, 0}

  @spec pieces(integer(), integer()) :: integer()
  def pieces(_amount, @int_max), do: 1
  def pieces(amount, limit) when amount <= limit, do: 1
  def pieces(amount, limit), do: div(amount + limit - 1, limit)

  defp over(amount, limit) when amount > limit, do: amount - limit
  defp over(_amount, _limit), do: 0

  defp add({excess, missing}, {more_excess, more_missing}), do: {excess + more_excess, missing + more_missing}
  defp subtract({excess, missing}, {less_excess, less_missing}), do: {excess - less_excess, missing - less_missing}

  # The largest savings, largest first, no more than the C++ keeps. A saving of nothing is no
  # saving, so it is not kept.
  defp keep_saving(savings, _saving, 0), do: savings
  defp keep_saving(savings, {0, _missing}, _count), do: savings

  defp keep_saving(savings, saving, _count), do: [saving | savings] |> Enum.sort(:desc) |> Enum.take(@max_reduced_rests)

  defp keep_savings(savings, _more, 0), do: savings
  defp keep_savings(savings, more, count), do: Enum.reduce(more, savings, &keep_saving(&2, &1, count))

  defp best(savings, count), do: savings |> Enum.take(count) |> Enum.reduce({0, 0}, &add/2)

  defp first_period(rests, first, limits) when rests >= 2, do: period(first, 0, 0, limits)
  defp first_period(_rests, _first, _limits), do: {{0, 0}, {0, 0}}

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

  defp append_rests(
         merged,
         %__MODULE__{rests: rests, tail: tail, tail_located: located, closed: closed, savings: savings},
         limits
       )
       when rests >= 2 do
    opened = open(merged, tail, located, limits)

    %{
      opened
      | rests: opened.rests + rests - 2,
        closed: add(opened.closed, closed),
        savings: keep_savings(opened.savings, savings, elem(limits, 6))
    }
  end

  defp append_rests(merged, _second, _limits), do: merged

  defp open(%__MODULE__{rests: 1, tail: tail} = merged, next, located, _limits) do
    %{merged | first: tail, tail: next, tail_located: located, rests: 2}
  end

  defp open(%__MODULE__{rests: rests, tail: tail, closed: closed, savings: savings} = merged, next, located, limits)
       when rests >= 2 do
    {cost, saving} = period(tail, 0, 0, limits)

    %{
      merged
      | closed: add(closed, cost),
        savings: keep_saving(savings, saving, elem(limits, 6)),
        tail: next,
        tail_located: located,
        rests: rests + 1
    }
  end

  defp open(%__MODULE__{rests: rests} = merged, next, located, _limits) do
    %{merged | tail: next, tail_located: located, rests: rests + 1}
  end
end
