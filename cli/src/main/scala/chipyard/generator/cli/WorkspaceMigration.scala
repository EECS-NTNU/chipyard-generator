package chipyard.generator.cli

import java.io.File
import java.net.JarURLConnection
import java.nio.channels.FileChannel
import java.nio.file.{Files, Path, Paths, StandardOpenOption}
import java.util.jar.JarFile
import scala.collection.JavaConverters._
import scala.util.Try

/** One immutable workspace layout transition, including its rollback. */
private[cli] trait WorkspaceMigrationStep {
  def fromVersion: String
  def toVersion: String
  def acceptsUnversioned: Boolean = false
  def up(workspace: Path): Vector[String]
  def down(workspace: Path): Vector[String]
  def restoredVersion(workspace: Path): Option[String] = Some(fromVersion)
}

/** Discovers layout transitions from the migrations package and runs them in version order. */
private object WorkspaceMigration {
  private val migrationPackage = "chipyard.generator.cli.migrations"
  private val migrationPath = migrationPackage.replace('.', '/')

  private lazy val steps: Vector[WorkspaceMigrationStep] = {
    val loader = getClass.getClassLoader
    val resources = loader.getResources(migrationPath).asScala.toVector
    val names = resources.flatMap { resource =>
      resource.getProtocol match {
        case "file" => scanDirectory(Paths.get(resource.toURI))
        case "jar" =>
          val connection = resource.openConnection().asInstanceOf[JarURLConnection]
          scanJar(Paths.get(connection.getJarFileURL.toURI))
        case _ => Vector.empty
      }
    }
    val classNames = if (names.nonEmpty) names.distinct else classpathClasses
    val discovered = classNames.flatMap { name =>
      val candidate = Class.forName(name, false, loader)
      if (name.endsWith("$") && classOf[WorkspaceMigrationStep].isAssignableFrom(candidate))
        Some(candidate.getField("MODULE$").get(null).asInstanceOf[WorkspaceMigrationStep])
      else None
    }
    if (discovered.isEmpty)
      throw new IllegalStateException(s"No workspace migrations found in $migrationPackage.")
    val ordered = discovered.sortBy(step => versionKey(step.toVersion))
    if (ordered.map(_.toVersion).distinct.size != ordered.size ||
        ordered.exists(step => Ordering[(Int, Int, Int)].gteq(versionKey(step.fromVersion), versionKey(step.toVersion))) ||
        ordered.sliding(2).exists(pair => pair.size == 2 && pair(0).toVersion != pair(1).fromVersion) ||
        ordered.drop(1).exists(_.acceptsUnversioned))
      throw new IllegalStateException(s"Workspace migrations in $migrationPackage do not form one version chain.")
    ordered
  }

  def latestVersion: String = steps.last.toVersion

  private def versionKey(version: String): (Int, Int, Int) = {
    val parts = version.split("\\.")
    if (parts.length != 3 || !parts.forall(_.matches("[0-9]+")))
      throw new IllegalStateException(s"Invalid workspace migration version '$version'.")
    Try((parts(0).toInt, parts(1).toInt, parts(2).toInt)).getOrElse(
      throw new IllegalStateException(s"Invalid workspace migration version '$version'."))
  }

  private def scanDirectory(directory: Path): Vector[String] = {
    val entries = Files.list(directory)
    try entries.iterator().asScala.filter(path => Files.isRegularFile(path) && path.toString.endsWith(".class"))
      .map(path => s"$migrationPackage.${path.getFileName.toString.stripSuffix(".class")}").toVector
    finally entries.close()
  }

  private def scanJar(path: Path): Vector[String] = {
    val jar = new JarFile(path.toFile)
    try jar.entries().asScala.map(_.getName).filter { name =>
      name.startsWith(migrationPath + "/") && name.endsWith(".class") &&
        !name.stripPrefix(migrationPath + "/").contains("/")
    }.map(_.stripSuffix(".class").replace('/', '.')).toVector
    finally jar.close()
  }

  private def classpathClasses: Vector[String] =
    System.getProperty("java.class.path").split(File.pathSeparator).toVector.flatMap { entry =>
      val path = Paths.get(entry)
      if (Files.isDirectory(path.resolve(migrationPath))) scanDirectory(path.resolve(migrationPath))
      else if (Files.isRegularFile(path) && entry.endsWith(".jar")) scanJar(path)
      else Vector.empty
    }.distinct

  def canUpgrade(recorded: Option[String]): Boolean = recorded match {
    case None => steps.head.acceptsUnversioned
    case Some(version) => steps.exists(_.fromVersion == version)
  }

  private def withWorkshopLock[A](workshop: Path)(operation: => A): A = {
    val output = Files.createDirectories(workshop.resolve("target"))
    val channel = FileChannel.open(output.resolve("truss-migration.lock"),
      StandardOpenOption.CREATE, StandardOpenOption.WRITE)
    try {
      val lock = channel.lock()
      try operation
      finally lock.release()
    } finally channel.close()
  }

  def upgrade(workspace: Path, target: Option[String] = None): Vector[String] =
    withWorkshopLock(workspace) { upgradeTo(workspace, target.getOrElse(latestVersion)) }

  private def upgradeTo(workspace: Path, destination: String): Vector[String] = {
    val destinationIndex = steps.indexWhere(_.toVersion == destination)
    if (destinationIndex < 0)
      throw new IllegalArgumentException(s"Unknown upgrade target '$destination'.")
    val recorded = ToolCompatibility.recordedVersion(workspace)
    if (recorded.contains(destination)) return Vector.empty
    val index = recorded match {
      case None => if (steps.head.acceptsUnversioned) 0 else -1
      case Some(version) => steps.indexWhere(_.fromVersion == version)
    }
    if (index < 0)
      throw new IllegalArgumentException(
        s"Cannot upgrade workspace with unknown toolVersion '${recorded.getOrElse("")}'. Expected a supported older layout.")
    if (index > destinationIndex)
      throw new IllegalArgumentException(s"Upgrade target '$destination' is older than the workspace layout.")
    steps.slice(index, destinationIndex + 1).flatMap(_.up(workspace))
  }

  private def pendingStep(workspace: Path): Option[WorkspaceMigrationStep] =
    steps.reverse.find(candidate => MigrationJournal.exists(workspace, candidate.toVersion))

  private def stepToUndo(workspace: Path, recorded: Option[String]): WorkspaceMigrationStep =
    pendingStep(workspace).orElse(recorded.flatMap(version => steps.find(_.toVersion == version)))
      .getOrElse(throw new IllegalArgumentException("No recorded workspace upgrade can be downgraded."))

  def downgrade(workspace: Path, target: Option[String] = None): Vector[String] =
    withWorkshopLock(workspace) {
      target match {
        case None => stepToUndo(workspace, ToolCompatibility.recordedVersion(workspace)).down(workspace)
        case Some(destination) => downgradeTo(workspace, destination)
      }
    }

  private def downgradeTo(workspace: Path, destination: String): Vector[String] = {
    val recorded = ToolCompatibility.recordedVersion(workspace)
    val destinationIndex = destination match {
      case "unversioned" => -1
      case version if version == steps.head.fromVersion => -1
      case version =>
        val index = steps.indexWhere(_.toVersion == version)
        if (index < 0) throw new IllegalArgumentException(s"Unknown downgrade target '$version'.")
        index
    }
    val atDestination = recorded.contains(destination) || (recorded.isEmpty && destination == "unversioned")
    if (atDestination && pendingStep(workspace).forall(step => steps.indexOf(step) <= destinationIndex))
      return Vector.empty

    val start = stepToUndo(workspace, recorded)
    val startIndex = steps.indexOf(start)
    if (destinationIndex >= startIndex)
      throw new IllegalArgumentException(s"Downgrade target '$destination' is newer than the workspace layout.")
    val selected = steps.slice(destinationIndex + 1, startIndex + 1).reverse
    selected.foreach { step =>
      if (!MigrationJournal.exists(workspace, step.toVersion))
        throw new IllegalArgumentException(s"No recorded ${step.toVersion} upgrade to downgrade.")
    }
    val expected = if (destination == "unversioned") None else Some(destination)
    if (selected.last.restoredVersion(workspace) != expected)
      throw new IllegalArgumentException(s"The recorded upgrade cannot restore workspace layout '$destination'.")
    selected.flatMap(_.down(workspace))
  }
}
