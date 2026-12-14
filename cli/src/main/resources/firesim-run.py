import fcntl
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import uuid

import yaml


def run_workload(executable, runtime, hwdb, recipes, workload, pass_marker):
    """Program the configured run farm and leave its results in FireSim's results directory."""
    deploy = Path(executable).parent
    runtime_config = yaml.safe_load(Path(runtime).read_text())
    farm_recipe = deploy / runtime_config["run_farm"]["base_recipe"]
    if yaml.safe_load(farm_recipe.read_text())["run_farm_type"] != "ExternallyProvisioned":
        raise ValueError("Presolve FireSim runs require an externally provisioned run farm.")
    if runtime_config["metasimulation"]["metasimulation_enabled"]:
        raise ValueError("Disable metasimulation in the runtime configuration to use an FPGA.")

    descriptor = json.loads(Path(workload).read_text())
    outputs = descriptor.setdefault("common_simulation_outputs", [])
    if "uartlog" not in outputs:
        outputs.append("uartlog")
    tag = "presolve-" + uuid.uuid4().hex
    with (deploy / ".presolve-run.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with tempfile.TemporaryDirectory(prefix=f"{tag}-", dir=deploy / "workloads") as staging:
            staging = Path(staging)
            workload_file = staging / "workload.json"
            workload_file.write_text(json.dumps(descriptor))
            runtime_config["workload"]["workload_name"] = str(workload_file.relative_to(deploy / "workloads"))
            runtime_config["workload"]["suffix_tag"] = tag
            runtime_file = staging / "runtime.yaml"
            runtime_file.write_text(yaml.safe_dump(runtime_config))
            arguments = ["-c", str(runtime_file), "-a", hwdb, "-r", recipes]
            for task in ("infrasetup", "runworkload"):
                subprocess.run([executable, task, *arguments], cwd=deploy, check=True)

        results = list((deploy / "results-workload").glob(f"*-{tag}"))
        if len(results) != 1:
            raise ValueError("FireSim did not produce a results directory for this run.")
        print(f"FireSim workload results: {results[0]}")
        logs = sorted(results[0].rglob("uartlog"))
        if not logs:
            raise ValueError("FireSim did not collect a UART log for this run.")
        for log in logs:
            print(f"FireSim UART log: {log}")
            if pass_marker:
                with log.open(errors="replace") as stream:
                    if not any(pass_marker in line for line in stream):
                        raise ValueError(f"Expected workload pass marker {pass_marker!r} was missing from {log}.")


if __name__ == "__main__":
    try:
        run_workload(*sys.argv[1:])
    except subprocess.CalledProcessError as error:
        print(f"presolve: FireSim {error.cmd[1]} failed (exit {error.returncode}).", file=sys.stderr)
        sys.exit(error.returncode if error.returncode >= 0 else 128 - error.returncode)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, yaml.YAMLError) as error:
        sys.exit(f"presolve: FireSim workload: {error}")
