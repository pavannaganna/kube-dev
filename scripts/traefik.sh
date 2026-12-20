#!/usr/bin/env bash
# Installs Helm and the Traefik ingress controller.
# Traefik runs as a DaemonSet binding hostPort 80/443 on every worker,
# and is also exposed as NodePort 30080/30443.
#
# Observability: Prometheus metrics on the "metrics" entrypoint (:9100) with entrypoint, router and
# service labels, plus JSON access logs on stdout. Once kube-prometheus-stack's CRDs exist, the chart
# also creates a metrics Service and a ServiceMonitor (job="traefik"); scripts/monitoring.sh re-runs
# this script after installing them. Alerts and the dashboard: manifests/traefik-alerts.yaml,
# manifests/traefik-dashboard.yaml.
set -euxo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf

if ! command -v helm >/dev/null; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
fi

helm repo add traefik https://traefik.github.io/charts
helm repo update

# The chart's ServiceMonitor needs the monitoring.coreos.com CRDs. On the first `vagrant up` they don't
# exist yet, so Traefik keeps the prometheus.io/* pod annotations (scraped by the kubernetes-pods job)
# until monitoring.sh re-runs this script.
SERVICE_MONITOR=false
kubectl get crd servicemonitors.monitoring.coreos.com >/dev/null 2>&1 && SERVICE_MONITOR=true

cat <<EOF >/tmp/traefik-values.yaml
deployment:
  kind: DaemonSet
# The chart's default (maxSurge 1, maxUnavailable 0) never finishes a DaemonSet rollout here: the new
# pod can't bind hostPort 80/443 while the old one holds them. Replace one node at a time instead.
updateStrategy:
  type: RollingUpdate
  rollingUpdate:
    maxUnavailable: 1
    maxSurge: 0
ingressClass:
  enabled: true
  isDefaultClass: true
providers:
  kubernetesIngress:
    enabled: true
    publishedService:
      enabled: false
  kubernetesCRD:
    enabled: true
ports:
  web:
    hostPort: 80
    nodePort: 30080
  websecure:
    hostPort: 443
    nodePort: 30443
service:
  spec:
    type: NodePort
metrics:
  prometheus:
    entryPoint: metrics
    addEntryPointsLabels: true
    addRoutersLabels: true
    addServicesLabels: true
    # Seconds; finer than the default 0.1,0.3,1.2,5 so p50/p95/p99 are meaningful for fast APIs
    buckets: "0.005,0.01,0.025,0.05,0.1,0.25,0.5,1,2.5,5,10"
    service:
      enabled: true
    serviceMonitor:
      enabled: ${SERVICE_MONITOR}
      jobLabel: app.kubernetes.io/name     # -> job="traefik"
      # Keep Traefik's own service="<ns>-<svc>-<port>@kubernetes" label; without this the target label
      # service="traefik-metrics" wins and Traefik's is renamed exported_service
      honorLabels: true
      interval: 15s
      scrapeTimeout: 10s
# One JSON line per request on stdout (kubectl -n traefik logs ds/traefik):
# DownstreamStatus, RouterName, ServiceName, Duration (ns), RequestHost/Path, ClientHost, ...
accessLog:
  enabled: true
  format: json
  bufferingSize: 100
EOF

helm upgrade --install traefik traefik/traefik --version "${TRAEFIK_CHART_VERSION:-43.3.1}" \
  --namespace traefik --create-namespace \
  -f /tmp/traefik-values.yaml
