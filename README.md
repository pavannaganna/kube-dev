# kube-dev

A Kubernetes cluster on VirtualBox (Vagrant + kubeadm, containerd, Flannel), with Traefik as the ingress controller.

| VM                | IP             | Role          | CPU / RAM |
|-------------------|----------------|---------------|-----------|
| kube-dev-master   | 192.168.56.10  | control plane | 2 / 4 GB  |
| kube-dev-worker1  | 192.168.56.11  | worker        | 2 / 4 GB  |
| kube-dev-worker2  | 192.168.56.12  | worker        | 2 / 4 GB  |
| kube-dev-worker3  | 192.168.56.13  | worker        | 2 / 4 GB  |

## Windows prerequisite: free VT-x for VirtualBox

VirtualBox VMs hang at boot when the Windows hypervisor is running. Turn it off (elevated PowerShell):

```powershell
Disable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -NoRestart
bcdedit /set hypervisorlaunchtype off
```

Then Settings > Privacy & security > Windows Security > Device security > Core isolation > **Memory integrity: Off**, and reboot.

Side effects: WSL2, Docker Desktop and Windows Sandbox stop working, and kernel protection from Memory integrity is off.
To undo: `bcdedit /set hypervisorlaunchtype auto`, turn Memory integrity back on, reboot.

## Bring it up

```powershell
vagrant up
$env:KUBECONFIG = "$PWD\kubeconfig"
kubectl get nodes -o wide
```

## Ingress (Traefik)

Traefik runs as a DaemonSet on both workers:
- hostPort **80/443** -> `http://192.168.56.11` or `http://192.168.56.12`
- NodePort **30080/30443** on any node

```powershell
kubectl apply -f manifests\whoami.yaml
curl.exe -H "Host: whoami.kube-dev.local" http://192.168.56.11
```

For browser access by name, add to `C:\Windows\System32\drivers\etc\hosts` (as admin):

```
192.168.56.11  whoami.kube-dev.local
```

## Access from other machines on the LAN

worker1 forwards `<windows-host-IP>:8080` -> Traefik :80 and `:8443` -> :443 (VirtualBox NAT, see Vagrantfile).
The demo app `manifests\podinfo.yaml` has a catch-all ingress, so `http://<windows-host-IP>:8080` serves it.

Allow inbound traffic once (elevated PowerShell, Private networks only):

```powershell
New-NetFirewallRule -DisplayName "kube-dev Traefik 8080/8443" -Direction Inbound -Protocol TCP -LocalPort 8080,8443 -Action Allow -Profile Private
```

Remove it with `Remove-NetFirewallRule -DisplayName "kube-dev Traefik 8080/8443"`.

## kubectl from other machines

The master forwards `<windows-host-IP>:6443` -> API server. `kubeconfig-remote` points at
`https://<windows-host-IP>:6443` with `tls-server-name: kubernetes`, so the certificate is still verified.

```powershell
New-NetFirewallRule -DisplayName "kube-dev API 6443" -Direction Inbound -Protocol TCP -LocalPort 6443 -Action Allow -Profile Private
```

Copy `kubeconfig-remote` to the other machine (it contains cluster-admin credentials), then:

```bash
kubectl --kubeconfig ./kubeconfig-remote get nodes
```

If the host's LAN IP changes, edit the `server:` line in `kubeconfig-remote`.

## Troubleshooting

- `x509: certificate signed by unknown authority` from kubectl on Windows: an antivirus HTTPS scanner
  (seen with Norton Web/Mail Shield) is intercepting `https://192.168.56.10:6443` for that program.
  It applies per application: a normal PowerShell terminal works. If it hits your terminal too, add an
  exception for `192.168.56.10`. Fallback: `vagrant ssh kube-dev-master -c "kubectl get nodes"`.

## Day-2

```powershell
vagrant halt              # stop all VMs
vagrant up                # start again (provisioning only runs once)
vagrant ssh kube-dev-master
vagrant destroy -f        # delete the cluster
```
