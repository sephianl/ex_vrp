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

/-- The group `a` has a client that the group `b` has too, exactly, and that the linking set holds. -/
def Shares (set : List (Term × Term)) (a b : Term) : Prop :=
  ∃ x y, ClientOf x a ∧ ClientOf y b ∧ Term.compareExact (Term.fuel y x) y x = .eq ∧ (Term.mapLookup set x).isSome

/-- No two of the groups share a client the linking set holds. -/
def Disjoint (set : List (Term × Term)) (rs : List Term) : Prop := rs.Pairwise fun a b => ¬ Shares set a b

theorem within_self {rs : List Term} {r : Term} (mem : r ∈ rs) : Within rs r :=
  fun c client => ⟨r, mem, c, client, Term.compareExact_self c⟩

theorem within_trans {rs ss : List Term} {g : Term} (first : Within rs g) (second : ∀ r ∈ rs, Within ss r) :
    Within ss g := fun c client => by
  obtain ⟨r, mem, x, x_client, same⟩ := first c client
  obtain ⟨s, s_mem, y, y_client, y_same⟩ := second r mem x x_client
  exact ⟨s, s_mem, y, y_client, Term.compareExact_eq_trans y_same same⟩

theorem shares_symm {set : List (Term × Term)} {a b : Term} : Shares set a b → Shares set b a
  | ⟨x, y, xa, yb, same, held⟩ =>
    ⟨y, x, yb, xa, Term.compareExact_eq_symm same, by rw [Term.mapLookup_congr same]; exact held⟩

theorem apart_symm {set : List (Term × Term)} {a b : Term} (apart : ¬ Shares set a b) : ¬ Shares set b a :=
  fun shared => apart (shares_symm shared)

theorem mem_of_client {entries : List (Term × Term)} {cs : List Term} {c : Term}
    (clients : Term.mapLookup entries (.atom "clients") = some (Term.list cs)) (client : ClientOf c (.map entries)) :
    c ∈ cs := by
  obtain ⟨entries', cs', same, clients', member⟩ := client
  injection same with same
  subst same
  rw [clients] at clients'
  obtain rfl := list_inj (Option.some.inj clients')
  exact member

theorem shares_of_clients {set entries others : List (Term × Term)} {cs os : List Term}
    (clients : Term.mapLookup entries (.atom "clients") = some (Term.list cs))
    (other_clients : Term.mapLookup others (.atom "clients") = some (Term.list os)) :
    Shares set (.map entries) (.map others) ↔
      ∃ c ∈ cs, (∃ y ∈ os, Term.compareExact (Term.fuel y c) y c = .eq) ∧ (Term.mapLookup set c).isSome := by
  constructor
  · rintro ⟨x, y, xa, yb, same, held⟩
    exact ⟨x, mem_of_client clients xa, ⟨y, mem_of_client other_clients yb, same⟩, held⟩
  · rintro ⟨c, member, ⟨y, other_member, same⟩, held⟩
    exact ⟨c, y, ⟨entries, cs, rfl, clients, member⟩, ⟨others, os, rfl, other_clients, other_member⟩, same, held⟩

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

/-- `Enum.any?/2`'s list loop answers whether the function holds for some element. -/
theorem any_eq {d : Dispatcher} {f : Term} (P : Term → Prop) [DecidablePred P] :
    (xs : List Term) → (∀ x ∈ xs, d.pure f #[x] = .ok (if P x then Term.true else Term.false)) →
      Elixir.Enum.«predicate_list/3» d (Term.list xs) (.atom "false") f =
        .ok (if ∃ x ∈ xs, P x then Term.true else Term.false)
  | [], _ => by simp [Elixir.Enum.«predicate_list/3»]
  | x :: xs, step => by
    have rest := any_eq P xs (fun y mem => step y (by simp [mem]))
    unfold Elixir.Enum.«predicate_list/3»
    by_cases held : P x
    · simp [step x (by simp), held, Erlang.erlang.«==/2», Erlang.erlang.«not/1»]
    · simp [step x (by simp), held, rest, Erlang.erlang.«==/2»]

/-- `linked?/3` answers whether the earlier group has a client that the group has too and the linking set
holds. -/
theorem linked_eq (n : Nat) {entries others set : List (Term × Term)} {cs os : List Term} {linking : Term}
    (struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.SameVehicleGroup"))
    (clients : Term.mapLookup entries (.atom "clients") = some (Term.list cs))
    (other_struct : Term.mapLookup others (.atom "__struct__") = some (.atom "Elixir.ExVrp.SameVehicleGroup"))
    (other_clients : Term.mapLookup others (.atom "clients") = some (Term.list os))
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set]) :
    Elixir.ExVrp.SameVehicleGroup.«linked?/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) (.map entries)
      (.map others) linking =
      .ok (if ∃ c ∈ cs, (∃ y ∈ os, Term.compareExact (Term.fuel y c) y c = .eq) ∧ (Term.mapLookup set c).isSome
        then Term.true else Term.false) := by
  have any := any_eq (d := Dispatcher.ofTable Erlang.program.fun_table (n + 1))
    (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-linked?/3-fun-0-" 1 #[linking, Term.list os])
    (fun c => (∃ y ∈ os, Term.compareExact (Term.fuel y c) y c = .eq) ∧ (Term.mapLookup set c).isSome) cs
    (fun c _ => by
      simp only [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-linked?/3-fun-0-/1».pure,
        Elixir.ExVrp.SameVehicleGroup.«-linked?/3-fun-0-/3»]
      simp [Elixir.Enum.«__in__/2», Elixir.MapSet.«member?/2», set_keys, Erlang.sets.«is_element/2»]
      by_cases member : ∃ y ∈ os, Term.compareExact (Term.fuel y c) y c = .eq <;>
        by_cases held : (Term.mapLookup set c).isSome <;> simp only [member, held, ite_true, ite_false] <;> simp_all)
  unfold Elixir.ExVrp.SameVehicleGroup.«linked?/3»
  simp [keys_of_group struct clients, keys_of_group other_struct other_clients, Elixir.Enum.«any?/2», any]

/-- `merge_into/3`'s function finds a positioned group falsy exactly when it shares no linking client with the
group being merged. -/
theorem merge_judged (n : Nat) {U : Term → Prop} {others set : List (Term × Term)} {os : List Term}
    {linking g : Term}
    (group_struct : Term.mapLookup others (.atom "__struct__") = some (.atom "Elixir.ExVrp.SameVehicleGroup"))
    (group_clients : Term.mapLookup others (.atom "clients") = some (Term.list os))
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    (i : Int) (g_group : Group U g) :
    ∃ v, (Dispatcher.ofTable Erlang.program.fun_table (n + 2)).pure
      (.function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-0-" 1 #[.map others, linking])
      #[.tuple #[g, .integer i]] = .ok v ∧
      (Term.isMember v [.atom "false", .atom "nil"] = .atom "true" ↔ ¬ Shares set g (.map others)) := by
  obtain ⟨e, cs, rfl, struct, clients, -⟩ := g_group
  have called : (Dispatcher.ofTable Erlang.program.fun_table (n + 2)).pure
      (.function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-0-" 1 #[.map others, linking])
      #[.tuple #[.map e, .integer i]] =
      Elixir.ExVrp.SameVehicleGroup.«linked?/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) (.map e)
        (.map others) linking := by
    simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_into/3-fun-0-/1».pure,
      Elixir.ExVrp.SameVehicleGroup.«-merge_into/3-fun-0-/3»]
  rw [called, linked_eq n struct clients group_struct group_clients set_keys, shares_of_clients clients group_clients]
  exact ⟨_, rfl, by split <;> rename_i decided <;> simp only [decided, not_true, not_false_eq_true] <;> simp⟩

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

/-- `place_merged/3` puts the groups apart and one merged group of clients `U` holds for, which keeps every
client of the group and of the linked groups, and has no other. -/
theorem place_ok (m : Nat) {U : Term → Prop} {group : Term} (grouped : Group U group) (apart : List Term)
    (apart_groups : ∀ a ∈ apart, Group U a) :
    (linked : List Term) → (∀ t ∈ linked, Indexed U t) →
      ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«place_merged/3» (Dispatcher.ofTable Erlang.program.fun_table m)
        (Term.list apart) (Term.list linked) group = .ok (Term.list rs) ∧ (∀ r ∈ rs, Group U r) ∧
        Within rs group ∧ (∀ g : Term, ∀ i : Int, .tuple #[g, .integer i] ∈ linked → Within rs g) ∧
        ∃ merged, rs.Perm (merged :: apart) ∧
          ∀ x, ClientOf x merged → ClientOf x group ∨ ∃ t ∈ linked, ClientOf x (fstT t)
  | [], _ => by
    refine ⟨apart ++ [group], by
      simpa [Elixir.ExVrp.SameVehicleGroup.«place_merged/3»] using Erlang.erlang.«++/2_lists» apart [group], ?_,
      within_self (by simp), by simp, group, List.perm_append_comm, fun x client => .inl client⟩
    intro r mem
    rcases List.mem_append.1 mem with mem | mem
    · exact apart_groups r mem
    · simp at mem
      exact mem ▸ grouped
  | t :: rest, indexed => by
    obtain ⟨first, position, natural, rfl, entries, cs, rfl, struct, clients, held⟩ := indexed t (by simp)
    obtain ⟨others, gcs, rfl, group_struct, group_clients, group_held⟩ := grouped
    obtain ⟨joined, joined_ok, joined_held, joined_back, joined_forth⟩ :=
      flat_map_ok (d := Dispatcher.ofTable Erlang.program.fun_table m)
        (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-place_merged/3-fun-0-" 1 #[]) (p := Indexed U)
        (q := U) (fun x ⟨g, i, _, same, ge, gcs', g_map, _, g_clients, g_held⟩ => ⟨gcs', by
          subst same g_map
          exact clients_fun m i g_clients, g_held⟩)
        (.tuple #[.map entries, .integer position] :: rest) indexed
    obtain ⟨unique, unique_ok, unique_held, unique_within, unique_back⟩ :=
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
    obtain ⟨rs, inserted, perm⟩ :=
      insert_at_ok (.map (Term.mapPut (.atom "clients") (Term.list unique) entries)) apart natural
    have merged_clients : Term.mapLookup (Term.mapPut (.atom "clients") (Term.list unique) entries) (.atom "clients") =
        some (Term.list unique) := by simp [Term.mapLookup_mapPut]
    have covered : ∀ c, c ∈ joined ++ gcs → Covers rs c := fun c mem => by
      rcases unique_back c mem with ⟨w, w_mem, same⟩ | seen
      · exact ⟨_, perm.symm.subset (by simp), w, ⟨_, unique, rfl, merged_clients, w_mem⟩, same⟩
      · simp [Term.getMapKeys_single, Term.mapLookup] at seen
    refine ⟨rs, ?_, ?_, fun c client => covered c (List.mem_append_right _ (mem_of_client group_clients client)),
      fun g i mem c client => ?_, _, perm, fun x client => ?_⟩
    · simp only [Elixir.ExVrp.SameVehicleGroup.«place_merged/3», keys_of_group group_struct group_clients]
      simp [Elixir.Enum.«flat_map/2», joined_ok, Elixir.Enum.«uniq/1», Elixir.Enum.«uniq_by/2», unique_ok,
        Erlang.maps.«update/3»]
      split
      · exact inserted
      · contradiction
    · intro r mem
      rcases List.mem_cons.1 (perm.subset mem) with rfl | mem
      · exact ⟨_, unique, rfl, by simp [Term.mapLookup_mapPut, struct], merged_clients, unique_held⟩
      · exact apart_groups r mem
    · obtain ⟨ge, gcs', rfl, g_clients, member⟩ := client
      exact covered c (List.mem_append_left _ (joined_back _ mem gcs' (clients_fun m i g_clients) c member))
    · rcases List.mem_append.1 (unique_within x (mem_of_client merged_clients client)) with mem | mem
      · obtain ⟨t', t_mem, zs, called, x_mem⟩ := joined_forth x mem
        obtain ⟨g, i, _, rfl, ge, gcs', rfl, _, g_clients, _⟩ := indexed t' t_mem
        rw [clients_fun m i g_clients] at called
        obtain rfl := list_inj (Except.ok.inj called)
        exact .inr ⟨_, t_mem, ge, gcs', rfl, g_clients, x_mem⟩
      · exact .inl ⟨others, gcs, rfl, group_clients, mem⟩

/-- `merge_into/3` keeps the accumulated groups groups of clients `U` holds for, makes at most one more, keeps
every client of them and of the group, and keeps groups that share no linking client apart. -/
theorem merge_into_ok (n : Nat) {U : Term → Prop} {group linking : Term} {set : List (Term × Term)}
    (grouped : Group U group)
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    (acc : List Term) (each : ∀ g ∈ acc, Group U g) :
    ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«merge_into/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 3))
      group (Term.list acc) linking = .ok (Term.list rs) ∧ (∀ r ∈ rs, Group U r) ∧ (∀ g ∈ acc, Within rs g) ∧
      Within rs group ∧ rs.length ≤ acc.length + 1 ∧ (Disjoint set acc → Disjoint set rs) := by
  obtain ⟨others, os, same_group, group_struct, group_clients, group_held⟩ := grouped
  subst same_group
  obtain ⟨ys, ys_ok, ys_each, ys_every, ys_firsts⟩ := with_index_ok acc 0
  have ys_indexed : ∀ y ∈ ys, Indexed U y := fun y mem => by
    obtain ⟨g, member, i, natural, rfl⟩ := ys_each y mem
    exact ⟨g, i, natural, rfl, each g member⟩
  obtain ⟨ls, rs, split_ok, ls_indexed, rs_indexed, split_perm, -, rs_dropped, -⟩ :=
    split_foldl_ok (n := n + 2)
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-0-" 1 #[.map others, linking])
      (p := Indexed U) (fun t ⟨g, i, _, same, g_group⟩ => by
        subst same
        obtain ⟨v, called, -⟩ := merge_judged n group_struct group_clients set_keys i g_group
        exact ⟨v, called⟩)
      ys ys_indexed [] [] (by simp) (by simp)
  have apart_ok := map_eq (d := Dispatcher.ofTable Erlang.program.fun_table (n + 3))
    (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-1-" 1 #[]) (p := Indexed U)
    (g := fstT) (by simp [Erlang.erlang.«is_function/2»]) (fun t ⟨g, i, _, same, _⟩ => by
      subst same
      simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_into/3-fun-1-/1».pure,
        Elixir.ExVrp.SameVehicleGroup.«-merge_into/3-fun-1-/1», Erlang.erlang.«element/2»])
    rs.reverse (fun t mem => rs_indexed t (by simpa using mem))
  have apart_groups : ∀ a ∈ rs.reverse.map fstT, Group U a := fun a mem => by
    obtain ⟨t, t_mem, rfl⟩ := List.mem_map.1 mem
    obtain ⟨g, i, _, rfl, g_group⟩ := rs_indexed t (by simpa using t_mem)
    simpa using g_group
  obtain ⟨placed, placed_ok, placed_groups, placed_group, placed_linked, merged, placed_perm, merged_clients⟩ :=
    place_ok (n + 3) ⟨others, os, rfl, group_struct, group_clients, group_held⟩ (rs.reverse.map fstT)
      apart_groups ls.reverse (fun t mem => ls_indexed t (by simpa using mem))
  have placed_apart : ∀ a ∈ rs.reverse.map fstT, a ∈ placed := fun a mem =>
    placed_perm.symm.subset (List.mem_cons_of_mem _ mem)
  refine ⟨placed, ?_, placed_groups, fun g mem => ?_, placed_group, ?_, fun disjoint => ?_⟩
  · simpa [Elixir.ExVrp.SameVehicleGroup.«merge_into/3», Elixir.Enum.«with_index/1», Elixir.Enum.«with_index/2»,
      ys_ok, Elixir.Enum.«split_with/2», split_ok, reverse_list, Elixir.Enum.«map/2», apart_ok] using placed_ok
  · obtain ⟨i, in_ys⟩ := ys_every g mem
    rcases List.mem_append.1 (split_perm.symm.subset (by simpa using in_ys)) with in_ls | in_rs
    · exact placed_linked g i (by simpa using in_ls)
    · exact within_self (placed_apart g (List.mem_map.2 ⟨_, by simpa using in_rs, by simp⟩))
  · have counted := split_perm.length_eq
    have ys_len : ys.length = acc.length := by rw [← ys_firsts, List.length_map]
    rw [placed_perm.length_eq]
    simp at counted ⊢
    omega
  · have perm : (ls.reverse.map fstT ++ rs.reverse.map fstT).Perm acc := by
      rw [← ys_firsts, ← List.map_append]
      exact (((List.reverse_perm ls).append (List.reverse_perm rs)).trans (by simpa using split_perm)).map fstT
    obtain ⟨-, apart_disjoint, across⟩ :=
      List.pairwise_append.1 (List.Perm.pairwise perm.symm disjoint (fun h => apart_symm h))
    have apart_group : ∀ a ∈ rs.reverse.map fstT, ¬ Shares set a (.map others) := fun a mem => by
      obtain ⟨t, t_mem, rfl⟩ := List.mem_map.1 mem
      obtain ⟨g, i, _, rfl, g_group⟩ := rs_indexed t (by simpa using t_mem)
      rcases rs_dropped _ (by simpa using t_mem) with nothing | ⟨v, called, falsy⟩
      · simp at nothing
      · obtain ⟨w, called', verdict⟩ := merge_judged n group_struct group_clients set_keys i g_group
        rw [called] at called'
        cases called'
        simpa using verdict.1 falsy
    refine List.Perm.pairwise placed_perm.symm (List.pairwise_cons.2 ⟨fun a a_mem shared => ?_, apart_disjoint⟩)
      (fun h => apart_symm h)
    obtain ⟨x, y, x_merged, y_a, same, held⟩ := shared
    rcases merged_clients x x_merged with x_group | ⟨t, t_mem, x_t⟩
    · exact apart_group a a_mem (shares_symm ⟨x, y, x_group, y_a, same, held⟩)
    · exact across _ (List.mem_map.2 ⟨t, t_mem, rfl⟩) a a_mem ⟨x, y, x_t, y_a, same, held⟩

/-- `merge_into/3` appends a group that shares no linking client with any accumulated group. -/
theorem merge_into_apart (n : Nat) {U : Term → Prop} {group linking : Term} {set : List (Term × Term)}
    (grouped : Group U group)
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    (acc : List Term) (each : ∀ g ∈ acc, Group U g) (apart : ∀ g ∈ acc, ¬ Shares set g group) :
    Elixir.ExVrp.SameVehicleGroup.«merge_into/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 3))
      group (Term.list acc) linking = .ok (Term.list (acc ++ [group])) := by
  obtain ⟨others, os, same_group, group_struct, group_clients, -⟩ := grouped
  subst same_group
  obtain ⟨ys, ys_ok, ys_each, -, ys_firsts⟩ := with_index_ok acc 0
  have ys_indexed : ∀ y ∈ ys, Indexed U y := fun y mem => by
    obtain ⟨g, member, i, natural, rfl⟩ := ys_each y mem
    exact ⟨g, i, natural, rfl, each g member⟩
  obtain ⟨ls, rs, split_ok, -, -, -, -, -, exact⟩ :=
    split_foldl_ok (n := n + 2)
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-0-" 1 #[.map others, linking])
      (p := Indexed U) (fun t ⟨g, i, _, same, g_group⟩ => by
        subst same
        obtain ⟨v, called, -⟩ := merge_judged n group_struct group_clients set_keys i g_group
        exact ⟨v, called⟩)
      ys ys_indexed [] [] (by simp) (by simp)
  obtain ⟨rfl, rfl⟩ := exact (fun t mem => by
    obtain ⟨g, member, i, _, rfl⟩ := ys_each t mem
    obtain ⟨v, called, verdict⟩ := merge_judged n group_struct group_clients set_keys i (each g member)
    exact ⟨v, called, verdict.2 (apart g member)⟩)
  have apart_ok := map_eq (d := Dispatcher.ofTable Erlang.program.fun_table (n + 3))
    (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_into/3-fun-1-" 1 #[]) (p := Indexed U)
    (g := fstT) (by simp [Erlang.erlang.«is_function/2»]) (fun t ⟨g, i, _, same, _⟩ => by
      subst same
      simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_into/3-fun-1-/1».pure,
        Elixir.ExVrp.SameVehicleGroup.«-merge_into/3-fun-1-/1», Erlang.erlang.«element/2»])
    ys ys_indexed
  rw [ys_firsts] at apart_ok
  simp [Elixir.ExVrp.SameVehicleGroup.«merge_into/3», Elixir.Enum.«with_index/1», Elixir.Enum.«with_index/2»,
    ys_ok, Elixir.Enum.«split_with/2», split_ok, reverse_list, reverse_nil, Elixir.Enum.«map/2»,
    apart_ok, Elixir.ExVrp.SameVehicleGroup.«place_merged/3»]
  simpa using Erlang.erlang.«++/2_lists» acc [.map others]

/-- `merge_through/2` returns groups of clients `U` holds for, from groups of them, never more groups than it was
given, keeps every client of them, and no two of the groups it returns share a linking client. -/
theorem merge_through_ok (n : Nat) {U : Term → Prop} {linking : Term} {set : List (Term × Term)}
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    (gs : List Term) (each : ∀ g ∈ gs, Group U g) :
    ∃ rs : List Term, Elixir.ExVrp.SameVehicleGroup.«merge_through/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 4)) (Term.list gs) linking = .ok (Term.list rs) ∧
        (∀ r ∈ rs, Group U r) ∧ (∀ g ∈ gs, Within rs g) ∧ rs.length ≤ gs.length ∧ Disjoint set rs := by
  obtain ⟨result, result_ok, rs, rfl, rs_groups, rs_within, rs_len, rs_disjoint⟩ :=
    reduce_ok (d := Dispatcher.ofTable Erlang.program.fun_table (n + 4))
      (f := .function false "Elixir.ExVrp.SameVehicleGroup" "-merge_through/2-fun-0-" 2 #[linking])
      (p := Group U) (inv := fun done acc => ∃ rs : List Term, acc = Term.list rs ∧ (∀ r ∈ rs, Group U r) ∧
        (∀ g ∈ done, Within rs g) ∧ rs.length ≤ done.length ∧ Disjoint set rs)
      (by simp [Erlang.erlang.«is_function/2»]) (fun x acc done grouped ⟨rs, same, held, within, len, disjoint⟩ => by
        subst same
        obtain ⟨merged, merged_ok, merged_groups, merged_acc, merged_group, merged_len, merged_disjoint⟩ :=
          merge_into_ok n grouped set_keys rs held
        refine ⟨_, by simp [Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_through/2-fun-0-/2».pure,
          Elixir.ExVrp.SameVehicleGroup.«-merge_through/2-fun-0-/3», merged_ok], merged, rfl, merged_groups,
          fun g mem => ?_, by simp; omega, merged_disjoint disjoint⟩
        rcases List.mem_cons.1 mem with rfl | mem
        · exact merged_group
        · exact within_trans (within g mem) merged_acc)
      gs each [] .nil ⟨[], rfl, by simp, by simp, by simp, List.Pairwise.nil⟩
  exact ⟨rs, by simp [Elixir.ExVrp.SameVehicleGroup.«merge_through/2», Elixir.Enum.«reduce/3», result_ok],
    rs_groups, fun g mem => rs_within g (by simpa using mem), by simpa using rs_len, rs_disjoint⟩

/-- `merge_through/2` returns groups no two of which share a linking client as they are. -/
theorem merge_through_disjoint (n : Nat) {U : Term → Prop} {linking : Term} {set : List (Term × Term)}
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    (gs : List Term) (each : ∀ g ∈ gs, Group U g) (disjoint : Disjoint set gs) :
    Elixir.ExVrp.SameVehicleGroup.«merge_through/2» (Dispatcher.ofTable Erlang.program.fun_table (n + 4))
      (Term.list gs) linking = .ok (Term.list gs) := by
  have folded : ∀ xs acc : List Term, (∀ g ∈ acc ++ xs, Group U g) → Disjoint set (acc ++ xs) →
      Elixir.Enum.«-reduce/3-lists^foldl/2-/3» (Dispatcher.ofTable Erlang.program.fun_table (n + 4)) (Term.list xs)
        (Term.list acc) (.function false "Elixir.ExVrp.SameVehicleGroup" "-merge_through/2-fun-0-" 2 #[linking]) =
        .ok (Term.list (acc ++ xs)) := by
    intro xs
    induction xs with
    | nil =>
      intro acc _ _
      simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3», Erlang.erlang.«is_function/2»]
    | cons x xs ih =>
      intro acc groups apart
      have across := (List.pairwise_append.1 apart).2.2
      have merged := merge_into_apart n (groups x (by simp)) set_keys acc (fun g mem => groups g (by simp [mem]))
        (fun g mem => across g mem x (by simp))
      have shifted : acc ++ [x] ++ xs = acc ++ x :: xs := by simp
      have rest := ih (acc ++ [x]) (by rw [shifted]; exact groups) (by rw [shifted]; exact apart)
      rw [shifted] at rest
      simp [Elixir.Enum.«-reduce/3-lists^foldl/2-/3»,
        Erlang.program.«Elixir.ExVrp.SameVehicleGroup:-merge_through/2-fun-0-/2».pure,
        Elixir.ExVrp.SameVehicleGroup.«-merge_through/2-fun-0-/3», merged, rest]
  have whole := folded gs [] (by simpa using each) (by simpa using disjoint)
  simp only [List.nil_append] at whole
  simpa [Elixir.ExVrp.SameVehicleGroup.«merge_through/2», Elixir.Enum.«reduce/3»] using whole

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

/-- `shares?/3` finds no client of the first list in the second that the linking set holds. -/
theorem shares_false {linking : Term} {set : List (Term × Term)}
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    {os : List Term} : (cs : List Term) →
    (∀ c ∈ cs, ¬ ((∃ y ∈ os, Term.compareExact (Term.fuel y c) y c = .eq) ∧ (Term.mapLookup set c).isSome)) →
    «shares?/3» (Term.list cs) (Term.list os) linking = .ok Term.false
  | [], _ => by simp [«shares?/3»]
  | c :: cs, apart => by
    have rest := shares_false set_keys cs (fun d mem => apart d (by simp [mem]))
    have here := apart c (by simp)
    by_cases member : ∃ y ∈ os, Term.compareExact (Term.fuel y c) y c = .eq
    · have absent : ¬ (Term.mapLookup set c).isSome := fun held => here ⟨member, held⟩
      simp [«shares?/3», member, absent, rest, Elixir.MapSet.«member?/2», set_keys, Erlang.sets.«is_element/2»]
    · simp [«shares?/3», member, rest]

theorem apart_from_all_of {linking : Term} {set : List (Term × Term)}
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    {U : Term → Prop} {entries : List (Term × Term)} {cs : List Term}
    (struct : Term.mapLookup entries (.atom "__struct__") = some (.atom "Elixir.ExVrp.SameVehicleGroup"))
    (clients : Term.mapLookup entries (.atom "clients") = some (Term.list cs)) :
    (rest : List Term) → (∀ r ∈ rest, Group U r) → (∀ r ∈ rest, ¬ Shares set (.map entries) r) →
    «apart_from_all?/3» (.map entries) (Term.list rest) linking = .ok Term.true
  | [], _, _ => by simp [«apart_from_all?/3»]
  | r :: rest, groups, apart => by
    obtain ⟨others, os, rfl, other_struct, other_clients, -⟩ := groups r (by simp)
    have shared := shares_false set_keys cs (fun c mem held => apart _ (by simp)
      ((shares_of_clients clients other_clients).2 ⟨c, mem, held⟩))
    simp [«apart_from_all?/3», keys_of_group struct clients, keys_of_group other_struct other_clients, shared,
      apart_from_all_of set_keys struct clients rest (fun r mem => groups r (by simp [mem]))
        (fun r mem => apart r (by simp [mem]))]

theorem disjoint_of {linking : Term} {set : List (Term × Term)}
    (set_keys : Term.getMapKeys [.atom "__struct__", .atom "map"] linking = [.atom "Elixir.MapSet", .map set])
    {U : Term → Prop} : (rs : List Term) → (∀ r ∈ rs, Group U r) → Disjoint set rs →
    «disjoint?/2» (Term.list rs) linking = .ok Term.true
  | [], _, _ => by simp [«disjoint?/2»]
  | r :: rs, groups, disjoint => by
    obtain ⟨entries, cs, rfl, struct, clients, -⟩ := groups r (by simp)
    obtain ⟨apart, rest⟩ := List.pairwise_cons.1 disjoint
    simp [«disjoint?/2», apart_from_all_of set_keys struct clients rs (fun r mem => groups r (by simp [mem])) apart,
      disjoint_of set_keys rs (fun r mem => groups r (by simp [mem])) rest]

end Elixir.ExVrp.SameVehicleGroupLawsTest
