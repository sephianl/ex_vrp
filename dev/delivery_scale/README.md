# Delivery at scale: ExVrp vs PyVRP on SolverForge's 10k-stop instance

[SolverForge's benchmark](https://solverforge.org/benchmarks/) publishes one huge routing
instance: `ds-s10000`, 10,000 deliveries with capacity and time windows, 239 identical
vehicles, one depot, 300 s. PyVRP has the best total travel time there (653,485 s; SolverForge
760,409; OR-Tools 1,135,920). It is the only public instance at this size, where search speed
decides the result, so it is where we measure ExVrp against PyVRP at scale. `ds-s2000` is the
same generator at 2,000 deliveries.

The rules, from their validator: every delivery served once, at most 239 routes, capacity 200
per route, every service _ends_ by `max_end` (we and PyVRP take `tw_late = max_end - service`),
routes leave the depot at `departure_time`, travel seconds are `floor(euclidean / 10 + 0.5)`.
The objective is total travel time. `validate.py` re-checks every result against those rules
and recomputes the travel, so no solver's own cost is trusted.

Three variants, each one single-threaded solve per seed:

| variant            | what it is                                                                  |
| ------------------ | --------------------------------------------------------------------------- |
| `exvrp-default`    | ExVrp as released: restarts from the best after 800 iterations without one  |
| `exvrp-no-restart` | `max_no_improvement: 150_000`, upstream's value, which never fires in 300 s |
| `pyvrp`            | PyVRP from PyPI, set up as solverforge-bench's own adapter sets it up       |

## Running it on the benchmark machine

**1. Checkout and build.** In the repo root, in the dev shell (`devenv shell`):

```bash
git switch delivery-scale-bench
mix deps.get && mix compile        # EX_VRP_FORCE_BUILD=1 when measuring C++ changes
```

**2. PyVRP.** Into a venv next to this README (the run looks for it there):

```bash
python3 -m venv dev/delivery_scale/.venv
dev/delivery_scale/.venv/bin/pip install pyvrp
```

On NixOS the wheel cannot find `libstdc++.so.6`. Point it at the dev shell's GCC and check:

```bash
export LD_LIBRARY_PATH=$(dirname $(g++ -print-file-name=libstdc++.so.6))
dev/delivery_scale/.venv/bin/python -I -c "import pyvrp"     # no output means it loads
```

**3. Instances.** `dev/delivery_scale/fetch.sh` downloads both and checks their sha256 against
SolverForge's manifest. Expect two `OK` lines. They are not committed: their repo has no license.

**4. Check the machine is idle** (`uptime` near 0) and count physical cores
(`lscpu | grep -E "^(Core|Socket)"`). Each solve holds the matrix two or three times over
(10k: 0.8 GB per copy), so allow about 3 GB per worker.

**5. Run.** Workers at most the physical core count, minus one for the system:

```bash
dev/delivery_scale/run.sh dev/delivery_scale/results 300 6 1 2 3 4
```

That is 2 instances × 3 variants × 4 seeds = 24 solves of about 5.5 minutes, so about 25
minutes on 6 workers. It prints each solve as it starts and resumes when rerun, skipping
finished solves. Per solve it writes `<instance>.<variant>.s<seed>.json` (routes, and for ExVrp
the search trace) and a `.log`.

**6. Read the table it ends with.** One row per solve, validated travel time last. A rule
violation shows in that column as text, and so does a validated travel that differs from what
the solver reported — either is a bug in the harness or a solver, not a result.

## Notes

- Iterations are not comparable between the two ExVrp variants: every new best is polished by
  an exhaustive local search over all clients (`exhaustive_on_best`, about 0.5 s at 10k), and
  restarting from the best produces many tiny new bests. Compare iterations between
  `exvrp-no-restart` and `pyvrp`, where the loops do the same work.
- The ExVrp budget includes building the initial solution (about 15 s at 10k); the travel
  matrix is built before the clock starts, for both solvers.
- PR #51 (restart after 5% of the budget without a new best) is not a variant here. At 10k it
  would restart after 15 s of no new best, which `exvrp-no-restart`'s trace shows happens.
