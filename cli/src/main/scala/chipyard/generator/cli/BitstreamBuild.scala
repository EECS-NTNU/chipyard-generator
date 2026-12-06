package chipyard.generator.cli

import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path}
import scala.collection.JavaConverters._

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
    run(profile, checkout, setup, requireVivado = true, command, environment)
  }

  def firesim(profile: WorkspaceProfile, environment: Map[String, String]): Int = {
    val manager = directory(profile, "firesim.manager")
    val setup = file(manager.resolve("sourceme-manager.sh"))
    val executable = executableFile(manager.resolve("deploy/firesim"))
    val buildConfig = file(profile.path("firesim.buildConfig").getOrElse(manager.resolve("deploy/config_build.yaml")))
    val buildRecipes = file(profile.path("firesim.buildRecipes").getOrElse(manager.resolve("deploy/config_build_recipes.yaml")))
    val command = Vector(executable.toString, "buildbitstream", "-b", buildConfig.toString, "-r", buildRecipes.toString)
    run(profile, manager, setup, requireVivado = false, command, environment)
  }

  private def run(profile: WorkspaceProfile, cwd: Path, setup: Path, requireVivado: Boolean,
      command: Vector[String], environment: Map[String, String]): Int = {
    val settings = profile.path("vivado.settings").map(file)
    val vivado = profile.path("vivado.executable").map(executableFile)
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
          |presolve_check_vivado=$4
          |presolve_command=("${@:5}")
          |set --
          |source "$presolve_setup" || exit $?
          |if [[ -n "$presolve_settings" ]]; then source "$presolve_settings" || exit $?; fi
          |if [[ -n "$presolve_vivado_bin" ]]; then export PATH="$presolve_vivado_bin:$PATH"; fi
          |if [[ "$presolve_check_vivado" == true ]] && ! command -v vivado >/dev/null; then
          |  echo 'presolve: Vivado is missing. Configure vivado.settings or vivado.executable in the selected profile.' >&2
          |  exit 1
          |fi
          |exec "${presolve_command[@]}"
          |""".stripMargin
      val args = Vector("bash", "-c", script, "presolve-bitstream", setup.toString,
        settings.fold("")(_.toString), shim.fold("")(_.toString), requireVivado.toString)
      val process = new ProcessBuilder((args ++ command).asJava).directory(cwd.toFile).inheritIO()
      process.environment().putAll(environment.asJava)
      vivado.foreach(path => process.environment().put("PRESOLVE_VIVADO_EXECUTABLE", path.toString))
      process.start().waitFor()
    } finally shim.foreach { directory =>
      Files.deleteIfExists(directory.resolve("vivado"))
      Files.deleteIfExists(directory)
    }
  }

  private def directory(profile: WorkspaceProfile, key: String): Path = {
    val path = profile.path(key).getOrElse(
      throw new IllegalArgumentException(s"Set $key in profile '${profile.name}' to a configured checkout."))
    if (!Files.isDirectory(path) || !Files.isWritable(path))
      throw new IllegalArgumentException(s"$key must point to a writable directory: $path")
    path
  }

  private def file(path: Path): Path = {
    if (!Files.isRegularFile(path) || !Files.isReadable(path))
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
