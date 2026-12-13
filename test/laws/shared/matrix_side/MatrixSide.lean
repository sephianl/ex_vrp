module

public import Elixir.ExVrp.Matrix

@[expose] public section

namespace Elixir.ExVrp

open Lynx

theorem floor_half (k : Int) : ((k : Rat) + 1 / 2).floor = k := by
  apply Int.le_antisymm
  · have := (Rat.floor_lt_iff (a := (k : Rat) + 1 / 2) (x := k + 1)).2 (by grind)
    omega
  · exact Rat.le_floor_iff.2 (by grind)

/-- `round/1` of a float that holds an integer is that integer. -/
theorem round_integral {root : Term.FiniteFloat} {value : Int} (exact : root.toRat = value) :
    Erlang.erlang.«round/1» (.float root) = .ok (.integer value) := by
  simp only [Erlang.erlang.«round/1», Except.ok.injEq, Term.integer.injEq]
  unfold Term.FiniteFloat.toRat at exact
  split at exact
  · rename_i negative
    have magnitude : root.magnitude = ((-value : Int) : Rat) := by grind
    rw [magnitude, floor_half]
    simp [negative]
  · rename_i positive
    rw [exact, floor_half]
    simp [positive]

/-- The side `Matrix.side/1` takes from a binary of `side * side` cells is `side`, below `2 ^ 26`,
where the cell count converts to binary64 exactly. -/
theorem side_of {matrix : Term} {side : Nat} (small : side < 2 ^ 26)
    (sized : Erlang.erlang.«byte_size/1» matrix = .ok (.integer (side * side * 8))) :
    Elixir.ExVrp.Matrix.«side/1» matrix = .ok (.integer side) := by
  unfold Elixir.ExVrp.Matrix.«side/1»
  have cells : ((side : Int) * side * 8) / 8 = side * side := by omega
  have divided : Erlang.erlang.«div/2» (.integer ((side : Int) * side * 8)) (.integer 8) =
      .ok (.integer ((side : Int) * side)) := by
    rw [Erlang.erlang.«div/2_nonneg» _ _ (Int.mul_nonneg (Int.mul_nonneg (by omega) (by omega)) (by omega))
      (by decide), cells]
  rw [sized]
  dsimp only [bind, Except.bind]
  rw [divided]
  dsimp only
  obtain ⟨squared, squared_ok, squared_exact⟩ :=
    Term.FiniteFloat.ofInt_exact ((side : Int) * side) (by
      have : side * side < 2 ^ 52 := by
        have := Nat.mul_lt_mul'' small small
        omega
      omega)
  obtain ⟨root_of, root_of_ok, root_of_exact⟩ := Term.FiniteFloat.ofInt_exact (side : Int) (by omega)
  rw [Erlang.math.sqrt_integer, squared_ok]
  dsimp only
  rw [Erlang.math.sqrt_float]
  cases rooted : squared.sqrt with
  | none =>
    have := (Term.FiniteFloat.sqrt_eq_none squared).1 rooted
    rw [squared_exact] at this
    have : (0 : Rat) ≤ ((side : Int) * side : Int) := by
      exact Rat.intCast_nonneg.2 (Int.mul_nonneg (by omega) (by omega))
    grind
  | some root =>
    have exact := Term.FiniteFloat.sqrt_exact rooted root_of (by rw [root_of_exact]; exact Rat.intCast_nonneg.2 (by omega))
      (by rw [squared_exact, root_of_exact]; push_cast; rfl)
    rw [root_of_exact] at exact
    exact round_integral exact

end Elixir.ExVrp
