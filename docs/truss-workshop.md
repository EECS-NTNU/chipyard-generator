# The Truss Workshop

`truss create-workshop <directory>` scaffolds a workshop with a starter Chisel module and a stock Rocket blueprint named `baseline`. A workshop can hold several blueprints, such as a stock BOOM system and a variant with a custom branch target buffer. The blueprints share the workshop's dependency declarations and lockfile. [Truss BTB tutorial](truss-btb.md)

Open the generated workshop in VS Code and choose **Dev Containers: Reopen in Container** on an x86-64 container host. The container provides Truss, sbt, the pinned Chipyard toolchain, Conda, and GDB. The generated README explains how to build the image locally for Truss builds from source and how to use the Resolve, Build, Run, and native Verilator debug configurations.

## Directory layout

| Path | Purpose |
| --- | --- |
| `build.sbt` | Enables `ChipyardPlugin` and declares workshop-wide settings, including `chipyardVersion` and `hardwareDependencies`. |
| `project/build.properties` | Pins the sbt version. |
| `project/plugins.sbt` | Declares the Truss sbt plugin and its version. |
| `.truss/tool-version` | Records the Truss workshop layout version. Workshop commands warn when it is missing or incompatible. `truss upgrade-workshop [version]` applies newer migrations through the requested layout, or all of them by default. `truss downgrade-workshop [version]` restores the requested older layout, or reverses one step by default. Each upgrade records its edits under `.truss/migrations/<version>/` for rollback. |
| `src/main/scala/` | Holds shared Chisel and Scala sources, including the starter `Module.scala`. |
| `src/test/scala/` | Directory scaffolded for Scala tests. |
| `config/<blueprint>/System.scala` | Defines the blueprint's top-level `System` class in a named Scala package. For Chipyard blueprints, `System` extends Chipyard's `Config` directly or through another config. Put blueprint-specific helpers in the same blueprint directory. |
| `integrations/<unit>/src/main/` | Holds joints such as interfaces and adapters under `scala/` and resources under `resources/`. |
| `hardware.lock` | Records the resolved hardware dependency graph. Create or update it with `truss resolve` and commit it. |
| `target/hardware/` | Holds generated build plans, RTL and simulator builds under `builds/`, and simulation results under `runs/`. The scaffold ignores `target/` in Git. |

Truss finds the workshop by looking for the nearest `build.sbt` in the current directory or its parents, then runs sbt in that directory. sbt reads the files in `project/` to load the build. Add hardware source dependencies in the root `build.sbt`, where the plugin reads `hardwareDependencies` to resolve the shared graph. [Declare members and blueprints](../README.md#declare-members-and-blueprints)

Put reusable module code in `src/main/scala/` and use each blueprint's `System.scala` to select and configure the system for that blueprint. Select an optional joint with a named import, such as `import myworkspace.integrations.boom.WithCustomBTB`, from the blueprint or another source included in its build. The package prefix before `.integrations` matches the owning `Module.scala` package. [Standalone members and joints](../README.md#standalone-members-and-joints)
