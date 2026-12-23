$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = [IO.Path]::GetFullPath((Join-Path $root '..\..\app'))
$manifest = Join-Path $root 'baseline.sha256'
$expected = @{}
foreach ($line in [IO.File]::ReadAllLines($manifest)) {
    if ($line -match '^([0-9A-Fa-f]{64})  (.+)$') {
        $expected[$Matches[2].Replace('/', '\')] = $Matches[1].ToUpperInvariant()
    }
}
$mismatches = New-Object System.Collections.Generic.List[string]
$actualFiles = @{}
Get-ChildItem -LiteralPath $app -Recurse -File -Force | ForEach-Object {
    $rel = $_.FullName.Substring($app.Length + 1)
    $actualFiles[$rel] = $true
    $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    if (-not $expected.ContainsKey($rel)) {
        $mismatches.Add("UNEXPECTED $rel")
    } elseif ($expected[$rel] -ne $hash) {
        $mismatches.Add("MODIFIED   $rel")
    }
}
foreach ($rel in $expected.Keys) {
    if (-not $actualFiles.ContainsKey($rel)) {
        $mismatches.Add("MISSING    $rel")
    }
}
if ($mismatches.Count -gt 0) {
    $mismatches | ForEach-Object { Write-Output $_ }
    throw "Original app verification failed: $($mismatches.Count) difference(s)."
}
Write-Output "Original app unchanged: $($expected.Count) files match baseline.sha256."
exit 0

