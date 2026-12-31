package chipyard.generator.cli

import java.io.IOException
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path, Paths, StandardCopyOption}
import java.security.MessageDigest
import scala.collection.JavaConverters._

object Truss {
  private val profiledCommands =
    Set("standalone", "compile", "elaborate", "build", "run", "simulate", "build-fpga", "build-firesim",
      "check-fpga")

  private val usage =
    """Usage: truss [--profile <name>] <command> [arguments]
      |
      |Options
      |  --version                    Show the matching sbt plugin version
      |
      |Commands
      |  create-workshop <directory>   Create a workshop with a Rocket baseline
      |  upgrade-workshop [version]    Apply migrations through a layout version (default: latest)
      |  downgrade-workshop [version]  Restore a layout version (default: one step)
      |  toolchain setup              Install Chipyard into the Docker share directory
      |  blueprints                   List available blueprint names
      |  resolve                      Create or update hardware.lock
      |  verify                       Check hardware.lock
      |  compile <blueprint>        Elaborate a blueprint to RTL (alias: elaborate)
      |  standalone                  Elaborate the workshop member to RTL
      |  build <blueprint>          Build a Verilator simulator
      |  --profile firesim build     Build the configured FireSim image
      |  build-fpga                    Build a bitstream in a configured Chipyard checkout
      |  build-firesim                 Build bitstreams from Chipyard or a configured FireSim manager
      |  --profile <firesim-profile> check-fpga
      |                              Check the U250 or V80 hosts without changing them
      |  software setup              Initialize FireMarshal in the configured Chipyard checkout
      |  software shell              Open Bash with the workspace's Chipyard Conda environment
      |  run <blueprint> <elf> [--build <build-dir>]
      |                              Run an ELF with an existing simulator (alias: simulate)
      |  --profile firesim run <workload.json>
      |                              Program the selected FPGA and run a FireSim workload
      |
      |Workshop commands look for build.sbt in the current directory and its parents.
      |Elaboration, build, and run commands load .truss/profiles/<name>.properties
      |and optional overrides from .truss/local/. The profile defaults to 'default'.
      |Dependency, Verilator, and software commands require sbt on PATH.
      |Install the matching plugin with the release installer or run sbt publishLocal from the tool checkout.
      |Resolve before compiling or running. Truss looks for the pinned Chipyard
      |toolchain under $XDG_DATA_HOME/truss (default: $HOME/.local/share/truss).
      |Use CHIPYARD_TOOLCHAIN_PREFIX or hardwareChipyardToolchain in build.sbt to override it.
      |ELF, workload, and build paths are relative to the invocation directory.
      |""".stripMargin

  private val blueprintName = "[A-Za-z0-9][A-Za-z0-9_-]*"

  def main(args: Array[String]): Unit = {
    val status = try run(args.toList, Paths.get("").toAbsolutePath.normalize())
    catch {
      case error: IllegalArgumentException =>
        Console.err.println(s"truss: ${error.getMessage}")
        2
      case error: IOException =>
        Console.err.println(s"truss: ${error.getMessage}")
        1
    }
    if (status != 0) sys.exit(status)
  }

  private def run(args: List[String], cwd: Path, profileName: Option[String] = None): Int = args match {
    case "--profile" :: name :: command :: rest if profileName.isEmpty && profiledCommands(command) =>
      run(command :: rest, cwd, Some(name))
    case Nil | ("-h" | "--help" | "help") :: Nil =>
      print(usage)
      0
    case "--version" :: Nil =>
      println(WorkspaceTemplate.pluginVersion)
      0
    case "create-workshop" :: directory :: Nil =>
      val workspace = cwd.resolve(directory).normalize()
      WorkspaceTemplate.create(workspace)
      println(s"Created workshop at $workspace")
      println("Run truss resolve from the workshop to generate hardware.lock.")
      0
    case "upgrade-workshop" :: arguments if arguments.size <= 1 =>
      val workspace = workspaceRoot(cwd, warn = false)
      val changes = WorkspaceMigration.upgrade(workspace, arguments.headOption)
      if (changes.isEmpty) println(s"Workshop is up to date: $workspace")
      else changes.foreach(println)
      0
    case "downgrade-workshop" :: arguments if arguments.size <= 1 =>
      val workspace = workspaceRoot(cwd, warn = false)
      val changes = WorkspaceMigration.downgrade(workspace, arguments.headOption)
      if (changes.isEmpty) println(s"Workshop is already at the requested layout: $workspace")
      else changes.foreach(println)
      0
    case "toolchain" :: "setup" :: Nil =>
      Console.err.println("truss: Toolchain setup requires the Docker image selected by setup.sh.")
      2
    case "blueprints" :: Nil =>
      val config = workspaceRoot(cwd).resolve("config")
      if (Files.isDirectory(config)) {
        val entries = Files.list(config)
        try {
          entries.iterator().asScala
            .filter(entry => Files.isRegularFile(entry.resolve("System.scala")))
            .map(_.getFileName.toString)
            .filter(_.matches(blueprintName))
            .toVector.sorted.foreach(println)
        } finally entries.close()
      }
      0
    case "resolve" :: Nil => sbt(workspaceRoot(cwd), "hardwareResolve")
    case "verify" :: Nil => sbt(workspaceRoot(cwd), "hardwareVerify")
    case "standalone" :: Nil =>
      profiled(cwd, profileName, "standalone", "elaborate", Nil) { (profile, environment) =>
        sbt(profile.workspace, "hardwareElaborateStandalone", environment = environment)
      }
    case "software" :: "setup" :: Nil => sbt(workspaceRoot(cwd), "hardwareSoftwareSetup")
    case "software" :: "shell" :: Nil => softwareShell(workspaceRoot(cwd))
    case "setup" :: "firesim" :: Nil => BitstreamBuild.prepareFireSim(cwd, Map.empty)
    case ("compile" | "elaborate") :: name :: Nil =>
      profiled(cwd, profileName, "compile", "elaborate", List(name)) { (profile, environment) =>
        checkBlueprint(profile.workspace, name)
        sbt(profile.workspace, s"hardwareElaborate $name", environment = environment)
      }
    case "build" :: arguments if arguments.size <= 1 =>
      profiled(cwd, profileName, "build", "build", arguments) { (profile, environment) =>
        if (profile.usesFireSim) {
          if (arguments.nonEmpty)
            throw new IllegalArgumentException("FireSim build takes no blueprint argument. Select the recipe in the FireSim build configuration.")
          BitstreamBuild.firesim(cwd, profile, environment)
        } else {
          val name = arguments.headOption.getOrElse(throw new IllegalArgumentException("Usage: truss build <blueprint>"))
          checkBlueprint(profile.workspace, name)
          sbt(profile.workspace, s"hardwareBuildSimulator $name", environment = environment)
        }
      }
    case "build-fpga" :: Nil =>
      profiled(cwd, profileName, "build-fpga", "build", Nil)(BitstreamBuild.fpga)
    case "build-firesim" :: Nil =>
      profiled(cwd, profileName, "build-firesim", "build", Nil) { (profile, environment) =>
        BitstreamBuild.firesim(cwd, profile, environment)
      }
    case "check-fpga" :: Nil =>
      profiled(cwd, profileName, "check-fpga", "run", Nil) { (profile, environment) =>
        BitstreamBuild.checkFpga(cwd, profile, environment)
      }
    case ("run" | "simulate") :: arguments =>
      profiled(cwd, profileName, "run", "run", arguments) { (profile, environment) =>
        if (profile.usesFireSim) arguments match {
          case workload :: Nil => BitstreamBuild.runFireSim(cwd, profile, cwd.resolve(workload).normalize(), environment)
          case _ => throw new IllegalArgumentException("Usage: truss --profile <firesim-profile> run <workload.json>")
        } else arguments match {
          case name :: elf :: Nil => simulate(cwd, profile.workspace, name, elf, None, environment)
          case name :: elf :: "--build" :: directory :: Nil =>
            simulate(cwd, profile.workspace, name, elf, Some(directory), environment)
          case _ => throw new IllegalArgumentException("Usage: truss run <blueprint> <elf> [--build <build-dir>]")
        }
      }
    case _ =>
      Console.err.println("truss: Unknown command or incorrect arguments. See truss --help.")
      2
  }

  private def softwareShell(workspace: Path): Int = {
    val prefixFile = Files.createTempFile("truss-conda-prefix-", ".txt")
    val prefix = try {
      val status = sbt(workspace, s"hardwareSoftwareShellPrefix ${quoteSbtArgument(prefixFile.toString)}",
        Seq("-batch", "-error"))
      if (status != 0) return status
      val path = new String(Files.readAllBytes(prefixFile), UTF_8)
      if (path.isEmpty) throw new IOException("sbt did not return a Chipyard Conda environment.")
      path
    } finally Files.deleteIfExists(prefixFile)

    val startup = Files.createTempFile("truss-software-shell-", ".bash")
    try {
      val script = getClass.getResourceAsStream("/software-shell.bash")
      if (script == null) throw new IOException("The Truss Bash startup script is missing.")
      try Files.copy(script, startup, StandardCopyOption.REPLACE_EXISTING)
      finally script.close()
      val bash = new ProcessBuilder("bash", "--rcfile", startup.toString, "-i")
        .directory(workspace.toFile).inheritIO()
      bash.environment().put("TRUSS_SOFTWARE_PREFIX", prefix)
      bash.start().waitFor()
    } finally Files.deleteIfExists(startup)
  }

  private def simulate(cwd: Path, workspace: Path, name: String, elf: String, build: Option[String],
      environment: Map[String, String]): Int = {
    if (!name.matches(blueprintName))
      throw new IllegalArgumentException(s"Invalid blueprint name '$name'.")
    if (build.isEmpty) checkBlueprint(workspace, name)
    val payload = cwd.resolve(elf).normalize()
    if (!Files.isRegularFile(payload))
      throw new IllegalArgumentException(s"Simulation payload does not exist: $payload")
    val selection = build.fold("")(path => s" --build ${quoteSbtArgument(cwd.resolve(path).normalize().toString)}")
    sbt(workspace, s"hardwareSimulate $name ${quoteSbtArgument(payload.toString)}$selection", environment = environment)
  }

  /** Runs workspace scripts in order. A post script receives the command's exit status even on failure. */
  private def profiled(cwd: Path, name: Option[String], command: String, phase: String, arguments: List[String])
      (builtIn: (WorkspaceProfile, Map[String, String]) => Int): Int = {
    val profile = WorkspaceProfile.load(workspaceRoot(cwd), name.getOrElse("default"),
      Set("build", "run", "build-firesim")(command) && name.contains("firesim") &&
        BitstreamCheckout.enclosingFireSimCheckout(cwd).nonEmpty)
    val environment = profile.environment(phase)
    val provenance = Map("TRUSS_PROFILE" -> profile.name, "TRUSS_COMMAND" -> command,
      "TRUSS_WORKSHOP" -> profile.workspace.toString, "TRUSS_INVOCATION_DIR" -> cwd.toString)

    def script(path: Path, extra: Map[String, String] = Map.empty): Int = try {
      if (!Files.isRegularFile(path) || !Files.isExecutable(path))
        throw new IOException(s"Profile script is missing or not executable: $path")
      start(profile.workspace, path.toString :: arguments, environment ++ provenance ++ extra)
    } catch {
      case error: IOException =>
        Console.err.println(s"truss: ${error.getMessage}")
        1
    }

    val preStatus = profile.hook(command, "pre").fold(0)(path => script(path))
    if (preStatus != 0) return preStatus
    val status = profile.hook(command, "replace").fold {
      val settings = command match {
        case "compile" | "standalone" | "build" if command != "build" || !profile.usesFireSim =>
          val jobs = profile.number(s"$phase.jobs", 1, Int.MaxValue)
            .orElse(profile.number("elaborate.jobs", 1, Int.MaxValue))
          buildEnvironment(profile, phase) ++ jobs.map("TRUSS_BUILD_JOBS" -> _)
        case "run" if !profile.usesFireSim =>
          buildEnvironment(profile, "build") ++
            profile.number("run.randomSeed", 0, Int.MaxValue).map("TRUSS_RUN_RANDOM_SEED" -> _) ++
            profile.number("run.timeoutCycles", 1, Long.MaxValue).map("TRUSS_RUN_TIMEOUT_CYCLES" -> _)
        case _ => Map.empty[String, String]
      }
      builtIn(profile, environment ++ settings + ("TRUSS_PROFILE" -> profile.name))
    }(path => script(path))
    val postStatus = profile.hook(command, "post")
      .fold(0)(path => script(path, Map("TRUSS_EXIT_STATUS" -> status.toString)))
    if (status == 0) postStatus else status
  }

  private def buildEnvironment(profile: WorkspaceProfile, phase: String): Map[String, String] = {
    val entries = profile.environment(phase).toVector.sortBy(_._1)
    if (entries.isEmpty) Map.empty
    else {
      val hash = MessageDigest.getInstance("SHA-256")
      entries.foreach { case (key, value) =>
        hash.update(key.getBytes(UTF_8))
        hash.update(0.toByte)
        hash.update(value.getBytes(UTF_8))
        hash.update(0.toByte)
      }
      Map("TRUSS_BUILD_ENV_FINGERPRINT" -> hash.digest().map(byte => f"${byte & 0xff}%02x").mkString)
    }
  }

  private def workspaceRoot(cwd: Path, warn: Boolean = true): Path = {
    val workspace = Iterator.iterate(cwd)(_.getParent).takeWhile(_ != null)
      .find(directory => Files.isRegularFile(directory.resolve("build.sbt")))
      .getOrElse(throw new IllegalArgumentException(s"No build.sbt found at or above $cwd."))
    if (warn) ToolCompatibility.warning(workspace).foreach(message => Console.err.println(s"truss: warning: $message"))
    workspace
  }

  private def checkBlueprint(workspace: Path, name: String): Unit = {
    if (!name.matches(blueprintName))
      throw new IllegalArgumentException(s"Invalid blueprint name '$name'.")
    val entry = workspace.resolve(s"config/$name/System.scala")
    if (!Files.isRegularFile(entry))
      throw new IllegalArgumentException(s"Missing blueprint: $entry")
  }

  private def quoteSbtArgument(value: String): String =
    "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

  private def sbt(workspace: Path, command: String, options: Seq[String] = Nil,
      environment: Map[String, String] = Map.empty): Int = {
    val prefix = if (environment.contains("PATH")) Vector("/usr/bin/env", "sbt") else Vector("sbt")
    try start(workspace, prefix ++ options :+ command, environment)
    catch {
      case error: IOException =>
        throw new IOException(s"Could not start sbt in $workspace. Check that sbt is installed and on PATH.", error)
    }
  }

  private[cli] def start(workspace: Path, arguments: Seq[String], environment: Map[String, String]): Int = {
    val process = new ProcessBuilder(arguments.asJava).directory(workspace.toFile).inheritIO()
    process.environment().putAll(environment.asJava)
    process.start().waitFor()
  }
}
