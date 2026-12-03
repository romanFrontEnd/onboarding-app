.PHONY: up down release forward forward-all forward-stop status service-down service-up

up:
	scripts/up.sh

down:
	scripts/down.sh

# make release SERVICE=service-a [ARGS="--push"]
release:
	scripts/release.sh $(SERVICE) $(ARGS)

forward:
	kubectl -n onboarding port-forward svc/service-a 8080:80

# make forward-all : (re)start service-a :8080, Jaeger :16686, ArgoCD :8443 in the background; run again after a release
forward-all:
	scripts/forward.sh

forward-stop:
	scripts/forward.sh stop

status:
	kubectl -n argocd get applications
	kubectl -n onboarding get pods

# make service-down SERVICE=service-b : emulate an outage (pauses ArgoCD auto-sync, scales to 0)
service-down:
	-kubectl -n argocd patch app onboarding-root --type json -p '[{"op":"remove","path":"/spec/syncPolicy/automated"}]'
	-kubectl -n argocd patch app $(SERVICE) --type json -p '[{"op":"remove","path":"/spec/syncPolicy/automated"}]'
	kubectl -n onboarding scale deploy/$(SERVICE) --replicas=0

# make service-up SERVICE=service-b : restore GitOps; ArgoCD resyncs the replicas from Git
service-up:
	kubectl apply -f deploy/argocd/root.yaml
	kubectl -n argocd annotate app onboarding-root argocd.argoproj.io/refresh=hard --overwrite
	@until kubectl -n argocd get app $(SERVICE) -o jsonpath='{.spec.syncPolicy.automated}' 2>/dev/null | grep -q prune; do sleep 2; done
	kubectl -n argocd annotate app $(SERVICE) argocd.argoproj.io/refresh=hard --overwrite
	kubectl -n onboarding rollout status deploy/$(SERVICE) --timeout=180s
