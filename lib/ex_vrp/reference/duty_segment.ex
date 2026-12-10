defmodule ExVrp.Reference.DutySegment do
  @moduledoc """
  The duty periods of `c_src/ex_vrp/DutySegment.h` in pure Elixir, field for field and branch
  for branch, over `ExVrp.Reference.DurationSegment`, so that the NIF can be fuzzed against it
  and Lynx can prove its laws in Lean.

  Limits are the tuple of the C++ `DutyLimits`, `{duty, drive, duty_carry_in, drive_carry_in,
  duty_after_end}`, and a cost is `{excess, missing}`. As in the C++, only the fields a segment's
  rests make live are kept up to date: `first` once there are two rests, `tail` once there is
  one. Elixir integers do not overflow, so the model agrees with the NIF only where the C++'s
  `int64_t` sums stay in range.
  """

  alias ExVrp.Reference.DurationSegment

  @int_max 9_223_372_036_854_775_807
  @unconstrained {0, 0, 0, @int_max, 0, 0, 0, @int_max, 0}

  defstruct head: @unconstrained,
            first: @unconstrained,
            tail: @unconstrained,
            closed: {0, 0},
            rests: 0,
            head_located: false,
            tail_located: false

  @type t :: %__MODULE__{
          head: DurationSegment.t(),
          first: DurationSegment.t(),
          tail: DurationSegment.t(),
          closed: cost(),
          rests: non_neg_integer(),
          head_located: boolean(),
          tail_located: boolean()
        }
  @type cost :: {integer(), integer()}
  @type limits :: {integer(), integer(), integer(), integer(), integer()}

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
  def cost(%__MODULE__{rests: 0, head: head}, {_duty, _drive, duty_carry_in, drive_carry_in, duty_after_end} = limits) do
    period(head, duty_carry_in + duty_after_end, drive_carry_in, limits)
  end

  def cost(
        %__MODULE__{rests: rests, head: head, first: first, tail: tail, closed: closed},
        {_duty, _drive, duty_carry_in, drive_carry_in, duty_after_end} = limits
      ) do
    head
    |> period(duty_carry_in, drive_carry_in, limits)
    |> add(first_period_cost(rests, first, limits))
    |> add(closed)
    |> add(period(tail, duty_after_end, 0, limits))
  end

  @spec period(DurationSegment.t(), integer(), integer(), limits()) :: cost()
  def period(segment, duty, drive, {duty_limit, drive_limit, _duty_carry_in, _drive_carry_in, _duty_after_end}) do
    on_duty = max(DurationSegment.duration(segment) - DurationSegment.time_warp(segment), 0) + duty
    driving = DurationSegment.drive(segment) + drive
    needed = max(pieces(on_duty, duty_limit), pieces(driving, drive_limit))

    {over(on_duty, duty_limit) + over(driving, drive_limit), needed - 1}
  end

  @spec pieces(integer(), integer()) :: integer()
  def pieces(_amount, @int_max), do: 1
  def pieces(amount, limit) when amount <= limit, do: 1
  def pieces(amount, limit), do: div(amount + limit - 1, limit)

  defp over(amount, limit) when amount > limit, do: amount - limit
  defp over(_amount, _limit), do: 0

  defp add({excess, missing}, {more_excess, more_missing}), do: {excess + more_excess, missing + more_missing}

  defp first_period_cost(rests, first, limits) when rests >= 2, do: period(first, 0, 0, limits)
  defp first_period_cost(_rests, _first, _limits), do: {0, 0}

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

  defp append_rests(merged, %__MODULE__{rests: rests, tail: tail, tail_located: located, closed: closed}, limits)
       when rests >= 2 do
    opened = open(merged, tail, located, limits)
    %{opened | rests: opened.rests + rests - 2, closed: add(opened.closed, closed)}
  end

  defp append_rests(merged, _second, _limits), do: merged

  defp open(%__MODULE__{rests: 1, tail: tail} = merged, next, located, _limits) do
    %{merged | first: tail, tail: next, tail_located: located, rests: 2}
  end

  defp open(%__MODULE__{rests: rests, tail: tail, closed: closed} = merged, next, located, limits) when rests >= 2 do
    %{merged | closed: add(closed, period(tail, 0, 0, limits)), tail: next, tail_located: located, rests: rests + 1}
  end

  defp open(%__MODULE__{rests: rests} = merged, next, located, _limits) do
    %{merged | tail: next, tail_located: located, rests: rests + 1}
  end
end
