module

public import Elixir.ExVrp.MatrixLawsTest
public import Erlang.program
public import EnumAll
public import ListDuplicate

@[expose] public section

namespace Elixir.ExVrp.MatrixLawsTest

open Lynx

set_option maxRecDepth 20000

/-- A row of `n` cells, as a list. -/
def RowOf (n : Nat) (row : Term) : Prop := ∃ cells : List Term, row = Term.list cells ∧ cells.length = n

/-- `Enum.map/2`'s list loop maps each element `p` holds for to one `q` holds for. -/
theorem map_list_ok {dispatcher : Dispatcher} {function : Term} {p q : Term → Prop}
    (unary : Erlang.erlang.«is_function/2» function (.integer 1) = .ok Term.true)
    (step : ∀ x, p x → ∃ y, dispatcher.pure function #[x] = .ok y ∧ q y) :
    (xs : List Term) → (∀ x ∈ xs, p x) →
    ∃ ys : List Term, Elixir.Enum.«-map/2-lists^map/1-/2» dispatcher (Term.list xs) function = .ok (Term.list ys) ∧
      ys.length = xs.length ∧ ∀ y ∈ ys, q y
  | [], _ => ⟨[], by simp [Elixir.Enum.«-map/2-lists^map/1-/2», unary], rfl, by simp⟩
  | x :: xs, all => by
    obtain ⟨y, called, holds⟩ := step x (all x (by simp))
    obtain ⟨ys, returned, counted, rest⟩ := map_list_ok unary step xs (fun z mem => all z (by simp [mem]))
    refine ⟨y :: ys, ?_, by simp [counted], List.forall_mem_cons.2 ⟨holds, rest⟩⟩
    simp [Elixir.Enum.«-map/2-lists^map/1-/2», called, returned]

theorem pad_row_ok {row : Term} {n : Nat} (k : Nat) (counted : RowOf n row) :
    ∃ padded, Elixir.ExVrp.Matrix.«pad_row/2» row (.integer k) = .ok padded ∧ RowOf (n + k) padded := by
  obtain ⟨cells, rfl, rfl⟩ := counted
  refine ⟨Term.list (cells ++ List.replicate k (.integer 0)), ?_, _, rfl, by simp⟩
  unfold Elixir.ExVrp.Matrix.«pad_row/2»
  split
  · cases cells <;> simp_all
  · simp [list_duplicate]

theorem pad_ok (depth : Nat) {rows : List Term} (k : Nat) (each : ∀ row ∈ rows, RowOf rows.length row) :
    ∃ padded : List Term,
      Elixir.ExVrp.Matrix.«pad/2» (Dispatcher.ofTable Erlang.program.fun_table depth) (Term.list rows) (.integer k) =
        .ok (Term.list padded) ∧ padded.length = rows.length + k ∧ ∀ row ∈ padded, RowOf (rows.length + k) row := by
  obtain ⟨mapped, mapped_ok, mapped_counted, mapped_rows⟩ :=
    map_list_ok (dispatcher := Dispatcher.ofTable Erlang.program.fun_table depth)
      (function := .function false "Elixir.ExVrp.Matrix" "-pad/2-fun-1-" 1 #[.integer k])
      (p := RowOf rows.length) (q := RowOf (rows.length + k)) (by simp [Erlang.erlang.«is_function/2»])
      (fun row counted_row => by
        obtain ⟨padded, padded_ok, padded_counted⟩ := pad_row_ok k counted_row
        exact ⟨padded, by simp [Elixir.ExVrp.Matrix.«-pad/2-fun-1-/2», padded_ok], padded_counted⟩)
      rows each
  refine ⟨mapped ++ List.replicate k (Term.list (List.replicate (rows.length + k) (.integer 0))), ?_,
    by simp [mapped_counted], ?_⟩
  · have zeros := list_duplicate (.integer 0) (rows.length + k)
    simp only [Int.natCast_add] at zeros
    unfold Elixir.ExVrp.Matrix.«pad/2»
    split
    · cases rows <;> simp_all
    · simp [zeros, list_duplicate, Elixir.Enum.«map/2», mapped_ok]
  · intro row mem
    simp only [List.mem_append, List.mem_replicate] at mem
    rcases mem with mem | ⟨_, rfl⟩
    · exact mapped_rows row mem
    · exact ⟨_, rfl, by simp⟩

theorem square_of (depth : Nat) {rows : List Term} {n : Nat} (counted : rows.length = n)
    (each : ∀ row ∈ rows, RowOf n row) :
    Elixir.ExVrp.Matrix.«square?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) (Term.list rows)
      (.integer n) = .ok Term.true := by
  have all_rows := predicate_list_of (dispatcher := Dispatcher.ofTable Erlang.program.fun_table depth)
    (function := .function false "Elixir.ExVrp.Matrix" "-square?/2-fun-0-" 1 #[.integer n]) rows
    (fun row mem => by
      obtain ⟨cells, rfl, counted_row⟩ := each row mem
      simp [Elixir.ExVrp.Matrix.«-square?/2-fun-0-/2», Elixir.ExVrp.Matrix.«row?/2»]
      split
      · cases cells <;> simp_all
      · simp [counted_row])
  subst counted
  unfold Elixir.ExVrp.Matrix.«square?/2»
  split
  · cases rows <;> simp_all
  · simp [Elixir.Enum.«all?/2», all_rows]

theorem list_rows_all (matrix : Term) (listed : «list_rows?/1» matrix = .ok Term.true) :
    AllElems (fun row => Erlang.erlang.«is_list/1» row = .ok Term.true) matrix := by
  fun_induction «list_rows?/1» matrix <;> simp_all [AllElems, Lynx.Except.andAlso_eq_true]

theorem row_of {row verdict : Term} {size : Int}
    (listed : Erlang.erlang.«is_list/1» row = .ok Term.true)
    (checked : Elixir.ExVrp.Matrix.«row?/2» row (.integer size) = .ok verdict) (truthy : Truthy verdict) :
    ∃ n : Nat, size = n ∧ RowOf n row := by
  unfold Elixir.ExVrp.Matrix.«row?/2» at checked
  cases row with
  | nil | cons =>
    simp only [listed, Lynx.Except.guard_ok] at checked
    simp at checked
    obtain ⟨counted, length_ok, compared⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨cells, same, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp length_ok
    by_cases eq : (cells.length : Int) = size
    · exact ⟨cells.length, eq.symm, cells, same, rfl⟩
    · simp [eq] at compared
      subst compared
      simp [Truthy] at truthy
  | _ => simp [Erlang.erlang.«is_list/1»] at listed

theorem rows_of_square (depth : Nat) {matrix : Term} {size : Int}
    (listed : «list_rows?/1» matrix = .ok Term.true)
    (square : Elixir.ExVrp.Matrix.«square?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) matrix
      (.integer size) = .ok Term.true) :
    ∃ rows : List Term, matrix = Term.list rows ∧ size = rows.length ∧ ∀ row ∈ rows, RowOf rows.length row := by
  have rows_listed := list_rows_all matrix listed
  unfold Elixir.ExVrp.Matrix.«square?/2» at square
  cases matrix with
  | nil | cons =>
    simp only [Erlang.erlang.«is_list/1», Lynx.Except.guard_ok] at square
    simp at square
    obtain ⟨counted, length_ok, rest⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 square
    obtain ⟨rows, same, rfl⟩ := Erlang.erlang.«length/1_eq_ok».mp length_ok
    simp only [Lynx.Except.andAlso_eq_true] at rest
    obtain ⟨compared, all⟩ := rest
    by_cases eq : (rows.length : Int) = size
    · subst eq
      refine ⟨rows, same, rfl, ?_⟩
      simp [Elixir.Enum.«all?/2», Erlang.erlang.«is_list/1»] at all
      rw [same] at all rows_listed
      have each := (allElems_list _ _).1 (predicate_list_true _ _ _ all)
      have listed_each := (allElems_list _ _).1 rows_listed
      intro row mem
      obtain ⟨verdict, checked, truthy⟩ := each row mem
      simp [Elixir.ExVrp.Matrix.«-square?/2-fun-0-/2»] at checked
      obtain ⟨m, same_size, counted_row⟩ := row_of (listed_each row mem) checked truthy
      obtain rfl : m = rows.length := by omega
      exact counted_row
    · simp [eq] at compared
  | _ => simp [«list_rows?/1»] at listed

end Elixir.ExVrp.MatrixLawsTest
