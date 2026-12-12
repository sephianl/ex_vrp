module

public import Elixir.ExVrp.SameVehicleGroupLawsTest
public import Erlang.program
public import ListLemmas

@[expose] public section

namespace Elixir.ExVrp.SameVehicleGroupLawsTest

open Lynx

/-- A same-vehicle group whose clients `U` holds for. -/
def Group (U : Term → Prop) (g : Term) : Prop :=
  ∃ entries : List (Term × Term), ∃ cs : List Term, g = .map entries ∧
    Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.SameVehicleGroup") ∧
    Term.mapLookup entries (.atom "clients") = some (Term.list cs) ∧ ∀ c ∈ cs, U c

/-- A `MapSet` whose map is a map. -/
def Linking (l : Term) : Prop :=
  ∃ entries : List (Term × Term),
    Term.getMapKeys [.atom "__struct__", .atom "map"] l = [.atom "Elixir.MapSet", .map entries]

theorem group_of_keys {U : Term → Prop} {g : Term} {cs : List Term}
    (keys : Term.getMapKeys [.atom "__struct__", .atom "clients"] g =
      [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs]) (held : ∀ c ∈ cs, U c) : Group U g := by
  obtain ⟨entries, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
  exact ⟨entries, cs, rfl, found (.atom "__struct__", .atom "Elixir.ExVrp.SameVehicleGroup") (by simp),
    found (.atom "clients", Term.list cs) (by simp), held⟩

theorem keys_of_group {entries : List (Term × Term)} {cs : List Term}
    (struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.SameVehicleGroup"))
    (clients : Term.mapLookup entries (.atom "clients") = some (Term.list cs)) :
    Term.getMapKeys [.atom "__struct__", .atom "clients"] (.map entries) =
      [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs] := by
  simp [Term.getMapKeys_map, struct, clients]

/-- `Enum.any?/2`'s list loop returns whenever the function does. -/
theorem any_total {d : Dispatcher} {f : Term} :
    (xs : List Term) → (∀ x ∈ xs, ∃ v, d.pure f #[x] = .ok v) →
      ∃ r, Elixir.Enum.«predicate_list/3» d (Term.list xs) (.atom "false") f = .ok r
  | [], _ => ⟨.atom "false", by simp [Elixir.Enum.«predicate_list/3»]⟩
  | x :: xs, total => by
    obtain ⟨v, called⟩ := total x (by simp)
    obtain ⟨r, returned⟩ := any_total xs (fun y mem => total y (by simp [mem]))
    unfold Elixir.Enum.«predicate_list/3»
    by_cases falsy : Term.isMember v [.atom "false", .atom "nil"] = .atom "true"
    · exact ⟨r, by simp only [called, Lynx.Except.guard_ok, bind, Except.bind]; simpa [falsy,
        Erlang.erlang.«==/2»] using returned⟩
    · exact ⟨.atom "true", by simp only [called, Lynx.Except.guard_ok, bind, Except.bind]; simp [Erlang.erlang.«==/2»,
        Erlang.erlang.«not/1»]⟩

theorem linked_total (n : Nat) {U V : Term → Prop} {earlier group linking : Term} (first : Group U earlier)
    (second : Group V group) (linked : Linking linking) :
    ∃ v, Elixir.ExVrp.SameVehicleGroup.«linked?/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) earlier
      group linking = .ok v := by
  obtain ⟨entries, cs, rfl, struct, clients, -⟩ := first
  obtain ⟨others, os, rfl, other_struct, other_clients, -⟩ := second
  obtain ⟨set, set_keys⟩ := linked
  obtain ⟨r, returned⟩ := any_total (d := Dispatcher.ofTable Erlang.program.fun_table (n + 1))
    (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-linked?/3-fun-0-" 1 #[linking, Term.list os]) cs
    (fun c _ => by
      simp only [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-linked?/3-fun-0-/1».pure,
        Elixir.ExVrp.SameVehicleGroup.«-linked?/3-fun-0-/3»]
      simp [Elixir.Enum.«__in__/2», Elixir.MapSet.«member?/2», set_keys, Erlang.sets.«is_element/2»]
      split <;> simp)
  refine ⟨r, ?_⟩
  unfold Elixir.ExVrp.SameVehicleGroup.«linked?/3»
  simp [keys_of_group struct clients, keys_of_group other_struct other_clients, Elixir.Enum.«any?/2», returned]

/-- An element of `Enum.with_index/1` of groups: a group and its natural position. -/
def Indexed (U : Term → Prop) (t : Term) : Prop :=
  ∃ g : Term, ∃ i : Int, 0 ≤ i ∧ t = .tuple #[g, .integer i] ∧ Group U g

/-- `place_merged/3` puts only the groups apart and one merged group of clients `U` holds for. -/
theorem place_ok (m : Nat) {U : Term → Prop} {group : Term} (grouped : Group U group) (apart : List Term)
    (apart_groups : ∀ a ∈ apart, Group U a) :
    (linked : List Term) → (∀ t ∈ linked, Indexed U t) →
      ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«place_merged/3» (Dispatcher.ofTable Erlang.program.fun_table m)
        (Term.list apart) (Term.list linked) group = .ok (Term.list rs) ∧ ∀ r ∈ rs, Group U r
  | [], _ => by
    refine ⟨apart ++ [group], by
      simpa [Elixir.ExVrp.SameVehicleGroup.«place_merged/3»] using Erlang.erlang.«++/2_lists» apart [group], ?_⟩
    intro r mem
    rcases List.mem_append.1 mem with mem | mem
    · exact apart_groups r mem
    · simp at mem
      exact mem ▸ grouped
  | t :: rest, indexed => by
    obtain ⟨first, position, natural, rfl, entries, cs, rfl, struct, clients, held⟩ := indexed t (by simp)
    obtain ⟨others, gcs, rfl, group_struct, group_clients, group_held⟩ := grouped
    obtain ⟨joined, joined_ok, joined_held⟩ :=
      flat_map_ok (d := Dispatcher.ofTable Erlang.program.fun_table m)
        (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-place_merged/3-fun-0-" 1 #[]) (p := Indexed U)
        (q := U) (fun x ⟨g, i, _, same, ge, gcs', g_map, _, g_clients, g_held⟩ => ⟨gcs', by
          subst same g_map
          simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-place_merged/3-fun-0-/1».pure,
            Elixir.ExVrp.SameVehicleGroup.«-place_merged/3-fun-0-/1», Term.getMapKeys_single, g_clients],
          g_held⟩)
        (.tuple #[.map entries, .integer position] :: rest) indexed
    obtain ⟨unique, unique_ok, unique_held⟩ :=
      uniq_ok (d := Dispatcher.ofTable Erlang.program.fun_table m)
        (f := .function false "Elixir.Enum" "-uniq/1-fun-0-" 1 #[]) (q := U)
        (fun x => by simp [Erlang.program.«Elixir.Enum:-uniq/1-fun-0-/1».pure, Elixir.Enum.«-uniq/1-fun-0-/1»])
        (joined ++ gcs) (fun c mem => by
          rcases List.mem_append.1 mem with mem | mem
          · exact joined_held c mem
          · exact group_held c mem) []
    have found : (entries.find? fun entry =>
        Term.equalExact (Term.fuel (.atom "clients") entry.1) (.atom "clients") entry.1).isSome := by
      have lookup := clients
      unfold Term.mapLookup at lookup
      cases search : entries.find? fun entry =>
          Term.equalExact (Term.fuel (.atom "clients") entry.1) (.atom "clients") entry.1 with
      | none =>
        rw [search] at lookup
        simp at lookup
      | some e => simp
    obtain ⟨rs, inserted, inserted_held⟩ :=
      insert_at_ok (.map (Term.mapPut (.atom "clients") (Term.list unique) entries)) apart natural
    refine ⟨rs, ?_, ?_⟩
    · simp only [Elixir.ExVrp.SameVehicleGroup.«place_merged/3», keys_of_group group_struct group_clients]
      simp [Elixir.Enum.«flat_map/2», joined_ok, Elixir.Enum.«uniq/1», Elixir.Enum.«uniq_by/2», unique_ok,
        Erlang.maps.«update/3»]
      split
      · exact inserted
      · contradiction
    · intro r mem
      rcases inserted_held r mem with mem | rfl
      · exact apart_groups r mem
      · exact ⟨_, unique, rfl, by simp [Term.mapLookup_mapPut, struct], by simp [Term.mapLookup_mapPut],
          unique_held⟩

/-- `merge_into/3` keeps the accumulated groups groups of clients `U` holds for. -/
theorem merge_into_ok (n : Nat) {U : Term → Prop} {group linking : Term} (grouped : Group U group)
    (linked : Linking linking) (acc : List Term) (each : ∀ g ∈ acc, Group U g) :
    ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«merge_into/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 3))
      group (Term.list acc) linking = .ok (Term.list rs) ∧ ∀ r ∈ rs, Group U r := by
  obtain ⟨ys, ys_ok, ys_each⟩ := with_index_ok acc 0
  have ys_indexed : ∀ y ∈ ys, Indexed U y := fun y mem => by
    obtain ⟨g, member, i, natural, rfl⟩ := ys_each y mem
    exact ⟨g, i, natural, rfl, each g member⟩
  obtain ⟨ls, rs, split_ok, ls_indexed, rs_indexed⟩ :=
    split_foldl_ok (n := n + 2)
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-0-" 1 #[group, linking])
      (p := Indexed U) (fun t ⟨g, i, _, same, g_group⟩ => by
        subst same
        obtain ⟨v, called⟩ := linked_total n g_group grouped linked
        exact ⟨v, by simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_into/3-fun-0-/1».pure,
          Elixir.ExVrp.SameVehicleGroup.«-merge_into/3-fun-0-/3», called]⟩)
      ys ys_indexed [] [] (by simp) (by simp)
  obtain ⟨apart, apart_ok, apart_groups⟩ :=
    map_ok (d := Dispatcher.ofTable Erlang.program.fun_table (n + 3))
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-1-" 1 #[]) (p := Indexed U)
      (q := Group U) (by simp [Erlang.erlang.«is_function/2»]) (fun t ⟨g, i, _, same, g_group⟩ => ⟨g, by
        subst same
        simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_into/3-fun-1-/1».pure,
          Elixir.ExVrp.SameVehicleGroup.«-merge_into/3-fun-1-/1», Erlang.erlang.«element/2»], g_group⟩)
      rs.reverse (fun t mem => rs_indexed t (by simpa using mem))
  obtain ⟨placed, placed_ok, placed_groups⟩ :=
    place_ok (n + 3) grouped apart apart_groups ls.reverse (fun t mem => ls_indexed t (by simpa using mem))
  refine ⟨placed, ?_, placed_groups⟩
  simp [Elixir.ExVrp.SameVehicleGroup.«merge_into/3», Elixir.Enum.«with_index/1», Elixir.Enum.«with_index/2»,
    ys_ok, Elixir.Enum.«split_with/2», split_ok, reverse_list, Elixir.Enum.«map/2», apart_ok, placed_ok]

/-- `merge_through/2` returns groups of clients `U` holds for, from groups of them. -/
theorem merge_through_ok (n : Nat) {U : Term → Prop} {linking : Term} (linked : Linking linking) (gs : List Term)
    (each : ∀ g ∈ gs, Group U g) :
    ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«merge_through/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 4)) (Term.list gs) linking = .ok (Term.list rs) ∧
        ∀ r ∈ rs, Group U r := by
  obtain ⟨result, result_ok, rs, rfl, rs_groups⟩ :=
    reduce_ok (d := Dispatcher.ofTable Erlang.program.fun_table (n + 4))
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_through/2-fun-0-" 2 #[linking])
      (p := Group U) (inv := fun acc => ∃ rs : List Term, acc = Term.list rs ∧ ∀ r ∈ rs, Group U r)
      (by simp [Erlang.erlang.«is_function/2»]) (fun x acc grouped ⟨rs, same, held⟩ => by
        subst same
        obtain ⟨merged, merged_ok, merged_groups⟩ := merge_into_ok n grouped linked rs held
        exact ⟨_, by simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_through/2-fun-0-/2».pure,
          Elixir.ExVrp.SameVehicleGroup.«-merge_through/2-fun-0-/3», merged_ok], merged, rfl, merged_groups⟩)
      gs each .nil ⟨[], rfl, by simp⟩
  exact ⟨rs, by simp [Elixir.ExVrp.SameVehicleGroup.«merge_through/2», Elixir.Enum.«reduce/3», result_ok],
    rs_groups⟩

theorem proper_of : (t : Term) → «proper?/1» t = .ok Term.true → ∃ l, t = Term.list l
  | .nil, _ => ⟨[], rfl⟩
  | .cons _ rest, h => by
    obtain ⟨l, rfl⟩ := proper_of rest (by simpa [«proper?/1»] using h)
    exact ⟨_ :: l, rfl⟩
  | .integer _, h | .float _, h | .atom _, h | .reference _, h | .function .., h | .pid _, h
  | .tuple _, h | .map _, h | .bitstring .., h => by simp [«proper?/1»] at h

/-- What `groups?/1` accepting says: a list of same-vehicle groups with lists of clients. -/
theorem groups_of : (t : Term) → «groups?/1» t = .ok Term.true →
    ∃ l : List Term, t = Term.list l ∧ ∀ g ∈ l, ∃ cs : List Term,
      Term.getMapKeys [.atom "__struct__", .atom "clients"] g = [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs]
  | .nil, _ => ⟨[], rfl, by simp⟩
  | .cons g rest, h => by
    unfold «groups?/1» at h
    simp only [] at h
    split at h
    · rename_i clients keys
      obtain ⟨listed, rest_ok⟩ := (Lynx.Except.andAlso_eq_true _ _ _).1 h
      obtain ⟨cs, rfl⟩ := proper_of clients listed
      obtain ⟨l, rfl, each⟩ := groups_of rest rest_ok
      exact ⟨g :: l, rfl, List.forall_mem_cons.2 ⟨⟨cs, keys⟩, each⟩⟩
    · simp at h
  | .integer _, h | .float _, h | .atom _, h | .reference _, h | .function .., h | .pid _, h
  | .tuple _, h | .map _, h | .bitstring .., h => by simp [«groups?/1»] at h

theorem linking_of {l : Term} (h : «linking?/1» l = .ok Term.true) : Linking l := by
  unfold «linking?/1» at h
  simp only [] at h
  split at h
  · rename_i entries keys
    exact ⟨entries, keys⟩
  · simp at h

theorem list_inj : {xs ys : List Term} → Term.list xs = Term.list ys → xs = ys
  | [], [], _ => rfl
  | _ :: _, _ :: _, same => by
    simp only [Term.cons.injEq] at same
    rw [same.1, list_inj same.2]
  | [], _ :: _, same | _ :: _, [], same => by simp at same

/-- A client of one of the groups is grouped. -/
theorem grouped_of {c : Term} : (l : List Term) → (∀ g ∈ l, ∃ cs : List Term,
      Term.getMapKeys [.atom "__struct__", .atom "clients"] g = [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs]) →
    (∃ g ∈ l, ∃ cs : List Term, Term.getMapKeys [.atom "__struct__", .atom "clients"] g =
      [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs] ∧ c ∈ cs) →
    «grouped?/2» c (Term.list l) = .ok Term.true
  | [], _, ⟨_, mem, _⟩ => absurd mem (by simp)
  | h :: rest, formed, ⟨g, mem, cs, keys, member⟩ => by
    obtain ⟨hcs, head_keys⟩ := formed h (by simp)
    by_cases found : ∃ x ∈ hcs, Term.compareExact (Term.fuel x c) x c = .eq
    · simp [«grouped?/2», head_keys, found]
    · have later : g ∈ rest := by
        rcases List.mem_cons.1 mem with rfl | later
        · rw [head_keys] at keys
          simp only [List.cons.injEq, and_true, true_and] at keys
          obtain rfl := list_inj keys
          exact absurd ⟨c, member, Term.compareExact_self c⟩ found
        · exact later
      have rest_ok := grouped_of rest (fun g mem => formed g (by simp [mem])) ⟨g, later, cs, keys, member⟩
      simp [«grouped?/2», head_keys, found, rest_ok]

theorem all_grouped_of {groups : Term} : (cs : List Term) → (∀ c ∈ cs, «grouped?/2» c groups = .ok Term.true) →
    «all_grouped?/2» (Term.list cs) groups = .ok Term.true
  | [], _ => by simp [«all_grouped?/2»]
  | c :: cs, each => by
    simp [«all_grouped?/2», each c (by simp), all_grouped_of cs (fun d mem => each d (by simp [mem]))]

theorem within_of {groups : Term} : (rs : List Term) →
    (∀ r ∈ rs, Group (fun c => «grouped?/2» c groups = .ok Term.true) r) →
    «clients_within?/2» (Term.list rs) groups = .ok Term.true
  | [], _ => by simp [«clients_within?/2»]
  | r :: rs, each => by
    obtain ⟨entries, cs, rfl, struct, clients, held⟩ := each r (by simp)
    simp [«clients_within?/2», keys_of_group struct clients, all_grouped_of cs held,
      within_of rs (fun r mem => each r (by simp [mem]))]

end Elixir.ExVrp.SameVehicleGroupLawsTest
