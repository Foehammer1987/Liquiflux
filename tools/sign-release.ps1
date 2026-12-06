<#
.SYNOPSIS
  Signs a GitHub release's SHA256SUMS.txt with Foehammer's two minisign keys (Ed25519, which the
  in-app updater checks today, and post-quantum SLH-DSA, which it will check once Dart can: #221).

.DESCRIPTION
  Run on the PC that holds the key, after promote-to-github.ps1 pushed a new version and GitHub's
  release workflow finished (APKs included: that step rewrites SHA256SUMS.txt). It:
    1. reads release v<Version> on GitHub and downloads its SHA256SUMS.txt;
    2. stops unless every file of the release is listed and matches GitHub's own sha256 for it;
    3. signs it with both keys (minisign asks for each key's password), with the trusted comment
       "liquiflux v<Version>", which the app checks, and verifies both with the public keys;
    4. uploads SHA256SUMS.txt.minisig (Ed25519) and .minisig2 (SLH-DSA), replacing older ones.
  The app (lib/services/updater.dart, updateKeys) refuses any update without this signature.

  Needs minisign on PATH (winget install -e --id jedisct1.minisign) and env GITHUB_PROMOTE_TOKEN
  (the promotion token: Contents read and write). The token is only used in memory.

  Exit codes: 0 signed, 1 setup error, 2 release not ready (missing, pre-release, or a file
  isn't listed yet), 3 a listed checksum doesn't match GitHub's, 4 signing failed, 5 upload failed.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\sign-release.ps1 1.2.1
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Version,
  [string]$GitHubRepo = 'Foehammer1987/Liquiflux',
  [string]$SecretKey = "$env:USERPROFILE\.liquiflux\minisign.key",
  [string]$PublicKey = "$env:USERPROFILE\.liquiflux\minisign.pub",
  [string]$SecretKey2 = "$env:USERPROFILE\.liquiflux\minisign2.key",
  [string]$PublicKey2 = "$env:USERPROFILE\.liquiflux\minisign2.pub",
  [switch]$DryRun
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Stop-With([int]$code, [string]$text) {
  Write-Host $text -ForegroundColor Red
  exit $code
}

$Version = $Version.TrimStart('v')
if ($Version -notmatch '^\d+\.\d+\.\d+$') { Stop-With 1 "Give a plain version like 1.2.1, not '$Version'." }
if (-not (Get-Command minisign -ErrorAction SilentlyContinue)) { Stop-With 1 'minisign is not on PATH: winget install -e --id jedisct1.minisign, then open a new terminal.' }
if (-not (Test-Path $SecretKey) -or -not (Test-Path $PublicKey)) { Stop-With 1 "No key at $SecretKey / $PublicKey (minisign -G -E -p <pub> -s <key>; -E for Ed25519, which the app reads)." }
$token = $env:GITHUB_PROMOTE_TOKEN
if ((Get-Content $PublicKey -TotalCount 2)[-1] -notmatch '^RW') { Stop-With 1 "$PublicKey isn't an Ed25519 key (its key line should start RW): make it with minisign -G -E." }
if (-not (Test-Path $SecretKey2) -or -not (Test-Path $PublicKey2)) { Stop-With 1 "No post-quantum key at $SecretKey2 / $PublicKey2 (minisign -G -p <pub> -s <key>, minisign 2 or later)." }
if ((Get-Content $PublicKey2 -TotalCount 2)[-1] -notmatch '^U0') { Stop-With 1 "$PublicKey2 isn't an SLH-DSA key (its key line should start U0): make it with minisign 2's plain minisign -G." }
if (-not $token -and -not $DryRun) { Stop-With 1 'GITHUB_PROMOTE_TOKEN is not set (see docs/CI.md, Promoting to GitHub).' }

$headers = @{ 'User-Agent' = 'liquiflux-sign-release'; Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
if ($token) { $headers.Authorization = "Bearer $token" }
$work = Join-Path ([IO.Path]::GetTempPath()) "liquiflux-sign-$Version"
New-Item -ItemType Directory -Force $work | Out-Null
$sums = Join-Path $work 'SHA256SUMS.txt'
$sig = "$sums.minisig"
$sig2 = "$sums.minisig2"
Remove-Item -Force $sums, $sig, $sig2 -ErrorAction SilentlyContinue

# 1. The release and its checksum list.
try {
  $rel = Invoke-RestMethod -Headers $headers -Uri "https://api.github.com/repos/$GitHubRepo/releases/tags/v$Version"
} catch { Stop-With 2 "GitHub has no release v$Version yet (wait for its release workflow): $($_.Exception.Message)" }
if ($rel.draft -or $rel.prerelease) { Stop-With 2 "v$Version is a draft or pre-release; the app ignores those." }
$sumsAsset = @($rel.assets | Where-Object name -eq 'SHA256SUMS.txt')
if (-not $sumsAsset) { Stop-With 2 "v$Version has no SHA256SUMS.txt yet." }
Invoke-WebRequest -Headers $headers -Uri $sumsAsset[0].browser_download_url -OutFile $sums -UseBasicParsing

# 2. Every file listed, and listed with GitHub's own sha256 for the upload.
$listed = @{}
foreach ($line in Get-Content $sums) {
  if ($line -match '^([0-9a-fA-F]{64}) [ *]?(.+)$') { $listed[$Matches[2]] = $Matches[1].ToLower() }
}
foreach ($a in $rel.assets) {
  if ($a.name -in 'SHA256SUMS.txt', 'SHA256SUMS.txt.minisig', 'SHA256SUMS.txt.minisig2') { continue }
  if (-not $listed.ContainsKey($a.name)) { Stop-With 2 "$($a.name) isn't in SHA256SUMS.txt yet: wait for the release workflow to finish (APKs come last)." }
  $digest = if ($a.PSObject.Properties['digest'] -and $a.digest) { "$($a.digest)" } else { '' }
  if ($digest -and $digest -ne "sha256:$($listed[$a.name])") { Stop-With 3 "$($a.name): SHA256SUMS.txt says $($listed[$a.name]) but GitHub recorded $digest. Don't sign; find out why." }
}
Write-Host "v${Version}: $($listed.Count) files listed, all matching GitHub's checksums."

# 3. Sign with each key (minisign asks for each password) and check each signature.
foreach ($k in @(@($SecretKey, $PublicKey, $sig), @($SecretKey2, $PublicKey2, $sig2))) {
  & minisign -S -s $k[0] -m $sums -x $k[2] -t "liquiflux v$Version"
  if ($LASTEXITCODE -ne 0) { Stop-With 4 "minisign could not sign with $($k[0]) (wrong password?)." }
  & minisign -V -p $k[1] -m $sums -x $k[2] | Out-Null
  if ($LASTEXITCODE -ne 0) { Stop-With 4 "The new signature doesn't verify with $($k[1]) (wrong key pair?)." }
}
if ($DryRun) { Write-Host "Dry run: signed $sig and $sig2, not uploaded."; exit 0 }

# 4. Upload both, replacing older signatures.
try {
  foreach ($old in @($rel.assets | Where-Object { $_.name -in 'SHA256SUMS.txt.minisig', 'SHA256SUMS.txt.minisig2' })) {
    Invoke-RestMethod -Method Delete -Headers $headers -Uri "https://api.github.com/repos/$GitHubRepo/releases/assets/$($old.id)" | Out-Null
  }
  foreach ($f in $sig, $sig2) {
    $up = "https://uploads.github.com/repos/$GitHubRepo/releases/$($rel.id)/assets?name=$(Split-Path -Leaf $f)"
    Invoke-RestMethod -Method Post -Headers $headers -Uri $up -ContentType 'application/octet-stream' -InFile $f | Out-Null
  }
} catch { Stop-With 5 "Upload failed: $($_.Exception.Message)" }
Write-Host "Signed v$Version. The in-app updater will now install it." -ForegroundColor Green
exit 0
