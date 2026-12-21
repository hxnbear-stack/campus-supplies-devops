#!/usr/bin/env bash
set -eu
python3 -m compileall -q app tests ops
ruby ops/check.rb
python3 ops/dashboard.py | cmp - monitoring/dashboard.json
PREFIX=example/campus TAG=check docker compose --profile load config -q
for script in ops/cluster.sh ops/locust.sh ops/ci.sh ops/ci-scope.sh ops/ci-cleanup.sh ops/cached-python.sh; do
  bash -n "$script"
done
PREFIX=local/campus TAG=0123456789ab-1 docker compose --project-name campus-0123456789ab-1 \
  -f compose.yaml -f ops/compose-ci.yaml config -q
python3 - <<'PY'
import re, subprocess
for body in re.findall("sh '''(.*?)'''",open('Jenkinsfile').read(),re.S):
    subprocess.run(['sh','-n'],input=body,text=True,check=True)
PY
echo 'PASS Python compilation, dashboard regeneration, Compose config and shell parsing (no Groovy or Kubernetes validation)'
