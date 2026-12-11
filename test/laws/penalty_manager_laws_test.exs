defmodule ExVrp.PenaltyManagerLawsTest do
  @moduledoc """
  Lean proofs of how `ExVrp.PenaltyManager.updated_penalty/3` moves a penalty, for every
  penalty, every bound and every non-empty list of registered feasibilities:

    * nothing registered leaves the penalty as it is;
    * no feasible solution at all, with a target above the tolerance, multiplies it by the
      fourth power of `:penalty_increase`;
    * otherwise a feasible share below `:target_feasible` less `:feas_tolerance` multiplies it
      by `:penalty_increase`, a share above the target plus the tolerance by
      `:penalty_decrease`, and a share in between leaves it;
    * whichever applies, the result is then clipped to `:min_penalty` and `:max_penalty` with
      `max/2` then `min/2`.

  And `ExVrp.PenaltyManager.new/4` puts the time-warp and distance penalties within
  `[min_penalty, max_penalty]`, whatever they are given, as long as the bounds are ordered.

  The laws are stated on the share as Elixir computes it (`count / length` as a float) and ask
  that the arithmetic they name return a number: a product or difference of floats can overflow,
  which raises. They do not claim that multiplying by an increase above `1.0` makes the penalty
  larger: that needs the rounding of float products, for which Lynx has lemmas (`mul_nearest`) but
  which these laws leave out. The cutoffs are `Enum`'s paths for other enumerables and ranges and
  error formatting, which a list never reaches. The lemmas are in `penalty_manager_laws/`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.PenaltyManager
  alias ExVrp.PenaltyManager.Params

  @moduletag timeout: to_timeout(minute: 5)

  laws "penalty updates" do
    cutoff_impls Enumerable, except: [List]
    cutoff &String.Chars.to_string/1
    cutoff &Kernel.inspect/1
    cutoff &ArgumentError.exception/1
    cutoff Range

    postlude "penalty_manager_laws"

    law nothing_registered_leaves_the_penalty(penalty, min, max, increase, decrease, target, tolerance),
      ensures:
        PenaltyManager.updated_penalty(penalty, [], params(min, max, increase, decrease, target, tolerance)) ==
          penalty,
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp [«nothing_registered_leaves_the_penalty:ensures/7», «params/6»,
        Elixir.ExVrp.PenaltyManager.«updated_penalty/3», Elixir.Enum.«empty?/1», Lynx.Except.guard,
        Lynx.Except.tryWith, Lynx.Term.isMember]
      """

    law too_few_feasible_multiplies_by_the_increase(penalty, feasible, min, max, increase, decrease, target, tolerance),
      requires:
        registered?(feasible) and not (count(feasible) == 0 and target > tolerance) and
          share(feasible) < target - tolerance and is_number(penalty * increase),
      ensures:
        PenaltyManager.updated_penalty(penalty, feasible, params(min, max, increase, decrease, target, tolerance)) ==
          clip(penalty * increase, min, max),
      proof: ~LEAN"""
      simp only [«too_few_feasible_multiplies_by_the_increase:requires/8», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨⟨⟨registered, catchup⟩, few⟩, product⟩ := requires
      obtain ⟨b, bs, rfl⟩ := registered_list _ registered
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      simp only [count_helper] at catchup
      simp only [«share/1», count_helper, Erlang.erlang.«length/1_list»] at few
      have catchup := catchup_false _ _ _ catchup
      simp only [List.length_map, List.length_cons, ok_bind] at few
      obtain ⟨s, hs, few⟩ := bind_ok few
      obtain ⟨m, hm, few⟩ := bind_ok few
      obtain ⟨v, hv, -⟩ := bind_ok product
      push_cast at hs
      simp only [Lynx.apply, «too_few_feasible_multiplies_by_the_increase:ensures/8», «params/6»,
        Elixir.ExVrp.PenaltyManager.«updated_penalty/3»]
      have hl : Erlang.erlang.«length/1» (Lynx.Term.list (bool b :: List.map bool bs)) =
          .ok (.integer (↑bs.length + 1)) := by
        simpa using Erlang.erlang.«length/1_list» (bool b :: List.map bool bs)
      have gt : countTrue (b :: bs) = 0 → Erlang.erlang.«>/2» target tolerance = .ok (.atom "false") := catchup
      by_cases zero : countTrue (b :: bs) = 0
      · have gt := gt zero
        simp only [zero] at hs
        simp [zero, gt, empty_false_cons, count_eq_cons, hl, hs, hm, hv, few, «clip/3»,
          Elixir.ExVrp.PenaltyManager.«clip_penalty/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
          Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember, Erlang.erlang.«max/2», Erlang.erlang.«min/2»]
      simp [zero, empty_false_cons, count_eq_cons, hl, hs, hm, hv, few, «clip/3»,
        Elixir.ExVrp.PenaltyManager.«clip_penalty/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember, Erlang.erlang.«max/2», Erlang.erlang.«min/2»]
      """

    law none_feasible_multiplies_by_the_fourth_power(
          penalty,
          feasible,
          min,
          max,
          increase,
          decrease,
          target,
          tolerance
        ),
        requires:
          registered?(feasible) and count(feasible) == 0 and target > tolerance and is_number(share(feasible)) and
            is_number(penalty * :math.pow(increase, 4)),
        ensures:
          PenaltyManager.updated_penalty(penalty, feasible, params(min, max, increase, decrease, target, tolerance)) ==
            clip(penalty * :math.pow(increase, 4), min, max),
        proof: ~LEAN"""
        simp only [«none_feasible_multiplies_by_the_fourth_power:requires/8», Lynx.Term.true,
          Lynx.Except.andAlso_eq_true] at requires
        obtain ⟨⟨⟨⟨registered, none⟩, gt⟩, rate⟩, product⟩ := requires
        obtain ⟨b, bs, rfl⟩ := registered_list _ registered
        refine ⟨1, fun depth deep => ?_⟩
        obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
        simp only [count_helper, ok_bind] at none
        have zero : countTrue (b :: bs) = 0 := by simpa using none
        simp only [«share/1», count_helper, Erlang.erlang.«length/1_list», List.length_map, List.length_cons, ok_bind] at rate
        obtain ⟨s, hs, -⟩ := bind_ok rate
        push_cast at hs
        obtain ⟨p4, hp4, product⟩ := bind_ok product
        obtain ⟨v, hv, -⟩ := bind_ok product
        have hl : Erlang.erlang.«length/1» (Lynx.Term.list (bool b :: List.map bool bs)) =
            .ok (.integer (↑bs.length + 1)) := by
          simpa using Erlang.erlang.«length/1_list» (bool b :: List.map bool bs)
        simp only [Lynx.apply, «none_feasible_multiplies_by_the_fourth_power:ensures/8», «params/6»,
          Elixir.ExVrp.PenaltyManager.«updated_penalty/3»]
        simp only [zero] at hs
        simp [zero, gt, empty_false_cons, count_eq_cons, hl, hs, hp4, hv, «clip/3»,
          Elixir.ExVrp.PenaltyManager.«clip_penalty/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
          Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember, Erlang.erlang.«max/2», Erlang.erlang.«min/2»]
        """

    law too_many_feasible_multiplies_by_the_decrease(
          penalty,
          feasible,
          min,
          max,
          increase,
          decrease,
          target,
          tolerance
        ),
        requires:
          registered?(feasible) and not (count(feasible) == 0 and target > tolerance) and
            not (share(feasible) < target - tolerance) and share(feasible) > target + tolerance and
            is_number(penalty * decrease),
        ensures:
          PenaltyManager.updated_penalty(penalty, feasible, params(min, max, increase, decrease, target, tolerance)) ==
            clip(penalty * decrease, min, max),
        proof: ~LEAN"""
        simp only [«too_many_feasible_multiplies_by_the_decrease:requires/8», Lynx.Term.true,
          Lynx.Except.andAlso_eq_true] at requires
        obtain ⟨⟨⟨⟨registered, catchup⟩, notFew⟩, many⟩, product⟩ := requires
        obtain ⟨b, bs, rfl⟩ := registered_list _ registered
        refine ⟨1, fun depth deep => ?_⟩
        obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
        simp only [count_helper] at catchup
        have gt : countTrue (b :: bs) = 0 → Erlang.erlang.«>/2» target tolerance = .ok (.atom "false") :=
          catchup_false _ _ _ catchup
        simp only [«share/1», count_helper, Erlang.erlang.«length/1_list», List.length_map, List.length_cons, ok_bind] at notFew many
        obtain ⟨s, hs, notFew⟩ := bind_ok notFew
        obtain ⟨m, hm, notFew⟩ := bind_ok notFew
        have hr := lt_false_of_ge notFew
        obtain ⟨s', hs', many⟩ := bind_ok many
        rw [hs] at hs'
        cases hs'
        obtain ⟨p, hp, many⟩ := bind_ok many
        obtain ⟨v, hv, -⟩ := bind_ok product
        push_cast at hs
        have hl : Erlang.erlang.«length/1» (Lynx.Term.list (bool b :: List.map bool bs)) =
            .ok (.integer (↑bs.length + 1)) := by
          simpa using Erlang.erlang.«length/1_list» (bool b :: List.map bool bs)
        simp only [Lynx.apply, «too_many_feasible_multiplies_by_the_decrease:ensures/8», «params/6»,
          Elixir.ExVrp.PenaltyManager.«updated_penalty/3»]
        by_cases zero : countTrue (b :: bs) = 0
        · have gt := gt zero
          simp only [zero] at hs
          simp [zero, gt, empty_false_cons, count_eq_cons, hl, hs, hm, hr, hp, many, hv, «clip/3»,
            Elixir.ExVrp.PenaltyManager.«clip_penalty/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
            Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember, Erlang.erlang.«max/2», Erlang.erlang.«min/2»]
        simp [zero, empty_false_cons, count_eq_cons, hl, hs, hm, hr, hp, many, hv, «clip/3»,
          Elixir.ExVrp.PenaltyManager.«clip_penalty/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
          Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember, Erlang.erlang.«max/2», Erlang.erlang.«min/2»]
        """

    law within_tolerance_keeps_the_penalty(penalty, feasible, min, max, increase, decrease, target, tolerance),
      requires:
        registered?(feasible) and not (count(feasible) == 0 and target > tolerance) and
          not (share(feasible) < target - tolerance) and not (share(feasible) > target + tolerance),
      ensures:
        PenaltyManager.updated_penalty(penalty, feasible, params(min, max, increase, decrease, target, tolerance)) ==
          clip(penalty, min, max),
      proof: ~LEAN"""
      simp only [«within_tolerance_keeps_the_penalty:requires/8», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨⟨⟨registered, catchup⟩, notFew⟩, notMany⟩ := requires
      obtain ⟨b, bs, rfl⟩ := registered_list _ registered
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      simp only [count_helper] at catchup
      have gt : countTrue (b :: bs) = 0 → Erlang.erlang.«>/2» target tolerance = .ok (.atom "false") :=
        catchup_false _ _ _ catchup
      simp only [«share/1», count_helper, Erlang.erlang.«length/1_list», List.length_map, List.length_cons, ok_bind] at notFew notMany
      obtain ⟨s, hs, notFew⟩ := bind_ok notFew
      obtain ⟨m, hm, notFew⟩ := bind_ok notFew
      have hr := lt_false_of_ge notFew
      obtain ⟨s', hs', notMany⟩ := bind_ok notMany
      rw [hs] at hs'
      cases hs'
      obtain ⟨p, hp, notMany⟩ := bind_ok notMany
      have hq := gt_false_of_le notMany
      push_cast at hs
      have hl : Erlang.erlang.«length/1» (Lynx.Term.list (bool b :: List.map bool bs)) =
          .ok (.integer (↑bs.length + 1)) := by
        simpa using Erlang.erlang.«length/1_list» (bool b :: List.map bool bs)
      simp only [Lynx.apply, «within_tolerance_keeps_the_penalty:ensures/8», «params/6»,
        Elixir.ExVrp.PenaltyManager.«updated_penalty/3»]
      by_cases zero : countTrue (b :: bs) = 0
      · have gt := gt zero
        simp only [zero] at hs
        simp [zero, gt, empty_false_cons, count_eq_cons, hl, hs, hm, hr, hp, hq, «clip/3»,
          Elixir.ExVrp.PenaltyManager.«clip_penalty/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
          Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember, Erlang.erlang.«max/2», Erlang.erlang.«min/2»]
      simp [zero, empty_false_cons, count_eq_cons, hl, hs, hm, hr, hp, hq, «clip/3»,
        Elixir.ExVrp.PenaltyManager.«clip_penalty/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember, Erlang.erlang.«max/2», Erlang.erlang.«min/2»]
      """

    law a_new_managers_penalties_lie_within_the_bounds(time_warp, distance, min, max),
      requires: is_number(min) and is_number(max) and min <= max,
      ensures:
        within?(
          PenaltyManager.new([], time_warp, distance, params(min, max, 1.25, 0.85, 0.65, 0.05)).tw_penalty,
          min,
          max
        ) and
          within?(
            PenaltyManager.new([], time_warp, distance, params(min, max, 1.25, 0.85, 0.65, 0.05)).dist_penalty,
            min,
            max
          ),
      proof: ~LEAN"""
      simp only [«a_new_managers_penalties_lie_within_the_bounds:requires/4», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨-, ordered⟩ := requires
      obtain ⟨tw, htw, tw_low, tw_high⟩ := clip_within time_warp min max ordered
      obtain ⟨dist, hdist, dist_low, dist_high⟩ := clip_within distance min max ordered
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      simp [«a_new_managers_penalties_lie_within_the_bounds:ensures/4», «params/6», «within?/3»,
        Elixir.ExVrp.PenaltyManager.«new/4», Elixir.ExVrp.PenaltyManager.«clip_penalty/2»,
        Elixir.ExVrp.PenaltyManager.«clip_penalties/2», Elixir.Enum.«map/2», Elixir.Enum.«-map/2-lists^map/1-/2»,
        Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, Lynx.Except.guard, Lynx.Except.tryWith,
        Erlang.erlang.«is_function/2», htw, hdist, tw_low, tw_high, dist_low, dist_high]
      """
  end

  def within?(penalty, min, max), do: min <= penalty and penalty <= max

  def params(min, max, increase, decrease, target, tolerance) do
    %Params{
      min_penalty: min,
      max_penalty: max,
      penalty_increase: increase,
      penalty_decrease: decrease,
      target_feasible: target,
      feas_tolerance: tolerance
    }
  end

  def clip(penalty, min, max), do: penalty |> max(min) |> min(max)

  def registered?([feasible]), do: is_boolean(feasible)
  def registered?([feasible | rest]), do: is_boolean(feasible) and registered?(rest)
  def registered?(_other), do: false

  def count([true | rest]), do: 1 + count(rest)
  def count([_infeasible | rest]), do: count(rest)
  def count([]), do: 0

  def share(feasible), do: count(feasible) / length(feasible)

  property "the laws hold on generated penalties" do
    check all(
            penalty <- one_of([float(min: 0.0, max: 1.0e6), integer(0..1_000_000)]),
            feasible <- list_of(boolean(), min_length: 1, max_length: 20),
            min <- float(min: 0.0, max: 10.0),
            spread <- float(min: 0.0, max: 1.0e6),
            increase <- float(min: 1.0, max: 3.0),
            decrease <- float(min: 0.1, max: 1.0),
            target <- float(min: 0.0, max: 1.0),
            tolerance <- float(min: 0.0, max: 0.5)
          ) do
      args = [penalty, feasible, min, min + spread, increase, decrease, target, tolerance]

      for law <- [
            &too_few_feasible_multiplies_by_the_increase/8,
            &none_feasible_multiplies_by_the_fourth_power/8,
            &too_many_feasible_multiplies_by_the_decrease/8,
            &within_tolerance_keeps_the_penalty/8
          ] do
        assert holds_or_out_of_domain?(fn -> apply(law, args) end)
      end

      assert nothing_registered_leaves_the_penalty(penalty, min, min + spread, increase, decrease, target, tolerance)
      assert a_new_managers_penalties_lie_within_the_bounds(penalty, penalty / 2, min, min + spread)
    end
  end

  defp holds_or_out_of_domain?(law) do
    law.()
  rescue
    ArgumentError -> true
  end
end
