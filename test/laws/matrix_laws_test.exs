defmodule ExVrp.MatrixLawsTest do
  @moduledoc """
  Lean proofs that `ExVrp.Matrix.pad/2` keeps a matrix square: a `size` by `size` matrix,
  padded with `count` zero rows and columns, is `size + count` square, in both forms. This is
  what keeps the matrices `ExVrp.Breaks.append_pool/1` pads square at the model's new number of
  locations.

  The binary form takes its side from `:math.sqrt/1` of the cell count, which is exact while
  the count converts to a float exactly, so its law holds below a side of `2^26` (a matrix of
  2^55 bytes). The lemmas are in `matrix_laws/`, `shared/enum_all/`, `shared/list_duplicate/`
  and `shared/matrix_side/`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.Matrix

  @moduletag timeout: to_timeout(minute: 5)

  laws "padding" do
    cutoff_impls(Enumerable, except: [List])
    cutoff(&Kernel.inspect/1)
    cutoff(&Kernel.inspect/2)
    cutoff(&String.Chars.to_string/1)
    cutoff(&ArgumentError.exception/1)
    cutoff(&IO.warn/1)
    termination_suffix(&List.duplicate/3, ~LEAN"partial_fixpoint")

    postlude(["matrix_laws", "shared/enum_all", "shared/list_duplicate", "shared/matrix_side"])

    law(padding_keeps_a_matrix_square(matrix, size, count),
      requires:
        list_rows?(matrix) and is_integer(size) and is_integer(count) and count >= 0 and Matrix.square?(matrix, size),
      ensures: Matrix.square?(Matrix.pad(matrix, count), size + count),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires bound (Nat.le_refl _)
      simp only [Lynx.apply_eq, «padding_keeps_a_matrix_square:requires/3», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at h
      obtain ⟨⟨⟨⟨listed, size_integer⟩, count_integer⟩, natural⟩, square⟩ := h
      obtain ⟨s, rfl⟩ : ∃ s, size = .integer s := by
        cases size <;> simp [Erlang.erlang.«is_integer/1»] at size_integer ⊢
      obtain ⟨c, rfl⟩ : ∃ c, count = .integer c := by
        cases count <;> simp [Erlang.erlang.«is_integer/1»] at count_integer ⊢
      simp at natural
      obtain ⟨rows, rfl, rfl, each⟩ := rows_of_square bound listed square
      obtain ⟨k, rfl⟩ : ∃ k : Nat, c = k := ⟨c.toNat, by omega⟩
      refine ⟨0, fun depth _ => ?_⟩
      obtain ⟨padded, padded_ok, padded_counted, padded_rows⟩ := pad_ok depth k each
      have padded_square := square_of depth padded_counted padded_rows
      simp only [Int.natCast_add] at padded_square
      simp [«padding_keeps_a_matrix_square:ensures/3», padded_ok, padded_square]
      """
    )

    law(padding_keeps_a_binary_matrix_square(matrix, size, count),
      requires:
        is_binary(matrix) and is_integer(size) and size >= 0 and size < 67_108_864 and is_integer(count) and
          count >= 0 and Matrix.square?(matrix, size),
      ensures: Matrix.square?(Matrix.pad(matrix, count), size + count),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      have h := requires bound (Nat.le_refl _)
      simp only [Lynx.apply_eq, «padding_keeps_a_binary_matrix_square:requires/3», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at h
      obtain ⟨⟨⟨⟨⟨⟨binary, size_integer⟩, natural⟩, small⟩, count_integer⟩, count_natural⟩, square⟩ := h
      obtain ⟨data, rfl⟩ := binary_of binary
      obtain ⟨s, rfl⟩ : ∃ s, size = .integer s := by
        cases size <;> simp [Erlang.erlang.«is_integer/1»] at size_integer ⊢
      obtain ⟨c, rfl⟩ : ∃ c, count = .integer c := by
        cases count <;> simp [Erlang.erlang.«is_integer/1»] at count_integer ⊢
      simp at natural small count_natural
      obtain ⟨n, rfl⟩ : ∃ n : Nat, s = n := ⟨s.toNat, by omega⟩
      obtain ⟨k, rfl⟩ : ∃ k : Nat, c = k := ⟨c.toNat, by omega⟩
      have sized := (square_binary _ _).1 square
      simp only [size_mk] at sized
      refine ⟨0, fun depth _ => ?_⟩
      obtain ⟨padded, padded_ok, bytes, rfl, padded_size⟩ :=
        pad_binary_ok depth (data := data) (s := n) k (by omega) (by exact_mod_cast sized)
      have padded_square := (square_binary (dispatcher := Lynx.Dispatcher.ofTable Erlang.program.fun_table depth)
        bytes (n + k)).2 (by rw [padded_size]; push_cast; rfl)
      simpa [Lynx.apply_eq, «padding_keeps_a_binary_matrix_square:ensures/3», padded_ok] using padded_square
      """
    )
  end

  property "padding keeps generated matrices square, in both forms" do
    check all(size <- integer(0..6), count <- integer(0..4), cells <- list_of(integer(), length: size * size)) do
      matrix = Enum.chunk_every(cells, max(size, 1))
      assert padding_keeps_a_matrix_square(matrix, size, count)
      assert padding_keeps_a_binary_matrix_square(Matrix.from_lists(matrix), size, count)
    end
  end

  defp list_rows?([]), do: true
  defp list_rows?([row | rows]), do: is_list(row) and list_rows?(rows)
  defp list_rows?(_other), do: false
end
