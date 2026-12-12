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

/-- `c` is one of the clients of the group `g`. -/
def ClientOf (c g : Term) : Prop :=
  ∃ entries : List (Term × Term), ∃ cs : List Term, g = .map entries ∧
    Term.mapLookup entries (.atom "clients") = some (Term.list cs) ∧ c ∈ cs

/-- One of the groups has a client exactly equal to `c`. -/
def Covers (rs : List Term) (c : Term) : Prop :=
  ∃ r ∈ rs, ∃ x, ClientOf x r ∧ Term.compareExact (Term.fuel x c) x c = .eq

/-- Every client of the group `g` is exactly equal to a client of one of the groups. -/
def Within (rs : List Term) (g : Term) : Prop := ∀ c, ClientOf c g → Covers rs c

theorem within_self {rs : List Term} {r : Term} (mem : r ∈ rs) : Within rs r :=
  fun c client => ⟨r, mem, c, client, Term.compareExact_self c⟩

theorem within_trans {rs ss : List Term} {g : Term} (first : Within rs g) (second : ∀ r ∈ rs, Within ss r) :
    Within ss g := fun c client => by
  obtain ⟨r, mem, x, x_client, same⟩ := first c client
  obtain ⟨s, s_mem, y, y_client, y_same⟩ := second r mem x x_client
  exact ⟨s, s_mem, y, y_client, Term.compareExact_eq_trans y_same same⟩

theorem mem_of_client {entries : List (Term × Term)} {cs : List Term} {c : Term}
    (clients : Term.mapLookup entries (.atom "clients") = some (Term.list cs)) (client : ClientOf c (.map entries)) :
    c ∈ cs := by
  obtain ⟨entries', cs', same, clients', member⟩ := client
  injection same with same
  subst same
  rw [clients] at clients'
  obtain rfl := list_inj (Option.some.inj clients')
  exact member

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

/-- `place_merged/3`'s function reads the clients of a group paired with its position. -/
theorem clients_fun (m : Nat) {entries : List (Term × Term)} {v : Term} (i : Int)
    (clients : Term.mapLookup entries (.atom "clients") = some v) :
    (Dispatcher.ofTable Erlang.program.fun_table m).pure
      (.function false "Elixir.ExVrp.SameVehicleGroup" "-place_merged/3-fun-0-" 1 #[])
      #[.tuple #[.map entries, .integer i]] = .ok v := by
  simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-place_merged/3-fun-0-/1».pure,
    Elixir.ExVrp.SameVehicleGroup.«-place_merged/3-fun-0-/1», Term.getMapKeys_single, clients]

/-- `place_merged/3` puts only the groups apart and one merged group of clients `U` holds for, keeps every group
apart, and every client of the group and of the linked groups. -/
theorem place_ok (m : Nat) {U : Term → Prop} {group : Term} (grouped : Group U group) (apart : List Term)
    (apart_groups : ∀ a ∈ apart, Group U a) :
    (linked : List Term) → (∀ t ∈ linked, Indexed U t) →
      ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«place_merged/3» (Dispatcher.ofTable Erlang.program.fun_table m)
        (Term.list apart) (Term.list linked) group = .ok (Term.list rs) ∧ (∀ r ∈ rs, Group U r) ∧
        (∀ a ∈ apart, a ∈ rs) ∧ Within rs group ∧
        (∀ g : Term, ∀ i : Int, .tuple #[g, .integer i] ∈ linked → Within rs g) ∧ rs.length = apart.length + 1
  | [], _ => by
    refine ⟨apart ++ [group], by
      simpa [Elixir.ExVrp.SameVehicleGroup.«place_merged/3»] using Erlang.erlang.«++/2_lists» apart [group], ?_,
      fun a mem => List.mem_append_left _ mem, within_self (by simp), by simp, by simp⟩
    intro r mem
    rcases List.mem_append.1 mem with mem | mem
    · exact apart_groups r mem
    · simp at mem
      exact mem ▸ grouped
  | t :: rest, indexed => by
    obtain ⟨first, position, natural, rfl, entries, cs, rfl, struct, clients, held⟩ := indexed t (by simp)
    obtain ⟨others, gcs, rfl, group_struct, group_clients, group_held⟩ := grouped
    obtain ⟨joined, joined_ok, joined_held, joined_back⟩ :=
      flat_map_ok (d := Dispatcher.ofTable Erlang.program.fun_table m)
        (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-place_merged/3-fun-0-" 1 #[]) (p := Indexed U)
        (q := U) (fun x ⟨g, i, _, same, ge, gcs', g_map, _, g_clients, g_held⟩ => ⟨gcs', by
          subst same g_map
          exact clients_fun m i g_clients, g_held⟩)
        (.tuple #[.map entries, .integer position] :: rest) indexed
    obtain ⟨unique, unique_ok, unique_held, unique_back⟩ :=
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
    obtain ⟨rs, inserted, inserted_held, merged_mem, apart_mem, len⟩ :=
      insert_at_ok (.map (Term.mapPut (.atom "clients") (Term.list unique) entries)) apart natural
    have covered : ∀ c, c ∈ joined ++ gcs → Covers rs c := fun c mem => by
      rcases unique_back c mem with ⟨w, w_mem, same⟩ | seen
      · exact ⟨_, merged_mem, w, ⟨_, unique, rfl, by simp [Term.mapLookup_mapPut], w_mem⟩, same⟩
      · simp [Term.getMapKeys_single, Term.mapLookup] at seen
    refine ⟨rs, ?_, ?_, apart_mem, fun c client => covered c (List.mem_append_right _
      (mem_of_client group_clients client)), fun g i mem c client => ?_, len⟩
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
    · obtain ⟨ge, gcs', rfl, g_clients, member⟩ := client
      exact covered c (List.mem_append_left _ (joined_back _ mem gcs' (clients_fun m i g_clients) c member))

/-- `merge_into/3` keeps the accumulated groups groups of clients `U` holds for, makes at most one more, and
keeps every client of them and of the group. -/
theorem merge_into_ok (n : Nat) {U : Term → Prop} {group linking : Term} (grouped : Group U group)
    (linked : Linking linking) (acc : List Term) (each : ∀ g ∈ acc, Group U g) :
    ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«merge_into/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 3))
      group (Term.list acc) linking = .ok (Term.list rs) ∧ (∀ r ∈ rs, Group U r) ∧ (∀ g ∈ acc, Within rs g) ∧
      Within rs group ∧ rs.length ≤ acc.length + 1 := by
  obtain ⟨ys, ys_ok, ys_each, ys_every, ys_len⟩ := with_index_ok acc 0
  have ys_indexed : ∀ y ∈ ys, Indexed U y := fun y mem => by
    obtain ⟨g, member, i, natural, rfl⟩ := ys_each y mem
    exact ⟨g, i, natural, rfl, each g member⟩
  obtain ⟨ls, rs, split_ok, ls_indexed, rs_indexed, split_cover, split_len⟩ :=
    split_foldl_ok (n := n + 2)
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-0-" 1 #[group, linking])
      (p := Indexed U) (fun t ⟨g, i, _, same, g_group⟩ => by
        subst same
        obtain ⟨v, called⟩ := linked_total n g_group grouped linked
        exact ⟨v, by simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_into/3-fun-0-/1».pure,
          Elixir.ExVrp.SameVehicleGroup.«-merge_into/3-fun-0-/3», called]⟩)
      ys ys_indexed [] [] (by simp) (by simp)
  obtain ⟨apart, apart_ok, apart_back, apart_forth, apart_len⟩ :=
    map_ok (d := Dispatcher.ofTable Erlang.program.fun_table (n + 3))
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-1-" 1 #[]) (p := Indexed U)
      (q := fun t g => (∃ i : Int, t = .tuple #[g, .integer i]) ∧ Group U g) (by simp [Erlang.erlang.«is_function/2»])
      (fun t ⟨g, i, _, same, g_group⟩ => ⟨g, by
        subst same
        simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_into/3-fun-1-/1».pure,
          Elixir.ExVrp.SameVehicleGroup.«-merge_into/3-fun-1-/1», Erlang.erlang.«element/2»], ⟨i, same⟩, g_group⟩)
      rs.reverse (fun t mem => rs_indexed t (by simpa using mem))
  have apart_groups : ∀ a ∈ apart, Group U a := fun a mem => by
    obtain ⟨_, _, _, a_group⟩ := apart_back a mem
    exact a_group
  obtain ⟨placed, placed_ok, placed_groups, placed_apart, placed_group, placed_linked, placed_len⟩ :=
    place_ok (n + 3) grouped apart apart_groups ls.reverse (fun t mem => ls_indexed t (by simpa using mem))
  refine ⟨placed, ?_, placed_groups, fun g mem => ?_, placed_group, ?_⟩
  · simp [Elixir.ExVrp.SameVehicleGroup.«merge_into/3», Elixir.Enum.«with_index/1», Elixir.Enum.«with_index/2»,
      ys_ok, Elixir.Enum.«split_with/2», split_ok, reverse_list, Elixir.Enum.«map/2», apart_ok, placed_ok]
  · obtain ⟨i, in_ys⟩ := ys_every g mem
    rcases split_cover _ (.inl in_ys) with in_ls | in_rs
    · exact placed_linked g i (by simpa using in_ls)
    · obtain ⟨y, y_mem, ⟨i', same⟩, -⟩ := apart_forth _ (by simpa using in_rs)
      simp at same
      obtain ⟨rfl, -⟩ := same
      exact within_self (placed_apart _ y_mem)
  · rw [placed_len, apart_len, List.length_reverse]
    simp at split_len
    omega

/-- `merge_through/2` returns groups of clients `U` holds for, from groups of them, never more groups than it was
given, and keeps every client of them. -/
theorem merge_through_ok (n : Nat) {U : Term → Prop} {linking : Term} (linked : Linking linking) (gs : List Term)
    (each : ∀ g ∈ gs, Group U g) :
    ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«merge_through/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 4)) (Term.list gs) linking = .ok (Term.list rs) ∧
        (∀ r ∈ rs, Group U r) ∧ (∀ g ∈ gs, Within rs g) ∧ rs.length ≤ gs.length := by
  obtain ⟨result, result_ok, rs, rfl, rs_groups, rs_within, rs_len⟩ :=
    reduce_ok (d := Dispatcher.ofTable Erlang.program.fun_table (n + 4))
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_through/2-fun-0-" 2 #[linking])
      (p := Group U) (inv := fun done acc => ∃ rs : List Term, acc = Term.list rs ∧ (∀ r ∈ rs, Group U r) ∧
        (∀ g ∈ done, Within rs g) ∧ rs.length ≤ done.length)
      (by simp [Erlang.erlang.«is_function/2»]) (fun x acc done grouped ⟨rs, same, held, within, len⟩ => by
        subst same
        obtain ⟨merged, merged_ok, merged_groups, merged_acc, merged_group, merged_len⟩ :=
          merge_into_ok n grouped linked rs held
        refine ⟨_, by simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_through/2-fun-0-/2».pure,
          Elixir.ExVrp.SameVehicleGroup.«-merge_through/2-fun-0-/3», merged_ok], merged, rfl, merged_groups,
          fun g mem => ?_, by simp; omega⟩
        rcases List.mem_cons.1 mem with rfl | mem
        · exact merged_group
        · exact within_trans (within g mem) merged_acc)
      gs each [] .nil ⟨[], rfl, by simp, by simp, by simp⟩
  exact ⟨rs, by simp [Elixir.ExVrp.SameVehicleGroup.«merge_through/2», Elixir.Enum.«reduce/3», result_ok],
    rs_groups, fun g mem => rs_within g (by simpa using mem), by simpa using rs_len⟩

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

/-- A client exactly equal to a client of one of the groups is grouped. -/
theorem grouped_of {c : Term} : (l : List Term) → (∀ g ∈ l, ∃ cs : List Term,
      Term.getMapKeys [.atom "__struct__", .atom "clients"] g = [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs]) →
    (∃ g ∈ l, ∃ cs : List Term, Term.getMapKeys [.atom "__struct__", .atom "clients"] g =
      [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs] ∧ ∃ x ∈ cs, Term.compareExact (Term.fuel x c) x c = .eq) →
    «grouped?/2» c (Term.list l) = .ok Term.true
  | [], _, ⟨_, mem, _⟩ => absurd mem (by simp)
  | h :: rest, formed, ⟨g, mem, cs, keys, x, member, same⟩ => by
    obtain ⟨hcs, head_keys⟩ := formed h (by simp)
    by_cases found : ∃ x ∈ hcs, Term.compareExact (Term.fuel x c) x c = .eq
    · simp [«grouped?/2», head_keys, found]
    · have later : g ∈ rest := by
        rcases List.mem_cons.1 mem with rfl | later
        · rw [head_keys] at keys
          simp only [List.cons.injEq, and_true, true_and] at keys
          obtain rfl := list_inj keys
          exact absurd ⟨x, member, same⟩ found
        · exact later
      have rest_ok := grouped_of rest (fun g mem => formed g (by simp [mem])) ⟨g, later, cs, keys, x, member, same⟩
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

/-- Every client of the given groups is grouped in the groups `rs` if each lies within them. -/
theorem kept_of {U : Term → Prop} (l : List Term) (formed : ∀ g ∈ l, ∃ cs : List Term,
      Term.getMapKeys [.atom "__struct__", .atom "clients"] g = [.atom "Elixir.ExVrp.SameVehicleGroup", Term.list cs])
    (rs : List Term) (groups : ∀ r ∈ rs, Group U r) (within : ∀ g ∈ l, Within rs g) :
    «clients_within?/2» (Term.list l) (Term.list rs) = .ok Term.true :=
  within_of l (fun g mem => by
    obtain ⟨cs, keys⟩ := formed g mem
    refine group_of_keys keys (fun c member => grouped_of rs (fun r r_mem => ?_) ?_)
    · obtain ⟨entries, rcs, rfl, struct, clients, -⟩ := groups r r_mem
      exact ⟨rcs, keys_of_group struct clients⟩
    · obtain ⟨entries, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
      obtain ⟨r, r_mem, x, ⟨re, rcs, rfl, r_clients, x_mem⟩, same⟩ :=
        within _ mem c ⟨entries, cs, rfl, found (.atom "clients", Term.list cs) (by simp), member⟩
      obtain ⟨re', rcs', same_r, struct, -, -⟩ := groups _ r_mem
      injection same_r with same_r
      subst same_r
      exact ⟨_, r_mem, rcs, keys_of_group struct r_clients, x, x_mem, same⟩)

end Elixir.ExVrp.SameVehicleGroupLawsTest
