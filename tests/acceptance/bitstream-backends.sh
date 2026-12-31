#!/usr/bin/env bash
set -euo pipefail

repo=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
truss=${1:-"$repo/cli/target/stage/truss"}
truss=$(realpath "$truss")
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
    git -C "$1" config user.name 'Truss Acceptance'
    git -C "$1" config user.email 'truss@example.invalid'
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

"$truss" create-workshop "$workspace"
[[ ! -e $workspace/.truss/local/fpga.properties && ! -e $workspace/.truss/local/firesim.properties ]]
printf 'firesim.manager=%s\nbuild.env.BITSTREAM_TEST_FAIL_SETUP=1\n' "$manager" > "$workspace/.truss/local/firesim.properties"
git -C "$workspace" init -q
git -C "$workspace" check-ignore -q .truss/local/firesim.properties
git -C "$workspace" check-ignore -q .truss/local/fpga.properties

status=0
(cd "$workspace" && "$truss" --profile firesim build-firesim) || status=$?
[[ $status == 17 && $(cat "$BITSTREAM_TEST_LOG") == setup ]]
[[ $(git -C "$manager" rev-parse HEAD) == "$manager_revision" ]]
printf 'firesim.checkout=%s\n' "$checkout" > "$workspace/.truss/local/firesim.properties"

(cd "$workspace" && "$truss" --profile firesim build-firesim) &
first=$!
(cd "$checkout/scripts" && "$truss" --profile firesim build-firesim) &
second=$!
wait "$first"
wait "$second"
[[ $(grep -c '^setup$' "$BITSTREAM_TEST_LOG") == 2 ]]
[[ $(grep -c '^buildbitstream ' "$BITSTREAM_TEST_LOG") == 2 ]]

rm "$manager/deploy/config_build.yaml"
if (cd "$workspace" && "$truss" --profile firesim build-firesim) > "$work/missing.log" 2>&1; then exit 1; fi
grep -F "Missing or unreadable file: $manager/deploy/config_build.yaml" "$work/missing.log"
cp "$source_manager/deploy/config_build.yaml" "$workspace/build.yaml"
cp "$source_manager/deploy/config_build_recipes.yaml" "$workspace/recipes.yaml"
printf 'firesim.manager=%s\nfiresim.buildConfig=build.yaml\nfiresim.buildRecipes=recipes.yaml\n' "$manager" >> "$workspace/.truss/local/firesim.properties"
(cd "$workspace" && "$truss" --profile firesim build-firesim)
grep -Fx "buildbitstream -b $workspace/build.yaml -r $workspace/recipes.yaml" "$BITSTREAM_TEST_LOG"
cmp "$source_manager/deploy/config_build.yaml" "$workspace/build.yaml"
cmp "$source_manager/deploy/config_build_recipes.yaml" "$workspace/recipes.yaml"
printf 'export FIRESIM_ENV_SOURCED=1\n' > "$source_manager/env.sh"
printf 'firesim.manager=%s\nfiresim.checkout=/missing\n' "$source_manager" > "$workspace/.truss/local/firesim.properties"
(cd "$workspace" && "$truss" --profile firesim build)
grep -Fx "buildbitstream -b $source_manager/deploy/config_build.yaml -r $source_manager/deploy/config_build_recipes.yaml" "$BITSTREAM_TEST_LOG"
(cd "$checkout" && "$truss" setup firesim)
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
profile="$workspace/.truss/local/firesim.properties"
printf 'firesim.runtimeConfig=runtime.yaml\nfiresim.hwdb=hwdb.yaml\nfiresim.passMarker=WORKLOAD PASS\n' >> "$profile"
(cd "$workspace/workload files" && "$truss" --profile firesim run test.json) | tee "$work/run.log"
grep -F 'FireSim UART log:' "$work/run.log"
tail -n 2 "$BITSTREAM_TEST_LOG" | sed -E 's/ .*//' | diff -u <(printf 'infrasetup\nrunworkload\n') -
cmp "$workspace/runtime.yaml" "$work/original-runtime.yaml"
cmp "$workspace/workload files/test.json" "$work/original-workload.json"
[[ -z $(ls -A "$source_manager/deploy/workloads") ]]

status=0
(cd "$workspace" && BITSTREAM_TEST_FAIL_INFRA=1 "$truss" --profile firesim run 'workload files/test.json') || status=$?
[[ $status == 19 && $(grep -c '^runworkload ' "$BITSTREAM_TEST_LOG") == 1 ]]
printf 'firesim.passMarker=WRONG MARKER\n' >> "$profile"
if (cd "$workspace" && "$truss" --profile firesim run 'workload files/test.json') > "$work/marker.log" 2>&1; then exit 1; fi
grep -F 'Expected workload pass marker' "$work/marker.log"

for board in u250 v80; do
    profile="firesim-$board"
    profile_config="$workspace/.truss/local/$profile.properties"
    board_manager="$work/manager-$board"
    board_config="$workspace/config/firesim/$board"
    mkdir -p "$board_manager/deploy/workloads" "$board_config"
    cp "$source_manager/sourceme-manager.sh" "$source_manager/env.sh" "$board_manager/"
    cp "$source_manager/deploy/firesim" "$source_manager/deploy/farm.yaml" "$board_manager/deploy/"
    printf 'firesim.manager=%s\nfiresim.passMarker=WORKLOAD PASS\n' "$board_manager" > "$profile_config"

    if (cd "$workspace" && "$truss" --profile "$profile" run 'workload files/test.json') > "$work/$profile-missing.log" 2>&1; then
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
    (cd "$workspace" && "$truss" --profile "$profile" build)
    grep -Fx "buildbitstream -b $board_config/config_build.yaml -r $board_config/config_build_recipes.yaml" "$BITSTREAM_TEST_LOG"
    (cd "$workspace" && BITSTREAM_TEST_HW_CONFIG="$hw_config" "$truss" --profile "$profile" run 'workload files/test.json') > "$work/$profile.log"
    grep -F "FireSim UART log: $board_manager/deploy/results-workload/" "$work/$profile.log"
    [[ $(tail -n 2 "$BITSTREAM_TEST_LOG" | grep -Fc -- "-a $board_config/config_hwdb.yaml -r $board_config/config_build_recipes.yaml") == 2 ]]
done

# Host checks run over SSH. This stand-in runs the probe locally with simulated host tools.
host="$work/host"
mkdir -p "$work/ssh-bin" "$host/bin" "$host/home" "$host/scripts"
printf 'export PATH="%s/bin:$PATH"\n' "$host" > "$host/home/.bash_profile"
cat > "$work/ssh-bin/ssh" <<'EOF'
#!/bin/bash
[[ ! -e $BITSTREAM_TEST_HOST/unreachable ]] || exit 255
HOME=$BITSTREAM_TEST_HOST/home exec bash -c "${!#}"
EOF
printf '#!/bin/bash\ncat "$BITSTREAM_TEST_HOST/lspci"\n' > "$host/bin/lspci"
printf '#!/bin/bash\ncat "$BITSTREAM_TEST_HOST/lsmod"\n' > "$host/bin/lsmod"
printf '#!/bin/bash\n[[ -e $BITSTREAM_TEST_HOST/xdma ]] || exit 1\nif [[ $1 == -p ]]; then echo "poll_mode:Set 1"; else echo /lib/modules/test/xdma.ko; fi\n' > "$host/bin/modinfo"
printf '#!/bin/bash\n[[ $1 != /lib/modules/* ]]\n' > "$host/bin/find"
printf '#!/bin/bash\necho "vivado v$(cat "$BITSTREAM_TEST_HOST/vivado") (64-bit)"\n' > "$host/bin/vivado"
printf '#!/bin/bash\n' > "$host/bin/hw_server"
cat > "$host/bin/sha256sum" <<'EOF'
#!/bin/bash
for path; do
    installed="$BITSTREAM_TEST_HOST/scripts/${path##*/}"
    [[ ! -f $installed ]] || printf '%s  %s\n' "$(/usr/bin/env -i /usr/bin/sha256sum < "$installed" | cut -d' ' -f1)" "$path"
done
EOF
chmod +x "$work/ssh-bin/ssh" "$host/bin/"*
export BITSTREAM_TEST_HOST="$host"

reset_host() {
    local board=$1 manager="$work/manager-$1"
    rm -f "$host/scripts/"* "$host/unreachable"
    cp "$manager/platforms/xilinx_alveo_$board/scripts/"* "$manager/deploy/sudo-scripts/"* "$host/scripts/"
    printf '05:00.0 0700: 10ee:903f\n0000:41:00.0 0580: 10ee:903f\n' > "$host/lspci"
    printf 'Module Size Used by\n' > "$host/lsmod"
    touch "$host/xdma"
    if [[ $board == v80 ]]; then
        printf '2025.1' > "$host/vivado"
        printf '[{"uid":"a","device":"xcv80_1","bdf":"41:00.0"}]\n' > "$host/fpga-db.json"
    else
        printf '2021.1' > "$host/vivado"
        printf '[{"uid":"b","device":"xcu250_0","bdf":"05:00.0"}]\n' > "$host/fpga-db.json"
    fi
}

check_fpga() { (cd "$workspace" && PATH="$work/ssh-bin:$PATH" "$truss" --profile "firesim-$1" check-fpga) > "$work/check.log" 2>&1; }

# Expects the check to fail with a message, and run or build to stop before starting FireSim.
expect_blocked() {
    local board=$1 message=$2 before after
    shift 2
    if check_fpga "$board"; then cat "$work/check.log"; exit 1; fi
    grep -F "$message" "$work/check.log"
    before=$(wc -l < "$BITSTREAM_TEST_LOG")
    if (cd "$workspace" && PATH="$work/ssh-bin:$PATH" "$truss" --profile "firesim-$board" "$@") > "$work/blocked.log" 2>&1; then exit 1; fi
    grep -F "$message" "$work/blocked.log"
    after=$(wc -l < "$BITSTREAM_TEST_LOG")
    [[ $before == "$after" ]]
}

for board in u250 v80; do
    board_manager="$work/manager-$board"
    board_config="$workspace/config/firesim/$board"
    platform_dir="$board_manager/platforms/xilinx_alveo_$board"
    mkdir -p "$platform_dir/scripts" "$platform_dir/cl_firesim/scripts/implementation_idr_ml" "$board_manager/deploy/sudo-scripts"
    printf 'program %s\n' "$board" > "$platform_dir/scripts/firesim-fpga-util.py"
    for name in change-pcie-perms chmod-xdma-perm load-xdma-module remove-xdma-module; do
        printf '%s\n' "$name" > "$board_manager/deploy/sudo-scripts/firesim-$name"
    done
    if [[ $board == v80 ]]; then
        printf 'permissions\n' > "$platform_dir/scripts/firesim-v80-change-pcie-perms"
        touch "$platform_dir/cl_firesim/scripts/implementation_idr_ml/2025.1.tcl"
    else
        touch "$platform_dir/cl_firesim/scripts/implementation_idr_ml/"{2021.1,2023.1}.tcl
    fi
    cat > "$board_manager/deploy/farm.yaml" <<EOF
run_farm_type: ExternallyProvisioned
args:
    default_platform: XilinxAlveo${board^^}InstanceDeployManager
    default_fpga_db: /missing.json
    run_farm_hosts_to_use:
        - localhost: one_fpga
    run_farm_host_specs:
        - one_fpga: {num_fpgas: 1, num_metasims: 0, override_fpga_db: $host/fpga-db.json}
EOF
    printf 'build_farm_type: ExternallyProvisioned\nargs:\n    build_farm_hosts: [localhost]\n' > "$board_manager/deploy/build-farm.yaml"
    printf 'build_farm:\n    base_recipe: build-farm.yaml\nbuilds_to_run: [rocket]\n' > "$board_config/config_build.yaml"
    printf 'rocket:\n    PLATFORM: xilinx_alveo_%s\n' "$board" > "$board_config/config_build_recipes.yaml"

    # Healthy hosts pass, and Truss issues the same FireSim commands as with the checks off.
    reset_host "$board"
    before=$(wc -l < "$BITSTREAM_TEST_LOG")
    check_fpga "$board" || { cat "$work/check.log"; exit 1; }
    if grep -E 'warning|FAILED' "$work/check.log"; then exit 1; fi
    [[ $(wc -l < "$BITSTREAM_TEST_LOG") == "$before" ]]
    for setting in on off; do
        cp "$workspace/.truss/local/firesim-$board.properties" "$work/profile.backup"
        printf 'firesim.hostCheck=%s\n' "$setting" >> "$workspace/.truss/local/firesim-$board.properties"
        for arguments in 'build' 'run workload files/test.json'; do
            read -r command workload <<< "$arguments"
            (cd "$workspace" && PATH="$work/ssh-bin:$PATH" "$truss" --profile "firesim-$board" "$command" ${workload:+"$workload"}) > "$work/$setting.log" 2>&1
        done
        tail -n 3 "$BITSTREAM_TEST_LOG" | sed -E 's/truss-[^ ]*/RUN/g' > "$work/$setting.commands"
        cp "$work/profile.backup" "$workspace/.truss/local/firesim-$board.properties"
    done
    grep -Fx "buildbitstream -b $board_config/config_build.yaml -r $board_config/config_build_recipes.yaml" "$work/on.commands"
    cmp "$work/on.commands" "$work/off.commands"
    if grep -F 'run host' "$work/off.log"; then exit 1; fi

    printf 'changed\n' >> "$host/scripts/firesim-fpga-util.py"
    expect_blocked "$board" "firesim-fpga-util.py differs from this manager's copy" run 'workload files/test.json'
    reset_host "$board"
    printf 'not json' > "$host/fpga-db.json"
    expect_blocked "$board" 'is missing or invalid' run 'workload files/test.json'
    reset_host "$board"
    printf '[{"bdf":"05:00.0"},{"bdf":"41:00.0"}]' > "$host/fpga-db.json"
    expect_blocked "$board" 'lists another board type' run 'workload files/test.json'

    # An unreachable host fails the explicit check but does not block FireSim's own connection.
    reset_host "$board"
    touch "$host/unreachable"
    if check_fpga "$board"; then exit 1; fi
    grep -F 'Could not inspect this host over SSH' "$work/check.log"
    (cd "$workspace" && PATH="$work/ssh-bin:$PATH" "$truss" --profile "firesim-$board" run 'workload files/test.json') > /dev/null 2>&1
done

reset_host u250
rm "$host/xdma"
expect_blocked u250 'No XDMA module is installed for the running kernel' run 'workload files/test.json'
reset_host u250
printf '2025.1' > "$host/vivado"
check_fpga u250
grep -F 'warning  Vivado 2025.1 is on PATH' "$work/check.log"

reset_host v80
rm "$host/xdma"
check_fpga v80
printf 'ami 1 0\n' >> "$host/lsmod"
check_fpga v80
grep -F "AMD's ami driver is loaded" "$work/check.log"
printf '41:00.0 1200: 10ee:50b4\n' > "$host/lspci"
expect_blocked v80 'No V80 is running a FireSim image' run 'workload files/test.json'
reset_host v80
printf '2021.1' > "$host/vivado"
expect_blocked v80 'FireSim supports timing recovery for this board with 2025.1' build

mkdir "$work/bin"
ln -s "$(command -v make)" "$work/bin/make"
ln -s "$(type -P printf)" "$work/bin/printf"
printf 'fpga.checkout=%s\nbuild.env.PATH=%s\n' "$checkout" "$work/bin" > "$workspace/.truss/local/fpga.properties"
if (cd "$workspace" && "$truss" --profile fpga build-fpga) > "$work/vivado.log" 2>&1; then exit 1; fi
grep -F 'Vivado is missing' "$work/vivado.log"
ln -s /bin/true "$work/bin/vivado"
(cd "$workspace" && "$truss" --profile fpga build-fpga) | grep -Fx 'board=vcu118 config= package='
printf 'fpga.board=datastorm\nfpga.config=CustomConfig\nfpga.configPackage=custom.fpga\n' >> "$workspace/.truss/local/fpga.properties"
if (cd "$workspace" && "$truss" --profile fpga build-fpga) > "$work/quartus.log" 2>&1; then exit 1; fi
grep -F 'Quartus is missing' "$work/quartus.log"
ln -s /bin/true "$work/bin/quartus_sh"
(cd "$workspace" && "$truss" --profile fpga build-fpga) | grep -Fx 'board=datastorm config=CustomConfig package=custom.fpga'
