# Trace a core with TraceDoctor

[TraceDoctor](https://github.com/EECS-NTNU/tracedoctor) streams up to 512 bits per target cycle and core from a FireSim simulation to worker threads on the host. It is a separate source project, so a workshop declares it like any other Git member.

## Declare the member

Add TraceDoctor to the workshop's `build.sbt`, pinned to a full commit ID, then run `truss resolve`.

```scala
hardwareDependencies += Member
  .git("tracedoctor", "https://github.com/EECS-NTNU/tracedoctor.git", "<40-character commit>")
  .requires(Member.chipyard("chipyard"), Member.chipyard("firesim-lib"))
```

TraceDoctor compiles against Chipyard's trace port and harness binders and against FireSim's bridge API. `Member.chipyard("firesim-lib")` selects that API from the pinned FireSim revision.

While the TraceDoctor repository is private, Git needs credentials that can read it.

## Attach it in a blueprint

Put the harness binder in front of a configuration whose tiles expose a trace port.

```scala
package myworkshop

import org.chipsalliance.cde.config.Config

class System extends Config(
  new tracedoctor.WithTraceDoctorBridge ++
  new chipyard.config.WithTraceIO ++
  new chipyard.RocketConfig)
```

## Limits

- `truss --profile firesim build` uses the Chipyard checkout in `firesim.checkout`. It does not include workshop members, so it does not build TraceDoctor into the image. Clone TraceDoctor into that checkout and follow its [README](https://github.com/EECS-NTNU/tracedoctor#use-it-in-a-chipyard-checkout).
- The bridge records a trace only under FireSim. Truss can elaborate a blueprint with the bridge, but a plain Verilator simulator has no implementation for it.
- The pinned FireSim driver for the Alveo V80 has no DMA path and returns zeros for stream reads. TraceDoctor and TracerV record no usable data on that board.
