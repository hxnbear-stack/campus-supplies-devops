# Campus supplies: CSC418 DevOps lab

A small campus-supplies reservation app used to demonstrate a full DevOps pipeline: Jenkins CI/CD, Docker images on Docker Hub, Kubernetes (Minikube) with autoscaling, Prometheus and Grafana monitoring, and Locust load tests.

## Application

`app/server.py` is one Python standard-library HTTP server. The `ROLE` environment variable sets which of four roles it plays:

| Role | Purpose |
|---|---|
| `web` | Browser page and public API |
| `catalog` | Item and price lookups |
| `orders` | Reservation handling |
| `db` | SQLite storage on a persistent volume |

Upstream calls reuse one HTTP connection per service. Each role exposes `/health`, `/ready` and Prometheus `/metrics`.

## Repository layout

| Path | Contents |
|---|---|
| `Jenkinsfile` | Declarative pipeline: build, unit and HTTP tests, image builds, Selenium test, optional publish, deploy, experiments and cleanup |
| `app/` | Server code and one Dockerfile per role |
| `tests/` | Unit tests, local HTTP workflow, Selenium browser test, Locust load profile |
| `k8s/` | Deployments, Services, persistent volume claim and Web HPA |
| `monitoring/` | kube-prometheus-stack values, PodMonitor and the Grafana dashboard |
| `ops/` | Shell and Python helpers called by the pipeline and for local checks |
| `compose.yaml` | Local Docker Compose stack |

## Running locally

```bash
python3 -m unittest discover -s tests
python3 tests/local.py
bash ops/verify-local.sh
docker compose up --build
```

## Pipeline

The Jenkins agent label is `campus-linux`. With the `RUN_EXTERNAL_LAB` parameter off, the pipeline only builds and tests. With it on, it also:

- pushes the four images to Docker Hub as `$HUB_USER/campus-<role>`, using the `campus-hub` username-and-password credential;
- deploys them to a disposable Minikube cluster with monitoring;
- runs Locust at 1, 4 and 12 users with a fixed replica count and with the HPA;
- holds the cluster for 15 minutes for screenshots, then removes it.

Builds are triggered by a GitHub push webhook.

The Jenkins controller runs on an AWS EC2 free-tier instance; pushes to `main` trigger it through a GitHub webhook.
