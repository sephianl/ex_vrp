defmodule ExVrp.DutySegmentLawsTest do
  @moduledoc """
  Lean proofs about `ExVrp.Reference.DutySegment`, the model of `c_src/ex_vrp/DutySegment.h`
  that `ExVrp.DutySegmentDifferentialTest` holds the NIF to.

  A duty period prices the rests it lacks as `pieces/2` of its duty and of its driving, less
  one. `pieces/2` is `ceil(amount / limit)` for a bounded limit: that many periods no longer
  than the limit cover the amount, and one fewer does not. A period always has at least one
  piece, so it never lacks a negative number of rests.
  """
  use ExUnit.Case, async: true
  use Lynx.Case, async: true

  alias ExVrp.Reference.DutySegment

  @moduletag timeout: to_timeout(minute: 5)

  @int_max 9_223_372_036_854_775_807

  laws "duty segment" do
    law(pieces_cover_the_amount_and_one_fewer_would_not(amount, limit),
      requires: is_integer(amount) and is_integer(limit) and amount > 0 and limit > 0 and limit < @int_max,
      ensures:
        (DutySegment.pieces(amount, limit) - 1) * limit < amount and
          amount <= DutySegment.pieces(amount, limit) * limit,
      proof: ~LEAN"""
      have shape : ∀ x : Lynx.Term, Erlang.erlang.«is_integer/1» x = .ok (.atom "true") → ∃ n : Int, x = .integer n := by
        intro x valid
        cases x <;> simp at valid ⊢
      simp [«pieces_cover_the_amount_and_one_fewer_would_not:requires/2»] at requires
      obtain ⟨⟨⟨⟨amount_valid, limit_valid⟩, positive⟩, limit_positive⟩, bounded⟩ := requires
      obtain ⟨amount, rfl⟩ := shape amount amount_valid
      obtain ⟨limit, rfl⟩ := shape limit limit_valid
      simp at positive limit_positive bounded
      by_cases within : amount ≤ limit
      · simp [«pieces_cover_the_amount_and_one_fewer_would_not:ensures/2»,
          Elixir.ExVrp.Reference.DutySegment.«pieces/2», within, show limit ≠ 9223372036854775807 by omega]
        omega
      · have quotient := Int.tdiv_eq_ediv_of_nonneg (a := amount + limit - 1) (b := limit) (by omega)
        have below := Int.ediv_mul_le (amount + limit - 1) (b := limit) (by omega)
        have above := Int.lt_ediv_add_one_mul_self (amount + limit - 1) (b := limit) limit_positive
        rw [Int.add_mul, Int.one_mul] at above
        simp [«pieces_cover_the_amount_and_one_fewer_would_not:ensures/2»,
          Elixir.ExVrp.Reference.DutySegment.«pieces/2», within, show limit ≠ 9223372036854775807 by omega,
          Erlang.erlang.«div/2», show limit ≠ 0 by omega, quotient, Int.sub_mul]
        omega
      """
    )

    law(a_period_has_at_least_one_piece(amount, limit),
      requires: is_integer(amount) and is_integer(limit) and limit > 0,
      ensures: DutySegment.pieces(amount, limit) >= 1,
      proof: ~LEAN"""
      obtain ⟨amount, rfl⟩ : ∃ n : Int, amount = .integer n := by
        cases amount <;> simp [«a_period_has_at_least_one_piece:requires/2»] at requires ⊢
      obtain ⟨limit, rfl⟩ : ∃ n : Int, limit = .integer n := by
        cases limit <;> simp [«a_period_has_at_least_one_piece:requires/2»] at requires ⊢
      simp [«a_period_has_at_least_one_piece:requires/2»] at requires
      by_cases unbounded : limit = 9223372036854775807
      · simp [«a_period_has_at_least_one_piece:ensures/2», Elixir.ExVrp.Reference.DutySegment.«pieces/2», unbounded]
      · by_cases within : amount ≤ limit
        · simp [«a_period_has_at_least_one_piece:ensures/2», Elixir.ExVrp.Reference.DutySegment.«pieces/2»,
            unbounded, within]
        · have quotient := Int.tdiv_eq_ediv_of_nonneg (a := amount + limit - 1) (b := limit) (by omega)
          have above := Int.lt_ediv_add_one_mul_self (amount + limit - 1) (b := limit) requires
          have nonneg := Int.ediv_nonneg (a := amount + limit - 1) (b := limit) (by omega) (by omega)
          simp [«a_period_has_at_least_one_piece:ensures/2», Elixir.ExVrp.Reference.DutySegment.«pieces/2»,
            unbounded, within, Erlang.erlang.«div/2», show limit ≠ 0 by omega, quotient]
          rcases (show (amount + limit - 1) / limit = 0 ∨ 0 < (amount + limit - 1) / limit by omega)
            with zero | pos
          · rw [zero] at above
            omega
          · omega
      """
    )
  end
end
