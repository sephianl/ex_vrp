# Exclude NIF-dependent tests until C++ bindings are implemented.
# Run with `mix test --include nif_required` to include them.
# `:eu561_full` solves the 2,500-client synthetic week; `:pending_*` pin what an open issue plans.
ExUnit.configure(
  exclude: [:production_benchmark, :production_benchmark_quick, :benchmark, :eu561_full, :pending_vrp22, :pending_vrp23]
)

ExUnit.start()

# Suppress info-level solver logs during tests to keep CI output clean.
Logger.configure(level: :warning)
Application.ensure_all_started(:credo)
