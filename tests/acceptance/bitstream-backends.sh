#!/usr/bin/env bash
set -euo pipefail

repo=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
presolve=${1:-"$repo/cli/target/stage/presolve"}
presolve=$(realpath "$presolve")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
checkout="$work/chipyard"
manager="$checkout/sims/firesim"
source_manager="$work/manager"
workspace="$work/workspace"
export GIT_ALLOW_PROTOCOL=file
export XDG_DATA_HOME="$work/data" CHIPYARD_TOOLCHAIN_PREFIX=
export BITSTREAM_TEST_LOG="$work/build.log"

init_repo() {
    git init -q "$1"
    git -C "$1" config user.name 'Presolve Acceptance'
    git -C "$1" config user.email 'presolve@example.invalid'
}

init_repo "$source_manager"
mkdir "$source_manager/deploy"
cat > "$source_manager/sourceme-manager.sh" <<'EOF'
source ./env.sh
EOF
cat > "$source_manager/deploy/firesim" <<'EOF'
#!/bin/bash
set -eu
[[ $FIRESIM_ENV_SOURCED == 1 ]]
printf '%s\n' "$*" >> "$BITSTREAM_TEST_LOG"
if [[ $1 == infrasetup ]]; then
    [[ ${BITSTREAM_TEST_FAIL_INFRA:-} != 1 ]] || exit 19
elif [[ $1 == runworkload ]]; then
    python3 - "$2" "$3" <<'PY'
from pathlib import Path
import json
import os
import sys
import yaml

assert sys.argv[1] == "-c"
runtime = yaml.safe_load(Path(sys.argv[2]).read_text())
workload = runtime["workload"]
expected_hw_config = os.environ.get("BITSTREAM_TEST_HW_CONFIG")
if expected_hw_config:
    assert runtime["target_config"]["default_hw_config"] == expected_hw_config
descriptor = json.loads((Path("workloads") / workload["workload_name"]).read_text())
assert descriptor["common_simulation_outputs"] == ["memory_stats*.csv", "uartlog"]
result = Path("results-workload") / ("fixture-" + workload["suffix_tag"]) / "slot0"
result.mkdir(parents=True)
(result / "uartlog").write_text("WORKLOAD PASS\n")
PY
fi
EOF
chmod +x "$source_manager/deploy/firesim"
printf 'build: fixture\n' > "$source_manager/deploy/config_build.yaml"
printf 'recipes: fixture\n' > "$source_manager/deploy/config_build_recipes.yaml"
git -C "$source_manager" add .
git -C "$source_manager" commit -qm 'Pinned manager'
manager_revision=$(git -C "$source_manager" rev-parse HEAD)

init_repo "$checkout"
mkdir -p "$checkout/scripts" "$checkout/fpga"
touch "$checkout/build.sbt"
printf 'export CHIPYARD_ENV=loaded\n' > "$checkout/env.sh"
cat > "$checkout/scripts/firesim-setup.sh" <<'EOF'
set -eu
[[ $CHIPYARD_ENV == loaded ]]
printf 'setup\n' >> "$BITSTREAM_TEST_LOG"
printf 'echo "Incomplete setup"\n' > sims/firesim/env.sh
if [[ ${BITSTREAM_TEST_FAIL_SETUP:-} == 1 ]]; then exit 17; fi
sleep 1
printf 'export FIRESIM_ENV_SOURCED=1\n' > sims/firesim/env.sh
EOF
cat > "$checkout/fpga/Makefile" <<'EOF'
.PHONY: bitstream
bitstream:
	@printf '%s\n' 'board=$(SUB_PROJECT) config=$(CONFIG) package=$(CONFIG_PACKAGE)'
EOF
git -C "$checkout" submodule add -q "$source_manager" sims/firesim
git -C "$checkout" add .
git -C "$checkout" commit -qm 'Pin FireSim'
git -C "$checkout" submodule deinit -q -- sims/firesim
git -C "$checkout" config submodule.sims/firesim.update none
git -C "$source_manager" commit --allow-empty -qm 'Newer manager'

"$presolve" create-project "$workspace"
[[ ! -e $workspace/.presolve/local/fpga.properties && ! -e $workspace/.presolve/local/firesim.properties ]]
printf 'firesim.manager=%s\nbuild.env.BITSTREAM_TEST_FAIL_SETUP=1\n' "$manager" > "$workspace/.presolve/local/firesim.properties"
git -C "$workspace" init -q
git -C "$workspace" check-ignore -q .presolve/local/firesim.properties
git -C "$workspace" check-ignore -q .presolve/local/fpga.properties

status=0
(cd "$workspace" && "$presolve" --profile firesim build-firesim) || status=$?
[[ $status == 17 && $(cat "$BITSTREAM_TEST_LOG") == setup ]]
[[ $(git -C "$manager" rev-parse HEAD) == "$manager_revision" ]]
printf 'firesim.checkout=%s\n' "$checkout" > "$workspace/.presolve/local/firesim.properties"

(cd "$workspace" && "$presolve" --profile firesim build-firesim) &
first=$!
(cd "$checkout/scripts" && "$presolve" --profile firesim build-firesim) &
second=$!
wait "$first"
wait "$second"
[[ $(grep -c '^setup$' "$BITSTREAM_TEST_LOG") == 2 ]]
[[ $(grep -c '^buildbitstream ' "$BITSTREAM_TEST_LOG") == 2 ]]

rm "$manager/deploy/config_build.yaml"
if (cd "$workspace" && "$presolve" --profile firesim build-firesim) > "$work/missing.log" 2>&1; then exit 1; fi
grep -F "Missing or unreadable file: $manager/deploy/config_build.yaml" "$work/missing.log"
cp "$source_manager/deploy/config_build.yaml" "$workspace/build.yaml"
cp "$source_manager/deploy/config_build_recipes.yaml" "$workspace/recipes.yaml"
printf 'firesim.manager=%s\nfiresim.buildConfig=build.yaml\nfiresim.buildRecipes=recipes.yaml\n' "$manager" >> "$workspace/.presolve/local/firesim.properties"
(cd "$workspace" && "$presolve" --profile firesim build-firesim)
grep -Fx "buildbitstream -b $workspace/build.yaml -r $workspace/recipes.yaml" "$BITSTREAM_TEST_LOG"
cmp "$source_manager/deploy/config_build.yaml" "$workspace/build.yaml"
cmp "$source_manager/deploy/config_build_recipes.yaml" "$workspace/recipes.yaml"
printf 'export FIRESIM_ENV_SOURCED=1\n' > "$source_manager/env.sh"
printf 'firesim.manager=%s\nfiresim.checkout=/missing\n' "$source_manager" > "$workspace/.presolve/local/firesim.properties"
(cd "$workspace" && "$presolve" --profile firesim build)
grep -Fx "buildbitstream -b $source_manager/deploy/config_build.yaml -r $source_manager/deploy/config_build_recipes.yaml" "$BITSTREAM_TEST_LOG"
(cd "$checkout" && "$presolve" setup firesim)
[[ $(grep -c '^setup$' "$BITSTREAM_TEST_LOG") == 2 ]]

mkdir "$source_manager/deploy/workloads" "$workspace/workload files"
printf 'run_farm_type: ExternallyProvisioned\n' > "$source_manager/deploy/farm.yaml"
cat > "$workspace/runtime.yaml" <<'EOF'
run_farm:
    base_recipe: farm.yaml
metasimulation:
    metasimulation_enabled: false
workload:
    workload_name: existing.json
    suffix_tag: existing
EOF
cp "$workspace/runtime.yaml" "$work/original-runtime.yaml"
printf '{}\n' > "$workspace/hwdb.yaml"
printf '{"benchmark_name":"fixture","common_simulation_outputs":["memory_stats*.csv"]}\n' > "$workspace/workload files/test.json"
cp "$workspace/workload files/test.json" "$work/original-workload.json"
profile="$workspace/.presolve/local/firesim.properties"
printf 'firesim.runtimeConfig=runtime.yaml\nfiresim.hwdb=hwdb.yaml\nfiresim.passMarker=WORKLOAD PASS\n' >> "$profile"
(cd "$workspace/workload files" && "$presolve" --profile firesim run test.json) | tee "$work/run.log"
grep -F 'FireSim UART log:' "$work/run.log"
tail -n 2 "$BITSTREAM_TEST_LOG" | sed -E 's/ .*//' | diff -u <(printf 'infrasetup\nrunworkload\n') -
cmp "$workspace/runtime.yaml" "$work/original-runtime.yaml"
cmp "$workspace/workload files/test.json" "$work/original-workload.json"
[[ -z $(ls -A "$source_manager/deploy/workloads") ]]

status=0
(cd "$workspace" && BITSTREAM_TEST_FAIL_INFRA=1 "$presolve" --profile firesim run 'workload files/test.json') || status=$?
[[ $status == 19 && $(grep -c '^runworkload ' "$BITSTREAM_TEST_LOG") == 1 ]]
printf 'firesim.passMarker=WRONG MARKER\n' >> "$profile"
if (cd "$workspace" && "$presolve" --profile firesim run 'workload files/test.json') > "$work/marker.log" 2>&1; then exit 1; fi
grep -F 'Expected workload pass marker' "$work/marker.log"

for board in u250 v80; do
    profile="firesim-$board"
    profile_config="$workspace/.presolve/local/$profile.properties"
    board_manager="$work/manager-$board"
    board_config="$workspace/config/firesim/$board"
    mkdir -p "$board_manager/deploy/workloads" "$board_config"
    cp "$source_manager/sourceme-manager.sh" "$source_manager/env.sh" "$board_manager/"
    cp "$source_manager/deploy/firesim" "$source_manager/deploy/farm.yaml" "$board_manager/deploy/"
    printf 'firesim.manager=%s\nfiresim.passMarker=WORKLOAD PASS\n' "$board_manager" > "$profile_config"

    if (cd "$workspace" && "$presolve" --profile "$profile" run 'workload files/test.json') > "$work/$profile-missing.log" 2>&1; then
        exit 1
    fi
    grep -F "Missing or unreadable file: $board_config/config_runtime.yaml" "$work/$profile-missing.log"

    case "$board" in
        u250) hw_config=alveo_u250_firesim_rocket_singlecore_no_nic ;;
        v80) hw_config=xilinx_alveo_v80_firesim_rocket_singlecore_no_nic ;;
    esac
    cp "$workspace/runtime.yaml" "$board_config/config_runtime.yaml"
    printf '\ntarget_config:\n    default_hw_config: %s\n' "$hw_config" >> "$board_config/config_runtime.yaml"
    cp "$workspace/build.yaml" "$board_config/config_build.yaml"
    cp "$workspace/recipes.yaml" "$board_config/config_build_recipes.yaml"
    cp "$workspace/hwdb.yaml" "$board_config/config_hwdb.yaml"
    (cd "$workspace" && "$presolve" --profile "$profile" build)
    grep -Fx "buildbitstream -b $board_config/config_build.yaml -r $board_config/config_build_recipes.yaml" "$BITSTREAM_TEST_LOG"
    (cd "$workspace" && BITSTREAM_TEST_HW_CONFIG="$hw_config" "$presolve" --profile "$profile" run 'workload files/test.json') > "$work/$profile.log"
    grep -F "FireSim UART log: $board_manager/deploy/results-workload/" "$work/$profile.log"
    [[ $(tail -n 2 "$BITSTREAM_TEST_LOG" | grep -Fc -- "-a $board_config/config_hwdb.yaml -r $board_config/config_build_recipes.yaml") == 2 ]]
done

mkdir "$work/bin"
ln -s "$(command -v make)" "$work/bin/make"
ln -s "$(type -P printf)" "$work/bin/printf"
printf 'fpga.checkout=%s\nbuild.env.PATH=%s\n' "$checkout" "$work/bin" > "$workspace/.presolve/local/fpga.properties"
if (cd "$workspace" && "$presolve" --profile fpga build-fpga) > "$work/vivado.log" 2>&1; then exit 1; fi
grep -F 'Vivado is missing' "$work/vivado.log"
ln -s /bin/true "$work/bin/vivado"
(cd "$workspace" && "$presolve" --profile fpga build-fpga) | grep -Fx 'board=vcu118 config= package='
printf 'fpga.board=datastorm\nfpga.config=CustomConfig\nfpga.configPackage=custom.fpga\n' >> "$workspace/.presolve/local/fpga.properties"
if (cd "$workspace" && "$presolve" --profile fpga build-fpga) > "$work/quartus.log" 2>&1; then exit 1; fi
grep -F 'Quartus is missing' "$work/quartus.log"
ln -s /bin/true "$work/bin/quartus_sh"
(cd "$workspace" && "$presolve" --profile fpga build-fpga) | grep -Fx 'board=datastorm config=CustomConfig package=custom.fpga'
