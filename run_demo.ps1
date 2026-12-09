<#
Local demo in one command, from the repo root:

    .\run_demo.ps1                     # backend + Flutter web app in Chrome
    .\run_demo.ps1 -Device windows     # any `flutter devices` id
    .\run_demo.ps1 -Lan                # a phone on the same Wi-Fi
    .\run_demo.ps1 -Classifier classify\best.pt   # the earlier classifier

Starts the FastAPI backend (solver + vision) in a second window, waits
until it answers, then runs the Flutter app against it. Vision runs locally
from the weights (-Classifier / -Detector, default classify_v2\best.pt and
detect\best.pt, the pair the cloud runs); without them only manual entry
works. See DEMO.md.

-Lan makes the backend listen on the network and points the app at this PC's
Wi-Fi address instead of 127.0.0.1, so a phone can reach it. Pass -HostAddress
to pick the address yourself.
#>
param(
    [int]$Port = 8000,
    [string]$Device = 'chrome',
    [switch]$Lan,
    [string]$HostAddress = '',
    # Vision weights, relative to the repo root. The defaults are the pair
    # EVALUATION.md measured best and deploy.ps1 ships.
    [string]$Classifier = 'classify_v2\best.pt',
    [string]$Detector = 'detect\best.pt',
    # Print what would run instead of starting the backend and the app.
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'

$backend = Join-Path $PSScriptRoot 'project_rummikub_backend'
$frontend = Join-Path $PSScriptRoot 'Project-Rummikub_frontend'
$classifier = if ([IO.Path]::IsPathRooted($Classifier)) { $Classifier } else { Join-Path $PSScriptRoot $Classifier }
$detector = if ([IO.Path]::IsPathRooted($Detector)) { $Detector } else { Join-Path $PSScriptRoot $Detector }

# -Lan: the app has to talk to this PC's network address, and uvicorn has to
# accept connections from other devices (it binds 127.0.0.1 by default).
if ($Lan -and -not $HostAddress) {
    $HostAddress = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
        Sort-Object { $_.InterfaceAlias -notlike '*Wi-Fi*' } |
        Select-Object -First 1).IPAddress
    if (-not $HostAddress) {
        throw 'Could not find a network address. Pass -HostAddress <your-ip>.'
    }
}
$bindHost = if ($HostAddress) { '0.0.0.0' } else { '127.0.0.1' }
$appHost = if ($HostAddress) { $HostAddress } else { '127.0.0.1' }

$visionEnv = ''
if ((Test-Path $classifier) -and (Test-Path $detector)) {
    $visionEnv = "`$env:CLS_WEIGHTS = '$classifier'; `$env:DETECTOR_WEIGHTS = '$detector'; "
    Write-Host "Vision: local detector + classifier.`n  detector:   $detector`n  classifier: $classifier"
} else {
    Write-Warning 'No local weights: recognition will fail; manual entry still works.'
}

if ($HostAddress) {
    Write-Host "Serving the app against http://${appHost}:$Port"
    Write-Host "Test this URL in the phone's browser first: http://${appHost}:$Port/health"
    Write-Host 'If that page does not load, allow the port once in an admin PowerShell:'
    Write-Host "  New-NetFirewallRule -DisplayName 'Rummikub backend $Port' -Direction Inbound -LocalPort $Port -Protocol TCP -Action Allow"
}

# Without Google credentials the scores go to a local Firestore emulator; the
# backend window inherits FIRESTORE_EMULATOR_HOST.
. (Join-Path $PSScriptRoot 'tools\local_score_store.ps1')
$scores = Start-LocalScoreStore -Frontend $frontend -DryRun:$DryRun

$backendCommand = "$visionEnv python -m uvicorn main:app --host $bindHost --port $Port"
if ($DryRun) {
    Write-Host "[dry run] backend: $backendCommand"
} else {
    Start-Process powershell -WorkingDirectory $backend -ArgumentList @(
        '-NoExit', '-Command', $backendCommand
    )
}

Write-Host "Waiting for the backend on port $Port..."
$deadline = (Get-Date).AddSeconds(90)
$ready = $false
while (-not $DryRun -and -not $ready -and (Get-Date) -lt $deadline) {
    try {
        Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 2 | Out-Null
        $ready = $true
    } catch {
        Start-Sleep -Milliseconds 500
    }
}
if (-not $DryRun -and -not $ready) {
    throw "The backend did not start on port $Port. Check the backend window for the error."
}

Set-Location $frontend
# /vision/workflow is derived from SOLVER_URL, so one define covers both.
$defines = @("--dart-define=SOLVER_URL=http://${appHost}:$Port/solve")
if ($scores) { $defines += "--dart-define=FIRESTORE_EMULATOR=${appHost}:$($scores.Port)" }
if ($DryRun) {
    Write-Host "[dry run] flutter: flutter run -d $Device $($defines -join ' ')"
} else {
    try {
        flutter run -d $Device @defines
    } finally {
        Stop-LocalScoreStore $scores
    }
}
