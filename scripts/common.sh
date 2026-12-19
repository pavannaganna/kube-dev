#!/usr/bin/env bash
# Runs on every node: containerd + kubeadm/kubelet/kubectl
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive

# /etc/hosts entries for all nodes
grep -q "kube-dev-master" /etc/hosts || echo "$HOSTS" >> /etc/hosts

# NTP: the box ships timesyncd stopped. Without it the kernel reports the clock unsynchronised
# and Prometheus' NodeClockNotSynchronising alert fires.
systemctl enable --now systemd-timesyncd

# Disable swap
swapoff -a
sed -ri '/\sswap\s/s/^/#/' /etc/fstab

# Kernel modules + sysctl
cat <<EOF >/etc/modules-load.d/k8s.conf
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter
cat <<EOF >/etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system

# containerd
apt-get update
apt-get install -y apt-transport-https ca-certificates curl gpg containerd
mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl restart containerd
systemctl enable containerd

# Kubernetes packages
mkdir -p /etc/apt/keyrings
curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/Release.key" \
  | gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/ /" \
  > /etc/apt/sources.list.d/kubernetes.list
apt-get update
apt-get install -y kubelet kubeadm kubectl
apt-mark hold kubelet kubeadm kubectl

# Make kubelet advertise the host-only IP (not the NAT 10.0.2.15 shared by all VMs)
echo "KUBELET_EXTRA_ARGS=--node-ip=${NODE_IP}" > /etc/default/kubelet
systemctl enable kubelet
