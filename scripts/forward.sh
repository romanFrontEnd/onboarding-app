#!/usr/bin/env bash
# (Re)starts the local port-forwards in the background and checks that each one answers.
#
#   scripts/forward.sh          stop old forwards, start fresh ones, check them   (make forward-all)
#   scripts/forward.sh stop     stop them                                         (make forward-stop)
#   scripts/forward.sh status   show which ones are running and answering
#
# A port-forward attaches to one pod, so it dies when that pod is replaced (make release, minikube restart).
# Run make forward-all again after a release or when localhost:8080 / 16686 / 8443 stops answering.
set -uo pipefail

TMP_ROOT="${TMPDIR:-/tmp}"
LOG_DIR="${TMP_ROOT%/}/onboarding-forward"

#      name       namespace   service                 local:remote  check URL
FORWARDS="service-a onboarding svc/service-a          8080:80       http://localhost:8080/q/health/ready
jaeger     onboarding svc/jaeger             16686:16686   http://localhost:16686/
argocd     argocd     svc/argocd-server      8443:443      https://localhost:8443/"

stop() {
  echo "$FORWARDS" | while read -r name ns svc ports url; do
    pkill -f "kubectl -n $ns port-forward $svc $ports" && echo "stopped $name ($ports)"
  done
  return 0
}

check() {  # prints one line per forward; returns 1 if any is down
  rc=0
  while read -r name ns svc ports url; do
    if curl -sk -o /dev/null --max-time 3 "$url"; then
      printf '  %-10s %-25s OK\n' "$name" "${url%/q/health/ready}"
    else
      printf '  %-10s %-25s NOT ANSWERING (log: %s)\n' "$name" "${url%/q/health/ready}" "$LOG_DIR/$name.log"
      rc=1
    fi
  done <<< "$FORWARDS"
  return $rc
}

start() {
  stop
  mkdir -p "$LOG_DIR"
  echo "$FORWARDS" | while read -r name ns svc ports url; do
    nohup kubectl -n "$ns" port-forward "$svc" "$ports" > "$LOG_DIR/$name.log" 2>&1 &
  done
  # Give the tunnels a few seconds to open.
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    check > /dev/null && break
    sleep 1
  done
  echo "Port-forwards (running in the background, logs in $LOG_DIR):"
  check
}

case "${1:-start}" in
  start)  start ;;
  stop)   stop ;;
  status) check ;;
  *) echo "usage: $0 [start|stop|status]" >&2; exit 1 ;;
esac
