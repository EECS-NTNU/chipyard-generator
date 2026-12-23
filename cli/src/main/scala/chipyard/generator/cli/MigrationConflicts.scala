package chipyard.generator.cli

import java.io.IOException
import java.nio.file.{Files, Path}
import scala.io.StdIn

import MigrationJournal.{Conflict, KeepCurrent, Resolution, UseEdited, UseTarget}

/** Collects conflict choices before a downmigration changes the workspace. */
private[cli] object MigrationConflicts {
  def resolve(workspace: Path, version: String, conflicts: Vector[Conflict]): Map[Int, Resolution] =
    conflicts.map(conflict => conflict.index -> choose(workspace, version, conflict)).toMap

  private def choose(workspace: Path, version: String, conflict: Conflict): Resolution = {
    val change = conflict.change
    val journal = MigrationJournal.path(workspace, version)
    Console.err.println(s"Migration conflict: ${change.relative}")
    Console.err.println(s"  Current: ${if (conflict.current.nonEmpty) change.path(workspace) else "(file absent)"}")
    Console.err.println(s"  Target: ${if (change.before.nonEmpty) journal.resolve(s"${conflict.index}.before") else "(delete file)"}")
    Console.err.println(s"  Upgraded: ${journal.resolve(s"${conflict.index}.after")}")

    val marker = Set(ToolCompatibility.marker, ToolCompatibility.legacyMarker)(change.relative)
    while (true) {
      val choices = if (marker) "[t]arget, [a]bort" else "[k]eep current, [t]arget, [e]dit, [a]bort"
      Console.err.print(s"Choose $choices: ")
      Console.err.flush()
      val response = StdIn.readLine()
      if (response == null)
        throw new IOException(s"Cannot downgrade because files changed after the upgrade: ${change.relative}. No resolution was provided.")
      response.trim.toLowerCase(java.util.Locale.ROOT) match {
        case "k" | "keep" if !marker => return KeepCurrent
        case "t" | "target" => return UseTarget
        case "e" | "edit" if !marker => return edit(workspace, conflict)
        case "a" | "abort" => throw new IOException("Migration conflict resolution cancelled; the workspace was not changed.")
        case _ => Console.err.println("Choose one of the listed options.")
      }
    }
    throw new IllegalStateException("Unreachable conflict choice.")
  }

  private def edit(workspace: Path, conflict: Conflict): Resolution = {
    val merge = Files.createTempFile("truss-migration-", ".merge")
    Files.write(merge, conflict.current.orElse(conflict.change.before).getOrElse(Array.emptyByteArray))
    Console.err.println(s"Editing $merge. Compare it with the current, target, and upgraded paths above.")
    val editor = sys.env.get("VISUAL").filter(_.trim.nonEmpty)
      .orElse(sys.env.get("EDITOR").filter(_.trim.nonEmpty)).getOrElse("vi")
    val status = new ProcessBuilder("sh", "-c", editor + " \"$1\"", "truss-editor", merge.toString)
      .directory(workspace.toFile).inheritIO().start().waitFor()
    if (status != 0)
      throw new IOException(s"Editor exited with status $status. Edited file kept at $merge; the workspace was not changed.")
    val content = Files.readAllBytes(merge)
    Files.delete(merge)
    UseEdited(content)
  }
}
