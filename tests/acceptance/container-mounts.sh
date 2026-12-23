#!/usr/bin/env bash
set -euo pipefail

repo=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
work=$(mktemp -d)
work=$(CDPATH= cd -- "$work" && pwd -P)
mkdir -p "$work/bin" "$work/project/project"
printf '%s\n' 'enablePlugins(ChipyardPlugin)' > "$work/project/build.sbt"

cat > "$work/bin/docker" <<'SH'
#!/usr/bin/env bash
printf 'DOCKER_CALL\n' >> "$DOCKER_CALLS"
printf '%s\n' "$@" >> "$DOCKER_CALLS"
SH
chmod +x "$work/bin/docker"

export DOCKER_CALLS="$work/volume-calls"
(
    cd "$work/project"
    PATH="$work/bin:$PATH" TRUSS_CONTAINER_IMAGE=truss-test "$repo/cli/truss-chipyard" blueprints
)

workspace_id=$(printf '%s' "$work/project" | git hash-object --stdin)
[[ $(grep -c '^DOCKER_CALL$' "$DOCKER_CALLS") == 2 ]]
grep -Fxq 'type=volume,source=truss-container-cache,target=/cache' "$DOCKER_CALLS"
grep -Fxq 'type=volume,source=truss-container-share,target=/share' "$DOCKER_CALLS"
grep -Fxq "type=volume,source=truss-workshop-$workspace_id-target,target=/workspace/target" "$DOCKER_CALLS"
grep -Fxq "type=volume,source=truss-workshop-$workspace_id-project-target,target=/workspace/project/target" "$DOCKER_CALLS"
grep -Fxq "type=bind,source=$work/project,target=/workspace" "$DOCKER_CALLS"
[[ -d $work/project/target && -d $work/project/project/target ]]

export DOCKER_CALLS="$work/subdir-calls"
(
    cd "$work/project/project"
    PATH="$work/bin:$PATH" TRUSS_CONTAINER_IMAGE=truss-test "$repo/cli/truss-chipyard" blueprints
)
grep -Fxq "type=volume,source=truss-workshop-$workspace_id-target,target=/workspace/target" "$DOCKER_CALLS"
grep -Fxq /workspace/project "$DOCKER_CALLS"

export DOCKER_CALLS="$work/bind-calls"
(
    cd "$work/project"
    PATH="$work/bin:$PATH" TRUSS_CONTAINER_IMAGE=truss-test TRUSS_CONTAINER_STORAGE=bind \
        XDG_CACHE_HOME="$work/cache-home" XDG_DATA_HOME="$work/share-home" \
        "$repo/cli/truss-chipyard" blueprints
)

[[ $(grep -c '^DOCKER_CALL$' "$DOCKER_CALLS") == 1 ]]
grep -Fxq "type=bind,source=$work/cache-home/truss-container,target=/cache" "$DOCKER_CALLS"
grep -Fxq "type=bind,source=$work/share-home,target=/share" "$DOCKER_CALLS"
if grep -Fq 'type=volume' "$DOCKER_CALLS"; then
    printf 'Bind storage unexpectedly mounted a Docker volume.\n' >&2
    exit 1
fi
