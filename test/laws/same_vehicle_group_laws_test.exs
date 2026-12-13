defmodule ExVrp.SameVehicleGroupLawsTest do
  @moduledoc """
  Lean proofs that `ExVrp.SameVehicleGroup.merge_through/2` does what its doc promises:

    * every client of every merged group is a client of one of the groups it was given;
    * every client of every given group is a client of a merged group;
    * there are at most as many merged groups as given ones;
    * no two merged groups share a client the linking set holds;
    * merging the merged groups again returns them as they are.

  `ExVrp.Model.to_native_model/1` merges a validated model's same-vehicle groups this way, so the
  merged groups name only client locations, as `ExVrp.ModelNativeLawsTest` proves the validated
  ones do, and each rule a given group states still binds its clients.

  The laws hold for any list of same-vehicle groups whose clients are proper lists, merged through
  any `MapSet`, whatever the groups share. Clients compare exactly, as `:lists.member/2` and map
  keys do. The cutoffs are `Enum`'s paths for other enumerables and error formatting, which these
  inputs never reach. The lemmas are in `same_vehicle_group_laws/`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.SameVehicleGroup

  @moduletag timeout: to_timeout(minute: 5)

  laws "merging" do
    cutoff_impls(Enumerable, except: [List])
    cutoff(&String.Chars.to_string/1)
    cutoff(&Kernel.inspect/1)
    cutoff(&Kernel.inspect/2)
    cutoff(&ArgumentError.exception/1)
    cutoff(&IO.warn/1)
    termination_suffix(&:lists.seq_loop/4, ~LEAN"partial_fixpoint")

    postlude("same_vehicle_group_laws")

    law(merging_keeps_only_grouped_clients(groups, linking),
      requires: groups?(groups) and linking?(linking),
      ensures: clients_within?(SameVehicleGroup.merge_through(groups, linking), groups),
      proof: ~LEAN"""
      have h := requires
      simp only [«merging_keeps_only_grouped_clients:requires/2», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at h
      obtain ⟨grouped, linking_ok⟩ := h
      obtain ⟨l, rfl, formed⟩ := groups_of groups grouped
      have each : ∀ g ∈ l, Group (fun c => «grouped?/2» c (Lynx.Term.list l) = .ok Lynx.Term.true) g :=
        fun g mem => by
          obtain ⟨cs, keys⟩ := formed g mem
          exact group_of_keys keys (fun c member =>
            grouped_of l formed ⟨g, mem, cs, keys, c, member, Lynx.Term.compareExact_self c⟩)
      refine ⟨4, fun depth deep => ?_⟩
      obtain ⟨n, rfl⟩ : ∃ n, depth = n + 4 := ⟨depth - 4, by omega⟩
      obtain ⟨set, set_keys⟩ := linking_of linking_ok
      obtain ⟨rs, merged, rs_groups, -, -, -⟩ := merge_through_ok n set_keys l each
      simp only [Lynx.apply_eq, «merging_keeps_only_grouped_clients:ensures/2», merged]
      exact within_of rs rs_groups
      """
    )

    law(merging_keeps_every_client(groups, linking),
      requires: groups?(groups) and linking?(linking),
      ensures: clients_within?(groups, SameVehicleGroup.merge_through(groups, linking)),
      proof: ~LEAN"""
      have h := requires
      simp only [«merging_keeps_every_client:requires/2», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at h
      obtain ⟨grouped, linking_ok⟩ := h
      obtain ⟨l, rfl, formed⟩ := groups_of groups grouped
      refine ⟨4, fun depth deep => ?_⟩
      obtain ⟨n, rfl⟩ : ∃ n, depth = n + 4 := ⟨depth - 4, by omega⟩
      obtain ⟨set, set_keys⟩ := linking_of linking_ok
      obtain ⟨rs, merged, rs_groups, rs_within, -, -⟩ := merge_through_ok n (U := fun _ => True)
        set_keys l (fun g mem => by
          obtain ⟨cs, keys⟩ := formed g mem
          exact group_of_keys keys (fun _ _ => trivial))
      simp only [Lynx.apply_eq, «merging_keeps_every_client:ensures/2», merged]
      exact kept_of l formed rs rs_groups rs_within
      """
    )

    law(merging_never_adds_groups(groups, linking),
      requires: groups?(groups) and linking?(linking),
      ensures: length(SameVehicleGroup.merge_through(groups, linking)) <= length(groups),
      proof: ~LEAN"""
      have h := requires
      simp only [«merging_never_adds_groups:requires/2», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at h
      obtain ⟨grouped, linking_ok⟩ := h
      obtain ⟨l, rfl, formed⟩ := groups_of groups grouped
      refine ⟨4, fun depth deep => ?_⟩
      obtain ⟨n, rfl⟩ : ∃ n, depth = n + 4 := ⟨depth - 4, by omega⟩
      obtain ⟨set, set_keys⟩ := linking_of linking_ok
      obtain ⟨rs, merged, -, -, rs_len, -⟩ := merge_through_ok n (U := fun _ => True)
        set_keys l (fun g mem => by
          obtain ⟨cs, keys⟩ := formed g mem
          exact group_of_keys keys (fun _ _ => trivial))
      simp [Lynx.apply_eq, «merging_never_adds_groups:ensures/2», merged, rs_len]
      """
    )

    law(merged_groups_share_no_linking_client(groups, linking),
      requires: groups?(groups) and linking?(linking),
      ensures: disjoint?(SameVehicleGroup.merge_through(groups, linking), linking),
      proof: ~LEAN"""
      have h := requires
      simp only [«merged_groups_share_no_linking_client:requires/2», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at h
      obtain ⟨grouped, linking_ok⟩ := h
      obtain ⟨l, rfl, formed⟩ := groups_of groups grouped
      refine ⟨4, fun depth deep => ?_⟩
      obtain ⟨n, rfl⟩ : ∃ n, depth = n + 4 := ⟨depth - 4, by omega⟩
      obtain ⟨set, set_keys⟩ := linking_of linking_ok
      obtain ⟨rs, merged, rs_groups, -, -, rs_disjoint⟩ := merge_through_ok n (U := fun _ => True)
        set_keys l (fun g mem => by
          obtain ⟨cs, keys⟩ := formed g mem
          exact group_of_keys keys (fun _ _ => trivial))
      simp only [Lynx.apply_eq, «merged_groups_share_no_linking_client:ensures/2», merged]
      exact disjoint_of set_keys rs rs_groups rs_disjoint
      """
    )

    law(merging_twice_is_merging_once(groups, linking),
      requires: groups?(groups) and linking?(linking),
      ensures:
        SameVehicleGroup.merge_through(SameVehicleGroup.merge_through(groups, linking), linking) ==
          SameVehicleGroup.merge_through(groups, linking),
      proof: ~LEAN"""
      have h := requires
      simp only [«merging_twice_is_merging_once:requires/2», Lynx.Term.true, Lynx.Except.andAlso_eq_true] at h
      obtain ⟨grouped, linking_ok⟩ := h
      obtain ⟨l, rfl, formed⟩ := groups_of groups grouped
      refine ⟨4, fun depth deep => ?_⟩
      obtain ⟨n, rfl⟩ : ∃ n, depth = n + 4 := ⟨depth - 4, by omega⟩
      obtain ⟨set, set_keys⟩ := linking_of linking_ok
      obtain ⟨rs, merged, rs_groups, -, -, rs_disjoint⟩ := merge_through_ok n (U := fun _ => True)
        set_keys l (fun g mem => by
          obtain ⟨cs, keys⟩ := formed g mem
          exact group_of_keys keys (fun _ _ => trivial))
      simp [Lynx.apply_eq, «merging_twice_is_merging_once:ensures/2», merged,
        merge_through_disjoint n set_keys rs rs_groups rs_disjoint]
      """
    )
  end

  property "merging keeps only grouped clients of generated groups" do
    check all(
            groups <- list_of(group(), max_length: 6),
            linking <- map(list_of(integer(0..8)), &MapSet.new/1)
          ) do
      assert merging_keeps_only_grouped_clients(groups, linking)
    end
  end

  property "merging keeps every client of generated groups" do
    check all(
            groups <- list_of(group(), max_length: 6),
            linking <- map(list_of(integer(0..8)), &MapSet.new/1)
          ) do
      assert merging_keeps_every_client(groups, linking)
    end
  end

  property "merging never adds groups to generated groups" do
    check all(
            groups <- list_of(group(), max_length: 6),
            linking <- map(list_of(integer(0..8)), &MapSet.new/1)
          ) do
      assert merging_never_adds_groups(groups, linking)
    end
  end

  property "merged generated groups share no linking client" do
    check all(
            groups <- list_of(group(), max_length: 6),
            linking <- map(list_of(integer(0..8)), &MapSet.new/1)
          ) do
      assert merged_groups_share_no_linking_client(groups, linking)
    end
  end

  property "merging generated groups twice is merging them once" do
    check all(
            groups <- list_of(group(), max_length: 6),
            linking <- map(list_of(integer(0..8)), &MapSet.new/1)
          ) do
      assert merging_twice_is_merging_once(groups, linking)
    end
  end

  defp group do
    gen all(clients <- list_of(integer(0..8), max_length: 4), name <- string(:alphanumeric)) do
      %SameVehicleGroup{clients: clients, name: name}
    end
  end

  defp groups?([]), do: true
  defp groups?([%SameVehicleGroup{clients: clients} | rest]), do: proper?(clients) and groups?(rest)
  defp groups?(_other), do: false

  defp proper?([]), do: true
  defp proper?([_client | rest]), do: proper?(rest)
  defp proper?(_other), do: false

  defp linking?(%MapSet{map: map}) when is_map(map), do: true
  defp linking?(_other), do: false

  defp clients_within?([], _groups), do: true

  defp clients_within?([%SameVehicleGroup{clients: clients} | rest], groups),
    do: all_grouped?(clients, groups) and clients_within?(rest, groups)

  defp clients_within?(_other, _groups), do: false

  defp all_grouped?([], _groups), do: true
  defp all_grouped?([client | rest], groups), do: grouped?(client, groups) and all_grouped?(rest, groups)
  defp all_grouped?(_other, _groups), do: false

  defp grouped?(_client, []), do: false

  defp grouped?(client, [%SameVehicleGroup{clients: clients} | rest]),
    do: :lists.member(client, clients) or grouped?(client, rest)

  defp grouped?(_client, _other), do: false

  defp disjoint?([], _linking), do: true
  defp disjoint?([group | rest], linking), do: apart_from_all?(group, rest, linking) and disjoint?(rest, linking)
  defp disjoint?(_other, _linking), do: false

  defp apart_from_all?(_group, [], _linking), do: true

  defp apart_from_all?(
         %SameVehicleGroup{clients: clients} = group,
         [%SameVehicleGroup{clients: others} | rest],
         linking
       ), do: not shares?(clients, others, linking) and apart_from_all?(group, rest, linking)

  defp apart_from_all?(_group, _other, _linking), do: false

  defp shares?([], _others, _linking), do: false

  defp shares?([client | rest], others, linking),
    do: (:lists.member(client, others) and MapSet.member?(linking, client)) or shares?(rest, others, linking)

  defp shares?(_other, _others, _linking), do: false
end
