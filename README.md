# Chipyard Generator

The sbt plugin resolves a hardware workspace from its `build.sbt`. It fetches pinned Git sources, fingerprints local source directories, and records one dependency graph for the workspace. A pinned Chipyard recipe compiles and elaborates a selected experiment from the workspace root.

Follow the [Presolve BTB tutorial](docs/presolve-btb.md) to build a stock BOOM system, simulate it with a replacement branch target buffer, and verify the swap in the generated RTL.

Use the [fixture authoring guide](docs/fixtures.md) to set up a baseline and test a custom hardware structure in Presolve.

See [The Presolve Workspace](docs/presolve-workspace.md) for the directory layout and where to put hardware dependencies, experiments, and integrations.

Follow the [target software guide](docs/target-software.md) to build a Linux boot image, package Linux applications, or run bare-metal programs on a generated system.

## Create a workspace with presolve

Run the guided setup from the Chipyard Generator checkout.

```sh
bash cli/setup.sh
```

Setup configures new Bash or Zsh terminals to source `cli/target/presolve-env.sh`. For the terminal you ran setup in, run `source cli/target/presolve-env.sh` from the checkout or use the absolute command printed by setup. This adds `presolve` to `PATH` and exports `CHIPYARD_TOOLCHAIN_PREFIX` if setup selected a native toolchain. Selecting Docker on macOS or Linux makes `presolve` run workspace commands in the container.

Setup checks Git, JDK 11+, and sbt, publishes the plugin locally, and prepares the launcher. You can use an existing Chipyard toolchain, install one with Conda on Linux x86-64, use Docker on macOS or Linux, or configure it later. The native installer downloads the pinned upstream checkout and puts its Conda environment under the checkout directory you select. Setup also offers to create and resolve a first workspace.

On macOS, start Docker Desktop and choose `d` at the Chipyard prompt. Linux users can also choose `d` instead of a native Conda installation. From a clean checkout at a release tag, setup pulls the matching Linux amd64 runtime image from GitHub Container Registry and stops if it is unavailable. From a development checkout, setup builds the image locally using Docker's `linux/amd64` platform. `presolve` mounts the workspace, cache, and host share directory writable into the container. The pinned Chipyard checkout and Conda environment are installed under `${XDG_DATA_HOME:-$HOME/.local/share}/presolve/chipyard-<revision>` on the host and persist across container runs. Project sources and ELF files must be inside the workspace. Apple Silicon uses x86-64 emulation, so local image builds and hardware builds can be slow. Native macOS Conda installation is unavailable for the pinned Chipyard revision: its setup script selects Linux lockfiles and the pinned toolchain packages target Linux.

**Run Presolve on macOS after setup.** Keep Docker Desktop running. In the terminal where you ran setup, source the activation file from the Chipyard Generator checkout:

```sh
source cli/target/presolve-env.sh
presolve --version
```

Change to the directory where you want to keep your workspace, then run:

```sh
presolve create-project my-accelerator
cd my-accelerator
presolve toolchain setup
presolve resolve
presolve build baseline
presolve run baseline ./program.elf
```

If setup already created a workspace, skip `create-project` and change into that workspace instead. `presolve toolchain setup` installs the pinned Chipyard checkout and toolchain once into the shared host directory; later runs reuse it. Place `program.elf` inside the workspace before running it. From another directory, source the absolute activation path printed by setup; new Bash and Zsh terminals source it automatically. If `presolve` is unavailable, source that activation file. If Docker was not selected during setup, rerun setup and choose `d` for the Docker installation.

If setup finds a pinned checkout with a missing or unusable `.conda-env`, choose `r` to repair, `f` to remove it and reinstall in place, or `s` to skip. Repair reruns Chipyard setup and keeps any Conda backup until validation succeeds. Fresh install asks for confirmation and fetches the pinned sources before removing the checkout and its contents.

Guided setup skips Chipyard's bulk hardware submodule checkout. The upstream toolchain installer still fetches its own inputs, including Gemmini's Spike extension, into the separate toolchain checkout.

For manual setup, run the sbt tasks directly.

```sh
sbt publishLocal cli/stage
export PATH="$PWD/cli/target/stage:$PATH"
```

Keep the staged launcher and its `lib/` directory together if you move the installation. From a directory outside the checkout, create a workspace and resolve its dependencies.

```sh
presolve create-project my-accelerator
cd my-accelerator
presolve experiments
presolve resolve
presolve verify
```

The scaffold includes a starter Chisel module and a stock Rocket experiment named `baseline`. Commit the `hardware.lock` generated by `resolve`. Setup and Presolve's build commands look for the pinned toolchain at `${XDG_DATA_HOME:-$HOME/.local/share}/presolve/chipyard-<revision>/.conda-env`. To use a toolchain installed elsewhere, set `CHIPYARD_TOOLCHAIN_PREFIX` as described in the [reference build](reference/chipyard-rocket/README.md). Chipyard's Make flow requires build, toolchain, and cache paths without spaces or shell metacharacters.

```sh
presolve build baseline
presolve run baseline ./program.elf
```

`presolve build` prints the build directory and simulator executable. `presolve run` uses the newest successful simulator build for the current experiment, sources, lockfile, and toolchain. If the inputs change, build again or use `presolve run baseline ./program.elf --build <build-dir>` to select an earlier successful build by its printed directory. Workspace commands also work from subdirectories. Relative ELF and build paths are resolved from the directory where you invoke Presolve.

Use `presolve compile baseline` to generate RTL only. `elaborate` and `simulate` are aliases for `compile` and `run`. `presolve build-fpga baseline` is a placeholder for bitstream builds and exits with status 1.

### Build and install a Presolve release

To prepare a GitHub release, update the version in `build.sbt` on `main`, then select **Actions → Release Presolve → Run workflow** on `main`. After full CI passes, the workflow publishes matching `presolve-dev` and `presolve-runtime` Linux amd64 images to GitHub Container Registry and creates a draft tagged `v<version>` with its archive. The draft notes list both image tags. On the first release that publishes each image, set its package visibility to public if users should be able to pull it anonymously. Review the draft in **Releases** and select **Publish release** when ready. [GitHub Packages visibility](https://docs.github.com/en/packages/learn-github-packages/configuring-a-packages-access-control-and-visibility)

To package locally, run `sbt cli/dist` from the Chipyard Generator checkout with `tar` on your PATH. The resulting `cli/target/presolve-<version>.tar.gz` contains the launcher, its JVM libraries, and the matching sbt plugin and resolver.

On the destination machine, set `archive` to the release archive, then extract it and run its installer.

```sh
archive='/path/to/presolve-<version>.tar.gz'
tar -xzf "$archive"
cd "$(basename "$archive" .tar.gz)"
./install.sh
export PATH="$HOME/.local/bin:$PATH"
presolve --help
```

Install a JDK (11 or newer) before running the installer. The installer needs no checkout or administrator access. It installs the launcher in `~/.local/bin` and the sbt artifacts in `~/.ivy2/local`. If you use a custom sbt Ivy home, pass its path with `./install.sh --ivy-home DIRECTORY`. Workspace commands use Git and sbt and may fetch third-party dependencies. Hardware builds and simulations require the separate [pinned Chipyard toolchain](reference/chipyard-rocket/README.md).

On macOS or Linux, use `./install.sh --container` to pull the matching prebuilt runtime image and make the installed `presolve` command use Docker for workspace commands. The installer does not build a local image. Run `presolve toolchain setup` once to install the pinned Chipyard checkout and Conda environment in `${XDG_DATA_HOME:-$HOME/.local/share}/presolve`; later container runs reuse them.

Run `./uninstall.sh` from the extracted archive to remove that release, its launcher symlink if it still points to that release, and its matching sbt artifacts. Pass `--ivy-home DIRECTORY` if you used a custom Ivy home. To also remove `${XDG_DATA_HOME:-$HOME/.local/share}/presolve`, including other releases and any pinned Chipyard toolchain stored there, run `./uninstall.sh --remove-share`. That option also removes the launcher symlink if it points to any release in the share directory.

## Develop Chipyard Generator in VS Code

Open this checkout with VS Code and run **Dev Containers: Reopen in Container**. On Linux x86-64, the image build installs Presolve, its matching sbt plugin, and the pinned Chipyard toolchain. The [development config](.devcontainer/devcontainer.json) mounts the checkout for editing and provides JDK 17, sbt, Git, and Scala Metals. Run `presolve --help` in the integrated terminal as soon as it opens. If the container already exists, run **Dev Containers: Rebuild Container** to pick up the image changes.

Docker uses the default backend. On the cluster, connect using Remote SSH and set `dev.containers.dockerPath` in the remote VS Code settings to the absolute path of [`containers/podman`](containers/podman) in this checkout. The wrapper uses node-local temporary storage and Podman's `keep-id` mapping so VS Code can write to the mounted checkout. Podman's image storage also belongs on node-local storage when your home directory is on Lustre. [VS Code backend settings](https://code.visualstudio.com/remote/advancedcontainers/docker-options#podman) · [Podman UID mapping](https://docs.podman.io/en/stable/markdown/podman-run.1.html#userns-mode) · [Podman storage](https://docs.podman.io/en/stable/markdown/podman.1.html#note-unsupported-file-systems-in-rootless-mode)

If reopening a workspace reports `crun: container ... does not exist` and names a missing `status` file under `/tmp`, Podman still has a record of a container whose node-local runtime state is gone. The configured wrapper detects this during VS Code's first container probe, removes that stale devcontainer, and lets VS Code create a fresh one. If the wrapper is not configured, use `podman ps -a` in the same Remote SSH session to find the container ID, then run `podman rm --force <container-id>` and reopen the workspace. Removing the container does not remove the workspace files, image, or named volumes. If this recurs after connecting to a different cluster node, use a stable node for the VS Code session and its Podman service; a container's runtime state cannot move between nodes.

## Run a project with the container image

Pull a released runtime image on Linux x86-64. Use `podman` for the cluster or `docker` on a Docker host. The image packages Presolve, its sbt plugin, Conda, and the tools needed to install the pinned Chipyard toolchain into a writable host share directory. Replace `<version>` with the release version.

```bash
engine=podman
image='ghcr.io/eecs-ntnu/chipyard-generator/presolve-runtime:v<version>'
"$engine" pull "$image"
```

To build the image from a development checkout instead, set `image=presolve-runtime` and run `TMPDIR=/tmp "$engine" build --platform linux/amd64 --target runtime -t "$image" .`.

In Bash, set `project` to the absolute path of your source project. Edit that directory on the host and rerun the desired command. The workspace mount holds `hardware.lock` and generated outputs, the cache mount retains downloaded sources and dependencies, and the writable share mount holds the Chipyard checkout and Conda environment. The image filesystem is read-only.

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
presolve_container compile baseline
presolve_container run baseline ./program.elf
```

To scaffold a project with the image, set `project` to an existing parent directory and run `presolve_container create-project my-accelerator`. Then set `project` to the new project directory for the build commands.

## Try it locally

With Git, a JDK (11 or newer), and sbt installed, publish the plugin and resolver to your local Ivy repository and stage the matching Presolve launcher.

```sh
sbt publishLocal cli/stage
sbt 'resolver/Test/runMain chipyard.generator.ResolverChecks'
```

Copy the two fixture workspaces outside the tool checkout and use the version reported by the staged launcher.

```sh
workspaces=$(mktemp -d)
PRESOLVE_PLUGIN_VERSION=$(cli/target/stage/presolve --version)
export PRESOLVE_PLUGIN_VERSION
cp -R fixtures/local fixtures/git "$workspaces/"
(cd "$workspaces/local" && sbt hardwareResolve hardwareResolve hardwareVerify)
(cd "$workspaces/git" && ./prepare.sh && sbt hardwareResolve hardwareResolve hardwareVerify)
(cd "$workspaces/git" && sbt 'set hardwareOffline := true' hardwareVerify)
```

Each workspace writes `hardware.lock` and a generated `target/hardware/<fingerprint>/plan.json`. The plan includes the checkout directories and dependency edges. `hardwareVerify` uses the same declarations and reports drift without rewriting the lock. Run `hardwareResolve` again to accept intentional changes to a declaration or local source.

## Run the acceptance tests

In GitHub Actions, open **Chipyard Generator CI** and select **Run workflow**. Use the **Job** dropdown to run all jobs, only the resolver and workspace checks, or one acceptance suite. The acceptance suites upload logs and run manifests. Pull requests and pushes to `main` run the fast resolver, workspace, and source-selection checks. [Coverage and pending tests](tests/acceptance/README.md)

## Workspace declarations

`presolve create-project` writes `project/plugins.sbt` with the matching plugin version. When setting up a workspace manually, add `addSbtPlugin("org.eecs-ntnu" % "sbt-chipyard-generator" % "<version>")` to `project/plugins.sbt`, using the version printed by `presolve --version`. Enable `ChipyardPlugin` in the workspace root's `build.sbt`.

```scala
enablePlugins(ChipyardPlugin)

chipyardVersion := "a7946ede9bd625204435715dc40c750e2f8a251f"

hardwareDependencies := Seq(
  Generator.chipyard("boom"),
  Generator.local("custom-cache", baseDirectory.value / "cache-generator")
)
```

Leave `chipyardVersion` unset for a platform-independent workspace. With a pin and `hardwareDependencies := Seq.empty`, the bundled recipe fetches the submodules needed for stock Rocket elaboration and Verilator simulation. `chipyard.config.AbstractConfig` is available through the platform.

Add `Generator.chipyard("gemmini")` to `hardwareDependencies` to enable the pinned Gemmini hardware and use `chipyard.LeanGemminiRocketConfig` in an experiment. The recipe resolves the generator's hardware dependencies at the pinned commits. Unselected submodules remain Git stubs without checked-out sources, including Gemmini's software submodules. Run `sbt hardwareResolve` after changing your selections or upgrading the recipe, then commit the updated `hardware.lock`.

Use `Generator.git(name, url, ref, alias = "...")` for an independent Git dependency. Supply a full 40-character commit ID. An alias identifies a graph node and defaults to the generator name. Use distinct aliases to resolve different revisions. For an independent source with explicit dependency requirements, use `Generator.git(...).requires(otherGenerator)`. A diamond shares a single node when both paths request the same dependency identity and edges.

Git sources default to `$XDG_CACHE_HOME/hardware-generators` or `~/.cache/hardware-generators`. Override the location with `hardwareCacheDirectory`. Set `hardwareOffline := true` to require prefetched Git sources. The cache publishes source trees by repository and commit. For a direct Git dependency, nested submodule checkouts are stored as separate entries and their locations appear in the plan. A Chipyard workspace fetches the platform tree and the generator repositories selected by its recipe.

Local source fingerprints include file contents and executable bits. The resolver skips Git metadata, standard sbt output directories at the source root and under `project/`, and the source root's `hardware.lock`. Symbolic links must resolve to included inputs inside the same local source directory.

## Elaborate and simulate

Use the toolchain prefix from the [Rocket reference build](reference/chipyard-rocket/README.md). Set `CHIPYARD_TOOLCHAIN_PREFIX` or the sbt setting `hardwareChipyardToolchain` to that directory. In a Chipyard workspace, place a top-level class named `System` extending Chipyard `Config` in `config/<experiment>/System.scala` under a named Scala package. The generated build compiles that experiment directory, the workspace's `src/main`, ordinary source dependencies, and the generator aliases and optional integrations activated for the build.

```sh
sbt hardwareResolve
sbt 'hardwareElaborate baseline'
sbt 'hardwareBuildSimulator baseline'
sbt "hardwareSimulate baseline \"$PAYLOAD\""
```

`PAYLOAD` is the path to a RISC-V ELF such as the one built by the Rocket reference runner. The build tasks verify the lock and write to `target/hardware/builds/`. Each build directory contains the generated sbt build, RTL under `chipyard/sims/verilator/generated-src/`, and a `run.json` with the experiment, fingerprints, and toolchain. Each simulation writes a separate directory under `target/hardware/runs/` with its log and a `run.json` recording the selected build directory, ELF checksum, and random seed. `hardwareSimulate` also accepts `--build <build-dir>`.

On clusters with a shared file-count quota, run from node-local scratch or set sbt's `target` to a separate scratch directory for each workspace.

The source project recipe uses each dependency's `src/main` with the pinned platform's Scala and Chisel settings. Use `.requires(...)` for explicit project edges. The generated build supplies its own sbt definitions for these source projects.

To compare revisions, declare each revision with a distinct alias that is a Scala package identifier. In each experiment, import a named package or symbol from the desired alias, such as `import boom_baseline.v3.common.WithNSmallBooms`. The generator must own a single top-level Scala package. The build replaces that package with the alias in its generated Scala sources and records the mapping and Git revision in `run.json`. A named import activates the revision and its declared dependencies. Each experiment can select one revision of a given generator. All experiments share the resolved graph, lockfile and cached source checkouts.

The two build fixtures include observables named `LocalCounter` and `GitCounter` in their respective generated RTL. The local fixture also includes the stock baseline experiment.

```sh
workspaces=$(mktemp -d)
PRESOLVE_PLUGIN_VERSION=$(presolve --version)
export PRESOLVE_PLUGIN_VERSION
cp -R fixtures/build-local fixtures/build-git "$workspaces/"
(cd "$workspaces/build-local" && sbt hardwareResolve 'hardwareElaborate counter')
(cd "$workspaces/build-git" && ./prepare.sh && sbt hardwareResolve 'hardwareElaborate counter')
```

## Standalone modules and optional integrations

For standalone elaboration, define one `src/main/scala/**/Module.scala` with a public top-level `object Module` in a named Scala package. Give it a `create()` call that constructs a fresh Chisel module. A factory such as `def create(params: CounterParams = CounterParams()): SelectedCounter` preserves typed parameters and supplies the default configuration. The task uses the pinned Chipyard toolchain and writes CIRCT's SystemVerilog under `rtl/` in the generated run directory. [Example parameterized module](fixtures/select/src/main/scala/selectfixture/Module.scala)

```sh
sbt hardwareResolve hardwareElaborateStandalone
# With the presolve launcher installed
presolve standalone
```

Put an optional integration's sources in `integrations/<unit>/src/main/scala` and its resources in `integrations/<unit>/src/main/resources`. The integration package starts with the owning `Module.scala` package followed by `.integrations.<unit>`. For example, `import myworkspace.integrations.uart.Adapter` selects the unit `integrations/uart`. The convention also applies to source projects in the resolved graph.

Qualified named imports, grouped imports, and renamed symbols can select units. The selector follows imports in ordinary sources, the selected experiment's helpers, and newly selected units. A wildcard alone cannot select an optional integration. The run's `sourceSelection` section lists the active Scala source files and the import location for each selected unit. Each experiment uses the same `hardware.lock`, and its sources and compiled classes live in its own generated build.
