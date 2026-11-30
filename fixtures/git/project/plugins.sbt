val pluginVersion = sys.env.get("PRESOLVE_PLUGIN_VERSION").filter(_.nonEmpty).getOrElse {
  sys.error("Set PRESOLVE_PLUGIN_VERSION to the output of presolve --version after publishing the matching plugin.")
}

addSbtPlugin("org.eecs-ntnu" % "sbt-chipyard-generator" % pluginVersion)
