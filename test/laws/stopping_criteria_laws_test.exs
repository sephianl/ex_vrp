defmodule ExVrp.StoppingCriteriaLawsTest do
  @moduledoc """
  Lean proofs of one call of `ExVrp.StoppingCriteria.should_stop?/2` per criterion, for every
  state:

    * `:max_iterations` counts the call and stops once the count reaches `:max`, so from a fresh
      criterion the N-th call is the first to stop;
    * `:no_improvement` resets its count on an improvement and counts the call otherwise, and
      stops once that count reaches `:max`;
    * `:first_feasible` stops exactly when the best cost is an integer. A float cost counts as
      infeasible, which is what the solver passes it as long as costs stay integers.

  `:multiple_criteria` is not proven: its members are evaluated through a closure that calls
  `should_stop?/2` again, and unfolding the whole multi-clause function inside it makes `simp`
  run out of time; it needs per-clause equation lemmas first. `:max_runtime` reads
  `System.monotonic_time/1`, which reaches `IO.warn_once/3` and a `System`→`IO`→`Enum`→`IO`
  module cycle, so it is cut off; no law reaches it. `to_stop_fn/1` runs an `Agent` and is out of
  scope.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.StoppingCriteria

  @moduletag timeout: to_timeout(minute: 5)

  laws "stopping criteria" do
    cutoff_impls Enumerable, except: [List]
    cutoff &String.Chars.to_string/1
    cutoff &Kernel.inspect/1
    cutoff &ArgumentError.exception/1
    cutoff Range
    cutoff &System.monotonic_time/1

    law max_iterations_counts_one_call(max, current),
      requires: is_integer(max) and max >= 0 and is_integer(current) and current >= 0,
      ensures:
        StoppingCriteria.should_stop?(
          %StoppingCriteria{type: :max_iterations, state: %{max: max, current: current}},
          %{improved: false, best_cost: 0}
        ) ==
          {current + 1 >= max, %StoppingCriteria{type: :max_iterations, state: %{max: max, current: current + 1}}},
      proof: ~LEAN"""
      simp [«max_iterations_counts_one_call:requires/2», Erlang.erlang.«is_integer/1»] at requires
      cases max <;> cases current <;> simp at requires
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      simp only [Lynx.apply, «max_iterations_counts_one_call:ensures/2»]
      unfold Elixir.ExVrp.StoppingCriteria.«should_stop?/2»
      simp [Lynx.Dispatcher.ofTable, Lynx.Dispatcher.step, Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        Erlang.maps.«update/3», Lynx.Term.mapLookup, Lynx.Term.mapPut]
      """

    law no_improvement_counts_since_the_last_improvement(max, current, improved),
      requires: is_integer(max) and max >= 0 and is_integer(current) and current >= 0 and is_boolean(improved),
      ensures:
        StoppingCriteria.should_stop?(
          %StoppingCriteria{type: :no_improvement, state: %{max: max, current: current}},
          %{improved: improved, best_cost: 0}
        ) ==
          {if(improved, do: 0, else: current + 1) >= max,
           %StoppingCriteria{
             type: :no_improvement,
             state: %{max: max, current: if(improved, do: 0, else: current + 1)}
           }},
      proof: ~LEAN"""
      simp [«no_improvement_counts_since_the_last_improvement:requires/3», Erlang.erlang.«is_integer/1»,
        Erlang.erlang.«is_boolean/1»] at requires
      cases max <;> cases current <;> simp at requires
      obtain ⟨⟨hm, hc⟩, boolean⟩ := requires
      have : improved = .atom "true" ∨ improved = .atom "false" := by
        revert boolean
        split <;> simp_all
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      simp only [Lynx.apply, «no_improvement_counts_since_the_last_improvement:ensures/3»]
      unfold Elixir.ExVrp.StoppingCriteria.«should_stop?/2»
      rcases this with rfl | rfl <;>
      simp [Lynx.Dispatcher.ofTable, Lynx.Dispatcher.step, Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        Erlang.maps.«update/3», Lynx.Term.mapLookup, Lynx.Term.mapPut, Elixir.Map.«get/3»]
      """

    law first_feasible_stops_on_a_finite_cost(best_cost),
      ensures:
        StoppingCriteria.should_stop?(StoppingCriteria.first_feasible(), %{improved: false, best_cost: best_cost}) ==
          {is_integer(best_cost), StoppingCriteria.first_feasible()},
      proof: ~LEAN"""
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      simp only [Lynx.apply, «first_feasible_stops_on_a_finite_cost:ensures/1»]
      unfold Elixir.ExVrp.StoppingCriteria.«should_stop?/2»
      cases best_cost <;>
      simp [Lynx.Dispatcher.ofTable, Lynx.Dispatcher.step, Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        Elixir.ExVrp.StoppingCriteria.«first_feasible/0», Elixir.Map.«get/3»]
      """
  end

  property "the laws hold on generated states" do
    check all(
            max <- integer(0..20),
            current <- integer(0..20),
            improved <- boolean(),
            cost <- one_of([integer(), constant(:infinity), float()])
          ) do
      assert max_iterations_counts_one_call(max, current)
      assert no_improvement_counts_since_the_last_improvement(max, current, improved)
      assert first_feasible_stops_on_a_finite_cost(cost)
    end
  end
end
