param(
    [string]$AppDir = '',
    [string]$PythonPath = '',
    [switch]$SkipOptionalExe,
    [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot)).TrimEnd('\')
. (Join-Path $PSScriptRoot 'resolve-app.ps1')

$expectedOriginalSwfSha256 = 'A893F0FAD5197ACD72F5733A2CBF3D0AFEE4AA6E4C9F29CF45469B57B0444A01'

function Get-DirectoryHashMap {
    param([string]$Dir)
    $map = [ordered]@{}
    $files = @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force | Sort-Object FullName)
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($Dir.Length + 1).Replace('\', '/')
        $map[$rel] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToUpperInvariant()
    }
    return $map
}

function Write-HashManifest {
    param([string]$Dir, [string]$OutFile, $HashMap)
    New-Item -ItemType Directory -Path (Split-Path -Parent $OutFile) -Force | Out-Null
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# source_app_dir=$Dir")
    foreach ($kv in $HashMap.GetEnumerator()) {
        $lines.Add(("{0}  {1}" -f $kv.Value, $kv.Key))
    }
    [System.IO.File]::WriteAllLines($OutFile, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-HashManifest {
    param([string]$ManifestPath)
    $map = @{}
    foreach ($line in [System.IO.File]::ReadAllLines($ManifestPath)) {
        if ($line -match '^([0-9A-Fa-f]{64})  (.+)$') {
            $map[$Matches[2].Replace('\', '/')] = $Matches[1].ToUpperInvariant()
        }
    }
    return $map
}

function Ensure-GameNotRunning {
    $procs = @(Get-Process -Name 'zmxy_online', 'Zmxyol_Launcher' -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return }
    Write-Output '[INFO] 检测到以下游戏进程正在运行:'
    foreach ($p in $procs) { Write-Output ("  - {0} (PID={1})" -f $p.ProcessName, $p.Id) }
    if (-not $NonInteractive) {
        $ans = Read-Host '需要关闭以上进程才能安全注入前端外壳，是否自动关闭? (Y/N)'
        if ($ans -notin @('Y', 'y')) {
            throw '用户取消操作，请先手动关闭游戏窗口后重试。'
        }
    }
    $procs | Stop-Process -Force -ErrorAction Stop
    Start-Sleep -Seconds 1
    Write-Output '[OK] 已关闭运行中的游戏进程。'
}

# Step 1: Environment check
$envArgs = @{}
if ($AppDir) { $envArgs['AppDir'] = $AppDir }
if ($PythonPath) { $envArgs['PythonPath'] = $PythonPath }
& (Join-Path $PSScriptRoot 'check-env.ps1') @envArgs
if ($LASTEXITCODE -ne 0) {
    throw '环境检查未通过，已中止构建与注入。'
}

$sourceApp = Resolve-SourceAppDir -RepoRoot $root -ExplicitAppDir $AppDir
$py = Resolve-PythonCommand -ExplicitPythonPath $PythonPath

Write-Output ''
Write-Output '=== 1/5 检查游戏进程占用 ==='
Ensure-GameNotRunning

# Step 2: Backup original frontend shell files & full app SHA-256 baseline (idempotent)
Write-Output '=== 2/5 备份原版前端外壳并记录全目录 SHA-256 基线 ==='
$backupDir = Join-Path $root 'backups'
$backupAppDir = Join-Path $backupDir 'app-original'
$backupSwf = Join-Path $backupAppDir 'zmair.swf'
$backupXml = Join-Path $backupAppDir 'META-INF\AIR\application.xml'
$manifestFile = Join-Path $backupDir 'original-app.sha256'
$stateFile = Join-Path $backupDir 'patch-state.json'

$appSwf = Join-Path $sourceApp 'zmair.swf'
$appXml = Join-Path $sourceApp 'META-INF\AIR\application.xml'

$hasValidBackup = (Test-Path -LiteralPath $backupSwf -PathType Leaf) -and
                  (Test-Path -LiteralPath $backupXml -PathType Leaf) -and
                  (Test-Path -LiteralPath $manifestFile -PathType Leaf)

if ($hasValidBackup) {
    $bkSwfHash = (Get-FileHash -LiteralPath $backupSwf -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($bkSwfHash -ne $expectedOriginalSwfSha256) {
        throw "已有原版备份 zmair.swf 指纹异常 ($bkSwfHash)，拒绝继续以保护原版文件。"
    }
    Write-Output "[OK] 沿用已有原版备份（防重复注入覆盖原版）: $backupAppDir"
} else {
    $curSwfHash = (Get-FileHash -LiteralPath $appSwf -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($curSwfHash -ne $expectedOriginalSwfSha256) {
        throw "原版 zmair.swf 指纹不匹配 ($curSwfHash)，已中止注入。"
    }
    $snapshot = Get-DirectoryHashMap -Dir $sourceApp
    Write-HashManifest -Dir $sourceApp -OutFile $manifestFile -HashMap $snapshot
    New-Item -ItemType Directory -Path (Split-Path -Parent $backupSwf) -Force | Out-Null
    New-Item -ItemType Directory -Path (Split-Path -Parent $backupXml) -Force | Out-Null
    Copy-Item -LiteralPath $appSwf -Destination $backupSwf -Force
    Copy-Item -LiteralPath $appXml -Destination $backupXml -Force

    # Verify backup files are byte-exact
    if ((Get-FileHash -LiteralPath $backupSwf -Algorithm SHA256).Hash.ToUpperInvariant() -ne $snapshot['zmair.swf']) {
        throw '备份 zmair.swf 哈希校验失败，已中止。'
    }
    if ((Get-FileHash -LiteralPath $backupXml -Algorithm SHA256).Hash.ToUpperInvariant() -ne $snapshot['META-INF/AIR/application.xml']) {
        throw '备份 application.xml 哈希校验失败，已中止。'
    }
    Write-Output ("[OK] 已备份原版前端外壳并记录 {0} 个文件的 SHA-256 基线: {1}" -f $snapshot.Count, $manifestFile)
}

# Step 3: Build derived frontend wrapper (+ optional windowsplus.exe)
Write-Output '=== 3/5 构建前端窗口适配补丁 ==='
$distDir = Join-Path $root 'dist'
New-Item -ItemType Directory -Path $distDir -Force | Out-Null
$patchedSwf = Join-Path $distDir 'zmair-viewport.swf'

$pyArgs = @() + $py.PrefixArgs + @('-B', '-X', 'utf8', (Join-Path $root 'tools\patch-wrapper.py'), $backupSwf, $patchedSwf, 'zoom')
& $py.Exe @pyArgs
if ($LASTEXITCODE -ne 0) {
    throw "构建前端外壳补丁失败 (exit $LASTEXITCODE)"
}
$patchedSwfHash = (Get-FileHash -LiteralPath $patchedSwf -Algorithm SHA256).Hash.ToUpperInvariant()

if (-not $SkipOptionalExe) {
    $cscCandidates = @(
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
    )
    $csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if ($csc) {
        $exeOut = Join-Path $distDir 'windowsplus.exe'
        & $csc /nologo /target:winexe /platform:anycpu /optimize+ /debug- /codepage:65001 `
            "/out:$exeOut" `
            "/win32manifest:$(Join-Path $root 'src\WindowsPlus\app.manifest')" `
            (Join-Path $root 'src\WindowsPlus\Program.cs') `
            (Join-Path $root 'src\WindowsPlus\AssemblyInfo.cs')
        if ($LASTEXITCODE -eq 0) {
            Write-Output "[OK] 已同步编译可选启动器: $exeOut"
        }
    }
}

# Step 4: Inject ONLY the 2 frontend window shell files into app (never touch game content, exe, or user data)
Write-Output '=== 4/5 注入前端窗口壳到游戏目录（仅替换 zmair.swf 与 application.xml 窗口属性） ==='
$xmlText = [System.IO.File]::ReadAllText($backupXml, [System.Text.Encoding]::UTF8)
$updatedXml = $xmlText -replace '<maximizable>\s*false\s*</maximizable>', '<maximizable>true</maximizable>'
$updatedXml = $updatedXml -replace '<resizable>\s*false\s*</resizable>', '<resizable>true</resizable>'
if ($updatedXml -eq $xmlText) {
    Write-Output '[INFO] application.xml 中未发现 false 窗口限制标签，保持原内容。'
}

Copy-Item -LiteralPath $patchedSwf -Destination $appSwf -Force
[System.IO.File]::WriteAllText($appXml, $updatedXml, (New-Object System.Text.UTF8Encoding($false)))

# Post-inject verification: confirm ONLY zmair.swf and META-INF/AIR/application.xml changed!
$baselineMap = Read-HashManifest -ManifestPath $manifestFile
$currentMap = Get-DirectoryHashMap -Dir $sourceApp
$allowedChanged = @('zmair.swf', 'META-INF/AIR/application.xml')
$unexpected = @()
foreach ($kv in $baselineMap.GetEnumerator()) {
    if ($allowedChanged -contains $kv.Key) { continue }
    if (-not $currentMap.Contains($kv.Key) -or $currentMap[$kv.Key] -ne $kv.Value) {
        $unexpected += $kv.Key
    }
}
if ($unexpected.Count -gt 0) {
    throw ("检测到非预期文件变化: {0}" -f ($unexpected -join ', '))
}

$state = [ordered]@{
    appDir          = $sourceApp
    injectedAt      = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    originalSwfHash = (Get-FileHash -LiteralPath $backupSwf -Algorithm SHA256).Hash.ToUpperInvariant()
    originalXmlHash = (Get-FileHash -LiteralPath $backupXml -Algorithm SHA256).Hash.ToUpperInvariant()
    patchedSwfHash  = $patchedSwfHash
    patchedXmlHash  = (Get-FileHash -LiteralPath $appXml -Algorithm SHA256).Hash.ToUpperInvariant()
}
[System.IO.File]::WriteAllText($stateFile, ($state | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))

Write-Output "[OK] 前端窗口外壳注入完成，其余原版文件 100% 未变更。"

# Step 5: Generate root 卸载补丁.bat (pure ASCII + CRLF, self-deleting on clean rollback)
Write-Output '=== 5/5 生成一键卸载还原脚本 (卸载补丁.bat) ==='
$uninstallBatPath = Join-Path $root '卸载补丁.bat'
$batLines = @(
    '@echo off',
    'setlocal',
    'chcp 65001 >nul',
    'title windowsplus Uninstall ^& Rollback',
    '',
    'set "REPO_DIR=%~dp0"',
    'if "%REPO_DIR:~-1%"=="\" set "REPO_DIR=%REPO_DIR:~0,-1%"',
    'set "PS_SCRIPT=%REPO_DIR%\tools\uninstall-patch.ps1"',
    '',
    'if not exist "%PS_SCRIPT%" (',
    '    echo [ERROR] Missing uninstall script: %PS_SCRIPT%',
    '    if /i not "%~1"=="--non-interactive" pause',
    '    exit /b 1',
    ')',
    '',
    'set "PS_ARGS="',
    'if /i "%~1"=="--non-interactive" set "PS_ARGS=-NonInteractive"',
    '',
    'echo ============================================================',
    'echo   windowsplus Uninstall ^& Rollback Tool',
    'echo   Repo Dir: %REPO_DIR%',
    'echo ============================================================',
    'if /i not "%~1"=="--non-interactive" (',
    '    set "CONFIRM="',
    '    set /p "CONFIRM=Restore original app and delete all generated files? [Y/N] (default Y): "',
    '    if not "%CONFIRM%"=="" (',
    '        if /i not "%CONFIRM%"=="Y" (',
    '            echo [INFO] Cancelled by user.',
    '            pause',
    '            exit /b 0',
    '        )',
    '    )',
    ')',
    '',
    'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %PS_ARGS%',
    'set "RC=%errorlevel%"',
    'if not "%RC%"=="0" (',
    '    echo.',
    '    echo [ERROR] Uninstall failed with code %RC%. Backups were preserved.',
    '    if /i not "%~1"=="--non-interactive" pause',
    '    exit /b %RC%',
    ')',
    '',
    'echo.',
    'echo [OK] Rollback complete. Removing this uninstall bat...',
    'if /i not "%~1"=="--non-interactive" pause',
    '(goto) 2>nul & del /f /q "%~f0"'
)
$batText = ($batLines -join "`r`n") + "`r`n"
[System.IO.File]::WriteAllText($uninstallBatPath, $batText, [System.Text.Encoding]::ASCII)
Write-Output "[OK] 已生成卸载脚本: $uninstallBatPath"

Write-Output ''
Write-Output '============================================================'
Write-Output '  构建与注入全部完成!'
Write-Output '============================================================'
Write-Output "1. 现在可以直接双击桌面快捷方式或 $sourceApp\zmxy_online.exe 启动游戏。"
Write-Output '2. 游戏将保持原版默认窗口大小启动，可随时点击右上角最大化或拖动边框自由缩放。'
Write-Output "3. 如需彻底恢复原版并清除所有生成文件，双击运行: $uninstallBatPath"
exit 0
