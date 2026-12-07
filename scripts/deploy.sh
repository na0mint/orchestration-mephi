#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE=${PROFILE:-mephi-sentiment}
IMAGE=sentiment:1.0.0
KUBE_VERSION=${KUBE_VERSION:-v1.34.3}

for binary in docker minikube helm; do
  command -v "$binary" >/dev/null || { echo "Missing command: $binary" >&2; exit 1; }
done
docker version
minikube version
helm version --short

minikube start -p "$PROFILE" --driver=docker --container-runtime=docker \
  --kubernetes-version="$KUBE_VERSION" --nodes=2 --cpus=4 --memory=8192mb
KUBE=(minikube -p "$PROFILE" kubectl -- --context "$PROFILE")
"${KUBE[@]}" wait --for=condition=Ready node --all --timeout=300s
"${KUBE[@]}" get nodes -o wide
minikube -p "$PROFILE" status
minikube -p "$PROFILE" addons enable metrics-server

docker build --tag "$IMAGE" .
IMAGE_BYTES=$(docker image inspect "$IMAGE" --format '{{.Size}}')
docker image ls "$IMAGE"
printf 'Image size: %s bytes (threshold: 150000000 bytes)\n' "$IMAGE_BYTES"
test "$IMAGE_BYTES" -lt 150000000
minikube -p "$PROFILE" image load "$IMAGE" --daemon --overwrite=true

helm repo add traefik https://traefik.github.io/charts --force-update
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
helm repo update traefik prometheus-community
helm upgrade --install traefik traefik/traefik \
  --kube-context "$PROFILE" --namespace ingress --create-namespace \
  --version 42.4.3 --values k8s/traefik-values.yaml --wait --timeout 8m
helm upgrade --install prometheus prometheus-community/kube-prometheus-stack \
  --kube-context "$PROFILE" --namespace monitoring --create-namespace \
  --version 70.10.0 --values monitoring/values.yaml --wait --timeout 10m

# Each deployment establishes the three-replica baseline. Run outside a load test.
ALREADY_DEPLOYED=$("${KUBE[@]}" -n sentiment get deploy sentiment --ignore-not-found -o name)
"${KUBE[@]}" apply -k k8s
if [[ -n "$ALREADY_DEPLOYED" ]]; then
  "${KUBE[@]}" -n sentiment rollout restart deploy/sentiment
fi
"${KUBE[@]}" apply -k monitoring
"${KUBE[@]}" -n sentiment rollout status deploy/sentiment --timeout=5m
"${KUBE[@]}" -n sentiment get deploy,pod,svc,ingress,hpa -o wide
"${KUBE[@]}" -n monitoring get pod,servicemonitor
"${KUBE[@]}" wait --for=condition=Available apiservice/v1beta1.metrics.k8s.io --timeout=240s
