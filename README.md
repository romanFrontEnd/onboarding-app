# onboarding-app

Reference implementation for Jira ticket **B2-5095**: two Quarkus services talking HTTP, deployed to a local minikube cluster and managed declaratively by ArgoCD from this repository.

- **service-a** (caller): `GET /api/v1/combined?name=Roman` calls service-b and returns a combined result.
- **service-b** (callee): `GET /api/v1/hello?name=Roman` returns a greeting.

```mermaid
graph TD
    Dev[Developer] -->|git push| GH[GitHub romanFrontEnd/onboarding-app, branch main]
    Dev -->|minikube image load, tag = pom version + git short SHA| MK[minikube, Docker driver]
    Argo[ArgoCD v3.6.3] -->|poll and sync| GH
    Argo --> A[service-a]
    Argo --> B[service-b]
    A -->|HTTP, Service DNS http://service-b| B
```

## Prerequisites

Docker Desktop (running), `minikube`, `kubectl`, `git`, Maven, JDK 21. `gh` is only needed for `release.sh --push`.
The scripts pick JDK 21 on macOS with `/usr/libexec/java_home -v 21`; set `JAVA_HOME` yourself on other systems.

## Quick start

```bash
make up          # minikube profile "onboarding", ArgoCD (pinned), both images, root Application
make status      # ArgoCD applications and pods
make forward     # service-a on http://localhost:8080 (port-forward)
curl -H "X-Transaction-Id: demo-1" "http://localhost:8080/api/v1/combined?name=Roman"
make down        # deletes the minikube profile and everything in it
```

`make up` builds each image at the tag pinned in Git, loads it into the cluster, then applies `deploy/argocd/root.yaml`. A tag pinned in Git always exists in the cluster before ArgoCD deploys it.

## Verify the acceptance criteria

| AC | How to see it |
|---|---|
| 1 Service DNS, URL is config | `kubectl -n onboarding get deploy service-a -o yaml` shows `SERVICE_B_URL=http://service-b` |
| 2 Probes | Deployments declare `/q/health/ready` and `/q/health/live`. service-a stays ready when service-b is down |
| 3 Slow or unavailable service-b | `make service-down SERVICE=service-b`, then call service-a: 503 `SERVICE_B_UNAVAILABLE`. See "Demo scenarios" |
| 4 Immutable tags | `make release SERVICE=service-b ARGS="--push"` builds, loads, pins the new tag in Git; ArgoCD rolls it out |
| 5 Applications in Git | `deploy/argocd/`; `make status` shows Synced and Healthy |
| 6 Overlays | `deploy/overlays/local` (deployed) and `deploy/overlays/example` (2 replicas, DEBUG log, 3000 ms timeout): `kubectl kustomize deploy/overlays/example/service-a` |
| 7 Tracing | the `X-Transaction-Id` header is propagated, logged and attached to spans as `transaction.id`; one is generated when absent. See "Tracing with Jaeger" |
| 8 Tests without service-b | `cd services/service-a && mvn test` (WireMock) |
| 9 Reproducible | `make up` from a clean machine with the prerequisites above |
| 10 Credentials never committed | see "Private repository" below |

## Demo scenarios

### Send a request and trace it

```bash
make forward &                                                    # service-a on http://localhost:8080
kubectl -n onboarding port-forward svc/jaeger 16686:16686 &       # Jaeger UI on http://localhost:16686
curl -H "X-Transaction-Id: demo-3" "http://localhost:8080/api/v1/combined?name=Roman"
```

In Jaeger pick service `service-a`, put `transaction.id=demo-3` in the Tags box and click Find Traces. The trace has 5 spans across both services: `GET /api/v1/combined`, `getCombined`, the client call `GET /api/v1/hello`, then `GET /api/v1/hello` and `getHello` in service-b. Only requests sent after the `transaction.id` change are searchable this way.

### Tracing with Jaeger

Jaeger all-in-one is deployed by ArgoCD (`deploy/base/jaeger`, `deploy/overlays/local/jaeger`, `deploy/argocd/apps/jaeger.yaml`). Both services export OTLP/HTTP to `http://jaeger:4318` (`QUARKUS_OTEL_EXPORTER_OTLP_ENDPOINT` in the Deployments, SDK enabled). Logs also carry `traceId` and `spanId`: `kubectl -n onboarding logs deploy/service-a | grep demo-3` gives the id to paste into "Lookup by Trace ID". `quarkus.otel.metrics.enabled` and `quarkus.otel.logs.enabled` are build-time properties; Jaeger only accepts traces, so export warnings for them are expected.

### Emulate a service outage

```bash
make service-down SERVICE=service-b   # pauses ArgoCD auto-sync on onboarding-root and the service, scales to 0
curl -i "http://localhost:8080/api/v1/combined?name=Roman"   # 503 SERVICE_B_UNAVAILABLE after the 2 s timeout and 2 retries
make service-up SERVICE=service-b     # re-applies deploy/argocd/root.yaml (auto-sync back), ArgoCD restores the replicas
```

Without the pause, ArgoCD `selfHeal` would scale the Deployment back within seconds. Works for `service-a` or `service-b`. The failing request shows up in Jaeger by its `transaction.id`.

### Show the infrastructure

```bash
kubectl -n argocd port-forward svc/argocd-server 8443:443        # ArgoCD UI on https://localhost:8443, user admin
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
k9s -n onboarding                                                 # terminal view of pods, logs, services
make status                                                       # ArgoCD applications and pods
```

Flow to explain: Git (`main`) is the source of truth; `deploy/argocd/root.yaml` points at `deploy/argocd/apps`, each Application renders `deploy/overlays/local/<name>` (Kustomize base plus overlay) into the `onboarding` namespace; service-a reaches service-b through the Service DNS name `http://service-b`.

### Rolling out a code change

There is no CI: pushing to `main` does not build Java or an image. Commit the code, then run `make release SERVICE=<name> ARGS="--push"`; ArgoCD picks up the new tag (it polls about every 3 minutes, or press Refresh). Tags are quoted in the overlays so an all-digit SHA stays a string.

## Releasing a new version

```bash
make release SERVICE=service-a                 # build, load, pin the tag in deploy/overlays/local (no commit)
make release SERVICE=service-a ARGS="--commit" # also commit the tag bump
make release SERVICE=service-a ARGS="--push"   # commit and push to main (set DEPLOY_BRANCH to override)
```

The tag is `<version>-<sha>`, e.g. `1.0.0-0999763`: the project version from `services/<service>/pom.xml` (bump it for a meaningful change) plus the short SHA of the last commit touching `services/<service>`. The SHA keeps every tag unique, even if the version is not bumped. The order is enforced: build, load, confirm the image in the cluster, only then change Git. If any step fails, nothing is committed.

## Private repository

The repo is public, so ArgoCD needs no credentials. For a private fork, export a token before `make up`:

```bash
export GITHUB_TOKEN=$(gh auth token)   # or a fine-grained token with read access to the repo
make up
```

`scripts/up.sh` then creates the ArgoCD repository secret straight into the cluster. The token is read from the environment and never written to any file in this repository.

## Layout

| Path | Content |
|---|---|
| `services/service-a`, `services/service-b` | Quarkus 3.40 services (Java 21), tests, Dockerfile |
| `deploy/base`, `deploy/overlays`, `deploy/argocd` | Kustomize base, overlays, ArgoCD Applications |
| `deploy/local-config.json` | Input of the local configuration renderer (Confys Local) |
| `scripts/`, `Makefile` | `up`, `down`, `release`, `service-down`, `service-up` |
| `doc/spec/B2-5095/spec.md` | Functional specification (approved) |
| `doc/plan/B2-5095/plan.md` | Implementation plan and its deviations |
| `doc/test/B2-5095/test-report.md` | Verification report with the conformance matrix |
| `docs/adr/` | Architecture decisions |

The files under `deploy/` and `scripts/` are generated from templates. Change `deploy/local-config.json` and re-render rather than editing them by hand.

## Tests

```bash
cd services/service-a && mvn test   # 57 tests: Cucumber with WireMock, unit
cd services/service-b && mvn test   # 18 tests
```

## Decisions

- [ADR 0001: image delivery to the cluster](docs/adr/0001-image-delivery.md)
- [ADR 0002: local cluster](docs/adr/0002-local-cluster.md)
- [ADR 0003: manifest tooling](docs/adr/0003-manifest-tooling.md)
- [ADR 0004: repository layout](docs/adr/0004-repo-layout.md)
- [ADR 0005: resilience approach](docs/adr/0005-resilience.md)
- [ADR 0006: image tagging and promotion](docs/adr/0006-tagging-and-promotion.md)
