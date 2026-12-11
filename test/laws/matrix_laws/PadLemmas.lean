module

public import Elixir.ExVrp.MatrixLawsTest
public import Erlang.program

@[expose] public section

namespace Elixir.ExVrp.MatrixLawsTest

open Lynx

set_option maxRecDepth 20000

/-- The length of a proper list. -/
def plen : Term → Option Nat
  | .nil => some 0
  | .cons _ tail => (plen tail).map (· + 1)
  | _ => none

/-- Every element of a list satisfies `p`. -/
def AllElems (p : Term → Prop) : Term → Prop
  | .nil => True
  | .cons head tail => p head ∧ AllElems p tail
  | _ => True

/-- A row of `n` cells, as a list. -/
def RowOf (n : Nat) (row : Term) : Prop := plen row = some n

/-- `k` copies of `element` in front of `acc`. -/
def repl : Nat → Term → Term → Term
  | 0, _, acc => acc
  | k + 1, element, acc => repl k element (.cons element acc)

theorem allElems_mono {p q : Term → Prop} (weaker : ∀ x, p x → q x) :
    (list : Term) → AllElems p list → AllElems q list
  | .nil, _ => trivial
  | .cons head tail, ⟨first, rest⟩ => ⟨weaker head first, allElems_mono weaker tail rest⟩
  | .integer _, _ | .float _, _ | .atom _, _ | .reference _, _ | .function .., _ | .pid _, _
  | .tuple _, _ | .map _, _ | .bitstring .., _ => trivial

theorem plen_repl (element : Term) : (k : Nat) → (acc : Term) →
    plen (repl k element acc) = (plen acc).map (· + k)
  | 0, acc => by simp [repl]
  | k + 1, acc => by
    simp only [repl, plen_repl element k (.cons element acc), plen, Option.map_map]
    congr 1
    funext n
    simp [Function.comp]
    omega

theorem allElems_repl {p : Term → Prop} {element : Term} (holds : p element) : (k : Nat) → (acc : Term) →
    AllElems p acc → AllElems p (repl k element acc)
  | 0, _, all => all
  | k + 1, acc, all => allElems_repl holds k (.cons element acc) ⟨holds, all⟩

theorem length_of_plen : (list : Term) → (n : Nat) → plen list = some n →
    Erlang.erlang.«length/1» list = .ok (.integer n)
  | .nil, n, counted => by
    simp [plen] at counted
    subst counted
    rfl
  | .cons _ tail, n, counted => by
    simp only [plen] at counted
    cases rest : plen tail with
    | none => simp [rest] at counted
    | some m =>
      simp [rest] at counted
      subst counted
      simp [Erlang.erlang.«length/1», length_of_plen tail m rest]
  | .integer _, _, counted | .float _, _, counted | .atom _, _, counted | .reference _, _, counted
  | .function .., _, counted | .pid _, _, counted | .tuple _, _, counted | .map _, _, counted
  | .bitstring .., _, counted => by simp [plen] at counted

theorem plen_of_length : (list length : Term) → Erlang.erlang.«length/1» list = .ok length →
    ∃ n : Nat, plen list = some n ∧ length = .integer n
  | .nil, _, counted => by
    simp [Erlang.erlang.«length/1»] at counted
    exact ⟨0, rfl, counted.symm⟩
  | .cons _ tail, _, counted => by
    unfold Erlang.erlang.«length/1» at counted
    cases rest : Erlang.erlang.«length/1» tail with
    | error _ => simp [rest] at counted
    | ok value =>
      obtain ⟨m, tail_counted, rfl⟩ := plen_of_length tail value rest
      simp [rest] at counted
      exact ⟨m + 1, by simp [plen, tail_counted], by rw [← counted]; simp⟩
  | .integer _, _, counted | .float _, _, counted | .atom _, _, counted | .reference _, _, counted
  | .function .., _, counted | .pid _, _, counted | .tuple _, _, counted | .map _, _, counted
  | .bitstring .., _, counted => by simp [Erlang.erlang.«length/1»] at counted

theorem is_list_of_plen {list : Term} {n : Nat} (counted : plen list = some n) :
    Erlang.erlang.«is_list/1» list = .ok Term.true := by
  cases list <;> simp_all [plen, Erlang.erlang.«is_list/1»]

theorem duplicate_acc (element : Term) : (k : Nat) → (acc : Term) →
    Elixir.List.«duplicate/3» (.integer k) element acc = .ok (repl k element acc)
  | 0, acc => by
    unfold Elixir.List.«duplicate/3»
    simp [repl]
  | k + 1, acc => by
    unfold Elixir.List.«duplicate/3»
    split
    · rename_i zero
      simp at zero
      omega
    · have previous : ((k : Int) + 1) - 1 = (k : Int) := by omega
      simp [previous, duplicate_acc _ k, repl]

theorem duplicate (element : Term) (k : Nat) :
    Elixir.List.«duplicate/2» element (.integer k) = .ok (repl k element .nil) := by
  unfold Elixir.List.«duplicate/2»
  simp [duplicate_acc]

theorem append_ok {p : Term → Prop} (right : Term) : (left : Term) → (n : Nat) → plen left = some n →
    AllElems p left → AllElems p right →
    ∃ joined, Erlang.erlang.«++/2» left right = .ok joined ∧ plen joined = (plen right).map (n + ·) ∧
      AllElems p joined
  | .nil, n, counted, _, all_right => by
    simp [plen] at counted
    subst counted
    exact ⟨right, rfl, by cases plen right <;> simp, all_right⟩
  | .cons head tail, n, counted, ⟨first, rest⟩, all_right => by
    simp only [plen] at counted
    cases tail_counted : plen tail with
    | none => simp [tail_counted] at counted
    | some m =>
      simp [tail_counted] at counted
      subst counted
      obtain ⟨joined, appended, joined_counted, all_joined⟩ := append_ok right tail m tail_counted rest all_right
      refine ⟨.cons head joined, by simp [Erlang.erlang.«++/2», appended], ?_, first, all_joined⟩
      simp only [plen, joined_counted]
      cases plen right <;> simp
      omega
  | .integer _, _, counted, _, _ | .float _, _, counted, _, _ | .atom _, _, counted, _, _
  | .reference _, _, counted, _, _ | .function .., _, counted, _, _ | .pid _, _, counted, _, _
  | .tuple _, _, counted, _, _ | .map _, _, counted, _, _ | .bitstring .., _, counted, _, _ => by
    simp [plen] at counted

theorem map_list_ok {dispatcher : Dispatcher} {function : Term} {p q : Term → Prop}
    (unary : Erlang.erlang.«is_function/2» function (.integer 1) = .ok Term.true)
    (step : ∀ x, p x → ∃ y, dispatcher.pure function #[x] = .ok y ∧ q y) :
    (list : Term) → (n : Nat) → plen list = some n → AllElems p list →
    ∃ mapped, Elixir.Enum.«-map/2-lists^map/1-/2» dispatcher list function = .ok mapped ∧
      plen mapped = some n ∧ AllElems q mapped
  | .nil, n, counted, _ => by
    simp [plen] at counted
    subst counted
    exact ⟨.nil, by simp [Elixir.Enum.«-map/2-lists^map/1-/2», unary], rfl, trivial⟩
  | .cons head tail, n, counted, ⟨first, rest⟩ => by
    simp only [plen] at counted
    cases tail_counted : plen tail with
    | none => simp [tail_counted] at counted
    | some m =>
      simp [tail_counted] at counted
      subst counted
      obtain ⟨y, called, holds⟩ := step head first
      obtain ⟨mapped, returned, mapped_counted, all_mapped⟩ := map_list_ok unary step tail m tail_counted rest
      refine ⟨.cons y mapped, ?_, by simp [plen, mapped_counted], holds, all_mapped⟩
      simp [Elixir.Enum.«-map/2-lists^map/1-/2», called, returned]
  | .integer _, _, counted, _ | .float _, _, counted, _ | .atom _, _, counted, _
  | .reference _, _, counted, _ | .function .., _, counted, _ | .pid _, _, counted, _
  | .tuple _, _, counted, _ | .map _, _, counted, _ | .bitstring .., _, counted, _ => by
    simp [plen] at counted

theorem predicate_list_of {dispatcher : Dispatcher} {function : Term} :
    (list : Term) → (n : Nat) → plen list = some n →
    AllElems (fun x => dispatcher.pure function #[x] = .ok Term.true) list →
    Elixir.Enum.«predicate_list/3» dispatcher list (.atom "true") function = .ok (.atom "true")
  | .nil, _, _, _ => by simp [Elixir.Enum.«predicate_list/3»]
  | .cons head tail, n, counted, ⟨first, rest⟩ => by
    simp only [plen] at counted
    cases tail_counted : plen tail with
    | none => simp [tail_counted] at counted
    | some m =>
      unfold Elixir.Enum.«predicate_list/3»
      simp [first, Erlang.erlang.«==/2», predicate_list_of tail m tail_counted rest]
  | .integer _, _, counted, _ | .float _, _, counted, _ | .atom _, _, counted, _
  | .reference _, _, counted, _ | .function .., _, counted, _ | .pid _, _, counted, _
  | .tuple _, _, counted, _ | .map _, _, counted, _ | .bitstring .., _, counted, _ => by
    simp [plen] at counted

theorem allElems_true : (list : Term) → AllElems (fun _ => True) list
  | .nil => trivial
  | .cons _ tail => ⟨trivial, allElems_true tail⟩
  | .integer _ | .float _ | .atom _ | .reference _ | .function .. | .pid _ | .tuple _ | .map _
  | .bitstring .. => trivial

theorem pad_row_ok {row : Term} {n : Nat} (k : Nat) (counted : RowOf n row) :
    ∃ padded, Elixir.ExVrp.Matrix.«pad_row/2» row (.integer k) = .ok padded ∧ RowOf (n + k) padded := by
  obtain ⟨joined, appended, joined_counted, _⟩ :=
    append_ok (p := fun _ => True) (repl k (.integer 0) .nil) row n counted (allElems_true _) (allElems_true _)
  refine ⟨joined, ?_, by simp [RowOf, joined_counted, plen_repl, plen]⟩
  unfold Elixir.ExVrp.Matrix.«pad_row/2»
  cases row with
  | nil => simp [Erlang.erlang.«is_list/1», duplicate, appended]
  | cons => simp [Erlang.erlang.«is_list/1», duplicate, appended]
  | _ => simp [RowOf, plen] at counted

theorem pad_ok (depth : Nat) {matrix : Term} {n : Nat} (k : Nat)
    (counted : plen matrix = some n) (rows : AllElems (RowOf n) matrix) :
    ∃ padded, Elixir.ExVrp.Matrix.«pad/2» (Dispatcher.ofTable Erlang.program.fun_table depth) matrix (.integer k) =
      .ok padded ∧ plen padded = some (n + k) ∧ AllElems (RowOf (n + k)) padded := by
  obtain ⟨mapped, mapped_ok, mapped_counted, mapped_rows⟩ :=
    map_list_ok (dispatcher := Dispatcher.ofTable Erlang.program.fun_table depth)
      (function := .function false "Elixir.ExVrp.Matrix" "-pad/2-fun-1-" 1 #[.integer k])
      (p := RowOf n) (q := RowOf (n + k)) (by simp [Erlang.erlang.«is_function/2»])
      (fun row counted_row => by
        obtain ⟨padded, padded_ok, padded_counted⟩ := pad_row_ok k counted_row
        exact ⟨padded, by simp [Elixir.ExVrp.Matrix.«-pad/2-fun-1-/2», padded_ok], padded_counted⟩)
      matrix n counted rows
  have zero_row : RowOf (n + k) (repl (n + k) (.integer 0) .nil) := by simp [RowOf, plen_repl, plen]
  obtain ⟨joined, appended, joined_counted, joined_rows⟩ :=
    append_ok (repl k (repl (n + k) (.integer 0) .nil) .nil) mapped n mapped_counted mapped_rows
      (allElems_repl zero_row k .nil trivial)
  refine ⟨joined, ?_, by simp [joined_counted, plen_repl, plen], joined_rows⟩
  have length_ok := length_of_plen matrix n counted
  have zeros := duplicate (.integer 0) (n + k)
  simp only [Int.natCast_add] at zeros
  unfold Elixir.ExVrp.Matrix.«pad/2»
  cases matrix with
  | nil =>
    simp [Erlang.erlang.«is_list/1», length_ok, zeros, duplicate, Elixir.Enum.«map/2», mapped_ok, appended]
  | cons =>
    simp [Erlang.erlang.«is_list/1», length_ok, zeros, duplicate, Elixir.Enum.«map/2», mapped_ok, appended]
  | _ => simp [plen] at counted

theorem square_of (depth : Nat) {matrix : Term} {n : Nat} (counted : plen matrix = some n)
    (rows : AllElems (RowOf n) matrix) :
    Elixir.ExVrp.Matrix.«square?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) matrix (.integer n) =
      .ok Term.true := by
  have length_ok := length_of_plen matrix n counted
  have all_rows := predicate_list_of (dispatcher := Dispatcher.ofTable Erlang.program.fun_table depth)
    (function := .function false "Elixir.ExVrp.Matrix" "-square?/2-fun-0-" 1 #[.integer n]) matrix n counted
    (allElems_mono (fun row counted_row => by
      have row_length := length_of_plen row n counted_row
      cases row with
      | nil => simp [Elixir.ExVrp.Matrix.«-square?/2-fun-0-/2», Elixir.ExVrp.Matrix.«row?/2», row_length]
      | cons => simp [Elixir.ExVrp.Matrix.«-square?/2-fun-0-/2», Elixir.ExVrp.Matrix.«row?/2», row_length]
      | _ => simp [RowOf, plen] at counted_row) matrix rows)
  unfold Elixir.ExVrp.Matrix.«square?/2»
  cases matrix with
  | nil => simp [Erlang.erlang.«is_list/1», length_ok, Elixir.Enum.«all?/2», all_rows]
  | cons => simp [Erlang.erlang.«is_list/1», length_ok, Elixir.Enum.«all?/2», all_rows]
  | _ => simp [plen] at counted

/-- What an Elixir condition accepts: anything but `false` and `nil`. -/
def Truthy (value : Term) : Prop := value ≠ .atom "false" ∧ value ≠ .atom "nil"

theorem predicate_list_true (dispatcher : Dispatcher) (function : Term) :
    (list : Term) →
      Elixir.Enum.«predicate_list/3» dispatcher list (.atom "true") function = .ok (.atom "true") →
      AllElems (fun element => ∃ value, dispatcher.pure function #[element] = .ok value ∧ Truthy value) list
  | .nil, _ => trivial
  | .cons head tail, returned => by
    unfold Elixir.Enum.«predicate_list/3» at returned
    obtain ⟨verdict, judged, rest⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨value, called, judged⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 judged
    simp only [Lynx.Except.guard_ok] at judged
    split at judged
    · cases judged
      simp [Erlang.erlang.«==/2», Erlang.erlang.«not/1»] at rest
    · rename_i truthy
      cases judged
      simp [Erlang.erlang.«==/2»] at rest
      refine ⟨⟨value, called, ?_, ?_⟩, predicate_list_true dispatcher function tail rest⟩
      all_goals
        intro same
        subst same
        simp at truthy
  | .integer _, _ | .float _, _ | .atom _, _ | .reference _, _ | .function .., _ | .pid _, _
  | .tuple _, _ | .map _, _ | .bitstring .., _ => trivial

theorem allElems_and {p q : Term → Prop} :
    (list : Term) → AllElems p list → AllElems q list → AllElems (fun x => p x ∧ q x) list
  | .nil, _, _ => trivial
  | .cons _ tail, ⟨first, rest⟩, ⟨first', rest'⟩ => ⟨⟨first, first'⟩, allElems_and tail rest rest'⟩
  | .integer _, _, _ | .float _, _, _ | .atom _, _, _ | .reference _, _, _ | .function .., _, _
  | .pid _, _, _ | .tuple _, _, _ | .map _, _, _ | .bitstring .., _, _ => trivial

theorem list_rows_all : (matrix : Term) → «list_rows?/1» matrix = .ok Term.true →
    AllElems (fun row => Erlang.erlang.«is_list/1» row = .ok Term.true) matrix
  | .nil, _ => trivial
  | .cons row rows, listed => by
    cases row <;> simp [«list_rows?/1», Erlang.erlang.«is_list/1»] at listed
    all_goals exact ⟨by simp [Erlang.erlang.«is_list/1»], list_rows_all rows listed⟩
  | .integer _, _ | .float _, _ | .atom _, _ | .reference _, _ | .function .., _ | .pid _, _
  | .tuple _, _ | .map _, _ | .bitstring .., _ => trivial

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
    obtain ⟨n, plen_ok, rfl⟩ := plen_of_length _ _ length_ok
    by_cases same : (n : Int) = size
    · exact ⟨n, same.symm, plen_ok⟩
    · simp [same] at compared
      subst compared
      simp [Truthy] at truthy
  | _ => simp [Erlang.erlang.«is_list/1»] at listed

theorem rows_of_square (depth : Nat) {matrix : Term} {size : Int}
    (listed : «list_rows?/1» matrix = .ok Term.true)
    (square : Elixir.ExVrp.Matrix.«square?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) matrix
      (.integer size) = .ok Term.true) :
    ∃ n : Nat, size = n ∧ plen matrix = some n ∧ AllElems (RowOf n) matrix := by
  have rows_listed := list_rows_all matrix listed
  unfold Elixir.ExVrp.Matrix.«square?/2» at square
  cases matrix with
  | nil | cons =>
    simp only [Erlang.erlang.«is_list/1», Lynx.Except.guard_ok] at square
    simp at square
    obtain ⟨counted, length_ok, rest⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 square
    obtain ⟨n, plen_ok, rfl⟩ := plen_of_length _ _ length_ok
    simp only [Lynx.Except.andAlso_eq_true] at rest
    obtain ⟨compared, all⟩ := rest
    by_cases same : (n : Int) = size
    · subst same
      refine ⟨n, rfl, plen_ok, ?_⟩
      simp [Elixir.Enum.«all?/2», Erlang.erlang.«is_list/1»] at all
      have each := predicate_list_true _ _ _ all
      refine allElems_mono ?_ _ (allElems_and _ each rows_listed)
      intro row ⟨⟨verdict, checked, truthy⟩, row_listed⟩
      simp [Elixir.ExVrp.Matrix.«-square?/2-fun-0-/2»] at checked
      obtain ⟨m, same_size, counted_row⟩ := row_of row_listed checked truthy
      have : m = n := by omega
      subst this
      exact counted_row
    · simp [same] at compared
  | _ => simp [«list_rows?/1»] at listed

end Elixir.ExVrp.MatrixLawsTest
