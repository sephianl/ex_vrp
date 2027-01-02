---
name: exvrp-reference
description: ExVRP internals the code docs don't carry — solve pipeline, ILS loop, how each constraint is enforced in the C++ search (penalties, forbidden locations, vehicle locks), warm starts, fork history vs PyVRP, and test/benchmark map. Use before changing the solver, adding a constraint or move operator, or debugging solution quality.
---

# ExVRP Reference

**API surface lives in the code, not here.** Read the `@moduledoc`/`@doc`/`@type` in
`lib/ex_vrp/*.ex` for options, fields and defaults (`vehicle_type.ex`, `client.ex`, `model.ex`,
`solution.ex`, `route.ex`, `solver.ex`). Build/test commands and the force-build gotcha are in
CLAUDE.md; release history in CHANGELOG.md. This file holds what those don't: how things work
inside, why they are the way they are, and what breaks if you forget.

## Layers

```
ExVrp.solve/2 → Solver (multi-start, warm start) → IteratedLocalSearch (Elixir driver, LAHC)
  → ExVrp.Native (Fine NIFs, c_src/ex_vrp_nif.cpp)
  → c_src/ex_vrp/ (vendored PyVRP core) + c_src/ex_vrp/search/ (LocalSearch, operators)
Model → Model.validate/1 → to_problem_data → C++ ProblemData (immutable, shared_ptr resource)
```

## Solve Pipeline (`Solver.solve/2`)

1. Options merged; `stop_fn` built early — `max_runtime`'s clock starts at `to_stop_fn/1`, not at
   the first iteration. Stop functions are stateful (Agent-backed).
2. `Model.to_problem_data` → `create_problem_data`.
3. `PenaltyManager.init_from(problem_data)` calibrates initial penalties. Prize-collecting boosts
   `tw_penalty` so one minute of time warp costs about one prize.
4. `create_local_search(pd, seed)` — persistent resource; neighbours computed once.
5. Initial solution: empty solution + `local_search_search_run` (search only, no perturbation) —
   or a warm start from `:initial_routes` (per vehicle type: flat client list, or
   `{:trips, [...]}` for multi-trip; see the option's `@doc`). Structurally invalid seeds warn and
   fall back to cold. An infeasible seed is **trimmed** by dropping the least-violating visits
   (`Solver` trim, 0.12.1): each candidate is rebuilt through `WarmStart.from_trips/1`, the same
   conversion `Solution.warm_start/1` exposes, so multi-trip routes keep their reloads. The trim ranks by
   `violation_score/1` — completeness and group feasibility first, because dropping only worsens
   those.
6. `num_starts` ILS chains in parallel (`:auto` = `div(schedulers_online, 2)`), best kept. Ours,
   not upstream (single trajectory).

### ILS loop (`iterated_local_search.ex`)

Per iteration: maybe_restart → `local_search_run` (perturb + search) → LAHC accept → register
with PenaltyManager (adjusts every 100 solutions, `solutions_between_updates`, toward 65%
feasible) → progress callback (~1s).

- **PenaltyManager** registers the candidate's *overall* feasibility for every dimension, so an
  infeasibility that no penalty prices (a missing required client, a group violation) still
  raises the load, time-warp and distance penalties together. The load penalty starts at
  `max_penalty`, unlike PyVRP's calibrated start.
- **`max_runtime:` alone still stops at `max_iterations`** (default 10_000): `build_stop_fn`
  combines both with `any`. Pass `:stop` when the iteration cap must not bind.

- **Best** compares `cost()` (`:infinity` if infeasible). **Acceptance** compares
  `penalised_cost()` against both the late (history) and current cost.
- **exhaustive_on_best** (default true, PyVRP #988): each new best gets a non-perturbing polish.
- **Restart** at `Params.max_no_improvement` = **800** (upstream 150_000; rationale at
  `iterated_local_search.ex` `Params`): reset current to best (fresh solution if best is
  infeasible), clear LAHC history, keep iterating. A restart is not a stop.

Two limiters, easy to confuse: the restart counter resets on new best **and** on restart;
`StoppingCriteria.no_improvement(N)` cancels the whole solve and resets **only** on new best.
Zelo sets `N = max(2000, n*50)` alongside `max_runtime`, so a stalled chain gets roughly
`N / 800` restarts before Zelo cancels it. ex_vrp's benchmarks use `max_runtime` only and do not
reproduce that cancel.

## Constraint Mechanisms

| Need                       | Mechanism                                                                | Enforced as                                            |
| -------------------------- | ------------------------------------------------------------------------ | ------------------------------------------------------ |
| Capacity, multi-dim        | `capacity`, `delivery`/`pickup`                                          | penalty (load)                                         |
| Time windows, shifts       | client/vehicle/depot `tw_*`, `shift_duration`, overtime fields           | penalty (time warp)                                    |
| Route length cap           | `max_duration` — net elapsed time, waiting included                      | penalty (time warp)                                    |
| Priced driving below a cap | `extended_drive` (`ExVrp.ExtendedDrive`) under `max_drive`               | objective, inside the duration cost like overtime      |
| Distance caps              | `max_distance`, `max_distance_per_trip` (resets at each reload)          | penalty                                                |
| Driver breaks              | `forbidden_windows` on VehicleType (vehicle idle in window)              | local patch, see its tests                             |
| Breaks between limits      | `max_drive/work_between_breaks` + `break_duration`, pooled break clients | search: virtual breaks; `BreakRepair` places real ones |
| Multi-trip                 | `reload_depots`, `max_reloads`, depot `reload_cost`                      | structure + cost                                       |
| Optional clients           | `prize > 0`, `required: false`                                           | objective                                              |
| At most / exactly one of   | ClientGroup (`required`; always mutually exclusive)                      | structure                                              |
| Same vehicle               | SameVehicleGroup; types sharing a non-empty `name` count as one vehicle  | feasibility (`isGroupFeas_`) + flat 500,000 penalty    |
| One of several fleets      | `exclusive_vehicle_groups`: types of a group may not be used together    | `mayOpen` + re-type/augment moves + 500,000 penalty    |
| Soft zone cost             | `Model.set_penalties/2` per (profile, location)                          | objective (penalty channel)                            |
| Hard zone ban              | `Model.set_forbidden/2` per profile                                      | pruned in search                                       |
| Keep client on its vehicle | `Model.set_vehicle_locks/2` per location → vehicle type                  | objective (penalty channel)                            |
| Fewer vehicles             | VehicleType `fixed_cost`, charged once per vehicle used                  | objective                                              |
| Pickup then delivery       | `Model.add_shipment/4` ties two clients                                  | structure (moves that break it are never made)         |

Locations carry **no coordinates**: distance matrices (one per profile) are mandatory;
`Model.set_euclidean_matrices/2` derives them explicitly in location order (depots first).
`Model.set_profiles/2` lets profiles share a matrix pair and replace one row each (Zelo's depot
row dated per departure hour): `ProblemData::distanceMatrix(profile)` is then a `MatrixView`
over the shared `Matrix`, and a matrix may be a binary of little-endian int64s (`ExVrp.Matrix`),
which the NIF copies rather than walks.
Never encode unreachability as a huge distance — the `1_000_000_000` sentinel is not a contract;
use `set_forbidden/2`.

### Penalty channel (`set_penalties/2`, vehicle locks)

A **real objective term**, not an infeasibility penalty: it survives on feasible solutions and a
big enough prize outbids it. Node-additive, so every move prices it through the same path:
`ProblemData::penalty(profile, loc) + lockPenalty(vehicleType, loc)` feeds search-route
`cumPenalty`, `ClientSegment`, `SegmentBetween`, and the solution-side `Route` constructor.
`Solution.penalty_cost/1` is the channel total; `lock_cost/1` its lock share.

- **Adding a term to the channel:** every one of those four sites must see it, or move deltas
  diverge from solution cost (`SANITIZE=1` asserts `costAfter == costBefore + deltaCost`).
- **`SegmentBetween` recompute:** crossing routes must re-price when the **vehicle type** differs,
  even with equal profiles — locks key on vehicle type (one Zelo vehicle = one vehicle type,
  `num_available: 1`). `SegmentAfter`/`SegmentBefore` stay within their own route.
- Vehicle locks replaced the 0.12.2 trick of holding a dock with a whole-route same-vehicle group
  (and its perturbation guard, removed in 0.13.0).

### Breaks between limits

`ExVrp.Breaks` appends a shared pool of break clients (no location, zero matrix rows) after the
user's clients. Breaks are route nodes but never neighbours, so no operator places one. Two prices
of the same route coexist, and mixing them up is the trap:

- **Search price** (`search::Route`, `Proposal::duration()`): a stretch no break covers is charged
  as the breaks it lacks (`DriveClock::missing`, max over both clocks) appended before the end
  depot, through the shared `Route::summarise()`. Clock overrun is **not** time warp here. `k`
  depends on the proposal, so it is never cached in `durAt/durBefore/durAfter`.
- **True price** (`ex_vrp::Route`, what the ILS sees): overrun is time warp. `BreakRepair`
  materialises virtual breaks whenever that lowers true overrun, _whatever the delta_, and
  releases a break only if true overrun does not grow — change either rule and it oscillates or
  strips needed breaks. `LocalSearch` repairs breaks after every round and before every `unload()`.
  The in-loop repair pays for itself (moving it after the loop lost 0.6–4% at equal time: the
  search needs real breaks in place to see where a break costs nothing), but search and repair can
  return each other to the same solution, so a round that moved breaks only earns another round
  if it lowered `LocalSearch::penalisedCost()`.
- Their zero matrix rows make a break every client's "nearest" location, so anything that ranks
  locations must skip them: the C++ `build_neighbours`, and `SearchSpace::setNeighbours`, which
  rejects a neighbourhood that lists one.
- Breaks are not clients: `numClients()`/`empty()` and `Proposal::empty()` skip them, so operator
  fixed-cost terms must count clients, not ask whether the next node is a depot (SwapTails,
  Exchange). Delta exactness is covered by `break_nodes_test.exs` and SANITIZE's
  `costAfter == costBefore + deltaCost`.
- **Rests** (0.16.0) are break clients flagged `isRest` that last
  `VehicleType::restDuration` instead of `breakDuration`, through `ProblemData::pauseDuration`,
  which reads the packed `isRest_` rather than the wide `Client`. Every path that prices a break
  node must go through it, and `SegmentBetween::durationWithBreaks`
  swaps both durations when evaluating for another vehicle type. On a vehicle type without a
  rest rule a rest (a warm start's) closes both clocks where its leg begins
  (`BreakPlacement::withRest`), and nothing places or releases one: only `stripBreaks` drops it
  with every break. Covered by `rest_nodes_test.exs`.
- Everything in this section is for vehicle types **without** a rest rule. Under one, the next
  section's walk places breaks too.

### Duty periods and rests (0.20.0; placed while pricing since VRP-22)

A vehicle type's `ExVrp.DutyRule` (`max_duty`, `max_drive`, EU 561 art. 8(2) and 6(1)) bounds
each **duty period**, the time between two rests, with `duty_carry_in`, `drive_carry_in` and
`duty_after_end` joining the first and last, and up to `max_reduced_rests` periods running to
`reduced_max_duty` (art. 8(4)) and `max_extended_drives` driving to `extended_max_drive` (art.
6(1)). The NIF unpacks it into `ProblemData::VehicleType`'s flat fields (`dutyLimits()`). A rule
with a limit needs a break rule and a `rest_duration` (`ProblemData.cpp`,
`ExVrp.Rests.validate/2`). `ExVrp.Rests.per_vehicle/1` sizes the rest pool, appended after the
breaks by `ExVrp.Breaks.append_pool/1`.

- **`PauseWalk`** (`PauseWalk.h`) walks a route from its start and places its breaks and rests
  as late as possible, part-way along a leg where a clock or the period runs out: a break where
  a break clock does, a rest where the period's duty or driving does, a rest instead of a break
  that would end past the period's duty, a rest on arrival when that leaves less excess or the
  vehicle waits a rest's length anyway. Reduced and extended periods go to the first periods that
  need them; the last period never runs reduced, so a rest on arrival at the end depot ends it.
  Each period is measured as a `DurationSegment` of its own (waiting before its first visit
  lengthens the rest, waiting inside it is duty), so the walk does not depend on when the route
  starts. `RestedFold` builds the route's own `DurationSegment` with each pause as untimed
  service. What no pause fixes (a service longer than a period) is duty excess, time warp.
- **One price everywhere:** `ex_vrp::Route::walkPauses`, `search::Route::updatePauses` and
  `Proposal::walkPauses` all walk. The search route caches the walk's state per node, the
  rested segment before and after each node, and the excess so far; a proposal resumes at the
  end of the head it keeps and, on a tail of its own route it ends with, joins the cached rest
  once its state equals the route's at a node (`PauseWalk::State::operator==`). The pause-free
  bound in `foldDuration` still prunes first: pauses only lengthen a route.
- **Pause nodes:** a search route under a rest rule holds none (`Solution::load` strips them,
  `BreakRepair` strips any a move brings); `Solution::unload` writes the walk's pauses out from
  the free pool, and the walk takes pause nodes already on a route where its next pause of that
  kind would fall, so walking the written route again gives the same pauses. `Route.breaks/1`
  reports each one's `drive_before` on its leg.
- `max_drive` stays a whole-route cap beside the per-period one. Rest-free models never walk.
- **Known gap:** forbidden windows with a rest rule are corrected in the search route's own
  forbidden-window pass without the walk's pauses.
- **Warm starts:** `Solution.warm_start/1` returns rests as `:rest` markers (the pool's indices
  shift with the model); `WarmStart.place_pauses/2` gives each one of the model's rest clients,
  hand-placed ones included.

### Forbidden locations (`set_forbidden/2`)

Hard: pruned, never priced, so no prize reaches it. Enforced only in the search layer, so every
path that places a client checks `ProblemData::isAllowed` itself: `Solution::insert`, in-place
swaps, `improveWithMultiTrip`, `insertConstrainedFirst`, route operators (`mayExchangeClients`),
and node operators — subtly, `Exchange<2,*>` carries `n(U)` and `SwapTails` whole tails, so the
gate reads `spanU()`/`spanV()`/`affectsEntireTail()`. **Any new move operator must be gated.**
`Solution.num_forbidden_visits/1` is the backstop; it is deliberately not part of `feasible?/1`
(no penalty gradient, so the search could not repair it). `Solution::insert` has several
candidate loops (regular, empty route, new trip); each must ask `isReachable` and
`isCompatibleRoute` — the new-trip loop once did not (VRP-36).

### Shipments (`add_shipment/4`)

Two ordinary clients plus a pairing (`ProblemData::Shipment`), not upstream's separate index
space: every client-keyed feature (penalties, locks, forbidden, same-vehicle groups, neighbours)
applies to each half unchanged. The invariant: **a routed delivery has its pickup earlier on the
same route and trip**. A pickup alone is valid; its goods ride back to the depot.

- **Load needs no new segment type.** `ProblemData::shipmentLoad` is +amount at the pickup and
  −amount at the delivery, added to the client's pickup by the `LoadSegment(data, client, dim)`
  constructor, which every client segment goes through. Vidal's merge is exact for a negative
  pickup. It is why a shipment cannot cross a reload: `finalise` drops the amount on board.
- **Search side.** Each `Route::Node` of a half knows its `partner()` (set by `search::Solution`).
  `Route::isShipmentClosed` (a moved segment takes both halves or neither),
  `Route::keepsShipmentOrder` (a same-route relocate keeps the pickup first: that is how a half
  moves alone) and `Route::carriesShipmentAfter` (no tail swap or reload depot cuts a pair) gate
  `Exchange`, `SwapTails`, `RelocateWithDepot` and the multi-trip passes. Removal goes through
  `Route::removeWithDependents`, and `removeCost` prices a pickup with its delivery.
  `search::Solution::insert` inserts a delivery after its pickup, or the pair together; an
  unrouted pickup whose delivery is unrouted too tries the pair first (`insertShipment`) and goes
  alone only if that does not improve. `RelocateShipment` moves a pair across routes. Both try the
  delivery directly after the pickup or after one of the delivery's own granular neighbours, not
  at every later position: the full scan cost ~30% of a production iteration.
- **Full days.** On an oversubscribed prize-collecting day nothing inserts profitably at a local
  optimum, and a delivery can only go after its pickup on that pickup's route, so it loses to
  clients that fit anywhere. `LocalSearch::insertAfterPickupEjecting` lets an unrouted delivery in
  at its cheapest place after its pickup by ejecting the optional client on that route whose
  removal makes room best (`insertEjectingCost`). `inplaceCost` prices a shipment half like any
  client, except a delivery away from its pickup's trip or a pickup with its delivery on board.
  `prodship_seed_410081_hang` is the instance that shows it (8 → 10–13 of 57 deliveries).
- **Any new move operator must keep pairs together**, like the forbidden-location gate above.
  `SANITIZE=1` builds assert `LocalSearch::shipmentsIntact` after every node-operator move
  (`applyImproving`) only: route operators, insert paths, perturbation and the post-search
  passes go unchecked.
- **Crossing a reload is the follow-up** (ZELO-4290): drop-and-reload at a depot, priced as a
  depot delivery on the delivery's trip.

### Validation

`Model.validate/1` must return `{:error, messages}` for any malformed input — never raise, never
reach the NIF with something it would crash on. Out-of-range indices are errors at both layers,
never silent drops. Messages that interpolate user input use `inspect/1`.

Some checks still live only in C++ (non-first vehicle types' capacity length, `initial_load >
capacity`, shipment/group conflicts): those throw out of `to_problem_data` instead of returning
`{:error, _}`. Move a check into `validate/1` whenever one of them bites.

## Implicit Invariants

What the code relies on without checking it in release builds. The full catalog, with evidence,
is Slipstream doc VRP-D2; these are the ones a change is most likely to break.

- **Asserts exist only under `SANITIZE=1`.** Release is `-O3 -DNDEBUG`: `Measure` overflow
  checks, ProblemData index bounds, the load-penalty vector length and
  `costAfter == costBefore + deltaCost` are all compiled out. Integer safety is `ExVrp.Magnitudes`
  (values ≤ 2^44, unit-cost products ≤ 2^60); only infeasibility penalties saturate in C++
  (2^50 per term, where the search loses its gradient).
- **Every segment-merge input is ≥ 0.** `durationFloor`, `deltaFloor` and the `deltaCost` prunes
  depend on it.
- **Duration is gross or net.** `DurationSegment::duration()` includes time warp; `max_duration`
  and duty bound `duration - timeWarp`. Pick deliberately.
- **`deltaCost(..., exact=false)` returning `false` holds a lower bound, not the delta.** Only
  read it as "reject". `deltaCost` leaves out fixed vehicle cost, reload cost and group
  penalties: each operator adds its own.
- **`penalisedCost` does not price** missing required clients, client-group violations or
  forbidden visits; `isFeasible` does require completeness. The search sums penalised cost per
  route, the solution applies penalties to summed excess: they differ by truncation and
  saturation, and only the search figure matches the deltas.
- **Operators:** `evaluate()` needs both routes `update()`d; `apply()` may touch only U's and
  V's routes; `RelocateWithDepot`/`RelocateShipment` apply their last evaluation, so apply
  straight after it. A cached operator clears `RemovalDelta` in `init()` (it keys on the cost
  evaluator's address, which a new evaluator can reuse).
- **Route caches** (segments, pause walk, `numUpdates_`-keyed caches) are fresh only after
  `update()`. Client node pointers are stable; depot node pointers are not (a depot insert can
  reallocate the route's `depots_`).
- **One search route per available vehicle**, grouped by type in type order. "Empty" means no
  clients: reload depots and breaks may remain.
- **Termination is by caps** (15 passes, 15 intensify steps, 15 outer rounds, 5 s), not
  convergence. An unrouted client gets one insert attempt per call. `LocalSearch::search()` with
  `timeout_ms = 0` has **no** deadline; `operator()` turns 0 into 5 s.
- **Same-vehicle gate** reads U, V, n(U), n(V) only: enough while the largest Exchange span is 2.
  An `Exchange<3,*>` needs it widened, like the forbidden gate's `spanU()`/`spanV()`.
- **Determinism** needs explicit `num_starts`, no runtime limit or deadline hit, and no
  EliteBoard. Seeds are truncated to `uint32`.
- **`ProblemData` never moves** (`MatrixView` holds raw row pointers); one ProblemData per solve,
  as `local_search_run` never checks a solution belongs to its resource's.

## Fork Point & Upstream Divergence

### Why there is no genetic algorithm (settled — stop re-deriving this)

**PyVRP dropped it, not us.** v0.13.0 replaced hybrid genetic search with ILS + late-acceptance
hill-climbing and deleted `SubPopulation`, SREX crossover, broken-pairs-distance diversity, the
`repair` module (#970) and its infeasible-solution booster. Timeline: PR #778 "Iterated local
search" merged 2025-12-22 (closing #533) → **ExVRP's first commit `d97ad57`, already ILS, already
no `crossover/`** → v0.13.0 tagged 2026-01-15. Verified against the v0.14.0 tree:
`IteratedLocalSearch.py` present; no `GeneticAlgorithm.py`, `Population.py`, `crossover/`,
`diversity/`.

Upstream's reasons: ILS is "conceptually much simpler" (#533), and it wins where users operate —
v0.13.0 notes claim _"better solution quality when solving with limited runtimes (up to a few
minutes) and/or large instances (already from 500 clients)"_; #778 reports MDVRPTW 10-min gap
1.72% → 0.90%. Population diversity compounds over millions of iterations; a 60-second solve runs
~10k. That short-budget regime is Zelo's.

Two traps:

1. **The paper contradicts the code.** PyVRP's citation — Wouda, Lan & Kool (2024), _INFORMS J.
   Computing_ 36(4):943-955, doi:10.1287/ijoc.2023.0055 — says it "implements hybrid genetic
   search." It predates v0.13.0; anything citing PyVRP ≥ 0.13 misdescribes what it ran.
   `introduction_to_hgs.html` now 404s.
2. **"Not genetic" understates the inheritance.** Only the population layer died. The _hybrid_
   half of HGS is intact here: Exchange/2-opt/relocate with concatenation-based delta evaluation,
   the Toth-Vigo granular neighbourhood, and the dynamic penalty scheme targeting ~65% feasible.
   We still run Vidal's algorithm, driven by restart + LAHC instead of a gene pool.

### What we changed vs inherited

| Thing                        | ex_vrp      | PyVRP @ fork   | PyVRP today      | Notes                                                                                                                |
| ---------------------------- | ----------- | -------------- | ---------------- | -------------------------------------------------------------------------------------------------------------------- |
| Driver                       | Elixir      | Python         | Python           | Faithful; upstream's `cpp/` never had an ILS driver either                                                           |
| `num_neighbours`             | 50          | 50             | 50               | Faithful since 0.23.0 (was 60): 25–35% more iterations at 10k stops, production neutral                              |
| `weight_time_warp`           | 1.0         | 1.0            | removed          | Inherited                                                                                                            |
| `weight_wait_time`           | 0.2         | 0.2            | 0.2              | Faithful                                                                                                             |
| SwapStar                     | **removed** | off by default | operator removed | Ours: 21 instances × 4 seeds, no gain beyond noise, throughput −13% (−33–90% on large)                               |
| Restart `max_no_improvement` | **800**     | 150_000        | 150_000          | Ours (`c169cd0`): upstream's assumes millions of iterations; 153-order instance: 3–6 restarts/start, +29% iterations |
| `exhaustive_on_best`         | on          | post-fork #988 | present          | Ported; short-budget A/B slightly negative — validate at prod budgets                                                |
| LAHC history                 | 300         | 300            | 300              | Faithful since 0.23.0 (was 500)                                                                                      |
| Penalty increase / decrease  | 1.5 / 0.95  | 1.5 / 0.95     | 1.5 / 0.95       | Faithful since 0.23.0 (was 1.25 / 0.85)                                                                              |
| LAHC threshold while filling | **best**    | initial        | initial          | Ours: with restart 800, the initial solution's cost accepts nearly everything after every restart; production −3.3% |
| Prize in neighbour proximity | **dropped** | subtracted     | subtracted       | Ours (0.19.2): a prize gap far above edge costs put every high-prize client in every list; −2.7–5.7% on mixed days   |

Local feature patches in the vendored core (not upstream lag): same-vehicle groups, forbidden
windows, reload/multi-trip pricing, depot-service removal, penalty channel, forbidden locations,
vehicle locks.

Local speed patch: `CostEvaluator::deltaCost` prices only `ProblemData::loadedDimensions()` (a
copy lives on each `search::Route`, next to its load data), not every load dimension. Exact:
nothing can exceed capacity in a dimension no client or vehicle type loads. Zelo models declare
every capacity type its vehicles carry but the production plannings use one, so 5 of 8 dimensions are
unused: −23–34% instructions per iteration on the production corpus. Tried and dropped: a
delivery prefix sum for `SegmentBetween::load()` on pickup-free dimensions — exact, but no
measurable gain, as long between-segments are rare.

## NIF Layer

Resources are reference-counted `shared_ptr`s: `ProblemData`, `Solution` (holds its
`ProblemData`), `CostEvaluator`, `LocalSearch` (persistent: RNG state + neighbours),
`PerturbationManager`, `RandomNumberGenerator`. `:infinity` → `INT64_MAX` at the NIF boundary.
`local_search_run(..., exhaustive: true)` skips perturbation; `local_search_search_run` is
search-only (initial solution).

## Tests & Benchmarks

Most test files are named for what they cover. The non-obvious ones:

| File                                                | Covers                                                |
| --------------------------------------------------- | ----------------------------------------------------- |
| `warm_start_repair_test.exs`                        | Infeasible warm-start trim                            |
| `multi_trip_test.exs`                               | Reloads, plus `{:trips, ...}` warm starts             |
| `multi_trip_pricing_test.exs`                       | New-trip pricing in `improveWithMultiTrip`            |
| `same_vehicle_group_pricing_test.exs`               | What a split group costs the search                   |
| `penalty_channel_test.exs`, `vehicle_lock_test.exs` | Channel terms: validation, solution cost, move deltas |
| `is_allowed_test.exs`                               | Forbidden-location pruning and operator gating        |
| `shipment_property_test.exs`                        | Shipment precedence and load, from first principles   |
| `oscillation_prevention_test.exs`                   | Prize-collecting insert/remove oscillation            |
| `primitives_test.exs`, `pyvrp_api_test.exs`         | Exact parity with PyVRP's own tests/API               |
| `production_benchmark_test.exs`                     | Real-planning corpus (tagged; excluded by default)    |
| `eu561_regression_test.exs`, `eu561_pending_test.exs` | EU 561 cases on synthetic long-haul weeks (`dev/eu561_corpus/`) |

Benchmark caveats:

- The production corpus (`priv/benchmark_data/production/`, anonymized Model ETF snapshots)
  asserts feasibility + `>= min(400, plannable)` clients under `max_runtime` only — not Zelo's
  stopping regime.
- `dev/ab_benchmark/` `Runner` + `Comparator.compare/4` (0.5% aggregate-objective threshold) back
  `mix bench.run`/`bench.compare`/`bench.smoke`. `Runner` does not vary `ils_params`; to A/B an ILS
  param, write a directed script passing `ils_params:` per variant at equal budget and seed.
- Speed is `Speed` + `SpeedComparison` behind `mix bench.speed`: instructions per iteration at a
  fixed iteration count, counted by Callgrind inside NIF calls only, so exactly repeatable and free
  of the BEAM. The CI A/B counts on GitHub-hosted runners (no PMU there, hence Valgrind rather than
  `perf`; the self-hosted fleet serves only private repos) and fails when the median instance runs
  more than 1% more. Valgrind cannot run the BEAM JIT, so solves run on the interpreter-only Erlang
  of `dev/ab_benchmark/interpreter_erlang.nix`. Iterations within a wall-clock budget are not a
  speed measure: unchanged code swung −8%…+22% per instance on hosted runners. `--cycles` adds
  Callgrind's cache and branch simulation and an estimated cycle count, as repeatable but about
  twice as slow; on a loaded machine keep it to a few schedulers (`elixir --erl "+S 3" -S mix
  bench.speed --cycles`): at sixteen at once beside other runs, instances ran out of memory or
  past the thirty-minute limit. Each instance solves
  with the local search's wall-clock cap lifted, or a slow run could hit it and solve differently.
- Every Mix env's `_build/<env>/lib/ex_vrp/priv` is a symlink to the checkout's one `priv/`, so
  every build in a checkout overwrites the NIF all of its runs load, whatever its
  `MIX_BUILD_PATH`. To measure two NIFs side by side, use two checkouts.
- The release NIF is trained (`task nif:pgo`: `PGO=generate` build, `mix pgo.train`, `PGO=use`
  build, all in one checkout, as GCC keys profiles by absolute object path; PGO builds keep
  their objects in the Makefile's `PGO_OBJ_DIR` so the dev training matches the prod
  precompile).
- EU 561 at long-haul scale is `dev/eu561_corpus/` behind `mix bench.eu561`: seeded synthetic
  weeks (50 / 300 / 2,500 clients, multi-day, every truck its own type, a rule-breaking warm
  start) per rule mode, reporting setup, first three iterations, steady-state ms/iteration,
  clients planned and the search/repair price gap of rests and breaks. Costs are in production
  magnitude on purpose: penalties saturate at `MAX_PENALTY`, and that changes what setup does.
  The CI A/B runs it on both refs (`EU561Comparison`: counts are exact per seed, so deltas are
  the code's; fails only on a crash or a mode losing every feasible seed), and `Speed` counts the
  tiny and medium weeks as `eu561_<size>_<mode>`. The harness is HEAD's on both refs, so it must
  compile against an older solver: no struct literal with a field the base may lack
  (`Benchmark.uncapped/0` uses `struct/2`), and a mode the base lacks is skipped via
  `Fleet.supported?/1`.
- Literature quality is `dev/literature/` behind `mix bench.lit.fetch`/`bench.lit.run`/`bench.lit.report`:
  gaps on PyVRP/Instances (X, HFVRP, MTVRPTWR, MDVRPTW) and CVRPLib (Solomon, Homberger–Gehring
  200, DIMACS ORTEC/Loggi). PyVRP is compared through its _published_ per-version averages
  (`BenchmarkGroup` holds them), not by running it, so a run must follow PyVRP's protocol:
  one core per solve, its per-group budgets scaled by the machine's single-thread PassMark, and
  budget scale 1; anything else the report flags as not comparable. The default `Sample` is a
  stratified subset whose mean estimates the full-set mean; the report carries its standard error
  into the verdict. Fetch evaluates every `.sol` through our own cost function and fails on any
  mismatch, which is what makes the gaps trustworthy across the sources' different scalings.
  Seeds `1..K` at one start each equal `num_starts: K` (independent starts, best kept), so the
  report's best-of-K is the multi-start result. The fetched data is gitignored; fetch recreates it.
