#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  build)
    mkdir -p results .ci-wheels
    if [ "${CI_OFFLINE:-0}" != 1 ]; then
      python -m pip --disable-pip-version-check download --only-binary=:all: -r tests/requirements.txt -d .ci-wheels
    fi
    for role in web catalog orders db; do
      ROLE=$role bash ops/cached-python.sh -c 'from app import server; print("Imported role:", server.ROLE)'
    done
    bash ops/cached-python.sh -m compileall -q app tests
    ;;
  unit)
    bash ops/cached-python.sh -m pytest tests/test_services.py --junitxml=results/unit.xml
    bash ops/cached-python.sh tests/local.py
    ;;
  images)
    source ops/ci-scope.sh
    ci_validate_scope
    for role in web catalog orders db; do
      docker build --pull=false --network=none --label "org.campus-lab.run=$RUN_ID" \
        -f "app/$role/Dockerfile" -t "$PREFIX-$role:$TAG" .
    done
    mkdir -p results/update/app
    sed 's/Campus supplies/Campus supplies v2/g' app/server.py > results/update/app/server.py
    cp app/web/Dockerfile results/update/Dockerfile
    docker build --pull=false --network=none --label "org.campus-lab.run=$RUN_ID" \
      -t "$PREFIX-web:$TAG-v2" results/update
    ;;
  selenium)
    source ops/ci-scope.sh
    ci_validate_scope
    if [ "${CI_OFFLINE:-0}" = 1 ]; then
      ci_compose up --pull never -d db catalog orders web browser
    else
      ci_compose up -d db catalog orders web browser
    fi
    ci_compose exec -T web python - <<'PY'
import json
import time
import urllib.request

for _ in range(30):
    try:
        with urllib.request.urlopen("http://web:8080/ready", timeout=3) as app:
            assert app.status == 200
        with urllib.request.urlopen("http://browser:4444/status", timeout=3) as grid:
            if json.load(grid)["value"]["ready"]:
                print("PASS Web and Selenium Grid readiness")
                break
    except OSError:
        pass
    time.sleep(2)
else:
    raise SystemExit("Web or Selenium Grid unavailable")
PY
    if [ "${CI_OFFLINE:-0}" = 1 ]; then
      ci_compose run --rm --no-deps --pull never tests
    else
      ci_compose run --rm --no-deps tests
    fi
    ;;
  *) echo 'Usage: bash ops/ci.sh build|unit|images|selenium' >&2; exit 2 ;;
esac
