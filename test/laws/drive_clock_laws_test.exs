defmodule ExVrp.DriveClockLawsTest do
  @moduledoc """
  Lean proofs about `ExVrp.Reference.DriveClock`, the model of `c_src/ex_vrp/DriveClock.h` that
  `ExVrp.DriveClockDifferentialTest` holds the NIF to.

  The search prices a stretch no break covers yet as `ceil(stretch / limit) - 1` missing breaks,
  which `need_of/2` computes as `(stretch - 1) / limit`: the breaks it counts split the stretch
  into pieces no longer than the limit, and one break fewer would not. A stretch lacks a break
  exactly when it overruns its limit.
  """
  use ExUnit.Case, async: true
  use Lynx.Case, async: true

  alias ExVrp.Reference.DriveClock

  @moduletag timeout: to_timeout(minute: 5)

  laws "drive clock" do
    law(need_of_counts_the_breaks_a_stretch_lacks(stretch, limit),
      requires: is_integer(stretch) and is_integer(limit) and stretch > 0 and limit > 0,
      ensures:
        DriveClock.need_of(stretch, limit) * limit < stretch and
          stretch <= (DriveClock.need_of(stretch, limit) + 1) * limit,
      proof: ~LEAN"""
      obtain ⟨stretch, rfl⟩ : ∃ n : Int, stretch = .integer n := by
        cases stretch <;> simp [«need_of_counts_the_breaks_a_stretch_lacks:requires/2»] at requires ⊢
      obtain ⟨limit, rfl⟩ : ∃ n : Int, limit = .integer n := by
        cases limit <;> simp [«need_of_counts_the_breaks_a_stretch_lacks:requires/2»] at requires ⊢
      simp [«need_of_counts_the_breaks_a_stretch_lacks:requires/2»] at requires
      obtain ⟨positive, limit_positive⟩ := requires
      by_cases over : limit < stretch
      · have quotient := Int.tdiv_eq_ediv_of_nonneg (a := stretch - 1) (b := limit) (by omega)
        have below := Int.ediv_mul_le (stretch - 1) (b := limit) (by omega)
        have above := Int.lt_ediv_add_one_mul_self (stretch - 1) (b := limit) limit_positive
        simp [«need_of_counts_the_breaks_a_stretch_lacks:ensures/2», Elixir.ExVrp.Reference.DriveClock.«need_of/2»,
          over, Erlang.erlang.«div/2», show limit ≠ 0 by omega, quotient]
        omega
      · simp [«need_of_counts_the_breaks_a_stretch_lacks:ensures/2», Elixir.ExVrp.Reference.DriveClock.«need_of/2»,
          over]
        omega
      """
    )

    law(a_stretch_lacks_a_break_exactly_when_it_overruns(stretch, limit),
      requires: is_integer(stretch) and is_integer(limit) and limit > 0,
      ensures: DriveClock.need_of(stretch, limit) == 0 == (DriveClock.clip(stretch, limit) == 0),
      proof: ~LEAN"""
      obtain ⟨stretch, rfl⟩ : ∃ n : Int, stretch = .integer n := by
        cases stretch <;> simp [«a_stretch_lacks_a_break_exactly_when_it_overruns:requires/2»] at requires ⊢
      obtain ⟨limit, rfl⟩ : ∃ n : Int, limit = .integer n := by
        cases limit <;> simp [«a_stretch_lacks_a_break_exactly_when_it_overruns:requires/2»] at requires ⊢
      simp [«a_stretch_lacks_a_break_exactly_when_it_overruns:requires/2»] at requires
      by_cases over : limit < stretch
      · have quotient := Int.tdiv_eq_ediv_of_nonneg (a := stretch - 1) (b := limit) (by omega)
        have above := Int.lt_ediv_add_one_mul_self (stretch - 1) (b := limit) requires
        have positive : 0 < (stretch - 1) / limit := by
          have nonneg := Int.ediv_nonneg (a := stretch - 1) (b := limit) (by omega) (by omega)
          rcases (show (stretch - 1) / limit = 0 ∨ 0 < (stretch - 1) / limit by omega) with zero | pos
          · rw [zero] at above
            omega
          · exact pos
        simp [«a_stretch_lacks_a_break_exactly_when_it_overruns:ensures/2»,
          Elixir.ExVrp.Reference.DriveClock.«need_of/2», Elixir.ExVrp.Reference.DriveClock.«clip/2», over,
          Erlang.erlang.«div/2», show limit ≠ 0 by omega, quotient]
        simp [show (stretch - 1) / limit ≠ 0 by omega, show stretch - limit ≠ 0 by omega]
      · simp [«a_stretch_lacks_a_break_exactly_when_it_overruns:ensures/2»,
          Elixir.ExVrp.Reference.DriveClock.«need_of/2», Elixir.ExVrp.Reference.DriveClock.«clip/2», over]
      """
    )
  end
end
