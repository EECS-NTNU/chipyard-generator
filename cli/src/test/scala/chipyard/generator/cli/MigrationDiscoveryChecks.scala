package chipyard.generator.cli

import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path}

object MigrationDiscoveryChecks {
  private def version(workspace: Path): Option[String] = ToolCompatibility.recordedVersion(workspace)

  def main(args: Array[String]): Unit = {
    val workspace = Files.createTempDirectory("presolve-migration-discovery-")
    Files.write(workspace.resolve("build.sbt"), "enablePlugins(ChipyardPlugin)\n".getBytes(UTF_8))
    Files.createDirectory(workspace.resolve(".presolve"))
    Files.write(workspace.resolve(ToolCompatibility.marker), "0.1.1\n".getBytes(UTF_8))

    assert(ToolCompatibility.toolVersion == "0.1.3")
    WorkspaceMigration.upgrade(workspace, Some("0.1.2"))
    assert(version(workspace).contains("0.1.2"))
    assert(!Files.exists(MigrationJournal.path(workspace, "0.1.3")))

    WorkspaceMigration.upgrade(workspace)
    assert(version(workspace).contains("0.1.3"))
    assert(Files.exists(MigrationJournal.path(workspace, "0.1.3")))

    WorkspaceMigration.downgrade(workspace, Some("0.1.2"))
    assert(version(workspace).contains("0.1.2"))
    assert(Files.exists(MigrationJournal.path(workspace, "0.1.2")))
    assert(!Files.exists(MigrationJournal.path(workspace, "0.1.3")))

    WorkspaceMigration.downgrade(workspace)
    assert(version(workspace).contains("0.1.1"))
    assert(!Files.exists(MigrationJournal.path(workspace, "0.1.2")))

    WorkspaceMigration.upgrade(workspace)
    assert(version(workspace).contains("0.1.3"))
    WorkspaceMigration.downgrade(workspace, Some("0.1.1"))
    assert(version(workspace).contains("0.1.1"))
    assert(!Files.exists(MigrationJournal.path(workspace, "0.1.2")))
    assert(!Files.exists(MigrationJournal.path(workspace, "0.1.3")))
  }
}
