# Host-side BabyLine backup: take a fresh MySQL dump through the master, then copy all dumps
# from babyline-backups\ to a second disk. Run by the "kube-dev BabyLine backup" scheduled task.
# Works with Windows PowerShell 5.1. Never deletes anything at the destination.
param(
  [string]$Destination = 'D:\kube-dev-backups\babyline',
  [string]$LogFile     = 'D:\kube-dev-backups\backup.log'
)
$ErrorActionPreference = 'Continue'
$project = $PSScriptRoot
$source  = Join-Path $project 'babyline-backups'
$vagrant = 'C:\Program Files\Vagrant\bin\vagrant.exe'

New-Item -ItemType Directory -Force -Path $Destination, (Split-Path $LogFile) | Out-Null
function Write-Log([string]$msg) {
  $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  Add-Content -Path $LogFile -Value $line
  Write-Output $line
}

Write-Log 'start'

# 1. Fresh dump (skipped if the master VM is not running)
Set-Location $project
$state = & $vagrant status kube-dev-master --machine-readable 2>$null |
  Where-Object { $_ -match ',state,' } | ForEach-Object { ($_ -split ',')[3] }
if ($state -eq 'running') {
  $out = & $vagrant ssh kube-dev-master -c "kubectl --kubeconfig /vagrant/kubeconfig -n babyline exec mysql-0 -c mysql -- sh /scripts/backup.sh" 2>&1
  if ($LASTEXITCODE -eq 0) { Write-Log ("dump ok: " + (($out | Select-String 'backup:') -join ' ')) }
  else { Write-Log ("dump FAILED (exit $LASTEXITCODE): " + (($out | Select-Object -Last 3) -join ' | ')) }
} else {
  Write-Log "dump skipped: kube-dev-master is '$state'"
}

# 2. Copy dumps to the destination (new and changed files only; nothing is deleted there)
if (Test-Path $source) {
  robocopy $source $Destination 'babyline-*.sql.gz' /XO /R:2 /W:5 /NP /NJH /NJS /NDL | Out-Null
  if ($LASTEXITCODE -lt 8) {
    $n = (Get-ChildItem $Destination -Filter 'babyline-*.sql.gz').Count
    Write-Log "copy ok: $n dump(s) in $Destination"
  } else {
    Write-Log "copy FAILED: robocopy exit $LASTEXITCODE"
    exit 1
  }
} else {
  Write-Log "copy skipped: $source does not exist"
}
Write-Log 'done'
