module

public import Elixir.ExVrp.SameVehicleGroupLawsTest
public import Erlang.program

@[expose] public section

namespace Elixir.ExVrp.SameVehicleGroupLawsTest

open Lynx

/-- `lists:reverse/1` of a proper list is its reverse. -/
theorem reverse_list : (xs : List Term) → Erlang.lists.«reverse/1» (Term.list xs) = .ok (Term.list xs.reverse)
  | [] => by simp [Erlang.lists.«reverse/1»]
  | [_] => by simp [Erlang.lists.«reverse/1»]
  | [_, _] => by simp [Erlang.lists.«reverse/1»]
  | a :: b :: c :: rest => by
    simp only [Erlang.lists.«reverse/1»]
    rw [Erlang.lists.«reverse/2_lists»]
    simp

/-- `Enum.with_index/2`'s list loop pairs each element with an index from the offset on. -/
theorem with_index_ok : (xs : List Term) → (offset : Int) →
    ∃ ys : List Term, Elixir.Enum.«with_index_list/2» (Term.list xs) (.integer offset) = .ok (Term.list ys) ∧
      ∀ y ∈ ys, ∃ x ∈ xs, ∃ i : Int, offset ≤ i ∧ y = .tuple #[x, .integer i]
  | [], _ => ⟨[], by simp [Elixir.Enum.«with_index_list/2»], by simp⟩
  | x :: xs, offset => by
    obtain ⟨ys, returned, each⟩ := with_index_ok xs (offset + 1)
    refine ⟨.tuple #[x, .integer offset] :: ys, by simp [Elixir.Enum.«with_index_list/2», returned], ?_⟩
    intro y mem
    simp only [List.mem_cons] at mem
    rcases mem with rfl | mem
    · exact ⟨x, by simp, offset, Int.le_refl _, rfl⟩
    · obtain ⟨z, member, i, le, rfl⟩ := each y mem
      exact ⟨z, by simp [member], i, by omega, rfl⟩

/-- `Enum.map/2`'s list loop maps each element `p` holds for to one `q` holds for. -/
theorem map_ok {d : Dispatcher} {f : Term} {p q : Term → Prop}
    (unary : Erlang.erlang.«is_function/2» f (.integer 1) = .ok Term.true)
    (step : ∀ x, p x → ∃ y, d.pure f #[x] = .ok y ∧ q y) :
    (xs : List Term) → (∀ x ∈ xs, p x) →
      ∃ ys : List Term, Elixir.Enum.«-map/2-lists^map/1-/2» d (Term.list xs) f = .ok (Term.list ys) ∧ ∀ y ∈ ys, q y
  | [], _ => ⟨[], by simp [Elixir.Enum.«-map/2-lists^map/1-/2», unary], by simp⟩
  | x :: xs, all => by
    obtain ⟨y, called, holds⟩ := step x (all x (by simp))
    obtain ⟨ys, returned, rest⟩ := map_ok unary step xs (fun z mem => all z (by simp [mem]))
    exact ⟨y :: ys, by simp [Elixir.Enum.«-map/2-lists^map/1-/2», called, returned],
      List.forall_mem_cons.2 ⟨holds, rest⟩⟩

/-- `Enum.reduce/3`'s list loop keeps an invariant every step keeps. -/
theorem reduce_ok {d : Dispatcher} {f : Term} {p inv : Term → Prop}
    (binary : Erlang.erlang.«is_function/2» f (.integer 2) = .ok Term.true)
    (step : ∀ x acc, p x → inv acc → ∃ next, d.pure f #[x, acc] = .ok next ∧ inv next) :
    (xs : List Term) → (∀ x ∈ xs, p x) → (acc : Term) → inv acc →
      ∃ result, Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d (Term.list xs) acc f = .ok result ∧ inv result
  | [], _, acc, held => ⟨acc, by simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», binary], held⟩
  | x :: xs, all, acc, held => by
    obtain ⟨next, called, kept⟩ := step x acc (all x (by simp)) held
    obtain ⟨result, returned, done⟩ := reduce_ok binary step xs (fun y mem => all y (by simp [mem])) next kept
    exact ⟨result, by simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», called, returned], done⟩

/-- `Enum.split_with/2`'s list loop puts every element in one of its two lists. -/
theorem split_foldl_ok {n : Nat} {f : Term} {p : Term → Prop}
    (total : ∀ x, p x → ∃ v, (Dispatcher.ofTable Erlang.program.fun_table n).pure f #[x] = .ok v) :
    (xs : List Term) → (∀ x ∈ xs, p x) → (ls rs : List Term) → (∀ y ∈ ls, p y) → (∀ y ∈ rs, p y) →
      ∃ ls' rs' : List Term,
        Elixir.Enum.«-split_with/2-lists^foldl/2-/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
          (Term.list xs) (.tuple #[Term.list ls, Term.list rs])
          (.function false "Elixir.Enum" "-split_with/2-fun-0-" 2 #[f]) =
          .ok (.tuple #[Term.list ls', Term.list rs']) ∧ (∀ y ∈ ls', p y) ∧ ∀ y ∈ rs', p y
  | [], _, ls, rs, hl, hr => ⟨ls, rs, by simp [Elixir.Enum.«-split_with/2-lists^foldl/2-/3», Erlang.erlang.«is_function/2»], hl, hr⟩
  | x :: xs, all, ls, rs, hl, hr => by
    obtain ⟨v, called⟩ := total x (all x (by simp))
    have px := all x (by simp)
    have rest := split_foldl_ok total xs (fun y mem => all y (by simp [mem]))
    by_cases falsy : Term.isMember v [.atom "false", .atom "nil"] = .atom "true"
    · obtain ⟨ls', rs', returned, hl', hr'⟩ := rest ls (x :: rs) hl (List.forall_mem_cons.2 ⟨px, hr⟩)
      refine ⟨ls', rs', ?_, hl', hr'⟩
      rw [Elixir.Enum.«-split_with/2-lists^foldl/2-/3».eq_def]
      simp only [Erlang.program.«Elixir.Enum:-split_with/2-fun-0-/2».pure, Elixir.Enum.«-split_with/2-fun-0-/3»,
        called, falsy, Lynx.Except.guard_ok, bind, Except.bind]
      simpa using returned
    · obtain ⟨ls', rs', returned, hl', hr'⟩ := rest (x :: ls) rs (List.forall_mem_cons.2 ⟨px, hl⟩) hr
      refine ⟨ls', rs', ?_, hl', hr'⟩
      rw [Elixir.Enum.«-split_with/2-lists^foldl/2-/3».eq_def]
      simp only [Erlang.program.«Elixir.Enum:-split_with/2-fun-0-/2».pure, Elixir.Enum.«-split_with/2-fun-0-/3»,
        called, Lynx.Except.guard_ok, bind, Except.bind]
      simpa [falsy] using returned

/-- `Enum.flat_map/2`'s list loop joins lists whose elements `q` holds for. -/
theorem flat_map_ok {d : Dispatcher} {f : Term} {p q : Term → Prop}
    (step : ∀ x, p x → ∃ zs : List Term, d.pure f #[x] = .ok (Term.list zs) ∧ ∀ z ∈ zs, q z) :
    (xs : List Term) → (∀ x ∈ xs, p x) →
      ∃ ws : List Term, Elixir.Enum.«flat_map_list/2» d (Term.list xs) f = .ok (Term.list ws) ∧ ∀ w ∈ ws, q w
  | [], _ => ⟨[], by simp [Elixir.Enum.«flat_map_list/2»], by simp⟩
  | x :: xs, all => by
    obtain ⟨zs, called, held⟩ := step x (all x (by simp))
    obtain ⟨ws, returned, rest⟩ := flat_map_ok step xs (fun y mem => all y (by simp [mem]))
    refine ⟨zs ++ ws, ?_, ?_⟩
    · rcases zs with _ | ⟨z, _ | ⟨z', zs⟩⟩
      · simp [Elixir.Enum.«flat_map_list/2», called, returned]
      · simp [Elixir.Enum.«flat_map_list/2», called, returned]
      · simp [Elixir.Enum.«flat_map_list/2», called, returned]
        rw [← Term.list_cons, Erlang.erlang.«++/2_lists»]
        simp
    · intro w mem
      rcases List.mem_append.1 mem with mem | mem
      · exact held w mem
      · exact rest w mem

/-- `Enum.uniq/1`'s list loop keeps only elements of its input. -/
theorem uniq_ok {d : Dispatcher} {f : Term} {q : Term → Prop} (identity : ∀ x, d.pure f #[x] = .ok x) :
    (xs : List Term) → (∀ x ∈ xs, q x) → (entries : List (Term × Term)) →
      ∃ ws : List Term, Elixir.Enum.«uniq_list/3» d (Term.list xs) (.map entries) f = .ok (Term.list ws) ∧
        ∀ w ∈ ws, q w
  | [], _, _ => ⟨[], by simp [Elixir.Enum.«uniq_list/3»], by simp⟩
  | x :: xs, all, entries => by
    have rest := uniq_ok identity xs (fun y mem => all y (by simp [mem]))
    by_cases seen : Term.getMapKeys [x] (.map entries) = [.atom "true"]
    · obtain ⟨ws, returned, held⟩ := rest entries
      refine ⟨ws, ?_, held⟩
      rw [Elixir.Enum.«uniq_list/3».eq_def]
      simp [identity, seen, returned]
    · obtain ⟨ws, returned, held⟩ := rest (Term.mapPut x (.atom "true") entries)
      refine ⟨x :: ws, ?_, List.forall_mem_cons.2 ⟨all x (by simp), held⟩⟩
      rw [Elixir.Enum.«uniq_list/3».eq_def]
      simp only [identity, bind, Except.bind]
      split
      · contradiction
      · rename_i heq
        simp [Erlang.maps.«put/3»] at heq
        subst heq
        simp [returned]

/-- `List.insert_at/3`'s loop puts the value among the list's elements. -/
theorem do_insert_at_ok (value : Term) : (xs : List Term) → (index : Int) →
    ∃ rs : List Term, Elixir.List.«do_insert_at/3» (Term.list xs) (.integer index) value = .ok (Term.list rs) ∧
      ∀ r ∈ rs, r ∈ xs ∨ r = value
  | [], _ => ⟨[value], by simp [Elixir.List.«do_insert_at/3»], by simp⟩
  | x :: xs, index => by
    by_cases zero : index = 0
    · subst zero
      exact ⟨value :: x :: xs, by simp [Elixir.List.«do_insert_at/3»], fun r mem => by
        rcases List.mem_cons.1 mem with rfl | mem
        · exact .inr rfl
        · exact .inl mem⟩
    · obtain ⟨rs, returned, held⟩ := do_insert_at_ok value xs (index - 1)
      refine ⟨x :: rs, ?_, ?_⟩
      · rw [Elixir.List.«do_insert_at/3».eq_def]
        simp [zero, returned]
      · intro r mem
        simp only [List.mem_cons] at mem ⊢
        rcases mem with rfl | mem
        · exact .inl (.inl rfl)
        · rcases held r mem with h | h
          · exact .inl (.inr h)
          · exact .inr h

/-- `List.insert_at/3` at a natural index puts the value among the list's elements. -/
theorem insert_at_ok (value : Term) (xs : List Term) {index : Int} (natural : 0 ≤ index) :
    ∃ rs : List Term, Elixir.List.«insert_at/3» (Term.list xs) (.integer index) value = .ok (Term.list rs) ∧
      ∀ r ∈ rs, r ∈ xs ∨ r = value := by
  obtain ⟨rs, returned, held⟩ := do_insert_at_ok value xs index
  refine ⟨rs, ?_, held⟩
  simp only [Elixir.List.«insert_at/3»]
  simp [show index ≠ -1 by omega, show ¬ index < 0 by omega, returned]

end Elixir.ExVrp.SameVehicleGroupLawsTest
