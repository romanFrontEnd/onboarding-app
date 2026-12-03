# Demo cheat sheet

## 0. Before the demo
```bash
make status                                                    # all ArgoCD apps Synced/Healthy, pods Running
make forward-all                                               # background: service-a :8080, Jaeger :16686, ArgoCD :8443 (admin)
                                                               # re-run after every release; make forward-stop to stop them
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
```
Cold start: `make up` (minikube, ArgoCD, images, root app). Tear down: `make down`.

## 1. Infrastructure (GitOps)
```bash
open https://localhost:8443              # root app -> service-a, service-b, jaeger
k9s -n onboarding                        # pods, logs (l), describe (d), quit (:q)
kubectl -n onboarding get pods,svc
kubectl -n onboarding get deploy service-a -o yaml | grep -A1 SERVICE_B_URL    # http://service-b (Service DNS)
kubectl kustomize deploy/overlays/example/service-a                            # overlay: 2 replicas, DEBUG, 3000 ms
```
Say: Git `main` is the source of truth. `root.yaml` -> `deploy/argocd/apps` -> `deploy/overlays/local/<svc>` (base + overlay).

### k9s quick keys
`k9s -n onboarding` opens the pod list. `?` shows every key for the current view.

| Where | Key | Does |
|---|---|---|
| Anywhere | `Esc` | **one step back** (logs -> pods, describe -> pods, clears a filter) |
| | `:pods` `:deploy` `:svc` `:ev` `:ns` | switch view (Enter); `:applications` shows ArgoCD apps |
| | `:q` or `Ctrl-c` | quit |
| | `/text` then Enter | filter the current list or log (regex) |
| Pod list | `Enter` | open the pod's containers |
| | `l` / `p` | logs / logs of the previous (crashed) container |
| | `d` / `y` | describe / YAML |
| | `s` | shell into the container |
| | `Shift-f` | port-forward |
| | `Ctrl-k` / `Ctrl-d` | kill pod (Deployment recreates it) / delete |
| | `0` | all namespaces |
| Logs | `/text` | show only lines containing `text`; `Esc` clears the filter |
| | `w` | wrap long lines |
| | `s` | autoscroll on/off |
| | `t` | timestamps |
| | `f` | full screen |
| | `Ctrl-s` | save the log to a file (k9s prints the path) |

Example: pods -> highlight `service-a` -> `l` -> `/demo-3` -> `Esc` (filter off) -> `Esc` (back to pods).

### Search logs with surrounding lines
The k9s filter shows only the matching lines, with no context. For lines before and after a match, use `grep`:
```bash
kubectl -n onboarding logs deploy/service-a | grep -n -C 5 demo-3          # 5 lines before + after, with line numbers
kubectl -n onboarding logs deploy/service-a | grep -n -B 10 -A 3 -i error   # 10 before, 3 after, case-insensitive
kubectl -n onboarding logs deploy/service-a --since=15m | grep -C 5 demo-3  # only the last 15 minutes
kubectl -n onboarding logs deploy/service-a -f | grep --line-buffered -C 3 demo-3   # live, Ctrl-c to stop
kubectl -n onboarding logs deploy/service-a | less +/demo-3                 # browse: n = next match, N = previous, q = quit
```
`deploy/service-a` reads one pod. With 2+ replicas, pick a pod from `kubectl -n onboarding get pods` and use `pod/<name>`.

## 2. Send a request and trace it
```bash
curl -H "X-Transaction-Id: demo-3" "http://localhost:8080/api/v1/combineddd?name=Roman"
open http://localhost:16686
```
Jaeger: Service `service-a`, Tags `transaction.id=demo-3`, Find Traces. Expect 5 spans over service-a and service-b.
```bash
kubectl -n onboarding logs deploy/service-a | grep demo-3      # log line has traceId -> "Lookup by Trace ID"
```

## 3. Service outage
```bash
make service-down SERVICE=service-b
curl -i -H "X-Transaction-Id: down-1" "http://localhost:8080/api/v1/combineddd?name=Roman"   # 503 SERVICE_B_UNAVAILABLE
kubectl -n onboarding get pods                                                              # service-b gone, service-a Ready
# Jaeger: transaction.id=down-1 shows the failed call
make service-up SERVICE=service-b
curl -H "X-Transaction-Id: up-1" "http://localhost:8080/api/v1/combineddd?name=Roman"        # 200 again
```

## 4. Roll out a code change (no CI, manual)
Image tag = `<pom version>-<sha>`, e.g. `service-a:1.0.0-0999763`. Bump `<version>` in `services/<svc>/pom.xml` for a meaningful change (1.0.1 fix, 1.1.0 feature, 2.0.0 breaking); the SHA changes on every code commit anyway.
```bash
git commit -am "change service-a"                       # commit the code (and any pom version bump) first
make release SERVICE=service-a ARGS="--push"            # build, load into minikube, pin newTag, push to main
make status                                             # ArgoCD syncs within ~3 min (press Refresh in the UI)
make forward-all                                        # the old port-forward died with the old pod
kubectl -n onboarding get deploy service-a -o jsonpath='{.spec.template.spec.containers[0].image}'; echo
```

## Troubleshooting
| Symptom | Fix |
|---|---|
| curl: connection refused | the pod was replaced (release, restart): `make forward-all` |
| No traces in Jaeger / service missing in the list | Jaeger keeps traces in memory, a pod restart wipes them: send a new request, widen Lookback |
| Pod `ErrImageNeverPull` | image not loaded: `make release SERVICE=<name>` |
| App `Unknown` in ArgoCD | `kubectl -n argocd get app <name> -o jsonpath='{.status.conditions[0].message}'` |
