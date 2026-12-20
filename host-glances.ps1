# Windows host metrics for the cluster's Prometheus.
# Sets up an exporter-only Glances (no UI) in its own venv and registers the scheduled task
# "kube-dev Glances exporter", which runs it at logon. It serves Prometheus metrics on
# 192.168.56.1:9091 (the VirtualBox host-only address), scraped via manifests\host-glances.yaml.
# Safe to re-run. A separate, hand-started "glances -w" web UI on :61208 is not touched.
param(
  [string]$Dir     = "$env:USERPROFILE\.kube-dev-glances",
  [string]$Python  = 'py',        # launcher; uses -3.12 below
  [string]$BindIP  = '192.168.56.1',
  [int]   $Port    = 9091
)
$ErrorActionPreference = 'Stop'
$venv = Join-Path $Dir 'venv'
$conf = Join-Path $Dir 'glances.conf'
$pem  = Join-Path $Dir 'windows-roots.pem'
New-Item -ItemType Directory -Force -Path $Dir | Out-Null

# 1. venv + packages. Norton's HTTPS scanning breaks pip's bundled CA list, so hand pip the
#    Windows root store (which trusts Norton) as a PEM bundle instead of disabling verification.
if (-not (Test-Path "$venv\Scripts\python.exe")) { & $Python -3.12 -m venv $venv }
$py = "$venv\Scripts\python.exe"
# (written to a file: Windows PowerShell 5.1 mangles quotes in inline code passed to python -c)
$exportPy = Join-Path $Dir 'export-roots.py'
@'
import ssl, sys
with open(sys.argv[1], "w") as out:
    for store in ("ROOT", "CA"):
        for der, enc, trust in ssl.enum_certificates(store):
            if enc == "x509_asn":
                out.write(ssl.DER_cert_to_PEM_cert(der))
'@ | Set-Content $exportPy -Encoding ascii
& $py -I $exportPy $pem
& $py -m pip install -q --cert $pem --upgrade pip
& $py -m pip install -q --cert $pem --upgrade glances prometheus_client nvidia-ml-py

# 2. Config: Prometheus export on the host-only address; nvidia-ml-py feeds the GPU plugin.
@"
[global]
check_update=false

[prometheus]
host=$BindIP
port=$Port
prefix=glances
labels=src:glances

[gpu]
disable=False
"@ | Set-Content $conf -Encoding ascii

# 3. Runner: keeps Glances up, restarting it 10 s after any exit, and logs each exit.
$runner = Join-Path $Dir 'run-exporter.ps1'
@"
`$log = '$Dir\exporter.log'
while (`$true) {
  Add-Content `$log ("{0}  start" -f (Get-Date -Format s))
  & '$venv\Scripts\glances.exe' -C '$conf' --export prometheus --quiet --disable-plugin ports,cloud,connections
  Add-Content `$log ("{0}  exited with code {1}; restarting in 10 s" -f (Get-Date -Format s), `$LASTEXITCODE)
  Start-Sleep 10
}
"@ | Set-Content $runner -Encoding ascii

# 4. Scheduled task: run the runner at logon, no time limit. Re-registering stops a running copy.
Stop-ScheduledTask 'kube-dev Glances exporter' -ErrorAction SilentlyContinue
Get-Process glances -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$venv\*" } | Stop-Process -Force
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' `
  -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$runner`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) `
  -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName 'kube-dev Glances exporter' -Action $action -Trigger $trigger `
  -Settings $settings -Description 'Glances Prometheus exporter for kube-dev (host-glances.ps1)' -Force | Out-Null
Start-ScheduledTask 'kube-dev Glances exporter'
Write-Output "Registered and started 'kube-dev Glances exporter' -> http://${BindIP}:$Port/metrics"
