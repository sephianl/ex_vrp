#!/usr/bin/env bash
# Runs every (instance, variant, seed) solve, each on a physical core no other solve holds,
# then validates the results. Finished solves are skipped, so a run resumes. See README.md.
# ExVrp solves run the checkout in the working directory, so running this from another
# worktree measures that worktree's solver. VARIANTS limits the variants run, and CORES (CPU
# ids, space-separated) the cores they may use, to share the machine with another run.
#
#   [VARIANTS="exvrp-default exvrp-no-restart"] dev/delivery_scale/run.sh <out_dir> <budget_s> <workers> <seeds...>
set -euo pipefail

out=$(realpath -m "$1") budget=$2 workers=$3
shift 3
seeds=("$@")
here="$(cd "$(dirname "$0")" && pwd)"
python="$here/.venv/bin/python"
physical_cores=${CORES:-$(lscpu -p=CORE,CPU | grep -v '^#' | sort -t, -k1,1n -u | cut -d, -f2 | tr '\n' ' ')}
mkdir -p "$out"

variants=(${VARIANTS:-exvrp-default exvrp-no-restart pyvrp})
jobs=()
for instance in ds-s10000 ds-s2000; do
  for seed in "${seeds[@]}"; do
    for variant in "${variants[@]}"; do
      jobs+=("$instance $variant $seed")
    done
  done
done

run_job() {
  local instance=$1 variant=$2 seed=$3 core lock
  local file="$here/instances/$instance.json.gz" result="$out/$instance.$variant.s$seed"
  [[ -s $result.json ]] && return
  for core in $physical_cores; do
    exec {lock}>"$out/.core$core.lock"
    flock -n "$lock" && break
    exec {lock}>&-
  done
  echo "$(date +%T) core $core: $instance $variant seed $seed"
  case $variant in
    exvrp-default) taskset -c "$core" mix run "$here/solve_exvrp.exs" "$file" "$budget" "$seed" "$result.json" ;;
    exvrp-no-restart) taskset -c "$core" mix run "$here/solve_exvrp.exs" "$file" "$budget" "$seed" "$result.json" 150000 ;;
    pyvrp) taskset -c "$core" "$python" -I "$here/solve_pyvrp.py" "$file" "$budget" "$seed" "$result.json" ;;
  esac >"$result.log" 2>&1 || echo "FAILED: $instance $variant seed $seed, see $result.log"
}

export -f run_job
export here out budget python physical_cores

printf '%s\n' "${jobs[@]}" | xargs -P "$workers" -L 1 bash -c 'run_job "$@"' _

for instance in ds-s10000 ds-s2000; do
  "$python" -I "$here/validate.py" "$here/instances/$instance.json.gz" "$out/$instance".*.json
done
