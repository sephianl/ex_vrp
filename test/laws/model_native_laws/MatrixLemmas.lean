module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas
public import KeepsLemmas
public import ShipmentLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- A truthy comparison is `true`. -/
theorem equal_truthy {left right verdict : Term} (compared : Erlang.erlang.«==/2» left right = .ok verdict)
    (truthy : Truthy verdict) : Erlang.erlang.«==/2» left right = .ok Term.true := by
  unfold Erlang.erlang.«==/2» at compared ⊢
  split at compared <;> simp_all [Truthy, Term.false]

theorem rows_of_of {depth : Nat} {size : Term} :
    (rows : Term) →
      AllElems (fun row => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table depth).pure
        (.function false "Elixir.ExVrp.Matrix" "-square?/2-fun-0-" 1 #[size]) #[row] = .ok verdict ∧
          Truthy verdict) rows →
      «rows_of?/2» rows size = .ok Term.true
  | .nil, _ => by simp [«rows_of?/2»]
  | .cons row rest, ⟨⟨verdict, checked, truthy⟩, others⟩ => by
    simp only [Erlang.program.«Elixir.ExVrp.Matrix:-square?/2-fun-0-/1».pure,
      Elixir.ExVrp.Matrix.«-square?/2-fun-0-/2»] at checked
    have row_ok : «row_of?/2» row size = .ok Term.true := by
      unfold Elixir.ExVrp.Matrix.«row?/2» at checked
      unfold «row_of?/2»
      split at checked
      · obtain ⟨_, sized, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
        obtain ⟨_, scaled, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
        simp [sized, scaled, equal_truthy checked truthy]
      · simp only [] at checked ⊢
        obtain ⟨listed, listed_ok⟩ := is_list_ok row
        rw [listed_ok, Lynx.Except.guard_ok] at checked ⊢
        split at checked
        · obtain ⟨_, lengthed, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
          simp [lengthed, equal_truthy checked truthy]
        · simp at checked
          subst checked
          simp [Truthy] at truthy
    simp [«rows_of?/2», row_ok, rows_of_of rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

/-- A matrix `Matrix.square?/2` accepts is one `square_at?/2` accepts. -/
theorem square_at_of {depth : Nat} {matrix size verdict : Term}
    (checked : Elixir.ExVrp.Matrix.«square?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) matrix size =
      .ok verdict)
    (truthy : Truthy verdict) : «square_at?/2» matrix size = .ok Term.true := by
  unfold Elixir.ExVrp.Matrix.«square?/2» at checked
  unfold «square_at?/2»
  split at checked
  · iterate 3 (obtain ⟨_, _, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked)
    simp_all [equal_truthy checked truthy]
  · simp only [] at checked ⊢
    obtain ⟨listed, listed_ok⟩ := is_list_ok matrix
    rw [listed_ok, Lynx.Except.guard_ok] at checked ⊢
    split at checked
    · obtain ⟨count, lengthed, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      obtain ⟨sized, checked⟩ := andAlso_truthy checked truthy
      simp only [pure_bind] at checked
      have rows := rows_of_of matrix (all_true checked (truthy_not_member truthy) listed_ok)
      simp [lengthed, sized, rows]
    · simp at checked
      subst checked
      simp [Truthy] at truthy

/-- What `Matrix.square?/2` accepting a matrix at a size says. -/
def Square (depth : Nat) (size : Int) (matrix : Term) : Prop :=
  ∃ verdict, Elixir.ExVrp.Matrix.«square?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) matrix
    (.integer size) = .ok verdict ∧ Truthy verdict

theorem allElems_imp {p q : Term → Prop} : {list : Term} → AllElems p list →
    AllElems (fun x => p x → q x) list → AllElems q list
  | .nil, _, _ => trivial
  | .cons _ _, ⟨held, rest⟩, ⟨implied, others⟩ => ⟨implied held, allElems_imp rest others⟩
  | .integer _, held, _ | .float _, held, _ | .atom _, held, _ | .reference _, held, _
  | .function .., held, _ | .pid _, held, _ | .tuple _, held, _ | .map _, held, _
  | .bitstring .., held, _ => by simp [AllElems] at held

theorem squares_of {depth : Nat} {size : Int} :
    (matrices : Term) → AllElems (Square depth size) matrices →
      «squares?/2» matrices (.integer size) = .ok Term.true
  | .nil, _ => by simp [«squares?/2»]
  | .cons matrix rest, ⟨⟨verdict, checked, truthy⟩, others⟩ => by
    simp [«squares?/2», square_at_of checked truthy, squares_of rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

/-- Matrices the dimension check finds no fault in are square at the size it is given. -/
theorem matrices_checked {depth : Nat} {errors matrices name : Term} {size : Int}
    (listed : Erlang.erlang.«is_list/1» matrices = .ok Term.true)
    (checked : Elixir.ExVrp.Model.«validate_matrices/4» (Dispatcher.ofTable Erlang.program.fun_table (depth + 1))
      errors matrices (.integer size) name = .ok .nil) :
    AllElems (Square depth size) matrices := by
  unfold Elixir.ExVrp.Model.«validate_matrices/4» at checked
  simp only [pure_bind] at checked
  obtain ⟨verdict, judged, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  simp only [Lynx.Except.guard_ok] at checked
  split at checked
  · iterate 2 (obtain ⟨_, _, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked)
    simp at checked
  · rename_i accepted
    refine allElems_mono ?_ (all_true judged accepted listed)
    intro matrix ⟨verdict, checked, truthy⟩
    simp only [Erlang.program.«Elixir.ExVrp.Model:-validate_matrices/4-fun-0-/1».pure,
      Elixir.ExVrp.Model.«-validate_matrices/4-fun-0-/2»] at checked
    exact ⟨verdict, checked, truthy⟩

theorem num_locations_of {entries : List (Term × Term)} {clients depots : Term} {first count : Int}
    (struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.Model"))
    (clients_found : Term.mapLookup entries (.atom "clients") = some clients)
    (depots_found : Term.mapLookup entries (.atom "depots") = some depots)
    (depots_counted : Erlang.erlang.«length/1» depots = .ok (.integer first))
    (clients_counted : Erlang.erlang.«length/1» clients = .ok (.integer count)) :
    Elixir.ExVrp.Model.«num_locations/1» (.map entries) = .ok (.integer (first + count)) := by
  unfold Elixir.ExVrp.Model.«num_locations/1»
  simp [getMapKeys_three struct clients_found depots_found, depots_counted, clients_counted]

/-- What the dimension check finding no fault says: there are no matrices, or every matrix is
square at the number of locations. -/
theorem dimensions_checked {n : Nat} {entries : List (Term × Term)} {clients depots distances durations errors : Term}
    (struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.Model"))
    (clients_found : Term.mapLookup entries (.atom "clients") = some clients)
    (depots_found : Term.mapLookup entries (.atom "depots") = some depots)
    (distances_found : Term.mapLookup entries (.atom "distance_matrices") = some distances)
    (durations_found : Term.mapLookup entries (.atom "duration_matrices") = some durations)
    (distances_listed : Erlang.erlang.«is_list/1» distances = .ok Term.true)
    (durations_listed : Erlang.erlang.«is_list/1» durations = .ok Term.true)
    (checked : Elixir.ExVrp.Model.«validate_matrix_dimensions/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors (.map entries) = .ok .nil) :
    (distances = .nil ∧ durations = .nil) ∨
      ∃ size : Int, Elixir.ExVrp.Model.«num_locations/1» (.map entries) = .ok (.integer size) ∧
        AllElems (Square n size) distances ∧ AllElems (Square n size) durations := by
  unfold Elixir.ExVrp.Model.«validate_matrix_dimensions/2» at checked
  simp only [getMapKeys_two distances_found durations_found,
    getMapKeys_four clients_found depots_found distances_found durations_found] at checked
  split at checked
  · rename_i empty
    simp at empty
    exact .inl empty
  · obtain ⟨first, depots_counted, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨count, clients_counted, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ depots_counted
    obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ clients_counted
    obtain ⟨_, summed, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    simp at summed
    subst summed
    obtain ⟨_, distances_checked, durations_checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    obtain rfl := validate_matrices_keeps _ _ _ _ _ _ durations_checked rfl
    exact .inr ⟨_, num_locations_of struct clients_found depots_found depots_counted clients_counted,
      matrices_checked distances_listed distances_checked, matrices_checked durations_listed durations_checked⟩

/-- A validated model's distance and duration lookups, as `fields_listed` finds them. -/
theorem matrices_found {n : Nat} {model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table n)
      model = .ok .nil) :
    ∃ entries clients depots distances durations, model = .map entries ∧
      Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.Model") ∧
      Term.mapLookup entries (.atom "clients") = some clients ∧
      Term.mapLookup entries (.atom "depots") = some depots ∧
      Term.mapLookup entries (.atom "distance_matrices") = some distances ∧
      Term.mapLookup entries (.atom "duration_matrices") = some durations ∧
      Erlang.erlang.«is_list/1» distances = .ok Term.true ∧
      Erlang.erlang.«is_list/1» durations = .ok Term.true := by
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons structured
  have struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.Model") := by
    rw [Term.getMapKeys_single] at structured
    cases found : Term.mapLookup entries (.atom "__struct__") <;> simp_all
  have all := fields_listed listed
  simp only [AllElems] at all
  obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _, _, _, _,
    ⟨distances, distances_found, distances_listed⟩, ⟨durations, durations_found, durations_listed⟩, _⟩ := all
  exact ⟨entries, clients, depots, distances, durations, rfl, struct, clients_found, depots_found,
    distances_found, durations_found, distances_listed, durations_listed⟩

theorem dimensions_step {n : Nat} {errors model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (checked : Elixir.ExVrp.Model.«validate_matrix_dimensions/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok .nil) :
    «matrices_square?/1» model = .ok Term.true := by
  obtain ⟨entries, clients, depots, distances, durations, rfl, struct, clients_found, depots_found,
    distances_found, durations_found, distances_listed, durations_listed⟩ := matrices_found structured listed
  unfold «matrices_square?/1»
  simp only [getMapKeys_three struct distances_found durations_found]
  rcases dimensions_checked struct clients_found depots_found distances_found durations_found
    distances_listed durations_listed checked with ⟨rfl, rfl⟩ | ⟨size, located, distances_square, durations_square⟩
  · simp
  · split
    · simp
    · simp [located, squares_of distances distances_square, squares_of durations durations_square]

/-- Every element `Enum.filter/2` keeps satisfies `q` only if every element the function accepts
does. -/
theorem filter_list_of {d : Dispatcher} {function : Term} {q : Term → Prop} :
    (list result : Term) → Elixir.Enum.«filter_list/2» d list function = .ok result → AllElems q result →
      AllElems (fun element => (∃ verdict, d.pure function #[element] = .ok verdict ∧ Truthy verdict) → q element)
        list
  | .nil, _, _, _ => trivial
  | .cons head tail, result, returned, held => by
    unfold Elixir.Enum.«filter_list/2» at returned
    obtain ⟨verdict, called, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp only [Lynx.Except.guard_ok] at returned
    split at returned
    · rename_i rejected
      refine ⟨fun ⟨other, called', truthy⟩ => ?_, filter_list_of tail result returned held⟩
      rw [called] at called'
      cases called'
      exact absurd rejected (truthy_not_member truthy)
    · obtain ⟨rest, rest_ok, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      simp at returned
      subst returned
      exact ⟨fun _ => held.1, filter_list_of tail rest rest_ok held.2⟩
  | .integer _, _, returned, _ | .float _, _, returned, _ | .atom _, _, returned, _
  | .reference _, _, returned, _ | .function .., _, returned, _ | .pid _, _, returned, _
  | .tuple _, _, returned, _ | .map _, _, returned, _ | .bitstring .., _, returned, _ => by
    simp [Elixir.Enum.«filter_list/2»] at returned

/-- Rows whose indexed cells the zero diagonal check accepts are zero on the diagonal from the
offset on. -/
theorem diagonal_of {depth : Nat} :
    (rows : Term) → (offset : Int) → (indexed : Term) →
      Elixir.Enum.«with_index_list/2» rows (.integer offset) = .ok indexed →
      AllElems (fun element => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table (depth + 1)).pure
        (.function false "Elixir.ExVrp.Matrix" "-zero_diagonal?/1-fun-1-" 1 #[]) #[element] = .ok verdict ∧
          Truthy verdict) indexed →
      «diagonal_zero?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) rows (.integer offset) = .ok Term.true
  | .nil, _, _, _, _ => by simp [«diagonal_zero?/2»]
  | .cons row rest, offset, _, returned, held => by
    unfold Elixir.Enum.«with_index_list/2» at returned
    obtain ⟨next, nexted, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp at nexted
    subst nexted
    obtain ⟨others, others_ok, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp at returned
    subst returned
    obtain ⟨⟨verdict, checked, truthy⟩, held⟩ := held
    simp only [Erlang.program.«Elixir.ExVrp.Matrix:-zero_diagonal?/1-fun-1-/1».pure,
      Elixir.ExVrp.Matrix.«-zero_diagonal?/1-fun-1-/1»] at checked
    obtain ⟨cell, celled, compared⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    have rest_zero := diagonal_of rest (offset + 1) others others_ok held
    simp [«diagonal_zero?/2», celled, equal_truthy compared truthy, rest_zero]
  | .integer _, _, _, returned, _ | .float _, _, _, returned, _ | .atom _, _, _, returned, _
  | .reference _, _, _, returned, _ | .function .., _, _, returned, _ | .pid _, _, _, returned, _
  | .tuple _, _, _, returned, _ | .map _, _, _, returned, _ | .bitstring .., _, _, returned, _ => by
    simp [Elixir.Enum.«with_index_list/2»] at returned

/-- A list matrix `Matrix.zero_diagonal?/1` accepts is zero on its diagonal. -/
theorem zero_diagonal_of {depth : Nat} {matrix verdict : Term}
    (listed : Erlang.erlang.«is_list/1» matrix = .ok Term.true)
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)).pure
      (.function true "Elixir.ExVrp.Matrix" "zero_diagonal?" 1 #[]) #[matrix] = .ok verdict)
    (truthy : Truthy verdict) :
    «diagonal_zero?/2» (Dispatcher.ofTable Erlang.program.fun_table depth) matrix (.integer 0) = .ok Term.true := by
  simp only [Erlang.program.«Elixir.ExVrp.Matrix:zero_diagonal?/1».pure,
    Elixir.ExVrp.Model.«Elixir.ExVrp.Matrix:zero_diagonal?/1»] at checked
  unfold Elixir.ExVrp.Matrix.«zero_diagonal?/1» at checked
  split at checked
  · simp [Erlang.erlang.«is_list/1»] at listed
  · simp only [listed, Lynx.Except.guard_ok] at checked
    obtain ⟨indexed, indexed_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
    simp only [pure_bind] at checked
    unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
    simp only [listed, Erlang.erlang.«is_integer/1»] at indexed_ok
    simp at indexed_ok
    obtain ⟨indexed_listed, -⟩ := with_index_list_int (p := fun _ => True) _ _ _ indexed_ok
    exact diagonal_of matrix 0 indexed indexed_ok (all_true checked (truthy_not_member truthy) indexed_listed)

theorem filter_list_listed {d : Dispatcher} {function : Term} :
    (list result : Term) → Elixir.Enum.«filter_list/2» d list function = .ok result →
      Erlang.erlang.«is_list/1» result = .ok Term.true
  | .nil, result, returned => by
    simp [Elixir.Enum.«filter_list/2»] at returned
    simp [← returned, Erlang.erlang.«is_list/1»]
  | .cons head tail, result, returned => by
    unfold Elixir.Enum.«filter_list/2» at returned
    obtain ⟨verdict, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp only [Lynx.Except.guard_ok] at returned
    split at returned
    · exact filter_list_listed tail result returned
    · obtain ⟨rest, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
      simp at returned
      simp [← returned, Erlang.erlang.«is_list/1»]
  | .integer _, _, returned | .float _, _, returned | .atom _, _, returned
  | .reference _, _, returned | .function .., _, returned | .pid _, _, returned
  | .tuple _, _, returned | .map _, _, returned | .bitstring .., _, returned => by
    simp [Elixir.Enum.«filter_list/2»] at returned

/-- The diagonal check finding no fault says every matrix it finds square has a zero diagonal. -/
theorem diagonal_checked {depth : Nat} {errors matrices name : Term} {size : Int}
    (listed : Erlang.erlang.«is_list/1» matrices = .ok Term.true)
    (checked : Elixir.ExVrp.Model.«check_diagonal/4» (Dispatcher.ofTable Erlang.program.fun_table (depth + 2))
      errors matrices (.integer size) name = .ok .nil) :
    AllElems (fun matrix => Square (depth + 1) size matrix →
      ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)).pure
        (.function true "Elixir.ExVrp.Matrix" "zero_diagonal?" 1 #[]) #[matrix] = .ok verdict ∧
          Truthy verdict) matrices := by
  unfold Elixir.ExVrp.Model.«check_diagonal/4» at checked
  simp only [pure_bind] at checked
  obtain ⟨filtered, filtered_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  obtain ⟨verdict, judged, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  simp only [Lynx.Except.guard_ok] at checked
  split at checked
  · iterate 2 (obtain ⟨_, _, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked)
    simp at checked
  · rename_i accepted
    unfold Elixir.Enum.«filter/2» at filtered_ok
    simp only [listed, Lynx.Except.guard_ok] at filtered_ok
    have zero := all_true judged accepted (filter_list_listed _ _ filtered_ok)
    refine allElems_mono ?_ (filter_list_of _ _ filtered_ok zero)
    intro matrix implied ⟨square, squared, truthy⟩
    refine implied ⟨square, ?_, truthy⟩
    simp only [Erlang.program.«Elixir.ExVrp.Model:-check_diagonal/4-fun-0-/1».pure,
      Elixir.ExVrp.Model.«-check_diagonal/4-fun-0-/2»]
    exact squared

theorem diagonals_zero_of {depth : Nat} :
    (matrices : Term) →
      AllElems (fun matrix => ∃ verdict, (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)).pure
        (.function true "Elixir.ExVrp.Matrix" "zero_diagonal?" 1 #[]) #[matrix] = .ok verdict ∧
          Truthy verdict) matrices →
      «diagonals_zero?/1» (Dispatcher.ofTable Erlang.program.fun_table depth) matrices = .ok Term.true
  | .nil, _ => by simp [«diagonals_zero?/1»]
  | .cons matrix rest, ⟨⟨verdict, checked, truthy⟩, others⟩ => by
    have rest_zero := diagonals_zero_of rest others
    unfold «diagonals_zero?/1»
    simp only []
    by_cases proper : Erlang.erlang.«is_list/1» matrix = .ok Term.true
    · simp [proper, zero_diagonal_of proper checked truthy, rest_zero]
    · cases matrix <;> simp_all [Erlang.erlang.«is_list/1»]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem diagonals_step {depth : Nat} {errors model : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (depth + 2))
      model = .ok .nil)
    (dimensioned : Elixir.ExVrp.Model.«validate_matrix_dimensions/2»
      (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)) errors model = .ok .nil)
    (checked : Elixir.ExVrp.Model.«validate_matrix_diagonals/2»
      (Dispatcher.ofTable Erlang.program.fun_table (depth + 2)) .nil model = .ok .nil) :
    «list_diagonals_zero?/1» (Dispatcher.ofTable Erlang.program.fun_table depth) model = .ok Term.true := by
  obtain ⟨entries, clients, depots, distances, durations, rfl, struct, clients_found, depots_found,
    distances_found, durations_found, distances_listed, durations_listed⟩ := matrices_found structured listed
  unfold «list_diagonals_zero?/1»
  simp only [getMapKeys_three struct distances_found durations_found]
  rcases dimensions_checked struct clients_found depots_found distances_found durations_found
    distances_listed durations_listed dimensioned with ⟨rfl, rfl⟩ | ⟨size, located, distances_square, durations_square⟩
  · simp [«diagonals_zero?/1»]
  · unfold Elixir.ExVrp.Model.«validate_matrix_diagonals/2» at checked
    simp only [getMapKeys_two distances_found durations_found] at checked
    split at checked
    · rename_i empty
      simp at empty
      obtain ⟨rfl, rfl⟩ := empty
      simp [«diagonals_zero?/1»]
    · obtain ⟨_, sized, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      rw [located] at sized
      cases sized
      obtain ⟨_, distances_checked, durations_checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
      obtain rfl := check_diagonal_keeps _ _ _ _ _ _ durations_checked rfl
      have distances_zero := diagonals_zero_of distances
        (allElems_imp distances_square (diagonal_checked distances_listed distances_checked))
      have durations_zero := diagonals_zero_of durations
        (allElems_imp durations_square (diagonal_checked durations_listed durations_checked))
      simp [distances_zero, durations_zero]

end Elixir.ExVrp.ModelNativeLawsTest
