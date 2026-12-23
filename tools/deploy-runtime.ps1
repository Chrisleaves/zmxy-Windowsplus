param(
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = 'F:\zmxy\zmxyol\app'
$destination = Join-Path $root 'runtime\ZmxyolPlus'
$patchedSwf = Join-Path $root 'dist\zmair-viewport.swf'
if (-not (Test-Path -LiteralPath $patchedSwf)) {
    throw 'dist\zmair-viewport.swf missing. Run tools\build.ps1 first.'
}
& (Join-Path $PSScriptRoot 'verify-original.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Original app baseline check failed.' }
$runtimeRoot = [IO.Path]::GetFullPath((Join-Path $root 'runtime'))
$destinationFull = [IO.Path]::GetFullPath($destination)
if (-not $destinationFull.StartsWith($runtimeRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Refusing to write outside the repository runtime directory.'
}
if (Test-Path -LiteralPath $destinationFull) {
    if (-not $Force) { throw "Runtime copy already exists: $destinationFull. Use -Force to replace it." }
    Remove-Item -LiteralPath $destinationFull -Recurse -Force
}
New-Item -ItemType Directory -Path $destinationFull -Force | Out-Null
Copy-Item -Path (Join-Path $source '*') -Destination $destinationFull -Recurse -Force
Move-Item -LiteralPath (Join-Path $destinationFull 'zmair.swf') -Destination (Join-Path $destinationFull 'zmair-original.swf')
Copy-Item -LiteralPath $patchedSwf -Destination (Join-Path $destinationFull 'zmair.swf') -Force
Remove-Item -LiteralPath (Join-Path $destinationFull 'windowsplus-host.log'),(Join-Path $destinationFull 'windowsplus-debug.flag') -ErrorAction SilentlyContinue
Write-Output "Generated isolated runtime: $destinationFull"
Write-Output ("Original wrapper retained as zmair-original.swf: {0}" -f (Get-FileHash -LiteralPath (Join-Path $destinationFull 'zmair-original.swf') -Algorithm SHA256).Hash)
Write-Output ("Patched wrapper installed as zmair.swf: {0}" -f (Get-FileHash -LiteralPath (Join-Path $destinationFull 'zmair.swf') -Algorithm SHA256).Hash)
