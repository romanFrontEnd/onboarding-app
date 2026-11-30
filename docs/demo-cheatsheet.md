# Demo cheat sheet

## 0. Before the demo
```bash
make status                                                    # all ArgoCD apps Synced/Healthy, pods Running
make forward &                                                 # service-a   -> http://localhost:8080
kubectl -n onboarding port-forward svc/jaeger 16686:16686 &    # Jaeger UI   -> http://localhost:16686
kubectl -n argocd port-forward svc/argocd-server 8443:443 &    # ArgoCD UI   -> https://localhost:8443 (admin)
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

## 2. Send a request and trace it
```bash
curl -H "X-Transaction-Id: demo-3" "http://localhost:8080/api/v1/combined?name=Roman"
open http://localhost:16686
```
Jaeger: Service `service-a`, Tags `transaction.id=demo-3`, Find Traces. Expect 5 spans over service-a and service-b.
```bash
kubectl -n onboarding logs deploy/service-a | grep demo-3      # log line has traceId -> "Lookup by Trace ID"
```

## 3. Service outage
```bash
make service-down SERVICE=service-b
curl -i -H "X-Transaction-Id: down-1" "http://localhost:8080/api/v1/combined?name=Roman"   # 503 SERVICE_B_UNAVAILABLE
kubectl -n onboarding get pods                                                              # service-b gone, service-a Ready
# Jaeger: transaction.id=down-1 shows the failed call
make service-up SERVICE=service-b
curl -H "X-Transaction-Id: up-1" "http://localhost:8080/api/v1/combined?name=Roman"        # 200 again
```

## 4. Roll out a code change (no CI, manual)
```bash
git commit -am "change service-a"                       # commit the code first
make release SERVICE=service-a ARGS="--push"            # build, load into minikube, pin newTag, push to main
make status                                             # ArgoCD syncs within ~3 min (press Refresh in the UI)
kubectl -n onboarding get deploy service-a -o jsonpath='{.spec.template.spec.containers[0].image}'; echo
```

## Troubleshooting
| Symptom | Fix |
|---|---|
| curl: connection refused | restart the port-forward (`make forward &`) |
| No traces in Jaeger | send a new request, widen Lookback, check `kubectl -n onboarding get pods` |
| Pod `ErrImageNeverPull` | image not loaded: `make release SERVICE=<name>` |
| App `Unknown` in ArgoCD | `kubectl -n argocd get app <name> -o jsonpath='{.status.conditions[0].message}'` |
