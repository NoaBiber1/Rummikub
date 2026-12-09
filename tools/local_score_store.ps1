<#
Local score storage for run_dev.ps1 and run_demo.ps1 (they dot-source this).

The backend writes scores (history, community challenges, leaderboard) to
Firestore with Google credentials. A PC without them cannot write to the real
database, so a locally solved game was not saved. On such a PC these functions
run the Firestore emulator instead: the backend writes to it and the app reads
from it, with the project's own firestore.rules. The games stay on this PC, in
%LOCALAPPDATA%\RummikubLocalScores, and are kept between runs. Sign-in still
uses the real Firebase project.

The emulator runs from that folder, with a copy of firestore.rules, and not
from the repo: its Java process cannot open a file whose path has non-English
letters, and the repo may be in such a folder.

A PC that has Google credentials (GOOGLE_APPLICATION_CREDENTIALS, or
`gcloud auth application-default login`) is left alone: its backend writes to
the real Firestore.

Needs Node.js and Java, like firestore_rules_test.
#>

# Starts the emulator when this PC has no Google credentials. Returns what
# Stop-LocalScoreStore needs, with .Port for the app; $null when the real
# Firestore is used.
function Start-LocalScoreStore {
    param([string]$Frontend, [switch]$DryRun)

    $adc = if ($env:APPDATA) { Join-Path $env:APPDATA 'gcloud\application_default_credentials.json' } else { '' }
    if ($env:GOOGLE_APPLICATION_CREDENTIALS -or ($adc -and (Test-Path $adc))) { return $null }

    $port = 8686
    $project = (Get-Content (Join-Path $Frontend '.firebaserc') -Raw | ConvertFrom-Json).projects.default
    $folder = Join-Path $env:LOCALAPPDATA 'RummikubLocalScores'
    # Relative to $folder, where the emulator runs.
    $data = 'data'
    $tests = Join-Path $Frontend 'firestore_rules_test'
    $cli = Join-Path $tests 'node_modules\.bin\firebase.cmd'
    $arguments = @('emulators:start', '--only', 'firestore', '--project', $project)
    if (Test-Path (Join-Path $folder $data)) { $arguments += @('--import', $data) }

    Write-Host "No Google credentials on this PC: scores are saved to a local Firestore emulator (port $port, data in $folder)."
    $store = @{ Port = $port; Project = $project; Data = $data; Cli = $cli; Folder = $folder; Process = $null }
    if ($DryRun) {
        Write-Host "[dry run] emulator (in $folder): firebase $($arguments -join ' ')"
        return $store
    }

    New-Item -ItemType Directory -Force $folder | Out-Null
    Copy-Item (Join-Path $Frontend 'firestore.rules') $folder -Force
    @{
        firestore = @{ rules = 'firestore.rules' }
        emulators = @{ firestore = @{ host = '0.0.0.0'; port = $port }; ui = @{ enabled = $false } }
    } | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $folder 'firebase.json') -Encoding ascii

    if (-not (Test-Path $cli)) {
        Write-Host 'Installing the Firebase emulator tools (first run only)...'
        Push-Location $tests
        try { npm install --no-audit --no-fund | Out-Null } finally { Pop-Location }
    }
    $store.Process = Start-Process $cli -WorkingDirectory $folder -ArgumentList $arguments -PassThru

    Write-Host "Waiting for the Firestore emulator on port $port..."
    # The first run also downloads the emulator itself.
    $deadline = (Get-Date).AddSeconds(180)
    $ready = $false
    while (-not $ready -and (Get-Date) -lt $deadline) {
        if ($store.Process.HasExited) { throw 'The Firestore emulator exited during startup. Check its window for the error.' }
        try {
            Invoke-WebRequest "http://127.0.0.1:$port/" -UseBasicParsing -TimeoutSec 2 | Out-Null
            $ready = $true
        } catch {
            Start-Sleep -Milliseconds 500
        }
    }
    if (-not $ready) { throw "The Firestore emulator did not answer on port $port within 180 s." }

    # The backend (started next) writes to the emulator when this is set.
    $env:FIRESTORE_EMULATOR_HOST = "127.0.0.1:$port"
    return $store
}

# Saves the emulator's data for the next run and stops it.
function Stop-LocalScoreStore {
    param($Store)
    if (-not $Store -or -not $Store.Process) { return }
    if (-not $Store.Process.HasExited) {
        Push-Location $Store.Folder
        try {
            & $Store.Cli emulators:export $Store.Data --force --project $Store.Project 2>&1 | Out-Null
        } catch {
            Write-Warning "The local scores of this run were not kept: $_"
        } finally {
            Pop-Location
        }
        # /T also stops the emulator's Java process.
        & taskkill /PID $Store.Process.Id /T /F 2>&1 | Out-Null
    }
    Remove-Item Env:FIRESTORE_EMULATOR_HOST -ErrorAction SilentlyContinue
}
