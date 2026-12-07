#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
PROFILE=${PROFILE:-mephi-sentiment}
KUBE=(minikube -p "$PROFILE" kubectl -- --context "$PROFILE" -n sentiment)
HPA=("${KUBE[@]}" get hpa sentiment)
LOAD=sentiment-load

printf 'Waiting for the three-replica baseline and a CPU sample\n'
for ((i=0; i<30; i++)); do
  read -r desired current cpu <<< "$("${HPA[@]}" -o jsonpath='{.status.desiredReplicas}{" "}{.status.currentReplicas}{" "}{.status.currentMetrics[0].resource.current.averageUtilization}')"
  if [[ "$desired" == 3 && "$current" == 3 && "${cpu:-}" =~ ^[0-9]+$ ]]; then break; fi
  sleep 5
done
[[ "$desired" == 3 && "$current" == 3 && "${cpu:-}" =~ ^[0-9]+$ ]]
"${HPA[@]}"
if [[ -n "$("${KUBE[@]}" get job "$LOAD" --ignore-not-found -o name)" ]]; then
  printf 'A previous load Job is present. Wait for its TTL or remove that Job before repeating.\n' >&2
  exit 1
fi
"${KUBE[@]}" create configmap "$LOAD" --from-file=load.py=scripts/load.py \
  --dry-run=client -o yaml | "${KUBE[@]}" apply -f -
"${KUBE[@]}" apply -f k8s/load-job.yaml

PEAK=3
SCALED_BACK=false
for ((i=0; i<72; i++)); do
  NOW=$("${HPA[@]}" -o jsonpath='{.status.currentReplicas}')
  if [[ "$NOW" =~ ^[0-9]+$ ]] && (( NOW > PEAK )); then PEAK=$NOW; fi
  date -u '+%Y-%m-%dT%H:%M:%SZ'
  "${HPA[@]}"
  COMPLETE=$("${KUBE[@]}" get job "$LOAD" -o jsonpath='{.status.conditions[?(@.type=="Complete")].status}')
  FAILED=$("${KUBE[@]}" get job "$LOAD" -o jsonpath='{.status.conditions[?(@.type=="Failed")].status}')
  if [[ "$FAILED" == True ]]; then
    "${KUBE[@]}" logs -l job-name="$LOAD" --all-containers=true --prefix --tail=-1 || true
    exit 1
  fi
  if (( PEAK > 3 )) && [[ "$COMPLETE" == True && "$NOW" == 3 ]]; then
    SCALED_BACK=true
    break
  fi
  if (( i % 3 == 0 )); then
    "${KUBE[@]}" get pods -l app.kubernetes.io/name=sentiment -o wide
  fi
  sleep 5
done
"${KUBE[@]}" logs -l job-name="$LOAD" --all-containers=true --prefix --tail=-1
"${KUBE[@]}" describe hpa sentiment
printf 'Baseline: 3 | observed peak: %s | returned to 3: %s\n' "$PEAK" "$SCALED_BACK"
[[ "$SCALED_BACK" == true ]]
