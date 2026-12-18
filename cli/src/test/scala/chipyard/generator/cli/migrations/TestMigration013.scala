package chipyard.generator.cli.migrations

import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.Path
import chipyard.generator.cli.{MigrationConflicts, MigrationJournal, ToolCompatibility, WorkspaceMigrationStep}
import MigrationJournal.FileChange

/** A test-only step that checks discovery and multi-step CLI ordering. */
private[cli] object TestMigration013 extends WorkspaceMigrationStep {
  val fromVersion = "0.1.2"
  val toVersion = "0.1.3"
  private val directories = Vector(".presolve", ".presolve/migrations")
  private val managedFiles = Set(ToolCompatibility.marker)

  def up(workspace: Path): Vector[String] = {
    val marker = workspace.resolve(ToolCompatibility.marker)
    val before = MigrationJournal.read(marker)
    MigrationJournal.applyChanges(workspace, toVersion, directories,
      Vector(FileChange(ToolCompatibility.marker, before, s"$toVersion\n".getBytes(UTF_8))))
    Vector(s"Updated ${ToolCompatibility.marker} to $toVersion")
  }

  def down(workspace: Path): Vector[String] = {
    val snapshot = MigrationJournal.load(workspace, toVersion, managedFiles, directories, ToolCompatibility.marker)
    val conflicts = MigrationJournal.conflicts(workspace, snapshot)
    MigrationJournal.restore(workspace, toVersion, snapshot, conflicts,
      MigrationConflicts.resolve(workspace, toVersion, conflicts))
    Vector(s"Reverted workspace upgrade to $fromVersion")
  }
}
