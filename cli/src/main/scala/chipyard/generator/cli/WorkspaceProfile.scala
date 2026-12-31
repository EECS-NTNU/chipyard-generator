package chipyard.generator.cli

import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{Files, Path}
import java.util.Properties
import scala.collection.JavaConverters._

private final case class WorkspaceProfile(name: String, workspace: Path, private val settings: Map[String, String]) {
  def get(key: String): Option[String] = settings.get(key).filter(_.nonEmpty)

  def path(key: String): Option[Path] = get(key).map(value => workspace.resolve(value).normalize())

  def usesFireSim: Boolean = get("backend").getOrElse(if (name == "firesim") "firesim" else "verilator") match {
    case "firesim" => true
    case "verilator" => false
    case value => throw new IllegalArgumentException(s"Unknown backend '$value' in profile '$name'.")
  }

  def number(key: String, minimum: Long, maximum: Long): Option[String] = get(key).map { value =>
    if (!scala.util.Try(value.toLong).toOption.exists(number => number >= minimum && number <= maximum))
      throw new IllegalArgumentException(s"Profile '$name' requires $key to be an integer from $minimum to $maximum.")
    value.toLong.toString
  }

  private def variables(prefix: String): Map[String, String] =
    settings.iterator.collect { case (key, value) if key.startsWith(prefix) => key.stripPrefix(prefix) -> value }.toMap

  def environment(phase: String): Map[String, String] = {
    val common = variables("env.")
    val elaboration = if (phase == "build") variables("elaborate.env.") else Map.empty[String, String]
    common ++ elaboration ++ variables(s"$phase.env.")
  }

  def hook(command: String, slot: String): Option[Path] = path(s"hooks.$command.$slot")
}

private object WorkspaceProfile {
  private val profileName = "[A-Za-z0-9][A-Za-z0-9_-]*"
  private val environmentKey = """(?:(?:elaborate|build|run)\.)?env\.([A-Za-z_][A-Za-z0-9_]*)""".r
  private val hookKey = """hooks\.(?:compile|standalone|build|run|build-fpga|build-firesim)\.(?:pre|post|replace)""".r
  private val reservedEnvironment = Set("TRUSS_PROFILE", "TRUSS_COMMAND", "TRUSS_WORKSHOP",
    "TRUSS_INVOCATION_DIR", "TRUSS_EXIT_STATUS", "TRUSS_BUILD_JOBS", "TRUSS_BUILD_ENV_FINGERPRINT",
    "TRUSS_RUN_RANDOM_SEED", "TRUSS_RUN_TIMEOUT_CYCLES", "TRUSS_VIVADO_EXECUTABLE")
  private val options = Set("backend", "elaborate.jobs", "build.jobs", "run.randomSeed", "run.timeoutCycles",
    "fpga.checkout", "fpga.board", "fpga.config", "fpga.configPackage", "firesim.checkout", "firesim.manager",
    "firesim.buildConfig", "firesim.buildRecipes", "firesim.runtimeConfig", "firesim.hwdb", "firesim.passMarker",
    "firesim.hostCheck",
    "vivado.executable", "vivado.settings")

  def load(workspace: Path, name: String, allowMissing: => Boolean): WorkspaceProfile = {
    if (!name.matches(profileName))
      throw new IllegalArgumentException(s"Invalid profile name '$name'.")
    val root = ToolCompatibility.metadata(workspace)
    def layers(profile: String): Seq[Path] =
      Seq(root.resolve(s"profiles/$profile.properties"), root.resolve(s"local/$profile.properties"))
    val selected = layers(name)
    if (name != "default" && !selected.exists(Files.exists(_)) && !allowMissing)
      throw new IllegalArgumentException(s"Profile '$name' does not exist under $root/profiles or $root/local.")
    val files = if (name == "default") selected else layers("default") ++ selected
    val settings = files.filter(Files.exists(_)).foldLeft(Map.empty[String, String]) { (merged, path) =>
      val properties = new Properties()
      val reader = Files.newBufferedReader(path, UTF_8)
      try properties.load(reader)
      catch {
        case error: IllegalArgumentException =>
          throw new IllegalArgumentException(s"Invalid profile file $path: ${error.getMessage}", error)
      } finally reader.close()
      val entries = properties.stringPropertyNames().asScala.toVector.sorted.map { key =>
        key match {
          case environmentKey(variable) if !reservedEnvironment(variable) =>
          case hookKey() =>
          case option if options(option) =>
          case _ => throw new IllegalArgumentException(s"Unknown or reserved profile setting '$key' in $path.")
        }
        key -> properties.getProperty(key)
      }
      merged ++ entries
    }
    WorkspaceProfile(name, workspace, settings)
  }
}
