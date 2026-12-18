# Run Presolve directly in a container

The `presolve` launcher handles container mounts when you choose Docker during [guided setup](../README.md#get-started). By default, it uses named Docker volumes for `/cache`, `/share`, `/workspace/target`, and `/workspace/project/target`. The two build-output volumes have names derived from the workspace's absolute path, so separate projects do not share outputs. Source files and `hardware.lock` remain on the host through the `/workspace` bind mount. Existing host `target/` directories are hidden inside the container while volume storage is selected. To use host directories for the cache, toolchain, and build outputs, set `PRESOLVE_CONTAINER_STORAGE=bind` when invoking Presolve.

Use the procedure below when you need to invoke a released runtime image directly with Docker or Podman on Linux x86-64. It shows bind mounts explicitly; adjust the mounts if you want named volumes. The image contains Presolve, its sbt plugin, Conda, and the tools needed to install the pinned Chipyard toolchain.

Pull the matching release image. On a Docker host, set `engine=docker`; on a Podman host, keep `engine=podman`. To build from a development checkout instead, set `image=presolve-runtime` and run `TMPDIR=/tmp "$engine" build --platform linux/amd64 --target runtime -t "$image" .` from that checkout.

```bash
engine=podman
image='ghcr.io/eecs-ntnu/chipyard-generator/presolve-runtime:v<version>'
"$engine" pull "$image"
```

Set `project` to the absolute path of your workspace. The workspace mount holds `hardware.lock` and generated outputs; the cache retains downloaded sources and dependencies; the writable share holds the Chipyard checkout and Conda environment. The image filesystem is read-only.

```bash
project=/absolute/path/to/my-accelerator
cache="${XDG_CACHE_HOME:-$HOME/.cache}/presolve-container"
share="${XDG_DATA_HOME:-$HOME/.local/share}"
mkdir -p "$cache/tmp" "$cache/conda/pkgs" "$share"

run_options=(--rm --read-only --tmpfs /tmp:exec,mode=1777 --user "$(id -u):$(id -g)")
if [[ $engine == podman ]]; then
  run_options+=(--userns=keep-id)
fi

presolve_container() {
  local options=("${run_options[@]}")
  if [[ $# == 2 && $1 == toolchain && $2 == setup ]]; then
    options+=(--entrypoint /opt/presolve/setup-shared-toolchain.sh)
    set --
  fi
  "$engine" run "${options[@]}" \
    --mount "type=bind,source=$project,target=/workspace" \
    --mount "type=bind,source=$cache,target=/cache" \
    --mount "type=bind,source=$share,target=/share" \
    "$image" "$@"
}

presolve_container toolchain setup
presolve_container resolve
presolve_container build baseline
presolve_container run baseline ./program.elf
```

To scaffold a project with the image, set `project` to an existing parent directory and run `presolve_container create-project my-accelerator`. Then set `project` to the new project directory for the build commands. Keep project sources and ELF files inside the mounted workspace.
