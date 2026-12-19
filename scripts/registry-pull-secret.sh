#!/usr/bin/env bash
# Creates the "regcred" image pull secret in each namespace given and adds it to that
# namespace's default ServiceAccount, so pods pull from the private registry without
# listing imagePullSecrets themselves. Run on the master:
#   vagrant ssh kube-dev-master -c "sudo REGISTRY_HOST_IP=<host-IP> bash /vagrant/scripts/registry-pull-secret.sh <ns>..."
set -euo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf
: "${REGISTRY_HOST_IP:?}"
[ $# -gt 0 ] || { echo "usage: $0 <namespace>..." >&2; exit 1; }
# shellcheck disable=SC1091
. /vagrant/registry/credentials

AUTH=$(printf '%s:%s' "$REGISTRY_USER" "$REGISTRY_PASSWORD" | base64 -w0)
ENTRY="{\"username\":\"${REGISTRY_USER}\",\"password\":\"${REGISTRY_PASSWORD}\",\"auth\":\"${AUTH}\"}"
# Both names the registry is pulled by: the LAN address and the node-local NodePort
printf '{"auths":{"%s:5000":%s,"localhost:30500":%s}}' "$REGISTRY_HOST_IP" "$ENTRY" "$ENTRY" > /tmp/regcred.json

for ns in "$@"; do
  if ! kubectl get namespace "$ns" >/dev/null 2>&1; then
    echo "namespace $ns not found, skipping"; continue
  fi
  kubectl -n "$ns" create secret generic regcred --type=kubernetes.io/dockerconfigjson \
    --from-file=.dockerconfigjson=/tmp/regcred.json --dry-run=client -o yaml | kubectl apply -f -
  current=$(kubectl -n "$ns" get serviceaccount default -o jsonpath='{.imagePullSecrets[*].name}')
  if [ -z "$current" ]; then
    kubectl -n "$ns" patch serviceaccount default --type merge -p '{"imagePullSecrets":[{"name":"regcred"}]}'
  elif ! grep -qw regcred <<<"$current"; then
    kubectl -n "$ns" patch serviceaccount default --type json \
      -p '[{"op":"add","path":"/imagePullSecrets/-","value":{"name":"regcred"}}]'
  fi
done
rm -f /tmp/regcred.json
