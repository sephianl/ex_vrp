#!/usr/bin/env bash
# Downloads SolverForge's delivery-scale instances into dev/delivery_scale/instances/ and checks
# them against the sha256 sums their manifest pins. The instances are not vendored: the
# solverforge-bench repository states no license.
set -euo pipefail

commit=6aa5acc9d28d
base="https://raw.githubusercontent.com/SolverForge/solverforge-bench/main/huge-scale/delivery-scale/data/deliveries/instances"
dir="$(dirname "$0")/instances"
mkdir -p "$dir"

declare -A sha256=(
  [ds-s2000]=a79a1d074ff55a629e7416c0c3ece2a1e2316b30bfb790f82c4455e8510204e3
  [ds-s10000]=6812b490ededb4735fa546ff0c4e0220634bf259f7de5ae1d2faefdbec5bc4a9
)

for name in "${!sha256[@]}"; do
  curl -fsSL "$base/$name.json.gz" -o "$dir/$name.json.gz"
  echo "${sha256[$name]}  $dir/$name.json.gz" | sha256sum --check
done

echo "harness commit the published results used: $commit"
