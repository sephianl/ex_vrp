module

public import Elixir.ExVrp.BreakPoolLawsTest
public import Erlang.program

@[expose] public section

namespace Elixir.ExVrp.BreakPoolLawsTest

open Lynx

theorem no_parens_remote_error (value key : Term) :
    ∃ e, Erlang.elixir_erl_pass.«no_parens_remote/2» value key = .ok (.tuple #[.atom "error", e]) := by
  cases value <;> simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]

/-- What `counted?/1` checks of each vehicle type, as Lean facts. -/
def Counted (dispatch : Dispatcher) (x : Term) : Prop :=
  ∃ a b r : Int,
    Term.getMapKeys [.atom "num_available"] x = [.integer a] ∧ 0 ≤ a ∧
    Elixir.ExVrp.Breaks.«per_vehicle/1» dispatch x = .ok (.integer b) ∧ 0 ≤ b ∧
    Elixir.ExVrp.Rests.«per_vehicle/1» x = .ok (.integer r) ∧ 0 ≤ r ∧
    ∃ capacity n, Term.getMapKeys [.atom "capacity"] x = [capacity] ∧
      Erlang.erlang.«length/1» capacity = .ok n

theorem counted_list (dispatch : Dispatcher) (vts : Term)
    (valid : «counted?/1» dispatch vts = .ok (.atom "true")) :
    ∃ xs : List Term, vts = Term.list xs ∧ ∀ x ∈ xs, Counted dispatch x := by
  induction vts using «counted?/1».induct with
  | case1 x rest ih =>
    unfold «counted?/1» at valid
    obtain ⟨e1, h1⟩ := no_parens_remote_error x (.atom "num_available")
    obtain ⟨e2, h2⟩ := no_parens_remote_error x (.atom "capacity")
    cases hk : Term.getMapKeys [.atom "num_available"] x with
    | nil => simp [hk, h1] at valid
    | cons a more =>
      cases more with
      | cons _ _ => simp [hk, h1] at valid
      | nil =>
        cases hb : Elixir.ExVrp.Breaks.«per_vehicle/1» dispatch x <;>
          cases hr : Elixir.ExVrp.Rests.«per_vehicle/1» x <;>
          simp [hk, hb, hr] at valid
        rename_i b r
        cases hc : Term.getMapKeys [.atom "capacity"] x with
        | nil => simp [hk, hc, h2] at valid
        | cons cap more =>
          cases more with
          | cons _ _ => simp [hk, hc, h2] at valid
          | nil =>
            cases hl : Erlang.erlang.«length/1» cap <;> simp [hk, hc, hl] at valid
            rename_i n
            cases a <;> simp [Erlang.erlang.«is_integer/1»] at valid
            rename_i a
            cases b <;> simp [Erlang.erlang.«is_integer/1»] at valid
            rename_i b
            cases r <;> simp [Erlang.erlang.«is_integer/1»] at valid
            rename_i r
            by_cases ha : 0 ≤ a <;> by_cases hb' : 0 ≤ b <;> by_cases hr' : 0 ≤ r <;>
              simp [ha, hb', hr', Lynx.Except.tryWith] at valid
            obtain ⟨xs, rfl, each⟩ := ih valid
            refine ⟨x :: xs, rfl, ?_⟩
            intro y mem
            simp at mem
            rcases mem with rfl | mem
            · exact ⟨a, b, r, hk, ha, hb, hb', hr, hr', cap, _, hc, hl⟩
            · exact each y mem
  | case2 => exact ⟨[], rfl, by simp⟩
  | case3 other notCons notNil => simp_all [«counted?/1»]

end Elixir.ExVrp.BreakPoolLawsTest
