<#
Back up the vision weights to a private Google Cloud Storage bucket. Roboflow is
gone, so the trained weights exist only on the disk that trained them. From the
repo root:

    .\tools\backup_weights.ps1 -Bucket rummikub-weights -DryRun     # show what would run
    .\tools\backup_weights.ps1 -Bucket rummikub-weights             # upload today's snapshot
    .\tools\backup_weights.ps1 -Bucket rummikub-weights -Restore -Snapshot 2026-11-15

A snapshot is gs://<bucket>/weights/<snapshot>/<file path> plus manifest.json
(path, bytes and SHA-256 of every file). Upload never overwrites an object, so a
snapshot cannot change after the fact. Restore downloads into -Out (default
weights_restore\<snapshot>, never over the working weights) and checks every
hash against the manifest.

One-time setup, with the team's GCP project:

    gcloud auth login
    gcloud config set project <project-id>
    gcloud storage buckets create gs://<bucket> --location=europe-west1 `
        --uniform-bucket-level-access --public-access-prevention
#>
param(
    [Parameter(Mandatory = $true)][string]$Bucket,
    # Relative to the repo root. A missing file is skipped with a warning.
    [string[]]$Files = @('detect\best.pt', 'detect\v1.pt', 'runs\detect_v2\best.pt', 'classify\best.pt', 'classify_v2\best.pt', 'classify_v3\best.pt'),
    [string]$Snapshot = (Get-Date -Format 'yyyy-MM-dd'),
    [switch]$Restore,
    [string]$Out = '',
    # Print the gcloud commands instead of running them.
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'

$repo = Split-Path $PSScriptRoot -Parent
$prefix = "gs://$($Bucket -replace '^gs://', '' -replace '/+$', '')/weights/$Snapshot"

if (-not $DryRun -and -not (Get-Command gcloud -ErrorAction SilentlyContinue)) {
    throw 'gcloud is not installed: https://cloud.google.com/sdk/docs/install'
}

function Invoke-Gcloud([string[]]$Arguments) {
    if ($DryRun) {
        Write-Host "gcloud $($Arguments -join ' ')"
        return
    }
    & gcloud @Arguments
    if ($LASTEXITCODE -ne 0) { throw "gcloud $($Arguments -join ' ') failed ($LASTEXITCODE)" }
}

if ($Restore) {
    $target = if ($Out) { $Out } else { Join-Path $repo "weights_restore\$Snapshot" }
    if ($DryRun) {
        Write-Host "gcloud storage cp $prefix/manifest.json $target\manifest.json"
        Write-Host "then every file in the manifest from $prefix/ into $target, checking SHA-256"
        return
    }
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    $manifestPath = Join-Path $target 'manifest.json'
    Invoke-Gcloud @('storage', 'cp', "$prefix/manifest.json", $manifestPath)
    $manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json
    $bad = 0
    foreach ($entry in $manifest.files) {
        $local = Join-Path $target ($entry.path -replace '/', '\')
        New-Item -ItemType Directory -Force -Path (Split-Path $local -Parent) | Out-Null
        Invoke-Gcloud @('storage', 'cp', "$prefix/$($entry.path)", $local)
        $hash = (Get-FileHash $local -Algorithm SHA256).Hash.ToLower()
        if ($hash -ne $entry.sha256) {
            Write-Warning "$($entry.path): SHA-256 $hash, manifest says $($entry.sha256)"
            $bad++
        } else {
            Write-Host "ok  $($entry.path)"
        }
    }
    if ($bad) { throw "$bad file(s) failed the hash check" }
    Write-Host "Restored $($manifest.files.Count) file(s) into $target"
    return
}

$entries = @()
foreach ($file in $Files) {
    $local = Join-Path $repo $file
    if (-not (Test-Path $local -PathType Leaf)) {
        Write-Warning "skipped, not found: $file"
        continue
    }
    $item = Get-Item $local
    $entries += [ordered]@{
        path   = ($file -replace '\\', '/')
        bytes  = $item.Length
        sha256 = (Get-FileHash $local -Algorithm SHA256).Hash.ToLower()
        modified = $item.LastWriteTimeUtc.ToString('o')
    }
}
if (-not $entries) { throw 'no weight files found' }

$manifestPath = Join-Path ([IO.Path]::GetTempPath()) "rummikub-weights-$Snapshot.json"
[ordered]@{ snapshot = $Snapshot; created = (Get-Date).ToUniversalTime().ToString('o'); files = $entries } |
    ConvertTo-Json -Depth 4 | Set-Content -Path $manifestPath -Encoding utf8

foreach ($entry in $entries) {
    Invoke-Gcloud @('storage', 'cp', '--no-clobber', (Join-Path $repo $entry.path), "$prefix/$($entry.path)")
}
Invoke-Gcloud @('storage', 'cp', '--no-clobber', $manifestPath, "$prefix/manifest.json")
Remove-Item $manifestPath -ErrorAction SilentlyContinue

Write-Host ''
foreach ($entry in $entries) { Write-Host ("{0}  {1,12:N0} B  {2}" -f $entry.sha256.Substring(0, 12), $entry.bytes, $entry.path) }
if (-not $DryRun) { Write-Host "Snapshot $prefix ($($entries.Count) file(s))" }
