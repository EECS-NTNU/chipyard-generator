package chipyard.generator.cli

import java.io.IOException
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{FileAlreadyExistsException, Files, Path}
import java.util.{Locale, Properties}
import scala.collection.mutable.ArrayBuffer
import scala.io.Source
import scala.util.control.NonFatal

private object WorkspaceTemplate {
  private lazy val chipyardCommit = {
    val revision = Source.fromResource("chipyard-revision")
    try revision.mkString.trim
    finally revision.close()
  }

  private lazy val buildMetadata = {
    val properties = new Properties()
    val stream = getClass.getResourceAsStream("/presolve.properties")
    try properties.load(stream)
    finally stream.close()
    properties
  }

  lazy val pluginVersion: String = buildMetadata.getProperty("version")

  private def editorTemplate(name: String): String = {
    val source = Source.fromResource(s"workspace/$name")(scala.io.Codec.UTF8)
    try source.mkString
    finally source.close()
  }

  /** Creates a workspace in a new directory and removes its generated files if scaffolding fails. */
  def create(workspace: Path): Unit = {
    val name = Option(workspace.getFileName).map(_.toString).getOrElse("")
    if (!name.matches("[A-Za-z0-9][A-Za-z0-9_-]*"))
      throw new IllegalArgumentException("Use a project directory name starting with a letter or digit and containing only letters, digits, hyphens or underscores.")

    val packageName = "workspace_" + name.toLowerCase(Locale.ROOT).replace('-', '_')
    val organization = buildMetadata.getProperty("organization")
    val plugin = buildMetadata.getProperty("plugin")
    val sbtVersion = buildMetadata.getProperty("sbt")
    val devImage = s"ghcr.io/eecs-ntnu/chipyard-generator/presolve-dev:v${pluginVersion.replace('+', '_')}"
    val directories = Vector(
      "project", "src", "src/main", "src/main/scala", s"src/main/scala/$packageName",
      "src/test", "src/test/scala", s"src/test/scala/$packageName",
      "integrations", "config", "config/baseline", ".devcontainer", ".vscode", ".presolve"
    )
    val files = Vector[(String, String)](
      ".devcontainer/devcontainer.json" -> editorTemplate("devcontainer.json").replace("@PRESOLVE_DEV_IMAGE@", devImage),
      ".vscode/tasks.json" -> editorTemplate("tasks.json"),
      ".vscode/launch.json" -> editorTemplate("launch.json"),
      "build.sbt" ->
        s"""enablePlugins(ChipyardPlugin)
           |
           |name := "$name"
           |version := "0.1.0"
           |chipyardVersion := "$chipyardCommit"
           |hardwareDependencies := Seq.empty
           |""".stripMargin,
      "project/build.properties" -> s"sbt.version=$sbtVersion\n",
      "project/plugins.sbt" -> (s"""addSbtPlugin("$organization" % "$plugin" % "$pluginVersion")""" + "\n"),
      ToolCompatibility.marker -> s"${ToolCompatibility.toolVersion}\n",
      s"src/main/scala/$packageName/Module.scala" ->
        s"""package $packageName
           |
           |import chisel3._
           |
           |final case class ModuleParams(width: Int = 8)
           |
           |object Module {
           |  def create(params: ModuleParams = ModuleParams()): Module = new Module(params)
           |}
           |
           |class Module(params: ModuleParams = ModuleParams()) extends chisel3.Module {
           |  val io = IO(new Bundle {
           |    val in = Input(UInt(params.width.W))
           |    val out = Output(UInt(params.width.W))
           |  })
           |
           |  io.out := RegNext(io.in, 0.U)
           |}
           |""".stripMargin,
      "config/baseline/System.scala" ->
        s"""package $packageName
           |
           |class System extends chipyard.RocketConfig
           |""".stripMargin,
      ".gitignore" -> "/target/\n/project/target/\n/project/project/\n/.bsp/\n/.bloop/\n/.metals/\n",
      "README.md" ->
        s"""# $name
           |
           |Install Presolve and its matching sbt plugin using the release installer or the tool checkout's setup script.
           |Presolve looks for the pinned Chipyard toolchain in its local share directory.
           |Use `CHIPYARD_TOOLCHAIN_PREFIX` to select a toolchain installed elsewhere.
           |
           |```sh
           |presolve experiments
           |presolve resolve
           |presolve verify
           |presolve standalone
           |presolve build baseline
           |presolve run baseline ./program.elf
           |```
           |
           |Use a RISC-V ELF for simulation. Commit the `hardware.lock` produced by `presolve resolve`.
           |Add project-wide dependencies in `build.sbt` and add experiments under `config/<name>/System.scala`.
           |The baseline elaborates stock Rocket. The starter `Module.scala` is available for custom experiments.
           |
           |## Build, run, and debug in VS Code
           |
           |Install the Dev Containers extension and choose **Dev Containers: Reopen in Container** on an x86-64 container host.
           |The image includes Presolve, the matching sbt plugin, the pinned Chipyard toolchain, Conda, and GDB.
           |For target software, open `presolve software shell`. Run `presolve software setup` first if you need FireMarshal.
           |
           |For a Presolve build from source, build the matching image locally before reopening. Run the following from
           |the Chipyard Generator checkout you used to install Presolve.
           |
           |```sh
           |docker build --target dev -t $devImage .
           |```
           |
           |1. From **Tasks: Run Task**, run **Presolve: Resolve** to create `hardware.lock`.
           |2. Run **Presolve: Build simulator**. The experiment prompt defaults to `baseline`.
           |3. Run **Presolve: Run ELF** and enter the path to a RISC-V ELF inside the container.
           |4. For native simulator debugging, run **Presolve: Build simulator with debug symbols** and copy the
           |   `Verilator simulator` path printed by the task. Start **Presolve: Debug Verilator simulator** in
           |   the Run and Debug view, then enter that path and the ELF path. GDB stops at the simulator entry point.
           |""".stripMargin
    )

    try Files.createDirectory(workspace)
    catch {
      case _: FileAlreadyExistsException => throw new IOException(s"Project directory already exists: $workspace")
    }
    val created = ArrayBuffer(workspace)
    try {
      directories.foreach(relative => created += Files.createDirectory(workspace.resolve(relative)))
      files.foreach { case (relative, content) =>
        val path = Files.createFile(workspace.resolve(relative))
        created += path
        Files.write(path, content.getBytes(UTF_8))
      }
    } catch {
      case NonFatal(error) =>
        created.reverseIterator.foreach { path =>
          try Files.deleteIfExists(path)
          catch { case NonFatal(cleanupError) => error.addSuppressed(cleanupError) }
        }
        throw error
    }
  }
}
