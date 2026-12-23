package chipyard.generator.cli

import java.io.{IOException, StringWriter}
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{FileAlreadyExistsException, Files, Path}
import java.util.{Locale, Properties}
import scala.collection.mutable.ArrayBuffer
import scala.io.Source
import scala.util.control.NonFatal

private object WorkspaceTemplate {
  lazy val chipyardCommit: String = {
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

  private def workspaceResource(name: String): String = {
    val source = Source.fromResource(s"workspace/$name")(scala.io.Codec.UTF8)
    try source.mkString
    finally source.close()
  }

  private val profileNames = Vector("default", "verilator-debug", "fpga", "firesim", "firesim-u250", "firesim-v80")

  def profileFiles: Vector[(String, String)] =
    profileNames.map(name => s".presolve/profiles/$name.properties" -> workspaceResource(s"$name.properties"))

  def generatedTasks: String = workspaceResource("tasks.json")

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
      "integrations", "config", "config/baseline", ".devcontainer", ".vscode", ".presolve", ".presolve/profiles",
      ".presolve/local"
    )
    val files = Vector[(String, String)](
      ".devcontainer/devcontainer.json" -> workspaceResource("devcontainer.json").replace("@PRESOLVE_DEV_IMAGE@", devImage),
      ".vscode/tasks.json" -> generatedTasks,
      ".vscode/launch.json" -> workspaceResource("launch.json")
    ) ++ profileFiles ++ Vector[(String, String)](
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
      ".gitignore" -> "/target/\n/project/target/\n/project/project/\n/.bsp/\n/.bloop/\n/.metals/\n/.presolve/local/\n",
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
           |2. Run **Presolve: Build Verilator** from **Tasks: Run Build Task**. The experiment prompt defaults to `baseline`.
           |3. Run **Presolve: Run ELF** and enter the path to a RISC-V ELF inside the container.
           |4. For native simulator debugging, run **Presolve: Build simulator with debug symbols** and copy the
           |   `Verilator simulator` path printed by the task. Start **Presolve: Debug Verilator simulator** in
           |   the Run and Debug view, then enter that path and the ELF path. GDB stops at the simulator entry point.
           |
           |## Build and run profiles
           |
           |Use `presolve --profile verilator-debug build baseline` or select a profile in the VS Code task.
           |Use the same profile when running an ELF with a simulator built under that profile.
           |Share settings in `.presolve/profiles/<name>.properties` and put host paths or license settings
           |in the ignored `.presolve/local/<name>.properties`. Presolve loads shared default, local default,
           |shared selected profile, then local selected profile, in that order. The default profile works
           |without any overrides.
           |
           |Use `env.NAME` for shared variables and `elaborate.env.NAME`, `build.env.NAME`, or `run.env.NAME`
           |for phase-specific overrides. Builds inherit elaboration variables. Set `elaborate.jobs` and
           |`build.jobs` for parallelism, and `run.randomSeed` and `run.timeoutCycles` for Verilator.
           |
           |Use `hooks.<command>.pre`, `.post`, or `.replace` to attach an executable script to
           |`compile`, `standalone`, `build`, `run`, `build-fpga`, or `build-firesim`.
           |Scripts run from the workspace with the selected environment and receive the command arguments.
           |A failing pre script stops the command. A post script runs after a completed command or
           |replacement and receives `PRESOLVE_EXIT_STATUS`. Use profile variables for environment
           |changes that must carry between processes.
           |
           |### Build FPGA and FireSim bitstreams
           |
           |Run `presolve --profile fpga build-fpga` or `presolve --profile firesim build`
           |from the workspace. The VS Code tasks invoke the same commands on the task host.
           |
           |Workspace creation records a matching writable Chipyard installation in the ignored
           |`.presolve/local/fpga.properties` and `.presolve/local/firesim.properties` files when it
           |finds one through `CHIPYARD_TOOLCHAIN_PREFIX` or the default Presolve install location.
           |You can create or edit these local files to select a different checkout.
           |
           |- Set `fpga.checkout` to a writable Chipyard checkout. The default board, `vcu118`, uses
           |  Vivado. Set `vivado.settings` or `vivado.executable` if needed. The `datastorm` board
           |  uses `quartus_sh` on the build PATH. Use `fpga.config` and `fpga.configPackage` to select
           |  a board-compatible configuration available to the checkout.
           |- Set `firesim.checkout` to a Chipyard checkout, or run from inside Chipyard. The first
           |  build initializes FireSim as needed using the checkout's `env.sh` and setup script.
           |  Later builds reuse that environment. Set `firesim.manager` to override the selection
           |  and use an existing standalone manager.
           |- Configure the FireSim platform, build farm, and recipes in the manager's
           |  `deploy/config_build.yaml` and `deploy/config_build_recipes.yaml`, or set
           |  `firesim.buildConfig` and `firesim.buildRecipes` to select your own files. Templates
           |  are available in `deploy/sample-backup-configs/`. Configure Vivado directly on
           |  remote FireSim build hosts.
           |- Set `firesim.runtimeConfig` and `firesim.hwdb` to select the run farm and hardware
           |  image. Run `presolve --profile firesim run ./workload.json` to program the selected
           |  FPGA and collect the workload's UART log. Set `firesim.passMarker` to require a
           |  specific UART message. Install boot binaries and disk images in the FireSim manager
           |  with FireMarshal before launching the workload.
           |- Select `--profile firesim-u250` or `--profile firesim-v80` to switch Alveo boards.
           |  Each profile points to its own YAML files under `config/firesim/`. Supply the files
           |  for your board or override their paths and the manager in `.presolve/local/<profile>.properties`.
           |""".stripMargin
    ) ++ BitstreamCheckout.managed(chipyardCommit).toVector.flatMap { checkout =>
      Vector("fpga", "firesim").map { backend =>
        val properties = new Properties()
        properties.setProperty(s"$backend.checkout", checkout.toString)
        val writer = new StringWriter()
        properties.store(writer, null)
        s".presolve/local/$backend.properties" -> writer.toString
      }
    }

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
