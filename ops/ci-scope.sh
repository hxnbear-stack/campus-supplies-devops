# Shared validation and explicit Compose scoping for pipeline scripts.
ci_validate_scope() {
  if [[ ! ${TAG:-} =~ ^[a-f0-9]{12}-[0-9]+$ ||
        ${RUN_ID:-} != "campus-${TAG:-}" ||
        ${COMPOSE_PROJECT_NAME:-} != "${RUN_ID:-}" ||
        ! ${PREFIX:-} =~ ^[a-z0-9][a-z0-9_-]*/campus$ ]]; then
    echo 'Refusing an invalid CI run identity or image prefix.' >&2
    return 2
  fi
}

ci_compose() {
  docker compose --project-name "$RUN_ID" -f compose.yaml -f ops/compose-ci.yaml "$@"
}
