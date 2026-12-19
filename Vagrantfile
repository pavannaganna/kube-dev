# kube-dev: 1 control-plane + 2 worker Kubernetes cluster on VirtualBox
# Usage:  vagrant up        (master comes up first, then workers join)
#         vagrant destroy -f
# Requires the Windows hypervisor to be OFF so VirtualBox gets VT-x (see README).

CLUSTER_NAME = "kube-dev"
K8S_VERSION  = "v1.35"            # pkgs.k8s.io minor stream
BOX          = "bento/ubuntu-24.04"
NETWORK      = "192.168.56"       # VirtualBox host-only network (host = .1)
POD_CIDR     = "10.244.0.0/16"

# Windows host's LAN IP (interface with the default route): the registry is published at <it>:5000
# and its TLS cert names it. Override with REGISTRY_HOST_IP=... if the guess is wrong.
require "socket"
REGISTRY_HOST_IP = ENV["REGISTRY_HOST_IP"] ||
  (UDPSocket.open { |s| s.connect("192.0.2.1", 9); s.addr.last } rescue "127.0.0.1")

NODES = [
  { name: "#{CLUSTER_NAME}-master",  ip: "#{NETWORK}.10", cpus: 2, mem: 4096, role: "master" },
  { name: "#{CLUSTER_NAME}-worker1", ip: "#{NETWORK}.11", cpus: 2, mem: 4096, role: "worker" },
  { name: "#{CLUSTER_NAME}-worker2", ip: "#{NETWORK}.12", cpus: 2, mem: 4096, role: "worker" },
  { name: "#{CLUSTER_NAME}-worker3", ip: "#{NETWORK}.13", cpus: 2, mem: 4096, role: "worker" },
]

HOSTS = NODES.map { |n| "#{n[:ip]} #{n[:name]}" }.join("\n")

Vagrant.configure("2") do |config|
  config.vm.box = BOX
  config.vm.box_check_update = false

  # Back up BabyLine's MySQL to /vagrant/babyline-backups before any VM stops.
  # Runs inside the VM being stopped. Vagrant stops workers before the master, so the
  # first run catches the cluster whole; later runs fail harmlessly.
  config.trigger.before [:destroy, :halt, :reload] do |t|
    t.name = "BabyLine MySQL backup"
    t.on_error = :continue
    t.run_remote = { inline: "kubectl --kubeconfig /vagrant/kubeconfig -n babyline exec mysql-0 -c mysql -- sh /scripts/backup.sh || echo 'BabyLine backup skipped: cluster or MySQL not running'" }
  end

  NODES.each do |node|
    config.vm.define node[:name] do |m|
      m.vm.hostname = node[:name]
      m.vm.network "private_network", ip: node[:ip]

      # LAN access to the API server: <windows-host-IP>:6443 -> master:6443 (use kubeconfig-remote)
      if node[:role] == "master"
        m.vm.network "forwarded_port", id: "kube-apiserver", guest: 6443, host: 6443, host_ip: "0.0.0.0"
      end

      # LAN access: <windows-host-IP>:8080/8443 -> Traefik (hostPort 80/443) on worker1
      if node[:name] == "#{CLUSTER_NAME}-worker1"
        m.vm.network "forwarded_port", id: "traefik-http",  guest: 80,  host: 8080, host_ip: "0.0.0.0"
        m.vm.network "forwarded_port", id: "traefik-https", guest: 443, host: 8443, host_ip: "0.0.0.0"
        # LAN access: <windows-host-IP>:5000 -> registry NodePort 30500
        m.vm.network "forwarded_port", id: "registry", guest: 30500, host: 5000, host_ip: "0.0.0.0"
      end

      m.vm.provider "virtualbox" do |vb|
        vb.name   = node[:name]
        vb.cpus   = node[:cpus]
        vb.memory = node[:mem]
        vb.customize ["modifyvm", :id, "--groups", "/#{CLUSTER_NAME}"]
      end

      m.vm.provision "common", type: "shell", path: "scripts/common.sh",
        env: { "K8S_VERSION" => K8S_VERSION, "NODE_IP" => node[:ip], "HOSTS" => HOSTS }

      if node[:role] == "master"
        m.vm.provision "master", type: "shell", path: "scripts/master.sh",
          env: { "NODE_IP" => node[:ip], "POD_CIDR" => POD_CIDR, "NETWORK" => NETWORK,
                 "CLUSTER_NAME" => CLUSTER_NAME }
        m.vm.provision "traefik", type: "shell", path: "scripts/traefik.sh"
        m.vm.provision "registry", type: "shell", path: "scripts/registry.sh",
          env: { "REGISTRY_HOST_IP" => REGISTRY_HOST_IP, "NODE_IPS" => NODES.map { |n| n[:ip] }.join(" ") }
        # Prometheus + Grafana. Runs before the workers exist, so it doesn't wait for the pods.
        m.vm.provision "monitoring", type: "shell", path: "scripts/monitoring.sh",
          env: { "HELM_WAIT" => "false" }
      else
        m.vm.provision "worker", type: "shell", path: "scripts/worker.sh"
      end

      # containerd trusts the registry CA (created by the master's "registry" step)
      m.vm.provision "registry-trust", type: "shell", path: "scripts/registry-trust.sh",
        env: { "REGISTRY_HOST_IP" => REGISTRY_HOST_IP }
    end
  end
end
