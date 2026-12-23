param(
    [string]$AppDir = '',
    [switch]$ResetBaseline
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve-app.ps1')

$app = Resolve-SourceAppDir -RepoRoot $root -ExplicitAppDir $AppDir
$runtimeDir = Join-Path $root 'runtime'
$localManifest = Join-Path $runtimeDir 'original-app.baseline.sha256'

function Get-DirectorySnapshot {
    param([string]$Dir)
    $map = [ordered]@{}
    $files = @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force | Sort-Object FullName)
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($Dir.Length + 1).Replace('\', '/')
        $hash = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToUpperInvariant()
        $map[$rel] = $hash
    }
    return $map
}

function Write-LocalBaseline {
    param([string]$Dir, [string]$OutFile, $Snapshot)
    New-Item -ItemType Directory -Path (Split-Path -Parent $OutFile) -Force | Out-Null
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# source_app_dir=$Dir")
    foreach ($kv in $Snapshot.GetEnumerator()) {
        $lines.Add(("{0}  {1}" -f $kv.Value, $kv.Key))
    }
    [System.IO.File]::WriteAllLines($OutFile, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

$needCreate = $ResetBaseline -or (-not (Test-Path -LiteralPath $localManifest -PathType Leaf))
$recordedAppDir = ''
$expected = @{}

if (-not $needCreate) {
    foreach ($line in [System.IO.File]::ReadAllLines($localManifest)) {
        if ($line -match '^# source_app_dir=(.+)$') {
            $recordedAppDir = $Matches[1].Trim()
        } elseif ($line -match '^([0-9A-Fa-f]{64})  (.+)$') {
            $expected[$Matches[2].Replace('\', '/')] = $Matches[1].ToUpperInvariant()
        }
    }
    if ($expected.Count -eq 0 -or ($recordedAppDir -and -not [string]::Equals($recordedAppDir, $app, [System.StringComparison]::OrdinalIgnoreCase))) {
        $needCreate = $true
    }
}

$actual = Get-DirectorySnapshot -Dir $app

if ($needCreate) {
    Write-LocalBaseline -Dir $app -OutFile $localManifest -Snapshot $actual
    Write-Output ("Initialized machine-local read-only baseline for {0}: {1} files pinned to {2}." -f $app, $actual.Count, $localManifest)
    exit 0
}

$mismatches = New-Object System.Collections.Generic.List[string]
foreach ($kv in $actual.GetEnumerator()) {
    if (-not $expected.ContainsKey($kv.Key)) {
        $mismatches.Add("UNEXPECTED $($kv.Key)")
    } elseif ($expected[$kv.Key] -ne $kv.Value) {
        $mismatches.Add("MODIFIED   $($kv.Key)")
    }
}
foreach ($rel in $expected.Keys) {
    if (-not $actual.Contains($rel)) {
        $mismatches.Add("MISSING    $rel")
    }
}

if ($mismatches.Count -gt 0) {
    $mismatches | ForEach-Object { Write-Output $_ }
    throw ("Original app verification failed for {0}: {1} difference(s). If the official client was updated, re-run with -ResetBaseline." -f $app, $mismatches.Count)
}

Write-Output ("Original app unchanged ({0}): {1} files match local baseline." -f $app, $expected.Count)
exit 0
