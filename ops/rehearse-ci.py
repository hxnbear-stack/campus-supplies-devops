"""Run the Jenkins shell stages against cached artifacts in a scratch workspace."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("wheels", type=Path, help="Existing PyPI wheel directory")
parser.add_argument("evidence", type=Path, help="New project evidence directory")
options = parser.parse_args()
root = Path.cwd()
wheels = options.wheels.resolve()
evidence = options.evidence.resolve()
if not wheels.is_dir() or not list(wheels.glob("pytest-8.3.5-*.whl")):
    raise SystemExit("Cached pytest wheels are missing")
evidence.mkdir()
scratch_base = root / "results"
scratch_base.mkdir(exist_ok=True)

def invoke(args, name, timeout, cwd, env):
    with (evidence / name).open("ab") as log:
        process = subprocess.Popen(args, cwd=cwd, env=env, stdout=log,
                                   stderr=subprocess.STDOUT, start_new_session=True)
        try:
            status = process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait(timeout=5)
            status = 124
        log.write(f"\nStage exit code: {status}\n".encode())
    return status

def check_xml(path, cases, failures):
    suite = ET.parse(path)
    assert len(suite.findall(".//testcase")) == cases
    assert len(suite.findall(".//failure")) == failures
    assert not suite.findall(".//error")

def run_identity(label):
    nonce = hashlib.sha256(f"{label}-{time.time_ns()}".encode()).hexdigest()[:12]
    tag = nonce + "-1"
    run = "campus-" + tag
    return dict(os.environ, CI_OFFLINE="1", TAG=tag, RUN_ID=run,
                COMPOSE_PROJECT_NAME=run, PREFIX="local/campus")

base_image = "python:3.13.7-slim-bookworm"
browser_image = "selenium/standalone-chromium:4.29.0-20250303"
with tempfile.TemporaryDirectory(prefix="ci-rehearsal-", dir=scratch_base) as directory:
    scratch = Path(directory)
    for folder in ("app", "ops", "tests"):
        shutil.copytree(root / folder, scratch / folder,
                        ignore=shutil.ignore_patterns("__pycache__", "*.db"))
    for file in (".dockerignore", "compose.yaml"):
        shutil.copyfile(root / file, scratch / file)
    # Temporary volume fixture checks the production cleanup's --volumes path.
    overlay = scratch / "ops/compose-ci.yaml"
    overlay.write_text(overlay.read_text().replace("services:\n", """services:
  db:
    volumes:
      - cleanup-probe:/cleanup-probe
""",1)+ "\nvolumes:\n  cleanup-probe: {}\n")
    shutil.copytree(wheels, scratch / ".ci-wheels")
    run_env = run_identity("passing")
    run = run_env["RUN_ID"]
    print(f"CI shell rehearsal {run}", flush=True)

    def inside(stage, env, log_name, timeout=100):
        return invoke([
            "docker", "run", "--rm", "--pull", "never", "--network", "none",
            "--name", env["RUN_ID"] + "-" + stage,
            "--label", "org.campus-lab.run=" + env["RUN_ID"],
            "--user", f"{os.getuid()}:{os.getgid()}",
            "-v", f"{scratch}:/repo", "-v", f"{wheels}:/repo/.ci-wheels:ro",
            "-e", "CI_OFFLINE=1", "-w", "/repo", base_image,
            "bash", "ops/ci.sh", stage,
        ], log_name, timeout, scratch, env)

    def require(stage, status):
        if status:
            raise SystemExit(f"{stage} failed with exit {status}; see {evidence}")
        print(f"PASS {stage}", flush=True)

    try:
        require("cached image preflight", invoke(["docker","image","inspect",base_image,browser_image,
                "--format","{{.RepoTags}} {{.Id}} {{.Architecture}}"], "cached-images.log", 15, scratch, run_env))
        require("build", inside("build", run_env,"build.log"))
        require("unit and HTTP integration", inside("unit",run_env,"unit.log"))
        require("five image builds", invoke(["bash","ops/ci.sh","images"],"images.log",100,scratch,run_env))
        require("Selenium workflow", invoke(["bash","ops/ci.sh","selenium"],"selenium.log",165,scratch,run_env))
        check_xml(scratch/"results/unit.xml", 9, 0)
        check_xml(scratch/"results/browser.xml", 1, 0)
        require("verified Compose fixture volume", invoke(["docker","volume","inspect",
                run+"_cleanup-probe","--format","{{.Name}} {{.Labels}}"],"fixture-before-cleanup.log",15,scratch,run_env))
    finally:
        for name in ("unit.xml","browser.xml","success-after-reload.png","failure.png"):
            asset = scratch/"results"/name
            if asset.is_file():
                shutil.copyfile(asset,evidence/name)
        require("automated scoped cleanup",invoke(["bash","ops/ci-cleanup.sh"],"cleanup.log",75,scratch,run_env))
    require("idempotent cleanup",invoke(["bash","ops/ci-cleanup.sh"],"cleanup-repeat.log",45,scratch,run_env))

    controlled = run_identity("controlled-failure")
    test_source = scratch/"tests/test_services.py"
    text = test_source.read_text()
    assert text.count("'Reserve one'") == 1
    test_source.write_text(text.replace("'Reserve one'","'INTENTIONAL MISMATCH'"))
    result = inside("unit",controlled,"controlled-unit.log")
    check_xml(scratch/"results/unit.xml", 9, 1)
    shutil.copyfile(scratch/"results/unit.xml",evidence/"controlled-unit.xml")
    assert result == 1, f"Expected deliberate pytest exit 1, received {result}"
    # Stop at the same stage boundary used by the Jenkinsfile.
    with (evidence/"controlled-gate.txt").open("w") as result_file:
        result_file.write(f"Controlled unit stage exited {result}. Image and browser commands were skipped.\n")
        for role in ("web","db","catalog","orders"):
            tag = f"{controlled['PREFIX']}-{role}:{controlled['TAG']}"
            assert subprocess.run(["docker","image","inspect",tag],capture_output=True,timeout=10).returncode != 0
        result_file.write("Verified that no images for the controlled-failure run were created.\n")
    print("PASS controlled unit failure stopped downstream local commands",flush=True)
