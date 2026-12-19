#!/usr/bin/env bash
# Installs Helm and the Traefik ingress controller.
# Traefik runs as a DaemonSet binding hostPort 80/443 on every worker,
# and is also exposed as NodePort 30080/30443.
set -euxo pipefail
export KUBECONFIG=/etc/kubernetes/admin.conf

if ! command -v helm >/dev/null; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
fi

helm repo add traefik https://traefik.github.io/charts
helm repo update

cat <<EOF >/tmp/traefik-values.yaml
deployment:
  kind: DaemonSet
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
EOF

helm upgrade --install traefik traefik/traefik --version "${TRAEFIK_CHART_VERSION:-43.3.1}" \
  --namespace traefik --create-namespace \
  -f /tmp/traefik-values.yaml
