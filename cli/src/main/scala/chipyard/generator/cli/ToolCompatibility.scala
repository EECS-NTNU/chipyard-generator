package chipyard.generator.cli

import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path}

private[cli] object ToolCompatibility {
  val marker = ".presolve/tool-version"
  def toolVersion: String = WorkspaceMigration.latestVersion

  def recordedVersion(workspace: Path): Option[String] = {
    val path = workspace.resolve(marker)
    if (Files.isRegularFile(path)) Some(new String(Files.readAllBytes(path), UTF_8).trim)
    else None
  }

  def warning(workspace: Path): Option[String] = {
    recordedVersion(workspace) match {
      case Some(recorded) if recorded == toolVersion => None
      case None if WorkspaceMigration.canUpgrade(None) =>
        Some(s"Workspace $workspace has no $marker marker; run presolve upgrade-project.")
      case None => Some(s"Workspace $workspace has no $marker marker; use a compatible Presolve version.")
      case Some(recorded) if WorkspaceMigration.canUpgrade(Some(recorded)) =>
        Some(s"Workspace $workspace has toolVersion '$recorded'; expected $toolVersion. Run presolve upgrade-project.")
      case Some(recorded) =>
        Some(s"Workspace $workspace has toolVersion '$recorded'; expected $toolVersion. Use a compatible Presolve version.")
    }
  }
}
