defmodule ExVrp.Reference.DriveClock do
  @moduledoc """
  The break clocks of `c_src/ex_vrp/DriveClock.h` in pure Elixir, field for field and branch for
  branch, so that Lynx can prove their laws in Lean and the NIF can be fuzzed against them.

  A clock is the tuple of the C++ `DriveClock` fields, `{head, excess, tail, resets, lead_run,
  trail_run, need, lead_rest, trail_rest}`, and the clocks of a segment are the pair
  `{drive, work}` of `BreakClocks`. Limits are `{drive, work}` too. `fold/3` and `fold_split/4`
  fold the tokens of `drive_clock_fold_nif/3` and `drive_clock_fold_split_nif/4` the way the NIF
  does. Elixir integers do not overflow, so the model agrees with the NIF only where the C++'s
  `int64_t` sums stay in range.
  """

  @type clock ::
          {integer(), integer(), integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer(),
           boolean(), boolean()}
  @type clocks :: {clock(), clock()}
  @type limits :: {pos_integer(), pos_integer()}
  @type placement :: {integer(), integer()}
  @type token :: {:leg, integer()} | {:stop, integer()} | :break

  @spec empty() :: clock()
  def empty, do: {0, 0, 0, 0, 0, 0, 0, false, false}

  @spec clip(integer(), integer()) :: integer()
  def clip(drive, limit) when drive > limit, do: drive - limit
  def clip(_drive, _limit), do: 0

  @spec need_of(integer(), integer()) :: integer()
  def need_of(drive, limit) when drive > limit, do: div(drive - 1, limit)
  def need_of(_drive, _limit), do: 0

  @spec along(integer(), integer(), integer(), limits()) :: placement()
  def along(drive, work, edge, {drive_limit, work_limit}) do
    {edge |> min(room(drive, drive_limit)) |> min(room(work, work_limit)), min(drive_limit, work_limit)}
  end

  @spec with_rest(placement(), boolean()) :: placement()
  def with_rest({_before, spacing}, true), do: {0, spacing}
  def with_rest(placement, false), do: placement

  @spec across_breaks(integer(), integer(), pos_integer(), placement()) :: {integer(), integer()}
  def across_breaks(stretch, drive, breaks, {before, spacing}) do
    {stretch + before, clip(drive - before, (breaks - 1) * spacing)}
  end

  @spec merge(clock(), integer(), clock(), integer(), placement()) :: clock()
  def merge(
        {head, excess, tail, resets, lead_run, trail_run, need, lead_rest, _trail_rest},
        edge,
        {next_head, next_excess, next_tail, next_resets, next_lead_run, next_trail_run, next_need, _next_lead_rest,
         next_trail_rest},
        limit,
        leg
      ) do
    merge_leg(
      trail_run + next_lead_run,
      {head, excess, tail, resets, lead_run, need, lead_rest},
      edge,
      {next_head, next_excess, next_tail, next_resets, next_trail_run, next_need, next_trail_rest},
      limit,
      leg
    )
  end

  @spec overrun(clock(), integer()) :: integer()
  def overrun({head, excess, tail, resets, _lead_run, _trail_run, _need, _lead_rest, _trail_rest}, limit) do
    excess + clip(head, limit) + if_reset(resets, clip(tail, limit))
  end

  @spec missing(clock(), integer()) :: integer()
  def missing({head, _excess, tail, resets, _lead_run, _trail_run, need, _lead_rest, _trail_rest}, limit) do
    need + need_of(head, limit) + if_reset(resets, need_of(tail, limit))
  end

  @spec merge_clocks(clocks(), integer(), clocks(), limits()) :: clocks()
  def merge_clocks({drive, work}, edge, {next_drive, next_work}, {drive_limit, work_limit} = limits) do
    leg = drive |> tail() |> along(tail(work), edge, limits) |> with_rest(trail_rest(drive) or lead_rest(next_drive))
    {merge(drive, edge, next_drive, drive_limit, leg), merge(work, edge, next_work, work_limit, leg)}
  end

  @spec fold([token()], limits()) :: {{integer(), integer()}, {integer(), integer()}}
  def fold(tokens, limits), do: tokens |> fold_tokens({empty(), empty()}, limits) |> answer(limits)

  @spec fold_split([token()], non_neg_integer(), limits()) :: {{integer(), integer()}, {integer(), integer()}}
  def fold_split(tokens, split, limits) do
    {before, rest} = Enum.split(tokens, max(split, 0))
    before |> fold_tokens({empty(), empty()}, limits) |> join(rest, 0, limits) |> answer(limits)
  end

  defp join(first, [{:leg, edge} | rest], lead_run, limits) do
    second = fold_tokens(rest, add_lead_run({empty(), empty()}, lead_run), limits)
    merge_clocks(first, edge, second, limits)
  end

  defp join(first, [{:stop, service} | rest], lead_run, limits),
    do: join(add_work(first, service), rest, lead_run, limits)

  defp join(first, [:break | rest], lead_run, limits), do: join(first, rest, lead_run + 1, limits)
  defp join(first, [], _lead_run, _limits), do: first

  defp fold_tokens([], clocks, _limits), do: clocks

  defp fold_tokens([{:leg, edge} | rest], clocks, limits),
    do: fold_tokens(rest, merge_clocks(clocks, edge, {empty(), empty()}, limits), limits)

  defp fold_tokens([{:stop, service} | rest], clocks, limits), do: fold_tokens(rest, add_work(clocks, service), limits)
  defp fold_tokens([:break | rest], clocks, limits), do: fold_tokens(rest, add_trail_run(clocks), limits)

  defp add_work({drive, {head, excess, tail, 0, lead_run, trail_run, need, lead_rest, trail_rest}}, work),
    do: {drive, {head + work, excess, tail + work, 0, lead_run, trail_run, need, lead_rest, trail_rest}}

  defp add_work({drive, {head, excess, tail, resets, lead_run, trail_run, need, lead_rest, trail_rest}}, work),
    do: {drive, {head, excess, tail + work, resets, lead_run, trail_run, need, lead_rest, trail_rest}}

  defp add_trail_run({drive, work}), do: {bump_trail_run(drive), bump_trail_run(work)}

  defp bump_trail_run({head, excess, tail, resets, lead_run, trail_run, need, lead_rest, trail_rest}),
    do: {head, excess, tail, resets, lead_run, trail_run + 1, need, lead_rest, trail_rest}

  defp add_lead_run({drive, work}, count), do: {bump_lead_run(drive, count), bump_lead_run(work, count)}

  defp bump_lead_run({head, excess, tail, resets, lead_run, trail_run, need, lead_rest, trail_rest}, count),
    do: {head, excess, tail, resets, lead_run + count, trail_run, need, lead_rest, trail_rest}

  defp answer({drive, work}, {drive_limit, work_limit}),
    do:
      {{overrun(drive, drive_limit), missing(drive, drive_limit)},
       {overrun(work, work_limit), missing(work, work_limit)}}

  defp merge_leg(0, {head, excess, tail, resets, lead_run, need, lead_rest}, edge, next, limit, _leg) do
    {next_head, next_excess, next_tail, next_resets, next_trail_run, next_need, next_trail_rest} = next
    mid = tail + edge + next_head
    closes_mid = resets > 0 and next_resets > 0

    {pick(resets, head, mid), excess + next_excess + if_closes(closes_mid, clip(mid, limit)),
     pick(next_resets, next_tail, mid), resets + next_resets, lead_run, next_trail_run,
     need + next_need + if_closes(closes_mid, need_of(mid, limit)), lead_rest, next_trail_rest}
  end

  defp merge_leg(on_leg, {head, excess, tail, resets, lead_run, need, lead_rest}, edge, next, limit, leg) do
    {next_head, next_excess, next_tail, next_resets, next_trail_run, next_need, next_trail_rest} = next
    {closed, left} = across_breaks(tail, edge, on_leg, leg)
    after_breaks = left + next_head

    {pick(resets, head, closed),
     excess + next_excess + if_reset(resets, clip(closed, limit)) + if_reset(next_resets, clip(after_breaks, limit)),
     pick(next_resets, next_tail, after_breaks), resets + next_resets + 1, lead_run, next_trail_run,
     need + next_need + if_reset(resets, need_of(closed, limit)) + if_reset(next_resets, need_of(after_breaks, limit)),
     lead_rest, next_trail_rest}
  end

  defp room(stretch, limit) when stretch < limit, do: limit - stretch
  defp room(_stretch, _limit), do: 0

  defp pick(0, _kept, joined), do: joined
  defp pick(_resets, kept, _joined), do: kept

  defp if_reset(0, _amount), do: 0
  defp if_reset(_resets, amount), do: amount

  defp if_closes(true, amount), do: amount
  defp if_closes(false, _amount), do: 0

  defp tail({_head, _excess, tail, _resets, _lead_run, _trail_run, _need, _lead_rest, _trail_rest}), do: tail

  defp trail_rest({_head, _excess, _tail, _resets, _lead_run, _trail_run, _need, _lead_rest, trail_rest}),
    do: trail_rest

  defp lead_rest({_head, _excess, _tail, _resets, _lead_run, _trail_run, _need, lead_rest, _trail_rest}), do: lead_rest
end
