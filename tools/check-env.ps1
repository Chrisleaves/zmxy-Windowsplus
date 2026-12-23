param(
    [string]$AppDir = '',
    [string]$PythonPath = ''
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve-app.ps1')

$expectedOriginalSwfSha256 = 'A893F0FAD5197ACD72F5733A2CBF3D0AFEE4AA6E4C9F29CF45469B57B0444A01'
$failures = 0
$warnings = 0

function Write-Pass([string]$Message) { Write-Output "[PASS] $Message" }
function Write-Warn([string]$Message) { $script:warnings++; Write-Output "[WARN] $Message" }
function Write-Fail([string]$Message) { $script:failures++; Write-Output "[FAIL] $Message" }

Write-Output '============================================================'
Write-Output '  windowsplus 构建与注入环境检查'
Write-Output '============================================================'

# 1. OS & PowerShell
$psVer = $PSVersionTable.PSVersion
if ($psVer.Major -ge 5) {
    Write-Pass ("PowerShell 版本正常: {0}" -f $psVer)
} else {
    Write-Fail ("PowerShell 版本过低 ({0})，需要 5.1 或更高版本。" -f $psVer)
}

# 2. Python 3 & stdlib modules
$py = $null
try {
    $py = Resolve-PythonCommand -ExplicitPythonPath $PythonPath
    $pyCheckArgs = @() + $py.PrefixArgs + @('-c', 'import sys, lzma, zlib, hashlib; print(str(sys.version_info[0])+chr(46)+str(sys.version_info[1])+chr(46)+str(sys.version_info[2]))')
    $pyVerOut = (& $py.Exe @pyCheckArgs 2>&1 | Select-Object -Last 1).ToString().Trim()
    if ($LASTEXITCODE -ne 0) {
        Write-Fail ("Python 运行异常 ({0}): {1}" -f $py.Exe, $pyVerOut)
    } else {
        $verObj = [version]$pyVerOut
        if ($verObj.Major -gt 3 -or ($verObj.Major -eq 3 -and $verObj.Minor -ge 8)) {
            Write-Pass ("Python 环境正常: {0} ({1})，lzma/zlib/hashlib 可用" -f $pyVerOut, $py.Exe)
        } else {
            Write-Fail ("Python 版本过低 ({0})，请安装 Python 3.8+ 并加入 PATH。" -f $pyVerOut)
        }
    }
} catch {
    Write-Fail ("未检测到可用的 Python 3: {0}（请安装 Python 3 并勾选 Add to PATH）" -f $_.Exception.Message)
}

# 3. Source app directory & core files
$resolvedApp = ''
try {
    $resolvedApp = Resolve-SourceAppDir -RepoRoot $root -ExplicitAppDir $AppDir
    Write-Pass ("已定位游戏目录: {0}" -f $resolvedApp)

    $requiredRel = @(
        'zmxy_online.exe',
        'zmair.swf',
        'META-INF\AIR\application.xml',
        'Adobe AIR\Versions\1.0\Adobe AIR.dll'
    )
    $missing = @()
    foreach ($rel in $requiredRel) {
        if (-not (Test-Path -LiteralPath (Join-Path $resolvedApp $rel) -PathType Leaf)) {
            $missing += $rel
        }
    }
    if ($missing.Count -eq 0) {
        Write-Pass '原版核心运行文件完整 (zmxy_online.exe / zmair.swf / application.xml / Adobe AIR.dll)'
    } else {
        Write-Fail ("游戏目录缺少必备文件: {0}" -f ($missing -join ', '))
    }

    # Check read-only attribute on target shell files (read-only check, never writes to app)
    $roFiles = @()
    foreach ($shellRel in @('zmair.swf', 'META-INF\AIR\application.xml')) {
        $fp = Join-Path $resolvedApp $shellRel
        if (Test-Path -LiteralPath $fp -PathType Leaf) {
            if ((Get-Item -LiteralPath $fp).IsReadOnly) { $roFiles += $shellRel }
        }
    }
    if ($roFiles.Count -gt 0) {
        Write-Warn ("检测到只读属性文件: {0}（注入前请确保目录可写）" -f ($roFiles -join ', '))
    }

    # 4. Wrapper fingerprint check (supports fresh app or safe re-injection from existing backup)
    $backupSwf = Join-Path $root 'backups\app-original\zmair.swf'
    $appSwf = Join-Path $resolvedApp 'zmair.swf'
    if (Test-Path -LiteralPath $backupSwf -PathType Leaf) {
        $bkHash = (Get-FileHash -LiteralPath $backupSwf -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($bkHash -eq $expectedOriginalSwfSha256) {
            Write-Pass '检测到已有完整原版备份 (backups\app-original\zmair.swf)，支持安全重复注入与回滚'
        } else {
            Write-Fail ("已有原版备份指纹异常 ({0})，请先检查或卸载后重试。" -f $bkHash)
        }
    } elseif (Test-Path -LiteralPath $appSwf -PathType Leaf) {
        $swfHash = (Get-FileHash -LiteralPath $appSwf -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($swfHash -eq $expectedOriginalSwfSha256) {
            Write-Pass ("原版 zmair.swf 指纹校验通过 ({0})" -f $swfHash.Substring(0, 16))
        } else {
            Write-Fail ("zmair.swf 指纹与支持版本不一致 ({0})。若之前手动替换过外壳请先还原原版。" -f $swfHash)
        }
    }
} catch {
    Write-Fail ("未找到原版游戏 app 目录: {0}" -f $_.Exception.Message)
}

# 5. Patch script presence
$patchScript = Join-Path $root 'tools\patch-wrapper.py'
if (Test-Path -LiteralPath $patchScript -PathType Leaf) {
    Write-Pass '前端外壳补丁脚本就绪 (tools\patch-wrapper.py)'
} else {
    Write-Fail '缺少补丁脚本 tools\patch-wrapper.py'
}

# 6. Running game process check
$running = @(Get-Process -Name 'zmxy_online', 'Zmxyol_Launcher' -ErrorAction SilentlyContinue)
if ($running.Count -eq 0) {
    Write-Pass '当前无运行中的造梦西游进程，文件无占用冲突'
} else {
    $desc = ($running | ForEach-Object { "$($_.ProcessName)(PID=$($_.Id))" }) -join ', '
    Write-Warn ("检测到游戏进程正在运行: {0}（注入前需要先关闭）" -f $desc)
}

# 7. Optional .NET csc.exe check
$cscCandidates = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
)
$csc = $cscCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if ($csc) {
    Write-Pass ("可选组件 .NET C# 编译器可用: {0}" -f $csc)
} else {
    Write-Warn '未检测到 .NET Framework csc.exe（不影响核心前端外壳注入，仅跳过可选 dist\windowsplus.exe 编译）'
}

# 8. Desktop shortcut advisory check
$desktopDir = [Environment]::GetFolderPath('Desktop')
$lnkPath = Join-Path $desktopDir '4399造梦西游online.lnk'
if ($resolvedApp -and (Test-Path -LiteralPath $lnkPath -PathType Leaf)) {
    try {
        $sh = New-Object -ComObject WScript.Shell
        $target = $sh.CreateShortcut($lnkPath).TargetPath
        $expectedExe = Join-Path $resolvedApp 'zmxy_online.exe'
        if ([string]::Equals($target, $expectedExe, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Pass ("桌面快捷方式已指向当前 app: {0}" -f $lnkPath)
        } else {
            Write-Warn ("桌面快捷方式当前指向 {0}，与当前 app ({1}) 不同；建议先运行 appmove 迁移脚本。" -f $target, $expectedExe)
        }
    } catch {
        Write-Warn '无法读取桌面快捷方式目标（不影响注入）'
    }
} else {
    Write-Warn '未检测到桌面快捷方式 4399造梦西游online.lnk（仍可直接双击 zmxyol\app\zmxy_online.exe 启动）'
}

Write-Output '------------------------------------------------------------'
if ($failures -gt 0) {
    Write-Output ("环境检查未通过: {0} 项失败, {1} 项提示。请先修复 [FAIL] 项后重试。" -f $failures, $warnings)
    exit 1
}
Write-Output ("环境检查通过! (0 项失败, {0} 项提示)" -f $warnings)
exit 0
