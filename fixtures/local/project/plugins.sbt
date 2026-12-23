val pluginVersion = sys.env.get("TRUSS_PLUGIN_VERSION").filter(_.nonEmpty).getOrElse {
  sys.error("Set TRUSS_PLUGIN_VERSION to the output of truss --version after publishing the matching plugin.")
}

addSbtPlugin("org.eecs-ntnu" % "sbt-chipyard-generator" % pluginVersion)
