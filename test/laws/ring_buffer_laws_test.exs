defmodule ExVrp.RingBufferLawsTest do
  @moduledoc """
  Lean proofs that an `ExVrp.RingBuffer` stays well formed: a buffer list as long as its
  capacity, a head inside it and a size between zero and the capacity.

    * `new/1` of any positive capacity is well formed and empty;
    * `append/2` to a well-formed buffer keeps it well formed and makes its size one larger, up
      to the capacity.

  That the buffer holds exactly the last `size` values appended is not proven: it needs an
  invariant tying the order of the list to `head`, which these laws leave out.

  `new/1` fills the buffer with `List.duplicate/2`, whose helper `List.duplicate/3` recurses on
  `n - 1` from any integer, so Lean cannot show it terminates. It is a `partial_fixpoint`, and
  the proof unfolds it once per element. The cutoffs are `Enum`'s paths for other enumerables
  and ranges and error formatting, which these inputs never reach. The lemmas are in
  `ring_buffer_laws/`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.RingBuffer

  @moduletag timeout: to_timeout(minute: 5)

  laws "ring buffer" do
    cutoff_impls Enumerable, except: [List]
    cutoff &String.Chars.to_string/1
    cutoff &Kernel.inspect/1
    cutoff &ArgumentError.exception/1
    cutoff Range
    termination_suffix &List.duplicate/3, ~LEAN"partial_fixpoint"

    postlude "ring_buffer_laws"

    law a_new_buffer_is_empty(maxlen),
      requires: is_integer(maxlen) and maxlen > 0,
      ensures: valid?(RingBuffer.new(maxlen)) and RingBuffer.length(RingBuffer.new(maxlen)) == 0,
      proof: ~LEAN"""
      cases maxlen <;> simp [«a_new_buffer_is_empty:requires/1», Erlang.erlang.«is_integer/1»] at requires
      rename_i m
      obtain ⟨n, rfl⟩ := Int.eq_ofNat_of_zero_le (Int.le_of_lt requires)
      have hl := Erlang.erlang.«length/1_list» (List.replicate n (.atom "nil"))
      simp only [List.length_replicate] at hl
      have hn : 0 < n := by omega
      simp [«a_new_buffer_is_empty:ensures/1», Elixir.ExVrp.RingBuffer.«new/1», Elixir.ExVrp.RingBuffer.«length/1»,
        «valid?/1», duplicate2, hl, hn, Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        Lynx.Except.guard, Lynx.Except.tryWith]
      """

    law an_append_keeps_the_buffer_within_its_capacity(maxlen, buffer, head, size, value),
      requires: valid?(%RingBuffer{maxlen: maxlen, buffer: buffer, head: head, size: size}),
      ensures:
        valid?(RingBuffer.append(%RingBuffer{maxlen: maxlen, buffer: buffer, head: head, size: size}, value)) and
          RingBuffer.length(
            RingBuffer.append(%RingBuffer{maxlen: maxlen, buffer: buffer, head: head, size: size}, value)
          ) ==
            min(size + 1, maxlen),
      proof: ~LEAN"""
      simp [«an_append_keeps_the_buffer_within_its_capacity:requires/5», «valid?/1», Lynx.Term.getMapKeys,
        Lynx.Term.compareExact_atoms] at requires
      cases maxlen <;> simp [Erlang.erlang.«is_integer/1»] at requires
      rename_i m
      cases hl : Erlang.erlang.«length/1» buffer <;> simp [hl] at requires
      rename_i len
      obtain ⟨xs, rfl, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp hl
      cases head <;> simp [Erlang.erlang.«is_integer/1»] at requires
      rename_i h
      cases size <;> simp [Erlang.erlang.«is_integer/1»] at requires
      rename_i s
      obtain ⟨⟨⟨⟨⟨hm, hlen⟩, h0⟩, hh⟩, s0⟩, sm⟩ := requires
      obtain ⟨hn, rfl⟩ := Int.eq_ofNat_of_zero_le h0
      have replaced := do_replace_at value xs hn (by omega)
      have hl' := Erlang.erlang.«length/1_list» (xs.set hn value)
      simp only [List.length_set] at hl'
      have nonzero : m ≠ 0 := by omega
      have notNeg : ¬ ((hn : Int) < 0) := by omega
      have isList : Erlang.erlang.«is_list/1» (Lynx.Term.list xs) = .ok (.atom "true") := by cases xs <;> rfl
      have t0 : 0 ≤ ((hn : Int) + 1).tmod m := Int.tmod_nonneg _ (by omega)
      have t1 : ((hn : Int) + 1).tmod m < m := Int.tmod_lt_of_pos _ (by omega)
      by_cases le : s + 1 ≤ m <;>
      simp [«an_append_keeps_the_buffer_within_its_capacity:ensures/5», «valid?/1»,
        Elixir.ExVrp.RingBuffer.«append/2», Elixir.ExVrp.RingBuffer.«length/1», Elixir.List.«replace_at/3»,
        replaced, hl', nonzero, notNeg, isList, t0, t1, hm, hlen, le, Int.isLE_compare, Lynx.Term.getMapKeys,
        Lynx.Term.compareExact_atoms, Lynx.Except.guard, Lynx.Except.tryWith, Erlang.maps.«update/3», Lynx.Term.mapPut,
        Erlang.erlang.«min/2», Erlang.erlang.«max/2»] <;> omega
      """
  end

  def valid?(%RingBuffer{maxlen: maxlen, buffer: buffer, head: head, size: size}) do
    is_integer(maxlen) and maxlen > 0 and length(buffer) == maxlen and is_integer(head) and head >= 0 and
      head < maxlen and is_integer(size) and size >= 0 and size <= maxlen
  end

  property "the laws hold on generated buffers" do
    check all(
            maxlen <- integer(1..8),
            appends <- list_of(term(), max_length: 20)
          ) do
      assert a_new_buffer_is_empty(maxlen)

      Enum.reduce(appends, RingBuffer.new(maxlen), fn value, %RingBuffer{} = rb ->
        assert an_append_keeps_the_buffer_within_its_capacity(rb.maxlen, rb.buffer, rb.head, rb.size, value)
        RingBuffer.append(rb, value)
      end)
    end
  end
end
