# Chipyard acceptance tests

Use **Actions → Chipyard Generator CI → Run workflow** and choose an entry from **Job**. The default `all` runs the resolver and workspace checks plus every acceptance suite. Choose `workspace-checks` for the fast checks or select a suite to run it by itself. The Ubuntu matrix uses the Chipyard source revision pinned by Presolve and the upstream Conda lock that supplies the reference compiler versions. CIRCT's `firtool` executable comes from the release pinned by that Chipyard revision. Matrix jobs run independently and upload their logs and available run manifests.

| Suite | Acceptance checks |
| --- | --- |
| [Rocket reference](rocket-reference.sh) | Run the upstream Rocket simulation with the reference payload. Verify the payload checksum, submodule pins, and toolchain versions. |
| Resolver and workspace checks | Run the resolver assertions and workspace migration checks, including discovered steps, rollback, and conflict choices, then resolve and verify independently copied local and Git workspaces. Compare lockfiles byte for byte, including after offline verification of the Git fixture. |
| [Workspace builds](workspace-builds.sh) | Run the reference payload in an external workspace. Check the local and Git counters in generated RTL before and after removing generated hardware outputs. |
| [Chipyard submodules](chipyard-submodules.sh) | Run stock Rocket with the default submodules, elaborate Gemmini after opting in, and verify submodule stubs and reproducible pins. |
| [Source selection](source-selection.sh) | Build standalone modules and the baseline and selected systems. Check recursive imports, passive integration classes, diagnostics for broken and undeclared adapters, and the baseline RTL, classpath, and lockfile after switching back with warm caches. |
| [Generator aliases](generator-aliases.sh) | Switch between aliased counter revisions and between two pinned BOOM revisions. Elaborate both counter revisions together, check their RTL and manifest, and verify that the graph, lockfile, and cached sources remain intact. |
| [Generator simulation](generator-simulation.sh) | Use the packaged CLI from independent workspaces to simulate a whole generator and a BOOM configuration with a replacement BTB. Check functional markers, effective parameters, and the diagnostic for a host without the replacement hook. |
| [RTL integration](rtl-integration.sh) | Regenerate and simulate RTL from a separately packaged non-Chisel wrapper. Simulate two aliased BOOM revisions together and check that both harts run, expose distinct identities, and produce collision-free RTL. |

The generator simulation suite checks the elaborated counter width and custom BTB dimensions in the build's `run.json`.

Run `sbt cli/stage` and `bash tests/acceptance/bitstream-backends.sh` to check the FPGA and FireSim launchers locally. The test uses temporary Git repositories and stand-ins for the build tools. It exercises FireSim setup, profile-based builds, FPGA programming and workload command ordering, UART collection, and pass marker checking. The mock workload test needs Python 3 with PyYAML.

## Pending interfaces

- FireSim still needs an end-to-end run with the chosen workload and bitstream on Idun's Alveo V80.
- Synthesis needs a public entry point for synthesizing an experiment and reporting the resulting netlist or synthesis report.
