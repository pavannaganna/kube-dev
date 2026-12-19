#!/usr/bin/env bash
# Runs on every node: trust the registry CA (created by scripts/registry.sh) in containerd
# for both registry addresses, and in the system store (curl, etc.).
# containerd reads /etc/containerd/certs.d on every pull, so new certs need no restart.
set -euxo pipefail
: "${REGISTRY_HOST_IP:?}"
CA=/vagrant/registry/ca.crt
[ -f "$CA" ] || { echo "$CA missing: run the registry provisioner on the master first" >&2; exit 1; }

for host in "${REGISTRY_HOST_IP}:5000" "localhost:30500"; do
  dir="/etc/containerd/certs.d/${host}"
  mkdir -p "$dir"
  cp "$CA" "$dir/ca.crt"
  cat >"$dir/hosts.toml" <<EOF
server = "https://${host}"

[host."https://${host}"]
  capabilities = ["pull", "resolve", "push"]
  ca = "${dir}/ca.crt"
EOF
done

# containerd 2.x pulls images for Kubernetes through its transfer service, whose own
# config_path is empty by default, so it would ignore certs.d. Restart only on change.
if grep -q "^\s*config_path = ''" /etc/containerd/config.toml; then
  sed -i "s|^\(\s*\)config_path = ''|\1config_path = '/etc/containerd/certs.d:/etc/docker/certs.d'|" /etc/containerd/config.toml
  systemctl restart containerd
fi

cp "$CA" /usr/local/share/ca-certificates/kube-dev-registry.crt
update-ca-certificates
