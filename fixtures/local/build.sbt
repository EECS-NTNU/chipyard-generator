enablePlugins(ChipyardPlugin)

name := "local-hardware-fixture"

hardwareDependencies := Seq(Member.local("custom-cache", baseDirectory.value / "generator"))
