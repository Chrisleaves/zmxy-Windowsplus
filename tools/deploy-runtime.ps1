param(
    [switch]$Force,
    [string]$AppDir = '',
    [switch]$ResetBaseline,
    [switch]$KeepFixedWindowXml
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve-app.ps1')

$source = Resolve-SourceAppDir -RepoRoot $root -ExplicitAppDir $AppDir
$destination = Join-Path $root 'runtime\ZmxyolPlus'
$patchedSwf = Join-Path $root 'dist\zmair-viewport.swf'
if (-not (Test-Path -LiteralPath $patchedSwf -PathType Leaf)) {
    throw 'dist\zmair-viewport.swf missing. Run tools\build.ps1 first.'
}

$verifyArgs = @{ AppDir = $source }
if ($ResetBaseline) { $verifyArgs['ResetBaseline'] = $true }
& (Join-Path $PSScriptRoot 'verify-original.ps1') @verifyArgs
if ($LASTEXITCODE -ne 0) { throw 'Original app baseline check failed.' }

$runtimeRoot = [System.IO.Path]::GetFullPath((Join-Path $root 'runtime')).TrimEnd('\')
$destinationFull = [System.IO.Path]::GetFullPath($destination).TrimEnd('\')
if (-not ($destinationFull + '\').StartsWith($runtimeRoot + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
    throw 'Refusing to write outside the repository runtime directory.'
}

if (Test-Path -LiteralPath $destinationFull) {
    if (-not $Force) {
        throw "Runtime copy already exists: $destinationFull. Use -Force to replace it."
    }
    Remove-Item -LiteralPath $destinationFull -Recurse -Force
}

New-Item -ItemType Directory -Path $destinationFull -Force | Out-Null
Copy-Item -Path (Join-Path $source '*') -Destination $destinationFull -Recurse -Force
Move-Item -LiteralPath (Join-Path $destinationFull 'zmair.swf') -Destination (Join-Path $destinationFull 'zmair-original.swf')
Copy-Item -LiteralPath $patchedSwf -Destination (Join-Path $destinationFull 'zmair.swf') -Force

# Enable native window resizing/maximizing on the isolated runtime copy only (original app stays untouched).
$isolatedXml = Join-Path $destinationFull 'META-INF\AIR\application.xml'
if (-not $KeepFixedWindowXml -and (Test-Path -LiteralPath $isolatedXml -PathType Leaf)) {
    $xmlText = [System.IO.File]::ReadAllText($isolatedXml, [System.Text.Encoding]::UTF8)
    $updatedXml = $xmlText -replace '<maximizable>\s*false\s*</maximizable>', '<maximizable>true</maximizable>'
    $updatedXml = $updatedXml -replace '<resizable>\s*false\s*</resizable>', '<resizable>true</resizable>'
    if ($updatedXml -ne $xmlText) {
        [System.IO.File]::WriteAllText($isolatedXml, $updatedXml, (New-Object System.Text.UTF8Encoding($false)))
        Write-Output 'Enabled native <maximizable> and <resizable> in isolated runtime application.xml.'
    }
}

Remove-Item -LiteralPath (Join-Path $destinationFull 'windowsplus-host.log'), (Join-Path $destinationFull 'windowsplus-debug.flag') -ErrorAction SilentlyContinue

# Re-verify original app was not touched.
& (Join-Path $PSScriptRoot 'verify-original.ps1') -AppDir $source
if ($LASTEXITCODE -ne 0) { throw 'Post-deploy original app integrity check failed.' }

Write-Output "Generated isolated runtime: $destinationFull"
Write-Output ("Source app (read-only): {0}" -f $source)
Write-Output ("Original wrapper retained as zmair-original.swf: {0}" -f (Get-FileHash -LiteralPath (Join-Path $destinationFull 'zmair-original.swf') -Algorithm SHA256).Hash)
Write-Output ("Patched wrapper installed as zmair.swf: {0}" -f (Get-FileHash -LiteralPath (Join-Path $destinationFull 'zmair.swf') -Algorithm SHA256).Hash)
