# Add a workspace migration

Truss records a workspace **layout version** in `.truss/tool-version`. This is separate from the release version in `build.sbt`. Each Scala file in `cli/src/main/scala/chipyard/generator/cli/migrations/` defines one versioned step with `up` and `down` methods. The runner discovers those steps from the compiled package, orders them by version, and derives the current layout version from the newest step. The first step moves an unversioned or `0.1.1` workspace to `0.1.2` by adding profiles under `.presolve`. Layout `0.1.3` moves that directory to `.truss` and updates member declarations and known generated files. Downgrading to `0.1.2` moves the metadata and its journals back.

## Where to make changes

| File | Role |
| --- | --- |
| [`ProfileMigration012.scala`](../cli/src/main/scala/chipyard/generator/cli/migrations/ProfileMigration012.scala) | Defines the `0.1.1` → `0.1.2` step, including its `up` and `down` paths. This directory contains only migration step files. |
| [`TrussMigration013.scala`](../cli/src/main/scala/chipyard/generator/cli/migrations/TrussMigration013.scala) | Defines the `0.1.2` → `0.1.3` step. It moves metadata and journals as one directory and records file edits for rollback. |
| [`WorkspaceMigration.scala`](../cli/src/main/scala/chipyard/generator/cli/WorkspaceMigration.scala) | Discovers steps, checks that they form one version chain, and runs the needed steps in order. |
| [`MigrationJournal.scala`](../cli/src/main/scala/chipyard/generator/cli/MigrationJournal.scala) | Records before and after bytes, checks conflicts, and restores files for an individual step. |
| [`MigrationConflicts.scala`](../cli/src/main/scala/chipyard/generator/cli/MigrationConflicts.scala) | Shows the current, target, and upgraded states and collects keep, restore, edit, or abort choices before rollback. |
| [`ToolCompatibility.scala`](../cli/src/main/scala/chipyard/generator/cli/ToolCompatibility.scala) | Reads the marker and explains mismatches. Its current version comes from the newest discovered step. |
| [`WorkspaceTemplate.scala`](../cli/src/main/scala/chipyard/generator/cli/WorkspaceTemplate.scala) | Creates new workspaces at the current layout and shares generated resources with the migration. |
| [`Truss.scala`](../cli/src/main/scala/chipyard/generator/cli/Truss.scala) | Dispatches `upgrade-workshop` and `downgrade-workshop` from the workspace root. |
| [`workspace/migrations/`](../cli/src/main/resources/workspace/migrations/) | Keeps frozen generated templates for recognizing and updating files from each layout. |
| [`workspace-upgrade.sh`](../tests/acceptance/workspace-upgrade.sh) and [`MigrationDiscoveryChecks.scala`](../cli/src/test/scala/chipyard/generator/cli/MigrationDiscoveryChecks.scala) | Check real upgrade and rollback behavior, package discovery, version ordering, and stopping at a requested layout. CI runs both. |

## Add the next step

1. **Name the source and target layouts.** For example, a new step moves `0.1.3` to `0.1.4`. Add one Scala file under `cli/src/main/scala/chipyard/generator/cli/migrations/` whose object implements `WorkspaceMigrationStep`, declares `fromVersion` and `toVersion`, and defines both `up` and `down`. There is no step registry to edit. The discovered steps must have unique target versions and form a continuous chain. Only the first step may accept an unversioned workspace.
2. **Freeze the step's inputs.** Keep old generated templates and the new content that this step writes under `cli/src/main/resources/workspace/migrations/<version>/`. Read those resources from the migration file so later edits to `WorkspaceTemplate` cannot change an older step. Keep the step's allowed paths and version strings fixed in that file.
3. **Update new workspace creation.** Change `WorkspaceTemplate` so `create-workshop` writes the latest layout. The marker version comes from the newest discovered step; do not add the step to a list or manually update `ToolCompatibility.toolVersion`. Unknown or newer workspace markers must not be rewritten by an older Truss.
4. **Implement `up` as a plan of file changes.** Read the workspace first. Add missing files; replace an existing generated file only when it matches a known old template; leave customized files alone and report them. Do not infer machine-specific checkout paths from Truss's current pin for an older workspace. Use `MigrationJournal.applyChanges` to record exact before and after bytes and created directories under `.truss/migrations/<target-version>/` before writing files. Put `.truss/tool-version` last. Running the step again on its target layout should make no changes.
5. **Implement `down` from that step's journal.** Use `MigrationJournal.load` to validate the journal, apply any step-specific checks, then call `MigrationJournal.conflicts` and `MigrationConflicts.resolve` before `MigrationJournal.restore`. The resolver prints paths to the current file, recorded target, and upgraded version. It collects every choice before any workspace write; an EOF or abort leaves the journal and workspace intact. It opens a merge copy with `VISUAL`, `EDITOR`, or `vi` for the edit choice. The layout marker offers only target or abort so its value remains consistent. `restore` checks that files did not change during prompting, restores unmodified files, and applies the chosen resolutions. Preserve user files in created directories; the `0.1.2` step refuses to remove its local settings directory while it contains files. A migration performed before journaling was added cannot be reversed automatically.
6. **Update user documentation.** Explain the new layout, any files that need manual attention, and that the journal must be kept with the upgraded workspace for rollback on another machine.

`truss upgrade-workshop` applies only steps newer than the workspace marker, through the latest version by default. `truss upgrade-workshop <version>` stops at that layout. `truss downgrade-workshop` reverses one recorded step; `truss downgrade-workshop <version>` reverses newer steps and keeps the named layout. Downgrade uses the newest existing journal to find the step even if the marker was edited. Use `unversioned` as the target only when the original workspace had no marker. Each down step completes separately; if a later step encounters a conflict, the workspace remains at the intermediate layout reached so far.

## Verify the step

Extend `tests/acceptance/workspace-upgrade.sh` with a workspace at the source layout and check its files after upgrade and downgrade. Cover explicit target versions, a missing marker if supported, customized files, an unchanged second upgrade, keep/restore/edit/abort conflict choices, EOF without partial rollback, local settings, an unknown newer marker, and a fresh workspace that cannot be downgraded. Compare restored files byte for byte, including a file without a trailing newline. Add a test-only next step in `cli/src/test/scala/chipyard/generator/cli/migrations/` to check discovery and multi-step ordering. Stage Truss and run the focused checks:

```sh
sbt -batch 'cli/stage'
TRUSS="$PWD/cli/target/stage/truss" \
  bash tests/acceptance/workspace-upgrade.sh "$PWD/cli/src/main/resources/workspace"
sbt -batch 'cli/Test/runMain chipyard.generator.cli.MigrationDiscoveryChecks'
```

The `workspace-checks` CI job also runs this check from the packaged CLI.
