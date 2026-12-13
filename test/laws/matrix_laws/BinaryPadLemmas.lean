module

public import Elixir.ExVrp.MatrixLawsTest
public import Erlang.program
public import PadLemmas
public import MatrixSide

@[expose] public section

namespace Elixir.ExVrp.MatrixLawsTest

open Lynx

/-- A binary of `n` bytes. -/
def BytesOf (n : Nat) (t : Term) : Prop :=
  ∃ bytes : ByteArray, t = .bitstring bytes 0 (Term.Bitstring.valid_aligned bytes) ∧ bytes.size = n

theorem bitstring_aligned {bytes : ByteArray} {last : Fin 8} {valid : Term.Bitstring.Valid bytes last}
    (zero : last = 0) :
    Term.bitstring bytes last valid = .bitstring bytes 0 (Term.Bitstring.valid_aligned bytes) := by
  subst zero
  rfl

theorem ofBits_bytes (bits : List Bool) (aligned : bits.length % 8 = 0) :
    BytesOf (bits.length / 8) (Term.Bitstring.ofBits bits) :=
  ⟨Term.Bitstring.pack bits, bitstring_aligned (Fin.ext aligned), by simp; omega⟩

/-- `zeros/1` of `k` cells is `8 * k` bytes. -/
theorem zeros_ok (k : Nat) : ∃ z, Elixir.ExVrp.Matrix.«zeros/1» (.integer k) = .ok z ∧ BytesOf (8 * k) z := by
  refine ⟨Term.Bitstring.ofBits (Term.Bitstring.integerBits 0 (k * 8 * 8) false), ?_, ?_⟩
  · simp only [Elixir.ExVrp.Matrix.«zeros/1»]
    simp [Term.Bitstring.integerSegment, show ((k : Int) * 8 * 8).toNat = k * 8 * 8 by omega]
    omega
  · have bytes := ofBits_bytes (Term.Bitstring.integerBits 0 (k * 8 * 8) false) (by simp <;> omega)
    simp only [Term.Bitstring.integerBits_length] at bytes
    rwa [show k * 8 * 8 / 8 = 8 * k by omega] at bytes

theorem bytes_empty (data : List UInt8) : (ByteArray.mk data.toArray = ByteArray.empty) ↔ data = [] := by
  constructor
  · intro same
    have := congrArg ByteArray.size same
    simpa [ByteArray.size] using this
  · rintro rfl
    rfl

theorem size_mk (data : List UInt8) : (ByteArray.mk data.toArray).size = data.length := by
  simp [ByteArray.size]

/-- The `binary_rows/1` comprehension cuts `n` rows of `w` bytes into `n` binaries of `w` bytes. -/
theorem rows_lc_ok {w : Nat} (positive : 0 < w) :
    ∀ (n : Nat) (data : List UInt8), data.length = n * w →
      ∃ rows : List Term,
        Elixir.ExVrp.Matrix.«-binary_rows/1-lc$^0/1-/2»
            (.bitstring ⟨data.toArray⟩ 0 (Term.Bitstring.valid_aligned _)) (.integer w) = .ok (Term.list rows) ∧
          rows.length = n ∧ ∀ row ∈ rows, BytesOf w row
  | 0, data, sized => by
    obtain rfl : data = [] := List.eq_nil_of_length_eq_zero (by simpa using sized)
    refine ⟨[], ?_, rfl, by simp⟩
    rw [Elixir.ExVrp.Matrix.«-binary_rows/1-lc$^0/1-/2».eq_1]
    simp [Term.Bitstring.zeroWidth, Term.Bitstring.matchBinary, Term.Bitstring.matchTail, Term.Bitstring.bitSize,
      show w ≠ 0 by omega, bytes_empty]
    simp [show w * 8 ≠ 0 by omega]
  | n + 1, data, sized => by
    have dropped : (data.drop w).length = n * w := by simp [sized, Nat.add_mul]
    obtain ⟨rows, returned, counted, each⟩ := rows_lc_ok positive n (data.drop w) dropped
    have nonempty : data ≠ [] := by
      rintro rfl
      simp [Nat.add_mul] at sized
      omega
    have fits : w ≤ data.length := by rw [sized, Nat.add_mul]; omega
    refine ⟨.bitstring ⟨(data.take w).toArray⟩ 0 (Term.Bitstring.valid_aligned _) :: rows, ?_, by simp [counted], ?_⟩
    · rw [Elixir.ExVrp.Matrix.«-binary_rows/1-lc$^0/1-/2».eq_1]
      simp [Term.Bitstring.zeroWidth, Term.Bitstring.matchBinary, Term.Bitstring.matchTail, Term.Bitstring.bitSize,
        show w ≠ 0 by omega, nonempty, size_mk, show w * 8 ≤ data.length * 8 by omega, Nat.mod_one, returned]
    · intro row mem
      simp only [List.mem_cons] at mem
      rcases mem with rfl | mem
      · exact ⟨_, rfl, by simp [ByteArray.size]; omega⟩
      · exact each row mem

theorem binary_rows_ok {data : List UInt8} {s : Nat} (small : s < 2 ^ 26) (sized : data.length = s * s * 8) :
    ∃ rows : List Term,
      Elixir.ExVrp.Matrix.«binary_rows/1» (.bitstring ⟨data.toArray⟩ 0 (Term.Bitstring.valid_aligned _)) =
        .ok (Term.list rows) ∧ rows.length = s ∧ ∀ row ∈ rows, BytesOf (s * 8) row := by
  rcases Nat.eq_zero_or_pos s with rfl | positive
  · refine ⟨[], ?_, rfl, by simp⟩
    simp [Elixir.ExVrp.Matrix.«binary_rows/1», Erlang.erlang.«byte_size/1», size_mk, sized]
  · have side := side_of (matrix := .bitstring ⟨data.toArray⟩ 0 (Term.Bitstring.valid_aligned _)) small
      (by simp [Erlang.erlang.«byte_size/1», size_mk, sized])
    obtain ⟨rows, returned, counted, each⟩ := rows_lc_ok (w := s * 8) (by omega) s data
      (by rw [sized, Nat.mul_assoc])
    refine ⟨rows, ?_, counted, each⟩
    have large : ¬ (data.length : Int) < 8 := by
      have : 1 ≤ s * s := Nat.mul_le_mul positive positive
      omega
    simp [Elixir.ExVrp.Matrix.«binary_rows/1», Erlang.erlang.«byte_size/1», size_mk, large, side]
    simpa using returned

/-- Iodata of `n` bytes, other than a single byte. -/
def IoBytes (n : Nat) (t : Term) : Prop :=
  (∀ byte, t ≠ .integer byte) ∧ ∃ bytes : ByteArray, Conversions.iodataBytes t = some bytes ∧ bytes.size = n

theorem io_binary {n : Nat} {t : Term} (binary : BytesOf n t) : IoBytes n t := by
  obtain ⟨bytes, rfl, rfl⟩ := binary
  exact ⟨by simp, bytes, by simp [Conversions.iodataBytes], rfl⟩

theorem io_cons {a b : Nat} {head tail : Term} (first : IoBytes a head) (rest : IoBytes b tail) :
    IoBytes (a + b) (.cons head tail) := by
  obtain ⟨notByte, first, first_ok, rfl⟩ := first
  obtain ⟨-, rest, rest_ok, rfl⟩ := rest
  refine ⟨by simp, first ++ rest, ?_, by simp⟩
  have unfolded : Conversions.iodataBytes (.cons head tail) =
      (Conversions.iodataBytes head).bind fun first =>
        (Conversions.iodataBytes tail).bind fun rest => some (first ++ rest) := by
    cases head <;> first | exact absurd rfl (notByte _) | rfl
  simp [unfolded, first_ok, rest_ok]

theorem io_list {m : Nat} : (xs : List Term) → (∀ x ∈ xs, IoBytes m x) → IoBytes (xs.length * m) (Term.list xs)
  | [], _ => ⟨by simp, ⟨#[]⟩, rfl, by show 0 = 0 * m; simp⟩
  | x :: xs, each => by
    have joined := io_cons (each x (by simp)) (io_list xs (fun y mem => each y (by simp [mem])))
    simpa [Nat.add_mul, Nat.add_comm] using joined

/-- `pad/2` of a binary of `s * s` cells, `s < 2 ^ 26`, is a binary of `(s + k) * (s + k)` cells. -/
theorem pad_binary_ok (depth : Nat) {data : List UInt8} {s : Nat} (k : Nat) (small : s < 2 ^ 26)
    (sized : data.length = s * s * 8) :
    ∃ padded, Elixir.ExVrp.Matrix.«pad/2» (Dispatcher.ofTable Erlang.program.fun_table depth)
        (.bitstring ⟨data.toArray⟩ 0 (Term.Bitstring.valid_aligned _)) (.integer k) = .ok padded ∧
      BytesOf ((s + k) * (s + k) * 8) padded := by
  have side := side_of (matrix := .bitstring ⟨data.toArray⟩ 0 (Term.Bitstring.valid_aligned _)) small
    (by simp [Erlang.erlang.«byte_size/1», size_mk, sized])
  obtain ⟨zero_row, zero_row_ok, zero_row_bytes⟩ := zeros_ok (s + k)
  simp only [Int.natCast_add] at zero_row_ok
  obtain ⟨padding, padding_ok, padding_bytes⟩ := zeros_ok k
  obtain ⟨rows, rows_ok, counted, each⟩ := binary_rows_ok small sized
  obtain ⟨mapped, mapped_ok, mapped_counted, mapped_rows⟩ :=
    map_list_ok (dispatcher := Dispatcher.ofTable Erlang.program.fun_table depth)
      (function := .function false "Elixir.ExVrp.Matrix" "-pad/2-fun-0-" 1 #[padding])
      (p := BytesOf (s * 8)) (q := IoBytes (s * 8 + 8 * k)) (by simp [Erlang.erlang.«is_function/2»])
      (fun row row_bytes => ⟨Term.list [row, padding],
        by simp [Elixir.ExVrp.Matrix.«-pad/2-fun-0-/2»],
        by simpa using io_cons (io_binary row_bytes) (io_cons (io_binary padding_bytes) (io_list (m := 0) [] (by simp)))⟩)
      rows each
  have joined := io_cons (io_list mapped mapped_rows)
    (io_cons (io_list (List.replicate k zero_row) (by simpa using fun _ => io_binary zero_row_bytes))
      (io_list (m := 0) [] (by simp)))
  obtain ⟨-, bytes, bytes_ok, bytes_size⟩ := joined
  refine ⟨.bitstring bytes 0 (Term.Bitstring.valid_aligned _), ?_, bytes, rfl, ?_⟩
  · simp only [Elixir.ExVrp.Matrix.«pad/2»]
    simp [side, zero_row_ok, padding_ok, rows_ok, Elixir.Enum.«map/2», mapped_ok, list_duplicate,
      Erlang.erlang.«iolist_to_binary/1»]
    rw [show Term.list [Term.list mapped, Term.list (List.replicate k zero_row)] =
      (Term.list mapped).cons ((Term.list (List.replicate k zero_row)).cons (Term.list [])) from rfl, bytes_ok]
  · rw [bytes_size]
    simp [mapped_counted, counted]
    grind

theorem binary_of {matrix : Term} (binary : Erlang.erlang.«is_binary/1» matrix = .ok Term.true) :
    ∃ data : List UInt8, matrix = .bitstring ⟨data.toArray⟩ 0 (Term.Bitstring.valid_aligned _) := by
  unfold Erlang.erlang.«is_binary/1» at binary
  split at binary
  · rename_i bytes _
    exact ⟨bytes.data.toList, by simp⟩
  · simp at binary

theorem square_binary {dispatcher : Dispatcher} (bytes : ByteArray) (s : Int) :
    Elixir.ExVrp.Matrix.«square?/2» dispatcher (.bitstring bytes 0 (Term.Bitstring.valid_aligned _)) (.integer s) =
      .ok Term.true ↔ (bytes.size : Int) = s * s * 8 := by
  simp [Elixir.ExVrp.Matrix.«square?/2», Erlang.erlang.«byte_size/1»]

end Elixir.ExVrp.MatrixLawsTest
