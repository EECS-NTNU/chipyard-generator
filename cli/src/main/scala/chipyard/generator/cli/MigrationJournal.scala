package chipyard.generator.cli

import java.io.IOException
import java.nio.charset.StandardCharsets.UTF_8
import java.nio.file.{DirectoryNotEmptyException, Files, Path, StandardCopyOption}
import java.util.{Arrays, Properties}
import scala.collection.JavaConverters._
import scala.util.Try
import scala.util.control.NonFatal

/** Records exact file changes so a migration can check and restore them later. */
private[cli] object MigrationJournal {
  final case class FileChange(relative: String, before: Option[Array[Byte]], after: Array[Byte]) {
    def path(workspace: Path): Path = {
      val metadataPrefix = ToolCompatibility.metadataDirectory + "/"
      if (relative.startsWith(metadataPrefix))
        ToolCompatibility.metadata(workspace).resolve(relative.stripPrefix(metadataPrefix))
      else workspace.resolve(relative)
    }
  }

  final case class Snapshot(changes: Vector[FileChange], createdDirectories: Vector[String])

  final case class Conflict(index: Int, change: FileChange, current: Option[Array[Byte]])

  sealed trait Resolution
  case object KeepCurrent extends Resolution
  case object UseTarget extends Resolution
  final case class UseEdited(content: Array[Byte]) extends Resolution

  def path(workspace: Path, version: String): Path =
    ToolCompatibility.metadata(workspace).resolve(s"migrations/$version")

  def exists(workspace: Path, version: String): Boolean = Files.exists(path(workspace, version))

  def read(path: Path): Option[Array[Byte]] = {
    if (Files.isSymbolicLink(path)) throw new IOException(s"Expected a regular file at $path.")
    if (!Files.exists(path)) None
    else if (Files.isRegularFile(path)) Some(Files.readAllBytes(path))
    else throw new IOException(s"Expected a regular file at $path.")
  }

  def directoryEmpty(path: Path): Boolean = {
    val entries = Files.list(path)
    try !entries.iterator().hasNext
    finally entries.close()
  }

  def applyChanges(workspace: Path, version: String, directories: Vector[String],
      changes: Vector[FileChange], beforeWrite: () => Unit = () => ()): Unit = {
    val journal = path(workspace, version)
    if (Files.exists(journal))
      throw new IOException(s"An upgrade journal already exists at $journal. Run truss downgrade-workshop first.")
    val createdDirectories = directories.filterNot(relative => directoryExists(workspace.resolve(relative)))
    directories.foreach(relative => Files.createDirectories(workspace.resolve(relative)))
    writeJournal(path(workspace, version), changes, createdDirectories)
    beforeWrite()
    changes.foreach(change => Files.write(change.path(workspace), change.after))
  }

  def load(workspace: Path, version: String, managedFiles: Set[String],
      managedDirectories: Vector[String], marker: String): Snapshot = {
    val journal = path(workspace, version)
    if (!directoryExists(journal))
      throw new IllegalArgumentException(s"No recorded $version upgrade at $journal.")
    val snapshot = readJournal(journal, managedFiles, managedDirectories, marker)
    snapshot.createdDirectories.foreach(relative => directoryExists(workspace.resolve(relative)))
    snapshot
  }

  def conflicts(workspace: Path, snapshot: Snapshot): Vector[Conflict] =
    snapshot.changes.zipWithIndex.flatMap { case (change, index) =>
      val current = read(change.path(workspace))
      if (!same(current, change.before) && !same(current, Some(change.after)))
        Some(Conflict(index, change, current))
      else None
    }

  def resume(workspace: Path, snapshot: Snapshot, beforeWrite: () => Unit): Unit = {
    val changed = conflicts(workspace, snapshot)
    if (changed.nonEmpty)
      throw new IOException(s"Cannot resume upgrade because ${changed.head.change.relative} changed.")
    beforeWrite()
    snapshot.changes.foreach(change => Files.write(change.path(workspace), change.after))
  }

  def originalVersion(workspace: Path, version: String, managedFiles: Set[String],
      managedDirectories: Vector[String], marker: String): Option[String] = {
    val snapshot = readJournal(path(workspace, version), managedFiles, managedDirectories, marker)
    snapshot.changes.last.before.map(bytes => new String(bytes, UTF_8).trim)
  }

  def restore(workspace: Path, version: String, snapshot: Snapshot,
      conflicts: Vector[Conflict] = Vector.empty, resolutions: Map[Int, Resolution] = Map.empty,
      beforeCleanup: () => Unit = () => ()): Unit = {
    val byIndex = conflicts.map(conflict => conflict.index -> conflict).toMap
    if (resolutions.keySet != byIndex.keySet)
      throw new IOException("Every migration conflict must be resolved before downgrading.")
    snapshot.changes.zipWithIndex.foreach { case (change, index) =>
      val current = read(change.path(workspace))
      byIndex.get(index) match {
        case Some(conflict) if !same(current, conflict.current) =>
          throw new IOException(s"File changed while resolving migration conflicts: ${change.relative}.")
        case Some(_) =>
        case None if !same(current, change.before) && !same(current, Some(change.after)) =>
          throw new IOException(s"File changed while resolving migration conflicts: ${change.relative}.")
        case None =>
      }
    }
    snapshot.changes.indices.reverse.foreach { index =>
      val change = snapshot.changes(index)
      resolutions.get(index) match {
        case Some(KeepCurrent) =>
        case Some(UseEdited(content)) => Files.write(change.path(workspace), content)
        case Some(UseTarget) => restoreTarget(workspace, change)
        case None if same(read(change.path(workspace)), Some(change.after)) => restoreTarget(workspace, change)
        case None =>
      }
    }
    beforeCleanup()
    deleteJournal(path(workspace, version), snapshot.changes)
    snapshot.createdDirectories.reverse.foreach { relative =>
      try Files.deleteIfExists(workspace.resolve(relative))
      catch { case _: DirectoryNotEmptyException => }
    }
  }

  private def restoreTarget(workspace: Path, change: FileChange): Unit = change.before match {
    case Some(original) => Files.write(change.path(workspace), original)
    case None => Files.deleteIfExists(change.path(workspace))
  }

  private def directoryExists(path: Path): Boolean = {
    if (Files.isSymbolicLink(path)) throw new IOException(s"Expected a directory at $path.")
    if (!Files.exists(path)) false
    else if (Files.isDirectory(path)) true
    else throw new IOException(s"Expected a directory at $path.")
  }

  private def same(left: Option[Array[Byte]], right: Option[Array[Byte]]): Boolean = (left, right) match {
    case (None, None) => true
    case (Some(a), Some(b)) => Arrays.equals(a, b)
    case _ => false
  }

  private def writeJournal(journal: Path, changes: Vector[FileChange], createdDirectories: Vector[String]): Unit = {
    val staging = Files.createTempDirectory(journal.getParent, ".upgrade-")
    try {
      changes.zipWithIndex.foreach { case (change, index) =>
        change.before.foreach(bytes => Files.write(staging.resolve(s"$index.before"), bytes))
        Files.write(staging.resolve(s"$index.after"), change.after)
      }
      val entries = Vector(s"count=${changes.size}", s"createdDirectories=${createdDirectories.mkString(",")}") ++
        changes.zipWithIndex.flatMap { case (change, index) =>
          Vector(s"path.$index=${change.relative}", s"existed.$index=${change.before.nonEmpty}")
        }
      Files.write(staging.resolve("state.properties"), (entries.mkString("\n") + "\n").getBytes(UTF_8))
      Files.move(staging, journal, StandardCopyOption.ATOMIC_MOVE)
    } catch {
      case NonFatal(error) =>
        if (Files.exists(staging)) {
          val files = Files.list(staging)
          try files.iterator().asScala.foreach(Files.delete(_))
          finally files.close()
          Files.delete(staging)
        }
        throw error
    }
  }

  private def readJournal(journal: Path, managedFiles: Set[String], managedDirectories: Vector[String],
      marker: String): Snapshot = {
    val properties = new Properties()
    val input = Files.newInputStream(journal.resolve("state.properties"))
    try properties.load(input)
    finally input.close()
    val count = Try(properties.getProperty("count").toInt).getOrElse(
      throw new IOException(s"Invalid migration journal at $journal."))
    if (count < 1 || count > managedFiles.size)
      throw new IOException(s"Invalid migration journal at $journal.")
    val created = Option(properties.getProperty("createdDirectories")).getOrElse("").split(",").filter(_.nonEmpty).toVector
    if (created.distinct.size != created.size || !created.forall(managedDirectories.contains))
      throw new IOException(s"Invalid migration journal at $journal.")
    val changes = (0 until count).map { index =>
      val relative = properties.getProperty(s"path.$index")
      val existed = properties.getProperty(s"existed.$index")
      if (!managedFiles(relative) || !Set("true", "false")(existed))
        throw new IOException(s"Invalid migration journal at $journal.")
      val before = if (existed == "true") read(journal.resolve(s"$index.before")) else None
      if (existed == "true" && before.isEmpty)
        throw new IOException(s"Invalid migration journal at $journal.")
      val after = read(journal.resolve(s"$index.after")).getOrElse(
        throw new IOException(s"Invalid migration journal at $journal."))
      FileChange(relative, before, after)
    }.toVector
    if (changes.map(_.relative).distinct.size != changes.size)
      throw new IOException(s"Invalid migration journal at $journal.")
    val expected = Set("state.properties") ++ changes.indices.flatMap { index =>
      Vector(s"$index.after") ++ (if (changes(index).before.nonEmpty) Vector(s"$index.before") else Vector.empty)
    }
    val entries = Files.list(journal)
    val actual = try entries.iterator().asScala.map(_.getFileName.toString).toSet
      finally entries.close()
    if (actual != expected || changes.last.relative != marker)
      throw new IOException(s"Invalid migration journal at $journal.")
    Snapshot(changes, created)
  }

  private def deleteJournal(journal: Path, changes: Vector[FileChange]): Unit = {
    changes.indices.foreach { index =>
      if (changes(index).before.nonEmpty) Files.delete(journal.resolve(s"$index.before"))
      Files.delete(journal.resolve(s"$index.after"))
    }
    Files.delete(journal.resolve("state.properties"))
    Files.delete(journal)
  }
}
