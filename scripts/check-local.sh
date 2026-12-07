#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

echo '$ java -version'
java -version
echo '$ python3 model/train.py --check'
python3 model/train.py --check

echo '$ mvn -B verify -Dsentiment.evidence=true' "(extra arguments: $*)"
mvn -B verify -Dsentiment.evidence=true "$@"

echo '$ wc -c target/sentiment.jar'
wc -c target/sentiment.jar
echo '$ du -sh target/lib'
du -sh target/lib

if command -v kubectl >/dev/null; then
  echo '$ kubectl kustomize k8s | extract resource kinds'
  kubectl kustomize k8s | awk '/^kind:/ {print}'
  echo '$ kubectl kustomize monitoring | extract resource kinds'
  kubectl kustomize monitoring | awk '/^kind:/ {print}'
fi
