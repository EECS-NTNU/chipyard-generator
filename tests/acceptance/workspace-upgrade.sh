#!/usr/bin/env bash
set -euo pipefail

templates=${1:?Pass the workspace template resource directory}
presolve=${PRESOLVE:-presolve}
work=$(mktemp -d)

legacy="$work/legacy"
mkdir -p "$legacy/.presolve/profiles" "$legacy/.vscode"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$legacy/build.sbt"
printf '%s\n' '0.1.1' > "$legacy/.presolve/tool-version"
printf '%s' '/target/' > "$legacy/.gitignore"
printf '%s\n' 'build.jobs=3' > "$legacy/.presolve/profiles/default.properties"
cp "$templates/migrations/0.1.1/tasks.json" "$legacy/.vscode/tasks.json"

(cd "$legacy" && "$presolve" upgrade-project 0.1.2)
grep -Fxq 'build.jobs=3' "$legacy/.presolve/profiles/default.properties"
for name in verilator-debug fpga firesim; do
  cmp "$templates/$name.properties" "$legacy/.presolve/profiles/$name.properties"
done
cmp "$templates/tasks.json" "$legacy/.vscode/tasks.json"
[[ $(grep -Fxc '/.presolve/local/' "$legacy/.gitignore") == 1 ]]
grep -Fxq '0.1.2' "$legacy/.presolve/tool-version"
[[ -f $legacy/.presolve/migrations/0.1.2/state.properties ]]

(cd "$legacy" && "$presolve" upgrade-project 0.1.2) > "$work/repeat.log"
grep -Fq 'Workspace is up to date:' "$work/repeat.log"
(cd "$legacy" && "$presolve" downgrade-project 0.1.2) > "$work/unchanged.log"
grep -Fq 'Workspace is already at the requested layout:' "$work/unchanged.log"
(cd "$legacy" && "$presolve" downgrade-project 0.1.1)
grep -Fxq '0.1.1' "$legacy/.presolve/tool-version"
grep -Fxq 'build.jobs=3' "$legacy/.presolve/profiles/default.properties"
cmp "$templates/migrations/0.1.1/tasks.json" "$legacy/.vscode/tasks.json"
printf '%s' '/target/' > "$work/old-gitignore"
cmp "$work/old-gitignore" "$legacy/.gitignore"
for name in verilator-debug fpga firesim; do
  [[ ! -e $legacy/.presolve/profiles/$name.properties ]]
done
[[ ! -e $legacy/.presolve/migrations/0.1.2 ]]
if (cd "$legacy" && "$presolve" upgrade-project 9.9.0) > "$work/unknown-target.log" 2>&1; then
  printf '%s\n' 'Unexpectedly accepted an unknown upgrade target.' >&2
  exit 1
fi
grep -Fq "Unknown upgrade target '9.9.0'" "$work/unknown-target.log"
grep -Fxq '0.1.1' "$legacy/.presolve/tool-version"

custom="$work/custom"
mkdir -p "$custom/.presolve/profiles" "$custom/.vscode"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$custom/build.sbt"
printf '%s\n' 'custom tasks' > "$custom/.vscode/tasks.json"
printf '%s\n' 'backend=firesim' > "$custom/.presolve/profiles/firesim.properties"
(cd "$custom" && "$presolve" upgrade-project) > "$work/custom.log"
grep -Fq 'Kept customized .vscode/tasks.json' "$work/custom.log"
grep -Fxq 'custom tasks' "$custom/.vscode/tasks.json"
grep -Fxq 'backend=firesim' "$custom/.presolve/profiles/firesim.properties"
grep -Fxq '0.1.2' "$custom/.presolve/tool-version"
if (cd "$custom" && "$presolve" downgrade-project 0.1.1) > "$work/custom-target.log" 2>&1; then
  printf '%s\n' 'Unexpectedly restored a version that this workspace never had.' >&2
  exit 1
fi
grep -Fq "cannot restore workspace layout '0.1.1'" "$work/custom-target.log"
grep -Fxq '0.1.2' "$custom/.presolve/tool-version"
(cd "$custom" && "$presolve" downgrade-project unversioned)
[[ ! -e $custom/.presolve/tool-version && ! -e $custom/.gitignore ]]
grep -Fxq 'custom tasks' "$custom/.vscode/tasks.json"
grep -Fxq 'backend=firesim' "$custom/.presolve/profiles/firesim.properties"

conflict="$work/conflict"
mkdir -p "$conflict"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$conflict/build.sbt"
(cd "$conflict" && "$presolve" upgrade-project) > "$work/conflict-upgrade.log"
printf '%s\n' 'build.jobs=7' > "$conflict/.presolve/profiles/default.properties"
if (cd "$conflict" && "$presolve" downgrade-project) > "$work/conflict.log" 2>&1; then
  printf '%s\n' 'Unexpectedly downgraded an edited profile.' >&2
  exit 1
fi
grep -Fq 'changed after the upgrade: .presolve/profiles/default.properties' "$work/conflict.log"
grep -Fq 'Current:' "$work/conflict.log"
grep -Fq 'Target:' "$work/conflict.log"
grep -Fq 'Upgraded:' "$work/conflict.log"
grep -Fxq '0.1.2' "$conflict/.presolve/tool-version"
[[ -f $conflict/.presolve/migrations/0.1.2/state.properties ]]
printf 'k\n' | (cd "$conflict" && "$presolve" downgrade-project) > "$work/conflict-downgrade.log"
grep -Fxq 'build.jobs=7' "$conflict/.presolve/profiles/default.properties"
[[ ! -e $conflict/.presolve/tool-version && ! -e $conflict/.presolve/migrations/0.1.2 ]]

target_choice="$work/target-choice"
mkdir -p "$target_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$target_choice/build.sbt"
(cd "$target_choice" && "$presolve" upgrade-project) > "$work/target-upgrade.log"
printf '%s\n' 'build.jobs=8' > "$target_choice/.presolve/profiles/default.properties"
printf 't\n' | (cd "$target_choice" && "$presolve" downgrade-project) > "$work/target-downgrade.log"
[[ ! -e $target_choice/.presolve ]]

existing_target="$work/existing-target"
mkdir -p "$existing_target/.presolve" "$existing_target/.vscode"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$existing_target/build.sbt"
printf '%s\n' '0.1.1' > "$existing_target/.presolve/tool-version"
cp "$templates/migrations/0.1.1/tasks.json" "$existing_target/.vscode/tasks.json"
(cd "$existing_target" && "$presolve" upgrade-project) > "$work/existing-target-upgrade.log"
printf '%s\n' 'custom tasks after upgrade' > "$existing_target/.vscode/tasks.json"
printf 't\n' | (cd "$existing_target" && "$presolve" downgrade-project) > "$work/existing-target-downgrade.log"
cmp "$templates/migrations/0.1.1/tasks.json" "$existing_target/.vscode/tasks.json"
grep -Fxq '0.1.1' "$existing_target/.presolve/tool-version"

marker_choice="$work/marker-choice"
mkdir -p "$marker_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$marker_choice/build.sbt"
(cd "$marker_choice" && "$presolve" upgrade-project) > "$work/marker-upgrade.log"
printf '%s\n' '9.9.0' > "$marker_choice/.presolve/tool-version"
printf 't\n' | (cd "$marker_choice" && "$presolve" downgrade-project) > "$work/marker-downgrade.log"
[[ ! -e $marker_choice/.presolve ]]

editor_choice="$work/editor-choice"
mkdir -p "$editor_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$editor_choice/build.sbt"
(cd "$editor_choice" && "$presolve" upgrade-project) > "$work/editor-upgrade.log"
printf '%s\n' 'build.jobs=9' > "$editor_choice/.presolve/profiles/default.properties"
cat > "$work/migration-editor.sh" <<'SH'
#!/bin/sh
printf '%s\n' 'build.jobs=9' 'run.timeoutCycles=42' > "$1"
SH
chmod +x "$work/migration-editor.sh"
printf 'e\n' | (cd "$editor_choice" && VISUAL= EDITOR="$work/migration-editor.sh" "$presolve" downgrade-project) > "$work/editor-downgrade.log"
grep -Fxq 'build.jobs=9' "$editor_choice/.presolve/profiles/default.properties"
grep -Fxq 'run.timeoutCycles=42' "$editor_choice/.presolve/profiles/default.properties"
[[ ! -e $editor_choice/.presolve/tool-version ]]

abort_choice="$work/abort-choice"
mkdir -p "$abort_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$abort_choice/build.sbt"
(cd "$abort_choice" && "$presolve" upgrade-project) > "$work/abort-upgrade.log"
printf '%s\n' 'build.jobs=10' > "$abort_choice/.presolve/profiles/default.properties"
printf '%s\n' '/modified/' >> "$abort_choice/.gitignore"
if printf 'k\na\n' | (cd "$abort_choice" && "$presolve" downgrade-project) > "$work/abort.log" 2>&1; then
  printf '%s\n' 'Unexpectedly downgraded after cancelling conflict resolution.' >&2
  exit 1
fi
grep -Fq 'resolution cancelled' "$work/abort.log"
grep -Fxq 'build.jobs=10' "$abort_choice/.presolve/profiles/default.properties"
grep -Fxq '0.1.2' "$abort_choice/.presolve/tool-version"
[[ -f $abort_choice/.presolve/migrations/0.1.2/state.properties ]]

local_settings="$work/local-settings"
mkdir -p "$local_settings"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$local_settings/build.sbt"
(cd "$local_settings" && "$presolve" upgrade-project) > "$work/local-upgrade.log"
printf '%s\n' 'fpga.checkout=/custom/chipyard' > "$local_settings/.presolve/local/fpga.properties"
if (cd "$local_settings" && "$presolve" downgrade-project) > "$work/local-downgrade.log" 2>&1; then
  printf '%s\n' 'Unexpectedly downgraded a workspace with new local settings.' >&2
  exit 1
fi
grep -Fq 'contains local settings' "$work/local-downgrade.log"
grep -Fxq '/.presolve/local/' "$local_settings/.gitignore"
mv "$local_settings/.presolve/local/fpga.properties" "$work/fpga.properties"
(cd "$local_settings" && "$presolve" downgrade-project) > "$work/local-downgrade-retry.log"
[[ ! -e $local_settings/.presolve ]]

future="$work/future"
mkdir -p "$future/.presolve"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$future/build.sbt"
printf '%s\n' '9.9.0' > "$future/.presolve/tool-version"
if (cd "$future" && "$presolve" upgrade-project) > "$work/future.log" 2>&1; then
  printf '%s\n' 'Unexpectedly upgraded a workspace from an unknown version.' >&2
  exit 1
fi
grep -Fq "unknown toolVersion '9.9.0'" "$work/future.log"
[[ ! -e $future/.presolve/profiles ]]

"$presolve" create-project "$work/fresh" > "$work/create.log"
grep -Fxq '0.1.2' "$work/fresh/.presolve/tool-version"
(cd "$work/fresh" && "$presolve" upgrade-project) > "$work/fresh.log"
grep -Fq 'Workspace is up to date:' "$work/fresh.log"
if (cd "$work/fresh" && "$presolve" downgrade-project) > "$work/fresh-downgrade.log" 2>&1; then
  printf '%s\n' 'Unexpectedly downgraded a newly created workspace.' >&2
  exit 1
fi
grep -Fq 'No recorded 0.1.2 upgrade' "$work/fresh-downgrade.log"
