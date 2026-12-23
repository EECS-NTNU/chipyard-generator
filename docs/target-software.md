# Generate workloads for Truss systems

Build target software with the Chipyard toolchain selected by your workshop. Truss builds the Verilator simulator and runs a workload you supply as a RISC-V ELF.

## Open the software environment

From your workshop on the host, run `truss software setup` once if you plan to use FireMarshal. It initializes FireMarshal in the writable Chipyard checkout matching your workshop's `chipyardVersion`. See upstream for host dependencies. [FireMarshal setup](https://github.com/firesim/FireMarshal#setup)

Run `truss software shell` to activate the selected Chipyard Conda environment. The shell puts the RISC-V tools on `PATH` and, when FireMarshal is available, exposes `marshal` and `FIREMARSHAL_DIR`. For bare-metal builds, you can open the shell as soon as the Chipyard toolchain is installed.

## Generate the workload

- **Linux kernel and root filesystem.** Start with FireMarshal's `br-base.json` Buildroot workload. The quick start covers building and launching it in QEMU. The kernel settings cover configuration fragments and custom source trees. [FireMarshal quick start](https://firemarshal.readthedocs.io/en/stable/Tutorials/quickstart.html) · [Kernel settings](https://firemarshal.readthedocs.io/en/stable/workloadConfig.html#linux)
- **Linux userspace programs.** Use a custom FireMarshal workload to package executables and data in the guest root filesystem. See the workload reference for `files` and `overlay`, the `host-init` build hook, and `command` or `run` for automatic execution at boot. [Custom workload tutorial](https://firemarshal.readthedocs.io/en/stable/Tutorials/custom.html) · [Workload specification](https://firemarshal.readthedocs.io/en/stable/workloadConfig.html)
- **Bare-metal programs.** Build a RISC-V ELF for the Chipyard simulation harness. [Chipyard bare-metal guide](https://chipyard.readthedocs.io/en/1.14.0/Software/Baremetal.html) · [Truss bare-metal example](truss-btb.md#run-both-systems-with-the-same-program)

For Truss's Verilator flow, build Linux with FireMarshal's `--no-disk` option. It embeds the root filesystem in the boot ELF. Use the `*-bin-nodisk` file under `$FIREMARSHAL_DIR/images/chipyard/` as your payload. [FireMarshal command reference](https://firemarshal.readthedocs.io/en/stable/commands.html#d-no-disk)

## Run on a Truss system

From a resolved workshop, replace `baseline` with your blueprint name and set `payload` to your bare-metal ELF or Linux boot ELF. For a container run, place the ELF in the mounted workshop.

```bash
payload=./path/to/workload.elf
truss build baseline
truss run baseline "$payload"
```

For Linux, preload the ELF and allow more cycles for boot.

```bash
LOADMEM=1 timeout_cycles=1000000000 truss run baseline "$payload"
```

Truss uses Chipyard's `run-binary-fast` target with simulator input redirected from `/dev/null`. For an interactive console, launch the simulator printed by `truss build` directly. Linux boot is outside the current Truss acceptance coverage. [Chipyard RTL simulation](https://chipyard.readthedocs.io/en/1.14.0/Simulation/Software-RTL-Simulation.html) · [Truss acceptance tests](../tests/acceptance/README.md)
