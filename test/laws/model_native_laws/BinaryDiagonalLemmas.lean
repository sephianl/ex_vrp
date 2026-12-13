module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import MatrixLemmas
public import MatrixSide
public import RangeAll

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- A diagonal cell `Matrix.zero_diagonal?/1` accepts is zero. -/
theorem diagonal_cell_true {matrix size index verdict : Term}
    (checked : Elixir.ExVrp.Matrix.«-zero_diagonal?/1-fun-0-/3» matrix size index = .ok verdict)
    (truthy : Truthy verdict) :
    Elixir.ExVrp.Matrix.«-zero_diagonal?/1-fun-0-/3» matrix size index = .ok Term.true := by
  unfold Elixir.ExVrp.Matrix.«-zero_diagonal?/1-fun-0-/3» at checked ⊢
  obtain ⟨_, scaled, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  obtain ⟨_, shifted, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  obtain ⟨_, celled, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  simp [scaled, shifted, celled, equal_truthy checked truthy]

/-- A binary matrix `Matrix.square?/2` accepts at `size` holds `size * size` cells. -/
theorem binary_square_of {depth : Nat} {bytes : ByteArray} {size : Int}
    (square : Square depth size (.bitstring bytes 0 (Term.Bitstring.valid_aligned bytes))) :
    (bytes.size : Int) = size * size * 8 := by
  obtain ⟨verdict, checked, truthy⟩ := square
  simp [Elixir.ExVrp.Matrix.«square?/2», Erlang.erlang.«byte_size/1»] at checked
  by_cases eq : (bytes.size : Int) = size * size * 8
  · exact eq
  · simp [eq] at checked
    subst checked
    simp [Truthy] at truthy

/-- The law reads a binary matrix's diagonal cell as `Matrix.zero_diagonal?/1` does. -/
theorem diagonal_cell_same (d : Dispatcher) (bytes : ByteArray) (size index : Term) :
    «-binary_diagonal_zero?/2-fun-0-/3» d (.bitstring bytes 0 (Term.Bitstring.valid_aligned bytes)) size index =
      Elixir.ExVrp.Matrix.«-zero_diagonal?/1-fun-0-/3» (.bitstring bytes 0 (Term.Bitstring.valid_aligned bytes))
        size index := by
  rfl

/-- A binary matrix square at `n` that `Matrix.zero_diagonal?/1` accepts is zero on its diagonal. -/
theorem binary_diagonal_of {depth D n : Nat} {bytes : ByteArray} {verdict : Term} (small : n < 2 ^ 26)
    (square : Square (depth + 1) n (.bitstring bytes 0 (Term.Bitstring.valid_aligned bytes)))
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)).pure
      (.function true "Elixir.ExVrp.Matrix" "zero_diagonal?" 1 #[])
        #[.bitstring bytes 0 (Term.Bitstring.valid_aligned bytes)] = .ok verdict)
    (truthy : Truthy verdict) :
    «binary_diagonal_zero?/2» (Dispatcher.ofTable Erlang.program.fun_table (D + 1))
      (.bitstring bytes 0 (Term.Bitstring.valid_aligned bytes)) (.integer n) = .ok Term.true := by
  have side := side_of (matrix := .bitstring bytes 0 (Term.Bitstring.valid_aligned bytes)) small
    (by simp [Erlang.erlang.«byte_size/1»]; exact_mod_cast binary_square_of square)
  simp only [Erlang.program.«Elixir.ExVrp.Matrix:zero_diagonal?/1».pure,
    Elixir.ExVrp.Model.«Elixir.ExVrp.Matrix:zero_diagonal?/1»] at checked
  unfold Elixir.ExVrp.Matrix.«zero_diagonal?/1» at checked
  simp [side, range_new, Elixir.Enum.«all?/2»] at checked
  have cells := predicate_range_all n 0 (n - 1) (by omega) checked truthy
  unfold «binary_diagonal_zero?/2»
  simp [range_new, Elixir.Enum.«all?/2»]
  refine predicate_range_of n 0 (n - 1) (by omega) (fun j low high => ?_)
  obtain ⟨w, called, accepted⟩ := cells j low high
  simp only [Erlang.program.«Elixir.ExVrp.Matrix:-zero_diagonal?/1-fun-0-/1».pure] at called
  simp only [Erlang.program.«Elixir.ExVrp.ModelNativeLawsTest:-binary_diagonal_zero?/2-fun-0-/1».pure,
    diagonal_cell_same]
  exact diagonal_cell_true called accepted

theorem binary_diagonals_of {depth D n : Nat} (small : n < 2 ^ 26) :
    (matrices : Term) → AllElems (Square (depth + 1) n) matrices →
      AllElems (fun matrix => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)).pure
        (.function true "Elixir.ExVrp.Matrix" "zero_diagonal?" 1 #[]) #[matrix] = .ok verdict ∧
          Truthy verdict) matrices →
      «binary_diagonals_zero?/2» (Dispatcher.ofTable Erlang.program.fun_table (D + 1)) matrices (.integer n) =
        .ok Term.true
  | .nil, _, _ => by simp [«binary_diagonals_zero?/2»]
  | .cons matrix rest, ⟨square, squares⟩, ⟨⟨verdict, checked, truthy⟩, others⟩ => by
    have rest_zero := binary_diagonals_of (D := D) small rest squares others
    cases matrix with
    | bitstring bytes last valid =>
      by_cases aligned : last = 0
      · subst aligned
        have zero := binary_diagonal_of (D := D) small square checked truthy
        simp only [«binary_diagonals_zero?/2»]
        simp [zero, rest_zero]
      · simp [«binary_diagonals_zero?/2», aligned, rest_zero]
    | _ => simp [«binary_diagonals_zero?/2», rest_zero]
  | .integer _, held, _ | .float _, held, _ | .atom _, held, _ | .reference _, held, _
  | .function .., held, _ | .pid _, held, _ | .tuple _, held, _ | .map _, held, _
  | .bitstring .., held, _ => by simp [AllElems] at held

theorem num_locations_nonneg {model : Term} {size : Int}
    (located : Elixir.ExVrp.Model.«num_locations/1» model = .ok (.integer size)) : 0 ≤ size := by
  unfold Elixir.ExVrp.Model.«num_locations/1» at located
  simp only [] at located
  split at located
  · obtain ⟨_, depots_counted, located⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located
    obtain ⟨_, clients_counted, located⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located
    obtain ⟨depots, rfl, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp depots_counted
    obtain ⟨clients, rfl, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp clients_counted
    simp at located
    omega
  · simp at located

theorem binary_diagonals_step {depth D : Nat} {errors model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (depth + 2))
      model = .ok .nil)
    (dimensioned : Elixir.ExVrp.Model.«validate_matrix_dimensions/2»
      (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)) errors model = .ok .nil)
    (checked : Elixir.ExVrp.Model.«validate_matrix_diagonals/2»
      (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)) .nil model = .ok .nil)
    (small : (do
      let located ← Elixir.ExVrp.Model.«num_locations/1» model
      Erlang.erlang.«</2» located (.integer 67108864)) = .ok Term.true) :
    «binary_diagonals_zero?/1» (Dispatcher.ofTable Erlang.program.fun_table (D + 1)) model = .ok Term.true := by
  obtain ⟨located_term, located_ok, small⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 small
  obtain ⟨entries, clients, depots, distances, durations, rfl, struct, clients_found, depots_found,
    distances_found, durations_found, distances_listed, durations_listed⟩ := matrices_found structured listed
  unfold «binary_diagonals_zero?/1»
  simp only [getMapKeys_three struct distances_found durations_found]
  rcases dimensions_checked struct clients_found depots_found distances_found durations_found
    distances_listed durations_listed dimensioned with ⟨rfl, rfl⟩ | ⟨size, located, distances_square, durations_square⟩
  · simp [located_ok, «binary_diagonals_zero?/2»]
  · rw [located] at located_ok
    cases located_ok
    have natural := num_locations_nonneg located
    obtain ⟨n, rfl⟩ : ∃ n : Nat, size = n := ⟨size.toNat, by omega⟩
    have bounded : n < 2 ^ 26 := by
      simp at small
      omega
    unfold Elixir.ExVrp.Model.«validate_matrix_diagonals/2» at checked
    simp only [getMapKeys_two distances_found durations_found] at checked
    split at checked
    · rename_i empty
      simp at empty
      obtain ⟨rfl, rfl⟩ := empty
      simp [located, «binary_diagonals_zero?/2»]
    · obtain ⟨_, sized, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      rw [located] at sized
      cases sized
      obtain ⟨_, distances_checked, durations_checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      obtain rfl := check_diagonal_keeps _ _ _ _ _ _ durations_checked rfl
      have distances_zero := binary_diagonals_of (D := D) bounded distances distances_square
        (allElems_imp distances_square (diagonal_checked distances_listed distances_checked))
      have durations_zero := binary_diagonals_of (D := D) bounded durations durations_square
        (allElems_imp durations_square (diagonal_checked durations_listed durations_checked))
      simp [located, distances_zero, durations_zero]

end Elixir.ExVrp.ModelNativeLawsTest
