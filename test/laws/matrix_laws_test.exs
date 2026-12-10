defmodule ExVrp.MatrixLawsTest do
  @moduledoc """
  A Lean proof that `ExVrp.Matrix.pad/2` keeps a matrix square: a `size` by `size` matrix of
  list rows, padded with `count` zero rows and columns, is `size + count` square. This is what
  keeps the matrices `ExVrp.Breaks.append_pool/1` pads square at the model's new number of
  locations.

  The law covers the nested-list form. The binary form takes its side from `:math.sqrt/1` of
  the byte size, so the same law over binaries needs float reasoning; the property below
  checks it from one location up, as `pad/2` of an empty binary never returns: its row
  generator reads zero-byte rows forever. The lemmas are in `matrix_laws/`.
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

    postlude("matrix_laws")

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
      obtain ⟨n, rfl, counted, rows⟩ := rows_of_square bound listed square
      obtain ⟨k, rfl⟩ : ∃ k : Nat, c = k := ⟨c.toNat, by omega⟩
      refine ⟨0, fun depth _ => ?_⟩
      obtain ⟨padded, padded_ok, padded_counted, padded_rows⟩ := pad_ok depth k counted rows
      have padded_square := square_of depth padded_counted padded_rows
      simp only [Int.natCast_add] at padded_square
      simp [«padding_keeps_a_matrix_square:ensures/3», padded_ok, padded_square]
      """
    )
  end

  property "padding keeps generated matrices square, in both forms" do
    check all(size <- integer(0..6), count <- integer(0..4), cells <- list_of(integer(), length: size * size)) do
      matrix = Enum.chunk_every(cells, max(size, 1))
      assert padding_keeps_a_matrix_square(matrix, size, count)

      if size > 0 do
        assert Matrix.square?(Matrix.pad(Matrix.from_lists(matrix), count), size + count)
      end
    end
  end

  defp list_rows?([]), do: true
  defp list_rows?([row | rows]), do: is_list(row) and list_rows?(rows)
  defp list_rows?(_other), do: false
end
