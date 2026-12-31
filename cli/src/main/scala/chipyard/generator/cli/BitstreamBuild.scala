package chipyard.generator.cli

import java.io.IOException
import java.nio.channels.FileChannel
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path, StandardCopyOption, StandardOpenOption}
import scala.io.Source

private object BitstreamBuild {
  def fpga(profile: WorkspaceProfile, environment: Map[String, String]): Int = {
    val checkout = directory(profile, "fpga.checkout")
    val setup = file(checkout.resolve("env.sh"))
    file(checkout.resolve("fpga/Makefile"))
    val board = checked(profile.get("fpga.board").getOrElse("vcu118"), "[A-Za-z0-9_-]+", "fpga.board")
    val config = profile.get("fpga.config").map(checked(_, "[A-Za-z_][A-Za-z0-9_]*", "fpga.config"))
    val configPackage = profile.get("fpga.configPackage")
      .map(checked(_, "[A-Za-z_][A-Za-z0-9_]*(\\.[A-Za-z_][A-Za-z0-9_]*)*", "fpga.configPackage"))
    val command = Vector("make", "-C", "fpga", "bitstream", s"SUB_PROJECT=$board") ++
      config.map(value => s"CONFIG=$value") ++ configPackage.map(value => s"CONFIG_PACKAGE=$value")
    val tool = if (board == "datastorm") "quartus_sh" else "vivado"
    run(profile, checkout, setup, Some(tool), command, environment)
  }

  def firesim(invocation: Path, profile: WorkspaceProfile, environment: Map[String, String]): Int = {
    withFireSim(invocation, profile, environment) { (manager, setup, executable) =>
      val buildConfig = file(profile.path("firesim.buildConfig").getOrElse(manager.resolve("deploy/config_build.yaml")))
      val buildRecipes = fireSimRecipes(profile, manager)
      val command = Vector(executable.toString, "buildbitstream", "-b", buildConfig.toString, "-r", buildRecipes.toString)
      val checkStatus = checkBeforeFireSim(profile, manager, setup, None, Some(buildConfig), environment)
      if (checkStatus != 0) return checkStatus
      val status = run(profile, manager, setup, None, command, environment)
      if (status == 0) println(s"FireSim build hardware database entries: ${manager.resolve("deploy/built-hwdb-entries")}")
      status
    }
  }

  def runFireSim(invocation: Path, profile: WorkspaceProfile, workload: Path, environment: Map[String, String]): Int = {
    file(workload)
    withFireSim(invocation, profile, environment) { (manager, setup, executable) =>
      val runtime = file(profile.path("firesim.runtimeConfig").getOrElse(manager.resolve("deploy/config_runtime.yaml")))
      val hwdb = file(profile.path("firesim.hwdb").getOrElse(manager.resolve("deploy/config_hwdb.yaml")))
      val recipes = fireSimRecipes(profile, manager)
      val checkStatus = checkBeforeFireSim(profile, manager, setup, Some(runtime), None, environment)
      if (checkStatus != 0) return checkStatus
      runPython(profile, manager, setup, "firesim-run.py", Vector(executable.toString, runtime.toString,
        hwdb.toString, recipes.toString, workload.toString, profile.get("firesim.passMarker").getOrElse("")), environment)
    }
  }

  /** Inspects the U250 and V80 hosts in the profile's FireSim configuration without changing them. */
  def checkFpga(invocation: Path, profile: WorkspaceProfile, environment: Map[String, String]): Int = {
    if (!profile.usesFireSim)
      throw new IllegalArgumentException(s"Profile '${profile.name}' does not use FireSim. Select one such as firesim-u250 or firesim-v80.")
    withFireSim(invocation, profile, environment, prepare = false) { (manager, setup, _) =>
      def config(key: String, default: String): Option[Path] =
        Some(profile.path(key).getOrElse(manager.resolve(default))).filter(BitstreamCheckout.readableFile)
      val runtime = config("firesim.runtimeConfig", "deploy/config_runtime.yaml")
      val build = config("firesim.buildConfig", "deploy/config_build.yaml")
      if (runtime.isEmpty && build.isEmpty)
        throw new IllegalArgumentException(s"Profile '${profile.name}' has no readable FireSim runtime or build configuration.")
      checkHosts(profile, manager, setup, "explicit", runtime, build, environment)
    }
  }

  private def checkBeforeFireSim(profile: WorkspaceProfile, manager: Path, setup: Path,
      runtime: Option[Path], build: Option[Path], environment: Map[String, String]): Int =
    profile.get("firesim.hostCheck").getOrElse("on") match {
      case "on" => checkHosts(profile, manager, setup, "automatic", runtime, build, environment)
      case "off" => 0
      case value => throw new IllegalArgumentException(s"Invalid firesim.hostCheck: '$value'. Use on or off.")
    }

  private def checkHosts(profile: WorkspaceProfile, manager: Path, setup: Path, mode: String,
      runtime: Option[Path], build: Option[Path], environment: Map[String, String]): Int = {
    val recipes = build.fold("")(_ => fireSimRecipes(profile, manager).toString)
    runPython(profile, manager, setup, "firesim-check.py", Vector(mode, manager.toString,
      runtime.fold("")(_.toString), build.fold("")(_.toString), recipes), environment)
  }

  private def runPython(profile: WorkspaceProfile, manager: Path, setup: Path, resource: String,
      arguments: Vector[String], environment: Map[String, String]): Int = {
    val script = Files.createTempFile("truss-firesim-", ".py")
    try {
      val source = getClass.getResourceAsStream(s"/$resource")
      if (source == null) throw new IOException(s"The Truss resource $resource is missing.")
      try Files.copy(source, script, StandardCopyOption.REPLACE_EXISTING)
      finally source.close()
      run(profile, manager, setup, None, Vector("python3", script.toString) ++ arguments, environment)
    } finally Files.deleteIfExists(script)
  }

  private def fireSimRecipes(profile: WorkspaceProfile, manager: Path): Path =
    file(profile.path("firesim.buildRecipes").getOrElse(manager.resolve("deploy/config_build_recipes.yaml")))

  private def withFireSim(invocation: Path, profile: WorkspaceProfile, environment: Map[String, String],
      prepare: Boolean = true)(action: (Path, Path, Path) => Int): Int = {
    import BitstreamCheckout._

    val (manager, checkout) = profile.path("firesim.manager") match {
      case Some(path) =>
        def standardCheckout(manager: Path): Option[Path] =
          Option(manager.getParent).flatMap(parent => Option(parent.getParent))
            .filter(root => root.resolve(firesimManager) == manager && isFireSimCheckout(root))

        val checkout = standardCheckout(path).orElse {
          if (Files.isDirectory(path)) standardCheckout(path.toRealPath()) else None
        }
        (path, checkout)
      case None =>
        val selected = profile.path("firesim.checkout").orElse(enclosingFireSimCheckout(invocation))
          .orElse(managed(WorkspaceTemplate.chipyardCommit)).getOrElse(
          throw new IllegalArgumentException("Set firesim.checkout to a Chipyard checkout or firesim.manager to a configured manager."))
        if (!isFireSimCheckout(selected))
          throw new IllegalArgumentException(s"firesim.checkout must point to a Chipyard checkout with a FireSim submodule: $selected")
        (selected.resolve(firesimManager), Some(selected))
    }
    if (prepare) {
      val status = checkout.fold(0)(prepareFireSim(_, environment))
      if (status != 0) return status
      writableDirectory(manager, "FireSim manager")
    }
    val setup = file(manager.resolve("sourceme-manager.sh"))
    val executable = executableFile(manager.resolve("deploy/firesim"))
    action(manager, setup, executable)
  }

  /** Initializes the FireSim submodule and environment while holding the checkout's setup lock. */
  def prepareFireSim(checkout: Path, environment: Map[String, String]): Int = {
    import BitstreamCheckout._

    if (!isFireSimCheckout(checkout))
      throw new IllegalArgumentException(s"Expected a Chipyard checkout with a FireSim submodule: $checkout")
    val manager = checkout.resolve(firesimManager)
    val managerEnv = manager.resolve("env.sh")
    def ready: Boolean = readableFile(managerEnv) && {
      val source = Source.fromFile(managerEnv.toFile)(scala.io.Codec.UTF8)
      try source.getLines().exists(_.trim == "export FIRESIM_ENV_SOURCED=1")
      finally source.close()
    }

    val lockPath = gitDirectory(checkout).resolve("truss-firesim-setup.lock")
    val channel = FileChannel.open(lockPath, StandardOpenOption.CREATE, StandardOpenOption.WRITE)
    try {
      val lock = channel.lock()
      try {
        if (ready) return 0
        writableDirectory(checkout, "Chipyard checkout")
        val setup = file(checkout.resolve("env.sh"))
        val script = file(checkout.resolve(firesimSetup))
        if (!Files.exists(manager.resolve(".git"))) {
          val initStatus = Truss.start(checkout,
            Seq("/usr/bin/env", "git", "submodule", "update", "--init", "--checkout", "--", firesimManager), environment)
          if (initStatus != 0) {
            Console.err.println(s"truss: FireSim submodule initialization failed in $checkout (exit $initStatus).")
            return initStatus
          }
        }
        val runSetup = """truss_env=$1
                         |truss_setup=$2
                         |set --
                         |source "$truss_env" || exit $?
                         |exec bash "$truss_setup"
                         |""".stripMargin
        val status = Truss.start(checkout, Seq("bash", "-c", runSetup, "truss-firesim-setup",
          setup.toString, script.toString), environment)
        if (status != 0)
          Console.err.println(s"truss: FireSim setup failed in $checkout (exit $status).")
        else if (!ready)
          throw new IOException(s"FireSim setup did not complete the environment in $managerEnv.")
        status
      } finally lock.release()
    } finally channel.close()
  }

  private def run(profile: WorkspaceProfile, cwd: Path, setup: Path, tool: Option[String],
      command: Vector[String], environment: Map[String, String]): Int = {
    val useVivado = !tool.contains("quartus_sh")
    val settings = if (useVivado) profile.path("vivado.settings").map(file) else None
    val vivado = if (useVivado) profile.path("vivado.executable").map(executableFile) else None
    // Chipyard invokes `vivado` by name. Preserve the configured executable's original invocation path.
    val shim = vivado.map(_ => Files.createTempDirectory("truss-vivado-"))
    try {
      shim.foreach { directory =>
        val wrapper = directory.resolve("vivado")
        Files.write(wrapper, "#!/bin/sh\nexec \"$TRUSS_VIVADO_EXECUTABLE\" \"$@\"\n".getBytes(UTF_8))
        if (!wrapper.toFile.setExecutable(true, true))
          throw new java.io.IOException(s"Could not make $wrapper executable.")
      }
      val script =
        """truss_setup=$1
          |truss_settings=$2
          |truss_vivado_bin=$3
          |truss_tool=$4
          |truss_command=("${@:5}")
          |set --
          |source "$truss_setup" || exit $?
          |if [[ -n "$truss_settings" ]]; then source "$truss_settings" || exit $?; fi
          |if [[ -n "$truss_vivado_bin" ]]; then export PATH="$truss_vivado_bin:$PATH"; fi
          |if [[ -n "$truss_tool" ]] && ! command -v "$truss_tool" >/dev/null; then
          |  if [[ "$truss_tool" == vivado ]]; then
          |    echo 'truss: Vivado is missing. Configure vivado.settings or vivado.executable in the selected profile.' >&2
          |  else
          |    echo 'truss: Quartus is missing. Add quartus_sh to PATH in the selected build environment.' >&2
          |  fi
          |  exit 1
          |fi
          |exec "${truss_command[@]}"
          |""".stripMargin
      val args = Vector("bash", "-c", script, "truss-bitstream", setup.toString,
        settings.fold("")(_.toString), shim.fold("")(_.toString), tool.getOrElse(""))
      Truss.start(cwd, args ++ command, environment ++ vivado.map(path => "TRUSS_VIVADO_EXECUTABLE" -> path.toString))
    } finally shim.foreach { directory =>
      Files.deleteIfExists(directory.resolve("vivado"))
      Files.deleteIfExists(directory)
    }
  }

  private def directory(profile: WorkspaceProfile, key: String): Path = {
    val path = profile.path(key).getOrElse(
      throw new IllegalArgumentException(s"Set $key in profile '${profile.name}' to a configured checkout."))
    writableDirectory(path, key)
    path
  }

  private def writableDirectory(path: Path, description: String): Unit =
    if (!Files.isDirectory(path) || !Files.isWritable(path))
      throw new IllegalArgumentException(s"$description must point to a writable directory: $path")

  private def file(path: Path): Path = {
    if (!BitstreamCheckout.readableFile(path))
      throw new IllegalArgumentException(s"Missing or unreadable file: $path")
    path
  }

  private def executableFile(path: Path): Path = {
    if (!Files.isExecutable(file(path)))
      throw new IllegalArgumentException(s"File is not executable: $path")
    path
  }

  private def checked(value: String, pattern: String, key: String): String = {
    if (!value.matches(pattern)) throw new IllegalArgumentException(s"Invalid $key: '$value'.")
    value
  }
}
