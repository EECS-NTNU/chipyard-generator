package chipyard.generator.cli.migrations

import java.io.IOException
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path, StandardCopyOption}
import chipyard.generator.cli.{MigrationConflicts, MigrationJournal, ToolCompatibility, WorkspaceMigrationStep, WorkspaceTemplate}
import scala.io.Source
import scala.meta._

/** Moves workshop metadata and updates declarations for the first Truss release. */
private[cli] object TrussMigration013 extends WorkspaceMigrationStep {
  val fromVersion = "0.1.2"
  val toVersion = "0.1.3"

  private val directories = Vector(".presolve/migrations")
  private val marker = ToolCompatibility.marker
  private val editorFiles = Vector(".vscode/tasks.json", ".vscode/launch.json", ".devcontainer/devcontainer.json")
  private val managedFiles = (editorFiles ++ Vector("build.sbt", "project/plugins.sbt", ".gitignore", marker)).toSet

  private def template(version: String, name: String): String = {
    val source = Source.fromResource(s"workspace/migrations/$version/$name")(scala.io.Codec.UTF8)
    try source.mkString
    finally source.close()
  }

  private def snapshot(workshop: Path): MigrationJournal.Snapshot =
    MigrationJournal.load(workshop, toVersion, managedFiles, directories, marker)

  private def moveMetadata(workshop: Path, destination: String): Unit = {
    val active = ToolCompatibility.metadata(workshop)
    val target = workshop.resolve(destination)
    if (active != target) Files.move(active, target, StandardCopyOption.ATOMIC_MOVE)
  }

  private def renameMember(build: String): String = {
    implicit val dialect: Dialect = dialects.Sbt1
    val tokens = build.tokenize.toEither.fold(
      error => throw new IOException(s"Could not read build.sbt to update Member declarations: ${error.toString}"),
      identity)
    tokens.reverseIterator.foldLeft(build) {
      case (updated, token: Token.Ident) if token.value == "Generator" =>
        val name = if (token.text.startsWith("`")) "`Member`" else "Member"
        updated.substring(0, token.start) + name + updated.substring(token.end)
      case (updated, _) => updated
    }
  }

  def up(workshop: Path): Vector[String] = {
    val move = () => moveMetadata(workshop, ToolCompatibility.metadataDirectory)
    if (MigrationJournal.exists(workshop, toVersion)) {
      MigrationJournal.resume(workshop, snapshot(workshop), move)
      return Vector(s"Finished updating workshop layout to $toVersion")
    }

    val legacyMarker = workshop.resolve(ToolCompatibility.legacyMarker)
    val previousMarker = MigrationJournal.read(legacyMarker)
    if (!previousMarker.exists(bytes => new String(bytes, UTF_8).trim == fromVersion))
      throw new IOException(s"Expected workshop layout $fromVersion at $legacyMarker.")

    val changes = Vector.newBuilder[MigrationJournal.FileChange]
    val messages = Vector.newBuilder[String]
    def update(relative: String)(transform: String => String): Unit = {
      val before = MigrationJournal.read(workshop.resolve(relative))
      val original = before.fold("")(bytes => new String(bytes, UTF_8))
      val updated = transform(original)
      if (updated != original) {
        changes += MigrationJournal.FileChange(relative, before, updated.getBytes(UTF_8))
        messages += s"Updated $relative"
      }
    }

    update("build.sbt")(renameMember)
    val pluginDeclaration =
      """(?m)^([ \t]*addSbtPlugin\s*\(\s*"org\.eecs-ntnu"\s*%\s*"sbt-chipyard-generator"\s*%\s*")[^"\r\n]+(")""".r
    update("project/plugins.sbt") { original =>
      pluginDeclaration.replaceAllIn(original, matched =>
        java.util.regex.Matcher.quoteReplacement(matched.group(1) + WorkspaceTemplate.pluginVersion + matched.group(2)))
    }

    update(".gitignore") { original =>
      val renamed = original.replaceAll("(?m)^(/?)\\.presolve/local/(?=[ \\t]*\\r?$)", "$1.truss/local/")
      if (renamed.linesIterator.exists(line => Set("/.truss/local/", ".truss/local/")(line.trim))) renamed
      else renamed + (if (renamed.isEmpty || renamed.endsWith("\n")) "" else "\n") + "/.truss/local/\n"
    }

    editorFiles.foreach { relative =>
      val name = relative.split('/').last
      update(relative) { original =>
        val oldTemplate = template(fromVersion, name)
        val current = if (name == "devcontainer.json") {
          val image = """"ghcr\.io/eecs-ntnu/chipyard-generator/presolve-dev:v[^"\r\n]+"""".r
          image.replaceFirstIn(original, "\"@PRESOLVE_DEV_IMAGE@\"")
        } else original
        if (current == oldTemplate) {
          template(toVersion, name).replace("@TRUSS_DEV_IMAGE@",
            s"ghcr.io/eecs-ntnu/chipyard-generator/truss-dev:v${WorkspaceTemplate.pluginVersion.replace('+', '_')}")
        } else {
          if (original.toLowerCase(java.util.Locale.ROOT).contains("presolve"))
            messages += s"Kept customized $relative. Update its Presolve references to Truss."
          original
        }
      }
    }

    changes += MigrationJournal.FileChange(marker, previousMarker, s"$toVersion\n".getBytes(UTF_8))
    MigrationJournal.applyChanges(workshop, toVersion, directories, changes.result(), move)
    messages += s"Moved .presolve to .truss and updated workshop layout to $toVersion"
    messages.result()
  }

  def down(workshop: Path): Vector[String] = {
    val saved = snapshot(workshop)
    val conflicts = MigrationJournal.conflicts(workshop, saved)
    val resolutions = MigrationConflicts.resolve(workshop, toVersion, conflicts)
    MigrationJournal.restore(workshop, toVersion, saved, conflicts, resolutions,
      () => moveMetadata(workshop, ToolCompatibility.legacyDirectory))
    Vector(s"Restored .presolve and workshop layout $fromVersion")
  }
}
