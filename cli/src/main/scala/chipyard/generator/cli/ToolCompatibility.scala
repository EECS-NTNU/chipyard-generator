package chipyard.generator.cli

import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path}

private object ToolCompatibility {
  // Change this only when a release requires existing workspaces to be lifted.
  val toolVersion = "0.1.1"
  val marker = ".presolve/tool-version"

  def warning(workspace: Path): Option[String] = {
    val path = workspace.resolve(marker)
    if (!Files.isRegularFile(path))
      Some(s"Workspace $workspace has no $marker marker; expected toolVersion $toolVersion.")
    else {
      val recorded = new String(Files.readAllBytes(path), UTF_8).trim
      if (recorded == toolVersion) None
      else Some(s"Workspace $workspace has toolVersion '$recorded'; expected $toolVersion.")
    }
  }
}
