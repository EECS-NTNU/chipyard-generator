package chipyard.generator.cli.migrations

import java.io.IOException
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path}
import java.util.Arrays
import scala.io.Source
import chipyard.generator.cli.{MigrationConflicts, MigrationJournal, ToolCompatibility, WorkspaceMigrationStep}
import MigrationJournal.FileChange

/** Adds workspace profiles when moving from layout 0.1.1 to 0.1.2. */
private[cli] object ProfileMigration012 extends WorkspaceMigrationStep {
  val fromVersion = "0.1.1"
  val toVersion = "0.1.2"
  override val acceptsUnversioned = true

  private val profileNames = Vector("default", "verilator-debug", "fpga", "firesim")
  private val localIgnoreRule = "/.presolve/local/"
  private val directories = Vector(".presolve", ".presolve/profiles", ".presolve/local", ".presolve/migrations")
  private val managedFiles = (profileNames.map(name => s".presolve/profiles/$name.properties") ++
    Vector(".vscode/tasks.json", ".gitignore", ToolCompatibility.legacyMarker)).toSet

  private def template(version: String, name: String): Array[Byte] = {
    val source = Source.fromResource(s"workspace/migrations/$version/$name")(scala.io.Codec.UTF8)
    try source.mkString.getBytes(UTF_8)
    finally source.close()
  }

  def up(workspace: Path): Vector[String] = {
    val recorded = ToolCompatibility.recordedVersion(workspace)
    if (recorded.contains(toVersion)) return Vector.empty
    if (recorded.exists(_ != fromVersion))
      throw new IllegalArgumentException(s"Expected workspace layout $fromVersion before upgrading to $toVersion.")

    val changes = Vector.newBuilder[FileChange]
    val messages = Vector.newBuilder[String]
    profileNames.foreach { name =>
      val relative = s".presolve/profiles/$name.properties"
      if (MigrationJournal.read(workspace.resolve(relative)).isEmpty) {
        changes += FileChange(relative, None, template(toVersion, s"$name.properties"))
        messages += s"Added $relative"
      }
    }

    MigrationJournal.read(workspace.resolve(".vscode/tasks.json")).foreach { current =>
      val generated = template(toVersion, "tasks.json")
      if (Arrays.equals(current, template(fromVersion, "tasks.json"))) {
        changes += FileChange(".vscode/tasks.json", Some(current), generated)
        messages += "Updated .vscode/tasks.json"
      } else if (!Arrays.equals(current, generated)) {
        messages += "Kept customized .vscode/tasks.json; add profile tasks manually if wanted"
      }
    }

    val originalIgnore = MigrationJournal.read(workspace.resolve(".gitignore"))
    val ignoreBytes = originalIgnore.getOrElse(Array.emptyByteArray)
    val ignore = new String(ignoreBytes, UTF_8)
    if (!ignore.split("\\r?\\n").exists(line =>
      line.trim == localIgnoreRule || line.trim == ".presolve/local/")) {
      val separator = if (ignoreBytes.nonEmpty && ignoreBytes.last != '\n'.toByte) "\n" else ""
      changes += FileChange(".gitignore", originalIgnore,
        ignoreBytes ++ (separator + localIgnoreRule + "\n").getBytes(UTF_8))
      messages += "Added .presolve/local/ to .gitignore"
    }

    changes += FileChange(ToolCompatibility.legacyMarker, MigrationJournal.read(workspace.resolve(ToolCompatibility.legacyMarker)),
      s"$toVersion\n".getBytes(UTF_8))
    messages += s"Updated ${ToolCompatibility.legacyMarker} to $toVersion"

    MigrationJournal.applyChanges(workspace, toVersion, directories, changes.result())
    messages.result()
  }

  def down(workspace: Path): Vector[String] = {
    val snapshot = MigrationJournal.load(workspace, toVersion, managedFiles, directories, ToolCompatibility.legacyMarker)
    val local = workspace.resolve(".presolve/local")
    if (snapshot.createdDirectories.contains(".presolve/local") && Files.exists(local) &&
        !MigrationJournal.directoryEmpty(local))
      throw new IOException(s"Cannot downgrade while $local contains local settings. Move them first.")

    val conflicts = MigrationJournal.conflicts(workspace, snapshot)
    val resolutions = MigrationConflicts.resolve(workspace, toVersion, conflicts)
    MigrationJournal.restore(workspace, toVersion, snapshot, conflicts, resolutions)
    Vector(s"Reverted workspace upgrade to ${ToolCompatibility.recordedVersion(workspace).getOrElse("an unversioned layout")}")
  }

  override def restoredVersion(workspace: Path): Option[String] =
    MigrationJournal.originalVersion(workspace, toVersion, managedFiles, directories, ToolCompatibility.legacyMarker)
}
