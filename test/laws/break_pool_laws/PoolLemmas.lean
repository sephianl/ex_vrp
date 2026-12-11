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

/-- `xs` consed onto `tail`, as `xs ++ tail` builds it. -/
def prepend : List Term → Term → Term
  | [], tail => tail
  | x :: xs, tail => .cons x (prepend xs tail)

@[simp] theorem prepend_nil (xs : List Term) : prepend xs .nil = Term.list xs := by
  induction xs <;> simp_all [prepend]

theorem append_list (xs : List Term) (tail : Term) :
    Erlang.erlang.«++/2» (Term.list xs) tail = .ok (prepend xs tail) := by
  induction xs <;> simp_all [Erlang.erlang.«++/2», prepend]

/-- A term whose length returns is a proper list of that length. -/
theorem length_list : ∀ (t v : Term), Erlang.erlang.«length/1» t = .ok v →
    ∃ xs : List Term, t = Term.list xs ∧ v = .integer xs.length
  | .nil, v, h => ⟨[], rfl, by simp_all [Erlang.erlang.«length/1»]⟩
  | .cons x tail, v, h => by
    cases hl : Erlang.erlang.«length/1» tail with
    | error e => simp [Erlang.erlang.«length/1», hl] at h
    | ok w =>
      obtain ⟨xs, rfl, rfl⟩ := length_list tail w hl
      simp [Erlang.erlang.«length/1», hl] at h
      exact ⟨x :: xs, rfl, by simp [← h]⟩
  | .integer _, v, h | .float _, v, h | .atom _, v, h | .reference _, v, h
  | .function .., v, h | .pid _, v, h | .tuple _, v, h | .map _, v, h
  | .bitstring .., v, h => by simp [Erlang.erlang.«length/1»] at h

theorem prepend_replicate_cons (e acc : Term) (n : Nat) :
    prepend (List.replicate n e) (.cons e acc) = .cons e (prepend (List.replicate n e) acc) := by
  induction n with
  | zero => rfl
  | succ n ih => simp [List.replicate_succ, prepend, ih]

theorem duplicate3 (e : Term) : ∀ (n : Nat) (acc : Term),
    Elixir.List.«duplicate/3» (.integer n) e acc = .ok (prepend (List.replicate n e) acc)
  | 0, acc => by rw [Elixir.List.«duplicate/3».eq_def]; simp [prepend]
  | n + 1, acc => by
    rw [Elixir.List.«duplicate/3».eq_def]
    have ih := duplicate3 e n (.cons e acc)
    have pred : ((n + 1 : Nat) : Int) - 1 = (n : Int) := by omega
    split
    · rename_i h
      simp at h
      omega
    · simp [pred, ih, prepend_replicate_cons, List.replicate_succ, prepend]

/-- Two mappers that agree on every element, each a natural, sum to the same natural. -/
theorem sum_by_list_agree (dispatch : Dispatcher) (f g : Term) : ∀ (xs : List Term) (A : Int),
    (∀ x ∈ xs, ∃ v : Int, 0 ≤ v ∧ dispatch.pure f #[x] = .ok (.integer v) ∧
      dispatch.pure g #[x] = .ok (.integer v)) →
    ∃ S : Int, 0 ≤ S ∧
      Elixir.Enum.«sum_by_list/3» dispatch (Term.list xs) f (.integer A) = .ok (.integer (A + S)) ∧
      Elixir.Enum.«sum_by_list/3» dispatch (Term.list xs) g (.integer A) = .ok (.integer (A + S))
  | [], A, _ => ⟨0, Int.le_refl _, by simp [Elixir.Enum.«sum_by_list/3»], by simp [Elixir.Enum.«sum_by_list/3»]⟩
  | x :: xs, A, each => by
    obtain ⟨v, hv, hf, hg⟩ := each x (by simp)
    obtain ⟨S, hS, rf, rg⟩ := sum_by_list_agree dispatch f g xs (A + v) (fun y mem => each y (by simp [mem]))
    refine ⟨v + S, by omega, ?_, ?_⟩
    · simp [Elixir.Enum.«sum_by_list/3», hf, rf, Int.add_assoc]
    · simp [Elixir.Enum.«sum_by_list/3», hg, rg, Int.add_assoc]

theorem sum_by_list_eq (dispatch : Dispatcher) (xs : List Term) (external : Bool) (module name : String)
    (captures : Array Term) :
    Elixir.Enum.«sum_by/2» dispatch (Term.list xs) (.function external module name 1 captures) =
      Elixir.Enum.«sum_by_list/3» dispatch (Term.list xs) (.function external module name 1 captures)
        (.integer 0) := by
  cases xs <;> simp [Elixir.Enum.«sum_by/2», Lynx.Except.guard, Lynx.Except.tryWith, Erlang.erlang.«is_function/2»]

theorem rests_all (R : Term) (hR : «pause?/2» R (.atom "true") = .ok (.atom "true")) : ∀ nr : Nat,
    «rests?/2» (Term.list (List.replicate nr R)) (.integer nr) = .ok (.atom "true")
  | 0 => by rw [«rests?/2».eq_def]; simp
  | nr + 1 => by
    have ih := rests_all R hR nr
    have pred : ((nr + 1 : Nat) : Int) - 1 = (nr : Int) := by omega
    rw [«rests?/2».eq_def]
    simp [List.replicate_succ, hR, Lynx.Except.guard, Lynx.Except.tryWith, pred, ih]

theorem pauses_all (B R : Term) (hB : «pause?/2» B (.atom "false") = .ok (.atom "true"))
    (hR : «pause?/2» R (.atom "true") = .ok (.atom "true")) (nr : Nat) : ∀ nb : Nat,
    «pauses?/3» (prepend (List.replicate nb B) (Term.list (List.replicate nr R))) (.integer nb) (.integer nr) =
      .ok (.atom "true")
  | 0 => by rw [«pauses?/3».eq_def]; simpa [prepend] using rests_all R hR nr
  | nb + 1 => by
    have ih := pauses_all B R hB hR nr nb
    have pred : ((nb + 1 : Nat) : Int) - 1 = (nb : Int) := by omega
    rw [«pauses?/3».eq_def]
    split
    · rename_i h
      simp at h
      omega
    · simp [List.replicate_succ, prepend, hB, Lynx.Except.guard, Lynx.Except.tryWith, pred, ih]

theorem appended_prepend (pool nb nr : Term) : ∀ cs : List Term,
    «appended?/4» (Term.list cs) (prepend cs pool) nb nr = «pauses?/3» pool nb nr
  | [] => by rw [«appended?/4».eq_def]; cases pool <;> rfl
  | c :: cs => by
    rw [«appended?/4».eq_def]
    simp [prepend, Lynx.Except.guard, Lynx.Except.tryWith, appended_prepend pool nb nr cs]

/-- `getMapKeys` of one key, in the unfolded form the translated field access takes. -/
theorem lookup_unfolded {key v : Term} {entries : List (Term × Term)}
    (h : Term.getMapKeys [key] (.map entries) = [v]) :
    ((Option.map Prod.snd
        (List.find? (fun entry => decide (Term.compareExact (key.fuel entry.fst) key entry.fst = Ordering.eq))
          entries)).bind fun w => some [w]).getD [] = [v] := by
  simpa [Term.getMapKeys] using h

theorem duplicate2 (e : Term) (n : Nat) :
    Elixir.List.«duplicate/2» e (.integer n) = .ok (Term.list (List.replicate n e)) := by
  simp [Elixir.List.«duplicate/2», Lynx.Except.guard, Lynx.Except.tryWith, duplicate3]

end Elixir.ExVrp.BreakPoolLawsTest
