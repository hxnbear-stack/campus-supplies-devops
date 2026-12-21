#!/usr/bin/env bash
set -euo pipefail
source ops/ci-scope.sh
ci_validate_scope

failed=0
if ! ci_compose down --volumes; then
  echo 'Compose teardown failed.' >&2
  failed=1
fi
for kind in container network volume; do
  list_flags=(-q --filter "label=com.docker.compose.project=$RUN_ID")
  if [ "$kind" = container ]; then
    list_flags+=(-a)
  fi
  if ! remaining=$(docker "$kind" ls "${list_flags[@]}"); then
    echo "Cannot verify Compose $kind cleanup." >&2
    failed=1
    continue
  fi
  if [ -n "$remaining" ]; then
    echo "Compose $kind resources still exist for $RUN_ID." >&2
    failed=1
  else
    printf 'Verified no Compose %ss remain for %s\n' "$kind" "$RUN_ID"
  fi
done

# A partial bootstrap also leaves a state marker, before Minikube is invoked.
if [ -f results/cluster-state/owner ]; then
  if ! bash ops/cluster.sh cleanup; then
    echo 'Minikube cleanup needs review.' >&2
    failed=1
  fi
fi

for suffix in "db:$TAG" "catalog:$TAG" "orders:$TAG" "web:$TAG" "web:$TAG-v2"; do
  image="$PREFIX-$suffix"
  if image_owner=$(docker image inspect "$image" --format '{{index .Config.Labels "org.campus-lab.run"}}' 2>/dev/null); then
    if [ "$image_owner" != "$RUN_ID" ]; then
      printf 'Refused to remove image %s with a different or missing owner\n' "$image" >&2
      failed=1
      continue
    fi
    if ! docker image rm "$image"; then
      failed=1
      continue
    fi
  fi
  if docker image inspect "$image" >/dev/null 2>&1; then
    printf 'Image tag still exists: %s\n' "$image" >&2
    failed=1
  else
    printf 'Verified image tag absent: %s\n' "$image"
  fi
done

exit "$failed"
