module

public import Elixir.ExVrp.ModelNativeLawsTest
public import Erlang.program
public import EnumLemmas
public import ValidateLemmas
public import LockLemmas
public import FieldLemmas

@[expose] public section

namespace Elixir.ExVrp.ModelNativeLawsTest

open Lynx

/-- `Enum.with_index/1` pairs each element with its index: whatever holds for every pair holds,
for some index, of every element. -/
theorem with_index_list_ok {p : Term → Prop} :
    (list offset result : Term) → Elixir.Enum.«with_index_list/2» list offset = .ok result →
      Erlang.erlang.«is_list/1» result = .ok Term.true ∧
      (AllElems p result → AllElems (fun element => ∃ index, p (.tuple #[element, index])) list)
  | .nil, _, _, returned => by
    simp [Elixir.Enum.«with_index_list/2»] at returned
    subst returned
    exact ⟨by simp [Erlang.erlang.«is_list/1»], fun _ => trivial⟩
  | .cons head tail, offset, _, returned => by
    unfold Elixir.Enum.«with_index_list/2» at returned
    obtain ⟨next, _, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    obtain ⟨rest, rest_ok, returned⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 returned
    simp at returned
    subst returned
    obtain ⟨_, carried⟩ := with_index_list_ok tail next rest rest_ok
    exact ⟨by simp [Erlang.erlang.«is_list/1»], fun ⟨first, others⟩ => ⟨⟨offset, first⟩, carried others⟩⟩
  | .integer _, _, _, returned | .float _, _, _, returned | .atom _, _, _, returned
  | .reference _, _, _, returned | .function .., _, _, returned | .pid _, _, _, returned
  | .tuple _, _, _, returned | .map _, _, _, returned | .bitstring .., _, _, returned => by
    simp [Elixir.Enum.«with_index_list/2»] at returned

/-- A location `client_location?/3` accepts is one `index_within?/3` accepts. -/
theorem client_location_within {location verdict : Term} {first stop : Int}
    (checked : Elixir.ExVrp.Shipment.«client_location?/3» location (.integer first) (.integer stop) =
      .ok verdict)
    (truthy : Truthy verdict) : «index_within?/3» location (.integer first) (.integer stop) = .ok Term.true := by
  cases location with
  | integer index =>
    simp [Elixir.ExVrp.Shipment.«client_location?/3»] at checked
    simp [«index_within?/3»]
    by_cases low : first ≤ index <;> by_cases high : index < stop <;> simp_all [Truthy]
  | _ =>
    simp [Elixir.ExVrp.Shipment.«client_location?/3»] at checked
    subst checked
    simp [Truthy] at truthy

theorem andAlso_truthy {left right : Except Exception Term} {badbool : Bool} {verdict : Term}
    (checked : Lynx.Except.andAlso left right badbool = .ok verdict) (truthy : Truthy verdict) :
    left = .ok Term.true ∧ right = .ok verdict := by
  rw [Lynx.Except.andAlso_eq] at checked
  obtain ⟨value, valued, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  split at checked
  · exact ⟨by simpa using valued, checked⟩
  · cases checked
    simp [Truthy] at truthy
  · simp at checked

/-- A shipment `Shipment.validate/2` finds no fault in picks up and delivers at client locations. -/
theorem shipment_ok {n : Nat} {entries : List (Term × Term)} {depots clients times shipment index value : Term}
    (depots_found : Term.mapLookup entries (.atom "depots") = some depots)
    (clients_found : Term.mapLookup entries (.atom "clients") = some clients)
    (checked : (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
      (.function false "Elixir.ExVrp.Shipment" "-validate/2-fun-1-" 1 #[.map entries, times])
      #[.tuple #[shipment, index]] = .ok value) :
    ∃ first count : Int, Erlang.erlang.«length/1» depots = .ok (.integer first) ∧
      Erlang.erlang.«length/1» clients = .ok (.integer count) ∧
      ∃ delivery pickup, Term.getMapKeys [.atom "delivery", .atom "pickup"] shipment = [delivery, pickup] ∧
      «index_within?/3» pickup (.integer first) (.integer (first + count)) = .ok Term.true ∧
      «index_within?/3» delivery (.integer first) (.integer (first + count)) = .ok Term.true := by
  simp only [Erlang.program.«Elixir.ExVrp.Shipment:-validate/2-fun-1-/1».pure] at checked
  simp only [Elixir.ExVrp.Shipment.«-validate/2-fun-1-/3», Elixir.ExVrp.Shipment.«shipment_errors/4»] at checked
  obtain ⟨located, located_ok, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked
  unfold Elixir.ExVrp.Shipment.«clients/2» at located_ok
  simp only [getMapKeys_two clients_found depots_found] at located_ok
  split at located_ok
  · rename_i delivery pickup found
    obtain ⟨shipment_entries, rfl, _, has_delivery, has_pickup⟩ := getMapKeys_three_found found
    obtain ⟨_, depots_counted, located_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located_ok
    obtain ⟨⟨first, rfl⟩, _⟩ := length_ok _ _ depots_counted
    obtain ⟨_, clients_counted, located_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located_ok
    obtain ⟨⟨count, rfl⟩, _⟩ := length_ok _ _ clients_counted
    refine ⟨first, count, depots_counted, clients_counted, ?_⟩
    obtain ⟨_, summed, located_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located_ok
    simp at summed
    subst summed
    obtain ⟨both, both_ok, located_ok⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 located_ok
    simp only [Lynx.Except.guard_ok] at located_ok
    split at located_ok
    · cases located_ok
      unfold Elixir.ExVrp.Shipment.«client_errors/5» at checked
      simp only [] at checked
      iterate 8 (try (obtain ⟨_, step, checked⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 checked; (try simp [Elixir.Kernel.«inspect/1», Lynx.Except.cutoff] at step)))
    · rename_i truthy_both
      have truthy : Truthy both := ⟨fun same => by subst same; simp at truthy_both,
        fun same => by subst same; simp at truthy_both⟩
      obtain ⟨pickup_ok, delivery_ok⟩ := andAlso_truthy both_ok truthy
      exact ⟨delivery, pickup, getMapKeys_two has_delivery has_pickup,
        client_location_within pickup_ok (by simp [Truthy]), client_location_within delivery_ok truthy⟩
  · cases located_ok

theorem all_shipments_within_of {n : Nat} {entries : List (Term × Term)} {depots clients times : Term}
    {first count : Int}
    (depots_found : Term.mapLookup entries (.atom "depots") = some depots)
    (clients_found : Term.mapLookup entries (.atom "clients") = some clients)
    (depots_counted : Erlang.erlang.«length/1» depots = .ok (.integer first))
    (clients_counted : Erlang.erlang.«length/1» clients = .ok (.integer count)) :
    (shipments : Term) →
      AllElems (fun shipment => ∃ index value, (Dispatcher.ofTable Erlang.program.fun_table (n + 1)).pure
        (.function false "Elixir.ExVrp.Shipment" "-validate/2-fun-1-" 1 #[.map entries, times])
        #[.tuple #[shipment, index]] = .ok value) shipments →
      «all_shipments_within?/3» shipments (.integer first) (.integer (first + count)) = .ok Term.true
  | .nil, _ => by simp [«all_shipments_within?/3»]
  | .cons shipment rest, ⟨⟨_, _, checked⟩, others⟩ => by
    obtain ⟨first', count', depots_counted', clients_counted', delivery, pickup, found, picked, delivered⟩ :=
      shipment_ok depots_found clients_found checked
    rw [depots_counted] at depots_counted'
    rw [clients_counted] at clients_counted'
    simp at depots_counted' clients_counted'
    subst depots_counted' clients_counted'
    unfold «all_shipments_within?/3»
    simp [found, picked, delivered,
      all_shipments_within_of depots_found clients_found depots_counted clients_counted rest others]
  | .integer _, held | .float _, held | .atom _, held | .reference _, held
  | .function .., held | .pid _, held | .tuple _, held | .map _, held
  | .bitstring .., held => by simp [AllElems] at held

theorem shipments_step {n : Nat} {errors model result : Term}
    (structured : Term.getMapKeys [.atom "__struct__"] model = [.atom "Elixir.ExVrp.Model"])
    (listed : Elixir.ExVrp.Model.«non_list_fields/1» (Dispatcher.ofTable Erlang.program.fun_table (n + 1))
      model = .ok .nil)
    (validated : Elixir.ExVrp.Shipment.«validate/2»
      (Dispatcher.ofTable Erlang.program.fun_table (n + 1)) errors model = .ok result) :
    «shipments_within?/1» model = .ok Term.true := by
  cases model with
  | map entries =>
    rw [Term.getMapKeys_single] at structured
    cases struct : Term.mapLookup entries (.atom "__struct__") with
    | none => simp [struct] at structured
    | some name =>
      simp [struct] at structured
      subst structured
      have all := fields_listed listed
      simp only [AllElems] at all
      obtain ⟨⟨clients, clients_found, _⟩, ⟨depots, depots_found, _⟩, _, _, _,
        ⟨shipments, found, shipments_listed⟩, _⟩ := all
      unfold Elixir.ExVrp.Shipment.«validate/2» at validated
      simp only [Term.getMapKeys_single, found, Option.toList] at validated
      split at validated
      · rename_i empty
        simp at empty
        subst empty
        unfold «shipments_within?/1»
        simp [getMapKeys_two struct found]
      · rename_i nonempty
        simp only [pure_bind] at validated
        obtain ⟨_, _, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨_, _, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨indexed, indexed_ok, validated⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        obtain ⟨_, mapped, _⟩ := (Lynx.Except.bind_eq_ok _ _ _).1 validated
        unfold Elixir.Enum.«with_index/1» Elixir.Enum.«with_index/2» at indexed_ok
        simp only [shipments_listed, Erlang.erlang.«is_integer/1»] at indexed_ok
        simp at indexed_ok
        obtain ⟨indexed_listed, carried⟩ := with_index_list_ok _ _ _ indexed_ok
        unfold Elixir.Enum.«flat_map/2» at mapped
        simp only [indexed_listed, Lynx.Except.guard_ok] at mapped
        have each := carried (flat_map_list_ok _ _ _ _ mapped)
        have located : ∀ first count : Int, Erlang.erlang.«length/1» depots = .ok (.integer first) →
            Erlang.erlang.«length/1» clients = .ok (.integer count) →
            Elixir.ExVrp.Model.«num_locations/1» (.map entries) = .ok (.integer (first + count)) := by
          intro first count depots_counted clients_counted
          unfold Elixir.ExVrp.Model.«num_locations/1»
          simp [getMapKeys_three struct clients_found depots_found, depots_counted, clients_counted]
        cases shipments with
        | cons shipment rest =>
          obtain ⟨_, _, checked⟩ := each.1
          obtain ⟨first, count, depots_counted, clients_counted, _⟩ :=
            shipment_ok depots_found clients_found checked
          have within := all_shipments_within_of depots_found clients_found depots_counted clients_counted _ each
          unfold «shipments_within?/1»
          simp only [getMapKeys_two struct found]
          simp [getMapKeys_three struct depots_found found, depots_counted,
            located first count depots_counted clients_counted, within]
        | nil => exact absurd rfl nonempty
        | _ => simp [AllElems] at each
  | _ => simp [Term.getMapKeys] at structured

end Elixir.ExVrp.ModelNativeLawsTest
