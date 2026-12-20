# Starts the kube-dev VMs after Windows starts. Run at sign-in by the "kube-dev autostart"
# scheduled task. `vagrant up` is a no-op for VMs that are already running, and does not
# re-provision. Works with Windows PowerShell 5.1.
param(
  [string]$LogFile = (Join-Path $PSScriptRoot 'autostart.log')
)
$ErrorActionPreference = 'Continue'
$vagrant = 'C:\Program Files\Vagrant\bin\vagrant.exe'
Set-Location $PSScriptRoot

function Write-Log([string]$msg) {
  $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  Add-Content -Path $LogFile -Value $line
  Write-Output $line
}

Write-Log 'autostart: vagrant up'
$out = & $vagrant up 2>&1
$code = $LASTEXITCODE
$out | Select-String '==> |Machine booted|already running|error|Error' | ForEach-Object { Write-Log ('  ' + $_.Line.Trim()) }
if ($code -ne 0) {
  Write-Log "autostart: vagrant up FAILED (exit $code)"
  exit $code
}

# Wait up to 5 minutes for all nodes to be Ready
$deadline = (Get-Date).AddMinutes(5)
do {
  Start-Sleep -Seconds 15
  $nodes = & $vagrant ssh kube-dev-master -c "kubectl get nodes --no-headers" 2>$null
  $notReady = @($nodes | Where-Object { $_ -and $_ -notmatch '\sReady\s' })
} while (($notReady.Count -gt 0 -or -not $nodes) -and (Get-Date) -lt $deadline)

if ($nodes -and $notReady.Count -eq 0) { Write-Log "autostart: all $(@($nodes).Count) nodes Ready" }
else { Write-Log ("autostart: nodes not all Ready after 5 min: " + ($notReady -join ' | ')) }
