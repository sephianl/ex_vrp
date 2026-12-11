defmodule ExVrp.CostEvaluatorLawsTest do
  @moduledoc """
  Lean proofs about `ExVrp.Reference.CostEvaluator`, the model of `c_src/ex_vrp/CostEvaluator.h`
  that `ExVrp.CostEvaluatorDifferentialTest` holds the NIF to.

  Each infeasibility penalty grows with its violation and is never negative, for a weight that
  is not negative, so the penalised cost of a solution grows with each of its violations: the
  other terms of the sum do not depend on them. Saturating each penalty at `max_penalty/0` keeps
  both: a saturated penalty stops growing but never shrinks. A load within capacity costs no
  penalty.

  The weights here are integers. The C++ weights are doubles, and Lynx keeps IEEE
  multiplication opaque to proofs, so the laws do not reach a fractional weight; the
  differential test covers those.
  """
  use ExUnit.Case, async: true
  use Lynx.Case, async: true

  alias ExVrp.Reference.CostEvaluator

  @moduletag timeout: to_timeout(minute: 5)

  laws "cost evaluator" do
    law(a_penalty_grows_with_its_violation(smaller, larger, weight),
      requires:
        is_integer(smaller) and is_integer(larger) and is_integer(weight) and smaller >= 0 and smaller <= larger and
          weight >= 0,
      ensures: CostEvaluator.penalty(smaller, weight) <= CostEvaluator.penalty(larger, weight),
      proof: ~LEAN"""
      have shape : ∀ x : Lynx.Term, Erlang.erlang.«is_integer/1» x = .ok (.atom "true") → ∃ n : Int, x = .integer n := by
        intro x valid
        cases x <;> simp at valid ⊢
      simp [«a_penalty_grows_with_its_violation:requires/3»] at requires
      obtain ⟨⟨⟨⟨⟨smaller_valid, larger_valid⟩, weight_valid⟩, non_negative⟩, ordered⟩, weight_non_negative⟩ := requires
      obtain ⟨smaller, rfl⟩ := shape smaller smaller_valid
      obtain ⟨larger, rfl⟩ := shape larger larger_valid
      obtain ⟨weight, rfl⟩ := shape weight weight_valid
      simp at non_negative ordered weight_non_negative
      have grows := Int.mul_le_mul_of_nonneg_right ordered weight_non_negative
      have positive := Int.mul_nonneg non_negative weight_non_negative
      have larger_positive := Int.mul_nonneg (show (0 : Int) ≤ larger by omega) weight_non_negative
      by_cases zero : smaller = 0 <;> by_cases empty : larger = 0 <;>
        simp [«a_penalty_grows_with_its_violation:ensures/3», Elixir.ExVrp.Reference.CostEvaluator.«penalty/2»,
          zero, empty, Erlang.erlang.«trunc/1», Erlang.erlang.«min/2», Int.isLE_compare] <;>
        (repeat' split) <;> simp_all [Int.isLE_compare, Int.isGE_compare] <;> omega
      """
    )

    law(a_penalty_is_never_negative(violation, weight),
      requires: is_integer(violation) and is_integer(weight) and violation >= 0 and weight >= 0,
      ensures: CostEvaluator.penalty(violation, weight) >= 0,
      proof: ~LEAN"""
      have shape : ∀ x : Lynx.Term, Erlang.erlang.«is_integer/1» x = .ok (.atom "true") → ∃ n : Int, x = .integer n := by
        intro x valid
        cases x <;> simp at valid ⊢
      simp [«a_penalty_is_never_negative:requires/2»] at requires
      obtain ⟨⟨⟨violation_valid, weight_valid⟩, non_negative⟩, weight_non_negative⟩ := requires
      obtain ⟨violation, rfl⟩ := shape violation violation_valid
      obtain ⟨weight, rfl⟩ := shape weight weight_valid
      simp at non_negative weight_non_negative
      have positive := Int.mul_nonneg non_negative weight_non_negative
      by_cases zero : violation = 0 <;>
        simp [«a_penalty_is_never_negative:ensures/2», Elixir.ExVrp.Reference.CostEvaluator.«penalty/2», zero,
          Erlang.erlang.«trunc/1», Erlang.erlang.«min/2», Int.isLE_compare] <;>
        (repeat' split) <;> simp_all [Int.isLE_compare, Int.isGE_compare] <;> omega
      """
    )

    law(a_load_within_capacity_costs_no_penalty(load, capacity, weight),
      requires: is_integer(load) and is_integer(capacity) and is_integer(weight) and load <= capacity,
      ensures: CostEvaluator.load_penalty(load, capacity, weight) == 0,
      proof: ~LEAN"""
      have shape : ∀ x : Lynx.Term, Erlang.erlang.«is_integer/1» x = .ok (.atom "true") → ∃ n : Int, x = .integer n := by
        intro x valid
        cases x <;> simp at valid ⊢
      simp [«a_load_within_capacity_costs_no_penalty:requires/3»] at requires
      obtain ⟨⟨⟨load_valid, capacity_valid⟩, weight_valid⟩, within⟩ := requires
      obtain ⟨load, rfl⟩ := shape load load_valid
      obtain ⟨capacity, rfl⟩ := shape capacity capacity_valid
      obtain ⟨weight, rfl⟩ := shape weight weight_valid
      simp at within
      by_cases over : capacity ≤ load
      · obtain rfl : load = capacity := by omega
        simp [«a_load_within_capacity_costs_no_penalty:ensures/3»,
          Elixir.ExVrp.Reference.CostEvaluator.«load_penalty/3», Elixir.ExVrp.Reference.CostEvaluator.«penalty/2»,
          Erlang.erlang.«max/2»]
      · simp [«a_load_within_capacity_costs_no_penalty:ensures/3»,
          Elixir.ExVrp.Reference.CostEvaluator.«load_penalty/3», Elixir.ExVrp.Reference.CostEvaluator.«penalty/2»,
          Erlang.erlang.«max/2», Int.isGE_compare, over]
      """
    )
  end
end
