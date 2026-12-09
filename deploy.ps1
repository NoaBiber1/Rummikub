<#
Deploys the backend to Cloud Run and, with -Hosting, the web app to Firebase
Hosting, whose /solve and /vision/** rewrites point at that service, together
with the Firestore rules and indexes the app depends on.

    .\deploy.ps1                       # backend only
    .\deploy.ps1 -Hosting              # backend, then the web app + Firestore rules
    .\deploy.ps1 -Hosting -SkipBackend # web app + Firestore rules only
    .\deploy.ps1 -MinInstances 1       # keep one instance warm (demo day; billed while idle)
    .\deploy.ps1 -Classifier classify\best.pt   # other weights, relative to the repo root
    .\deploy.ps1 -DryRun               # print the commands, change nothing

The service name and region come from the Cloud Run rewrites in
Project-Rummikub_frontend\firebase.json, so the two cannot drift apart. The
weights are copied into project_rummikub_backend\weights\ for the build and
removed afterwards. Needs gcloud (signed in) and, for -Hosting, flutter and the
Firebase CLI. First-time setup is in DEPLOY.md.
#>
param(
    [string]$Project = 'rummikub-solver-360e1',
    # The pair EVALUATION.md measured best (236/237 tiles on the held-out photos).
    [string]$Detector = 'detect\best.pt',
    [string]$Classifier = 'classify_v2\best.pt',
    [int]$MinInstances = 0,
    # Caps the bill if the public endpoint is hammered.
    [int]$MaxInstances = 3,
    [switch]$Hosting,
    [switch]$SkipBackend,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'

$backend = Join-Path $PSScriptRoot 'project_rummikub_backend'
$frontend = Join-Path $PSScriptRoot 'Project-Rummikub_frontend'
$firebase = Get-Content (Join-Path $frontend 'firebase.json') -Raw | ConvertFrom-Json
$run = @($firebase.hosting.rewrites | Where-Object { $_.run } | ForEach-Object { $_.run })
if ($run.Count -eq 0) { throw 'firebase.json has no Cloud Run rewrite.' }
$service = $run[0].serviceId
$region = $run[0].region

function Resolve-RepoPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { $Path } else { Join-Path $PSScriptRoot $Path }
}
$weights = [ordered]@{
    'detector.pt'   = Resolve-RepoPath $Detector
    'classifier.pt' = Resolve-RepoPath $Classifier
}

$deployArgs = @(
    'run', 'deploy', $service,
    '--source', $backend,
    '--project', $Project,
    '--region', $region,
    '--allow-unauthenticated',
    '--memory', '2Gi',
    # 4 vCPU recognizes a board + rack pair in about half the time of 2.
    '--cpu', '4',
    '--cpu-boost',
    '--concurrency', '8',
    '--timeout', '120',
    '--min-instances', $MinInstances,
    '--max-instances', $MaxInstances,
    '--quiet'
)

function Invoke-Checked([string]$What, [scriptblock]$Command) {
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "$What failed (exit code $LASTEXITCODE)." }
}

if ($DryRun) {
    if (-not $SkipBackend) {
        foreach ($entry in $weights.GetEnumerator()) {
            Write-Host "[dry run] copy $($entry.Value) -> $backend\weights\$($entry.Key)"
        }
        Write-Host "[dry run] gcloud $($deployArgs -join ' ')"
    }
    if ($Hosting) {
        Write-Host "[dry run] (in $frontend) flutter build web --release"
        Write-Host "[dry run] (in $frontend) firebase deploy --only hosting,firestore --project $Project"
    }
    return
}

if (-not $SkipBackend) {
    if (-not (Get-Command gcloud -ErrorAction SilentlyContinue)) {
        throw 'gcloud is not installed: https://cloud.google.com/sdk/docs/install (then see DEPLOY.md).'
    }
    foreach ($path in $weights.Values) {
        if (-not (Test-Path $path)) { throw "Missing weights: $path. Pass -Detector / -Classifier." }
    }

    $staged = Join-Path $backend 'weights'
    New-Item -ItemType Directory -Force $staged | Out-Null
    try {
        Write-Host "Deploying $service to Cloud Run ($Project, $region) with:"
        foreach ($entry in $weights.GetEnumerator()) {
            Copy-Item $entry.Value (Join-Path $staged $entry.Key) -Force
            # Matches the manifest written by tools\backup_weights.ps1.
            $hash = (Get-FileHash $entry.Value -Algorithm SHA256).Hash.ToLower()
            Write-Host "  $($entry.Key): $($entry.Value)  sha256 $hash"
        }
        Invoke-Checked 'gcloud run deploy' { gcloud @deployArgs }
    } finally {
        Remove-Item $staged -Recurse -Force -ErrorAction SilentlyContinue
    }

    $url = (gcloud run services describe $service --project $Project --region $region --format 'value(status.url)').Trim()
    $health = Invoke-RestMethod "$url/health" -TimeoutSec 60
    if ($health.status -ne 'ok') { throw "$url/health did not answer ok." }
    Write-Host "Backend is up: $url"
}

if ($Hosting) {
    Push-Location $frontend
    try {
        Invoke-Checked 'flutter build web' { flutter build web --release }
        # Firestore rules and indexes ship with the app: deploying Hosting alone
        # once left production on expired test-mode rules, denying every read.
        Invoke-Checked 'firebase deploy' { firebase deploy --only 'hosting,firestore' --project $Project }
    } finally {
        Pop-Location
    }
    # Through the rewrite, as the hosted app calls it. /solve needs a Firebase
    # ID token, so the backend answers 401 with its own JSON detail; Hosting
    # alone would answer with index.html instead.
    $site = "https://$Project.web.app"
    $status = 0
    $detail = ''
    try {
        Invoke-RestMethod "$site/solve" -Method Post -ContentType 'application/json' `
            -Body '{"board": [], "rack": []}' -TimeoutSec 90 | Out-Null
    } catch {
        $status = [int]$_.Exception.Response.StatusCode
        $detail = "$($_.ErrorDetails.Message)"
    }
    if ($status -ne 401 -or $detail -notmatch 'Firebase ID token') {
        throw "$site/solve did not reach the backend through the Hosting rewrite (status $status)."
    }
    Write-Host "Web app is up: $site (its /solve reaches Cloud Run and asks for a token)"
}
