#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
PROFILE=${PROFILE:-mephi-sentiment}
KUBE=(minikube -p "$PROFILE" kubectl -- --context "$PROFILE")
APP=("${KUBE[@]}" -n sentiment)

"${KUBE[@]}" get nodes -o wide
"${APP[@]}" get deploy,pod,svc,ingress,hpa -o wide
"${APP[@]}" get endpointslice -l kubernetes.io/service-name=sentiment
"${APP[@]}" top pod
"${KUBE[@]}" -n monitoring get pod,svc,servicemonitor
"${KUBE[@]}" apply -k k8s --dry-run=server -o name
"${KUBE[@]}" apply -k monitoring --dry-run=server -o name

PIDS=()
WORK=$(mktemp -d)
cleanup() {
  for pid in "${PIDS[@]}"; do kill "$pid" 2>/dev/null || true; done
  rm -rf "$WORK"
}
trap cleanup EXIT

forward() {
  local namespace=$1 service=$2 ports=$3
  "${KUBE[@]}" -n "$namespace" port-forward --address 127.0.0.1 "svc/$service" "$ports" \
    >"$WORK/$service.log" 2>&1 &
  PIDS+=("$!")
  for ((attempt=0; attempt<40; attempt++)); do
    if grep -q 'Forwarding from 127.0.0.1' "$WORK/$service.log"; then return; fi
    if ! kill -0 "$!" 2>/dev/null; then break; fi
    sleep 1
  done
  cat "$WORK/$service.log" >&2
  return 1
}

forward ingress traefik 18080:80
forward monitoring prometheus-kube-prometheus-prometheus 19090:9090
forward monitoring prometheus-grafana 13000:80

HTTP=http://127.0.0.1:18080/api/sentiment
HOST_HEADER='Host: sentiment.local'
curl --noproxy '*' -fsS -i -G -H "$HOST_HEADER" --data-urlencode 'text=hello' "$HTTP" > "$WORK/ingress"
cat "$WORK/ingress"
grep -q '"sentiment":"positive"' "$WORK/ingress"
test "$(curl --noproxy '*' -sS -G -H "$HOST_HEADER" -o /dev/null -w '%{http_code}' "$HTTP")" = 400

echo
echo 'Ingress distribution (60 independent HTTP connections)'
for ((i=0; i<60; i++)); do
  curl --noproxy '*' -fsS -D - -o /dev/null -G -H "$HOST_HEADER" --data-urlencode 'text=hello' "$HTTP"
done | awk 'tolower($1)=="x-served-by:" {gsub(/\r/,"",$2); print $2}' | sort | uniq -c > "$WORK/pods"
cat "$WORK/pods"
test "$(wc -l < "$WORK/pods")" -ge 3

PROM='http://127.0.0.1:19090/api/v1/query'
for ((attempt=0; attempt<12; attempt++)); do
  curl --noproxy '*' -fsS -G --data-urlencode \
    'query=up{namespace="sentiment",service="sentiment-metrics"}' "$PROM" > "$WORK/targets"
  if python3 -c 'import json,sys; rows=json.load(sys.stdin)["data"]["result"]; sys.exit(not(len(rows)>=3 and all(r["value"][1]=="1" for r in rows)))' < "$WORK/targets"; then
    break
  fi
  sleep 5
done
python3 - "$WORK/targets" <<'PYTHON'
import json
import sys
with open(sys.argv[1]) as source:
    data = json.load(source)
rows = data["data"]["result"]
print("Prometheus targets")
for row in rows:
    print(row["metric"].get("pod"), "up=" + row["value"][1])
assert len(rows) >= 3 and all(row["value"][1] == "1" for row in rows)
PYTHON

# Pass the release's generated password over stdin to curl's config parser.
# The token stays out of argv and out of the evidence log.
GRAFANA_USER=$("${KUBE[@]}" -n monitoring get secret prometheus-grafana -o jsonpath='{.data.admin-user}' | python3 -c 'import base64,sys; print(base64.b64decode(sys.stdin.read()).decode())')
GRAFANA_PASSWORD=$("${KUBE[@]}" -n monitoring get secret prometheus-grafana -o jsonpath='{.data.admin-password}' | python3 -c 'import base64,sys; print(base64.b64decode(sys.stdin.read()).decode())')
for ((attempt=0; attempt<12; attempt++)); do
  if printf 'user = "%s:%s"\n' "$GRAFANA_USER" "$GRAFANA_PASSWORD" | curl --noproxy '*' -fsS -K - \
      'http://127.0.0.1:13000/api/dashboards/uid/sentiment-overview' > "$WORK/grafana"; then
    break
  fi
  sleep 5
done
unset GRAFANA_PASSWORD
python3 - "$WORK/grafana" <<'PYTHON'
import json
import sys
with open(sys.argv[1]) as source:
    dashboard = json.load(source)["dashboard"]
assert dashboard["uid"] == "sentiment-overview"
assert len(dashboard["panels"]) == 6
print("Grafana dashboard:", dashboard["title"], f"({len(dashboard['panels'])} panels)")
PYTHON
