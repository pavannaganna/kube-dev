# kube-dev: 1 control-plane + 2 worker Kubernetes cluster on VirtualBox
# Usage:  vagrant up        (master comes up first, then workers join)
#         vagrant destroy -f
# Requires the Windows hypervisor to be OFF so VirtualBox gets VT-x (see README).

CLUSTER_NAME = "kube-dev"
K8S_VERSION  = "v1.35"            # pkgs.k8s.io minor stream
BOX          = "bento/ubuntu-24.04"
NETWORK      = "192.168.56"       # VirtualBox host-only network (host = .1)
POD_CIDR     = "10.244.0.0/16"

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
      else
        m.vm.provision "worker", type: "shell", path: "scripts/worker.sh"
      end
    end
  end
end
