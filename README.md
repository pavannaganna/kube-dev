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

## Private image registry

A Docker registry (`registry:2`, TLS + username/password) runs in namespace `registry` on a 10 Gi
`local-path` volume. Its two addresses:

| From                    | Address                  |
|-------------------------|--------------------------|
| other machines (push)   | `<windows-host-IP>:5000` (worker1 forwards it to NodePort 30500) |
| cluster nodes (pull)    | `<windows-host-IP>:5000` or `localhost:30500` |

`vagrant up` sets it up (`scripts/registry.sh` on the master, `scripts/registry-trust.sh` on every node).
It writes everything secret to `registry\` (gitignored):

- `credentials`: `REGISTRY_USER` / `REGISTRY_PASSWORD`
- `ca.crt`: the CA clients must trust (`ca.key` stays here)
- `tls.crt` / `tls.key`: the server certificate, valid for the host's LAN IP, `localhost` and the node IPs

The host IP is the Windows interface with the default route; set `REGISTRY_HOST_IP` to override it.

Allow inbound traffic once (elevated PowerShell):

```powershell
New-NetFirewallRule -DisplayName "kube-dev registry 5000" -Direction Inbound -Protocol TCP -LocalPort 5000 -Action Allow -Profile Private
```

### Push from another machine

Copy `registry\ca.crt` there and trust it for the registry address, then log in and push:

```bash
# Linux Docker: per-registry CA (no daemon restart needed)
sudo mkdir -p /etc/docker/certs.d/192.168.1.169:5000
sudo cp ca.crt /etc/docker/certs.d/192.168.1.169:5000/ca.crt
# macOS / Windows Docker Desktop: add ca.crt to the OS trust store (Keychain / "Trusted Root
# Certification Authorities") and restart Docker Desktop

docker login 192.168.1.169:5000            # user and password from registry/credentials
docker tag myapp:1.0 192.168.1.169:5000/myapp:1.0
docker push 192.168.1.169:5000/myapp:1.0
```

### Pull in the cluster

The `regcred` pull secret is attached to the `default` ServiceAccount of namespace `default`, so pods
need no `imagePullSecrets` of their own:

```yaml
image: 192.168.1.169:5000/myapp:1.0
```

For another namespace:

```powershell
vagrant ssh kube-dev-master -c "sudo REGISTRY_HOST_IP=192.168.1.169 bash /vagrant/scripts/registry-pull-secret.sh <namespace>"
```

### If the host's LAN IP changes

Image names contain the IP, so reserve it in your router if you can. Otherwise:

```powershell
vagrant provision --provision-with registry,registry-trust
vagrant ssh kube-dev-master -c "sudo REGISTRY_HOST_IP=<new-IP> bash /vagrant/scripts/registry-pull-secret.sh default <other namespaces>"
```

The CA and password stay the same; the server certificate is reissued for the new IP. Re-tag and push
images under the new address.

## Monitoring (Prometheus + Grafana)

`kube-prometheus-stack` runs in namespace `monitoring`: Prometheus (7 days / 9 GB retention on a 10 Gi
`local-path` volume), Alertmanager, Grafana (2 Gi volume), node-exporter on every node and
kube-state-metrics. Values: `manifests\monitoring-values.yaml`. `vagrant up` installs it
(`scripts/monitoring.sh`); re-run after editing the values:

```powershell
vagrant provision kube-dev-master --provision-with monitoring
```

| UI           | URL                                 |
|--------------|-------------------------------------|
| Grafana      | http://grafana.kube-dev.local       |
| Prometheus   | http://prometheus.kube-dev.local    |
| Alertmanager | http://alertmanager.kube-dev.local  |

Add them to the hosts file next to `whoami` (`192.168.56.11  grafana.kube-dev.local prometheus.kube-dev.local alertmanager.kube-dev.local`).
The Grafana login is in `grafana\credentials` (gitignored). Prometheus and Alertmanager have no login:
anyone who can reach Traefik (including the LAN through `:8080` with the right Host header) can read them.

Cluster metrics are scraped out of the box, including the control plane: the script makes
controller-manager, scheduler, etcd metrics and kube-proxy listen on the node IP instead of 127.0.0.1.
Grafana ships ~30 dashboards (Kubernetes / Compute Resources, Node Exporter, etc.).

### Exporting metrics from your app

Serve Prometheus metrics over HTTP (usually `/metrics`), then pick one way to have them scraped.

**1. Pod annotations** (simplest; `manifests\podinfo.yaml` does this):

```yaml
spec:
  template:
    metadata:
      annotations:
        prometheus.io/scrape: "true"
        prometheus.io/port: "8080"       # container port; default: the ports the pod declares
        prometheus.io/path: /metrics     # default /metrics
        prometheus.io/scheme: http       # or https
```

**2. ServiceMonitor or PodMonitor** (more control: interval, relabelling, TLS, auth). Put it in your
app's namespace; no special labels are needed, Prometheus picks up monitors from every namespace:

```yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: myapp
  namespace: myapp
spec:
  selector:
    matchLabels: { app: myapp }      # labels of the Service
  endpoints:
    - port: http                     # the Service port's *name*
      path: /metrics
      interval: 30s
```

Don't use both for the same pods, or they're scraped twice.

**Alerts:** a `PrometheusRule` in any namespace is loaded the same way. Alertmanager has no receivers
configured; add an `AlertmanagerConfig` (any namespace) to send alerts somewhere.

**Dashboards:** a ConfigMap labelled `grafana_dashboard: "1"`, in any namespace, holding a dashboard
JSON, appears in Grafana within a minute (annotation `grafana_folder: <name>` picks the folder).

**Push instead of scrape** (short jobs, OpenTelemetry SDKs), inside the cluster:
- OTLP/HTTP: `http://monitoring-kube-prometheus-prometheus.monitoring:9090/api/v1/otlp/v1/metrics`
- Prometheus remote-write: `http://monitoring-kube-prometheus-prometheus.monitoring:9090/api/v1/write`

Check what's scraped at http://prometheus.kube-dev.local/targets.

### Windows host metrics (Glances)

An exporter-only Glances 5 (no UI) runs on the Windows host and serves Prometheus metrics on
`http://192.168.56.1:9091/metrics`, the host's address on the VirtualBox host-only network, so only the
VMs and the host reach it. With `nvidia-ml-py` it also reports the NVIDIA T1000 (load, memory, temperature,
fan). Glances can't read the Intel UHD 770.

- `host-glances.ps1` creates a venv in `%USERPROFILE%\.kube-dev-glances\`, installs `glances`,
  `prometheus_client` and `nvidia-ml-py`, and registers the scheduled task **kube-dev Glances exporter**,
  which runs at logon and restarts Glances 10 s after any exit (logged to `exporter.log` there). Re-run it to
  upgrade. pip is pointed at a PEM export of the Windows root store, because Norton's HTTPS scanning breaks
  pip's own CA list.
- `manifests\host-glances.yaml`: a selector-less Service, an Endpoints object for `192.168.56.1:9091` and a
  ServiceMonitor (`job="host-glances"`, `instance="windows-host"`, 15 s interval).
- `manifests\host-dashboard.yaml`: the Grafana dashboard **Windows host (Glances)**
  (http://grafana.kube-dev.local/d/windows-host-glances), with overview, CPU, memory, GPU, disk and network panels.

```powershell
powershell -ExecutionPolicy Bypass -File .\host-glances.ps1      # install / upgrade + (re)start
kubectl apply -f manifests\host-glances.yaml -f manifests\host-dashboard.yaml
Get-ScheduledTaskInfo 'kube-dev Glances exporter'              # state; or read exporter.log
```

This exporter is separate from a hand-started `glances -w` web UI on `:61208`; the two don't conflict.

### Traefik metrics, alerts and access logs

Traefik passes backend status codes through, so its metrics show every 502/503/504 an app behind the
ingress returns (for example a web tier's proxy answering 502 while its API pod restarts).
`scripts/traefik.sh` turns on:

- Prometheus metrics on the `metrics` entrypoint (`:9100/metrics`) with entrypoint, router and service
  labels and latency buckets from 5 ms to 10 s, a `traefik-metrics` Service and a ServiceMonitor
  (`job="traefik"`, 15 s, `honorLabels` so Traefik's own `service` label is kept). Main series:
  `traefik_service_requests_total{service,code,method}`, `traefik_router_requests_total{router,service,code}`,
  `traefik_service_request_duration_seconds_bucket`, `traefik_open_connections{entrypoint}`.
- JSON access logs on stdout, one line per request (`DownstreamStatus`, `RouterName`, `ServiceName`,
  `Duration` in ns): `kubectl -n traefik logs ds/traefik -f`.
- A DaemonSet update strategy of one node at a time (`maxUnavailable: 1`, `maxSurge: 0`): the chart's
  surge default never finishes a rollout, because the new pod can't bind hostPort 80/443.

The ServiceMonitor needs the Prometheus Operator CRDs, so on a fresh `vagrant up` `scripts/monitoring.sh`
re-runs `traefik.sh` after installing kube-prometheus-stack, then applies:

- `manifests\traefik-alerts.yaml`: PrometheusRule `traefik` with `TraefikServiceHigh5xxRatio` (over 5% 5xx
  per service for 5 min, at more than 0.1 req/s), `TraefikGatewayErrors` (502/503/504 over 0.1 req/s per
  service and code for 2 min), `TraefikTargetDown` and `TraefikTargetMissing`.
- `manifests\traefik-dashboard.yaml`: the Grafana dashboard **Traefik ingress**
  (http://grafana.kube-dev.local:8080/d/traefik-ingress): requests/s by status class and code, 5xx and
  502/503/504 per service and router, 5xx ratio, p50/p95/p99 latency per service, open connections.

After editing either:

```powershell
vagrant provision kube-dev-master --provision-with traefik       # Traefik values
kubectl apply -f manifests\traefik-alerts.yaml -f manifests\traefik-dashboard.yaml
```

`http://<windows-host-IP>:8080/status/502` (podinfo, catch-all ingress) returns a 502 on demand, for
testing the panels and alerts.

## BabyLine backups

Kubernetes gets no warning when Vagrant powers off the VMs, so the Vagrantfile has a trigger that runs
before every `vagrant destroy`, `halt` and `reload`. It runs BabyLine's MySQL backup
(`kubectl -n babyline exec mysql-0 -c mysql -- sh /scripts/backup.sh`) inside the VM being stopped.
Workers stop before the master, so the first run catches the cluster intact; later runs print
"BabyLine backup skipped" and the stop continues.

Dumps land in `babyline-backups\` in this project folder (`/vagrant/babyline-backups` in the VMs,
`/backups` in the MySQL pod) as `babyline-<UTC timestamp>.sql.gz`, so they survive `vagrant destroy`.
When the cluster is recreated, MySQL restores the newest dump automatically.

Take one by hand:

```powershell
vagrant ssh kube-dev-master -c "kubectl --kubeconfig /vagrant/kubeconfig -n babyline exec mysql-0 -c mysql -- sh /scripts/backup.sh"
```

### Daily copy to D:

The Windows scheduled task **kube-dev BabyLine backup** runs `host-backup.ps1` daily at 02:00 (or as soon
as possible after, if the PC was off). It takes a fresh dump when kube-dev-master is running, then copies
all dumps to `D:\kube-dev-backups\babyline\` (new files only; nothing is ever deleted there). It logs
to `D:\kube-dev-backups\backup.log`. It runs as your user, only while you are signed in.

```powershell
Start-ScheduledTask 'kube-dev BabyLine backup'                     # run now
Get-ScheduledTaskInfo 'kube-dev BabyLine backup'                   # last result / next run
Set-ScheduledTask 'kube-dev BabyLine backup' -Trigger (New-ScheduledTaskTrigger -Daily -At 23:00)   # change time
Unregister-ScheduledTask 'kube-dev BabyLine backup' -Confirm:$false  # remove
```

## Start automatically after Windows restarts

The scheduled task **kube-dev autostart** runs `host-autostart.ps1` 1 minute after you sign in: it runs
`vagrant up` (a no-op for running VMs, no re-provisioning), waits up to 5 minutes for all nodes to be
Ready, and logs to `autostart.log`.

It needs a signed-in session. So that Windows Update restarts sign you back in, turn on Settings >
Accounts > Sign-in options > *Use my sign-in info to automatically finish setting up after an update*.
To start without anyone signing in, set the task to *Run whether user is logged on or not* in Task
Scheduler and add an *At startup* trigger (Windows asks for your password).

```powershell
Start-ScheduledTask 'kube-dev autostart'                       # run now
Unregister-ScheduledTask 'kube-dev autostart' -Confirm:$false  # remove
```

A Windows restart kills the VMs without a clean shutdown (and without the BabyLine backup trigger).
Run `vagrant halt` before a planned restart.

## Troubleshooting

- `x509: certificate signed by unknown authority` from kubectl on Windows: an antivirus HTTPS scanner
  (seen with Norton Web/Mail Shield) is intercepting `https://192.168.56.10:6443` for that program.
  It applies per application: a normal PowerShell terminal works. If it hits your terminal too, add an
  exception for `192.168.56.10`. Fallback: `vagrant ssh kube-dev-master -c "kubectl get nodes"`.
- Same Norton interception on `https://<host-IP>:5000` from programs on the Windows host itself
  (the certificate's issuer reads "Norton Web/Mail Shield"). Other machines are not affected.

## Day-2

```powershell
vagrant halt              # stop all VMs
vagrant up                # start again (provisioning only runs once)
vagrant ssh kube-dev-master
vagrant destroy -f        # delete the cluster
```
