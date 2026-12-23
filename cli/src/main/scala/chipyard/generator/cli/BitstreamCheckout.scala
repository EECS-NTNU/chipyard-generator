package chipyard.generator.cli

import java.io.IOException
import java.nio.file.{Files, Path, Paths}
import scala.sys.process.{Process, ProcessLogger}

private object BitstreamCheckout {
  val firesimManager = "sims/firesim"
  val firesimSetup = "scripts/firesim-setup.sh"

  def readableFile(path: Path): Boolean = Files.isRegularFile(path) && Files.isReadable(path)

  def isFireSimCheckout(path: Path): Boolean =
    readableFile(path.resolve(firesimSetup)) && readableFile(path.resolve(".gitmodules")) &&
      gitOutput(path, "config", "--file", ".gitmodules", "--get-regexp", "^submodule\\..*\\.path$",
        s"^$firesimManager$$").nonEmpty

  def enclosingFireSimCheckout(directory: Path): Option[Path] =
    Iterator.iterate(directory)(_.getParent).takeWhile(_ != null).find(isFireSimCheckout)

  def managed(revision: String): Option[Path] = {
    val dataHome = sys.env.get("XDG_DATA_HOME").filter(_.nonEmpty).map(Paths.get(_))
      .getOrElse(Paths.get(sys.env.getOrElse("HOME", sys.props("user.home")), ".local", "share"))
    val installed = Vector("truss", "presolve").map(name => dataHome.resolve(name).resolve(s"chipyard-$revision"))
    val prefix = sys.env.get("CHIPYARD_TOOLCHAIN_PREFIX").filter(_.nonEmpty).map(Paths.get(_).toAbsolutePath.normalize())
    val candidates = prefix.toVector.flatMap(path => (Vector(path) ++ realPath(path)).flatMap(p => Option(p.getParent)))
    (candidates ++ installed).flatMap(realPath).distinct.find { checkout =>
      Files.isWritable(checkout) && readableFile(checkout.resolve("env.sh")) &&
      readableFile(checkout.resolve("fpga/Makefile")) && isFireSimCheckout(checkout) &&
      gitOutput(checkout, "rev-parse", "--show-toplevel").contains(checkout.toString) &&
      gitOutput(checkout, "rev-parse", "--verify", "HEAD").contains(revision)
    }
  }

  def gitDirectory(checkout: Path): Path =
    gitOutput(checkout, "rev-parse", "--absolute-git-dir").map(Paths.get(_)).getOrElse(
      throw new IOException(s"Could not locate the Git directory for Chipyard checkout $checkout."))

  private def realPath(path: Path): Option[Path] =
    try Some(path.toRealPath())
    catch { case _: IOException => None }

  private def gitOutput(checkout: Path, arguments: String*): Option[String] =
    try Some(Process("git" +: arguments, checkout.toFile).!!(ProcessLogger(_ => ())).trim)
    catch { case _: IOException | _: RuntimeException => None }
}
