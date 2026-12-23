param(
    [string]$AppDir = '',
    [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot)).TrimEnd('\')
. (Join-Path $PSScriptRoot 'resolve-app.ps1')

$backupDir = Join-Path $root 'backups'
$backupAppDir = Join-Path $backupDir 'app-original'
$backupSwf = Join-Path $backupAppDir 'zmair.swf'
$backupXml = Join-Path $backupAppDir 'META-INF\AIR\application.xml'
$manifestFile = Join-Path $backupDir 'original-app.sha256'
$stateFile = Join-Path $backupDir 'patch-state.json'

function Ensure-GameNotRunning {
    $procs = @(Get-Process -Name 'zmxy_online', 'Zmxyol_Launcher' -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return }
    Write-Output '[INFO] 检测到以下游戏进程正在运行:'
    foreach ($p in $procs) { Write-Output ("  - {0} (PID={1})" -f $p.ProcessName, $p.Id) }
    if (-not $NonInteractive) {
        $ans = Read-Host '需要关闭以上进程才能还原原版文件，是否自动关闭? (Y/N)'
        if ($ans -notin @('Y', 'y')) {
            throw '用户取消操作，请先手动关闭游戏窗口后重试。'
        }
    }
    $procs | Stop-Process -Force -ErrorAction Stop
    Start-Sleep -Seconds 1
    Write-Output '[OK] 已关闭运行中的游戏进程。'
}

Write-Output '=== 1/4 检查游戏进程占用 ==='
Ensure-GameNotRunning

# Resolve target app directory (prefer recorded state -> manifest header -> dynamic discovery)
$targetApp = ''
if ($AppDir) {
    $targetApp = [System.IO.Path]::GetFullPath($AppDir.Trim().Trim('"')).TrimEnd('\')
} elseif (Test-Path -LiteralPath $stateFile -PathType Leaf) {
    try {
        $stateObj = [System.IO.File]::ReadAllText($stateFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($stateObj.appDir) { $targetApp = [System.IO.Path]::GetFullPath($stateObj.appDir).TrimEnd('\') }
    } catch {}
}
if (-not $targetApp -and (Test-Path -LiteralPath $manifestFile -PathType Leaf)) {
    foreach ($line in [System.IO.File]::ReadAllLines($manifestFile)) {
        if ($line -match '^# source_app_dir=(.+)$') {
            $targetApp = [System.IO.Path]::GetFullPath($Matches[1].Trim()).TrimEnd('\')
            break
        }
    }
}
if (-not $targetApp) {
    try {
        $targetApp = Resolve-SourceAppDir -RepoRoot $root
    } catch {
        $targetApp = ''
    }
}

Write-Output '=== 2/4 还原原版前端外壳文件 ==='
if ((Test-Path -LiteralPath $backupSwf -PathType Leaf) -or (Test-Path -LiteralPath $backupXml -PathType Leaf)) {
    if (-not $targetApp -or -not (Test-Path -LiteralPath $targetApp -PathType Container)) {
        throw "无法定位需要还原的游戏目录 ($targetApp)，已保留 backups 目录避免丢失原版备份。"
    }
    $dstSwf = Join-Path $targetApp 'zmair.swf'
    $dstXml = Join-Path $targetApp 'META-INF\AIR\application.xml'
    if (Test-Path -LiteralPath $backupSwf -PathType Leaf) {
        Copy-Item -LiteralPath $backupSwf -Destination $dstSwf -Force
        Write-Output "[OK] 已还原原版 zmair.swf -> $dstSwf"
    }
    if (Test-Path -LiteralPath $backupXml -PathType Leaf) {
        Copy-Item -LiteralPath $backupXml -Destination $dstXml -Force
        Write-Output "[OK] 已还原原版 application.xml -> $dstXml"
    }
} else {
    Write-Output '[INFO] 未找到 backups\app-original 备份目录（可能尚未注入或已完成还原）。'
}

Write-Output '=== 3/4 逐文件 SHA-256 校验原版恢复完整性 ==='
if ($targetApp -and (Test-Path -LiteralPath $manifestFile -PathType Leaf)) {
    $expected = @{}
    foreach ($line in [System.IO.File]::ReadAllLines($manifestFile)) {
        if ($line -match '^([0-9A-Fa-f]{64})  (.+)$') {
            $expected[$Matches[2].Replace('\', '/')] = $Matches[1].ToUpperInvariant()
        }
    }
    $criticalFailed = @()
    $otherDiffs = @()
    foreach ($kv in $expected.GetEnumerator()) {
        $fullPath = Join-Path $targetApp ($kv.Key.Replace('/', '\'))
        if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
            $otherDiffs += "MISSING $($kv.Key)"
            if ($kv.Key -in @('zmair.swf', 'META-INF/AIR/application.xml')) { $criticalFailed += $kv.Key }
            continue
        }
        $actualHash = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($actualHash -ne $kv.Value) {
            $otherDiffs += "MODIFIED $($kv.Key)"
            if ($kv.Key -in @('zmair.swf', 'META-INF/AIR/application.xml')) { $criticalFailed += $kv.Key }
        }
    }
    if ($criticalFailed.Count -gt 0) {
        throw ("关键原版文件还原校验失败 ({0})，已中止并保留 backups 目录!" -f ($criticalFailed -join ', '))
    }
    if ($otherDiffs.Count -gt 0) {
        Write-Output ("[WARN] 检测到其他文件与初始基线有差异（如游戏运行时自身写入的日志）: {0}" -f ($otherDiffs -join '; '))
    } else {
        Write-Output ("[OK] 原版目录全部 {0} 个文件 SHA-256 与注入前基线 100% 一致: {1}" -f $expected.Count, $targetApp)
    }
} else {
    Write-Output '[INFO] 无基线清单需要比对，跳过哈希校验。'
}

Write-Output '=== 4/4 清理仓库内所有构建、备份与运行时产物 ==='
$rootPrefix = $root + '\'
$dirsToClean = @(
    (Join-Path $root 'backups'),
    (Join-Path $root 'dist'),
    (Join-Path $root 'runtime'),
    (Join-Path $root 'tmp'),
    (Join-Path $root 'logs'),
    (Join-Path $root 'captures'),
    (Join-Path $root '__pycache__'),
    (Join-Path $root 'tools\__pycache__')
)

foreach ($d in $dirsToClean) {
    $full = [System.IO.Path]::GetFullPath($d).TrimEnd('\')
    if (-not $full.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "安全拦截：拒绝删除仓库外路径 $full"
    }
    if (Test-Path -LiteralPath $full) {
        Remove-Item -LiteralPath $full -Recurse -Force
        Write-Output "[OK] 已删除生成目录: $full"
    }
}

Write-Output ''
Write-Output '=== 卸载与回退完成：原版游戏与仓库目录均已恢复初始干净状态 ==='
exit 0
