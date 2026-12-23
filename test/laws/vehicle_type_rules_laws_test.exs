defmodule ExVrp.VehicleTypeRulesLawsTest do
  @moduledoc """
  Lean proofs that `ExVrp.Breaks.validate/2`, `ExVrp.Rests.validate/2` and
  `ExVrp.ExtendedDrive.validate/2` accept exactly the vehicle types that keep their rules, stated
  for every term a field may hold, not only the ones the tests draw.

  Each rule is stated both ways, as an equality with what it should mean:

    * a limit between breaks, and a duty rule's `:max_duty` and `:max_drive`, is a positive
      integer or `:infinity`;
    * a vehicle type's `:break_duration` is positive exactly when it sets a limit between breaks;
    * a carry, or the work after the route ends, may not exceed its limit when that limit is
      finite; an infinite one is never overrun;
    * a vehicle type's `:break_duration`, carries and work after the route ends are non-negative
      integers, and its `:shift_duration` and `:max_drive` are that or `:infinity`;
    * a duty rule is `nil` or an `ExVrp.DutyRule`, and a vehicle type without one is held to no
      other rest rule;
    * a duty rule's rest duration and carries are non-negative integers;
    * a duty rule with a limit needs a positive rest duration and a limit between breaks;
    * an extended drive is `nil` or an `ExVrp.ExtendedDrive` with a non-negative integer start and
      unit cost, and starts below the vehicle type's `:max_drive` when that is a finite integer.

  Then each `validate/2` leaves the errors it is handed alone when no vehicle type breaks one
  of its rules, whatever the list of vehicle types. The other direction, that a vehicle type
  breaking a rule adds an error, is not proven: the error message names the vehicle types with
  `Kernel.inspect/1`, which Lynx cannot translate (`Kernel` and `Inspect` call each other), so
  the cutoffs below stop any proof that reaches a message. What the rules hold for is proven
  instead, on the predicates `validate/2` filters with.

  An extended drive's start is compared with `:max_drive` only when both are integers; a
  `:max_drive` that is not is rejected by the horizon rule instead.

  The cutoffs are `Enum`'s paths for enumerables other than lists and the formatting of the
  error messages, which no vehicle type that keeps the rules reaches. The lemmas are in
  `vehicle_type_rules_laws/`.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties
  # credo:disable-for-next-line Credo.Check.Refactor.PassAsyncInTestCases
  use Lynx.Case

  alias ExVrp.Breaks
  alias ExVrp.DutyRule
  alias ExVrp.ExtendedDrive
  alias ExVrp.Model
  alias ExVrp.Rests
  alias ExVrp.VehicleType

  @moduletag timeout: to_timeout(minute: 5)

  laws "vehicle type rules" do
    cutoff_impls Enumerable, except: [List]
    cutoff &String.Chars.to_string/1
    cutoff &Kernel.inspect/1

    postlude "vehicle_type_rules_laws"

    law a_limit_between_breaks_is_positive_or_infinity(drive, work),
      ensures: Breaks.non_positive_limit?(breaks(drive, work, 0, 0, 0, 0)) == not (limit?(drive) and limit?(work)),
      proof: ~LEAN"""
      simp [«a_limit_between_breaks_is_positive_or_infinity:ensures/2», «breaks/6»,
        Elixir.ExVrp.Breaks.«non_positive_limit?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        positive_or_infinity_eq]
      obtain ⟨d, hd⟩ := limit_bool drive
      obtain ⟨w, hw⟩ := limit_bool work
      cases d <;> cases w <;> simp [hd, hw, Erlang.erlang.«not/1»]
      """

    law a_break_duration_is_positive_exactly_with_a_limit(drive, work, duration),
      ensures:
        Breaks.mismatched_duration?(breaks(drive, work, duration, 0, 0, 0)) ==
          if(drive == :infinity and work == :infinity, do: duration > 0, else: not (duration > 0)),
      proof: ~LEAN"""
      simp [«a_break_duration_is_positive_exactly_with_a_limit:ensures/3», «breaks/6»,
        Elixir.ExVrp.Breaks.«mismatched_duration?/1», Elixir.ExVrp.VehicleType.«break_limits?/1»,
        Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
      obtain ⟨c, gt, le⟩ := gt_le_bool duration (.integer 0)
      by_cases hd : drive = .atom "infinity" <;> by_cases hw : work = .atom "infinity"
      all_goals first
        | (subst hd; subst hw; cases c <;> simp [gt, Erlang.erlang.«/=/2», Erlang.erlang.«==/2», Lynx.Term.equal_eq_decide])
        | (subst hd; cases c <;> simp [gt, le, Erlang.erlang.«/=/2», Erlang.erlang.«==/2»,
            Lynx.Term.equal_eq_decide, hw])
        | (subst hw; cases c <;> simp [gt, le, Erlang.erlang.«/=/2», Erlang.erlang.«==/2»,
            Lynx.Term.equal_eq_decide, hd])
        | (cases c <;> simp [gt, le, Erlang.erlang.«/=/2», Erlang.erlang.«==/2»,
            Lynx.Term.equal_eq_decide, hd, hw])
      """

    law a_carry_between_breaks_stays_within_its_limit(drive, work, drive_carry, work_carry, work_after),
      requires: limit?(drive) and limit?(work),
      ensures:
        Breaks.carry_overruns?(breaks(drive, work, 0, drive_carry, work_carry, work_after)) ==
          (over?(drive_carry, drive) or over?(work_carry, work) or over?(work_after, work)),
      proof: ~LEAN"""
      simp [«a_carry_between_breaks_stays_within_its_limit:ensures/5», «breaks/6»,
        Elixir.ExVrp.Breaks.«carry_overruns?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
      simp only [«a_carry_between_breaks_stays_within_its_limit:requires/5», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨hd, hw⟩ := requires
      simp only [exceeds_eq_over _ _ hd, exceeds_eq_over _ _ hw]
      obtain ⟨a, ha⟩ := over_bool drive_carry drive
      obtain ⟨b, hb⟩ := over_bool work_carry work
      obtain ⟨c, hc⟩ := over_bool work_after work
      cases a <;> cases b <;> cases c <;> simp [ha, hb, hc]
      """

    law a_break_duration_and_its_carries_are_naturals(duration, drive_carry, work_carry, work_after),
      ensures:
        Breaks.non_integer_duration?(breaks(:infinity, :infinity, duration, drive_carry, work_carry, work_after)) ==
          not (natural?(duration) and natural?(drive_carry) and natural?(work_carry) and natural?(work_after)),
      proof: ~LEAN"""
      simp [«a_break_duration_and_its_carries_are_naturals:ensures/4», «breaks/6»,
        Elixir.ExVrp.Breaks.«non_integer_duration?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        non_negative_integer_eq]
      obtain ⟨a, ha⟩ := natural_bool duration
      obtain ⟨b, hb⟩ := natural_bool drive_carry
      obtain ⟨c, hc⟩ := natural_bool work_carry
      obtain ⟨d, hd⟩ := natural_bool work_after
      cases a <;> cases b <;> cases c <;> cases d <;> simp [ha, hb, hc, hd, Erlang.erlang.«not/1»]
      """

    law a_horizon_is_natural_or_infinity(shift, max_drive),
      ensures: Breaks.non_natural_horizon?(horizons(shift, max_drive)) == not (horizon?(shift) and horizon?(max_drive)),
      proof: ~LEAN"""
      simp [«a_horizon_is_natural_or_infinity:ensures/2», «horizons/2»,
        Elixir.ExVrp.Breaks.«non_natural_horizon?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        non_negative_or_infinity_eq]
      obtain ⟨s, hs⟩ := horizon_bool shift
      obtain ⟨m, hm⟩ := horizon_bool max_drive
      cases s <;> cases m <;> simp [hs, hm, Erlang.erlang.«not/1»]
      """

    law a_duty_rule_is_nil_or_a_duty_rule(rule),
      ensures:
        Rests.not_a_duty_rule?(rests(rule, :infinity, :infinity)) == not (rule == nil or is_struct(rule, DutyRule)),
      proof: ~LEAN"""
      simp [«a_duty_rule_is_nil_or_a_duty_rule:ensures/1», «rests/3»,
        Elixir.ExVrp.Rests.«not_a_duty_rule?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
      cases rule <;> simp [Erlang.erlang.«==/2», Lynx.Term.equal_eq_decide]
      all_goals (repeat' split) <;> simp_all [Erlang.erlang.«=:=/2»]
      all_goals subst_vars
      all_goals (repeat' split) <;> simp_all
      """

    law without_a_duty_rule_no_rest_rule_applies(drive, work),
      ensures:
        not Rests.non_positive_limit?(rests(nil, drive, work)) and
          not Rests.non_integer_duration?(rests(nil, drive, work)) and
          not Rests.half_configured?(rests(nil, drive, work)) and
          not Rests.carry_overruns?(rests(nil, drive, work)),
      proof: ~LEAN"""
      refine ⟨0, fun depth _ => ?_⟩
      simp [«without_a_duty_rule_no_rest_rule_applies:ensures/2», «rests/3»,
        Elixir.ExVrp.Rests.«non_positive_limit?/1», Elixir.ExVrp.Rests.«non_integer_duration?/1»,
        Elixir.ExVrp.Rests.«half_configured?/1», Elixir.ExVrp.Rests.«carry_overruns?/1»,
        Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, Erlang.erlang.«not/1»]
      """

    law a_duty_limit_is_positive_or_infinity(max_duty, max_drive),
      ensures:
        Rests.non_positive_limit?(rests(rule(0, max_duty, max_drive, 0, 0, 0), :infinity, :infinity)) ==
          not (limit?(max_duty) and limit?(max_drive)),
      proof: ~LEAN"""
      simp [«a_duty_limit_is_positive_or_infinity:ensures/2», «rests/3», «rule/6»,
        Elixir.ExVrp.Rests.«non_positive_limit?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        positive_or_infinity_eq]
      obtain ⟨d, hd⟩ := limit_bool max_duty
      obtain ⟨w, hw⟩ := limit_bool max_drive
      cases d <;> cases w <;> simp [hd, hw, Erlang.erlang.«not/1»]
      """

    law a_rest_and_its_carries_are_naturals(rest, duty_carry, drive_carry, duty_after),
      ensures:
        Rests.non_integer_duration?(
          rests(rule(rest, :infinity, :infinity, duty_carry, drive_carry, duty_after), :infinity, :infinity)
        ) ==
          not (natural?(rest) and natural?(duty_carry) and natural?(drive_carry) and natural?(duty_after)),
      proof: ~LEAN"""
      simp [«a_rest_and_its_carries_are_naturals:ensures/4», «rests/3», «rule/6»,
        Elixir.ExVrp.Rests.«non_integer_duration?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
      refine ⟨0, fun depth _ => ?_⟩
      obtain ⟨a, ha⟩ := natural_bool rest
      obtain ⟨b, hb⟩ := natural_bool duty_carry
      obtain ⟨c, hc⟩ := natural_bool drive_carry
      obtain ⟨d, hd⟩ := natural_bool duty_after
      cases a <;> cases b <;> cases c <;> cases d <;>
        simp [Elixir.Enum.«all?/2», Elixir.Enum.«predicate_list/3»,
          Elixir.ExVrp.Rests.«Elixir.ExVrp.VehicleTypeCheck:non_negative_integer?/1»,
          non_negative_integer_eq, ha, hb, hc, hd, Lynx.Term.isMember, Erlang.erlang.«not/1»,
          Erlang.erlang.«==/2», Lynx.Term.equal_eq_decide]
      """

    law a_duty_limit_needs_a_rest_and_a_break_limit(rest, max_duty, max_drive, drive, work),
      requires: limit?(max_duty) and limit?(max_drive) and natural?(rest) and limit?(drive) and limit?(work),
      ensures:
        Rests.half_configured?(rests(rule(rest, max_duty, max_drive, 0, 0, 0), drive, work)) ==
          ((max_duty != :infinity or max_drive != :infinity) and
             (rest == 0 or (drive == :infinity and work == :infinity))),
      proof: ~LEAN"""
      simp [«a_duty_limit_needs_a_rest_and_a_break_limit:ensures/5», «rests/3», «rule/6»,
        Elixir.ExVrp.Rests.«half_configured?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
      simp only [«a_duty_limit_needs_a_rest_and_a_break_limit:requires/5», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨⟨⟨⟨h_duty, h_mdrive⟩, h_rest⟩, h_drive⟩, h_work⟩ := requires
      obtain ⟨r, rfl, hr⟩ := natural_cases h_rest
      rcases limit_cases h_duty with rfl | ⟨duty, rfl, h_duty⟩ <;>
      rcases limit_cases h_mdrive with rfl | ⟨mdrive, rfl, h_mdrive⟩ <;>
      rcases limit_cases h_drive with rfl | ⟨drive, rfl, h_drive⟩ <;>
      rcases limit_cases h_work with rfl | ⟨work, rfl, h_work⟩ <;>
      rcases (show r = 0 ∨ (0 < r ∧ r ≠ 0) by omega) with rfl | ⟨pos, ne⟩ <;>
      simp [*, Elixir.ExVrp.DutyRule.«limits?/1», Elixir.ExVrp.VehicleType.«break_limits?/1»,
        Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, Erlang.erlang.«/=/2», Erlang.erlang.«==/2»,
        Lynx.Term.equal_eq_decide, Erlang.erlang.«not/1»]
      """

    law a_duty_carry_stays_within_its_limit(max_duty, max_drive, duty_carry, drive_carry, duty_after),
      requires: limit?(max_duty) and limit?(max_drive),
      ensures:
        Rests.carry_overruns?(
          rests(rule(0, max_duty, max_drive, duty_carry, drive_carry, duty_after), :infinity, :infinity)
        ) ==
          (over?(duty_carry, max_duty) or over?(duty_after, max_duty) or over?(drive_carry, max_drive)),
      proof: ~LEAN"""
      simp [«a_duty_carry_stays_within_its_limit:ensures/5», «rests/3», «rule/6»,
        Elixir.ExVrp.Rests.«carry_overruns?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
      simp only [«a_duty_carry_stays_within_its_limit:requires/5», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨h_duty, h_drive⟩ := requires
      simp only [exceeds_eq_over _ _ h_duty, exceeds_eq_over _ _ h_drive]
      obtain ⟨a, ha⟩ := over_bool duty_carry max_duty
      obtain ⟨b, hb⟩ := over_bool duty_after max_duty
      obtain ⟨c, hc⟩ := over_bool drive_carry max_drive
      cases a <;> cases b <;> cases c <;> simp [ha, hb, hc]
      """

    law an_extended_drive_has_a_natural_start_and_unit_cost(start, unit_cost),
      ensures:
        ExtendedDrive.invalid?(extended(%ExtendedDrive{start: start, unit_cost: unit_cost}, :infinity)) ==
          not (natural?(start) and natural?(unit_cost)),
      proof: ~LEAN"""
      simp [«an_extended_drive_has_a_natural_start_and_unit_cost:ensures/2», «extended/2»,
        Elixir.ExVrp.ExtendedDrive.«invalid?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms,
        non_negative_integer_eq]
      obtain ⟨a, ha⟩ := natural_bool start
      obtain ⟨b, hb⟩ := natural_bool unit_cost
      cases a <;> cases b <;> simp [ha, hb, Erlang.erlang.«not/1»]
      """

    law an_extended_drive_is_nil_or_an_extended_drive(extended_drive),
      requires: not is_map(extended_drive),
      ensures: ExtendedDrive.invalid?(extended(extended_drive, :infinity)) == (extended_drive != nil),
      proof: ~LEAN"""
      simp [«an_extended_drive_is_nil_or_an_extended_drive:ensures/1», «extended/2»,
        Elixir.ExVrp.ExtendedDrive.«invalid?/1», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms]
      simp only [«an_extended_drive_is_nil_or_an_extended_drive:requires/1»] at requires
      by_cases h : extended_drive = .atom "nil"
      · subst h
        simp [Erlang.erlang.«/=/2», Lynx.Term.equal_eq_decide]
      · cases extended_drive <;>
          simp_all [Erlang.erlang.«is_map/1», Erlang.erlang.«not/1», Erlang.erlang.«/=/2», Lynx.Term.equal_eq_decide]
        all_goals (repeat' split) <;> simp_all
      """

    law an_extended_drive_starts_below_a_finite_max_drive(start, unit_cost, max_drive),
      requires: natural?(start) and natural?(unit_cost) and (max_drive == :infinity or natural?(max_drive)),
      ensures:
        ExtendedDrive.starts_at_or_past_max_drive?(
          extended(%ExtendedDrive{start: start, unit_cost: unit_cost}, max_drive)
        ) == (max_drive != :infinity and start >= max_drive),
      proof: ~LEAN"""
      simp [«an_extended_drive_starts_below_a_finite_max_drive:ensures/3», «extended/2»,
        Elixir.ExVrp.ExtendedDrive.«starts_at_or_past_max_drive?/1», Lynx.Term.getMapKeys,
        Lynx.Term.compareExact_atoms]
      simp only [«an_extended_drive_starts_below_a_finite_max_drive:requires/3», Lynx.Term.true,
        Lynx.Except.andAlso_eq_true] at requires
      obtain ⟨⟨h_start, -⟩, h_max⟩ := requires
      obtain ⟨s, rfl, -⟩ := natural_cases h_start
      by_cases inf : max_drive = .atom "infinity"
      · subst inf
        simp [Erlang.erlang.«/=/2», Lynx.Term.equal_eq_decide]
      · simp [eq_atom_ne inf] at h_max
        obtain ⟨m, rfl, -⟩ := natural_cases h_max
        by_cases le : m ≤ s <;> simp [le, Erlang.erlang.«/=/2», Lynx.Term.equal_eq_decide]
      """

    law breaks_add_no_error_when_every_vehicle_type_keeps_the_rules(errors, vehicle_types),
      requires: keep_break_rules?(vehicle_types),
      ensures: Breaks.validate(errors, %Model{vehicle_types: vehicle_types}) == errors,
      proof: ~LEAN"""
      obtain ⟨xs, rfl, each⟩ :=
        keep_break_rules_list vehicle_types (by simpa [«breaks_add_no_error_when_every_vehicle_type_keeps_the_rules:requires/2»] using requires)
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      have limit := fun errors message => add_invalid_none d errors
        (.function false "Elixir.ExVrp.Breaks" "non_positive_limit?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).1])
      have integer := fun errors message => add_invalid_none d errors
        (.function false "Elixir.ExVrp.Breaks" "non_integer_duration?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.1])
      have horizon := fun errors message => add_invalid_none d errors
        (.function false "Elixir.ExVrp.Breaks" "non_natural_horizon?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.2.1])
      have duration := fun errors message => add_invalid_none d errors
        (.function false "Elixir.ExVrp.Breaks" "mismatched_duration?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.2.2.1])
      have carry := fun errors message => add_invalid_none d errors
        (.function false "Elixir.ExVrp.Breaks" "carry_overruns?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.2.2.2])
      simp [«breaks_add_no_error_when_every_vehicle_type_keeps_the_rules:ensures/2», Elixir.ExVrp.Breaks.«validate/2»,
        Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, Elixir.ExVrp.Breaks.«non_positive_limit_message/0»,
        Elixir.ExVrp.Breaks.«non_integer_duration_message/0», Elixir.ExVrp.Breaks.«non_natural_horizon_message/0»,
        Elixir.ExVrp.Breaks.«mismatched_duration_message/0», Elixir.ExVrp.Breaks.«carry_overruns_message/0»,
        limit, integer, horizon, duration, carry]
      """

    law rests_add_no_error_when_every_vehicle_type_keeps_the_rules(errors, vehicle_types),
      requires: keep_rest_rules?(vehicle_types),
      ensures: Rests.validate(errors, %Model{vehicle_types: vehicle_types}) == errors,
      proof: ~LEAN"""
      obtain ⟨bound, requires⟩ := requires
      obtain ⟨xs, rfl, each⟩ :=
        keep_rest_rules_list _ vehicle_types
          (by simpa [«rests_add_no_error_when_every_vehicle_type_keeps_the_rules:requires/2»] using requires bound (Nat.le_refl _))
      refine ⟨2, fun depth deep => ?_⟩
      obtain ⟨e, rfl⟩ : ∃ e, depth = e + 1 + 1 := ⟨depth - 2, by omega⟩
      have rule := fun errors message => add_invalid_none (e + 1) errors
        (.function false "Elixir.ExVrp.Rests" "not_a_duty_rule?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).1])
      have limit := fun errors message => add_invalid_none (e + 1) errors
        (.function false "Elixir.ExVrp.Rests" "non_positive_limit?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.1])
      have duration := fun errors message => add_invalid_none (e + 1) errors
        (.function false "Elixir.ExVrp.Rests" "non_integer_duration?" 1 #[]) message xs
        (fun x mem => by simp [non_integer_duration_depth e bound, (each x mem).2.2.1])
      have half := fun errors message => add_invalid_none (e + 1) errors
        (.function false "Elixir.ExVrp.Rests" "half_configured?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.2.2.1])
      have carry := fun errors message => add_invalid_none (e + 1) errors
        (.function false "Elixir.ExVrp.Rests" "carry_overruns?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.2.2.2.1])
      have reduced := fun errors message => add_invalid_none (e + 1) errors
        (.function false "Elixir.ExVrp.Rests" "invalid_reduced_rests?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.2.2.2.2.1])
      have extended := fun errors message => add_invalid_none (e + 1) errors
        (.function false "Elixir.ExVrp.Rests" "invalid_extended_drives?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2.2.2.2.2.2])
      simp [«rests_add_no_error_when_every_vehicle_type_keeps_the_rules:ensures/2», Elixir.ExVrp.Rests.«validate/2»,
        Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, Elixir.ExVrp.Rests.«not_a_duty_rule_message/0»,
        Elixir.ExVrp.Rests.«non_positive_limit_message/0», Elixir.ExVrp.Rests.«non_integer_duration_message/0»,
        Elixir.ExVrp.Rests.«half_configured_message/0», Elixir.ExVrp.Rests.«carry_overruns_message/0»,
        Elixir.ExVrp.Rests.«invalid_reduced_rests_message/0», Elixir.ExVrp.Rests.«invalid_extended_drives_message/0»,
        rule, limit, duration, half, carry, reduced, extended]
      """

    law extended_drive_adds_no_error_when_every_vehicle_type_keeps_the_rules(errors, vehicle_types),
      requires: keep_extended_drive_rules?(vehicle_types),
      ensures: ExtendedDrive.validate(errors, %Model{vehicle_types: vehicle_types}) == errors,
      proof: ~LEAN"""
      obtain ⟨xs, rfl, each⟩ :=
        keep_extended_drive_rules_list vehicle_types
          (by simpa [«extended_drive_adds_no_error_when_every_vehicle_type_keeps_the_rules:requires/2»] using requires)
      refine ⟨1, fun depth deep => ?_⟩
      obtain ⟨d, rfl⟩ : ∃ d, depth = d + 1 := ⟨depth - 1, by omega⟩
      have invalid := fun errors message => add_invalid_none d errors
        (.function false "Elixir.ExVrp.ExtendedDrive" "invalid?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).1])
      have start := fun errors message => add_invalid_none d errors
        (.function false "Elixir.ExVrp.ExtendedDrive" "starts_at_or_past_max_drive?" 1 #[]) message xs
        (fun x mem => by simp [(each x mem).2])
      simp [«extended_drive_adds_no_error_when_every_vehicle_type_keeps_the_rules:ensures/2»,
        Elixir.ExVrp.ExtendedDrive.«validate/2», Lynx.Term.getMapKeys, Lynx.Term.compareExact_atoms, invalid, start]
      """
  end

  property "the laws hold on generated terms" do
    check all(
            drive <- field(),
            work <- field(),
            duration <- field(),
            carries <- list_of(field(), length: 3),
            rule_fields <- list_of(field(), length: 6),
            rule <- one_of([constant(nil), field(), constant(:rule)])
          ) do
      [a, b, c] = carries
      [r, d, dr, dc, drc, da] = rule_fields
      duty_rule = if rule == :rule, do: rule(r, d, dr, dc, drc, da), else: rule

      for law <- [
            fn -> a_limit_between_breaks_is_positive_or_infinity(drive, work) end,
            fn -> a_break_duration_is_positive_exactly_with_a_limit(drive, work, duration) end,
            fn -> a_carry_between_breaks_stays_within_its_limit(drive, work, a, b, c) end,
            fn -> a_duty_rule_is_nil_or_a_duty_rule(duty_rule) end,
            fn -> without_a_duty_rule_no_rest_rule_applies(drive, work) end,
            fn -> a_duty_limit_is_positive_or_infinity(d, dr) end,
            fn -> a_rest_and_its_carries_are_naturals(r, dc, drc, da) end,
            fn -> a_duty_limit_needs_a_rest_and_a_break_limit(r, d, dr, drive, work) end,
            fn -> a_duty_carry_stays_within_its_limit(d, dr, dc, drc, da) end,
            fn -> an_extended_drive_has_a_natural_start_and_unit_cost(r, d) end,
            fn -> an_extended_drive_is_nil_or_an_extended_drive(rule) end,
            fn -> an_extended_drive_starts_below_a_finite_max_drive(r, d, dr) end,
            fn ->
              breaks_add_no_error_when_every_vehicle_type_keeps_the_rules([], [breaks(drive, work, duration, a, b, c)])
            end,
            fn -> rests_add_no_error_when_every_vehicle_type_keeps_the_rules([], [rests(duty_rule, drive, work)]) end,
            fn ->
              extended_drive_adds_no_error_when_every_vehicle_type_keeps_the_rules([], [
                extended(%ExtendedDrive{start: r, unit_cost: d}, dr)
              ])
            end
          ] do
        assert holds_or_out_of_domain?(law)
      end
    end
  end

  defp field, do: one_of([constant(:infinity), constant(nil), integer(-3..3), integer(), float(), atom(:alphanumeric)])

  defp holds_or_out_of_domain?(law) do
    law.()
  rescue
    ArgumentError -> true
  end

  def keep_rest_rules?([vehicle_type | rest]) do
    case {Rests.not_a_duty_rule?(vehicle_type), Rests.non_positive_limit?(vehicle_type),
          Rests.non_integer_duration?(vehicle_type), Rests.half_configured?(vehicle_type),
          Rests.carry_overruns?(vehicle_type), Rests.invalid_reduced_rests?(vehicle_type),
          Rests.invalid_extended_drives?(vehicle_type)} do
      {false, false, false, false, false, false, false} -> keep_rest_rules?(rest)
      _broken -> false
    end
  end

  def keep_rest_rules?([]), do: true
  def keep_rest_rules?(_other), do: false

  def keep_extended_drive_rules?([vehicle_type | rest]) do
    case {ExtendedDrive.invalid?(vehicle_type), ExtendedDrive.starts_at_or_past_max_drive?(vehicle_type)} do
      {false, false} -> keep_extended_drive_rules?(rest)
      _broken -> false
    end
  end

  def keep_extended_drive_rules?([]), do: true
  def keep_extended_drive_rules?(_other), do: false

  def keep_break_rules?([vehicle_type | rest]) do
    case {Breaks.non_positive_limit?(vehicle_type), Breaks.non_integer_duration?(vehicle_type),
          Breaks.non_natural_horizon?(vehicle_type), Breaks.mismatched_duration?(vehicle_type),
          Breaks.carry_overruns?(vehicle_type)} do
      {false, false, false, false, false} -> keep_break_rules?(rest)
      _broken -> false
    end
  end

  def keep_break_rules?([]), do: true
  def keep_break_rules?(_other), do: false

  def breaks(drive, work, duration, drive_carry, work_carry, work_after) do
    %VehicleType{
      num_available: 1,
      capacity: [],
      max_drive_between_breaks: drive,
      max_work_between_breaks: work,
      break_duration: duration,
      drive_carry_in: drive_carry,
      work_carry_in: work_carry,
      work_after_end: work_after
    }
  end

  def horizons(shift, max_drive) do
    %VehicleType{num_available: 1, capacity: [], shift_duration: shift, max_drive: max_drive}
  end

  def rests(rule, drive, work) do
    %VehicleType{
      num_available: 1,
      capacity: [],
      max_drive_between_breaks: drive,
      max_work_between_breaks: work,
      duty_rule: rule
    }
  end

  def rule(rest, max_duty, max_drive, duty_carry, drive_carry, duty_after) do
    %DutyRule{
      rest_duration: rest,
      max_duty: max_duty,
      max_drive: max_drive,
      duty_carry_in: duty_carry,
      drive_carry_in: drive_carry,
      duty_after_end: duty_after
    }
  end

  def extended(extended_drive, max_drive) do
    %VehicleType{num_available: 1, capacity: [], extended_drive: extended_drive, max_drive: max_drive}
  end

  def limit?(limit), do: limit == :infinity or (is_integer(limit) and limit > 0)

  def natural?(value), do: is_integer(value) and value >= 0

  def horizon?(value), do: value == :infinity or natural?(value)

  def over?(_carry, :infinity), do: false
  def over?(carry, limit), do: carry > limit
end
