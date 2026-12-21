#!/usr/bin/env bash
# Run from the project root with an approved ARM64 Grid image and wheel directory.
set -euo pipefail
result_directory=${1:?Pass a fresh directory under evidence/ containing wheels/}
case "$result_directory" in
  evidence/selenium-*) ;;
  *) echo 'Use a dedicated evidence/selenium-* directory' >&2; exit 2 ;;
esac
case "/$result_directory/" in
  */../*|*/./*) echo 'Use a path without . or .. components' >&2; exit 2 ;;
esac
export PREFIX=local/campus
export TAG=${2:?Pass a local tag shared by the four service images}
export COMPOSE_PROJECT_NAME="campus-selenium-$$"
export SELENIUM_EVIDENCE_DIRECTORY="$PWD/$result_directory"
wheel_directory="$SELENIUM_EVIDENCE_DIRECTORY/wheels"
test -d "$wheel_directory"
grid_image=selenium/standalone-chromium:4.29.0-20250303
for image in "$grid_image" python:3.13.7-slim-bookworm "$PREFIX-db:$TAG" "$PREFIX-catalog:$TAG" "$PREFIX-orders:$TAG" "$PREFIX-web:$TAG"; do
  test "$(docker image inspect "$image" --format '{{.Os}}/{{.Architecture}}')" = linux/arm64
  docker image inspect "$image" --format '{{json .RepoTags}} {{json .RepoDigests}} {{.Id}} {{.Os}}/{{.Architecture}}'
done > "$result_directory/images.txt"
mkdir "$result_directory/functional" "$result_directory/controlled-failure"
cp tests/browser.py "$result_directory/functional/browser.py"
python3 - "$result_directory" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
source = (root / "functional/browser.py").read_text()
old = 'self.assertEqual(by("item").text, "Notebook · Rs 150")'
assert source.count(old) == 1
(root / "controlled-failure/browser.py").write_text(
    source.replace(old, 'self.assertEqual(by("item").text, "Notebook · Rs 999")')
)
PY
export SELENIUM_CASE_DIRECTORY="$SELENIUM_EVIDENCE_DIRECTORY/functional"
cat > "$result_directory/compose.evidence.yaml" <<'YAML'
services:
  local-selenium-tests:
    image: python:3.13.7-slim-bookworm
    working_dir: /trial
    user: "${SELENIUM_HOST_UID}:${SELENIUM_HOST_GID}"
    environment:
      PYTHONDONTWRITEBYTECODE: "1"
      PIP_DISABLE_PIP_VERSION_CHECK: "1"
    volumes:
      - ${SELENIUM_CASE_DIRECTORY}:/trial
      - ${SELENIUM_EVIDENCE_DIRECTORY}/wheels:/wheels:ro
      - ./tests/requirements.txt:/requirements.txt:ro
    command:
      - /bin/sh
      - -ec
      - |
        python -m venv /tmp/test-venv
        /tmp/test-venv/bin/python -m pip --isolated --disable-pip-version-check install --no-index --no-cache-dir --only-binary=:all: --find-links=/wheels -r /requirements.txt
        /tmp/test-venv/bin/python -m pip freeze > installed.txt
        mkdir results
        /tmp/test-venv/bin/python -m pytest -p no:cacheprovider -s -v browser.py --junitxml=results/browser.xml
networks:
  default:
    internal: true
YAML
export SELENIUM_HOST_UID SELENIUM_HOST_GID
SELENIUM_HOST_UID=$(id -u)
SELENIUM_HOST_GID=$(id -g)
compose() {
  docker compose -f compose.yaml -f "$result_directory/compose.evidence.yaml" "$@"
}
cleanup() {
  local status=$?
  trap - EXIT
  compose logs --no-color --tail=150 > "$result_directory/compose.log" 2>&1 || true
  if ! compose down --volumes 2>&1 | tee "$result_directory/cleanup.log"; then
    status=1
  fi
  return "$status"
}
trap cleanup EXIT

compose config -q
compose up --pull never -d db catalog orders web browser
compose ps > "$result_directory/compose-ps.txt"
docker network inspect "${COMPOSE_PROJECT_NAME}_default" --format '{{.Name}} internal={{.Internal}}' > "$result_directory/network.txt"
compose exec -T web python -u - <<'PY' | tee "$result_directory/readiness.log"
import json
import time
from urllib.error import URLError
from urllib.request import urlopen

for _ in range(60):
    try:
        with urlopen("http://web:8080/ready", timeout=4) as app:
            assert app.status == 200
        with urlopen("http://browser:4444/status", timeout=4) as response:
            state = json.load(response)
            if state["value"]["ready"]:
                print("PASS Web HTTP readiness and Selenium Grid readiness")
                print(json.dumps(state, indent=2))
                break
    except (URLError, TimeoutError):
        pass
    time.sleep(2)
else:
    raise SystemExit("Compose app or Selenium Grid failed readiness")
PY

compose run --rm --no-deps --pull never local-selenium-tests \
  2>&1 | tee "$result_directory/functional/pytest.log"
# Recreate only the trial DB so the intentionally failing test starts with
# empty history and cannot inherit the functional test's reservation.
compose up --force-recreate --no-deps --pull never -d db
compose exec -T web python -u - <<'PYTHON' | tee "$result_directory/controlled-failure/fixture.log"
import json
import time
from urllib.error import URLError
from urllib.request import urlopen

for _ in range(30):
    try:
        with urlopen("http://web:8080/orders", timeout=5) as response:
            assert json.load(response) == [], "Expected fresh trial database"
            print("PASS controlled case started with empty reservation history")
        break
    except (URLError, TimeoutError):
        time.sleep(1)
else:
    raise SystemExit("Fresh trial database did not become ready")
PYTHON
export SELENIUM_CASE_DIRECTORY="$SELENIUM_EVIDENCE_DIRECTORY/controlled-failure"
set +e
compose run --rm --no-deps --pull never local-selenium-tests \
  2>&1 | tee "$result_directory/controlled-failure/pytest.log"
test_status=( "${PIPESTATUS[@]}" )
set -e
printf '%s\n' "${test_status[0]}" > "$result_directory/controlled-failure/exit-code.txt"
test "${test_status[0]}" -eq 1
test "${test_status[1]}" -eq 0

python3 - "$result_directory" <<'PY' | tee "$result_directory/verification.txt"
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

root = Path(sys.argv[1])
def result(case, image):
    folder = root / case / "results"
    suite = ET.parse(folder / "browser.xml").getroot()
    tests = suite.findall(".//testcase")
    assert len(tests) == 1, tests
    assert tests[0].get("name") == "test_reserve_and_reload"
    with (folder / image).open("rb") as screenshot:
        assert screenshot.read(8) == b"\x89PNG\r\n\x1a\n", image
    return tests[0]

functional = result("functional", "success-after-reload.png")
assert not list(child for child in functional if child.tag in {"failure", "error", "skipped"})
failure = result("controlled-failure", "failure.png").find("failure")
assert failure is not None
assert "Notebook · Rs 999" in (failure.text or "")
assert "Notebook · Rs 150" in (failure.text or "")
success_image = root / "functional/results/success-after-reload.png"
failure_image = root / "controlled-failure/results/failure.png"
assert success_image.read_bytes() != failure_image.read_bytes()
print("PASS Selenium functional case, JUnit pass and real browser screenshot after reload")
print("PASS controlled price mismatch returned pytest 1 and produced JUnit failure and PNG")
PY

cleanup
label="label=com.docker.compose.project=$COMPOSE_PROJECT_NAME"
test -z "$(docker container ls -aq --filter "$label")"
test -z "$(docker network ls -q --filter "$label")"
test -z "$(docker volume ls -q --filter "$label")"
printf 'PASS no Compose trial containers, networks, or volumes remain for %s\n' "$COMPOSE_PROJECT_NAME" | tee -a "$result_directory/verification.txt"
