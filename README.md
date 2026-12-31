# Truss

Truss is an sbt plugin and CLI for reproducible hardware construction with Chipyard. In a Truss workshop, declare hardware members in `build.sbt` and define a blueprint in `config/<blueprint>/System.scala`. Truss resolves selected members from the versioned dependency inventory and records them in `hardware.lock`. Assembly uses construction tools such as Chipyard, Verilator, FireSim, and Vivado to build the hardware structure described by the blueprint.

## Get started

From this checkout, install Git, sbt, and a JDK (11 or newer), then run the guided setup:

```sh
bash cli/setup.sh
source cli/target/truss-env.sh
truss --version
```

Setup publishes the plugin locally, stages the launcher, and offers to create your first workshop. On Linux x86-64, choose an existing Chipyard toolchain, install one with Conda, or use Docker. On macOS, start Docker Desktop and choose Docker (`d`); the pinned native toolchain is Linux only. Docker setup uses a Linux amd64 image, so Apple Silicon builds run under emulation. New Bash and Zsh terminals activate Truss automatically; use the absolute activation command printed by setup elsewhere.

If setup already created a workshop, change into it and skip `create-workshop` below. Otherwise, change to the parent directory where you want the workshop, then run:

```sh
truss create-workshop my-accelerator
cd my-accelerator
```

For Docker, run `truss toolchain setup` once now to install the pinned Chipyard checkout and toolchain. Truss stores the toolchain, cache, and workshop build outputs in Docker volumes on macOS and Linux, so build intermediates use the container's filesystem rules. Project sources and `hardware.lock` remain on the host. Set `TRUSS_CONTAINER_STORAGE=bind` to use host directories for all of these instead. For native builds, setup selects or installs the toolchain.

```sh
truss resolve
truss build baseline
truss run baseline ./program.elf
```

The scaffold includes a starter Chisel module and a stock Rocket blueprint named `baseline`. Put a compatible RISC-V ELF, such as `program.elf`, inside the workshop before running it. Commit the `hardware.lock` created by `resolve`. [Build a program](docs/target-software.md) · [Workshop layout](docs/truss-workshop.md)

| Command | Purpose |
| --- | --- |
| `truss blueprints` | List the workshop’s blueprints. |
| `truss resolve` / `truss verify` | Update the dependency lock / check it without changing it. |
| `truss compile baseline` | Generate RTL without building a simulator. |
| `truss build baseline` | Elaborate and build a simulator. |
| `truss run baseline ./program.elf` | Run an ELF on the latest matching successful build. |

After changing hardware sources or dependency declarations, run `truss resolve` again, then rebuild. `truss build` prints the build directory and simulator path. Use `truss run baseline ./program.elf --build <build-dir>` to select an earlier successful build.

### Install a release instead

If you have a Truss release archive, install it without checking out this repository. Install a JDK (11 or newer) first; workshop commands also use Git and sbt.

```sh
archive='/path/to/truss-<version>.tar.gz'
tar -xzf "$archive"
cd "$(basename "$archive" .tar.gz)"
./install.sh
export PATH="$HOME/.local/bin:$PATH"
truss --help
```

On macOS or Linux, use `./install.sh --container` to pull the matching Docker runtime image. Then run `truss toolchain setup` once before hardware builds. Without `--container`, configure the [pinned Chipyard toolchain](reference/chipyard-rocket/README.md) separately. The installer puts the launcher in `~/.local/bin` and the sbt artifacts in `~/.ivy2/local`; use `--ivy-home DIRECTORY` for a custom Ivy home. Run `./uninstall.sh` from the extracted archive to remove the release.

## Build your hardware

### Declare members and blueprints

Edit the scaffold's `build.sbt` to select hardware sources. For example, add BOOM and a local module:

```scala
hardwareDependencies := Seq(
  Member.chipyard("boom"),
  Member.local("custom-cache", baseDirectory.value / "cache-generator")
)
```

The scaffold pins `chipyardVersion`. Keep that pin for reproducible Chipyard blueprints; leave it unset for a platform-independent workshop. Run `truss resolve` after changing selections and commit the updated lockfile. `Member.git(name, url, ref, alias = "...")` adds an independent Git source; use a full 40-character commit ID. Distinct aliases allow different revisions of the same member. Use `.requires(otherMember)` for explicit dependency edges.

Place reusable Scala and Chisel sources in `src/main/scala/`. Each `config/<blueprint>/System.scala` defines a top-level `System` class in a named package to configure a Chipyard system. Blueprints share the resolved graph and lockfile but build separately. For details on the directory layout and blueprint imports, see [The Truss Workshop](docs/truss-workshop.md).

### Standalone members and joints

To elaborate a module independently, define one public `object Module` in `src/main/scala/**/Module.scala`, in a named package, with a `create()` factory that constructs a fresh Chisel module. Run `truss standalone` to write SystemVerilog under the generated run's `rtl/` directory. [Parameterized module example](fixtures/select/src/main/scala/selectfixture/Module.scala)

Put optional joints, such as interfaces or adapters, in `integrations/<unit>/src/main/scala` and resources in `integrations/<unit>/src/main/resources`. Their package begins with the owning `Module.scala` package followed by `.integrations.<unit>`. A named import such as `import myworkspace.integrations.uart.Adapter` selects that unit for a blueprint; a wildcard import alone does not. The build's `run.json` records selected sources. [Fixture authoring guide](docs/fixtures.md)

## Workshop profiles

`truss create-workshop` includes `default`, `verilator-debug`, `fpga`, `firesim`, `firesim-u250`, and `firesim-v80` profiles. The CLI and generated VS Code tasks share the same profiles.

Run `truss upgrade-workshop` from an existing Presolve workshop. Layout `0.1.3` moves `.presolve` to `.truss`, carrying over shared profiles, local settings, and prior migration journals. It renames `Generator` identifiers in `build.sbt` to `Member`, updates the standard sbt plugin declaration, and refreshes recognized VS Code and dev container files. Update Presolve references in customized scripts and settings, including any dependency declarations kept outside `build.sbt`. Keep `.truss/migrations/` so `truss downgrade-workshop` can restore the previous layout and dependency declarations.

Upgrade applies every migration newer than the workshop marker. Pass a layout version, such as `truss upgrade-workshop 0.1.2`, to stop there. `truss downgrade-workshop` reverses one step; `truss downgrade-workshop 0.1.2` reverses newer steps and keeps layout `0.1.2`. Use `unversioned` as the downgrade target only when the workshop originally had no marker.

If a file changed after upgrade, downgrade shows the current file and the journal's target and upgraded versions. Choose to keep the current file, restore the target, edit a merge copy, or abort. For the layout marker, choose to restore the target or abort so the marker stays consistent with the layout. The edit choice uses `VISUAL`, then `EDITOR`, then `vi`. Truss collects all choices before changing workshop files. With no input available, it stops and leaves the journal in place.

```sh
truss --profile verilator-debug build baseline
truss --profile verilator-debug run baseline ./program.elf
truss --profile fpga build-fpga
truss --profile firesim build
truss --profile firesim run ./workload.json
```

For a named profile, Truss loads these UTF-8 properties files in order, with the last value for each key taking precedence.

1. `.truss/profiles/default.properties`
2. `.truss/local/default.properties`
3. `.truss/profiles/<name>.properties`
4. `.truss/local/<name>.properties`

Truss loads only the first two files for the default profile. A workshop with no profile files can still use the default. Commit shared profiles and place host paths and licenses in the ignored `.truss/local/` directory. Values in `env.NAME` apply across phases. Use `elaborate.env.NAME`, `build.env.NAME`, and `run.env.NAME` to set phase-specific values. The build phase also inherits elaboration settings, with build values taking precedence. Set `elaborate.jobs` and `build.jobs` for parallelism, and `run.randomSeed` and `run.timeoutCycles` for Verilator. The simulator lookup accounts for the configured build environment, so profiles that differ only in run settings can use the same simulator. Profiles apply to Truss CLI invocations. Direct sbt tasks continue to use their sbt settings and ambient environment.

Workshop creation looks for a writable Chipyard checkout at the pinned revision through `CHIPYARD_TOOLCHAIN_PREFIX` and the default Truss install location. When it finds one, it writes `fpga.checkout` and `firesim.checkout` to the corresponding ignored profiles under `.truss/local/`. Edit those files to use a different checkout. Relative profile paths resolve from the workshop root.

- For native FPGA builds, set `fpga.board` to the Chipyard board. The default `vcu118` uses Vivado. Set `vivado.settings` to its setup script or `vivado.executable` to its executable if needed. The `datastorm` board uses `quartus_sh` from the build environment. Set `fpga.config` and `fpga.configPackage` to select a board-compatible configuration available to the checkout.
- Use `bash cli/setup.sh --include-firesim` to prepare FireSim in the pinned native Chipyard checkout during setup. Build and run also prepare it on first use. `firesim.checkout` selects a checkout and `firesim.manager` can point to an existing standalone manager. The bundled `firesim` profile uses `backend=firesim` to select FireSim for `build` and `run`.

### Run FireSim on Idun

| Truss profile | FireSim platform | Prebuilt Rocket hardware config | Workshop YAML directory |
| --- | --- | --- | --- |
| `firesim-u250` | `xilinx_alveo_u250` | `alveo_u250_firesim_rocket_singlecore_no_nic` | `config/firesim/u250/` |
| `firesim-v80` | `xilinx_alveo_v80` | `xilinx_alveo_v80_firesim_rocket_singlecore_no_nic` | `config/firesim/v80/` |

1. Use a Slurm allocation on a FireSim-prepared node with the selected board. Configure the manager's SSH access to the build and run hosts. The U250 needs FireSim's XDMA module for the running kernel. The V80 build host needs Vivado 2025.1 on its non-interactive `PATH`. [Idun U250 smoke test](tests/acceptance/README.md#idun-firesim-smoke-test)
2. For a fresh manager, source `sourceme-manager.sh` from `<chipyard>/sims/firesim` and run `firesim managerinit --platform <platform>` to generate the sample YAML for that board. Point the runtime config at the allocated host, its FPGA database, and a writable simulation directory. Use `firesim enumeratefpgas` with that runtime config during provisioning. Set `default_hw_config` to the matching hardware config in the table to use the prebuilt image. Chipyard provides the hardware database and build recipes in `sims/firesim-staging/sample_config_hwdb.yaml` and `sims/firesim-staging/sample_config_build_recipes.yaml`.
3. Place the selected YAML files under the board's workshop directory using the filenames in its profile. Alternatively, set `firesim.buildConfig`, `firesim.buildRecipes`, `firesim.runtimeConfig`, and `firesim.hwdb` in `.truss/local/<profile>.properties` to point to the files you already use. Set `firesim.manager` or `firesim.checkout` there if that board needs a specific installation. The board profiles can share a manager or use separate managers. In an existing workshop, copy the [U250 profile](cli/src/main/resources/workspace/firesim-u250.properties) and [V80 profile](cli/src/main/resources/workspace/firesim-v80.properties) to `.truss/profiles/`.
4. Build and install a workload for FireSim with FireMarshal, then pass the installed manager workload JSON to the selected profile. FireSim looks for the boot binary and disk image under that manager's `deploy/workloads/<benchmark_name>/`. Truss prints the collected UART log path. Set `firesim.passMarker` to require an expected UART message. [Target software guide](docs/target-software.md)

```sh
truss --profile firesim-u250 run ./workload.json
truss --profile firesim-v80 run ./workload.json
```

Check the hosts before you start with `check-fpga`. It connects over SSH with FireSim's `~/firesim.pem` key when present, and changes nothing on the hosts.

```sh
truss --profile firesim-u250 check-fpga
truss --profile firesim-v80 check-fpga
```

The command reads the board type and hosts from the profile's runtime and build YAML. On run hosts it checks the visible cards, the FPGA database, the FireSim scripts in `/usr/local/bin`, Vivado, and the U250's XDMA module for the running kernel. On build hosts it checks the Vivado version. `run` and `build` do the same checks first and stop on a failure that FireSim could not recover from. Warnings, and hosts that Truss cannot reach, do not stop them. Set `firesim.hostCheck=off` in the profile to skip the automatic checks. Other boards and run farm types are not checked.

To build a bitstream, select a recipe for that board in its build YAML and run `truss --profile <profile> build`. FireSim writes a hardware database entry under its `deploy/built-hwdb-entries/`. Point the profile's `firesim.hwdb` at that entry to run the workload with your image.

Attach executable scripts with `hooks.<command>.pre`, `hooks.<command>.post`, and `hooks.<command>.replace` for `compile`, `standalone`, `build`, `run`, `build-fpga`, or `build-firesim`. Scripts run from the workshop root with the selected phase environment and receive the original command arguments. `TRUSS_INVOCATION_DIR` gives the caller's original directory for resolving relative arguments. Scripts can also read `TRUSS_WORKSHOP`, `TRUSS_PROFILE`, and `TRUSS_COMMAND`. File and external state changes persist between scripts. Define environment shared across processes with the profile's `env` settings. A failed pre script stops execution. The post script runs after the built-in command or replacement returns and receives `TRUSS_EXIT_STATUS`. Its exit status is used if the main command succeeded.

## Guides

- [Replace a BOOM branch target buffer](docs/truss-btb.md) builds and compares stock and custom systems.
- [Write a hardware fixture](docs/fixtures.md) covers baselines, adapters, and checks.
- [Build target software](docs/target-software.md) covers Linux images, applications, and bare-metal programs.
- [Use the Rocket reference build](reference/chipyard-rocket/README.md) covers the pinned toolchain.

## Develop this repository

Open this checkout in VS Code and run **Dev Containers: Reopen in Container**. On Linux x86-64, the development image provides Truss, the pinned toolchain, JDK 17, sbt, Git, and Scala Metals. Run `truss --help` in the integrated terminal. Rebuild the container after image changes.

For a local resolver check with Git, JDK 11+, and sbt:

```sh
sbt 'resolver/Test/runMain chipyard.generator.ResolverChecks'
```

Run acceptance suites through **Truss CI → Run workflow** in GitHub Actions. Pull requests and pushes to `main` run the faster resolver, workshop, and source-selection checks. [Coverage and pending tests](tests/acceptance/README.md)

For changes to the generated workshop layout, follow [Add a workshop migration](docs/workspace-migrations.md).

## Advanced reference

### Manual setup and sbt tasks

To stage Truss without guided setup, run `sbt publishLocal cli/stage` in this checkout and add `cli/target/stage` to `PATH`. Keep the launcher and its `lib/` directory together. A manually created workshop must enable `ChipyardPlugin` in `build.sbt` and add `addSbtPlugin("org.eecs-ntnu" % "sbt-chipyard-generator" % "<version>")` to `project/plugins.sbt`, using `truss --version` for the version.

Use the sbt tasks directly when needed:

```sh
sbt hardwareResolve
sbt 'hardwareElaborate baseline'
sbt 'hardwareBuildSimulator baseline'
sbt "hardwareSimulate baseline \"$PAYLOAD\""
```

Set `CHIPYARD_TOOLCHAIN_PREFIX` or the sbt setting `hardwareChipyardToolchain` to a compatible toolchain directory. The build writes plans and outputs under `target/hardware/`; each build and simulation has a `run.json` manifest. Git sources default to `$XDG_CACHE_HOME/hardware-generators` or `~/.cache/hardware-generators`. Use `hardwareCacheDirectory` to change the cache or `hardwareOffline := true` to require prefetched sources. Local source fingerprints include contents and executable bits; Git metadata and standard sbt output directories are ignored.

### Container image and releases

For direct Docker or Podman commands, storage options, and persistent toolchain setup, see [Run Truss directly in a container](docs/runtime-container.md). Guided setup and `install.sh --container` handle these details for normal use.

To publish a release, update the version in `build.sbt` on `main`, then run **Actions → Release Truss → Run workflow**. After full CI, the workflow creates a draft tagged `v<version>` with an archive and matching `truss-dev` and `truss-runtime` Linux amd64 images. Review the draft and publish it; set package visibility to public if anonymous pulls are needed. To package locally, run `sbt cli/dist` with `tar` on `PATH`. [GitHub Packages visibility](https://docs.github.com/en/packages/learn-github-packages/configuring-a-packages-access-control-and-visibility)

### Cluster and troubleshooting

On a cluster with Remote SSH and Podman, set VS Code's remote `dev.containers.dockerPath` to the absolute path of [`containers/podman`](containers/podman). The wrapper uses node-local temporary storage and Podman's `keep-id` mapping. Put Podman image storage on node-local storage when the home directory is on Lustre. [VS Code Podman settings](https://code.visualstudio.com/remote/advancedcontainers/docker-options#podman) · [Podman storage](https://docs.podman.io/en/stable/markdown/podman.1.html#note-unsupported-file-systems-in-rootless-mode)

If VS Code reports `crun: container ... does not exist` with a missing `/tmp` status file, the configured wrapper removes that stale devcontainer during VS Code's first probe so it can be recreated. Without the wrapper, find the affected container with `podman ps -a`, remove that container with `podman rm --force <container-id>`, and reopen the workspace. If this recurs across cluster nodes, keep the VS Code session and Podman service on one node.

Keep workshop, build, toolchain, and cache paths free of spaces and shell metacharacters for Chipyard's Make flow. On shared file-count quotas, put sbt's `target` on node-local scratch. If `truss` is unavailable after setup, source the absolute `truss-env.sh` path printed by setup. If a pinned toolchain checkout has an incomplete `.conda-env`, rerun setup and choose its repair option.
