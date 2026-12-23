function Resolve-SourceAppDir {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoRoot,
        [string]$ExplicitAppDir = ''
    )

    $repoFull = [System.IO.Path]::GetFullPath($RepoRoot).TrimEnd('\')
    $runtimeGuard = ([System.IO.Path]::GetFullPath((Join-Path $repoFull 'runtime')).TrimEnd('\')) + '\'

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($ExplicitAppDir -and $ExplicitAppDir.Trim()) {
        $candidates.Add($ExplicitAppDir.Trim().Trim('"'))
    }
    if ($env:WINDOWSPLUS_SOURCE_APP_DIR -and $env:WINDOWSPLUS_SOURCE_APP_DIR.Trim()) {
        $candidates.Add($env:WINDOWSPLUS_SOURCE_APP_DIR.Trim().Trim('"'))
    }

    # Standard project tree: <BaseRoot>\zmxyol\plugin\windowsplus -> <BaseRoot>\zmxyol\app
    $candidates.Add((Join-Path $repoFull '..\..\app'))

    # Sibling zmxyol\app if repo sits next to zmxyol\
    $repoParent = Split-Path -Parent $repoFull
    if ($repoParent) {
        $candidates.Add((Join-Path $repoParent 'zmxyol\app'))
        $candidates.Add((Join-Path $repoParent 'app'))
    }

    # Official default install path fallback (read-only)
    if ($env:LOCALAPPDATA) {
        $candidates.Add((Join-Path $env:LOCALAPPDATA '4399\GameLogin\Zmxyol'))
    }

    $checked = New-Object System.Collections.Generic.List[string]
    foreach ($raw in $candidates) {
        if (-not $raw) { continue }
        try {
            $full = [System.IO.Path]::GetFullPath($raw).TrimEnd('\')
        } catch {
            continue
        }
        if ($checked.Contains($full)) { continue }
        $checked.Add($full)

        if (($full + '\').StartsWith($runtimeGuard, [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        $airExe = Join-Path $full 'zmxy_online.exe'
        $swf = Join-Path $full 'zmair.swf'
        if ((Test-Path -LiteralPath $airExe -PathType Leaf) -and (Test-Path -LiteralPath $swf -PathType Leaf)) {
            return $full
        }
    }

    $tried = ($checked | ForEach-Object { "  - $_" }) -join "`n"
    throw ("找不到只读原版游戏 app 目录（需包含 zmxy_online.exe 与 zmair.swf）。`n已自动探测以下路径:`n$tried`n`n请先运行 appmove\请用管理员方式运行这个迁移脚本.bat 建立 zmxyol\app，或通过 -AppDir <路径> / 环境变量 WINDOWSPLUS_SOURCE_APP_DIR 指定原版 app 目录。")
}

function Resolve-PythonCommand {
    param([string]$ExplicitPythonPath = '')

    if ($ExplicitPythonPath -and $ExplicitPythonPath.Trim()) {
        $p = [System.IO.Path]::GetFullPath($ExplicitPythonPath.Trim().Trim('"'))
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            return [pscustomobject]@{ Exe = $p; PrefixArgs = @() }
        }
        throw "指定的 Python 不存在: $p"
    }

    foreach ($cmdName in @('python.exe', 'python3.exe')) {
        $cmd = Get-Command $cmdName -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source -and ($cmd.Source -notlike '*\WindowsApps\*')) {
            return [pscustomobject]@{ Exe = $cmd.Source; PrefixArgs = @() }
        }
    }

    $pyLauncher = Get-Command 'py.exe' -ErrorAction SilentlyContinue
    if ($pyLauncher -and $pyLauncher.Source) {
        return [pscustomobject]@{ Exe = $pyLauncher.Source; PrefixArgs = @('-3') }
    }

    $fallback = Get-Command 'python.exe' -ErrorAction SilentlyContinue
    if ($fallback -and $fallback.Source) {
        return [pscustomobject]@{ Exe = $fallback.Source; PrefixArgs = @() }
    }

    throw '未在 PATH 中找到 Python 3（构建补丁外壳需要 Python 3，可通过 -PythonPath 指定 python.exe 路径）。'
}
