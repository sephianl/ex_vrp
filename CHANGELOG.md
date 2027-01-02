# Changelog

## 0.30.1

### Fixed

- **`Model.validate/1` refuses a negative matrix cell**, in list or binary form or in a
  profile's override row. The C++ checked a matrix only for its zero diagonal, and the search
  assumes every leg adds time and distance, so a negative cell made its prunes and durations
  silently wrong. `ExVrp.Matrix.max_cell/1` is now `cell_range/1`, returning `{min, max}`.
- **`Model.validate/1` refuses forbidden windows that overlap, touch or are out of order.**
  The search steps a vehicle past the first window it is in and no further, so such windows
  could leave it inside the next one. `VehicleType.new/1` always builds them correctly; a
  struct built or updated without it was not checked.
- **A `max_runtime` inside `StoppingCriteria.all/1` now runs out.** Its clock was started only
  at the top level or inside `any/1`.
- **One start that raises no longer takes a parallel solve down.** It is logged and left out,
  and the best of the other starts is returned. Only when every start fails does the first
  failure reach the caller, as from a single start.
- **A solve no longer leaks a process per start.** `StoppingCriteria.to_stop_fn/1` kept its
  count in a linked Agent that outlived the start; it now keeps it in the calling process.
- **A malformed `:initial_routes` falls back to a cold start with a warning**, as documented,
  instead of failing a function clause: a non-list, or an entry that is neither a list of
  visits nor `{:trips, trips}`.

Six search bugs, each found by the new solver fuzz tests (`ExVrp.SolverInvariantsPropertyTest`)
and each pinned by its own regression test.

- **A new trip no longer lands a client on a profile that forbids it, or away from its
  same-vehicle group.** When no regular insertion improves, inserting a client with a prize tries
  a new trip on a route that can reload. That loop picked its route without the reachability and
  same-vehicle checks every other candidate in `Solution::insert` makes. Perturbation inserts
  through it, so a solve could return a feasible solution that visits a forbidden location, which
  `Model.set_forbidden/2` promises never happens.
- **Local search drops a member of an optional client group when that improves.** The group
  operator only ever swaps members and never removes the last one, and the optional-client
  operator skipped every group member, so a perturbation that inserted one left it in for good,
  whatever it cost. Members of an optional group are now removed like any optional client, as
  PyVRP 0.14 does; members of a required group still are not.
- **Replacing a client in place no longer swaps out the member a required group keeps.** The
  replace path tested `required` but not the group, so it could drop a required group's only
  member for a cheaper client. That costs nothing in the penalised cost, so the search then had to
  put the member back elsewhere, ending costlier than it started. PyVRP 0.13.4 guards the same
  path (#1045); the guard had never been ported.
- **Inserting a shipment delivery no longer ejects the member a required group keeps.** The
  ejecting insertion had the same gap as the replace path, and with the group operator putting the
  member back and the optional removal taking the delivery out again, the search went round in a
  circle until its caps stopped it on a costlier solution. All three paths now ask one
  `inRequiredGroup` rule.
- **A same-vehicle group spread over shifts of one named vehicle stays on that vehicle.** Moves
  counted a partner as riding along only on the same route, not on another shift of the same
  vehicle, so carrying a client (or a shipment pair, or a tail) to a differently named vehicle
  split the group and cost its 500,000 penalty. Both the per-client check and the tail-swap check
  now treat routes of one named vehicle as one vehicle.
- **The last-resort multi-trip pass counts vehicle lock prices.** It prices a new trip as prize
  against distance on purpose, but a lock price is no travel estimate, and leaving it out put
  locked clients on the wrong vehicle for a fraction of their price.

## 0.30.0

### Removed

- **`ExVrp.Neighbourhood` and `ExVrp.NeighbourhoodParams`, and with them the `nx`
  dependency.** The solver never called them: it builds its neighbourhood in C++ when it
  creates its local search, and the tests now check that one directly.

### Changed

- **The search runs 27% fewer instructions per iteration** (median over the speed benchmark's
  instances, 17.9–58.0% per instance), with the same solutions on every instance:
  - Cheap lower bounds rule out most insertions and cross-route moves before their proposal is
    built, on rest-ruled routes too by the least the pauses still to come can last; on simple
    routes they price an insertion outright. Shipment insertion no longer scans neighbour lists
    per position (prize-collecting and pickup-and-delivery instances 48–58%).
  - A route keeps its client count instead of recounting it on every `empty()`.
  - Multi-trip insertion skips attempts that already failed on an unchanged route, and
    unloading reuses solution routes whose trips did not change.
  - The hot operators are compiled separately for models with and without pauses, so break
    models inline their break folds while break-free ones never see them.
  - The rest-rule walk crosses pause-free stretches of a route in one step.
  - A route rebuilds its cached data only from its first change, once per perturbation.
  - The proposal accessors every evaluation calls inline, models without penalties or vehicle
    locks skip the penalty fold, and the release NIF is built with higher GCC inlining limits.
  - The NIF is about 37% larger (1.74 MB → 2.38 MB) before profile-guided optimisation.
- The ILS builds a cost evaluator only when the penalties change and keeps its late-acceptance
  history in a tuple.
- Fixed: the insertion floor left a shipment's amount out of a delivery's load, so it could
  overstate excess load and pass over an improving insertion.
- **The Linux release NIF is built with profile-guided optimisation**, trained on
  instances the speed benchmark does not measure, but for one prize-collecting stand-in: 6.8% fewer instructions and 6.9% fewer estimated cycles per iteration (medians;
  4.0% and 2.6% on the least improved instance), with the same solutions, and a 6% smaller
  NIF. `task nif:pgo` builds one locally.
- `mix bench.speed --cycles` also estimates cycles per iteration from Callgrind's cache and
  branch simulation, which counts the cache misses and mispredicted branches that instructions
  miss. The speed corpus now solves every instance with the local search's wall-clock cap
  lifted, which the cache simulation was slow enough to hit.

### Fixed

- **Splitting profiles no longer moves the hard-to-place guard (VRP-5).** The search keeps an
  optional client from an improving removal when few profiles can reach it, and turned that
  guard on from three profiles. It now counts reachability classes, profiles that forbid the
  same locations, instead, so profiles split only by matrices or penalties, such as one per
  departure hour, count once: two zone classes with several start hours no longer pin down
  every zone client, and a client only a small-van class reaches stays protected however many
  start hours those vans have. The classes and the guard are computed once per `ProblemData`
  rather than per move.
- **A warm start that shares an exclusive vehicle group drops its surplus routes (VRP-8).** The
  search could not undo such a share: it takes emptying a whole route, which no single move
  does, and the gates keep the group held, so the solve never became feasible and came back
  empty. `Solver.solve/2` now keeps one route per group, the one with the most clients first,
  leaves the others' clients unassigned for the search to place, and logs how many it dropped.
- **The warm-start repair keeps a descent that places a required client the seed left out.**
  Penalised cost does not see a missing required client, so the seed looked cheaper than the
  descent that completed it and was kept, incomplete and infeasible.

## 0.29.0

### Changed

- **Under a duty rule the solver places breaks and daily rests while it prices a route
  (VRP-22).** It used to price a missing rest as a virtual one at the route's end, with the
  duty excess as time warp, and let `BreakRepair` place real ones after each search round; on a
  real week only 55-86% of the gain the search claimed survived that repair. Now the local
  search, every move it evaluates and `ExVrp.Route` place them the same way, so placing them
  changes no cost. Behaviour changes, all only under a `DutyRule` with a limit:
  - A rest or break falls as late as possible, **part-way along a leg** where a clock or the
    duty period runs out, so a leg longer than a day's driving plans with rests along it
    (ZELO-4811). `Route.breaks/1` gains `:drive_before`, the driving on that leg before it.
  - A rest also comes on arrival before a visit that would end past the period's duty, and
    before one the vehicle waits for at least `:rest_duration` (taking the wait as the rest).
  - The solver places the **breaks** of such a vehicle type the same way, not `BreakRepair`.
  - Reduced rests and extended drives go to the **first periods** that would otherwise rest
    for their duty or driving, no longer to those they save the most on. The last period never
    runs reduced: when it would end past `:max_duty`, a rest comes on arrival at the end depot.
  - Rests and breaks placed by hand are kept, each where the solver's next pause of its kind
    would fall on its leg, or at the leg's end.
  - `duty_excess/1` is only what no rest fixes, such as a service longer than a period.
  - The search prunes a move from exact lower bounds while it places that move's pauses, so
    an iteration on the EU 561 medium week costs about as much as on 0.28.0, and models
    without a duty rule pay nothing for it.

### Removed

- `DutySegment` and its test NIF `duty_segment_cost_nif/4`, unused now.

### Fixed

- **A warm start past the penalty cap goes to the search unrepaired (VRP-23).** Each penalty
  term saturates at `MAX_PENALTY` (2^50); at a maximum penalty of 3.3e11 that is a route about
  an hour late. Past it the max-penalty repair descent sees no cost in more lateness: on a
  2,508-client EU 561 week it piled clients onto late routes and the trim then spent up to a
  minute failing, and on small seeds it emptied whole routes, clients that fit included. When at
  least half of a seed's routes, and two or more, reach the cap
  (`PenaltyManager.saturates_max_penalty?/2`), setup now skips the descent and the trim and
  hands the seed to the ILS, 70-160 s sooner on such a week. A seed with fewer routes past the
  cap, such as a production warm start late on one route of four, is repaired as before.

## 0.28.0

### Added

- **`DutyRule` reduced rests (EU 561/2006 art. 8(4)): `reduced_max_duty` and
  `max_reduced_rests`.** Up to `max_reduced_rests` (0..3, default 0) duty periods of a route
  may run to `reduced_max_duty` instead of `max_duty`: the periods before a reduced daily
  rest. The cost picks the periods it saves most on. `DutySegment` keeps the three largest
  savings, so merging stays associative. With the defaults nothing changes.
- **`DutyRule` extended driving days (art. 6(1)): `extended_max_drive` and
  `max_extended_drives`.** Up to `max_extended_drives` (0..2, default 0) duty periods may
  drive up to `extended_max_drive` instead of `max_drive`, the twice-weekly 10-hour day. Any
  period may take it, including the route's last and one that also takes a reduced rest; the
  drive carry-in counts towards the first period. The caller passes the allowance still left
  for the week. A route that cannot be made legal anyway may price one rest more than the
  minimum when both allowances tie; a route that can be made legal is priced exactly.
- `DutyRule.reduced_max_duty/1`, `longest_duty/1`, `extended_max_drive/1` and
  `longest_drive/1`; `Model.validate/1` rejects reduced-rest and extended-drive fields out of
  range.
- **`max_local_search_ms` (default 5,000) caps every LocalSearch call of the ILS:** the
  perturbing search, the polish of a new best and the restart descent. Before, the 5 s safety
  deadline applied only without a `max_runtime`, so with one a single call could run for the
  whole budget (83 s on a 2,508-client week under EU 561).

### Changed

- **Under a duty rule the search prices duty excess as time warp, as `ex_vrp::Route` does.**
  It used to price a period past its limit only as virtual rests at the route's end, which
  misses the windows a real rest pushes later, so search and BreakRepair undid each other and
  a LocalSearch call never settled. Lateness of the virtual pauses no longer depends on how
  segments were grouped. The descent searches again after a repair only under a rest rule and
  only when the repair raised the cost.
- **Search is faster under driving rules, with identical results per seed.** Duty segments
  fold in place, long same-route duty is read from a sparse table or the route's duty table
  for any vehicle type with the same limits, moves are ruled out on a duration floor before
  break clocks and duty are folded, a removal is priced once across all its insertion points,
  and short break-free stretches skip the break fold. On a 2,508-client multi-day week with
  full EU 561 rules, a LocalSearch call that took 3 to 83 s in 0.27.0 now settles, and the
  last round of these changes alone cut an ILS iteration from 186 to 107 ms; the search
  without rules is about 20% faster too.

### Fixed

- **A huge `num_available` no longer keeps a solve from returning.** The solver keeps a route
  per vehicle, and its pool of break and rest stops is sized per vehicle too, so a million
  vehicles took seconds per iteration and 2^44 never returned. `Model.to_problem_data/1` now caps
  each vehicle type's `num_available` at the number of clients, which loses no solution: a route
  in use visits a client, an unused one costs nothing, and nothing requires a vehicle to be used.
  `Model.num_vehicles/1` still counts what the model asks for.
- **A route over its `max_duration` reports when it really ends.** The net duration past the cap
  counts as time warp, and it still does, but it was also subtracted from the end time, as if
  the vehicle had come back earlier. A route back at 10 on a `max_duration` of 0 reported
  `end_time` 0, and overtime from `overtime_start` was priced against that earlier end, in the
  search as in the final route. Only time warp that shifts the timeline (arriving after a window
  closes) now pulls the end time back. This changes only routes already infeasible on duration.
  `test/route_evaluation_differential_test.exs` now generates exceeded caps too, and crosses caps
  missed by one.
- **The search prices depot time windows.** A depot's `tw_early`/`tw_late` used to reach only
  the reported schedule: the duration segments the search optimises left them out, so with a
  depot opening at 500 and a vehicle `start_late: 100` the route reported no time warp while its
  schedule waited until 500. The window now bounds the departure from the start depot, the
  return to the end depot and the start of every reload's service, in `Route` and in every
  search move alike, as the `ExVrp.Depot` docs describe. The vehicle's `start_late` and the
  first trip's release bound the vehicle's start, before the start depot's window: a depot that
  opens after the latest start is waited for, not time warp (as upstream PyVRP composes them).
- **A reload's service starts after the next trip's release time in the search, as it already
  did in `Route`.** The search's forward prefixes and every move that cut a route at a reload
  depot put the depot's service in the trip before it, so a binding release time was waited for
  after the service there and before it in the final route, and the two disagreed by the
  service. The reload depot now opens the trip after it everywhere.
- **A trip released after its depot closes is time warp in the schedule too.** The schedule
  clamped the release time to the depot's `tw_late`, while the duration segments count the
  wait past it as time warp.

`test/route_evaluation_differential_test.exs` now draws start and reload depot windows (random
and every boundary combination), `test/operator_delta_property_test.exs` a depot window and
reload service, and `test/duration_segment_differential_test.exs` holds the forward and backward
multi-trip folds to each other with reload service and windows. Zelo opens every depot at 0 and
closes it at the planning deadline, past every vehicle's own window, so the windows change none
of its plans; the release-before-service fix changes a multi-trip route only where a reload with
service waits for a client's release time.

## 0.27.0

### Added

- **`Model.set_vehicle_lock_groups/2` lets a lock hold a client on a group of vehicle types.**
  A client locked to a vehicle type is served free by every type in that type's group and pays
  its lock's price only on a type outside it. Groups are disjoint, non-empty lists of vehicle
  type indices; a type in no group is its own, so a model without groups prices locks exactly as
  before. Zelo gives every driver and vehicle pair its own vehicle type, because their shifts
  differ, and a lock to one of them also tied the load to that driver: grouping interchangeable
  vehicles lets the solver hand a docked load to another driver free. A move between types of
  one group keeps the search's prefix-sum penalty path.
- **`Model.set_exclusive_vehicle_groups/2`: of the vehicle types in one group, a solution uses at
  most one route.** Groups may overlap. With a vehicle type per driver and vehicle pair, in its
  driver's group and its vehicle's group, each driver and each vehicle is used at most once and
  the solver chooses the pairing, where Zelo used to weld a driver to a vehicle before the solve
  and re-match them after it. The search gates every way into an empty route (the node
  operators, `Solution::insert` and its shipment and same-vehicle paths) on its type's groups
  being free; a move that empties the only route holding them may take them over. Two re-type
  moves run in the route phase: a whole route to an empty type that shares a group with it, and
  two routes at once, which swaps the drivers of two loads. A third move opens an empty type
  that one route holds, moving that route on along a chain of up to four, an augmenting path:
  a free vehicle whose drivers are all busy opens once one of them moves to another vehicle,
  whose driver moves on, until a free driver is reached. Without it the search kept one vehicle
  idle on half the seeds. Which empty types may open, and the chains, are worked out when a
  route opens or closes, not per probe; every move is still checked against the solution.
  `Solution.num_exclusive_violations/1` counts routes beyond one per group; such a solution is
  infeasible and priced like a split same-vehicle group. A route with reloads is not re-typed
  whole, as `SwapTails` moves only a last trip.

  On the recorded 629-client production model with 31 vehicles and 5 drivers each (155 types),
  the search takes 23.1 M instructions per iteration against 22.4 M with one driver per vehicle
  (3% more, within the spread between seeds), and 53.2 M without the gates; over six seeds it
  plans no worse (10,000 iterations, `perf stat -e instructions:u`).

### Fixed

- **`Model.validate/1` returns an error instead of raising on four more malformed shapes:** a
  client `group` that is not an integer or `nil` on a shipped client (`Enum.at/3` raised), a
  shipment `amount` that is not a list, a vehicle `capacity` that is not a list next to a
  shipment (`length/1` raised), and a same-vehicle group whose `clients` is not a list. The
  agreement property test's random models now generate all four, and two new sweeps go through
  their shapes. Zelo's `ModelBuilder` never builds them.

## 0.26.0

### Changed

- **The solver builds its neighbourhood without a proximity matrix.** It used to fill two
  location-by-location matrices of doubles, edge cost and shortest duration, before picking each
  client's nearest: 1.5 GB at 10,000 clients, inside the solve budget. It now prices client pairs
  in blocks of 256 by 256 and keeps each client's nearest in a bounded heap, after PyVRP's
  streaming neighbourhood. The lists are identical, order and ties included: checked against the
  old code on every A/B corpus entry, the curated and VRPLIB files, 140 random models (ties, groups,
  asymmetric matrices, several profiles and vehicle types) and the 2,000 and 10,000 stop delivery
  instances. `test/neighbourhood_differential_test.exs` now also holds them to a proximity
  computed from the model on models past 256 clients, with a group whose members sit in
  different blocks. At 10,000 clients the build takes 2.9–3.6 s instead of 8.6–8.9 s and its
  peak memory drops from 1.5 GB to under 20 MB; at 2,000 clients 150–185 ms instead of
  220–230 ms. Production sizes stay within a few milliseconds either way.

### Fixed

- **`Model.validate/1` refuses what the C++ refuses, so `to_problem_data/1` returns an error
  instead of raising.** A property test that holds the two sides to each other
  (`test/model_validation_agreement_test.exs`, every combination of boundary values plus random
  models) found these, each accepted by `validate/1` and then refused by the C++ with an
  `ArgumentError`, or wrapped around without a word:
  - a negative number in any time, cost, load or limit (`tw_early: -1`, `fixed_cost: -1`,
    `max_duration: -1`, ...), and a float, string or other term where a number belongs, which
    `ExVrp.Magnitudes` skipped; it now requires a non-negative integer everywhere, with
    `:infinity` (or `nil` where that is the default) only for a limit;
  - `INT64_MAX` in a cost, unit cost, penalty or matrix cell, read as "no limit" and so never
    bounded: a unit overtime cost or a distance cell of `INT64_MAX` gave a negative cost. Only a
    limit may be `INT64_MAX` now, and not a limit between breaks or on a duty, which
    `ExVrp.Breaks` reads as a number;
  - a vehicle with `tw_early > start_late` or `start_late > tw_late`, or whose time window does
    not overlap its start or end depot's;
  - a client's `delivery` or `pickup`, a vehicle's `capacity`, or its `forbidden_windows` (or
    one window in them) that is not a list (a pair), on which `validate/1` itself raised.
- **A release time on a later trip holds the vehicle at the reload depot, not at the trip's first
  stop.** When a move's proposal joined a route segment ending at a reload depot to what follows,
  it finalised the next trip before adding the travel out of the depot, so a release time
  started the clock at the first stop and the lateness that travel causes went unpriced. Inserting
  or moving a client with a release time to the start of a later trip looked better than it was.
  The edge is now merged before finalising, as for a bare reload depot.
- **The `exchange*_evaluate_nif` functions refuse a segment that starts at a reload depot.** A
  reload depot carries the trip number of the trip after it, so such a segment passed Exchange's
  depot check, and applying the move put the depot node in another route while its own route
  still owned it. The search never starts a segment at a depot, so the check stays in the NIF and
  Exchange's own check, which runs on every evaluation, is unchanged.
- **RelocateWithDepot evaluates to 0 when it finds no move.** It returned `INT64_MAX` (its
  untouched best move) for a client right after a reload depot, and its evaluation of a client
  against itself read an invalid segment and could crash the VM.
- **`relocate_with_depot_apply_nif` hands a relocated client to its new route**, as the other
  operators' apply NIFs do. Its old route kept owning it, so collecting that route freed a node
  the new route still held.

The last four were found by `test/operator_delta_property_test.exs`, which holds every operator
and primitive the NIF exposes to its evaluation: the change in penalised cost from applying the
move, priced through the non-search `Route`, on random plans and on every combination of boundary
values. Without 0.25.0's release-time fix it also fails: a move's proposal (finalised at the
front) and the route it produces (finalised at the back) disagree on the double-counted release
time.

## 0.25.0

### Changed

- **A client group is always mutually exclusive, and `Model.validate/1` says so.** The solver
  supports no other kind of group (`ProblemData::ClientGroup` fixes it, as in PyVRP), and the NIF
  never passed `mutually_exclusive` on. Yet `ClientGroup.new/1` defaulted a required group to
  `mutually_exclusive: false`, and `validate/1` accepted it. Such a model solved as "exactly one of
  these": a required group of three prize-carrying clients came back with one visited. The
  default is now `true` for every group, and `validate/1` rejects `false` with
  `"Group i is not mutually exclusive; ..."`. Zelo builds every group with
  `mutually_exclusive: true` and is unaffected. Found by the neighbourhood property test.
- **`RelocateShipment` skips a move whose pickup alone does not improve (PyVRP #1228).** Before
  pricing the delivery's positions on V's route, it prices taking the pair off U's route and
  putting only the pickup after V, V's load left as it is. Inserting the delivery as well adds
  distance, duration and load, so on a matrix that obeys the triangle inequality a move that
  fails this test cannot improve either, and its delivery positions go unpriced. U's side of the
  move is priced once per (U, V) pair instead of once per delivery position, load included, so a
  move that takes an overloaded route's pair elsewhere still passes. On a matrix that breaks the
  triangle inequality the bound can skip a move that would have improved; upstream measured
  1.5–4.5× more iterations on pickup-and-delivery instances for that trade.

### Fixed

- **A release time past a route's latest start no longer counts twice against `max_duration`.**
  The wait for such a release time is time warp, but `DurationSegment::timeWarp` added it on top
  without subtracting it from the net duration it holds to `max_duration`, so the same wait was
  also charged as excess duration. A segment finalised at the front, which carries that wait in
  its own time warp, already priced it once; both now agree. Only routes that are infeasible
  anyway are affected. Ported from PyVRP #1225.
- **`ExVrp.Neighbourhood` ranks the right mutually exclusive clients last.** The NIF that hands it
  each group's members added the number of depots to indices that were already locations, so the
  Elixir neighbourhood pushed the clients one location past each group to the end of the lists
  and left the group's own members as ordinary neighbours. The solver's own neighbourhood
  (`build_neighbours` in the NIF) reads the groups directly and was never affected.
- **A route's schedule ends inside the vehicle's time window.** The schedule's end-depot entry
  used only the depot's own window, while the route is priced with the vehicle's. A route back
  after the vehicle's `:time_windows` close reported no time warp at the end depot, so the
  schedule's time warps summed to less than `ExVrp.Route.time_warp/1`. A route that time warps
  back before the window opens now waits there, matching `end_time/1`. Found by the new route
  evaluation property test, which holds every route statistic to an oracle that walks the route
  clock forward.

## 0.24.1

### Fixed

- **`Model.validate/1` requires `num_available` to be a positive integer.** It only rejected a
  `num_available` at most zero, and a float, atom, binary or list is never that in term order. A
  model with `num_available: 1.5` validated, then `to_native_model/1` and `to_problem_data/1`
  raised `FunctionClauseError` building the break pool, and `num_available: :infinity` made
  `validate/1` itself raise `ArithmeticError` in `ExVrp.Magnitudes`. Each now gets
  `{:error, reasons}`.

## 0.24.0

### Changed

- **`Model.validate/1` refuses numbers large enough to overflow the solver's arithmetic
  (ZELO-4894).** The release NIF checks no `int64_t` operation, so a sum or product past
  `INT64_MAX` wrapped around without a word: a time warp just past it came out as a handful of
  seconds. `ExVrp.Magnitudes` now bounds every finite number at 2^44, PyVRP's `MAX_VALUE`, and
  each unit cost times the largest distance or time it multiplies times the number of stops at
  2^60. `:infinity` and `INT64_MAX` still mean no limit. Production data sits about a thousand
  times below the first bound and 2^17 times below the second; a model that breaks either now
  gets `{:error, reasons}` instead of a solve on wrapped numbers. A binary matrix's largest cell
  is read in the NIF (`Matrix.max_cell/1`), so the check costs well under a millisecond per
  matrix at Zelo's sizes.

## 0.23.1

### Fixed

- **`Model.validate/1` rejects every index the solver cannot look up (ZELO-4895).** It accepted a vehicle
  type's `profile` beyond the routing profiles, negative or fractional depot and reload depot
  indices, a client naming a group that does not list it (or does not exist), a group listing a
  client that names another group, an empty client group, and fractional group members. The NIF
  then raised an untyped exception, silently used depot 0, or read an uninitialised index. It
  also raised, instead of returning an error, on a list field given as a map, and accepted
  `vehicle_locks: %{}`. The NIF now raises `ArgumentError` on an index that is not a
  non-negative integer, and `Matrix.pad/2` and `Matrix.to_lists/1` return for an empty binary
  matrix instead of looping forever.
- **Break durations, carries and horizons must be naturals.** A negative or fractional
  `shift_duration` under a break rule crashed `Breaks.append_pool/1` on an accepted model, a
  fractional `max_drive` skipped the extended drive check, and an atom `break_duration` or a
  negative or fractional carry passed by term order. `validate/1` now rejects each.
- **`DurationSegment` merges are associative near `INT64_MAX`.** Where shifting a segment's
  latest start back by a negative arrival would pass `INT64_MAX`, merging kept the unshifted
  latest start instead of saturating, so the merged segment depended on how a chain of merges
  was grouped. It now saturates at `INT64_MAX`. Segments built from data never reach it: it
  takes a segment that warps back further than it lasts while its latest start stays open. The
  behaviour is inherited from PyVRP (ZELO-4894).
- **A huge penalty no longer wraps to the cheapest cost (ZELO-4906).** Each infeasibility penalty
  is a violation times a `double` weight, cast back to `int64_t`; past `INT64_MAX` the cast is
  undefined behaviour and on x86 gave `INT64_MIN`, so a wildly infeasible solution scored as the
  cheapest there is. Each penalty term now saturates at 2^50, which dwarfs any real cost and
  leaves room for 2^13 saturated terms before their sum could overflow. Real data stays far
  below the cap, so solutions on it are unchanged.
- **`Model.add_depot/2` keeps vehicle locks, forbidden locations and penalties on their clients
  (ZELO-4896).** Adding a depot after the clients moves every client one location up. Client
  groups, same-vehicle groups and shipments followed, but vehicle locks and forbidden locations
  kept their old indices, so each pointed at the next client over, and penalty lists stayed one
  entry short. They now shift too, and each penalty list gains the new depot's zero.

### Internal

- **Lean proofs of the model's laws, checked in CI with Lynx.** `test/laws/` proves that a model
  `validate/1` accepts hands the NIF only indices it can look up, what the vehicle-type rules
  accept, how the penalty manager moves a penalty, and the segment, break pool, ring buffer and
  stopping-criterion laws, over pure-Elixir reference models of the C++ that the differential
  tests hold the NIF to. Lynx is a test-only dependency.

## 0.23.0

### Changed

- **The search uses the defaults PyVRP #989 tuned: 50 neighbours, a late-acceptance history of
  300, and penalties that rise by 1.5 and fall by 0.95.** ExVrp forked just before that PR and kept
  0.13's 60 neighbours, history of 500 and penalty factors of 1.25 and 0.85. The neighbourhood is
  the solver's (`NeighbourhoodParams` follows it); `IteratedLocalSearch.Params` and
  `PenaltyManager.Params` carry the other two, so a caller who passes either keeps what it passes.
  Fewer neighbours make an iteration 25–35% cheaper on SolverForge's 10,000-stop delivery
  instance. There the mean of four 300-second seeds drops from 677,936 to 670,836; at 2,000 stops
  it stays within noise. The production corpus (three seeds) is neutral: the only changes beyond
  their seeds' spread are `rc208` (+1.29%), `mtr_C201R0.5` (+0.65%) and `prod_clients_125`
  (+0.17%); the largest moves, `prodbrk_clients_629` −9.6% and `prodbrk_clients_085` −3.0%, are
  within theirs.
  #989 also measured the acceptance threshold against the initial solution until the history
  fills, instead of against the best. That part is left out: with ExVrp's restart after 800
  iterations without improvement, it accepts nearly everything for 300 iterations after every
  restart, and the production corpus lost 3.3% in aggregate (up to 33% on one instance).

## 0.22.1

### Fixed

- **An infeasible polish of a new best is kept as the candidate.** `exhaustive_on_best` polishes
  every new best with a full search. When the polish came out infeasible, the search threw it away
  and went on from the unpolished solution, so the next slightly better solution paid for nearly
  the same polish again. PyVRP keeps the polish as the candidate the acceptance criterion weighs,
  and so does ExVrp now. On SolverForge's 10,000-stop delivery instance one polish takes about 5
  seconds, and repeating them left a 300-second solve 29,000–48,000 iterations depending on the
  seed; it now runs 47,000–54,000.
- **A single-start solve frees the solutions it discards.** It ran in the caller's process, and
  a solution's C++ memory is freed only when the process that dropped it collects its garbage. A
  caller with a large heap collects rarely, so dead solutions piled up: at 10,000 stops a
  300-second solve grew to 7–13 GB, and four could not run side by side on a 15 GB machine. It
  now runs in a process of its own (3.2 GB flat at 10,000 stops); an exception, throw or exit in
  it, such as from `:on_progress`, still reaches the caller as raised.
- **A descent from scratch runs until no step improves.** A local-search iteration stops after
  15 steps, so moves that undo each other on forbidden windows cannot cycle forever. The descent
  that builds the initial solution stopped there too, before converging: at 10,000 stops it
  started the search 2.5% above its own local optimum (771,898 against 753,209). That descent now
  continues for as long as each step lowers the penalised cost. Iterations keep the 15 steps.

Together, on the 10,000-stop instance (300 seconds, 4 seeds, restarts off), the mean distance
falls from 667,890 to 664,964, lower on every seed; PyVRP 0.14.1 reaches 657,467. The production
benchmarks do not move beyond noise.

## 0.22.0

### Added

- **A route can be made to start when its vehicle drives on.** A vehicle type's `:start_late`
  (latest start) now reaches the core; the NIF used to pass none, so every route could start as
  late as its first stop allowed and wait before it at no cost. It defaults to `nil`, the end of
  the first time window, which evaluates exactly as before. Set it to the start of the window and
  the time before the first stop counts in the route's duration: a vehicle already on the road
  cannot wait at its position for free. Before this the default was `0`, so a model serialized
  with an older release carries `start_late: 0`; the core now rejects that when the vehicle
  type's window opens later, so set it back to `nil` when loading such a model.

### Fixed

- **A required client in several same-vehicle groups no longer splits one of them.** When the
  search removed such a client, its partners in the other groups placed freely, apart, and putting
  it back split a group whatever route it took. Two moves for unrouted clients (taking an optional
  client's place, and a delivery going in after its pickup) also placed a client without asking
  its own groups. On a Zelo replan that kept its docks, every candidate stayed infeasible and the
  run never got past its warm start: 68 of 160 clients before, 148–156 now.
  `Model.to_problem_data/1` now merges the groups that share a required client. A required client
  is visited in every feasible solution, so this changes no solution's feasibility. Groups that
  share only an optional client stay separate: with that client unvisited, its partners may still
  ride apart. `ExVrp.SameVehicleGroup` documents the rule.

## 0.21.0

### Added

- **Priced driving below the cap.** A vehicle type's `:extended_drive`, an `ExVrp.ExtendedDrive`,
  marks a travel duration (`start`) past which driving is allowed but costs `unit_cost` per unit,
  added to the route's `ExVrp.Route.duration_cost/1` like overtime. `:max_drive` stays the hard cap above
  it. This models a limit the law lets a driver exceed now and then, such as EU 561/2006 art.
  6(1)'s 9-hour driving day that may run to 10 hours twice a week: the solver drives past the
  start only where that buys more than it costs, such as an optional client's prize. The one
  exception is the last-resort pass that adds trips to multi-trip vehicles: it prices a trip by
  prize and distance alone, on purpose, so it may still place such a client. Travel past
  `:max_drive` is priced too, on top of its time-warp penalty. It defaults to `nil`, and a vehicle
  type without one evaluates exactly as before. `Model.validate/1` rejects one that is not an
  `ExVrp.ExtendedDrive` with a non-negative integer start and unit cost, or whose start is not
  below a finite `:max_drive`.

## 0.20.0

### Added

- **Duty periods and daily rests.** A vehicle type's `:duty_rule` (`ExVrp.DutyRule`) caps the
  elapsed time between two rests, waiting included, with `max_duty`, and the travel within one
  with `max_drive` (EU 561/2006 art. 8(2) and 6(1)), with `duty_carry_in`, `drive_carry_in` and
  `duty_after_end` for what the driver did outside the route. The model adds a pool of rest
  clients for a vehicle type whose rule has a limit, and the solver places them: the search
  prices a period that overruns as the rests it lacks, each lasting the rule's `rest_duration`,
  and `BreakRepair` puts real ones in, before the breaks, since a rest resets both break clocks.
  Waiting before a period's first visit lengthens the rest instead of counting as duty. A route
  left past either limit is infeasible; the excess is time warp, reported by
  `ExVrp.Route.duty_excess/1`. The vehicle type's `max_drive` still bounds the whole route.
- `ExVrp.Route.breaks/1` returns `rest?: true` on a rest.
- `:initial_routes` takes a `:rest` marker, given one of the model's rest clients as `:break`
  is a break client, and `ExVrp.Solution.warm_start/1` returns one for each rest. A rest the
  solver placed used to come back as its pool index, which a changed model gives to another
  client or a break.

### Changed

- **Breaking:** `VehicleType.rest_duration` moved into `:duty_rule`:
  `duty_rule: ExVrp.DutyRule.new(rest_duration: 660)` is a rule without limits, under which a rest
  placed by `:initial_routes` stays where it was put, as before.
- A duty rule with a limit needs a break limit and a positive `rest_duration`. `Model.validate/1`
  rejects a `:duty_rule` that is not an `ExVrp.DutyRule`, and a `rest_duration` or carry that is
  not a non-negative integer (`:infinity` used to pass and crash building the pool).
- Under a duty rule, a vehicle type gets the breaks for each duty period rather than twelve per
  rest: a vehicle type without a shift no longer pads every matrix with 168 breaks per vehicle.
- **A rest closes the break clocks where its leg begins**, as the duty periods count it, so all
  of the leg's travel is driven after it and a leg longer than `max_drive_between_breaks` takes a
  break as well. It used to fall where the clock ran out, like a break, so a rest on a long leg
  seemed to cover the break a driver taking the rest at a stop still owed.
- Requires `nx ~> 1.0` and `fine ~> 0.2.0`. Neighbourhoods are unchanged by the move to Nx 1.0.

## 0.19.3

### Added

- **Weak starts of a parallel solve continue from the leader.** Each start of a `num_starts > 1`
  solve with a runtime limit publishes its best to a shared board, and at each fraction in
  `rescue_weak_starts` a start more than `behind` worse than the leader, or still infeasible, takes
  the leader's best as its current solution while keeping its own seed, penalties and best. On by
  default as `[at: [0.33, 0.66], behind: 0.05]`, so multi-start solves with a runtime now return
  different (never measurably worse) results; `rescue_weak_starts: nil` restores independent
  starts. Single starts and solves without a runtime limit are unchanged. On a tight 629-client
  production day at 284 s with 15 starts, the worst start rose from about 136e9 to 106e9 and the
  median start from about 109e9 to 105e9, with the best start equal or up to 1.9% better; on the
  593- and 125-client production days every start already ends within 5% of the leader, so it
  never triggers and their results are identical.

### Performance

- **Less bookkeeping around each evaluation, with identical results.** Every solve is unchanged
  (the same 74 identity solves); instructions per iteration fall 11.0% on the 629-client
  production day, 10.7% on the 593-client day, 5–9% on the smaller production and literature
  instances, and 2.2% with breaks.
  - A route keeps its distance, penalty and DS-only duration cost as one sum, and whether it
    carries any excess. Delta evaluation then takes a route without excess off in one subtraction,
    since every infeasibility penalty is zero on it.
  - A route builds its load segments only for the dimensions something loads; the others hold
    only empty segments and nothing reads them.
  - Whether a tail behind a node holds a client the other route's profile forbids is answered from
    the last such client's index, cached per route and profile until the route next changes,
    instead of walking both tails for every tail swap offered.
- **Cheaper checks per node pair and per route update, with identical results.** Every solve is
  unchanged (the same 74 identity solves); on top of the above, instructions per iteration fall
  4.0% on the 629-client day, 3.9% on the 593-client day, 2–4% on the smaller production and
  literature instances, and 0.9% with breaks.
  - Whether a client is in any same-vehicle group is one byte per location, read before the
    same-vehicle check, which was a call and a vector load up to four times per node pair to find
    nothing for nearly every client.
  - With at most 64 profiles and something forbidden, each location also keeps the profiles that
    may visit it as one word, so a route works out which profiles could take all its clients with
    one AND per client instead of a test per client and profile.
- **Less work per local-search iteration, with identical results.** Three changes cut the
  instructions per iteration by 11–14% on the production corpus (−14.3% on a tight 629-client
  day, −14.1% on the 593-client day) and leave every solve unchanged: the same iterations, routes,
  distance, duration and clients served on 37 instances × 2 seeds at a fixed iteration count.
  - A route records whether it holds a reload depot, so its segments stop asking every node
    whether it is one when none is there. Most of the gain; instances that do reload are unchanged.
  - The forbidden-visit check for a pair of nodes is worked out once and shared by every node
    operator, instead of once per operator. Matters on days with zone restrictions (−2 to −4%).
  - A route's excess load is summed over only the dimensions some client, shipment or vehicle
    loads; proposals already priced load that way.

  At production's 284 s on the 629-client day this is 16% more iterations: 9 of 10 seeds end
  cheaper and none dearer.

- **Relocates are ruled out on their least possible duration first.** A route's duration is at
  least its travel plus its clients' service time, since waiting is never negative. Each route
  now keeps those totals, and a relocate prices the exact new travel from the edges it cuts and
  adds; when that floor alone already rules the move out, the full duration fold is skipped. The
  bound is sound and a ruled-out move still reads as non-improving, so every solve is unchanged
  (the same 74 identity solves). It is off for problems with breaks and for routes with reload
  depots. A further 17–21% fewer instructions per iteration on the large production days
  (−16.6% on 629 clients, −20.7% on 593) and 18% more iterations at 284 s on the 629-client day,
  where 9 of 10 seeds end cheaper and none dearer.
- **The same floor for swaps, tail swaps and insertions.** Routes keep their travel and service
  time as prefix sums, so a swap between routes, a swap within a route (only the four edges at the
  segments' ends change) and a tail swap price their least possible duration without walking the
  segments, and skip the duration fold when that already rules them out. Inserting an unplanned
  client keeps the best position so far as a bound, and the optional-client pass only asks
  whether a swap improves. Floors are only worked out where duration carries a unit cost. Load,
  time-warp and distance penalties skip the multiply when the excess is zero, and profiles with
  identical penalties are grouped once. Every solve is unchanged (the same 74 identity solves);
  instructions per iteration fall a further 31–40% on the production days (−38.1% on 629
  clients, −40.1% on 593) and 2–5% on the literature instances. With breaks the floors stay off.

## 0.19.2

### Changed

- **Prizes no longer decide who is a neighbour.** Granular neighbourhood proximity was PyVRP's
  edge cost minus the prize of the client moved to. A prize belongs to that client alone, so
  within one prize class it shifts every candidate equally and reorders nothing; across classes a
  gap far above any edge cost put every high-prize client in every client's neighbour list,
  wherever it was. In a 591-client production day, 29 zone-restricted clients worth 3.3 times
  the others took 29 of every client's 60 slots. Proximity is now the cheapest edge cost plus the
  wait and time-warp terms, in the solver and in `ExVrp.Neighbourhood` alike. Over 8 seeds at a
  fixed budget, the three large production days with mixed prizes each improved on every seed
  (−2.7%, −3.3% and −5.7% objective, one to two fewer routes, same clients served); days with a
  single prize class are unchanged. On a tight 629-client day planned without overtime, where 38
  zone-restricted clients held a median 38 of every client's 60 slots and only 38% of a client's
  true nearest neighbours made its list, the median objective over 5 seeds at production's 284 s
  fell 26%: 11 more clients served and about 850 km less driving, in half the iterations.

## 0.19.1

### Fixed

- **A search that starts late catches up on time warp.** When a whole penalty update window
  registers no feasible solution, the penalty now rises four steps at once (×2.44 with the
  default `penalty_increase` of 1.25) instead of one. `PenaltyManager.init_from/2` can start the
  time-warp penalty so low that one client's prize pays for an hour of lateness, so a
  prize-collecting search that started from a late solution kept trading lateness for prizes for
  about 1,500 iterations before one step per window caught up. A production day with 30 shipments
  now reaches a feasible solution within 500 iterations, where it found none in 1,000. Searches
  that do find feasible solutions update exactly as before.

## 0.19.0

### Added

- **Shipments: pick up at one client, deliver at another.** `Model.add_shipment/4` ties two
  clients into an `ExVrp.Shipment` with an `amount` per load dimension. The delivery is only ever
  visited after its pickup, on the same route and the same trip; breaks and rests may sit between
  them, a reload depot may not. The goods take up capacity from the pickup to the delivery. Each
  half keeps its own time window, service duration, prize and `required` flag, and a pickup may be
  visited without its delivery, carrying the goods back to the depot:
  `Solution.num_pickups_without_delivery/1` counts those. A required delivery needs a required
  pickup.
- **How the search keeps pairs together.** A moved segment must hold both halves of a shipment or
  neither; within a route a half may also move alone, as long as the pickup stays first. No tail
  swap or new reload depot cuts between a pickup and its delivery. Removing a pickup removes its
  delivery, and inserting a delivery whose pickup is unplanned inserts the pair at the best pair of
  positions. A new operator, `RelocateShipment`, moves a pair to another route.
- **Shipments on a full day.** An unplanned pickup goes in together with its delivery when that
  improves, rather than alone. An unplanned delivery whose pickup is planned may take its place by
  pushing out the optional client on that route whose removal makes room best. A client may also
  take the place of a shipment half the way it takes any optional client's, unless that would
  strand a delivery. A delivery is tried directly after its pickup or after one of its own
  neighbours, as every other insertion keeps to the granular neighbourhood. A shipment iteration on
  `prodship_clients_125` takes 17% fewer instructions. At a fixed 2000 iterations the large
  shipment days cost 3–4% less; under the A/B's time budgets no objective moves beyond noise, and
  the Li & Lim instances stay at their best-known solutions.
- **VRPLIB `PICKUP_AND_DELIVERY_SECTION`.** `ExVrp.Read` reads PDPTW instances (Li & Lim, LKH-3
  format) into shipments.

### Changed

- **Faster duration and break checks on long segments.** A segment of eight nodes or more on its
  route's own profile merges its durations from per-route spans of 2^k nodes, built on first use,
  instead of node by node, with or without breaks. Break clocks over a middle segment are added
  from reset leg to reset leg, as the route's tail already was. The forbidden-location walk is
  skipped when both routes may take each other's clients. All of it gives the same solutions:
  byte-for-byte checks against the node-by-node folds over the test suite and millions of
  production lookups found no difference. Per iteration, `prodbrk_clients_125` runs 4.7% fewer
  instructions and `prod_clients_125` 1.1% fewer.
- **`ExVrp.Native` is out of the docs.** It still holds the NIFs the other modules call. The
  warm-start types moved with the API that uses them, to `ExVrp.Solution.warm_start_visits()`;
  `ExVrp.Native.warm_start_visits()` stays as a loose stand-in, so specs naming it still compile.
- **`ExVrp.SolveError` lists validation messages one per line**, rather than inspecting the list.
- **Docs.** `ExVrp.Route`'s accessors say what they measure and how they are priced, and
  `ExVrp.Solution.route_*/2` points at them. `Solution.cost/2` says what the objective sums and
  where its evaluator comes from, and that `cost/1` is only the distance. `PenaltyManager.Params` and
  `IteratedLocalSearch.Params` document their fields. `ExVrp.Neighbourhood` says how it relates
  to the neighbourhood the solver builds in C++. Every published module has a group, and the
  benchmark mix tasks are no longer published.

### Removed

- **`ExVrp.MinimiseFleet`.** A port of PyVRP's `minimise_fleet` that nothing called, and that
  rejected models with several vehicle types or optional clients. To prefer fewer vehicles, give
  the vehicle type a `fixed_cost`.
- **`ExVrp.NotImplementedError` and `ExVrp.ValidationError`.** Neither was ever raised: a model
  that fails `Model.validate/1` comes back as `{:error, messages}`, which `ExVrp.solve!/2` raises
  as `ExVrp.SolveError`.

### Fixed

- **New routes open on larger vehicle types.** Inserting into an empty route priced every
  vehicle and took the cheapest, which on a mixed fleet is the smallest type, so the search never
  brought larger vehicles into use: X204-FSMD ended 37% above its best known solution. As
  upstream does, empty routes are now tried one per type, in shuffled type order, stopping at the
  first improvement. X204-FSMD, X233-FSMD and X670-FSMF drop to about 2% at 20 seconds. This
  changes the search path on every instance, not only mixed fleets.

## 0.18.1

### Changed

- **The C++ core is in namespace `ex_vrp`.** `pyvrp::` and `pyvrp::search::` are now `ex_vrp::` and
  `ex_vrp::search::`, and the `PYVRP_*_H` header guards are `EX_VRP_*_H`. They were kept to ease
  upstream merges, and ExVrp no longer takes them. Nothing changes for Elixir callers, and the code
  the compiler emits is the same.

## 0.18.0

### Added

- **Profiles can share matrices.** `Model.set_profiles/2` gives each routing profile a matrix pair
  by index and at most one row it replaces (`override_row`), so profiles that differ in one row,
  such as a depot row dated per departure hour, no longer each carry a full copy. In C++ a profile's
  matrix is a `MatrixView` over the shared `Matrix`; the mean-edge and neighbour passes read each
  distinct row once, so their cost follows the number of matrices rather than profiles. Models
  that set no profiles get one per matrix pair, as before.
- **Matrices as binaries.** A matrix or override row may be a binary of little-endian int64s in
  row-major order (`ExVrp.Matrix`). The NIF copies it in instead of walking nested lists, and
  `Model.validate/1` checks its size and diagonal without decoding it.

### Fixed

- **`Model.validate/1` rejects a model without one duration matrix per distance matrix.** It used
  to pass, and the NIF then raised `ArgumentError` when building the problem. The
  `set_duration_matrices/2` doc no longer claims distances stand in for missing durations; they
  never did.

## 0.17.0

### Changed

- **A break is taken along its leg, as late as the limit allows.** A break used to reset the clock
  where its leg began, so the whole leg counted after it: a driver carrying driving into a route,
  or a leg longer than the stretch left, needed a break more than the law does. A driver with
  3.1 h carried in and two 2.8 h legs to drive got two breaks; they now get one, 1.4 h out. The
  first break on a leg comes once either clock reaches its limit (or at the leg's end), and each
  further one once the tighter limit is reached again; one break stops both clocks, so the drive
  and work clocks now fold together (`BreakClocks`). Arrival times are unchanged, as is where the
  schedule reports a break. `DriveClock::merge` is no longer associative, so a route segment
  holding breaks extends the clocks by walking its reset legs rather than merging a summary of
  itself.

## 0.16.2

### Changed

- **Large models start searching sooner.** `PenaltyManager.init_from/2` computed its starting
  penalties in Elixir from every distance and duration matrix, pulled out of the NIF as lists, and
  a cost matrix per vehicle type; `Native.problem_data_mean_edge_measures/1` now does it in C++.
  The penalties are bit-identical, so solutions are unchanged. On a 593-client production model
  it takes 29ms instead of 696ms, which halves the setup every solve pays before its first search
  iteration, from its own runtime budget.

## 0.16.1

### Changed

- **The search no longer prices load dimensions nothing uses.** A dimension in which no client
  delivers or picks up and no vehicle type starts with load can never exceed capacity, yet every
  move evaluation computed its excess. Models that declare capacity types their orders do not use,
  as Zelo's do, run 23–34% fewer instructions per search iteration; solutions are unchanged, and
  models that use every dimension run as before.

## 0.16.0

### Added

- Rest clients: a break client flagged `:is_rest` lasts its vehicle type's new `:rest_duration`
  instead of its `:break_duration`. Like a break it resets both break clocks; the break pool never
  holds one, so the search never places one and a warm start's `:break` marker is never given one.
  Break repair never releases a rest from a route that still has clients, so one given in
  `:initial_routes` stays where it was put.
  `Solution.warm_start/1` keeps a rest as its own client index, and
  `Native.problem_data_rest_clients/1` lists them (`problem_data_break_clients/1` now leaves them
  out). Groundwork for daily rests that end a duty period.

## 0.15.0

### Added

- **New vehicle-type options make the solver place breaks.** `:max_drive_between_breaks` and
  `:max_work_between_breaks` cap what a vehicle does between two breaks, and `:break_duration` is
  how long each lasts; set it together with at least one limit. All opt-in: models without them
  solve exactly as before. The drive clock counts travel; the work clock counts travel plus client
  and reload service, never waiting. Every break resets both. The model adds a pool of break
  clients and the search places them; they never appear in `visits`, schedules, `num_clients` or
  `unassigned`. A break placed where the vehicle would wait anyway shortens that wait.
- The search prices a route that would need a break by the break's duration rather than as
  infeasible, so it lengthens routes, serves optional clients and saves vehicles by taking breaks,
  and places the real breaks before it hands a solution back.
- `:drive_carry_in` and `:work_carry_in` add driving and work done since the last break before the
  route to its first stretch; `:work_after_end` adds work after the last stop to its last stretch.
  `Model.validate/1` rejects a carry that alone exceeds its limit, since no break can fix it.
- A clock left past its limit in a solution counts as time warp, so the route is infeasible, but,
  like `drive_excess/1`, it never moves `end_time/1`. `ExVrp.Route.clock_excess/1` (drive) and
  `ExVrp.Route.work_clock_excess/1` report it.
- `ExVrp.Route.breaks/1` says where each break falls (`visits_before`, counted in `visits`) and
  when (`start_service`, `end_service`); `schedule/1` leaves breaks out.
- `:initial_routes` takes a `:break` among a vehicle type's clients as a break taken there. Each
  marker gets a break of its own from the pool, and the solve keeps it there unless moving or
  dropping it pays. `ExVrp.Solution.warm_start/1` writes a marker for every break. A marker on a
  vehicle type without limits between breaks, or more markers than the pool holds, is an invalid
  warm start.

### Changed

- On a vehicle type with limits between breaks, `ExVrp.Route.duration/1` includes break time and
  `wait_duration/1` does not.
- `ExVrp.Client` has an internal `:is_break` field that only the model's break pool sets.
  `Native.problem_data_num_clients/1` counts that pool; a solution's `num_clients` never does.
- `Model.validate/1` rejects a `:max_drive_between_breaks` or `:max_work_between_breaks` that is
  not positive, and a break client can no longer be required.
- Models without breaks search as fast as in 0.14.0 on the GCC 13 release build (within about 2%
  per iteration); the break work no longer evicts the search's small helpers from inlining. Models
  with breaks run 13–20% fewer instructions per iteration, and a local search no longer repeats
  rounds in which its search and break repair return each other to the same solution.
- `ExVrp.Neighbourhood.compute_neighbours/2` leaves break clients out: their zero matrix rows made
  them every client's nearest neighbours, crowding out real ones. `Native.problem_data_clients_nif/1`
  returns each client's `is_break` as a fifth element.

## 0.14.0

### Added

- **New `:max_drive` vehicle-type option caps a route's driving time.** Opt-in, default
  `:infinity`: models that don't set it solve exactly as before, and no existing option changes
  meaning. It counts only travel, summed over all trips; service, waiting and reload time don't
  count, so it can model a legal driving-time limit where the elapsed-time caps
  (`:shift_duration`, `:max_duration`) can't. Driving past it adds to the route's time warp, so the
  route is infeasible, and `ExVrp.Route.drive_excess/1` and `ExVrp.Solution.drive_excess/1` report
  how much. That excess never moves `end_time/1`, overtime or trip boundaries.
- `ExVrp.DurationSegment.drive/1` and `drive_excess/2`: the travel merged into a segment, and the
  part of it past a cap.

## 0.13.0

### Added

- **Vehicle locks.** `ExVrp.Model.set_vehicle_locks/2` locks a client to a vehicle type: any other
  vehicle type serving it pays the lock's price. Node-additive like the penalty channel, so every
  local-search move is priced with it. `ExVrp.Solution.lock_cost/1` reports the lock share of
  `penalty_cost/1`.
- **Trip-aware warm starts.** `:initial_routes` accepts `{:trips, [...]}` per vehicle type, and
  `ExVrp.Solution.warm_start/1` turns a solution back into `:initial_routes`, trips included. The
  warm-start trim now also runs on multi-trip routes.

### Fixed

- Builds with clang 14.

### Removed

- The 0.12.2 perturbation guard for same-vehicle groups. It served whole-route groups used as dock
  holds, which vehicle locks replace, and slowed convergence of small groups. **Upgrading:** a
  caller that holds clients on a vehicle with a whole-route same-vehicle group should switch to
  `set_vehicle_locks/2` in the same change. Without the guard, the search around such a plan goes
  back to rarely placing new optional clients, the problem 0.12.2 fixed.

## 0.12.2

### Fixed

- **New orders now get placed around a plan whose routes are held by same-vehicle groups.** When a
  warm-started plan had every route held as one group, the search mostly stayed on that plan and
  placed none of the unassigned optional clients, even where they fit. Perturbation was removing
  group members from routes that were already feasible; it now leaves them in place and spends
  the perturbation on inserting the unplaced clients instead. On synthetic held plans, the share of
  runs that placed new orders went from 2/20 to 12/20 and from 0/20 to 9/20, with the held clients
  visited unchanged. Removal is still allowed on infeasible routes, so route repair is unaffected.
  Why those removals trapped the search is not established; the change is justified by the
  measured effect only.

## 0.12.1

### Fixed

- **An infeasible warm start is now trimmed to feasibility where dropping visits can reach it.** The
  repair descent minimises penalised cost, not violations. Every client carries a prize and every
  violation only a finite penalty, so the descent can rationally take on a client and the time warp
  that comes with it. Where relocation is free it still lands somewhere feasible; where a
  same-vehicle group forbids moving a client off its route, the only way to accept one is to
  overload the route, and the seed can end up further from feasibility than it started — which is
  what produced `Warm start could not be repaired`.

  After the descent, visits are dropped until the seed is feasible. Rather than dropping the last
  stop of the latest route — which empties routes without repairing them — every position on the
  worst route is priced and the least-violating removal is kept. The dropped clients are exactly the
  ones the search is then free to re-insert wherever they do fit, so this costs coverage only where
  the day genuinely does not fit. The number of dropped visits is logged.

  Trimming applies only where it can finish, which is narrower than it sounds. Feasibility also
  requires that every required client be visited and every required client group be satisfied, and a
  removal only ever moves those the wrong way; and a route carrying reload trips cannot survive the
  rebuild each candidate goes through, because a route's clients are read back without their trip
  boundaries. So a seed already missing a required client, and a seed with multi-trip routes, are
  handed to the search untouched. Everywhere else a removal is taken only where it strictly improves
  the violation score, and the trimmed seed is kept only where it came out feasible — a trim that
  cannot finish leaves the descent's own result standing. The upshot is that this can only ever add
  coverage to a warm start, never take it away. The trim shares the repair time budget, with a
  backstop of 1000 drops behind it.

## 0.12.0

### Fixed

- **Object files follow `MIX_APP_PATH` instead of a fixed `c_src/obj`.** One object directory was
  shared by every build of the same source tree, and the build stamp living inside it clears
  the whole directory whenever its hash differs — so this repo's own build and a consumer
  depending on it by path would delete each other's objects and fail mid-link with
  `unable to rename temporary ... No such file or directory`. A second `mix compile` usually
  recovered, which is what kept it looking like flakiness rather than a bug.

- **The build stamp fingerprints the compile flags, not just the compiler.** It already forced a
  rebuild when a devenv/nix update swapped the compiler or glibc, but flags were invisible to it.
  A `SANITIZE=1` build therefore reused the normal build's `-flto` objects, which are LLVM bitcode
  the sanitizer link cannot read: `file not recognized: file format not recognized`. That was
  masked for as long as `task test:asan` wiped the objects by hand, and surfaced the moment the
  object directory moved. The stamp now covers `CXXFLAGS`, so any flag change forces a clean
  rebuild on its own, and `clean:nif` no longer points at the old path.

### Added

- **`max_distance_per_trip` on the vehicle type: a distance cap that resets at every reload.**
  `max_distance` bounds the whole route, summed over its trips, which models a vehicle that
  cannot refuel or recharge anywhere along the way — reloading buys it no extra range. That is
  the wrong model for a vehicle that refuels or charges while it is at the depot, whose real
  limit is one tank per trip. The two are independent: set either, both, or neither. A vehicle
  with `max_distance_per_trip: 250_000` may drive 140km, reload, and drive another 120km, which
  the same figure as `max_distance` would reject.

  Priced through the existing `excessDistance` channel rather than a new one, so `CostEvaluator`
  and `Solution` need no interface change and both violations are penalised at the same rate.

  `Route::hasDistanceCost()` now names the new cap too. It gates whether `CostEvaluator::deltaCost`
  prices distance at all, so omitting it would have left local search blind to the constraint in
  the most likely configuration of all — a per-trip cap with `max_distance` unset. That is the
  failure mode fixed for overtime in 0.8.0, and `test/max_distance_per_trip_test.exs` holds the
  gate to it.

  Delta evaluation decomposes each segment at its trip boundaries (`TripDistance`,
  `Proposal::tripExcessDistance`) instead of reusing `Proposal::distance`, whose flat prefix-sum
  subtraction deliberately discards trip identity. The fold that stitches segments together puts
  the arc _into_ a reload depot in the trip that ends there, not the one that starts there, which
  is where `Route::update()` puts it — the two paths have to agree on the same arrangement or
  local search chases violations that are only an artefact of the disagreement. Unlike
  `Proposal::excessLoad`, whose structure this mirrors, the accounting here is arc-additive, and
  that arc is the only place the boundary can land on the wrong side.

## 0.11.0

### Fixed

- **Opening a new trip is priced in the objective's own currency.** `Solution::insert`'s
  multi-trip branch estimated a new trip as raw distance units plus reload cost minus the prize,
  then compared that against `insertCost()`'s exact penalised delta in cost units. The two are
  not the same unit, so whenever a unit of distance cost more than one the estimate understated
  and opening a new trip beat plain insertions that were genuinely cheaper. It now goes through
  a new exact `insertTripCost` primitive. Benchmark objectives are unchanged — the cost was
  search effort, not solution quality.

  `LocalSearch::improveWithMultiTrip` keeps its optimistic estimate on purpose; the comment
  there records why, and the measurement.

### Added

- `ExVrp.Native.insert_trip_cost_nif/6`, backing the `insertTripCost` primitive above and
  completing the set alongside `insert_cost_nif/4` and `remove_cost_nif/3`. It prices opening a
  new trip in a route — a reload depot inserted at an index, with the node directly after it —
  as an exact penalised delta, reload cost included.

- `ExVrp.Solution.num_same_vehicle_violations/1`, and the NIF behind it. `isGroupFeasible()` is
  one flag over two unrelated constraints — the mutually exclusive client groups a disjunctive
  time window expands into, and the same-vehicle groups that keep clients on one route — so a
  caller could not tell which broke. The count is zero exactly when the violated group was a
  client group.

- **An infeasible warm start is now reported and repaired rather than seeded silently.**
  `IteratedLocalSearch.run/7` takes the initial solution as its incumbent and only replaces it
  with something cheaper, so a seed that does not satisfy the model leaves the search with no
  feasible incumbent to fall back on — and nothing said so. `:initial_routes` producing an
  infeasible solution now runs the same local-search descent that a cold start uses, capped at a
  quarter of the remaining runtime, and logs the outcome with a violation breakdown (time warp,
  excess load, excess distance, split groups, unvisited required clients).

  **This is a partial repair.** The descent minimises penalised cost, not violations, so it can
  take on a client and the time warp that comes with it and end further from feasibility than it
  started. The seed is kept unless the repair is cheaper on penalised cost. A repair that only
  ever removes is the outstanding work.

## 0.10.0

The objective gains a third channel. Penalties are per-`(profile, location)` costs carried in
their own channel rather than smuggled through the distance matrix, which is what frees that
matrix to hold a real distance.

This release also carries everything that was tagged `v0.9.0` but never published. **There is
no 0.9.0 on Hex** — upgrading from 0.8.0 lands here, and the coordinate removal below is part
of that upgrade. Locations no longer carry coordinates, and the SwapStar operator is gone;
distance matrices are now the solver's only notion of distance, and a model must supply one.

### Removed

- **Breaking: `:x` and `:y` are removed from `add_client/2` and `add_depot/2`.** They fed
  exactly two things: a Euclidean distance matrix generated when a model supplied none, and
  SwapStar's centroid pruning. The second is gone (below), and the first is now an explicit
  call. To migrate, drop the coordinates and derive the matrices from them instead:

  ```elixir
  # before
  Model.new()
  |> Model.add_depot(x: 0, y: 0)
  |> Model.add_client(x: 10, y: 10, delivery: [20])

  # after
  Model.new()
  |> Model.add_depot([])
  |> Model.add_client(delivery: [20])
  |> Model.set_euclidean_matrices([{0, 0}, {10, 10}])
  ```

  Coordinates are in _location_ order — depots first, then clients — which is the order
  `ProblemData` indexes by, not necessarily the order you called the builders in. Callers
  that already supply their own matrices (via `set_distance_matrices/2`) just drop the
  coordinates; nothing else changes for them.

- **Breaking: `Route.centroid/1` and `Solution.route_centroid/2` are removed,** along with
  the `problem_data_centroid_nif`, `solution_route_centroid`, `search_route_centroid_nif`
  and `search_route_overlaps_with_nif` NIFs. Locations have no coordinates to average.

- **Breaking: the SwapStar operator is removed,** including `create_swap_star_nif/2`,
  `swap_star_evaluate_nif/4`, `swap_star_apply_nif/3`, and `:swap_star` in
  `local_search_with_operators`. It was measured on the full benchmark corpus (21 instances,
  4 seeds, 120s cap) against a no-SwapStar baseline: not one instance improved beyond its
  noise band, while iteration throughput fell 13% overall and 33-90% on the large instances.
  The two production prize-collecting instances got 5-17% worse.

  Its overlap tolerance was not the lever. `overlapsWith` pruned route pairs by the polar
  angle of their centroids, which degenerates when a caller feeds synthetic collinear
  coordinates. Re-running with tolerance 1.0 — every pair evaluated, a strict superset of
  what correct geometry would select — was worse still. What remains untested is a bounded
  per-pass timeout: the operator is O(V² × N) per pass and ran unbounded in every arm, which
  is where the throughput went.

  SwapStar was never in the default operator set, so this changes no solve. `bench.smoke`
  objectives are unchanged.

- **Internal: the pybind11 bindings are deleted** (`c_src/ex_vrp/bindings.{cpp,h}`,
  `c_src/ex_vrp/search/bindings.cpp`, ~1 900 lines). They were never in the Makefile, and
  they had stopped compiling: they include a `pyvrp_docs.h` this repo does not generate, and
  they read the `Client::x` / `Depot::x` members the coordinate removal deleted.

  With them gone, four C++ members lost their last caller and are removed too:
  `ProblemData::replace`, `ProblemData::VehicleType::replace`, and the "does no validation,
  useful when unserialising" constructors on `Route` and `Solution`, which existed for
  pybind's pickle support. The last had already drifted — it took `overtime` but not
  `reloadCost`, so it silently built a `Solution` with `reload_cost` zero. No Elixir surface
  changes.

  `c_src/svg_crash_test.cpp` is deleted for the same reason: no build target and broken by
  the coordinate removal. `c_src/solver_test.cpp` was broken the same way but is a live
  valgrind harness behind `make test-solver`, so it is repaired rather than removed.

### Added

- **`Model.set_penalties/2` sets per-profile, per-location penalties**, one list per routing
  profile holding one cost per location in matrix order — depots first, then clients:

  ```elixir
  # location 1 costs 500 extra to visit on profile 0
  Model.set_penalties(model, [[0, 500, 0]])
  ```

  A penalty is charged once for each visited location, so it is a per-client cost rather than
  a per-leg one, and it is invariant under reordering within a route. It is _soft_: a large
  enough prize outbids it.

  Depot entries must be zero, and a nonzero one is rejected when the model is solved. Exact
  route evaluation sums penalties over a trip's clients while local search sums them over
  every visit, depots included; requiring depots to be free is what keeps those two
  definitions equal. Use a depot's `reload_cost` to price a reload.

- **`Solution.penalty_cost/1` returns a solution's total penalty.** Penalties are a real
  objective term, not an infeasibility penalty, so they survive on a feasible solution and
  `cost/1` minus `penalty_cost/1` reads back as the plan's cost with penalties excluded.

- **`Model.set_forbidden/2` marks locations a profile may never visit**, one list of location
  indices per routing profile:

  ```elixir
  # vehicles on profile 1 may not visit location 1
  Model.set_forbidden(model, [[], [1]])
  ```

  This is the _hard_ counterpart to `set_penalties/2`. Local search prunes a forbidden
  location rather than costing it, so no prize reaches it — where a large penalty is merely
  expensive and a big enough prize outbids it. Zone restrictions a vehicle may breach at a
  cost want `set_penalties/2`; restrictions it physically cannot breach want this. Callers
  who want both should set both.

  Forbidding works whatever the profile count, including single-profile models. The insertion
  filter used to skip a model with one profile, on the reasoning that every client is then
  equally reachable — true while reachability was inferred from a distance sentinel, false
  once it became explicit. It now skips only when nothing is forbidden anywhere, which
  preserves the VRPB/backhaul behaviour that guard existed for while letting a single-profile
  model forbid something and mean it. A car-only fleet with uniform zone exemptions collapses
  to one profile, so this is an ordinary shape rather than a corner case.

  Indices must name clients: a vehicle starts and ends at its depot regardless, so forbidding a
  depot is rejected rather than quietly doing nothing.
  `Solution.num_forbidden_visits/1` reports violations, and is zero on any solution the solver
  produced.

- `Model.set_euclidean_matrices/2` sets both matrices to the rounded Euclidean distances
  between the given coordinates, taking durations to equal distances. This is the explicit
  replacement for the implicit generation that used to happen inside `to_problem_data/1`.

- **`add_same_vehicle_group/3` accepts client indices, not just structs**, and callers that
  know their indices should pass them:

  ```elixir
  # resolves by structural equality — ambiguous between identical clients
  Model.add_same_vehicle_group(model, [c2, c3])

  # says exactly which clients are meant
  Model.add_same_vehicle_group(model, [1, 2])
  ```

  Struct resolution still works and is unchanged. See the note under **Changed** for why it
  cannot be made unambiguous.

### Changed

- **The `1_000_000_000` distance sentinel is no longer a reachability contract.** Five sites
  in the search layer read a distance-matrix cell back and compared it against that hardcoded
  literal to decide whether a vehicle could reach a location, which made the caller's choice
  of "unreachable" magic number an undocumented part of the solver's interface. They now call
  `ProblemData::isAllowed`, backed by the per-profile set `set_forbidden/2` populates.

  Callers that encoded unreachability as a huge distance must move to `set_forbidden/2`. A
  huge distance still costs a lot, so such a model stays _roughly_ correct — but it loses
  pruning, so the search wastes time proposing moves it used to skip, and nothing reports it.

  This also unifies the five sites: `isHardToPlace` probed depot `0` for every profile while
  the other four used the profile's real start depot. The predicate has no depot in it.

- **Fixed: the route operators could move a client onto a profile that forbids it.**
  `applyRouteOps` had no reachability check, unlike `applyNodeOps`. `SwapTails` and
  `SwapRoutes` exchange clients between two routes wholesale, across profiles, so either
  could carry a restricted client onto a vehicle barred from it.

  This was latent rather than new. The distance sentinel enforced the constraint through the
  objective — such a move cost 1'000'000'000, so `deltaCost < 0` never held and the operator
  never fired. Once reachability is a predicate and the distance channel carries real
  distances, nothing was left to stop it. Route operators now refuse to exchange clients
  between two routes unless every client on each is allowed on the other's profile.

- **Fixed: the node operators only checked the two nodes they were named after.**
  `applyNodeOps` gated a cross-route move on `U` and `V` alone, but `Exchange<2, *>` carries
  `n(U)` along and `SwapTails` carries both whole tails, so a forbidden client could ride
  across as a passenger without ever being the node under consideration. Same latent-not-new
  story as the route operators above: the distance sentinel used to make such a move
  non-improving, and nothing replaced it.

  The operators now declare how many nodes they move — `spanU`/`spanV` on `NodeOperator`,
  alongside the existing `affectsEntireTail` — and the gate checks exactly those. Checking
  spans rather than conservatively barring the whole pair matters: `Exchange<N, 0>` does not
  move `V` at all, and refusing those moves would cost solution quality for nothing. The
  check is now per operator rather than per pair, so one barred operator no longer abandons
  moves the others could legally make.

- **Fixed: the in-place swap moves inserted without checking reachability.** Two sites in
  `applyOptionalClientMoves` and `insertConstrainedFirst` replace a client with another at
  the same position when that is cheaper. Both are insertions, and neither goes through
  `Solution::insert`, so neither was covered by its filter. Whether they fired depended on
  there being a cost incentive to swap, which the new penalty channel supplies.

- `Model.validate/1` now rejects a model with no distance matrix. Previously such a model
  silently got Euclidean distances derived from coordinates.

- **`Model.validate/1` now checks the penalty and forbidden shapes**, so a malformed one comes
  back as `{:error, messages}` from `solve/2` rather than as an exception out of the NIF, which
  is how every other shape check in the model already behaved. It checks list count against
  profile count, row length against location count, index range, and that depot penalties are
  zero. Two changes of behaviour follow: an out-of-range forbidden index used to be dropped in
  silence, which gave a caller who mis-indexed no restriction and no warning; and a _negative_
  penalty was accepted, which is load-bearing rather than cosmetic — `CostEvaluator`'s delta
  shortcut assumes a penalty can only raise a move's cost. The NIF decode stays defensive
  underneath, since `Native.create_problem_data/1` is reachable directly.

- **`Solution.num_forbidden_visits/1` reports visits a route's own profile forbids.** Zero on
  anything the solver produces; a nonzero value means a violation reached the objective
  unnoticed. It deliberately does _not_ enter `feasible?/1` — a violation carries no penalty
  gradient, so failing the solution would strand the search with no way to repair it. The
  sentinel used to provide this backstop by accident, because a violating route was ruinously
  expensive and so showed up in `cost/1`; making reachability a predicate removed that, and
  this replaces it as an explicit reporting channel. A debug assertion in `Route`'s constructor
  catches it under `SANITIZE=1`.

- **A forbidden index that cannot be honoured is now an error, not a silent drop.** Out-of-range
  indices used to be dropped during decode, and depot indices were accepted but never consulted.
  Both left a caller who asked for a restriction with no restriction and no warning. Both are
  rejected now, at both layers.

- Penalties are added to the delta cost alongside distance rather than after the pruning
  shortcuts, so the shortcuts see them. Leaving them until last held `out` below its true value
  and weakened every prune in proportion to how large the penalties were. Pruning was still
  sound — it could only ever under-prune — but it got worse the more the feature was used.

- Routes cache which profiles could take their clients wholesale, so the route-operator
  reachability check is two bit tests rather than a walk over both routes on every pair. The
  clearing pass only runs when the instance forbids something.

- **Fixed: `add_same_vehicle_group/3` resolved clients by structural equality,** so two
  clients with identical attributes both resolved to the first matching index and the group
  failed validation with "duplicate clients". Each match is now consumed once. Coordinates
  used to mask this by making otherwise-identical clients distinguishable.

  Consuming each match once fixes the validation failure but not the ambiguity underneath
  it, and the remaining half is quieter: resolution still starts from the first equal
  client, so asking for the _last_ two of three identical clients binds the first two
  instead. The group is well-formed and validates — it just constrains the wrong stops, and
  nothing reports it. Equality cannot express position, so no amount of care inside this
  function closes the gap; the information only exists at the call site. **Callers that
  hold indices must pass indices** (see **Added**). Callers whose clients are genuinely
  distinguishable are unaffected either way.

- The vendored PyVRP core moved from `c_src/pyvrp/` to `c_src/ex_vrp/`. The old path read as
  pristine upstream, but ~23 of its files carry local feature patches (same-vehicle groups,
  forbidden windows, reload/multi-trip, depot service-duration removal, NIF/ILS plumbing),
  so an upstream bump must be a three-way merge rather than an overwrite. The `pyvrp::`
  namespace and `PYVRP_*` header guards are deliberately unchanged — they are what keeps
  those merges tractable.

## 0.8.0

Overtime is reworked. `max_overtime` — an allowance bolted onto `shift_duration` — is replaced by an
explicit `max_duration` hard cap, and a new `overtime_start` adds clock-based overtime for drivers
who are contracted until a time of day rather than for a number of hours.

### Changed

- **Breaking: `max_overtime` is replaced by `max_duration`.** The old field was an allowance added to
  `shift_duration` to derive the hard cap; `max_duration` now _is_ the hard cap. To migrate, add the
  two numbers together:

  ```elixir
  # before
  Model.add_vehicle_type(model, shift_duration: 480, max_overtime: 60, unit_overtime_cost: 10)
  # after
  Model.add_vehicle_type(model, shift_duration: 480, max_duration: 540, unit_overtime_cost: 10)
  ```

  `max_duration` defaults to `shift_duration`, which matches the old `max_overtime: 0` default: a
  route may not run past its nominal shift. Vehicle types that never set `max_overtime` need no
  change. Note that this default makes `unit_overtime_cost` inert on its own — duration-based
  overtime is only reachable once `max_duration` is raised above `shift_duration`. `usage-rules.md`
  has a section on the three fields and how they interact.

- **Multi-trip construction now respects `max_duration` rather than `shift_duration`.** Both places
  that decide whether another trip fits — `LocalSearch`'s trip-insertion heuristic and the initial
  solution builder — capped the route at `shift_duration`, so raising `max_duration` bought a
  single-trip route more room but never a multi-trip one. Behaviour is unchanged for vehicle types
  that leave `max_duration` at its default, since that default is `shift_duration`.

- **Breaking: `ExVrp.Native.search_route_max_overtime_nif` is removed.** Use
  `search_route_max_duration_nif/1` for the hard cap or the new
  `search_route_overtime_start_nif/1` for the contracted end of shift.
  `search_route_max_duration_nif/1` is unchanged in name but now reports the value the caller
  passed rather than `shift_duration + max_overtime`.

- `ExVrp.solve/2` and `solve!/2` are specced as returning `ExVrp.IteratedLocalSearch.Result`, which
  is what they have always returned — the specs said `ExVrp.Solution` and were silenced with
  `@dialyzer {:nowarn_function, ...}`. The specs are now correct and the suppressions are gone;
  dialyzer passes without them.

### Documented

- **`shift_duration` and `max_duration` both measure elapsed time, not time worked.** Route duration
  runs from route start to route end with idle time included, so neither field expresses "no more
  than N hours worked per day": a day of two short shifts separated by a long gap breaches an
  elapsed cap the driver's actual hours would clear. Concretely, a route with 300 units of driving
  spread across a 900-unit day is infeasible under `max_duration: 500`. `usage-rules.md` and the
  `ProblemData` docs now say so, and point at `Route.duration/1 - Route.wait_duration/1` for
  measuring worked time after the fact. No behaviour change — this was always true and undocumented.

### Added

- **`overtime_start`** on `ExVrp.VehicleType` — the contracted end of shift, on the same axis as
  `:time_windows`. When set, overtime becomes `max(0, route_end - overtime_start)`: a driver
  contracted until 16:00 who runs 09:00–17:00 has worked an hour of overtime even though the route
  lasted only the nominal eight. Defaults to `:infinity`, in which case overtime stays
  `max(0, duration - shift_duration)` as before.

- `ExVrp.Native.search_route_overtime_start_nif/1`, completing the search-route accessor set
  alongside `search_route_shift_duration_nif/1` and `search_route_max_duration_nif/1`.

- Doctests for `ExVrp` itself, so the moduledoc's end-to-end example is executed rather than
  asserted. The example's stated result was wrong (`[[1, 2], [3]]` at distance 8944 for an instance
  whose optimum is a single route at 68); it now shows real output, and notes that route entries are
  location indices.

### Fixed

- **Local search was blind to overtime cost whenever the hard cap was unbounded.**
  `Route::hasDurationCost` gates whether `CostEvaluator::deltaCost` prices the duration and
  time-warp terms of a move at all. It tested the old `max_overtime != 0`, whose natural translation
  (`overtime_start` being set) drops the duration-based case: with `shift_duration: 480,
max_duration: :infinity, unit_overtime_cost: 10` it returned `false`, so every move on that route
  was evaluated as if overtime were free. It now also accounts for a finite `shift_duration`.

- **Search-side overtime was wrong when forbidden windows were in play.** The search route derived
  its end time as `start + duration - time_warp`, but under forbidden windows `time_warp` carries
  violation penalties that are not shifts along the timeline. A route with `overtime_start: 250` and
  a forbidden window it had to idle through reported 0 overtime in the search where the final route
  reported 250. The search now uses the end time from the schedule walk it already performs, and the
  two agree.

## 0.7.1

### Added

- `usage-rules.md`, consumed by [usage_rules](https://hexdocs.pm/usage_rules), so agents working in
  a consuming project get ExVrp's semantics at request time instead of inferring them. It documents
  the traps that are invisible from the type specs: location indices being offset by the depot
  count, capacity dimensions having to match the first vehicle type, `:time_windows` being the only
  accepted way to give a vehicle its hours, `required: false` meaning nothing without a prize, and
  `IteratedLocalSearch.Result.cost/1` being an objective rather than a distance.
- `CHANGELOG.md` and `usage-rules.md` are now shipped in the package and rendered in the docs — the
  package included neither before.
- `usage-rules.md` also covers the cost model (`unit_distance_cost`, `unit_duration_cost`,
  `fixed_cost`, and the fact that duration is free by default and dwarfs distance once service times
  are counted), warm-starting via `:initial_routes`, multi-trip via `reload_depots`, and `:log_label`.
- **Doctests.** The project had none, so every `iex>` example in the moduledocs was unverified —
  which is how two fabricated result values survived in the docs. `ExVrp.Client`, `ExVrp.ClientGroup`,
  `ExVrp.Depot`, `ExVrp.NeighbourhoodParams`, `ExVrp.PerturbationManager` and `ExVrp.VehicleType` are
  now executed as doctests (13 in total). Examples that used elided `...` output were reshaped into
  runnable form rather than deleted.

### Fixed

- **`Solver.solve/2`'s `:max_runtime` was documented as seconds.** It has always been milliseconds —
  `resolve_max_runtime_ms/1` passes the value straight through — so the docstring's
  `max_runtime: 60.0` example asked for a 60 millisecond solve. `ExVrp.solve/2` already documented it
  correctly; the two now agree, and both point at `StoppingCriteria.max_runtime/1` being the one that
  takes seconds.

- **README quick start printed results the code does not produce.** It claimed
  `routes #=> [[1, 2], [3]]` and `distance #=> 8944`; the actual output is `[[2, 1, 3]]` and `68`.
  The install snippet still pinned `~> 0.4.0`, and the prerequisites said Elixir 1.15+ against
  `elixir: "~> 1.18"` in `mix.exs`. The development section now also documents `EX_VRP_FORCE_BUILD=1`,
  without which `c_src/` edits are silently ignored in favour of a precompiled artifact.

- **Flaky timing tests made load-independent.** `ExVrp.TimeoutTest`, `ExVrp.SolveTest`,
  `ExVrp.OscillationPreventionTest` and `ExVrp.PrizeCollectingEdgeCasesTest` all asserted on elapsed
  time, so `mix check` failed intermittently: running ex_unit alongside dialyzer, credo and reach
  starves the schedulers, and a 250ms budget reported 892ms while a 1.5s oscillation guard took
  3734ms. `TimeoutTest` had also assumed `result.runtime` was not a wall-clock measurement; it is,
  just taken inside the ILS loop.

  The oscillation tests were measuring the wrong thing entirely. Those searches complete their full
  iteration budget in 10-29ms; oscillation manifests as a search stalling inside an iteration and
  being cut off by `max_runtime` after a handful, not as a slow wall clock. They now assert that the
  iteration budget was completed, which is immune to machine load. The timeout tests assert that the
  stopping criterion _fired_ — the run ended well short of the default 10_000 iterations — and keep
  only a loose runtime ceiling to catch a criterion that is ignored outright. All timing-sensitive
  solves also pin `num_starts: 1` so one chain's budget is what is being measured.

  `SolveTest` additionally passed `max_runtime: 0.001`, a float left over from the seconds
  assumption, where `solve_opts` declares `pos_integer()`.

### Changed

- The `ExVrp.ABBenchmark.*` modules live under `dev/` and are not shipped in the package, but were
  still published to HexDocs. They are now filtered out, which also clears the `mix docs` warnings
  about their hidden types.

### Known issues

- `ExVrp.Route`'s `trips` field is declared on the struct and in its typespec, but
  `ExVrp.Solution.routes/1` never populates it — it is always `[]`, even on a route that made three
  trips. Use `ExVrp.Route.num_trips/1`. Documented in `usage-rules.md`; populating the field is a
  behavioural change left for a later release.

## 0.7.0

### Fixed

- **`solve/2` with `num_starts > 1` picked the winning start on the wrong metric.**
  `IteratedLocalSearch.Result.cost/1` returned `best.distance`, while every ILS chain
  minimises `unit_distance_cost × distance + unit_duration_cost × duration +
fixed_cost × vehicles + uncollected prizes`. `Solver.finalize_best/3` ranks starts
  with that function, so the cross-start winner was chosen on one term of an
  objective no start had optimised. It now returns the full objective
  (`stats.final_cost`), still `:infinity` when infeasible.

  This is a **behavioural change for callers reading `Result.cost/1` as a distance** —
  it now equals distance only when `unit_duration_cost` is 0, no vehicle type sets a
  `fixed_cost`, and every client is visited. Measured on a 153-order instance with a
  fixed vehicle cost: the old rule returned a 7-vehicle plan, the new rule a
  6-vehicle plan that was also shorter in duration.

### Changed

- **`IteratedLocalSearch.Params` default `max_no_improvement` lowered from `50_000`
  to `800`.** Upstream PyVRP's `150_000` assumes runs of millions of iterations; a
  two-minute solve of ~150 locations runs about 10_000, so any threshold in that
  range left `maybe_restart/1` unreachable and a stalled chain simply burned its
  remaining budget. On the same instance `800` fires 3-6 restarts per start and
  raises total iterations ~29%. Pass `ils_params` to override.

- Per-iteration and per-start setup logging dropped from `:info` to `:debug`
  (`ILS iteration`, `LocalSearch created`, `Initial solution generated`,
  `Total setup time before ILS`, `Total solve time`). An 8-start two-minute solve
  emitted over a thousand `:info` lines, burying everything else in the host's log.

### Added

- Parallel solves log one `[exvrp start N] candidate:` line per finished start
  (cost, distance, duration, routes, clients, iterations), and
  `Parallel solve complete` names the winning start. `ILS completed` is prefixed
  with `[exvrp start N]` so interleaved chains can be told apart. Indices are the
  original spawn indices and stay stable when a start fails.

- **New `:log_label` option on `solve/2`.** Start indices only tell chains apart
  _within_ one solve, so a host running several solves concurrently would see the
  same `[exvrp start 0..3]` labels from all of them. `log_label: "relaxed_15"`
  namespaces every line of that solve:

      [exvrp relaxed_15 start 2] ILS completed in 4210ms (3180 iterations)
      [exvrp relaxed_15 start 2] candidate: cost 977440, distance 252435, ...
      [exvrp relaxed_15] Parallel solve complete: 4 starts, ... best from start 2: ...

  Defaults to `nil`, which keeps the unlabelled format.

## 0.6.0

### Added

- **Exhaustive-on-best polishing in Iterated Local Search (PyVRP #988).** When a
  candidate becomes a new global best, it is now polished with a non-perturbing
  (exhaustive) local-search pass before being recorded as the best. Controlled by
  the new `exhaustive_on_best` field on `IteratedLocalSearch.Params` (default
  `true`). The polished result replaces the candidate only when it is feasible;
  an infeasible polish falls back to the original candidate.

- New `exhaustive` argument on `Native.local_search_run/5` (default `false`),
  backing the polishing pass. Passing `true` skips perturbation and runs a pure
  intensification search, matching PyVRP's `exhaustive` flag.

### Changed

- `IteratedLocalSearch.Params` default `max_no_improvement` restored from an
  accidental `5_000` to `50_000` (upstream PyVRP uses `150_000`).

- **NIF `local_search_run_nif` arity changed from 4 to 5.** This bumps the
  minor version because the precompiled artifact is version-pinned: consumers
  must pull the `v0.6.0` release binary (or force a local build with
  `EX_VRP_FORCE_BUILD=1`) — the `v0.5.x` artifact exposes the old arity-4 NIF
  and will fail to load against this release.

## 0.5.3

### Added

- **Warm-start solver via `:initial_routes` option on `ExVrp.solve/2`.** The
  outer list position maps to the vehicle type index; each inner list is the
  sequence of client IDs visited by that vehicle type. Empty inner lists are
  skipped. Example:

  ```elixir
  ExVrp.solve(model, initial_routes: [[1, 2, 3], [], [4, 5]])
  # vehicle type 0 → clients 1, 2, 3; vehicle type 2 → clients 4, 5
  ```

  Use this when you already have a known-good (or even partially-known)
  assignment to seed the solver — e.g. inserting new orders into existing
  routes — instead of cold-starting from an empty solution.

- New `Native.create_solution_from_routes_with_types/2` NIF backing the
  warm-start path. Takes `[{vehicle_type, [client_id, ...]}, ...]`, unlike the
  existing `create_solution_from_routes/2` which hardcodes vehicle type 0 and
  is only suitable for homogeneous fleets.

### Robustness

- Warm-start inputs are bounds-checked in the NIF before constructing the
  C++ `Solution`: vehicle type indices outside `[0, numVehicleTypes())` and
  client IDs outside `[numDepots, numLocations)` now raise `ArgumentError`
  with a descriptive message instead of segfaulting.
- `ExVrp.solve/2` rescues any `ArgumentError`/`RuntimeError` from the
  warm-start NIF and falls back to an empty-solution start with a warning
  log. Structurally invalid `:initial_routes` (duplicate clients, malformed
  tuples, too many routes for `num_available`) no longer crash the solve.
- Capacity-overloaded or time-window-violating warm-starts are passed through
  to the solver unchanged — these are valid infeasible starting points that
  the solver can repair via penalties.

## 0.5.2

### Internal

- Static analysis baseline: zero findings across credo, sobelow, ex_dna, and
  reach (arch/dead-code/smells/candidates). Wired into `mix check` and the
  pre-commit hook; PRs also run `mix reach.check --changed`.
- Performance: hot validators in `Model` and `Read` switched from
  `Enum.at`-in-loop and length checks to `Stream.with_index`, `Enum.sum_by`,
  `List.to_tuple` + `elem/2`, and `Enum.zip_with`.
- Architecture: `ExVrp.Native` is now a true PDG leaf (type-erased
  `Model.t()` in the @spec) with explicit reach forbidden rules.
- Safety: replaced `String.to_atom/1` in TSPLIB parsing with
  `String.to_existing_atom/1` + rescue.

## 0.5.1

### Added

- Forbidden time windows in route planning: support for multiple disjunctive
  feasibility windows on vehicle time, used by the local search to evaluate
  insertions against reload-time constraints (see `test/forbidden_window_test.exs`).

### Fixed

- AddressSanitizer / Valgrind setup stabilised across the C++ search code
  (`LocalSearch`, `Route`, `Solution`, `CostEvaluator`).

### Internal

- Removed the in-tree `credo/append_in_loop.ex` custom check (and its test);
  superseded by upstream tooling.

## 0.5.0

### Breaking Changes

- **VehicleType: replaced `tw_early`/`tw_late`/`forbidden_windows` with `time_windows`**

  The `VehicleType` API now uses a single `:time_windows` option (list of `{start, end}` tuples)
  instead of separate `:tw_early`, `:tw_late`, and `:forbidden_windows` options.

  ```elixir
  # Before
  Model.add_vehicle_type(model,
    num_available: 1,
    capacity: [100],
    tw_early: 0,
    tw_late: 28_800
  )

  # After
  Model.add_vehicle_type(model,
    num_available: 1,
    capacity: [100],
    time_windows: [{0, 28_800}]
  )
  ```

  Multiple disjunctive time windows are now first-class:

  ```elixir
  Model.add_vehicle_type(model,
    num_available: 1,
    capacity: [100],
    time_windows: [{0, 500}, {600, 1000}]
  )
  ```

  When `:time_windows` is omitted, it defaults to `[{0, :infinity}]` (no time constraint).

  Passing `:tw_early`, `:tw_late`, or `:forbidden_windows` directly now raises an
  `ArgumentError` with a migration hint.

- **Invalid time windows are silently filtered** instead of raising. Windows where
  `start >= end` are dropped. If all windows are invalid, the vehicle gets
  `tw_early: 0, tw_late: 0` (effectively unusable).
