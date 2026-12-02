# Passthrough regression pass: plays one title per bitstream format with Passthrough on (and off),
# checks what actually reached the audio output, prints a pass/fail table and writes a log.
#
# Android (TV box or phone over adb, a build with the Probe alias):
#   powershell -File tools/passthrough-check.ps1 -Platform android -Serial <adb serial> `
#     -Titles 'ac3=<ratingKey>,eac3=<key>,dts=<key>,dtshd=<key>,truehd=<key>'
#   On: a DIRECT AudioFlinger output must open with that format (or IEC61937), not in standby, its
#   frames advancing; again after a pause and resume and after a seek forward.
#   Off: no bitstream output, a PCM output advancing in real time instead.
#   A format the TV or receiver doesn't take shows as PCM with Passthrough on: that is a FAIL to
#   look at (the HDMI sink's formats are written to the log), not necessarily a bug.
#
# Windows (a Release build):
#   powershell -File tools/passthrough-check.ps1 -Platform windows -Titles '...' [-Exe <Liquiflux.exe>]
#   On: either the bitstream output opened, or the 6 s fallback to decoded sound fired; either way
#   playback must move (never stuck at 0:00) and stay in sync. Run again from 10 minutes in.
#   Off: plays, in sync.
#
# Probe switches used: play, playat, quit (Windows), at (Windows), passthrough / nopassthrough,
# player (Android), noscrobble, nointro. Nothing in Settings is changed.
param(
  [Parameter(Mandatory)][ValidateSet('android', 'windows')][string]$Platform,
  # Format=ratingKey pairs, e.g. 'ac3=946,eac3=6953'. Names: ac3, eac3, dts, dtshd, truehd.
  [Parameter(Mandatory)][string]$Titles,
  [string]$Serial,
  [string]$Exe,
  # Android: exo (Android Player) or mpv.
  [string]$Player = 'exo',
  [switch]$SkipOff,
  [string]$Out = (Join-Path $env:TEMP "passthrough-check-$(Get-Date -f yyyyMMdd-HHmmss)")
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 has no $PSScriptRoot in parameter defaults.
if (-not $Exe) { $Exe = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) '..\app\build\windows\x64\runner\Release\Liquiflux.exe' }
New-Item -ItemType Directory -Force $Out | Out-Null
$log = Join-Path $Out 'passthrough-check.log'
function Log([string]$m) { $l = "$(Get-Date -f T) $m"; Write-Host $l; Add-Content $log $l }
$pairs = foreach ($p in $Titles.Split(',')) { $k, $v = $p.Trim().Split('='); [pscustomobject]@{ Format = $k; Key = $v } }
$results = New-Object System.Collections.ArrayList
function Result([string]$fmt, [string]$mode, [bool]$ok, [string]$detail) {
  [void]$results.Add([pscustomobject]@{ Format = $fmt; Mode = $mode; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }); Detail = $detail })
  Log "$fmt $mode $(if ($ok) { 'PASS' } else { 'FAIL' }): $detail"
}

# ------------------------------------------------------------------ Android
$adb = if ($env:ANDROID_HOME) { Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe' } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe' }
if (-not (Test-Path $adb)) { $adb = 'adb' }
$app = 'com.foehammer.liquiflux'
function Adb { & $adb -s $Serial @args }

# The live output threads in `dumpsys media.audio_flinger` (closed ones are listed with a leading -).
function Outputs([string]$dump) {
  $threads = @(); $cur = $null
  foreach ($line in ($dump -split "`r?`n")) {
    if ($line -match '^Output thread \S+, name (\S+), tid \d+, type \d+ \((\w+)\)') {
      $cur = [ordered]@{ Name = $Matches[1]; Type = $Matches[2]; Standby = $true; Rate = 0; Format = ''; Mask = ''; Frames = [int64]0 }
      $threads += $cur; continue
    }
    if ($line -match '^\S' -or -not $cur) { $cur = $null; continue }
    if ($line -match '^\s+Standby: (\w+)') { $cur.Standby = $Matches[1] -eq 'yes' }
    elseif ($line -match '^\s+Sample rate: (\d+)') { $cur.Rate = [int]$Matches[1] }
    elseif ($line -match '^\s+(HAL|Processing) format: \S+ \((AUDIO_FORMAT_\w+)\)' -and -not $cur.Format.StartsWith('AUDIO_FORMAT_IEC')) { $cur.Format = $Matches[2] }
    elseif ($line -match '^\s+Channel mask: (\S+)') { $cur.Mask = $Matches[1] }
    elseif ($line -match '^\s+Frames written: (\d+)') { $cur.Frames = [int64]$Matches[1] }
  }
  $threads
}
function Bitstream($t) { $t.Type -eq 'DIRECT' -and $t.Format -and $t.Format -notmatch 'PCM' }
function Snap { $d = (Adb shell dumpsys media.audio_flinger) -join "`n"; @{ At = Get-Date; Outputs = @(Outputs $d); Raw = $d } }
# The busy output (not in standby, frames advancing) between two snapshots, with its rate of play.
# Every output that is awake and advancing between two snapshots; a bitstream one first.
function FlowingAll($a, $b) {
  $all = foreach ($t in $b.Outputs) {
    if ($t.Standby) { continue }
    $before = $a.Outputs | Where-Object { $_.Name -eq $t.Name } | Select-Object -First 1
    if (-not $before -or $t.Frames -le $before.Frames -or $t.Rate -le 0) { continue }
    $real = ($t.Frames - $before.Frames) / $t.Rate / ($b.At - $a.At).TotalSeconds
    [pscustomobject]@{ T = $t; Real = [math]::Round($real, 2) }
  }
  @($all | Sort-Object { -not (Bitstream $_.T) })
}
function Flowing($a, $b) { FlowingAll $a $b | Select-Object -First 1 }

function Run-Android($fmt, $key, [bool]$on) {
  $mode = if ($on) { 'on' } else { 'off' }
  $tag = "$fmt-$mode"
  $flags = "nointro,noscrobble,play=$key,playat=8,player=$Player," + $(if ($on) { 'passthrough' } else { 'nopassthrough' })
  Adb logcat -c
  Adb shell input keyevent KEYCODE_WAKEUP | Out-Null
  Adb shell am start -n "$app/com.foehammer.console_app.Probe" --es probe $flags | Out-Null
  Start-Sleep 30
  $s1 = Snap; Start-Sleep 5; $s2 = Snap
  Set-Content (Join-Path $Out "$tag-audioflinger.txt") $s2.Raw
  $flows = FlowingAll $s1 $s2
  $play = $flows | Select-Object -First 1
  $notes = @()
  $ok = $true
  if (-not $play) { $ok = $false; $notes += 'no output playing' }
  elseif ($on -and -not (Bitstream $play.T)) { $ok = $false; $notes += "PCM output ($($play.T.Format), $($play.T.Type)), no bitstream" }
  elseif (-not $on -and (Bitstream $play.T)) { $ok = $false; $notes += "bitstream output ($(($flows | Where-Object { Bitstream $_.T } | ForEach-Object { $_.T.Format }) -join ', ')) with Passthrough off" }
  if ($play) {
    $notes += "$($play.T.Type) $($play.T.Format) $($play.T.Rate) Hz mask $($play.T.Mask), frames x$($play.Real) of real time"
    # PCM frames are samples, so they must keep pace with the clock. A bitstream's are counted
    # in its own units (AC3 x0.5, E-AC3 x2, DTS x4, TrueHD and DTS-HD about x10, varying with
    # the bitrate), so for those it only has to keep moving.
    if (-not (Bitstream $play.T) -and ($play.Real -lt 0.9 -or $play.Real -gt 1.1)) { $ok = $false; $notes += 'PCM not playing in real time' }
  }
  # Pause, resume, then a seek forward: the same kind of output must carry on.
  Adb shell input keyevent KEYCODE_MEDIA_PLAY_PAUSE | Out-Null; Start-Sleep 3
  $p1 = Snap; Start-Sleep 3; $p2 = Snap
  if (Flowing $p1 $p2) { $ok = $false; $notes += 'still playing while paused' }
  Adb shell input keyevent KEYCODE_MEDIA_PLAY_PAUSE | Out-Null; Start-Sleep 4
  $r1 = Snap; Start-Sleep 4; $r2 = Snap
  $resumed = Flowing $r1 $r2
  if (-not $resumed -or ($on -and -not (Bitstream $resumed.T))) { $ok = $false; $notes += 'no bitstream/sound after resume' }
  elseif (-not $on -and (Bitstream $resumed.T)) { $ok = $false; $notes += 'bitstream after resume with Passthrough off' }
  foreach ($i in 1..3) { Adb shell input keyevent KEYCODE_MEDIA_FAST_FORWARD | Out-Null; Start-Sleep 1 }
  Start-Sleep 6
  $k1 = Snap; Start-Sleep 4; $k2 = Snap
  $sought = Flowing $k1 $k2
  if (-not $sought -or ($on -and -not (Bitstream $sought.T))) { $ok = $false; $notes += 'no bitstream/sound after seek' }
  elseif (-not $on -and (Bitstream $sought.T)) { $ok = $false; $notes += 'bitstream after seek with Passthrough off' }
  elseif (-not (Bitstream $sought.T) -and ($sought.Real -lt 0.9 -or $sought.Real -gt 1.1)) { $ok = $false; $notes += "PCM after seek x$($sought.Real)" }
  $lc = (Adb logcat -d -v time flutter:V ExoPlane:V AndroidRuntime:E '*:S') -join "`n"
  Set-Content (Join-Path $Out "$tag-logcat.txt") $lc
  if ($lc -match "can.t play this title|FATAL EXCEPTION") { $ok = $false; $notes += 'player error (see logcat)' }
  # Back out of the player and the app, gently (never force-stop).
  foreach ($i in 1..4) { Adb shell input keyevent KEYCODE_BACK | Out-Null; Start-Sleep -Milliseconds 1500 }
  Adb shell input keyevent KEYCODE_HOME | Out-Null; Start-Sleep 4
  Result $fmt $mode $ok ($notes -join '; ')
}

# ------------------------------------------------------------------ Windows
function Run-Windows($fmt, $key, [bool]$on, [int]$at) {
  $mode = if ($on) { 'on' } else { 'off' }
  if ($at) { $mode += " from ${at}s" }
  $tag = "$fmt-$($mode -replace ' ', '-')"
  $quit = 45
  $env:LIQUIFLUX_PROBE = "play=$key,playat=8,full,quit=$quit,noscrobble,nointro," + $(if ($on) { 'passthrough' } else { 'nopassthrough' }) + $(if ($at) { ",at=$at" } else { '' })
  $env:LIQUIFLUX_PROBE_LOG = Join-Path $Out "$tag-probe.log"
  Remove-Item $env:LIQUIFLUX_PROBE_LOG -ErrorAction SilentlyContinue
  $p = Start-Process $Exe -WorkingDirectory (Split-Path $Exe) -PassThru
  if (-not $p.WaitForExit(($quit + 30) * 1000)) { $p.CloseMainWindow() | Out-Null; Start-Sleep 5; if (-not $p.HasExited) { $p.Kill() } }
  Start-Sleep 3
  $lines = if (Test-Path $env:LIQUIFLUX_PROBE_LOG) { Get-Content $env:LIQUIFLUX_PROBE_LOG } else { @() }
  $pos = @($lines | ForEach-Object { if ($_ -match 'probe video: .*avsync (\S+), at ([\d.]+)') { [pscustomobject]@{ Sync = [double]$Matches[1]; At = [double]$Matches[2] } } })
  $fell = [bool]($lines -match 'passthrough: no audio output opened')
  $notes = @()
  $ok = $true
  if (-not $pos) { $ok = $false; $notes += 'no playback lines in the probe log' }
  else {
    $last = $pos[-1]
    $moved = $last.At - [math]::Max($at, ($pos | Measure-Object At -Minimum).Minimum)
    $notes += "at $([math]::Round($last.At, 1)) s, moved $([math]::Round($moved, 1)) s, avsync $([math]::Round($last.Sync, 3))"
    if ($moved -lt 8) { $ok = $false; $notes += 'stuck (picture did not move)' }
    if ([math]::Abs($last.Sync) -gt 0.1) { $ok = $false; $notes += 'out of sync' }
  }
  if ($on) { $notes += $(if ($fell) { 'fell back to decoded sound' } else { 'bitstream output kept' }) }
  Result $fmt $mode $ok ($notes -join '; ')
}

# ------------------------------------------------------------------ run
Log "passthrough check: $Platform, titles $Titles, out $Out"
if ($Platform -eq 'android') {
  if (-not $Serial) { throw 'Android needs -Serial (adb serial)' }
  & $adb connect $Serial | Out-Null
  Adb shell "dumpsys package $app | grep versionName" | ForEach-Object { Log "app: $($_.Trim())" }
  # What the HDMI sink says it takes, to read a PCM-with-Passthrough-on result against.
  Adb shell "dumpsys audio | grep -i -E 'surround|encoded|hdmi'" | Select-Object -First 20 | ForEach-Object { Add-Content $log "  sink: $_" }
  foreach ($t in $pairs) {
    Run-Android $t.Format $t.Key $true
    if (-not $SkipOff) { Run-Android $t.Format $t.Key $false }
  }
  Adb shell input keyevent KEYCODE_SLEEP | Out-Null
} else {
  if (-not (Test-Path $Exe)) { throw "No build at $Exe (flutter build windows --release, or pass -Exe)" }
  foreach ($t in $pairs) {
    Run-Windows $t.Format $t.Key $true 0
    Run-Windows $t.Format $t.Key $true 600
    if (-not $SkipOff) { Run-Windows $t.Format $t.Key $false 0 }
  }
}
$table = $results | Format-Table -AutoSize -Wrap | Out-String -Width 200
Write-Host $table
Add-Content $log $table
$failed = @($results | Where-Object Result -eq 'FAIL').Count
Log "$($results.Count - $failed) passed, $failed failed. Log: $log"
exit [int]($failed -gt 0)
