defmodule ExVrp.DriveClockDifferentialTest do
  @moduledoc """
  Holds the NIF's break clocks to `ExVrp.Reference.DriveClock`, folded over the same token
  routes as `ExVrp.DriveClockTest`, whole and split in two. The split folds exactly only where
  the second part holds no break of its own (see `DriveClock.h`), but the model folds the split
  the same way the NIF does, so the two must agree on every split. Limits reach up to an
  unbounded clock, and stretches up to 2^40.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ExVrp.Native
  alias ExVrp.Reference.DriveClock

  @moduletag :nif_required

  @unbounded 9_223_372_036_854_775_807

  defp amount, do: one_of([integer(0..400), integer(0..1_099_511_627_776)])

  defp token, do: frequency([{4, map(amount(), &{:leg, &1})}, {2, map(amount(), &{:stop, &1})}, {2, constant(:break)}])

  defp finite_limit, do: integer(1..500)

  defp limit, do: one_of([finite_limit(), constant(@unbounded)])

  defp limits, do: one_of([tuple({finite_limit(), limit()}), tuple({limit(), finite_limit()})])

  property "the NIF folds a route's clocks as the model does" do
    check all(tokens <- list_of(token(), max_length: 12), {drive, work} = limits <- limits(), max_runs: 2_000) do
      assert Native.drive_clock_fold_nif(tokens, drive, work) == DriveClock.fold(tokens, limits)
    end
  end

  property "the NIF folds a route split in two as the model does" do
    check all(
            tokens <- list_of(token(), max_length: 12),
            split <- integer(0..12),
            {drive, work} = limits <- limits(),
            max_runs: 2_000
          ) do
      assert Native.drive_clock_fold_split_nif(tokens, split, drive, work) ==
               DriveClock.fold_split(tokens, split, limits)
    end
  end
end
