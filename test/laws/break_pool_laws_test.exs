defmodule ExVrp.BreakPoolLawsTest do
  @moduledoc """
  A Lean proof that `ExVrp.Breaks.append_pool/1` keeps the model's clients first, in order, and
  appends exactly `Σ num_available × Breaks.per_vehicle/1` break clients and then exactly
  `Σ num_available × Rests.per_vehicle/1` rest clients, every one of them an optional
  `is_break` client and the rests `is_rest` too, whatever the list of clients and vehicle types.

  The law asks that every count be a natural, which `per_vehicle/1` does not promise for every
  vehicle type: a negative `:shift_duration` with a limit between breaks makes it negative.
  `ExVrp.Model.validate/1` rejects such a horizon (`ExVrp.VehicleTypeRulesLawsTest`), so on a
  validated model the counts are naturals, but the law states the assumption rather than
  deriving it from `validate/1`. It covers a model without distance or duration matrices,
  profiles or penalties; their padding (`ExVrp.Matrix.pad/2`) is not part of the proof.

  `List.duplicate/3` recurses on `n - 1` from any integer, so Lean cannot show it terminates and
  it is a `partial_fixpoint`; the proof unfolds it for each natural. The cutoffs are `Enum`'s paths
  for other enumerables and ranges and the error formatting none of these inputs reach. The
  lemmas are in `break_pool_laws/` and `shared/list_duplicate/`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.Breaks
  alias ExVrp.Client
  alias ExVrp.Model
  alias ExVrp.Rests

  @moduletag timeout: to_timeout(minute: 5)

  laws "break pool" do
    cutoff_impls Enumerable, except: [List]
    cutoff &String.Chars.to_string/1
    cutoff &Kernel.inspect/1
    cutoff &Enum.EmptyError.exception/1
    cutoff &ArgumentError.exception/1
    cutoff Range
    termination_suffix &List.duplicate/3, ~LEAN"partial_fixpoint"

    postlude ["break_pool_laws", "shared/list_duplicate"]

    law the_pool_appends_each_vehicles_breaks_then_its_rests(clients, vehicle_types),
      # credo:disable-for-next-line Credo.Check.Warning.ExpensiveEmptyEnumCheck
      requires: length(clients) >= 0 and counted?(vehicle_types),
      ensures:
        appended?(
          clients,
          Breaks.append_pool(pool_model(clients, vehicle_types)).clients,
          Enum.sum_by(vehicle_types, &(&1.num_available * Breaks.per_vehicle(&1))),
          Enum.sum_by(vehicle_types, &(&1.num_available * Rests.per_vehicle(&1)))
        ),
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      refine ⟨bound + 1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      have valid := requires d (by omega)
      simp only [Lynx.apply, «the_pool_appends_each_vehicles_breaks_then_its_rests:requires/2»] at valid
      cases hl : Erlang.erlang.«length/1» clients <;> simp [hl] at valid
      obtain ⟨cs, rfl, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp hl
      simp at valid
      obtain ⟨xs, rfl, each⟩ := counted_list _ _ valid
      obtain ⟨nb, hnb, code_breaks, law_breaks⟩ := sum_by_list_agree
        (Lynx.Dispatcher.ofTable Erlang.program.fun_table (d + 1))
        (.function false "Elixir.ExVrp.Breaks" "-append_pool/1-fun-0-" 1 #[])
        (.function false "Elixir.ExVrp.BreakPoolLawsTest"
          "-the_pool_appends_each_vehicles_breaks_then_its_rests:ensures/2-fun-1-" 1 #[]) xs 0 (by
          intro x mem
          obtain ⟨a, b, r, hk, ha, hb, hb', hr, hr', -⟩ := each x mem
          exact ⟨a * b, Int.mul_nonneg ha hb',
            by simp [Elixir.ExVrp.Breaks.«-append_pool/1-fun-0-/1», hk, hb],
            by simp [«-the_pool_appends_each_vehicles_breaks_then_its_rests:ensures/2-fun-1-/1», hk, hb]⟩)
      obtain ⟨nr, hnr, code_rests, law_rests⟩ := sum_by_list_agree
        (Lynx.Dispatcher.ofTable Erlang.program.fun_table (d + 1))
        (.function false "Elixir.ExVrp.Breaks" "-append_pool/1-fun-1-" 1 #[])
        (.function false "Elixir.ExVrp.BreakPoolLawsTest"
          "-the_pool_appends_each_vehicles_breaks_then_its_rests:ensures/2-fun-0-" 1 #[]) xs 0 (by
          intro x mem
          obtain ⟨a, b, r, hk, ha, hb, hb', hr, hr', -⟩ := each x mem
          exact ⟨a * r, Int.mul_nonneg ha hr',
            by simp [Elixir.ExVrp.Breaks.«-append_pool/1-fun-1-/1», hk, hr],
            by simp [«-the_pool_appends_each_vehicles_breaks_then_its_rests:ensures/2-fun-0-/1», hk, hr]⟩)
      simp only [Int.zero_add] at code_breaks law_breaks code_rests law_rests
      simp only [Lynx.apply, «the_pool_appends_each_vehicles_breaks_then_its_rests:ensures/2», «pool_model/2»]
      simp [Elixir.ExVrp.Breaks.«append_pool/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        sum_by_list_eq, code_breaks, law_breaks, code_rests, law_rests]
      by_cases zero : nb = 0 ∧ nr = 0
      · obtain ⟨rfl, rfl⟩ := zero
        have whole := appended_prepend [] (.integer 0) (.integer 0) cs
        simp only [List.append_nil, Lynx.Term.list_nil] at whole
        simp [Elixir.ExVrp.Breaks.«append_pauses/3», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, whole]
        rw [«pauses?/3».eq_def]
        simp
        rw [«rests?/2».eq_def]
        rfl
      · cases xs with
        | nil =>
          simp [Elixir.Enum.«sum_by_list/3»] at code_breaks code_rests
          omega
        | cons x rest =>
          obtain ⟨a, b, r, hk, ha, hb, hb', hr, hr', capacity, n, hc, hn⟩ := each x (by simp)
          obtain ⟨ys, rfl, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp hn
          obtain ⟨nbN, rfl⟩ := Int.eq_ofNat_of_zero_le hnb
          obtain ⟨nrN, rfl⟩ := Int.eq_ofNat_of_zero_le hnr
          unfold Elixir.ExVrp.Breaks.«append_pauses/3»
          split
          · rename_i h1 h2
            simp at h1 h2
            omega
          · obtain ⟨entries, rfl⟩ : ∃ entries, x = .map entries := by
              cases x <;> simp [Lynx.Term.getMapKeys] at hc
              exact ⟨_, rfl⟩
            have hhd : Erlang.erlang.«hd/1» (Lynx.Term.list (.map entries :: rest)) = .ok (.map entries) := rfl
            simp [hhd, Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
            simp only [lookup_unfolded hc]
            simp [hn, list_duplicate, Elixir.Enum.«map/2», Elixir.Enum.«-map/2-lists^map/1-/2»,
              Erlang.erlang.«is_function/2», Lynx.Except.guard, Lynx.Except.tryWith, Erlang.maps.«update/3»,
              Lynx.Term.mapPut, Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
            rw [appended_prepend]
            apply pauses_all
            · simp [«pause?/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, Lynx.Except.guard,
                Lynx.Except.tryWith]
            · simp [«pause?/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, Lynx.Except.guard,
                Lynx.Except.tryWith]
      """
  end

  def pool_model(clients, vehicle_types), do: %Model{clients: clients, vehicle_types: vehicle_types}

  def counted?([vehicle_type | rest]) do
    case {vehicle_type.num_available, Breaks.per_vehicle(vehicle_type), Rests.per_vehicle(vehicle_type),
          length(vehicle_type.capacity)} do
      {available, breaks, rests, _dimensions}
      when is_integer(available) and available >= 0 and is_integer(breaks) and breaks >= 0 and is_integer(rests) and
             rests >= 0 ->
        counted?(rest)

      _uncounted ->
        false
    end
  end

  def counted?([]), do: true
  def counted?(_other), do: false

  def appended?([client | clients], [client | pooled], num_breaks, num_rests),
    do: appended?(clients, pooled, num_breaks, num_rests)

  def appended?([], pool, num_breaks, num_rests), do: pauses?(pool, num_breaks, num_rests)
  def appended?(_clients, _pooled, _num_breaks, _num_rests), do: false

  def pauses?(pool, 0, num_rests), do: rests?(pool, num_rests)

  def pauses?([client | pool], num_breaks, num_rests) when num_breaks > 0,
    do: pause?(client, false) and pauses?(pool, num_breaks - 1, num_rests)

  def pauses?(_pool, _num_breaks, _num_rests), do: false

  def rests?([], 0), do: true
  def rests?([client | pool], num_rests) when num_rests > 0, do: pause?(client, true) and rests?(pool, num_rests - 1)
  def rests?(_pool, _num_rests), do: false

  def pause?(%Client{is_break: true, is_rest: rest?, required: false}, rest?), do: true
  def pause?(_client, _rest?), do: false

  property "the law holds on generated vehicle types" do
    check all(
            clients <- list_of(constant(%Client{}), max_length: 3),
            vehicle_types <- list_of(vehicle_type(), max_length: 3)
          ) do
      assert the_pool_appends_each_vehicles_breaks_then_its_rests(clients, vehicle_types)
    end
  end

  defp vehicle_type do
    gen all(
          available <- integer(0..3),
          shift <- one_of([constant(:infinity), integer(0..2_000)]),
          max_drive <- one_of([constant(:infinity), integer(1..2_000)]),
          drive <- one_of([constant(:infinity), integer(1..500)]),
          work <- one_of([constant(:infinity), integer(1..500)]),
          rule <- one_of([constant(nil), duty_rule()])
        ) do
      ExVrp.VehicleType.new(
        num_available: available,
        capacity: [10, 5],
        shift_duration: shift,
        max_drive: max_drive,
        max_drive_between_breaks: drive,
        max_work_between_breaks: work,
        break_duration: if(drive == :infinity and work == :infinity, do: 0, else: 30),
        duty_rule: rule
      )
    end
  end

  defp duty_rule do
    gen all(
          max_duty <- one_of([constant(:infinity), integer(1..1_000)]),
          max_drive <- one_of([constant(:infinity), integer(1..1_000)]),
          rest <- integer(1..700)
        ) do
      ExVrp.DutyRule.new(max_duty: max_duty, max_drive: max_drive, rest_duration: rest)
    end
  end
end
