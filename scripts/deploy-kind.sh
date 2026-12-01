#!/usr/bin/env bash
# On a kind cluster: install the admission policy, deploy the real, signed image
# by digest, check it serves, then check the cluster refuses every unsafe deploy
# with the message in deploy/cluster/expected-denials.txt.
#   scripts/deploy-kind.sh <image@sha256:digest>
set -euo pipefail
ref=$1
kubectl=${KUBECTL:-kubectl}

"$kubectl" apply -f deploy/cluster/admission-policy.yaml
# The policy takes a moment to start enforcing; wait until it refuses a bad deploy.
"$kubectl" apply -f deploy/k8s/namespace.yaml
for i in $(seq 1 30); do
  if ! "$kubectl" apply --dry-run=server -f deploy/unsafe/latest-tag.yaml >/dev/null 2>&1; then break; fi
  sleep 2
done

echo "--- the safe deploy, image $ref"
sed "s|ghcr.io/kurtis-h/supply-chain-lab@sha256:0\{64\}|$ref|" deploy/k8s/app.yaml | "$kubectl" apply -f -
if ! "$kubectl" -n supply-chain-lab rollout status deployment/app --timeout=180s; then
  "$kubectl" -n supply-chain-lab describe pods; "$kubectl" -n supply-chain-lab logs deployment/app --all-containers || true
  exit 1
fi
"$kubectl" -n supply-chain-lab port-forward svc/app 8080:80 >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
for i in $(seq 1 30); do curl -sf localhost:8080/health >/dev/null && break; sleep 1; done
curl -sf localhost:8080/health
curl -sf localhost:8080/version
echo

echo "--- unsafe deploys the cluster must refuse"
status=0
while IFS='|' read -r file want; do
  file=$(echo "$file" | xargs); want=$(echo "$want" | xargs)
  [[ -z "$file" || "$file" == \#* ]] && continue
  if out=$("$kubectl" apply -f "deploy/$file" 2>&1); then
    echo "::error::the cluster accepted deploy/$file"; status=1
  elif grep -q "denied request" <<<"$out" && grep -qF "$want" <<<"$out"; then
    echo "refused as expected: $file ($want)"
  else
    echo "::error::deploy/$file refused, but not by the policy for: $want"; echo "$out"; status=1
  fi
done < deploy/cluster/expected-denials.txt
exit $status
