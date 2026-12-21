#!/usr/bin/env bash
# Run from the project root after the two documented base images are present.
set -euo pipefail
export TAG="trial-$$"
export PREFIX=local/campus
export COMPOSE_PROJECT_NAME="campus-$TAG"
result_directory=${1:-results/$TAG}
case "$result_directory" in
  evidence/*|results/*) ;;
  *) echo 'Choose an output directory under evidence/ or results/' >&2; exit 2 ;;
esac
case "/$result_directory/" in
  */../*|*/./*) echo 'Use a project-relative output path without . or ..' >&2; exit 2 ;;
esac
mkdir -p "$result_directory"
export LOCUST_RESULT_DIRECTORY="$PWD/$result_directory"

# All images used here are either present on the engine or built locally.
docker image inspect python:3.13.7-slim-bookworm locustio/locust:2.32.10 \
  --format '{{json .RepoTags}} {{json .RepoDigests}} {{.Os}}/{{.Architecture}}' \
  | tee "$result_directory/images.txt"
for role in db catalog orders web; do
  docker build --pull=false --network=none -f "app/$role/Dockerfile" \
    -t "$PREFIX-$role:$TAG" . 2>&1 | tee "$result_directory/build-$role.log"
done

cleanup() {
  local status=$?
  trap - EXIT
  docker compose logs --no-color --tail=60 > "$result_directory/compose-tail.log" 2>&1 || true
  if ! docker compose down --volumes 2>&1 | tee "$result_directory/cleanup.log"; then
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT
docker compose up --pull never -d db catalog orders web
docker compose ps | tee "$result_directory/compose-ps.txt"

docker compose exec -T web python -u - workflow < ops/container-smoke.py \
  2>&1 | tee "$result_directory/workflow.log"
docker compose stop db
docker compose exec -T web python -u - outage < ops/container-smoke.py \
  2>&1 | tee -a "$result_directory/workflow.log"
docker compose start db
docker compose exec -T web python -u - recovery < ops/container-smoke.py \
  2>&1 | tee -a "$result_directory/workflow.log"

workload_status=0
for users in 1 4 12; do
  docker compose run --rm --no-deps --pull never --user "$(id -u):$(id -g)" locust -f /test/locustfile.py \
    --headless -H http://web:8080 -u "$users" -r 2 -t 60s --csv-full-history \
    --csv "/results/local-$users" --html "/results/local-$users.html" \
    2>&1 | tee "$result_directory/locust-$users.log" || workload_status=1
done
exit "$workload_status"
