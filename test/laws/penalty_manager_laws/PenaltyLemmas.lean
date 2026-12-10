module

public import Elixir.ExVrp.PenaltyManagerLawsTest
public import Erlang.program

@[expose] public section

namespace Elixir.ExVrp.PenaltyManagerLawsTest

open Lynx

/-- A boolean as the atom Erlang holds it. -/
def bool (b : Bool) : Term := if b then .atom "true" else .atom "false"

def countTrue : List Bool → Int
  | [] => 0
  | true :: bs => 1 + countTrue bs
  | false :: bs => countTrue bs

theorem registered_list (f : Term) (valid : «registered?/1» f = .ok (.atom "true")) :
    ∃ b bs, f = Term.list ((b :: bs).map bool) := by
  induction f using «registered?/1».induct with
  | case1 x =>
    cases x <;> simp [«registered?/1», Erlang.erlang.«is_boolean/1»] at valid
    rename_i name
    by_cases t : name = "true"
    · exact ⟨true, [], by simp [t, bool]⟩
    · by_cases f : name = "false"
      · exact ⟨false, [], by simp [f, bool]⟩
      · simp [«registered?/1», Erlang.erlang.«is_boolean/1», t, f] at valid
  | case2 x rest notNil ih =>
    cases rest
    case nil => exact absurd rfl notNil
    case cons y ys =>
      simp only [«registered?/1»] at valid
      cases x <;> simp [Erlang.erlang.«is_boolean/1»] at valid
      rename_i name
      by_cases t : name = "true" <;> by_cases f : name = "false" <;> simp [t, f] at valid
      all_goals
        obtain ⟨b, bs, h⟩ := ih valid
        first
        | (subst t; exact ⟨true, b :: bs, by rw [h]; rfl⟩)
        | (subst f; exact ⟨false, b :: bs, by rw [h]; rfl⟩)
    all_goals simp [«registered?/1»] at valid
  | case3 other notSingle notCons => simp_all [«registered?/1»]

theorem count_helper : ∀ bs : List Bool,
    «count/1» (Term.list (bs.map bool)) = .ok (.integer (countTrue bs))
  | [] => by simp [«count/1», countTrue]
  | true :: bs => by simp [«count/1», countTrue, bool, count_helper bs]
  | false :: bs => by simp [«count/1», countTrue, bool, count_helper bs]

def counter : Term :=
  .function false "Elixir.Enum" "-count/2-fun-0-" 2
    #[.function false "Elixir.ExVrp.PenaltyManager" "-updated_penalty/3-fun-0-" 1 #[]]

theorem count_code (d : Nat) : ∀ (bs : List Bool) (acc : Int),
    Elixir.Enum.«-count/2-lists^foldl/2-/3» (Lynx.Dispatcher.ofTable Erlang.program.fun_table (d + 1))
        (Term.list (bs.map bool)) (.integer acc) counter = .ok (.integer (acc + countTrue bs))
  | [], acc => by
    simp [Elixir.Enum.«-count/2-lists^foldl/2-/3», countTrue, counter, Lynx.Except.guard, Lynx.Except.tryWith,
      Erlang.erlang.«is_function/2»]
  | b :: bs, acc => by
    have ih := count_code d bs
    simp only [counter] at ih
    cases b <;> simp [Elixir.Enum.«-count/2-lists^foldl/2-/3», countTrue, counter, bool, ih,
      Elixir.Enum.«-count/2-fun-0-/3», Elixir.ExVrp.PenaltyManager.«-updated_penalty/3-fun-0-/1»,
      Lynx.Except.guard, Lynx.Except.tryWith, Lynx.Term.isMember] <;> (try omega)
    all_goals done

theorem count_eq (d : Nat) (bs : List Bool) :
    Elixir.Enum.«count/2» (Lynx.Dispatcher.ofTable Erlang.program.fun_table (d + 1)) (Term.list (bs.map bool))
        (.function false "Elixir.ExVrp.PenaltyManager" "-updated_penalty/3-fun-0-" 1 #[]) =
      .ok (.integer (countTrue bs)) := by
  have := count_code d bs 0
  cases bs <;> simp_all [Elixir.Enum.«count/2», counter, Lynx.Except.guard, Lynx.Except.tryWith]

theorem count_eq_cons (d : Nat) (b : Bool) (bs : List Bool) :
    Elixir.Enum.«count/2» (Lynx.Dispatcher.ofTable Erlang.program.fun_table (d + 1))
        (Term.cons (bool b) (Term.list (bs.map bool)))
        (.function false "Elixir.ExVrp.PenaltyManager" "-updated_penalty/3-fun-0-" 1 #[]) =
      .ok (.integer (countTrue (b :: bs))) := count_eq d (b :: bs)

theorem ok_bind {α β : Type} (a : α) (f : α → Except Exception β) : (Except.ok a >>= f) = f a := rfl

theorem bind_ok {α β : Type} {x : Except Exception α} {f : α → Except Exception β} {v : β}
    (h : (x >>= f) = .ok v) : ∃ a, x = .ok a ∧ f a = .ok v := by
  cases x with
  | error e => cases h
  | ok a => exact ⟨a, rfl, h⟩

theorem not_true {r : Term} (h : Erlang.erlang.«not/1» r = .ok (.atom "true")) : r = .atom "false" := by
  unfold Erlang.erlang.«not/1» at h
  split at h <;> simp_all [Term.true, Term.false]

theorem lt_false_of_ge {a b : Term} (h : Erlang.erlang.«>=/2» a b = .ok (.atom "true")) :
    Erlang.erlang.«</2» a b = .ok (.atom "false") := by
  simp [Erlang.erlang.«>=/2», Erlang.erlang.«</2»] at h ⊢
  cases c : Term.compare (Term.fuel a b) a b <;> simp_all [Ordering.isGE, Ordering.isLT]

theorem gt_false_of_le {a b : Term} (h : Erlang.erlang.«=</2» a b = .ok (.atom "true")) :
    Erlang.erlang.«>/2» a b = .ok (.atom "false") := by
  simp [Erlang.erlang.«=</2», Erlang.erlang.«>/2»] at h ⊢
  cases c : Term.compare (Term.fuel a b) a b <;> simp_all [Ordering.isLE, Ordering.isGT]

/-- Clipping to `[mn, mx]` with `max` then `min` lands within the bounds when they are ordered. -/
theorem clip_within (x mn mx : Term) (h : Erlang.erlang.«=</2» mn mx = .ok (.atom "true")) :
    ∃ r, (do let a ← Erlang.erlang.«max/2» x mn; Erlang.erlang.«min/2» a mx) = .ok r ∧
      Erlang.erlang.«=</2» mn r = .ok (.atom "true") ∧ Erlang.erlang.«=</2» r mx = .ok (.atom "true") := by
  simp only [Erlang.erlang.«=</2»] at h
  have h' : (Term.compare (Term.fuel mn mx) mn mx).isLE = true := by
    by_cases c : (Term.compare (Term.fuel mn mx) mn mx).isLE = true <;> simp_all
  have self : ∀ t : Term, (Term.compare (Term.fuel t t) t t).isLE = true := by simp
  by_cases ge : (Term.compare (Term.fuel x mn) x mn).isGE = true
  · have mnx : (Term.compare (Term.fuel mn x) mn x).isLE = true := by
      rw [Term.compare_swap]
      cases c : Term.compare (Term.fuel x mn) x mn <;> simp_all [Ordering.isGE, Ordering.swap, Ordering.isLE]
    by_cases le : (Term.compare (Term.fuel x mx) x mx).isLE = true
    · exact ⟨x, by simp [Erlang.erlang.«max/2», Erlang.erlang.«min/2», ge, le],
        by simp [Erlang.erlang.«=</2», mnx], by simp [Erlang.erlang.«=</2», le]⟩
    · exact ⟨mx, by simp [Erlang.erlang.«max/2», Erlang.erlang.«min/2», ge, le],
        by simp [Erlang.erlang.«=</2», h'], by simp [Erlang.erlang.«=</2»]⟩
  · by_cases le : (Term.compare (Term.fuel mn mx) mn mx).isLE = true
    · exact ⟨mn, by simp [Erlang.erlang.«max/2», Erlang.erlang.«min/2», ge, le],
        by simp [Erlang.erlang.«=</2»], by simp [Erlang.erlang.«=</2», le]⟩
    · exact absurd h' le

theorem length_eq : ∀ xs : List Term, Erlang.erlang.«length/1» (Term.list xs) = .ok (.integer xs.length)
  | [] => rfl
  | x :: xs => by simp [Erlang.erlang.«length/1», length_eq xs]

/-- Whether no solution was feasible decides the catch-up branch the same way in the code and the law. -/
theorem catchup_false (n : Int) (target tolerance : Term)
    (law : (do
        let x ← (Except.ok (Term.integer n) : Except Exception Term)
        let y ← Erlang.erlang.«==/2» x (.integer 0)
        match y with
        | Term.atom "false" => pure (Term.atom "true")
        | Term.atom "true" => Erlang.erlang.«=</2» target tolerance
        | other => Except.error (Exception.error (Term.tuple #[Term.atom "case_clause", other]))) =
      Except.ok (Term.atom "true")) :
    n = 0 → Erlang.erlang.«>/2» target tolerance = .ok (.atom "false") := by
  intro zero
  subst zero
  simp [Erlang.erlang.«=</2», Erlang.erlang.«>/2»] at law ⊢
  cases h : Term.compare (Term.fuel target tolerance) target tolerance <;> simp_all [Ordering.isLE]

theorem empty_false_cons (dispatch : Dispatcher) (b : Bool) (bs : List Bool) :
    Elixir.Enum.«empty?/1» dispatch (Term.cons (bool b) (Term.list (bs.map bool))) = .ok (.atom "false") := by
  simp [Elixir.Enum.«empty?/1», Lynx.Except.guard, Lynx.Except.tryWith, Erlang.erlang.«==/2»,
    Lynx.Term.equal_eq_decide]

theorem empty_false (dispatch : Dispatcher) (b : Bool) (bs : List Bool) :
    Elixir.Enum.«empty?/1» dispatch (Term.list ((b :: bs).map bool)) = .ok (.atom "false") := by
  simp [Elixir.Enum.«empty?/1», Lynx.Except.guard, Lynx.Except.tryWith, Erlang.erlang.«==/2»,
    Lynx.Term.equal_eq_decide]

end Elixir.ExVrp.PenaltyManagerLawsTest
