param(
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'src\WindowsPlus\Program.cs'
$assembly = Join-Path $root 'src\WindowsPlus\AssemblyInfo.cs'
$manifest = Join-Path $root 'src\WindowsPlus\app.manifest'
$dist = Join-Path $root 'dist'
$output = Join-Path $dist 'windowsplus.exe'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $csc)) {
    throw 'Cannot find the built-in .NET Framework C# compiler (csc.exe).'
}
if ($Clean -and (Test-Path -LiteralPath $dist)) {
    Remove-Item -LiteralPath $dist -Recurse -Force
}
New-Item -ItemType Directory -Path $dist -Force | Out-Null

& $csc /nologo /target:winexe /platform:anycpu /optimize+ /debug- /codepage:65001 `
    "/out:$output" "/win32manifest:$manifest" $source $assembly
if ($LASTEXITCODE -ne 0) {
    throw "csc compilation failed with exit code $LASTEXITCODE"
}
$file = Get-Item -LiteralPath $output
Write-Output ("Built {0} ({1} bytes)" -f $file.FullName, $file.Length)
Write-Output ("SHA256 {0}" -f (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash)

# Build the derived wrapper from the pinned, still-unmodified original app.
$python = Get-Command python.exe -ErrorAction SilentlyContinue
if (-not $python) { throw 'python.exe not found on PATH (needed by tools\patch-wrapper.py).' }
$originalSwf = 'F:\zmxy\zmxyol\app\zmair.swf'
$patchedSwf = Join-Path $dist 'zmair-viewport.swf'
& $python.Source -B -X utf8 (Join-Path $root 'tools\patch-wrapper.py') $originalSwf $patchedSwf zoom
if ($LASTEXITCODE -ne 0) { throw "Wrapper patch build failed: $LASTEXITCODE" }
