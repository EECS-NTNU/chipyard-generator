"""Read-only checks of the hosts that a FireSim configuration will use for an Alveo U250 or V80.

A failure is a condition that makes FireSim stop. Anything less certain is a warning.
"""

import copy
import hashlib
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys

import yaml

SCRIPT_DIRECTORY = "/usr/local/bin"
FIRESIM_PCI_ID = "10ee:903f"
V80_PCI_CLASS = "0580"
U250 = "xilinx_alveo_u250"
V80 = "xilinx_alveo_v80"
BOARDS = {U250: "Alveo U250", V80: "Alveo V80"}
RUN_PLATFORMS = {
    "XilinxAlveoU250InstanceDeployManager": U250,
    "XilinxAlveoV80InstanceDeployManager": V80,
}

# FireSim runs commands through a login shell, so use one here to see the same PATH.
PROBE = r"""
exec 2>/dev/null
section() { printf '\n@@%s\n' "$1"; }
section vivado; command -v vivado || command -v vivado_lab
section hw_server; command -v hw_server
section vivado_version; "$(command -v vivado || command -v vivado_lab)" -version </dev/null
PATH="$PATH:/usr/sbin:/sbin"
section kernel; uname -r
section lspci; lspci -n -d 10ee:
section modules; lsmod
section xdma_file; modinfo -F filename xdma || find "/lib/modules/$(uname -r)/" -name 'xdma.ko*'
section xdma_parameters; modinfo -p xdma
section checksums; sha256sum @SCRIPTS@
section database; cat @DATABASE@
section end
"""


class Report:
    def __init__(self):
        self.failures = 0

    def ok(self, message):
        print(f"  ok       {message}")

    def warn(self, message):
        print(f"  warning  {message}")

    def fail(self, message):
        self.failures += 1
        print(f"  FAILED   {message}")


def load(path):
    return yaml.safe_load(Path(path).read_text()) or {}


def merge(base, override):
    """Combine recipe arguments the way FireSim does."""
    result = copy.deepcopy(base)
    for key, value in override.items():
        if isinstance(result.get(key), dict) and isinstance(value, dict):
            result[key] = merge(result[key], value)
        else:
            result[key] = value
    return result


def farm_arguments(deploy, section, type_key):
    recipe = load(deploy / section["base_recipe"])
    if recipe.get(type_key) != "ExternallyProvisioned":
        return {}
    return merge(recipe.get("args") or {}, section.get("recipe_arg_overrides") or {})


def run_targets(deploy, runtime_file):
    """Yield (host, platform, FPGA database) for each U250 or V80 run host."""
    runtime = load(runtime_file)
    if (runtime.get("metasimulation") or {}).get("metasimulation_enabled"):
        return
    arguments = farm_arguments(deploy, runtime["run_farm"], "run_farm_type")
    specs = {name: spec for entry in arguments.get("run_farm_host_specs", []) for name, spec in entry.items()}
    for entry in arguments.get("run_farm_hosts_to_use", []):
        for host, spec_name in entry.items():
            spec = specs[spec_name]
            platform = RUN_PLATFORMS.get(spec.get("override_platform", arguments.get("default_platform")))
            if platform and spec["num_fpgas"] > 0:
                yield host, platform, spec.get("override_fpga_db", arguments.get("default_fpga_db"))


def build_targets(deploy, build_file, recipes_file):
    """Yield (host, platform) for each U250 or V80 build. FireSim assigns hosts to builds in order."""
    build = load(build_file)
    names = build.get("builds_to_run") or []
    recipes = load(recipes_file)
    platforms = [recipes[name].get("PLATFORM") for name in names]
    if not any(platform in BOARDS for platform in platforms):
        return
    arguments = farm_arguments(deploy, build["build_farm"], "build_farm_type")
    hosts = [next(iter(host)) if isinstance(host, dict) else host for host in arguments.get("build_farm_hosts", [])]
    for host, platform in zip(hosts, platforms):
        if platform in BOARDS:
            yield host, platform


def probe(host, scripts=(), database=None):
    """Collect facts from a host over SSH without changing it. Return None if it cannot be reached."""
    script = PROBE.replace("@SCRIPTS@", " ".join(shlex.quote(f"{SCRIPT_DIRECTORY}/{name}") for name in scripts) or "/dev/null")
    script = script.replace("@DATABASE@", shlex.quote(str(database)) if database else "/dev/null")
    command = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "LogLevel=ERROR",
               "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null"]
    key = Path.home() / "firesim.pem"
    if key.is_file():
        command += ["-i", str(key)]
    command += ["--", host, "/bin/bash -l -c " + shlex.quote(script)]
    try:
        output = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, timeout=90,
                                universal_newlines=True, errors="replace").stdout
    except (OSError, subprocess.TimeoutExpired):
        return None
    facts = {}
    for block in output.split("\n@@")[1:]:
        name, _, body = block.partition("\n")
        facts[name] = body.strip()
    return facts if "end" in facts else None


def vivado_version(facts):
    match = re.search(r"\bv(\d{4}\.\d)", facts["vivado_version"])
    return match.group(1) if match else None


def firesim_cards(facts):
    """Map the PCIe address of each card running a FireSim image to its class."""
    cards = {}
    for line in facts["lspci"].splitlines():
        fields = line.split()
        if len(fields) >= 3 and fields[2].lower() == FIRESIM_PCI_ID:
            cards[short_address(fields[0])] = fields[1].rstrip(":").lower()
    return cards


def short_address(address):
    return address.lower()[5:] if address.count(":") == 2 else address.lower()


def check_scripts(report, facts, sources, required):
    installed = {}
    for line in facts["checksums"].splitlines():
        digest, _, path = line.partition("  ")
        installed[Path(path).name] = digest
    different = []
    for name, source in sources.items():
        if installed.get(name) == hashlib.sha256(source.read_bytes()).hexdigest():
            continue
        state = "differs from this manager's copy" if name in installed else "is missing or unreadable"
        different.append(name)
        (report.fail if name in required else report.warn)(f"{SCRIPT_DIRECTORY}/{name} {state} ({source}).")
    if not different:
        report.ok("FireSim host scripts match this manager.")


def check_cards(report, facts, platform, database):
    cards = firesim_cards(facts)
    matching = {address for address, pci_class in cards.items() if (pci_class == V80_PCI_CLASS) == (platform == V80)}
    if matching:
        report.ok(f"PCIe shows FireSim cards of this board type: {', '.join(sorted(matching))}.")
    elif platform == V80:
        report.fail("No V80 is running a FireSim image. Write firesim.pdi to the card's flash, then cold boot the host.")
    else:
        report.warn("No XDMA-based card is running a FireSim image.")

    try:
        addresses = [short_address(entry["bdf"]) for entry in json.loads(facts["database"])]
    except (ValueError, KeyError, TypeError, AttributeError):
        report.fail(f"The FPGA database {database} is missing or invalid. Run firesim enumeratefpgas for this board.")
        return
    wrong = [address for address in addresses if address in cards and address not in matching]
    if wrong:
        report.fail(f"The FPGA database {database} lists another board type at {', '.join(wrong)}. "
                    "Give each board its own database with override_fpga_db.")
    elif not addresses:
        report.fail(f"The FPGA database {database} is empty. Run firesim enumeratefpgas for this board.")
    else:
        report.ok(f"FPGA database {database} lists {', '.join(addresses)}.")


def check_xdma(report, facts):
    if not facts["xdma_file"]:
        report.fail(f"No XDMA module is installed for the running kernel {facts['kernel']}. "
                    "Rebuild and install the FireSim XDMA driver for it.")
    elif "poll_mode:" not in facts["xdma_parameters"]:
        report.warn(f"{facts['xdma_file']} may not be the Xilinx XDMA driver: it has no poll_mode parameter.")
    else:
        report.ok(f"XDMA module found for kernel {facts['kernel']}.")


def check_run_host(report, manager, host, platform, database):
    print(f"{BOARDS[platform]} run host {host}")
    platform_scripts = manager / "platforms" / platform / "scripts"
    sudo_scripts = manager / "deploy/sudo-scripts"
    sources = {"firesim-fpga-util.py": platform_scripts}
    if platform == V80:
        sources["firesim-v80-change-pcie-perms"] = platform_scripts
    else:
        for name in ("firesim-change-pcie-perms", "firesim-chmod-xdma-perm",
                     "firesim-load-xdma-module", "firesim-remove-xdma-module"):
            sources[name] = sudo_scripts
    # Managers from other FireSim revisions may not use every script.
    sources = {name: directory / name for name, directory in sources.items() if (directory / name).is_file()}
    facts = probe(host, sources, database)
    if facts is None:
        report.warn("Could not inspect this host over SSH. No checks ran on it.")
        return False

    check_cards(report, facts, platform, database)
    modules = {line.split()[0] for line in facts["modules"].splitlines() if line.strip()}
    required = set(sources)
    # FireSim uses one of these depending on whether XDMA is loaded at the time.
    required.discard("firesim-load-xdma-module" if "xdma" in modules else "firesim-remove-xdma-module")
    check_scripts(report, facts, sources, required)

    if not facts["vivado"] or not facts["hw_server"]:
        report.fail("Vivado or Vivado Lab, with hw_server, is not on the login shell's PATH.")
    else:
        version = vivado_version(facts)
        if platform == V80 and (version is None or version < "2025.1"):
            report.warn(f"Vivado {version or 'of unknown version'} is on PATH. FireSim documents 2025.1 for the V80.")
        else:
            report.ok(f"Vivado {version or 'of unknown version'} at {facts['vivado']}.")
    if platform == V80:
        if "ami" in modules:
            report.warn("AMD's ami driver is loaded. Unload it before running FireSim.")
    else:
        check_xdma(report, facts)
    return True


def check_build_host(report, manager, host, platform):
    print(f"{BOARDS[platform]} build host {host}")
    facts = probe(host)
    if facts is None:
        report.warn("Could not inspect this host over SSH. No checks ran on it.")
        return False
    if Path(facts["vivado"]).name != "vivado":
        report.fail("Vivado is not on the login shell's PATH.")
        return True
    version = vivado_version(facts)
    recovery = manager / "platforms" / platform / "cl_firesim/scripts/implementation_idr_ml"
    supported = sorted(path.stem for path in recovery.glob("*.tcl"))
    if version is None:
        report.warn(f"Could not read the version of {facts['vivado']}.")
    elif supported and version not in supported:
        message = (f"Vivado {version} is on PATH. FireSim supports timing recovery for this board with "
                   f"{', '.join(supported)}.")
        # The V80 flow targets one release. U250 builds that meet timing can work with others.
        (report.fail if platform == V80 else report.warn)(message)
    else:
        report.ok(f"Vivado {version} at {facts['vivado']}.")
    return True


def main(mode, manager, runtime, build, recipes):
    manager = Path(manager)
    deploy = manager / "deploy"
    report = Report()
    run_hosts = list(run_targets(deploy, runtime)) if runtime else []
    build_hosts = list(build_targets(deploy, build, recipes)) if build else []
    inspected = [check_run_host(report, manager, *target) for target in run_hosts]
    inspected += [check_build_host(report, manager, *target) for target in build_hosts]

    if report.failures:
        print(f"truss: {report.failures} FPGA host check(s) failed.", file=sys.stderr)
        if mode == "automatic":
            print("truss: Set firesim.hostCheck=off in the profile to skip these checks.", file=sys.stderr)
        return 1
    if mode == "explicit" and not inspected:
        print("truss: The selected FireSim configuration has no externally provisioned U250 or V80 hosts to check.",
              file=sys.stderr)
        return 1
    if mode == "explicit" and not all(inspected):
        print("truss: Some hosts could not be checked.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(*sys.argv[1:]))
    except (OSError, ValueError, KeyError, TypeError, AttributeError, yaml.YAMLError) as error:
        print(f"truss: Could not read the FireSim host configuration: {error!r}", file=sys.stderr)
        # FireSim reports configuration errors itself, so an automatic check does not block it.
        sys.exit(0 if sys.argv[1] == "automatic" else 1)
