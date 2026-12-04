# ======================================================================
#  EvaAsu installer (bootstrap)  -  Beyond Digital.
#
#  Run from any PowerShell (pin the URL to a release tag, never to main):
#    irm https://raw.githubusercontent.com/USERNAME/EvaAsu/v1.0.0/install.ps1 | iex
#
#  What it does:
#    1. Asks for Administrator rights (UAC).
#    2. Downloads EvaAsu.ps1 from the SAME pinned tag/commit.
#    3. Verifies its SHA-256 (against $ExpectedSha256, or the published .sha256 file).
#    4. Saves it to C:\Program Files\EvaAsu\core (only admins can write there).
#    5. Starts the EvaAsu window.
#  It aborts if anything does not match. It changes nothing else on your PC.
# ======================================================================
$Repo           = 'EvaAsu/EvaAsu'
$Ref            = 'v1.0.0'   # release tag or full 40-character commit SHA. Do NOT use 'main'.
$ExpectedSha256 = ''         # optional: paste the hash published on a second trusted channel

$ErrorActionPreference = 'Stop'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $base = "https://raw.githubusercontent.com/$Repo/$Ref"

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-Host 'Requesting Administrator rights...'
        $cmd = "irm '$base/install.ps1' | iex"
        Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $cmd)
        return
    }

    $dir = Join-Path $env:ProgramFiles 'EvaAsu\core'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $tmp = Join-Path $dir 'EvaAsu.ps1.download'
    Invoke-WebRequest -UseBasicParsing -Uri "$base/EvaAsu.ps1" -OutFile $tmp

    $hash = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLower()
    $published = $null
    try { $published = ([string](Invoke-RestMethod -UseBasicParsing -Uri "$base/EvaAsu.ps1.sha256")).Trim().Split(' ')[0].ToLower() } catch {}
    $want = if ($ExpectedSha256) { $ExpectedSha256.Trim().ToLower() } else { $published }
    if (-not $want) { throw 'No SHA-256 available to verify the download. Aborting.' }
    if ($hash -ne $want) {
        Remove-Item -LiteralPath $tmp -Force
        throw "SHA-256 mismatch. Expected $want but got $hash. Aborting."
    }

    $final = Join-Path $dir 'EvaAsu.ps1'
    Move-Item -LiteralPath $tmp -Destination $final -Force
    Write-Host "Verified SHA-256: $hash"
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $final + '"'))
    Write-Host 'EvaAsu is starting...'
}
catch {
    Write-Host ('EvaAsu setup failed: ' + $_.Exception.Message) -ForegroundColor Red
    [void](Read-Host 'Press Enter to close')
}
