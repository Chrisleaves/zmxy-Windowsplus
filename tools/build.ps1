param(
    [switch]$Clean,
    [string]$AppDir = '',
    [string]$PythonPath = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve-app.ps1')

$source = Join-Path $root 'src\WindowsPlus\Program.cs'
$assembly = Join-Path $root 'src\WindowsPlus\AssemblyInfo.cs'
$manifest = Join-Path $root 'src\WindowsPlus\app.manifest'
$dist = Join-Path $root 'dist'
$output = Join-Path $dist 'windowsplus.exe'

$cscCandidates = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
)
$csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $csc) {
    $cscCmd = Get-Command 'csc.exe' -ErrorAction SilentlyContinue
    if ($cscCmd) { $csc = $cscCmd.Source }
}
if (-not $csc) {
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

# Build the derived wrapper from the read-only original app (resolved dynamically).
$sourceAppDir = Resolve-SourceAppDir -RepoRoot $root -ExplicitAppDir $AppDir
$originalSwf = Join-Path $sourceAppDir 'zmair.swf'
$patchedSwf = Join-Path $dist 'zmair-viewport.swf'
$py = Resolve-PythonCommand -ExplicitPythonPath $PythonPath
$pyArgs = @() + $py.PrefixArgs + @('-B', '-X', 'utf8', (Join-Path $root 'tools\patch-wrapper.py'), $originalSwf, $patchedSwf, 'zoom')
& $py.Exe @pyArgs
if ($LASTEXITCODE -ne 0) {
    throw "Wrapper patch build failed: $LASTEXITCODE"
}
Write-Output ("Derived wrapper source app: {0}" -f $sourceAppDir)
