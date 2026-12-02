<#
.SYNOPSIS
  Runs the Maestro device flows (.maestro/) on a TV, phone or tablet and keeps the results.

.PARAMETER Device
  adb serial, or ip:port for a network device (connected first).

.PARAMETER Suite
  tv or phone: the folder under .maestro to run.

.PARAMETER Lock
  A lock file to wait for and hold while the run lasts, for a shared device. A lock older than
  20 minutes is taken to be left over and replaced.

.PARAMETER Out
  Where results go. Default: dist\device-flows\<time>.

.PARAMETER Maestro
  Path to maestro(.bat). Default: the MAESTRO_BIN environment variable, then maestro on PATH,
  then %USERPROFILE%\.maestro\bin (where Maestro's installer puts it).

.PARAMETER Orientation
  Phone suite only: portrait, landscape or both (the default). Each orientation's results go in a
  folder of its own under -Out. The device's rotation setting is read first and put back after,
  also when a run fails. Ignored for the TV suite.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\device-flows.ps1 -Device 203.0.113.20:5555 -Suite tv

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\device-flows.ps1 -Device 203.0.113.30:41515 -Suite phone -Orientation both
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Device,
  [ValidateSet('tv', 'phone')][string]$Suite = 'tv',
  [string]$Lock = '',
  [string]$Out = '',
  [string]$Maestro = '',
  [ValidateSet('portrait', 'landscape', 'both')][string]$Orientation = 'both'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Find-Tool([string]$name, [string[]]$more) {
  $cmd = Get-Command $name -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  foreach ($p in $more) { if ($p -and (Test-Path $p)) { return $p } }
  throw "$name was not found. Install it or add it to PATH."
}
$adb = Find-Tool 'adb' @("$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe", "$env:ANDROID_HOME\platform-tools\adb.exe")
if ($Maestro) {
  if (-not (Test-Path $Maestro)) { throw "Maestro was not found at $Maestro." }
  $maestro = $Maestro
} elseif ($env:MAESTRO_BIN -and (Test-Path $env:MAESTRO_BIN)) {
  $maestro = $env:MAESTRO_BIN
} else {
  $maestro = Find-Tool 'maestro' @("$env:USERPROFILE\.maestro\bin\maestro.bat", "$env:USERPROFILE\maestro\bin\maestro.bat")
}

if (-not $Out) { $Out = Join-Path $root ("dist\device-flows\" + (Get-Date -Format 'yyyyMMdd-HHmmss') + "-$Suite") }
New-Item -ItemType Directory -Force -Path $Out | Out-Null

$held = $false
try {
  if ($Lock) {
    $waited = 0
    while ((Test-Path $Lock) -and ((Get-Date) - (Get-Item $Lock).LastWriteTime).TotalMinutes -lt 20) {
      if ($waited -ge 20) { throw "The device is still locked after 20 minutes ($Lock)." }
      Write-Host "Device in use (lock file). Waiting a minute."
      Start-Sleep -Seconds 60
      $waited++
    }
    Set-Content -Path $Lock -Value "device flows ($Suite), started $(Get-Date -Format o)"
    $held = $true
  }

  if ($Device -match ':\d+$') { & $adb connect $Device | Out-Host }
  $state = (& $adb -s $Device get-state 2>&1 | Out-String).Trim()
  if ($state -ne 'device') { throw "adb can't reach $Device (state: $state)." }
  $version = (& $adb -s $Device shell dumpsys package com.foehammer.liquiflux | Select-String 'versionName=' | Select-Object -First 1)
  if (-not $version) { throw "Liquiflux is not installed on $Device." }
  Write-Host "Liquiflux on ${Device}: $("$version".Trim())"

  # Phones run each orientation in turn; a TV has one.
  $turns = if ($Suite -ne 'phone') { @('') } elseif ($Orientation -eq 'both') { @('portrait', 'landscape') } else { @($Orientation) }
  # "free" or "lock <n>": what the device had before, put back at the end.
  $rotationBefore = if ($Suite -eq 'phone') { ("$(& $adb -s $Device shell cmd window user-rotation)").Trim() } else { '' }
  $code = 0
  try {
    foreach ($turn in $turns) {
      $dir = if ($turn) { Join-Path $Out $turn } else { $Out }
      New-Item -ItemType Directory -Force -Path $dir | Out-Null
      if ($turn) {
        & $adb -s $Device shell cmd window user-rotation lock $(if ($turn -eq 'landscape') { 1 } else { 0 }) | Out-Null
        Start-Sleep -Seconds 2
        Write-Host "--- $turn"
      }
      Push-Location $dir
      try {
        # Screenshots and Maestro's own logs go under the results folder (otherwise Maestro keeps
        # them in %USERPROFILE%\.maestro\tests); the report next to them.
        & $maestro --device $Device test (Join-Path $root ".maestro\$Suite") --format junit --output (Join-Path $dir 'report.xml') --test-output-dir (Join-Path $dir 'maestro') 2>&1 | Tee-Object -FilePath (Join-Path $dir 'maestro.log')
        if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
      } finally { Pop-Location }
    }
  } finally {
    if ($rotationBefore -match '^lock (\d)') { & $adb -s $Device shell cmd window user-rotation lock $Matches[1] | Out-Null }
    elseif ($rotationBefore) { & $adb -s $Device shell cmd window user-rotation free | Out-Null }
  }
  Write-Host "Results: $Out"
  exit $code
} finally {
  if ($held) { Remove-Item -Force $Lock -ErrorAction SilentlyContinue }
}
