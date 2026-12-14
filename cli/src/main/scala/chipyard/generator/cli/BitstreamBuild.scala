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
      val script = Files.createTempFile("presolve-firesim-run-", ".py")
      try {
        val source = getClass.getResourceAsStream("/firesim-run.py")
        if (source == null) throw new IOException("The Presolve FireSim workload runner is missing.")
        try Files.copy(source, script, StandardCopyOption.REPLACE_EXISTING)
        finally source.close()
        val command = Vector("python3", script.toString, executable.toString, runtime.toString,
          hwdb.toString, recipes.toString, workload.toString, profile.get("firesim.passMarker").getOrElse(""))
        run(profile, manager, setup, None, command, environment)
      } finally Files.deleteIfExists(script)
    }
  }

  private def fireSimRecipes(profile: WorkspaceProfile, manager: Path): Path =
    file(profile.path("firesim.buildRecipes").getOrElse(manager.resolve("deploy/config_build_recipes.yaml")))

  private def withFireSim(invocation: Path, profile: WorkspaceProfile, environment: Map[String, String])
      (action: (Path, Path, Path) => Int): Int = {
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
    val status = checkout.fold(0)(prepareFireSim(_, environment))
    if (status != 0) return status

    writableDirectory(manager, "FireSim manager")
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

    val lockPath = gitDirectory(checkout).resolve("presolve-firesim-setup.lock")
    val channel = FileChannel.open(lockPath, StandardOpenOption.CREATE, StandardOpenOption.WRITE)
    try {
      val lock = channel.lock()
      try {
        if (ready) return 0
        writableDirectory(checkout, "Chipyard checkout")
        val setup = file(checkout.resolve("env.sh"))
        val script = file(checkout.resolve(firesimSetup))
        if (!Files.exists(manager.resolve(".git"))) {
          val initStatus = Presolve.start(checkout,
            Seq("/usr/bin/env", "git", "submodule", "update", "--init", "--checkout", "--", firesimManager), environment)
          if (initStatus != 0) {
            Console.err.println(s"presolve: FireSim submodule initialization failed in $checkout (exit $initStatus).")
            return initStatus
          }
        }
        val runSetup = """presolve_env=$1
                         |presolve_setup=$2
                         |set --
                         |source "$presolve_env" || exit $?
                         |exec bash "$presolve_setup"
                         |""".stripMargin
        val status = Presolve.start(checkout, Seq("bash", "-c", runSetup, "presolve-firesim-setup",
          setup.toString, script.toString), environment)
        if (status != 0)
          Console.err.println(s"presolve: FireSim setup failed in $checkout (exit $status).")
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
    val shim = vivado.map(_ => Files.createTempDirectory("presolve-vivado-"))
    try {
      shim.foreach { directory =>
        val wrapper = directory.resolve("vivado")
        Files.write(wrapper, "#!/bin/sh\nexec \"$PRESOLVE_VIVADO_EXECUTABLE\" \"$@\"\n".getBytes(UTF_8))
        if (!wrapper.toFile.setExecutable(true, true))
          throw new java.io.IOException(s"Could not make $wrapper executable.")
      }
      val script =
        """presolve_setup=$1
          |presolve_settings=$2
          |presolve_vivado_bin=$3
          |presolve_tool=$4
          |presolve_command=("${@:5}")
          |set --
          |source "$presolve_setup" || exit $?
          |if [[ -n "$presolve_settings" ]]; then source "$presolve_settings" || exit $?; fi
          |if [[ -n "$presolve_vivado_bin" ]]; then export PATH="$presolve_vivado_bin:$PATH"; fi
          |if [[ -n "$presolve_tool" ]] && ! command -v "$presolve_tool" >/dev/null; then
          |  if [[ "$presolve_tool" == vivado ]]; then
          |    echo 'presolve: Vivado is missing. Configure vivado.settings or vivado.executable in the selected profile.' >&2
          |  else
          |    echo 'presolve: Quartus is missing. Add quartus_sh to PATH in the selected build environment.' >&2
          |  fi
          |  exit 1
          |fi
          |exec "${presolve_command[@]}"
          |""".stripMargin
      val args = Vector("bash", "-c", script, "presolve-bitstream", setup.toString,
        settings.fold("")(_.toString), shim.fold("")(_.toString), tool.getOrElse(""))
      Presolve.start(cwd, args ++ command, environment ++ vivado.map(path => "PRESOLVE_VIVADO_EXECUTABLE" -> path.toString))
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
