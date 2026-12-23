# Writing a fixture for a custom hardware member

A fixture is a small, reproducible example used to exercise a specific behavior. In this repository, `fixtures/` contains Truss workshops and supporting source projects used by the acceptance tests. A fixture workshop uses the same `build.sbt`, dependency lock, and blueprint layout as any Truss workshop. A blueprint is one system configuration within that workshop. A replacement fixture can put the stock system and the replacement in two blueprints so both can run the same workload against the same dependency lock. [Chipyard acceptance tests](../tests/acceptance/README.md)

The BOOM branch target buffer (BTB) fixture tests whether a blueprint can install a different predictor bank through BOOM v3’s configuration hook. Its replacement subclasses the stock bank, sets its dimensions to 64 sets and four ways, and prints a message on the first committed taken-branch update. This gives the test observable evidence that BOOM instantiated the replacement and sent it an update. [BTB fixture](../fixtures/boom-btb)

## Create the workshop and pick the host hook

With Truss and the Chipyard toolchain set up, run `truss create-workshop my-structure` for a fresh workshop. If you are replacing a BOOM v3 BTB, you can start with a copy of the working fixture. Run these commands from the Truss checkout.

```bash
workshops=$(mktemp -d)
TRUSS_PLUGIN_VERSION=$(truss --version)
export TRUSS_PLUGIN_VERSION
cp -R fixtures/boom-btb "$workshops/my-btb"
cd "$workshops/my-btb"
```

Choose the host configuration and identify the hook that constructs or attaches your member. Put the pinned platform and the member dependencies in `build.sbt`. For BOOM, the fixture uses `hardwareDependencies := Seq(Member.chipyard("boom"))`. For a member outside the core, choose the attachment or binder provided by its host. Check the hook against the pinned source revision before writing the adapter. [Declare members and blueprints](../README.md#declare-members-and-blueprints) · [BTB build declaration](../fixtures/boom-btb/build.sbt) · [Harness binder example](../fixtures/wrapper-consumer/config/default/System.scala)

## Write the member and its adapter

1. Put reusable hardware and its parameters under `src/main/scala`. Use a named Scala package and keep exactly one `Module.scala` with a top-level `object Module` if the workshop has optional integrations. Replace the generated starter file if you add your own `Module.scala`. The package declaration in this file determines the integration namespace. If the member can elaborate independently, expose a `Module.create()` factory callable with no arguments and use `truss standalone` to generate its RTL. The BTB fixture’s `Module` object supplies dimensions. Its host-dependent predictor bank is defined in the adapter. [BTB parameters](../fixtures/boom-btb/src/main/scala/btbfixture/Module.scala) · [Standalone factory example](../fixtures/select/src/main/scala/selectfixture/Module.scala)
2. Put host-specific wiring under `integrations/<unit>/src/main/scala`, use a Scala identifier for `<unit>`, and declare the adapter’s package as `<module-package>.integrations.<unit>`. For the BTB, `Module.scala` declares `package btbfixture`, the unit directory is `integrations/boom`, and the adapter declares `package btbfixture.integrations.boom`. If you rename the module package, update both the adapter package and the blueprint’s import. [Integration layout](../README.md#standalone-members-and-joints)
3. Make the adapter install the hardware through the host hook. In the BTB fixture, `WithFixtureBTB` updates the BOOM v3 tiles’ `branchPredictor` factory. It instantiates `FixtureBTB` and preserves the other banks and their response chain, including the micro-BTB. When adapting your own BTB, satisfy BOOM’s `BranchPredictorBank` interface, including its staged responses and update path. The fixture reports a diagnostic for hosts without a BOOM v3 tile. [BOOM adapter](../fixtures/boom-btb/integrations/boom/src/main/scala/WithFixtureBTB.scala)

## Define the baseline and custom blueprints

Give each blueprint a `config/<blueprint>/System.scala` file with a top-level `System` class in a named package. Use the stock host configuration in `baseline`. In `custom`, import the adapter by name and compose its fragment to the left of the same base configuration so the fragment can override the host parameters. Truss uses the named import to select the optional integration’s sources. A wildcard import alone cannot select the unit. [Stock BOOM baseline](../fixtures/boom-btb/config/baseline/System.scala) · [Custom blueprint](../fixtures/boom-btb/config/custom/System.scala)

```scala
package btbfixture

import btbfixture.integrations.boom.WithFixtureBTB
import org.chipsalliance.cde.config.Config

class System extends Config(new WithFixtureBTB ++ new chipyard.SmallBoomV3Config)
```

## Verify the fixture

From the workshop root, resolve and verify the dependencies, then elaborate each blueprint to check that both configurations build. The directory under `config/` supplies the blueprint name. For example, use `truss compile litebtb` for `config/litebtb/System.scala`, or `truss build litebtb` to produce a simulator for `truss run`. Keep the resulting `hardware.lock` with the workshop for repeatable builds.

```bash
truss blueprints
truss resolve
truss verify
truss compile baseline
truss compile custom
```

Run both blueprints with the same compatible RISC-V ELF. Choose a workload that exercises the structure and check a result specific to that behavior, such as an assertion or a simulation marker. The BTB fixture uses a branch loop and expects `*** PASSED ***` in both runs. With verbose simulation enabled, the custom run also reports `Custom BTB trained a taken branch`. [Build and run the branch workload](truss-btb.md#run-both-systems-with-the-same-program)

Use the generated RTL to verify that the baseline instantiates the stock member and the custom system instantiates the replacement. Check `run.json` under `sourceSelection.activeScalaSources` to confirm the adapter was compiled for `custom` and omitted from `baseline`. If you add the fixture to this repository’s acceptance suite, keep the workload and checks alongside the acceptance scripts. The BTB acceptance check also builds an `unsupported` blueprint against Rocket and checks for the missing-hook diagnostic. [RTL and manifest checks](truss-btb.md#verify-which-btb-was-generated) · [BTB acceptance script](../tests/acceptance/generator-simulation.sh)

To record effective settings, call `truss.ElaborationParameters.report` in the workshop's system or integration code when it instantiates the hardware. Pass a component name and named JSON values, such as `"sets" -> JInt(params.nSets)` with `org.json4s.JInt`. Use the same parameters that the constructor receives. Include a tile or instance identifier when components can have different settings. Successful system builds list the reports under `parameters` in the build's `run.json`. A blueprint with no reports has an empty `parameters` object. The simulation manifest links to the build it used. [BTB reporting example](../fixtures/boom-btb/integrations/boom/src/main/scala/WithFixtureBTB.scala)
