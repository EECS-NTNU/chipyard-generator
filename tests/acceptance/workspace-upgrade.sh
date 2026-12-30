#!/usr/bin/env bash
set -euo pipefail

templates=${1:?Pass the workspace template resource directory}
truss=${TRUSS:-truss}
work=$(mktemp -d)

legacy="$work/legacy"
mkdir -p "$legacy/.presolve/profiles" "$legacy/.vscode"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$legacy/build.sbt"
printf '%s\n' '0.1.1' > "$legacy/.presolve/tool-version"
printf '%s' '/target/' > "$legacy/.gitignore"
printf '%s\n' 'build.jobs=3' > "$legacy/.presolve/profiles/default.properties"
cp "$templates/migrations/0.1.1/tasks.json" "$legacy/.vscode/tasks.json"

(cd "$legacy" && "$truss" upgrade-workshop 0.1.2)
grep -Fxq 'build.jobs=3' "$legacy/.presolve/profiles/default.properties"
for name in verilator-debug fpga firesim; do
  cmp "$templates/migrations/0.1.2/$name.properties" "$legacy/.presolve/profiles/$name.properties"
done
cmp "$templates/migrations/0.1.2/tasks.json" "$legacy/.vscode/tasks.json"
[[ $(grep -Fxc '/.presolve/local/' "$legacy/.gitignore") == 1 ]]
grep -Fxq '0.1.2' "$legacy/.presolve/tool-version"
[[ -f $legacy/.presolve/migrations/0.1.2/state.properties ]]

(cd "$legacy" && "$truss" upgrade-workshop 0.1.2) > "$work/repeat.log"
grep -Fq 'Workshop is up to date:' "$work/repeat.log"
(cd "$legacy" && "$truss" downgrade-workshop 0.1.2) > "$work/unchanged.log"
grep -Fq 'Workshop is already at the requested layout:' "$work/unchanged.log"
(cd "$legacy" && "$truss" downgrade-workshop 0.1.1)
grep -Fxq '0.1.1' "$legacy/.presolve/tool-version"
grep -Fxq 'build.jobs=3' "$legacy/.presolve/profiles/default.properties"
cmp "$templates/migrations/0.1.1/tasks.json" "$legacy/.vscode/tasks.json"
printf '%s' '/target/' > "$work/old-gitignore"
cmp "$work/old-gitignore" "$legacy/.gitignore"
for name in verilator-debug fpga firesim; do
  [[ ! -e $legacy/.presolve/profiles/$name.properties ]]
done
[[ ! -e $legacy/.presolve/migrations/0.1.2 ]]
if (cd "$legacy" && "$truss" upgrade-workshop 9.9.0) > "$work/unknown-target.log" 2>&1; then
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
(cd "$custom" && "$truss" upgrade-workshop 0.1.2) > "$work/custom.log"
grep -Fq 'Kept customized .vscode/tasks.json' "$work/custom.log"
grep -Fxq 'custom tasks' "$custom/.vscode/tasks.json"
grep -Fxq 'backend=firesim' "$custom/.presolve/profiles/firesim.properties"
grep -Fxq '0.1.2' "$custom/.presolve/tool-version"
if (cd "$custom" && "$truss" downgrade-workshop 0.1.1) > "$work/custom-target.log" 2>&1; then
  printf '%s\n' 'Unexpectedly restored a version that this workspace never had.' >&2
  exit 1
fi
grep -Fq "cannot restore workspace layout '0.1.1'" "$work/custom-target.log"
grep -Fxq '0.1.2' "$custom/.presolve/tool-version"
(cd "$custom" && "$truss" downgrade-workshop unversioned)
[[ ! -e $custom/.presolve/tool-version && ! -e $custom/.gitignore ]]
grep -Fxq 'custom tasks' "$custom/.vscode/tasks.json"
grep -Fxq 'backend=firesim' "$custom/.presolve/profiles/firesim.properties"

conflict="$work/conflict"
mkdir -p "$conflict"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$conflict/build.sbt"
(cd "$conflict" && "$truss" upgrade-workshop 0.1.2) > "$work/conflict-upgrade.log"
printf '%s\n' 'build.jobs=7' > "$conflict/.presolve/profiles/default.properties"
if (cd "$conflict" && "$truss" downgrade-workshop) < /dev/null > "$work/conflict.log" 2>&1; then
  printf '%s\n' 'Unexpectedly downgraded an edited profile.' >&2
  exit 1
fi
grep -Fq 'changed after the upgrade: .presolve/profiles/default.properties' "$work/conflict.log"
grep -Fq 'Current:' "$work/conflict.log"
grep -Fq 'Target:' "$work/conflict.log"
grep -Fq 'Upgraded:' "$work/conflict.log"
grep -Fxq '0.1.2' "$conflict/.presolve/tool-version"
[[ -f $conflict/.presolve/migrations/0.1.2/state.properties ]]
printf 'k\n' | (cd "$conflict" && "$truss" downgrade-workshop) > "$work/conflict-downgrade.log"
grep -Fxq 'build.jobs=7' "$conflict/.presolve/profiles/default.properties"
[[ ! -e $conflict/.presolve/tool-version && ! -e $conflict/.presolve/migrations/0.1.2 ]]

target_choice="$work/target-choice"
mkdir -p "$target_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$target_choice/build.sbt"
(cd "$target_choice" && "$truss" upgrade-workshop 0.1.2) > "$work/target-upgrade.log"
printf '%s\n' 'build.jobs=8' > "$target_choice/.presolve/profiles/default.properties"
printf 't\n' | (cd "$target_choice" && "$truss" downgrade-workshop) > "$work/target-downgrade.log"
[[ ! -e $target_choice/.presolve ]]

existing_target="$work/existing-target"
mkdir -p "$existing_target/.presolve" "$existing_target/.vscode"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$existing_target/build.sbt"
printf '%s\n' '0.1.1' > "$existing_target/.presolve/tool-version"
cp "$templates/migrations/0.1.1/tasks.json" "$existing_target/.vscode/tasks.json"
(cd "$existing_target" && "$truss" upgrade-workshop 0.1.2) > "$work/existing-target-upgrade.log"
printf '%s\n' 'custom tasks after upgrade' > "$existing_target/.vscode/tasks.json"
printf 't\n' | (cd "$existing_target" && "$truss" downgrade-workshop) > "$work/existing-target-downgrade.log"
cmp "$templates/migrations/0.1.1/tasks.json" "$existing_target/.vscode/tasks.json"
grep -Fxq '0.1.1' "$existing_target/.presolve/tool-version"

marker_choice="$work/marker-choice"
mkdir -p "$marker_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$marker_choice/build.sbt"
(cd "$marker_choice" && "$truss" upgrade-workshop 0.1.2) > "$work/marker-upgrade.log"
printf '%s\n' '9.9.0' > "$marker_choice/.presolve/tool-version"
printf 't\n' | (cd "$marker_choice" && "$truss" downgrade-workshop) > "$work/marker-downgrade.log"
[[ ! -e $marker_choice/.presolve ]]

editor_choice="$work/editor-choice"
mkdir -p "$editor_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$editor_choice/build.sbt"
(cd "$editor_choice" && "$truss" upgrade-workshop 0.1.2) > "$work/editor-upgrade.log"
printf '%s\n' 'build.jobs=9' > "$editor_choice/.presolve/profiles/default.properties"
cat > "$work/migration-editor.sh" <<'SH'
#!/bin/sh
printf '%s\n' 'build.jobs=9' 'run.timeoutCycles=42' > "$1"
SH
chmod +x "$work/migration-editor.sh"
printf 'e\n' | (cd "$editor_choice" && VISUAL= EDITOR="$work/migration-editor.sh" "$truss" downgrade-workshop) > "$work/editor-downgrade.log"
grep -Fxq 'build.jobs=9' "$editor_choice/.presolve/profiles/default.properties"
grep -Fxq 'run.timeoutCycles=42' "$editor_choice/.presolve/profiles/default.properties"
[[ ! -e $editor_choice/.presolve/tool-version ]]

abort_choice="$work/abort-choice"
mkdir -p "$abort_choice"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$abort_choice/build.sbt"
(cd "$abort_choice" && "$truss" upgrade-workshop 0.1.2) > "$work/abort-upgrade.log"
printf '%s\n' 'build.jobs=10' > "$abort_choice/.presolve/profiles/default.properties"
printf '%s\n' '/modified/' >> "$abort_choice/.gitignore"
if printf 'k\na\n' | (cd "$abort_choice" && "$truss" downgrade-workshop) > "$work/abort.log" 2>&1; then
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
(cd "$local_settings" && "$truss" upgrade-workshop 0.1.2) > "$work/local-upgrade.log"
printf '%s\n' 'fpga.checkout=/custom/chipyard' > "$local_settings/.presolve/local/fpga.properties"
if (cd "$local_settings" && "$truss" downgrade-workshop) > "$work/local-downgrade.log" 2>&1; then
  printf '%s\n' 'Unexpectedly downgraded a workspace with new local settings.' >&2
  exit 1
fi
grep -Fq 'contains local settings' "$work/local-downgrade.log"
grep -Fxq '/.presolve/local/' "$local_settings/.gitignore"
mv "$local_settings/.presolve/local/fpga.properties" "$work/fpga.properties"
(cd "$local_settings" && "$truss" downgrade-workshop) > "$work/local-downgrade-retry.log"
[[ ! -e $local_settings/.presolve ]]

future="$work/future"
mkdir -p "$future/.presolve"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$future/build.sbt"
printf '%s\n' '9.9.0' > "$future/.presolve/tool-version"
if (cd "$future" && "$truss" upgrade-workshop 0.1.2) > "$work/future.log" 2>&1; then
  printf '%s\n' 'Unexpectedly upgraded a workspace from an unknown version.' >&2
  exit 1
fi
grep -Fq "unknown toolVersion '9.9.0'" "$work/future.log"
[[ ! -e $future/.presolve/profiles ]]

if "$truss" create-workshop "$work/missing/child" > "$work/missing-parent.log" 2>&1; then
  printf '%s\n' 'Unexpectedly created a workshop in a missing directory.' >&2
  exit 1
fi
grep -Fq "Parent directory does not exist: $work/missing" "$work/missing-parent.log"

"$truss" create-workshop "$work/fresh" > "$work/create.log"
grep -Fxq '0.1.3' "$work/fresh/.truss/tool-version"
(cd "$work/fresh" && "$truss" upgrade-workshop) > "$work/fresh.log"
grep -Fq 'Workshop is up to date:' "$work/fresh.log"
if (cd "$work/fresh" && "$truss" downgrade-workshop) > "$work/fresh-downgrade.log" 2>&1; then
  printf '%s\n' 'Unexpectedly downgraded a newly created workspace.' >&2
  exit 1
fi
grep -Fq 'No recorded 0.1.3 upgrade' "$work/fresh-downgrade.log"

renamed="$work/renamed"
mkdir -p "$renamed/.presolve" "$renamed/.vscode" "$renamed/.devcontainer" "$renamed/project"
cat > "$renamed/build.sbt" <<'SBT'
enablePlugins(ChipyardPlugin)
name := "Generator"
hardwareDependencies := Seq(Generator.local("Generator", file("generator")))
// Generator.git("unchanged", "example", "rev")
/* Generator.local("also unchanged", file("generator")) */
SBT
printf '%s\n' 'addSbtPlugin("org.eecs-ntnu" % "sbt-chipyard-generator" % "0.1.1")' > "$renamed/project/plugins.sbt"
printf '%s\n' '0.1.1' > "$renamed/.presolve/tool-version"
printf '%s\n' '/target/' > "$renamed/.gitignore"
cp "$templates/migrations/0.1.1/tasks.json" "$renamed/.vscode/tasks.json"
cp "$templates/migrations/0.1.2/launch.json" "$renamed/.vscode/launch.json"
sed 's/@PRESOLVE_DEV_IMAGE@/ghcr.io\/eecs-ntnu\/chipyard-generator\/presolve-dev:v0.1.1/' \
  "$templates/migrations/0.1.2/devcontainer.json" > "$renamed/.devcontainer/devcontainer.json"
cp "$renamed/build.sbt" "$work/original-build.sbt"
cp "$renamed/project/plugins.sbt" "$work/original-plugins.sbt"
cp "$renamed/.devcontainer/devcontainer.json" "$work/original-devcontainer.json"
(cd "$renamed" && "$truss" upgrade-workshop 0.1.2)
printf '%s\n' 'build.jobs=6' > "$renamed/.presolve/local/default.properties"
printf '%s\n' 'Custom file' > "$renamed/.presolve/notes"
(cd "$renamed" && "$truss" upgrade-workshop)
[[ ! -e $renamed/.presolve ]]
grep -Fxq '0.1.3' "$renamed/.truss/tool-version"
[[ -f $renamed/.truss/migrations/0.1.2/state.properties ]]
[[ -f $renamed/.truss/migrations/0.1.3/state.properties ]]
grep -Fxq 'Custom file' "$renamed/.truss/notes"
grep -Fxq 'build.jobs=6' "$renamed/.truss/local/default.properties"
grep -Fxq 'hardwareDependencies := Seq(Member.local("Generator", file("generator")))' "$renamed/build.sbt"
grep -Fxq 'name := "Generator"' "$renamed/build.sbt"
grep -Fxq '// Generator.git("unchanged", "example", "rev")' "$renamed/build.sbt"
grep -Fxq '/* Generator.local("also unchanged", file("generator")) */' "$renamed/build.sbt"
grep -Fxq "addSbtPlugin(\"org.eecs-ntnu\" % \"sbt-chipyard-generator\" % \"$("$truss" --version)\")" "$renamed/project/plugins.sbt"
grep -Fq '/truss-dev:v' "$renamed/.devcontainer/devcontainer.json"
grep -Fxq '/.truss/local/' "$renamed/.gitignore"
cmp "$templates/migrations/0.1.3/tasks.json" "$renamed/.vscode/tasks.json"
cmp "$templates/migrations/0.1.3/launch.json" "$renamed/.vscode/launch.json"
(cd "$renamed" && "$truss" upgrade-workshop) | grep -Fq 'Workshop is up to date:'

interrupted="$work/interrupted"
cp -R "$renamed" "$interrupted"
cp "$work/original-build.sbt" "$interrupted/build.sbt"
printf '%s\n' '0.1.2' > "$interrupted/.truss/tool-version"
(cd "$interrupted" && "$truss" upgrade-workshop) | grep -Fq 'Finished updating workshop layout to 0.1.3'
cmp "$renamed/build.sbt" "$interrupted/build.sbt"
grep -Fxq '0.1.3' "$interrupted/.truss/tool-version"
printf '%s\n' 'build.jobs=10' > "$renamed/.truss/local/default.properties"
(cd "$renamed" && "$truss" downgrade-workshop 0.1.2)
[[ ! -e $renamed/.truss ]]
grep -Fxq 'build.jobs=10' "$renamed/.presolve/local/default.properties"
[[ -f $renamed/.presolve/migrations/0.1.2/state.properties ]]
[[ ! -e $renamed/.presolve/migrations/0.1.3 ]]
cmp "$work/original-build.sbt" "$renamed/build.sbt"
cmp "$work/original-plugins.sbt" "$renamed/project/plugins.sbt"
cmp "$work/original-devcontainer.json" "$renamed/.devcontainer/devcontainer.json"
cmp "$templates/migrations/0.1.2/tasks.json" "$renamed/.vscode/tasks.json"
cmp "$templates/migrations/0.1.2/launch.json" "$renamed/.vscode/launch.json"
mv "$renamed/.presolve/local/default.properties" "$work/renamed-local.properties"
(cd "$renamed" && "$truss" downgrade-workshop 0.1.1)
grep -Fxq '0.1.1' "$renamed/.presolve/tool-version"
cmp "$templates/migrations/0.1.1/tasks.json" "$renamed/.vscode/tasks.json"

mkdir -p "$renamed/.truss"
if (cd "$renamed" && "$truss" upgrade-workshop) > "$work/both-metadata.log" 2>&1; then
  printf '%s\n' 'Unexpectedly upgraded with two metadata directories.' >&2
  exit 1
fi
grep -Fq 'Both ' "$work/both-metadata.log"
grep -Fxq '0.1.1' "$renamed/.presolve/tool-version"

custom_editor="$work/custom-editor"
mkdir -p "$custom_editor/.presolve" "$custom_editor/.vscode"
cp "$work/original-build.sbt" "$custom_editor/build.sbt"
printf '%s\n' '0.1.2' > "$custom_editor/.presolve/tool-version"
printf '%s\n' '{"tasks":[{"label":"Custom build","command":"presolve"}]}' > "$work/custom-editor-task.json"
cp "$work/custom-editor-task.json" "$custom_editor/.vscode/tasks.json"
(cd "$custom_editor" && "$truss" upgrade-workshop) > "$work/first-upgrade.log" &
first_upgrade=$!
(cd "$custom_editor" && "$truss" upgrade-workshop) > "$work/second-upgrade.log" &
second_upgrade=$!
wait "$first_upgrade"
wait "$second_upgrade"
grep -Fq 'Kept customized .vscode/tasks.json' "$work/first-upgrade.log" "$work/second-upgrade.log"
cmp "$work/custom-editor-task.json" "$custom_editor/.vscode/tasks.json"
grep -Fxq '0.1.3' "$custom_editor/.truss/tool-version"

for old_command in create-project upgrade-project downgrade-project experiments; do
  if (cd "$work/fresh" && "$truss" "$old_command") > "$work/old-command.log" 2>&1; then
    printf 'Unexpectedly accepted %s\n' "$old_command" >&2
    exit 1
  fi
  grep -Fq 'Unknown command' "$work/old-command.log"
done
(cd "$work/fresh" && "$truss" blueprints) | grep -Fxq 'baseline'
