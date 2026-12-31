<#
.SYNOPSIS
  Update the root 24/7 guard scripts on the phone via adb.

.DESCRIPTION
  Pulls the latest branch, re-checks out the .sh files so they keep LF
  line endings (Windows checkout can turn them CRLF, which breaks sh on
  Android), pushes them to /data/adb/service.d/ with root, chmod 755,
  then optionally reboots and verifies the guard log.

.EXAMPLE
  .\scripts\root-24x7\update-via-adb.ps1
  .\scripts\root-24x7\update-via-adb.ps1 -Reboot
  .\scripts\root-24x7\update-via-adb.ps1 -NoPull
#>
param(
    [switch]$Reboot,
    [switch]$NoPull
)

$ErrorActionPreference = "Stop"
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
Set-Location $RepoRoot

$Scripts = @("mt5_oom_guard.sh", "adbd_local.sh")

if (-not $NoPull) {
    Write-Host "== git pull ==" -ForegroundColor Cyan
    git pull
    if ($LASTEXITCODE -ne 0) { throw "git pull failed" }
}

Write-Host "== force LF checkout of .sh files ==" -ForegroundColor Cyan
foreach ($name in $Scripts) {
    $path = "scripts/root-24x7/$name"
    if (Test-Path $path) { Remove-Item $path -Force }
    git checkout -- $path
    $size = (Get-Item $path).Length
    Write-Host "$name : $size bytes"
}

Write-Host "== check adb device ==" -ForegroundColor Cyan
adb wait-for-device
adb devices

foreach ($name in $Scripts) {
    $path = "scripts/root-24x7/$name"
    if (-not (Test-Path $path)) { Write-Warning "skip missing $path"; continue }
    Write-Host "== push $name ==" -ForegroundColor Cyan
    adb push $path "/data/local/tmp/$name"
    if ($LASTEXITCODE -ne 0) { throw "adb push $name failed" }
    adb shell "su -c 'mv /data/local/tmp/$name /data/adb/service.d/$name && chmod 755 /data/adb/service.d/$name && ls -l /data/adb/service.d/$name'"
    if ($LASTEXITCODE -ne 0) { throw "install $name failed (root granted to adb shell?)" }
}

if ($Reboot) {
    Write-Host "== reboot phone ==" -ForegroundColor Cyan
    adb reboot
    adb wait-for-device
    Write-Host "device back, waiting 60s for guard first log line..."
    Start-Sleep -Seconds 60
}

Write-Host "== guard log (last 3 lines) ==" -ForegroundColor Cyan
adb shell "tail -n 3 /sdcard/Download/mt5_ram_watch.log"
Write-Host "Done. Healthy line contains children= and phantom_cap=2147483647." -ForegroundColor Green
