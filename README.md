# Chipyard Generator

Chipyard Generator provides Presolve, an sbt plugin and launcher for reproducible Chipyard hardware workspaces. A workspace declares pinned Git and local hardware sources in `build.sbt`, records their resolved graph in `hardware.lock`, and builds selected experiments from the workspace root.

## Get started

From this checkout, install Git, sbt, and a JDK (11 or newer), then run the guided setup:

```sh
bash cli/setup.sh
source cli/target/presolve-env.sh
presolve --version
```

Setup publishes the plugin locally, stages the launcher, and offers to create your first workspace. On Linux x86-64, choose an existing Chipyard toolchain, install one with Conda, or use Docker. On macOS, start Docker Desktop and choose Docker (`d`); the pinned native toolchain is Linux only. Docker setup uses a Linux amd64 image, so Apple Silicon builds run under emulation. New Bash and Zsh terminals activate Presolve automatically; use the absolute activation command printed by setup elsewhere.

If setup already created a workspace, change into it and skip `create-project` below. Otherwise, change to the parent directory where you want the workspace, then run:

```sh
presolve create-project my-accelerator
cd my-accelerator
```

For Docker, run `presolve toolchain setup` once now to install the pinned Chipyard checkout and toolchain. Presolve stores the toolchain, cache, and workspace build outputs in Docker volumes on macOS and Linux, so build intermediates use the container's filesystem rules. Project sources and `hardware.lock` remain on the host. Set `PRESOLVE_CONTAINER_STORAGE=bind` to use host directories for all of these instead. For native builds, setup selects or installs the toolchain.

```sh
presolve resolve
presolve build baseline
presolve run baseline ./program.elf
```

The scaffold includes a starter Chisel module and a stock Rocket experiment named `baseline`. Put a compatible RISC-V ELF, such as `program.elf`, inside the workspace before running it. Commit the `hardware.lock` created by `resolve`. [Build a program](docs/target-software.md) · [Workspace layout](docs/presolve-workspace.md)

| Command | Purpose |
| --- | --- |
| `presolve experiments` | List available experiments. |
| `presolve resolve` / `presolve verify` | Update the dependency lock / check it without changing it. |
| `presolve compile baseline` | Generate RTL without building a simulator. |
| `presolve build baseline` | Elaborate and build a simulator. |
| `presolve run baseline ./program.elf` | Run an ELF on the latest matching successful build. |

After changing hardware sources or dependency declarations, run `presolve resolve` again, then rebuild. `presolve build` prints the build directory and simulator path. Use `presolve run baseline ./program.elf --build <build-dir>` to select an earlier successful build.

### Install a release instead

If you have a Presolve release archive, install it without checking out this repository. Install a JDK (11 or newer) first; workspace commands also use Git and sbt.

```sh
archive='/path/to/presolve-<version>.tar.gz'
tar -xzf "$archive"
cd "$(basename "$archive" .tar.gz)"
./install.sh
export PATH="$HOME/.local/bin:$PATH"
presolve --help
```

On macOS or Linux, use `./install.sh --container` to pull the matching Docker runtime image. Then run `presolve toolchain setup` once before hardware builds. Without `--container`, configure the [pinned Chipyard toolchain](reference/chipyard-rocket/README.md) separately. The installer puts the launcher in `~/.local/bin` and the sbt artifacts in `~/.ivy2/local`; use `--ivy-home DIRECTORY` for a custom Ivy home. Run `./uninstall.sh` from the extracted archive to remove the release.

## Build your hardware

### Workspace declarations

Edit the scaffold's `build.sbt` to select hardware sources. For example, add BOOM and a local module:

```scala
hardwareDependencies := Seq(
  Generator.chipyard("boom"),
  Generator.local("custom-cache", baseDirectory.value / "cache-generator")
)
```

The scaffold pins `chipyardVersion`. Keep that pin for reproducible Chipyard experiments; leave it unset for a platform-independent workspace. Run `presolve resolve` after changing selections and commit the updated lockfile. `Generator.git(name, url, ref, alias = "...")` adds an independent Git source; use a full 40-character commit ID. Distinct aliases allow different revisions of the same generator. Use `.requires(otherGenerator)` for explicit dependency edges.

Place reusable Scala and Chisel sources in `src/main/scala/`. Each `config/<experiment>/System.scala` defines a top-level `System` class in a named package to configure a Chipyard system. Experiments share the resolved graph and lockfile but build separately. For details on the directory layout and experiment imports, see [The Presolve Workspace](docs/presolve-workspace.md).

### Standalone modules and optional integrations

To elaborate a module independently, define one public `object Module` in `src/main/scala/**/Module.scala`, in a named package, with a `create()` factory that constructs a fresh Chisel module. Run `presolve standalone` to write SystemVerilog under the generated run's `rtl/` directory. [Parameterized module example](fixtures/select/src/main/scala/selectfixture/Module.scala)

Put optional integrations in `integrations/<unit>/src/main/scala` and resources in `integrations/<unit>/src/main/resources`. Their package begins with the owning `Module.scala` package followed by `.integrations.<unit>`. A named import such as `import myworkspace.integrations.uart.Adapter` selects that unit for an experiment; a wildcard import alone does not. The build's `run.json` records selected sources. [Fixture authoring guide](docs/fixtures.md)

## Workspace profiles

`presolve create-project` includes `default`, `verilator-debug`, `fpga`, `firesim`, `firesim-u250`, and `firesim-v80` profiles. The CLI and generated VS Code tasks share the same profiles.

For a workspace created before profiles were available, run `presolve upgrade-project` from its directory. The command adds missing profiles and the `.presolve/local/` Git ignore rule. It updates VS Code tasks only if they still match the old generated template, preserves customized files, and can be run again safely. It records its edits in `.presolve/migrations/0.1.2/`; keep that journal to allow `presolve downgrade-project` to undo them. Review and commit the resulting workspace changes.

Upgrade applies every migration newer than the workspace marker. Pass a layout version, such as `presolve upgrade-project 0.1.2`, to stop there. `presolve downgrade-project` reverses one step; `presolve downgrade-project 0.1.2` reverses newer steps and keeps layout `0.1.2`. Use `unversioned` as the downgrade target only when the workspace originally had no marker.

If a file changed after upgrade, downgrade shows the current file and the journal's target and upgraded versions. Choose to keep the current file, restore the target, edit a merge copy, or abort. For the layout marker, choose to restore the target or abort so the marker stays consistent with the layout. The edit choice uses `VISUAL`, then `EDITOR`, then `vi`. Presolve collects all choices before changing workspace files. With no input available, it stops and leaves the journal in place.

```sh
presolve --profile verilator-debug build baseline
presolve --profile verilator-debug run baseline ./program.elf
presolve --profile fpga build-fpga
presolve --profile firesim build
presolve --profile firesim run ./workload.json
```

For a named profile, Presolve loads these UTF-8 properties files in order, with the last value for each key taking precedence.

1. `.presolve/profiles/default.properties`
2. `.presolve/local/default.properties`
3. `.presolve/profiles/<name>.properties`
4. `.presolve/local/<name>.properties`

Presolve loads only the first two files for the default profile. A workspace with no profile files can still use the default. Commit shared profiles and place host paths and licenses in the ignored `.presolve/local/` directory. Values in `env.NAME` apply across phases. Use `elaborate.env.NAME`, `build.env.NAME`, and `run.env.NAME` to set phase-specific values. The build phase also inherits elaboration settings, with build values taking precedence. Set `elaborate.jobs` and `build.jobs` for parallelism, and `run.randomSeed` and `run.timeoutCycles` for Verilator. The simulator lookup accounts for the configured build environment, so profiles that differ only in run settings can use the same simulator. Profiles apply to Presolve CLI invocations. Direct sbt tasks continue to use their sbt settings and ambient environment.

Workspace creation looks for a writable Chipyard checkout at the pinned revision through `CHIPYARD_TOOLCHAIN_PREFIX` and the default Presolve install location. When it finds one, it writes `fpga.checkout` and `firesim.checkout` to the corresponding ignored profiles under `.presolve/local/`. Edit those files to use a different checkout. Relative profile paths resolve from the workspace root.

- For native FPGA builds, set `fpga.board` to the Chipyard board. The default `vcu118` uses Vivado. Set `vivado.settings` to its setup script or `vivado.executable` to its executable if needed. The `datastorm` board uses `quartus_sh` from the build environment. Set `fpga.config` and `fpga.configPackage` to select a board-compatible configuration available to the checkout.
- Use `bash cli/setup.sh --include-firesim` to prepare FireSim in the pinned native Chipyard checkout during setup. Build and run also prepare it on first use. `firesim.checkout` selects a checkout and `firesim.manager` can point to an existing standalone manager. The bundled `firesim` profile uses `backend=firesim` to select FireSim for `build` and `run`.

### Run FireSim on Idun

| Presolve profile | FireSim platform | Prebuilt Rocket hardware config | Workspace YAML directory |
| --- | --- | --- | --- |
| `firesim-u250` | `xilinx_alveo_u250` | `alveo_u250_firesim_rocket_singlecore_no_nic` | `config/firesim/u250/` |
| `firesim-v80` | `xilinx_alveo_v80` | `xilinx_alveo_v80_firesim_rocket_singlecore_no_nic` | `config/firesim/v80/` |

1. Use a Slurm allocation on a FireSim-prepared node with the selected board. Configure the manager's SSH access to the build and run hosts. The U250 needs FireSim's XDMA module for the running kernel. The V80 build host needs Vivado 2025.1 on its non-interactive `PATH`. [Idun U250 smoke test](tests/acceptance/README.md#idun-firesim-smoke-test)
2. For a fresh manager, source `sourceme-manager.sh` from `<chipyard>/sims/firesim` and run `firesim managerinit --platform <platform>` to generate the sample YAML for that board. Point the runtime config at the allocated host, its FPGA database, and a writable simulation directory. Use `firesim enumeratefpgas` with that runtime config during provisioning. Set `default_hw_config` to the matching hardware config in the table to use the prebuilt image. Chipyard provides the hardware database and build recipes in `sims/firesim-staging/sample_config_hwdb.yaml` and `sims/firesim-staging/sample_config_build_recipes.yaml`.
3. Place the selected YAML files under the board's workspace directory using the filenames in its profile. Alternatively, set `firesim.buildConfig`, `firesim.buildRecipes`, `firesim.runtimeConfig`, and `firesim.hwdb` in `.presolve/local/<profile>.properties` to point to the files you already use. Set `firesim.manager` or `firesim.checkout` there if that board needs a specific installation. The board profiles can share a manager or use separate managers. In an existing workspace, copy the [U250 profile](cli/src/main/resources/workspace/firesim-u250.properties) and [V80 profile](cli/src/main/resources/workspace/firesim-v80.properties) to `.presolve/profiles/`.
4. Build and install a workload for FireSim with FireMarshal, then pass the installed manager workload JSON to the selected profile. FireSim looks for the boot binary and disk image under that manager's `deploy/workloads/<benchmark_name>/`. Presolve prints the collected UART log path. Set `firesim.passMarker` to require an expected UART message. [Target software guide](docs/target-software.md)

```sh
presolve --profile firesim-u250 run ./workload.json
presolve --profile firesim-v80 run ./workload.json
```

To build a bitstream, select a recipe for that board in its build YAML and run `presolve --profile <profile> build`. FireSim writes a hardware database entry under its `deploy/built-hwdb-entries/`. Point the profile's `firesim.hwdb` at that entry to run the workload with your image.

Attach executable scripts with `hooks.<command>.pre`, `hooks.<command>.post`, and `hooks.<command>.replace` for `compile`, `standalone`, `build`, `run`, `build-fpga`, or `build-firesim`. Scripts run from the workspace root with the selected phase environment and receive the original command arguments. `PRESOLVE_INVOCATION_DIR` gives the caller's original directory for resolving relative arguments. Scripts can also read `PRESOLVE_WORKSPACE`, `PRESOLVE_PROFILE`, and `PRESOLVE_COMMAND`. File and external state changes persist between scripts. Define environment shared across processes with the profile's `env` settings. A failed pre script stops execution. The post script runs after the built-in command or replacement returns and receives `PRESOLVE_EXIT_STATUS`. Its exit status is used if the main command succeeded.

## Guides

- [Replace a BOOM branch target buffer](docs/presolve-btb.md) builds and compares stock and custom systems.
- [Write a hardware fixture](docs/fixtures.md) covers baselines, adapters, and checks.
- [Build target software](docs/target-software.md) covers Linux images, applications, and bare-metal programs.
- [Use the Rocket reference build](reference/chipyard-rocket/README.md) covers the pinned toolchain.

## Develop this repository

Open this checkout in VS Code and run **Dev Containers: Reopen in Container**. On Linux x86-64, the development image provides Presolve, the pinned toolchain, JDK 17, sbt, Git, and Scala Metals. Run `presolve --help` in the integrated terminal. Rebuild the container after image changes.

For a local resolver check with Git, JDK 11+, and sbt:

```sh
sbt 'resolver/Test/runMain chipyard.generator.ResolverChecks'
```

Run acceptance suites through **Chipyard Generator CI → Run workflow** in GitHub Actions. Pull requests and pushes to `main` run the faster resolver, workspace, and source-selection checks. [Coverage and pending tests](tests/acceptance/README.md)

For changes to the generated workspace layout, follow [Add a workspace migration](docs/workspace-migrations.md).

## Advanced reference

### Manual setup and sbt tasks

To stage Presolve without guided setup, run `sbt publishLocal cli/stage` in this checkout and add `cli/target/stage` to `PATH`. Keep the launcher and its `lib/` directory together. A manually created workspace must enable `ChipyardPlugin` in `build.sbt` and add `addSbtPlugin("org.eecs-ntnu" % "sbt-chipyard-generator" % "<version>")` to `project/plugins.sbt`, using `presolve --version` for the version.

Use the sbt tasks directly when needed:

```sh
sbt hardwareResolve
sbt 'hardwareElaborate baseline'
sbt 'hardwareBuildSimulator baseline'
sbt "hardwareSimulate baseline \"$PAYLOAD\""
```

Set `CHIPYARD_TOOLCHAIN_PREFIX` or the sbt setting `hardwareChipyardToolchain` to a compatible toolchain directory. The build writes plans and outputs under `target/hardware/`; each build and simulation has a `run.json` manifest. Git sources default to `$XDG_CACHE_HOME/hardware-generators` or `~/.cache/hardware-generators`. Use `hardwareCacheDirectory` to change the cache or `hardwareOffline := true` to require prefetched sources. Local source fingerprints include contents and executable bits; Git metadata and standard sbt output directories are ignored.

### Container image and releases

For direct Docker or Podman commands, storage options, and persistent toolchain setup, see [Run Presolve directly in a container](docs/runtime-container.md). Guided setup and `install.sh --container` handle these details for normal use.

To publish a release, update the version in `build.sbt` on `main`, then run **Actions → Release Presolve → Run workflow**. After full CI, the workflow creates a draft tagged `v<version>` with an archive and matching `presolve-dev` and `presolve-runtime` Linux amd64 images. Review the draft and publish it; set package visibility to public if anonymous pulls are needed. To package locally, run `sbt cli/dist` with `tar` on `PATH`. [GitHub Packages visibility](https://docs.github.com/en/packages/learn-github-packages/configuring-a-packages-access-control-and-visibility)

### Cluster and troubleshooting

On a cluster with Remote SSH and Podman, set VS Code's remote `dev.containers.dockerPath` to the absolute path of [`containers/podman`](containers/podman). The wrapper uses node-local temporary storage and Podman's `keep-id` mapping. Put Podman image storage on node-local storage when the home directory is on Lustre. [VS Code Podman settings](https://code.visualstudio.com/remote/advancedcontainers/docker-options#podman) · [Podman storage](https://docs.podman.io/en/stable/markdown/podman.1.html#note-unsupported-file-systems-in-rootless-mode)

If VS Code reports `crun: container ... does not exist` with a missing `/tmp` status file, the configured wrapper removes that stale devcontainer during VS Code's first probe so it can be recreated. Without the wrapper, find the affected container with `podman ps -a`, remove that container with `podman rm --force <container-id>`, and reopen the workspace. If this recurs across cluster nodes, keep the VS Code session and Podman service on one node.

Keep workspace, build, toolchain, and cache paths free of spaces and shell metacharacters for Chipyard's Make flow. On shared file-count quotas, put sbt's `target` on node-local scratch. If `presolve` is unavailable after setup, source the absolute `presolve-env.sh` path printed by setup. If a pinned toolchain checkout has an incomplete `.conda-env`, rerun setup and choose its repair option.
