#!/usr/bin/env bash
# Prometheus + Grafana (kube-prometheus-stack, values in manifests/monitoring-values.yaml), run on the master.
# Writes the Grafana admin login to /vagrant/grafana/credentials (gitignored).
# Re-running is safe: keeps the password and upgrades the release in place.
set -euo pipefail   # no -x: the password must not appear in the provisioning log
export KUBECONFIG=/etc/kubernetes/admin.conf
CHART_VERSION="${KPS_CHART_VERSION:-96.9.1}"
OUT=/vagrant/grafana
mkdir -p "$OUT"

wait_for_api() {
  for _ in $(seq 60); do kubectl get --raw /readyz >/dev/null 2>&1 && return 0; sleep 5; done
  echo "API server did not come back" >&2; return 1
}

# --- control-plane metrics on the node IP --------------------------------------
# kubeadm binds controller-manager, scheduler, etcd metrics and kube-proxy metrics to 127.0.0.1,
# where Prometheus can't reach them. The host-only network is private, and the controller-manager
# and scheduler endpoints still require a token.
M=/etc/kubernetes/manifests
CHANGED=0
for f in kube-controller-manager kube-scheduler; do
  if grep -q -- '--bind-address=127.0.0.1' "$M/$f.yaml"; then
    sed -i 's/--bind-address=127.0.0.1/--bind-address=0.0.0.0/' "$M/$f.yaml"; CHANGED=1
  fi
done
if grep -q -- '--listen-metrics-urls=http://127.0.0.1:2381' "$M/etcd.yaml"; then
  sed -i 's#--listen-metrics-urls=http://127.0.0.1:2381#--listen-metrics-urls=http://0.0.0.0:2381#' "$M/etcd.yaml"; CHANGED=1
fi
if [ "$CHANGED" = 1 ]; then
  echo "Control-plane manifests changed; waiting for the static pods to restart"
  sleep 20; wait_for_api
fi

if ! kubectl -n kube-system get cm kube-proxy -o jsonpath='{.data.config\.conf}' | grep -q 'metricsBindAddress: 0.0.0.0:10249'; then
  kubectl -n kube-system get cm kube-proxy -o yaml \
    | sed 's/metricsBindAddress: .*/metricsBindAddress: 0.0.0.0:10249/' \
    | kubectl replace -f -
  kubectl -n kube-system rollout restart ds kube-proxy
  kubectl -n kube-system rollout status ds kube-proxy --timeout=180s
fi

# --- Grafana admin login --------------------------------------------------------
if [ ! -f "$OUT/credentials" ]; then
  printf 'GRAFANA_USER=%s\nGRAFANA_PASSWORD=%s\n' admin "$(openssl rand -hex 16)" > "$OUT/credentials"
fi
# shellcheck disable=SC1091
. "$OUT/credentials"

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
kubectl -n monitoring create secret generic grafana-admin \
  --from-literal=admin-user="$GRAFANA_USER" --from-literal=admin-password="$GRAFANA_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -

# --- kube-prometheus-stack -------------------------------------------------------
command -v helm >/dev/null || { echo "helm missing: run the traefik provisioner first" >&2; exit 1; }
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
helm repo update prometheus-community >/dev/null
# HELM_WAIT=false on first `vagrant up`: the workers haven't joined yet, so the pods stay Pending
WAIT_ARGS=(--wait --timeout 15m)
[ "${HELM_WAIT:-true}" = false ] && WAIT_ARGS=()
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack --version "$CHART_VERSION" \
  --namespace monitoring -f /vagrant/manifests/monitoring-values.yaml "${WAIT_ARGS[@]}"

# --- Traefik observability ---------------------------------------------------------
# traefik.sh only creates its ServiceMonitor once the CRDs above exist: re-run it if it hasn't yet.
if ! kubectl -n traefik get servicemonitor traefik >/dev/null 2>&1; then
  bash /vagrant/scripts/traefik.sh
fi
kubectl apply -f /vagrant/manifests/traefik-alerts.yaml -f /vagrant/manifests/traefik-dashboard.yaml

echo "Grafana: http://grafana.kube-dev.local (login in grafana/credentials)"
echo "Prometheus: http://prometheus.kube-dev.local  Alertmanager: http://alertmanager.kube-dev.local"
