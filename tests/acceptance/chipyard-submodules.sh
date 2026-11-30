#!/usr/bin/env bash
set -euo pipefail

source "${REPO_ROOT:?}/tests/acceptance/common.sh"
source "$REPO_ROOT/tests/acceptance/simulation.sh"

function require_submodule_stub() {
    local path=$1
    [[ -d $path && -z $(find "$path" -mindepth 1 ! -type d -print -quit) ]] ||
        fail "Expected a submodule stub at $path"
}

workspace="$ACCEPTANCE_WORK/submodule-selection"
presolve create-project "$workspace"
build_smoke_payload branches

printf '%s\n' 'Builds and simulates stock Rocket with the default Chipyard submodules.'
run_packaged_tool "$workspace" default-submodules-resolve resolve
cp -- "$workspace/hardware.lock" "$ACCEPTANCE_ARTIFACTS/default-submodules.lock"
run_packaged_tool "$workspace" default-submodules-build build baseline
run_packaged_tool "$workspace" default-submodules-run run baseline "$ACCEPTANCE_WORK/payload/branches.elf"
simulation_passed "$ACCEPTANCE_ARTIFACTS/default-submodules-run.log"
checkout=$(generated_run default-submodules-build)/chipyard
for path in generators/gemmini generators/constellation/espresso \
    generators/constellation/src/main/resources/csrc/netrace \
    generators/hardfloat/berkeley-softfloat-3 generators/hardfloat/berkeley-testfloat-3; do
    require_submodule_stub "$checkout/$path"
done

printf '%s\n' 'Selects Gemmini, checks its pin, and elaborates its stock Chipyard configuration.'
cp -- "$workspace/build.sbt" "$workspace/default-build.sbt.saved"
printf '\nhardwareDependencies += Generator.chipyard("gemmini")\n' >> "$workspace/build.sbt"
mkdir -p -- "$workspace/config/gemmini"
cat > "$workspace/config/gemmini/System.scala" <<'EOF'
package submodulefixture

class System extends chipyard.LeanGemminiRocketConfig
EOF
run_packaged_tool "$workspace" gemmini-resolve resolve
run_packaged_tool "$workspace" gemmini-build compile gemmini
gemmini_checkout=$(generated_run gemmini-build)/chipyard
gemmini_commit=$(git -C "$gemmini_checkout/generators/gemmini" rev-parse --verify HEAD)
jq -e --arg commit "$gemmini_commit" '
    (.nodes[] | select(.id == "chipyard") | .source) as $platform |
    any($platform.checkout.pins[]; .path == "generators/gemmini" and .commit == $commit) and
    any($platform.submodules[]; .path == "generators/gemmini" and .checkout.commit == $commit)
' "$workspace/hardware.lock"
require_rtl_module "$gemmini_checkout/sims/verilator/generated-src" Gemmini
for path in gemmini-rocc-tests libgemmini onnxruntime-riscv; do
    require_submodule_stub "$gemmini_checkout/generators/gemmini/software/$path"
done

printf '%s\n' 'Restores the default lockfile with Gemmini still in the cache.'
mv -- "$workspace/default-build.sbt.saved" "$workspace/build.sbt"
run_packaged_tool "$workspace" restored-submodules-resolve resolve
cmp -- "$workspace/hardware.lock" "$ACCEPTANCE_ARTIFACTS/default-submodules.lock"
