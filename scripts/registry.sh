#!/usr/bin/env bash
# Private Docker registry with TLS + basic auth (manifests/registry.yaml), run on the master.
# Writes to /vagrant/registry/ (gitignored): ca.crt/ca.key, tls.crt/tls.key, credentials.
# Re-running is safe: keeps the CA and the password, and renews the server cert only if
# REGISTRY_HOST_IP is not in it (e.g. the Windows host got a new LAN IP).
set -euo pipefail   # no -x: the password must not appear in the provisioning log
export KUBECONFIG=/etc/kubernetes/admin.conf
: "${REGISTRY_HOST_IP:?}" "${NODE_IPS:?}"
OUT=/vagrant/registry
mkdir -p "$OUT"

# --- CA + server certificate -------------------------------------------------
if [ ! -f "$OUT/ca.crt" ]; then
  openssl req -x509 -newkey rsa:4096 -nodes -sha256 -days 3650 \
    -keyout "$OUT/ca.key" -out "$OUT/ca.crt" -subj "/CN=kube-dev registry CA"
fi

if [ ! -f "$OUT/tls.crt" ] || ! openssl x509 -in "$OUT/tls.crt" -noout -checkip "$REGISTRY_HOST_IP" | grep -q "does match"; then
  SAN="IP:${REGISTRY_HOST_IP},IP:127.0.0.1,DNS:localhost,DNS:registry.registry.svc,DNS:registry.registry.svc.cluster.local"
  for ip in $NODE_IPS; do SAN="${SAN},IP:${ip}"; done
  openssl req -newkey rsa:2048 -nodes -keyout "$OUT/tls.key" -out /tmp/registry.csr -subj "/CN=kube-dev registry"
  printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName=%s\n' \
    "$SAN" > /tmp/registry.ext
  # 825 days: the longest validity macOS/iOS clients accept
  openssl x509 -req -in /tmp/registry.csr -CA "$OUT/ca.crt" -CAkey "$OUT/ca.key" -CAcreateserial \
    -days 825 -sha256 -extfile /tmp/registry.ext -out "$OUT/tls.crt"
  rm -f /tmp/registry.csr /tmp/registry.ext
fi

# --- credentials -------------------------------------------------------------
if [ ! -f "$OUT/credentials" ]; then
  printf 'REGISTRY_USER=%s\nREGISTRY_PASSWORD=%s\n' "${REGISTRY_USER:-kube-dev}" "$(openssl rand -hex 24)" > "$OUT/credentials"
fi
# shellcheck disable=SC1091
. "$OUT/credentials"

command -v htpasswd >/dev/null || { apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq apache2-utils; }

# --- storage class (local-path) ------------------------------------------------
kubectl get storageclass local-path >/dev/null 2>&1 || \
  kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.39/deploy/local-path-storage.yaml

# --- registry ----------------------------------------------------------------
kubectl create namespace registry --dry-run=client -o yaml | kubectl apply -f -
kubectl -n registry create secret tls registry-tls --cert="$OUT/tls.crt" --key="$OUT/tls.key" \
  --dry-run=client -o yaml | kubectl apply -f -
htpasswd -Bbn "$REGISTRY_USER" "$REGISTRY_PASSWORD" > /tmp/htpasswd
kubectl -n registry create secret generic registry-htpasswd --from-file=htpasswd=/tmp/htpasswd \
  --dry-run=client -o yaml | kubectl apply -f -
rm -f /tmp/htpasswd

kubectl apply -f /vagrant/manifests/registry.yaml
# Roll the pod only when the cert or the password changed
HASH=$(cat "$OUT/tls.crt" "$OUT/credentials" | sha256sum | cut -c1-16)
kubectl -n registry patch deployment registry --type merge \
  -p "{\"spec\":{\"template\":{\"metadata\":{\"annotations\":{\"kube-dev/registry-config\":\"${HASH}\"}}}}}"

# --- pull secret for the default namespace -------------------------------------
REGISTRY_HOST_IP="$REGISTRY_HOST_IP" bash /vagrant/scripts/registry-pull-secret.sh default

echo "Registry: https://${REGISTRY_HOST_IP}:5000 (LAN), localhost:30500 (nodes). Credentials in registry/credentials."
