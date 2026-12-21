#!/usr/bin/env bash
set -euo pipefail
source ops/ci-scope.sh
ci_validate_scope
ctx="$RUN_ID"
cluster_state="$PWD/results/cluster-state"
export MINIKUBE_HOME="$cluster_state"
export KUBECONFIG="$cluster_state/kubeconfig"
export MINIKUBE_WANTUPDATENOTIFICATION=false
export MINIKUBE_WANTREPORTERRORPROMPT=false
k(){ kubectl --cache-dir "$cluster_state/kubectl-cache" --context "$ctx" -n campus-lab "$@"; }
chart(){ helm --kube-context "$ctx" -n campus-lab "$@"; }
owned(){ [ "$(k --request-timeout=10s get namespace campus-lab -o jsonpath='{.metadata.labels.run}')" = "$RUN_ID" ]; }
case "$1" in
deploy)
  if docker container inspect "$ctx" >/dev/null 2>&1 || docker network inspect "$ctx" >/dev/null 2>&1; then
    echo "Refusing to reuse an existing cluster resource with name $ctx" >&2
    exit 1
  fi
  mkdir "$cluster_state"
  printf '%s\n' "$RUN_ID" > "$cluster_state/owner"
  touch "$KUBECONFIG"
  # Sized for an m7i-flex.large host (2 vCPU, 8 GiB) that also runs Jenkins and Selenium.
  # The full stack with monitoring ran locally in 2.8 GiB; override for larger hosts.
  minikube start -p "$ctx" --driver=docker --cpus="${MINIKUBE_CPUS:-2}" --memory="${MINIKUBE_MEMORY:-4096}" --kubernetes-version=v1.37.4 \
    --listen-address=127.0.0.1 --keep-context --auto-update-drivers=false
  minikube -p "$ctx" addons enable metrics-server
  k create namespace campus-lab
  k label namespace campus-lab run="$RUN_ID"
  sed "s/metadata: {name: campus-lab-data}/metadata: {name: campus-lab-data, labels: {run: $RUN_ID}}/" k8s/storage.yaml | k create -f -
  for app in db catalog orders web; do
    sed "s|PREFIX|$PREFIX|g;s/TAG/$TAG/g" k8s/"$app".yaml | k create -f -
    k rollout status deployment/"$app" --timeout=180s
  done
  # Grafana mounts this ConfigMap (phase-b-values.yaml), so it must exist before the chart installs.
  k create configmap campus-dashboard --from-file=monitoring/dashboard.json
  chart install campus kube-prometheus-stack --repo https://prometheus-community.github.io/helm-charts --version 96.9.1 \
    -f monitoring/values.yaml -f monitoring/phase-b-values.yaml --wait --timeout 10m
  k create -f monitoring/scrape.yaml
  k run client --image="$PREFIX-web:$TAG" --restart=Never --command -- sleep 3600
  k wait --for=condition=Ready pod/client --timeout=120s
  for app in db orders web catalog; do
    k exec client -- python -c "import urllib.request as u; print(u.urlopen('http://$app:8080/ready',timeout=6).read())"
  done
  ;;
experiment)
  owned
  k run load --image=locustio/locust:2.32.10 --restart=Never --command -- sleep 3600
  k wait --for=condition=Ready pod/load --timeout=180s
  k exec -i load -- sh -c 'cat > /tmp/locustfile.py' < tests/locustfile.py
  load(){
    local phase=$1 users base ext status
    for users in 1 4 12; do
      base="$phase-$users"
      date -u >> "results/$base.log"
      status=0
      k exec load -- locust -f /tmp/locustfile.py --headless -H http://web:8080 \
        -u "$users" -r 2 -t 120s --csv-full-history --csv "/tmp/$base" \
        --html "/tmp/$base.html" >> "results/$base.log" 2>&1 || status=$?
      for ext in _stats.csv _stats_history.csv _failures.csv _exceptions.csv .html; do
        k exec load -- cat "/tmp/$base$ext" > "results/$base$ext"
      done
      date -u >> "results/$base.log"
      if (( status != 0 )); then echo "$base failed" >> results/load-errors.txt; fi
    done
  }
  sample(){
    while true; do
      date -u
      k get deploy/web
      k get hpa || true
      k top pods || true
      sleep 10
    done
  }
  sample > results/scaling.log 2>&1 &
  sampler=$!
  trap 'kill "$sampler" 2>/dev/null || true' EXIT
  load fixed
  k create -f k8s/hpa.yaml
  load elastic
  k describe hpa web > results/hpa.txt
  k get pods -l app=web -o wide > results/before.txt
  victim=$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}')
  k exec client -- python -u -c '
import time, urllib.request as u
for i in range(300):
    try:
        print(time.time(),u.urlopen("http://web:8080/item",timeout=2).status)
    except OSError as e:
        print(time.time(),"FAIL",e)
    time.sleep(.5)' > results/availability.log &
  probe=$!
  sleep 3
  k delete pod "$victim" --wait=true
  k wait --for=condition=Ready pods -l app=web --timeout=120s
  k rollout status deploy/web --timeout=120s
  k get pods -l app=web -o wide > results/recovered.txt
  k set image deployment/web web="$PREFIX-web:$TAG-v2"
  k rollout status deploy/web --timeout=120s
  k get deploy web -o wide > results/updated.txt
  wait "$probe"
  k exec client -- python -c 'import urllib.request as u; assert b"Campus supplies v2" in u.urlopen("http://web:8080/").read()'
  test ! -s results/load-errors.txt
  if grep FAIL results/availability.log; then exit 1; fi
  ;;
cleanup)
  test "$(cat "$cluster_state/owner")" = "$RUN_ID"
  if docker container inspect "$ctx" >/dev/null 2>&1; then
    test "$(docker container inspect "$ctx" --format '{{index .Config.Labels "name.minikube.sigs.k8s.io"}}')" = "$ctx"
  fi
  if docker network inspect "$ctx" >/dev/null 2>&1; then
    test "$(docker network inspect "$ctx" --format '{{index .Labels "name.minikube.sigs.k8s.io"}}')" = "$ctx"
  fi
  # Deleting the dedicated profile also removes its release, CRDs and local PV.
  # Avoid a separate Helm wait on the same finalizers that delayed local teardown.
  minikube -p "$ctx" delete
  if docker network inspect "$ctx" >/dev/null 2>&1; then
    test "$(docker network inspect "$ctx" --format '{{index .Labels "name.minikube.sigs.k8s.io"}}')" = "$ctx"
    test "$(docker network inspect "$ctx" --format '{{len .Containers}}')" = 0
    docker network rm "$ctx"
  fi
  test -z "$(docker container ls -aq --filter "name=^/$ctx$")"
  test -z "$(docker network ls -q --filter "name=^$ctx$")"
  test ! -d "$cluster_state/.minikube/profiles/$ctx"
  echo "Verified dedicated cluster profile, node and network absent: $ctx"
  ;;
*) exit 2;;
esac
