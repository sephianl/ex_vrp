# ExVRP — Elixir PyVRP Bindings

Elixir bindings for [PyVRP](https://github.com/PyVRP/PyVRP) — a state-of-the-art VRP solver. Direct port of the Python API using the same C++ core via NIFs.

The metaheuristic is **Iterated Local Search + Late Acceptance Hill-Climbing** — and so is upstream's. **This is inherited, not a divergence.** PyVRP itself dropped hybrid genetic search in v0.13.0 (PR #778, merged 2025-12-22; tagged 2026-01-15), deleting population management, crossover, diversity, and the repair module. ExVRP forked from `main` inside the three-week window between that merge and that tag, so it never had a GA to remove. Don't "restore" one, and don't read the ILS as a shortcut we took.

Expect the literature to contradict this: PyVRP's own citation (Wouda, Lan & Kool 2024, _INFORMS J. Computing_ 36(4)) still describes the package as hybrid genetic search, because it predates the rewrite. The paper is stale, not the code. See the skill's "Fork Point & Upstream Divergence" section for the full story and for what we've since changed vs inherited.

## Quick Context

- **What**: Library (hex package) that wraps PyVRP's C++ solver for Elixir
- **Consumer**: [Zelo](https://github.com/sephianl/zelo) planner pipeline uses this as a dependency
- **For users of the package**: `usage-rules.md` (shipped with it, and linked from Zelo's AGENTS.md); keep it in step with the API
- **PyVRP docs**: https://pyvrp.readthedocs.io/ for algorithm concepts; the ported C++ core is in `c_src/ex_vrp/`
- **Elixir API**: the `@moduledoc`/`@doc`/`@type` in `lib/ex_vrp/*.ex`

## Working on This Project

### Use the skill

Load the `exvrp-reference` skill (`.claude/skills/exvrp-reference/SKILL.md`) before diving into implementation — it has what the code docs don't: the solve pipeline, how each constraint is enforced in the C++ search, fork history, and the test map. `mix run .claude/skills/verify_citations.exs` checks that every code reference in it still resolves.

### Workflow

- Enter plan mode for non-trivial changes (3+ steps or architectural decisions); if something goes sideways, stop and re-plan
- Design for the ideal: start from what the API or output should be, then work out how to get there
- Self-review your diff before presenting: unused params, scattered logic, naming
- **Always run tests (`mix test --include nif_required`) and the quality smoke (`mix bench.smoke`) after any changes** — tests catch correctness regressions, the smoke catches solution quality regressions. For a full A/B, `mix bench.run` and `mix bench.speed` on each side then `mix bench.compare` (prefer CI, the `benchmark` label: local objective runs are noisier)
- Run tests in Bash and read only the end (`mix test path/to/test.exs --include nif_required 2>&1 | tail -20`): NIF builds and solver runs are verbose. Scope runs to what changed; read more only to diagnose a failure

### Building & Testing

```bash
mix deps.get && mix compile                # builds the NIF from c_src/ too, in a git checkout
mix test                                   # pure Elixir tests
mix test --include nif_required            # includes NIF-dependent tests
mix check                                  # compiler, credo, dialyzer, sobelow, ex_dna, reach, usage_rules, tests

# Real-planning benchmarks (this repo, priv/benchmark_data/production/):
mix test test/production_benchmark_test.exs --include production_benchmark        # feasibility gate (long)
mix test test/production_benchmark_test.exs --include production_benchmark_quick  # 5-seed quick check
# A/B harness: dev/ab_benchmark/ — objective (Runner + Comparator), speed (Speed, `mix bench.speed`)

# Literature benchmarks vs PyVRP's published gaps and CVRPLib optima (dev/literature/; needs 7z).
# Running it on the benchmark machine: follow the step-by-step runbook in dev/literature/README.md.
mix bench.lit.fetch                                                  # download instances, check every BKS on our model
mix bench.lit.run --passmark <single-thread score> --seeds 1,2,3,4   # resumable; --budget-scale 0.02 --limit 2 for a smoke
mix bench.lit.report run.jsonl --html report.html
```

Requires C++20 compiler (gcc 11+ or clang 14+).

> **Compiler matters for speed:** the Linux release NIF is built with ubuntu-26.04's GCC 15, and
> GCC 13, GCC 15 and Clang inline the search differently enough to move it by 5–10%. devenv pins
> GCC 15 (`devenv.nix`) so local builds and the CI A/B measure what ships; the workflows pin the
> runner image rather than use `ubuntu-latest`, so an image change can't swap the compiler silently. Measure solver speed as
> instructions at a fixed iteration count (`mix bench.speed`), not wall-clock on a busy machine. Keep the
> break-free path free of break work: break-only code goes in `[[gnu::noinline]]` helpers, and the
> small hot accessors are `[[gnu::always_inline]]`, so no compiler's size heuristics evict them.
> The release NIF is also built with profile-guided optimisation (`task nif:pgo`, trained by
> `mix pgo.train`), about 7% faster than a plain build; `mix bench.speed` and the CI A/B measure
> plain builds, so a change's measured gain is before PGO's. `mix bench.speed --cycles` adds an
> estimated cycle count from Callgrind's cache and branch simulation, for changes that move
> memory access or branching more than instructions.

> **Where the NIF comes from:** in a git checkout — this repo, or Zelo with ex_vrp as a path
> dependency — `mix compile` builds the NIF from `c_src/` (`build_nif_from_source?/0` in
> `mix.exs`). A Hex install downloads the precompiled `.so` from the GitHub release instead, so a
> version whose release has no artefact yet fails to load the NIF there ("all solves suddenly
> fail"); `EX_VRP_FORCE_BUILD=1` builds from source anyway. A consumer with a path dependency
> still has to recompile the dependency to pick up C++ edits:
> `mix deps.compile ex_vrp --force`. `SANITIZE=1` builds with AddressSanitizer/UBSan.

### C++ / NIF

- NIF bindings use the **Fine** library for ergonomic C++ <-> Elixir interop; resources are reference-counted shared_ptrs
- After changing C++ code: `task test:asan` (tests under AddressSanitizer + UBSan) to catch memory issues
- After toolchain changes (compiler version, NIF flags): clean build with `task clean:nif` first
- C++ quality checks: `task cpp:check` (cppcheck + clang-tidy), `task cpp:format:check`; run `task cpp:format` before committing C++ changes

### Key Conventions

- PyVRP API parity: match Python naming/behavior where possible, use Elixir idioms for the wrapper
- `:infinity` atoms → `INT64_MAX` in NIFs (for tw_late, shift_duration, max_distance, max_reloads)
- All solver times are integers (not floats) — seconds or distance units
- `cost()` returns `:infinity` for infeasible solutions; `penalised_cost()` always returns a number

### Code Style

**Read [STYLE.md](STYLE.md)** — the 13 non-negotiable rules, shared with Zelo. The ones that bite
most often here:

- No inline comments on code — explain via function names and moduledoc
- Pattern match on function heads, not `case` in body
- Shallow nesting — extract helpers early
- No `opts` keyword lists as parameters; use explicit, well-named ones
- Every piece of logic in exactly one place — extend the existing function, don't copy it
- Names must be meaningful where they are referenced, not just where they are defined

### Adding New Features

1. Check if PyVRP C++ already supports it (look in `c_src/ex_vrp/`)
2. Add NIF binding in `c_src/ex_vrp_nif.cpp` + `lib/ex_vrp/native.ex`
3. Add Elixir API in the appropriate module (Model, Solution, etc.)
4. Add validation in `Model.validate/1` if needed
5. Write tests (see test map in skill for organization)
6. Document it for users in `usage-rules.md` when it changes how the API is used
7. Run benchmarks to verify no regression

### Cross-Repo Work (Zelo + ExVRP)

When a Zelo planner change requires ExVRP changes:

1. Implement and test in ex_vrp first
2. Bump version in `mix.exs`
3. Update Zelo's dependency to point to the new version
4. Test integration in Zelo

### Subagents

Delegate when the answer is much smaller than what has to be read, such as deep research into
the PyVRP C++ sources or an unfamiliar area: the built-in `Explore` agent. Keep architecture, the
NIF interface (Elixir <-> C++ boundary) and decisions in the main context.

<!-- usage-rules-start -->
<!-- ex_check-start -->
## ex_check usage
_ex_check_

[ex_check usage rules](deps/ex_check/usage-rules.md)
<!-- ex_check-end -->
<!-- sephia_credo-start -->
## sephia_credo usage
_Credo checks for common Elixir pitfalls_

[sephia_credo usage rules](deps/sephia_credo/usage-rules.md)
<!-- sephia_credo-end -->
<!-- sobelow-start -->
## sobelow usage
_Security-focused static analysis for Elixir & the Phoenix framework_

[sobelow usage rules](deps/sobelow/usage-rules.md)
<!-- sobelow-end -->
<!-- usage_rules-start -->
## usage_rules usage
_A config-driven dev tool for Elixir projects to manage AGENTS.md files and agent skills from dependencies_

[usage_rules usage rules](deps/usage_rules/usage-rules.md)
<!-- usage_rules-end -->
<!-- usage_rules:elixir-start -->
## usage_rules:elixir usage
[usage_rules:elixir usage rules](deps/usage_rules/usage-rules/elixir.md)
<!-- usage_rules:elixir-end -->
<!-- usage_rules:otp-start -->
## usage_rules:otp usage
[usage_rules:otp usage rules](deps/usage_rules/usage-rules/otp.md)
<!-- usage_rules:otp-end -->
<!-- usage-rules-end -->
