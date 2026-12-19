#!/usr/bin/env bash
# Control plane: kubeadm init + Flannel CNI, publishes join command and kubeconfig to /vagrant
set -euxo pipefail

kubeadm init \
  --apiserver-advertise-address="${NODE_IP}" \
  --apiserver-cert-extra-sans="${NODE_IP}" \
  --node-name="$(hostname)" \
  --pod-network-cidr="${POD_CIDR}"

# kubeconfig for root and vagrant users
mkdir -p /root/.kube /home/vagrant/.kube
cp /etc/kubernetes/admin.conf /root/.kube/config
cp /etc/kubernetes/admin.conf /home/vagrant/.kube/config
chown -R vagrant:vagrant /home/vagrant/.kube
export KUBECONFIG=/etc/kubernetes/admin.conf

# kubeconfig for the Windows host (cluster/context/user renamed so it merges cleanly with other configs)
sed -e "s/kubernetes-admin@kubernetes/${CLUSTER_NAME}/g" \
    -e "s/kubernetes-admin$/${CLUSTER_NAME}-admin/" \
    -e "s/name: kubernetes$/name: ${CLUSTER_NAME}/" \
    -e "s/cluster: kubernetes$/cluster: ${CLUSTER_NAME}/" \
    /etc/kubernetes/admin.conf > /vagrant/kubeconfig

# Flannel CNI, pinned to the host-only interface
kubectl apply -f https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml
kubectl -n kube-flannel patch ds kube-flannel-ds --type json \
  -p "[{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/args/-\",\"value\":\"--iface-can-reach=${NETWORK}.1\"}]"

# Join command for workers
kubeadm token create --print-join-command > /vagrant/join.sh
chmod +x /vagrant/join.sh
