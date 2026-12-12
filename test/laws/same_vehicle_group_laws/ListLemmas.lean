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

theorem list_inj : {xs ys : List Term} → Term.list xs = Term.list ys → xs = ys
  | [], [], _ => rfl
  | _ :: _, _ :: _, same => by
    simp only [Term.cons.injEq] at same
    rw [same.1, list_inj same.2]
  | [], _ :: _, same | _ :: _, [], same => by simp at same

/-- `Enum.with_index/2`'s list loop pairs each element, and only those, with an index from the offset on. -/
theorem with_index_ok : (xs : List Term) → (offset : Int) →
    ∃ ys : List Term, Elixir.Enum.«with_index_list/2» (Term.list xs) (.integer offset) = .ok (Term.list ys) ∧
      (∀ y ∈ ys, ∃ x ∈ xs, ∃ i : Int, offset ≤ i ∧ y = .tuple #[x, .integer i]) ∧
      (∀ x ∈ xs, ∃ i : Int, .tuple #[x, .integer i] ∈ ys) ∧ ys.length = xs.length
  | [], _ => ⟨[], by simp [Elixir.Enum.«with_index_list/2»], by simp, by simp, rfl⟩
  | x :: xs, offset => by
    obtain ⟨ys, returned, each, every, len⟩ := with_index_ok xs (offset + 1)
    refine ⟨.tuple #[x, .integer offset] :: ys, by simp [Elixir.Enum.«with_index_list/2», returned], ?_, ?_,
      by simp [len]⟩
    · intro y mem
      simp only [List.mem_cons] at mem
      rcases mem with rfl | mem
      · exact ⟨x, by simp, offset, Int.le_refl _, rfl⟩
      · obtain ⟨z, member, i, le, rfl⟩ := each y mem
        exact ⟨z, by simp [member], i, by omega, rfl⟩
    · intro z mem
      rcases List.mem_cons.1 mem with rfl | mem
      · exact ⟨offset, by simp⟩
      · obtain ⟨i, held⟩ := every z mem
        exact ⟨i, List.mem_cons_of_mem _ held⟩

/-- `Enum.map/2`'s list loop maps each element `p` holds for to one it is in relation `q` with. -/
theorem map_ok {d : Dispatcher} {f : Term} {p : Term → Prop} {q : Term → Term → Prop}
    (unary : Erlang.erlang.«is_function/2» f (.integer 1) = .ok Term.true)
    (step : ∀ x, p x → ∃ y, d.pure f #[x] = .ok y ∧ q x y) :
    (xs : List Term) → (∀ x ∈ xs, p x) →
      ∃ ys : List Term, Elixir.Enum.«-map/2-lists^map/1-/2» d (Term.list xs) f = .ok (Term.list ys) ∧
        (∀ y ∈ ys, ∃ x ∈ xs, q x y) ∧ (∀ x ∈ xs, ∃ y ∈ ys, q x y) ∧ ys.length = xs.length
  | [], _ => ⟨[], by simp [Elixir.Enum.«-map/2-lists^map/1-/2», unary], by simp, by simp, rfl⟩
  | x :: xs, all => by
    obtain ⟨y, called, holds⟩ := step x (all x (by simp))
    obtain ⟨ys, returned, back, forth, len⟩ := map_ok unary step xs (fun z mem => all z (by simp [mem]))
    refine ⟨y :: ys, by simp [Elixir.Enum.«-map/2-lists^map/1-/2», called, returned], ?_, ?_, by simp [len]⟩
    · intro z mem
      rcases List.mem_cons.1 mem with rfl | mem
      · exact ⟨x, by simp, holds⟩
      · obtain ⟨w, member, held⟩ := back z mem
        exact ⟨w, List.mem_cons_of_mem _ member, held⟩
    · intro w mem
      rcases List.mem_cons.1 mem with rfl | mem
      · exact ⟨y, by simp, holds⟩
      · obtain ⟨z, member, held⟩ := forth w mem
        exact ⟨z, List.mem_cons_of_mem _ member, held⟩

/-- `Enum.reduce/3`'s list loop keeps an invariant, of the elements done and the accumulator, that every step
keeps. -/
theorem reduce_ok {d : Dispatcher} {f : Term} {p : Term → Prop} {inv : List Term → Term → Prop}
    (binary : Erlang.erlang.«is_function/2» f (.integer 2) = .ok Term.true)
    (step : ∀ x acc done, p x → inv done acc → ∃ next, d.pure f #[x, acc] = .ok next ∧ inv (x :: done) next) :
    (xs : List Term) → (∀ x ∈ xs, p x) → (done : List Term) → (acc : Term) → inv done acc →
      ∃ result, Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d (Term.list xs) acc f = .ok result ∧
        inv (xs.reverse ++ done) result
  | [], _, done, acc, held => ⟨acc, by simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», binary], by simpa using held⟩
  | x :: xs, all, done, acc, held => by
    obtain ⟨next, called, kept⟩ := step x acc done (all x (by simp)) held
    obtain ⟨result, returned, finished⟩ :=
      reduce_ok binary step xs (fun y mem => all y (by simp [mem])) (x :: done) next kept
    exact ⟨result, by simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», called, returned], by simpa using finished⟩

/-- `Enum.split_with/2`'s list loop puts every element in one of its two lists. -/
theorem split_foldl_ok {n : Nat} {f : Term} {p : Term → Prop}
    (total : ∀ x, p x → ∃ v, (Dispatcher.ofTable Erlang.program.fun_table n).pure f #[x] = .ok v) :
    (xs : List Term) → (∀ x ∈ xs, p x) → (ls rs : List Term) → (∀ y ∈ ls, p y) → (∀ y ∈ rs, p y) →
      ∃ ls' rs' : List Term,
        Elixir.Enum.«-split_with/2-lists^foldl/2-/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
          (Term.list xs) (.tuple #[Term.list ls, Term.list rs])
          (.function false "Elixir.Enum" "-split_with/2-fun-0-" 2 #[f]) =
          .ok (.tuple #[Term.list ls', Term.list rs']) ∧ (∀ y ∈ ls', p y) ∧ (∀ y ∈ rs', p y) ∧
          (∀ y, y ∈ xs ∨ y ∈ ls ∨ y ∈ rs → y ∈ ls' ∨ y ∈ rs') ∧
          ls'.length + rs'.length = xs.length + ls.length + rs.length
  | [], _, ls, rs, hl, hr =>
    ⟨ls, rs, by simp [Elixir.Enum.«-split_with/2-lists^foldl/2-/3», Erlang.erlang.«is_function/2»], hl, hr,
      fun y mem => by simpa using mem, by simp⟩
  | x :: xs, all, ls, rs, hl, hr => by
    obtain ⟨v, called⟩ := total x (all x (by simp))
    have px := all x (by simp)
    have rest := split_foldl_ok total xs (fun y mem => all y (by simp [mem]))
    by_cases falsy : Term.isMember v [.atom "false", .atom "nil"] = .atom "true"
    · obtain ⟨ls', rs', returned, hl', hr', cover, len⟩ := rest ls (x :: rs) hl (List.forall_mem_cons.2 ⟨px, hr⟩)
      refine ⟨ls', rs', ?_, hl', hr', fun y mem => cover y ?_, by simp at len ⊢; omega⟩
      · rw [Elixir.Enum.«-split_with/2-lists^foldl/2-/3».eq_def]
        simp only [Erlang.program.«Elixir.Enum:-split_with/2-fun-0-/2».pure, Elixir.Enum.«-split_with/2-fun-0-/3»,
          called, falsy, Lynx.Except.guard_ok, bind, Except.bind]
        simpa using returned
      · simp only [List.mem_cons] at mem ⊢
        rcases mem with (rfl | mem) | mem | mem
        · exact .inr (.inr (.inl rfl))
        · exact .inl mem
        · exact .inr (.inl mem)
        · exact .inr (.inr (.inr mem))
    · obtain ⟨ls', rs', returned, hl', hr', cover, len⟩ := rest (x :: ls) rs (List.forall_mem_cons.2 ⟨px, hl⟩) hr
      refine ⟨ls', rs', ?_, hl', hr', fun y mem => cover y ?_, by simp at len ⊢; omega⟩
      · rw [Elixir.Enum.«-split_with/2-lists^foldl/2-/3».eq_def]
        simp only [Erlang.program.«Elixir.Enum:-split_with/2-fun-0-/2».pure, Elixir.Enum.«-split_with/2-fun-0-/3»,
          called, Lynx.Except.guard_ok, bind, Except.bind]
        simpa [falsy] using returned
      · simp only [List.mem_cons] at mem ⊢
        rcases mem with (rfl | mem) | mem | mem
        · exact .inr (.inl (.inl rfl))
        · exact .inl mem
        · exact .inr (.inl (.inr mem))
        · exact .inr (.inr mem)

/-- `Enum.flat_map/2`'s list loop joins lists whose elements `q` holds for, and keeps every element of them. -/
theorem flat_map_ok {d : Dispatcher} {f : Term} {p q : Term → Prop}
    (step : ∀ x, p x → ∃ zs : List Term, d.pure f #[x] = .ok (Term.list zs) ∧ ∀ z ∈ zs, q z) :
    (xs : List Term) → (∀ x ∈ xs, p x) →
      ∃ ws : List Term, Elixir.Enum.«flat_map_list/2» d (Term.list xs) f = .ok (Term.list ws) ∧ (∀ w ∈ ws, q w) ∧
        ∀ x ∈ xs, ∀ zs : List Term, d.pure f #[x] = .ok (Term.list zs) → ∀ z ∈ zs, z ∈ ws
  | [], _ => ⟨[], by simp [Elixir.Enum.«flat_map_list/2»], by simp, by simp⟩
  | x :: xs, all => by
    obtain ⟨zs, called, held⟩ := step x (all x (by simp))
    obtain ⟨ws, returned, rest, back⟩ := flat_map_ok step xs (fun y mem => all y (by simp [mem]))
    refine ⟨zs ++ ws, ?_, ?_, ?_⟩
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
    · intro y mem zs' called' z member
      rcases List.mem_cons.1 mem with rfl | mem
      · rw [called] at called'
        obtain rfl := list_inj (Except.ok.inj called')
        exact List.mem_append_left _ member
      · exact List.mem_append_right _ (back y mem zs' called' z member)

/-- `Enum.uniq/1`'s list loop keeps only elements of its input, and one exactly equal to each element it has
not seen before. -/
theorem uniq_ok {d : Dispatcher} {f : Term} {q : Term → Prop} (identity : ∀ x, d.pure f #[x] = .ok x) :
    (xs : List Term) → (∀ x ∈ xs, q x) → (entries : List (Term × Term)) →
      ∃ ws : List Term, Elixir.Enum.«uniq_list/3» d (Term.list xs) (.map entries) f = .ok (Term.list ws) ∧
        (∀ w ∈ ws, q w) ∧ ∀ x ∈ xs, (∃ w ∈ ws, Term.compareExact (Term.fuel w x) w x = .eq) ∨
          Term.getMapKeys [x] (.map entries) = [.atom "true"]
  | [], _, _ => ⟨[], by simp [Elixir.Enum.«uniq_list/3»], by simp, by simp⟩
  | x :: xs, all, entries => by
    have rest := uniq_ok identity xs (fun y mem => all y (by simp [mem]))
    by_cases seen : Term.getMapKeys [x] (.map entries) = [.atom "true"]
    · obtain ⟨ws, returned, held, back⟩ := rest entries
      refine ⟨ws, ?_, held, fun y mem => ?_⟩
      · rw [Elixir.Enum.«uniq_list/3».eq_def]
        simp [identity, seen, returned]
      · rcases List.mem_cons.1 mem with rfl | mem
        · exact .inr seen
        · exact back y mem
    · obtain ⟨ws, returned, held, back⟩ := rest (Term.mapPut x (.atom "true") entries)
      refine ⟨x :: ws, ?_, List.forall_mem_cons.2 ⟨all x (by simp), held⟩, fun y mem => ?_⟩
      · rw [Elixir.Enum.«uniq_list/3».eq_def]
        simp only [identity, bind, Except.bind]
        split
        · contradiction
        · rename_i heq
          simp [Erlang.maps.«put/3»] at heq
          subst heq
          simp [returned]
      · rcases List.mem_cons.1 mem with rfl | mem
        · exact .inl ⟨y, by simp, Term.compareExact_self y⟩
        · rcases back y mem with ⟨w, member, same⟩ | marked
          · exact .inl ⟨w, List.mem_cons_of_mem _ member, same⟩
          · rw [Term.getMapKeys_mapPut] at marked
            split at marked
            · rename_i same
              exact .inl ⟨x, by simp, Term.compareExact_eq_symm same⟩
            · exact .inr marked

/-- `List.insert_at/3`'s loop puts the value among the list's elements, keeping each of them. -/
theorem do_insert_at_ok (value : Term) : (xs : List Term) → (index : Int) →
    ∃ rs : List Term, Elixir.List.«do_insert_at/3» (Term.list xs) (.integer index) value = .ok (Term.list rs) ∧
      (∀ r ∈ rs, r ∈ xs ∨ r = value) ∧ value ∈ rs ∧ (∀ x ∈ xs, x ∈ rs) ∧ rs.length = xs.length + 1
  | [], _ => ⟨[value], by simp [Elixir.List.«do_insert_at/3»], by simp, by simp, by simp, rfl⟩
  | x :: xs, index => by
    by_cases zero : index = 0
    · subst zero
      refine ⟨value :: x :: xs, by simp [Elixir.List.«do_insert_at/3»], fun r mem => ?_, by simp,
        fun y mem => List.mem_cons_of_mem _ mem, by simp⟩
      rcases List.mem_cons.1 mem with rfl | mem
      · exact .inr rfl
      · exact .inl mem
    · obtain ⟨rs, returned, held, placed, kept, len⟩ := do_insert_at_ok value xs (index - 1)
      refine ⟨x :: rs, ?_, ?_, List.mem_cons_of_mem _ placed, fun y mem => ?_, by simp [len]⟩
      · rw [Elixir.List.«do_insert_at/3».eq_def]
        simp [zero, returned]
      · intro r mem
        simp only [List.mem_cons] at mem ⊢
        rcases mem with rfl | mem
        · exact .inl (.inl rfl)
        · rcases held r mem with h | h
          · exact .inl (.inr h)
          · exact .inr h
      · rcases List.mem_cons.1 mem with rfl | mem
        · simp
        · exact List.mem_cons_of_mem _ (kept y mem)

/-- `List.insert_at/3` at a natural index puts the value among the list's elements, keeping each of them. -/
theorem insert_at_ok (value : Term) (xs : List Term) {index : Int} (natural : 0 ≤ index) :
    ∃ rs : List Term, Elixir.List.«insert_at/3» (Term.list xs) (.integer index) value = .ok (Term.list rs) ∧
      (∀ r ∈ rs, r ∈ xs ∨ r = value) ∧ value ∈ rs ∧ (∀ x ∈ xs, x ∈ rs) ∧ rs.length = xs.length + 1 := by
  obtain ⟨rs, returned, held⟩ := do_insert_at_ok value xs index
  refine ⟨rs, ?_, held⟩
  simp only [Elixir.List.«insert_at/3»]
  simp [show index ≠ -1 by omega, show ¬ index < 0 by omega, returned]

end Elixir.ExVrp.SameVehicleGroupLawsTest
