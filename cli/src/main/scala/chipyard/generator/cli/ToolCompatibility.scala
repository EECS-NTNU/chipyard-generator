package chipyard.generator.cli

import java.io.IOException
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, LinkOption, Path}

private[cli] object ToolCompatibility {
  val metadataDirectory = ".truss"
  val legacyDirectory = ".presolve"
  val marker = s"$metadataDirectory/tool-version"
  val legacyMarker = s"$legacyDirectory/tool-version"

  def metadata(workshop: Path): Path = {
    val current = workshop.resolve(metadataDirectory)
    val legacy = workshop.resolve(legacyDirectory)
    val hasCurrent = Files.exists(current, LinkOption.NOFOLLOW_LINKS)
    val hasLegacy = Files.exists(legacy, LinkOption.NOFOLLOW_LINKS)
    if (hasCurrent && hasLegacy)
      throw new IOException(s"Both $current and $legacy exist. Keep only the active workshop metadata directory.")
    val active = if (hasLegacy) legacy else current
    if ((hasCurrent || hasLegacy) && !Files.isDirectory(active, LinkOption.NOFOLLOW_LINKS))
      throw new IOException(s"Expected a directory at $active.")
    active
  }

  def toolVersion: String = WorkspaceMigration.latestVersion

  def recordedVersion(workspace: Path): Option[String] = {
    val path = metadata(workspace).resolve("tool-version")
    if (Files.isRegularFile(path)) Some(new String(Files.readAllBytes(path), UTF_8).trim)
    else None
  }

  def warning(workspace: Path): Option[String] = {
    recordedVersion(workspace) match {
      case Some(recorded) if recorded == toolVersion => None
      case None if WorkspaceMigration.canUpgrade(None) =>
        Some(s"Workshop $workspace has no tool-version marker; run truss upgrade-workshop.")
      case None => Some(s"Workshop $workspace has no tool-version marker; use a compatible Truss version.")
      case Some(recorded) if WorkspaceMigration.canUpgrade(Some(recorded)) =>
        Some(s"Workshop $workspace has toolVersion '$recorded'; expected $toolVersion. Run truss upgrade-workshop.")
      case Some(recorded) =>
        Some(s"Workshop $workspace has toolVersion '$recorded'; expected $toolVersion. Use a compatible Truss version.")
    }
  }
}
