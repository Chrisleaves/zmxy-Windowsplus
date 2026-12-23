param(
    [ValidateSet('Migrate', 'Cleanup', 'Check')]
    [string]$Mode = 'Check',
    [string]$ProjectRoot = '',
    [string]$TargetDir = '',
    [string]$ScriptDir = '',
    [string]$SourceRoot = '',
    [string]$DesktopDir = '',
    [switch]$SyncPlugin,
    [switch]$SkipPluginSync,
    [switch]$IncludeGit,
    [switch]$DryRun,
    [switch]$NonInteractive,
    [switch]$SkipSystem,
    [switch]$SkipLaunchPrompt
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ShortcutName = '4399造梦西游online.lnk'
$DefaultLocal4399 = Join-Path $env:LOCALAPPDATA '4399'
$Local4399 = if ($SourceRoot) { $SourceRoot.Trim().Trim('"').TrimEnd('\') } else { $DefaultLocal4399.TrimEnd('\') }
$SrcGameLogin = Join-Path $Local4399 'GameLogin'
$SrcGameDir = Join-Path $SrcGameLogin 'Zmxyol'
$SrcStatFile = Join-Path $SrcGameLogin 'Statistic.ini'
$UserDesktop = if ($DesktopDir) { $DesktopDir.Trim().Trim('"').TrimEnd('\') } else { ([Environment]::GetFolderPath('Desktop')).TrimEnd('\') }
$CommonDesktop = ([Environment]::GetFolderPath('CommonDesktopDirectory')).TrimEnd('\')
$CommonPrograms = ([Environment]::GetFolderPath('CommonPrograms')).TrimEnd('\')
$SystemDriveRoot = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd('\') + '\' } else { [System.IO.Path]::GetPathRoot([Environment]::SystemDirectory) }
$IsCustomSource = [bool]$SourceRoot

function Normalize-FullPath {
    param([string]$Path)
    if (-not $Path) { return '' }
    $cleaned = $Path.Trim().Trim('"')
    if (-not $cleaned) { return '' }
    $full = [System.IO.Path]::GetFullPath($cleaned)
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) {
        return $full.TrimEnd('\')
    }
    return $full
}

function Test-SamePath {
    param([string]$Left, [string]$Right)
    if (-not $Left -or -not $Right) { return $false }
    return [string]::Equals((Normalize-FullPath $Left), (Normalize-FullPath $Right), [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-IsPathInside {
    param([string]$Candidate, [string]$Parent)
    if (-not $Candidate -or -not $Parent) { return $false }
    $c = (Normalize-FullPath $Candidate).TrimEnd('\') + '\'
    $p = (Normalize-FullPath $Parent).TrimEnd('\') + '\'
    return $c.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-IsWindowsPlusRepo {
    param([string]$Dir)
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return $false }
    return (Test-Path -LiteralPath (Join-Path $Dir 'src\WindowsPlus\Program.cs') -PathType Leaf) -and
           (Test-Path -LiteralPath (Join-Path $Dir 'tools\build.ps1') -PathType Leaf)
}

function Find-DetectedRepoRoot {
    param([string]$AnchorDir)
    $candidates = @($AnchorDir)
    $parent = Split-Path -Parent $AnchorDir
    if ($parent) { $candidates += $parent }
    foreach ($cand in $candidates) {
        if (Test-IsWindowsPlusRepo $cand) {
            return (Normalize-FullPath $cand)
        }
    }
    return ''
}

function Find-ExistingZmxyolAncestor {
    param([string]$AnchorDir)
    $cur = Normalize-FullPath $AnchorDir
    $leaf = Split-Path -Leaf $cur
    if ($leaf -ieq 'appmove') {
        $cur = Split-Path -Parent $cur
        if (-not $cur) { return '' }
        $leaf = Split-Path -Leaf $cur
    }
    if ($leaf -ieq 'windowsplus') {
        $pluginDir = Split-Path -Parent $cur
        if ($pluginDir -and ((Split-Path -Leaf $pluginDir) -ieq 'plugin')) {
            $zmxyolDir = Split-Path -Parent $pluginDir
            if ($zmxyolDir -and ((Split-Path -Leaf $zmxyolDir) -ieq 'zmxyol')) {
                return (Normalize-FullPath $zmxyolDir)
            }
        }
    }
    return ''
}

function Resolve-ProjectLayout {
    param(
        [string]$AnchorDir,
        [string]$ExplicitProjectRoot,
        [string]$ExplicitTargetDir
    )

    $anchor = Normalize-FullPath $AnchorDir
    $repoRoot = Find-DetectedRepoRoot -AnchorDir $anchor

    if ($ExplicitTargetDir) {
        $appDir = Normalize-FullPath $ExplicitTargetDir
        $leaf = Split-Path -Leaf $appDir
        $zmxyolRoot = if ($leaf -ieq 'app') { Normalize-FullPath (Split-Path -Parent $appDir) } else { $appDir }
        $baseRoot = Normalize-FullPath (Split-Path -Parent $zmxyolRoot)
        $pluginRoot = Join-Path $zmxyolRoot 'plugin'
        $winPlusDir = Join-Path $pluginRoot 'windowsplus'
        return [pscustomobject]@{
            AnchorDir        = $anchor
            DetectedRepoRoot = $repoRoot
            BaseRoot         = $baseRoot
            ZmxyolRoot       = $zmxyolRoot
            AppDir           = $appDir
            PluginRoot       = $pluginRoot
            WindowsPlusDir   = $winPlusDir
            ResolutionReason = '显式指定 -TargetDir'
        }
    }

    if ($ExplicitProjectRoot) {
        $normRoot = Normalize-FullPath $ExplicitProjectRoot
        $leaf = Split-Path -Leaf $normRoot
        if ($leaf -ieq 'zmxyol') {
            $zmxyolRoot = $normRoot
            $baseRoot = Normalize-FullPath (Split-Path -Parent $normRoot)
        } else {
            $baseRoot = $normRoot
            $zmxyolRoot = Join-Path $normRoot 'zmxyol'
        }
        $reason = '显式指定项目根目录'
    } else {
        $existingZmxyol = Find-ExistingZmxyolAncestor -AnchorDir $anchor
        if ($existingZmxyol) {
            $zmxyolRoot = $existingZmxyol
            $baseRoot = Normalize-FullPath (Split-Path -Parent $existingZmxyol)
            $reason = '检测到已位于 zmxyol\plugin\windowsplus 项目树内，自动复用当前项目树'
        } elseif ($repoRoot) {
            $repoParent = Split-Path -Parent $repoRoot
            $baseRoot = if ($repoParent) { Normalize-FullPath $repoParent } else { $repoRoot }
            $zmxyolRoot = Join-Path $baseRoot 'zmxyol'
            $reason = '检测到位于独立的 windowsplus 仓库内，自动以仓库上级目录为基准生成项目树'
        } elseif ((Split-Path -Leaf $anchor) -ieq 'appmove') {
            $parentDir = Split-Path -Parent $anchor
            $baseRoot = if ($parentDir) { Normalize-FullPath $parentDir } else { $anchor }
            $zmxyolRoot = Join-Path $baseRoot 'zmxyol'
            $reason = '检测到位于独立 appmove 文件夹，自动以其上级目录为基准生成项目树'
        } else {
            $baseRoot = $anchor
            $zmxyolRoot = Join-Path $baseRoot 'zmxyol'
            $reason = '以当前脚本所在目录为基准就地生成项目树'
        }
    }

    $pluginRoot = Join-Path $zmxyolRoot 'plugin'
    return [pscustomobject]@{
        AnchorDir        = $anchor
        DetectedRepoRoot = $repoRoot
        BaseRoot         = $baseRoot
        ZmxyolRoot       = $zmxyolRoot
        AppDir           = Join-Path $zmxyolRoot 'app'
        PluginRoot       = $pluginRoot
        WindowsPlusDir   = Join-Path $pluginRoot 'windowsplus'
        ResolutionReason = $reason
    }
}

$AnchorDir = if ($ScriptDir) { $ScriptDir } else { $PSScriptRoot }
$RootArgProvided = $PSBoundParameters.ContainsKey('ProjectRoot') -or $PSBoundParameters.ContainsKey('TargetDir')
if (-not $RootArgProvided -and $env:ZMXYOL_ROOT_ARG) {
    $ProjectRoot = $env:ZMXYOL_ROOT_ARG
    $RootArgProvided = $true
} elseif (-not $RootArgProvided -and $env:ZMXYOL_TARGET_ARG) {
    $TargetDir = $env:ZMXYOL_TARGET_ARG
    $RootArgProvided = $true
}

$Layout = Resolve-ProjectLayout -AnchorDir $AnchorDir -ExplicitProjectRoot $ProjectRoot -ExplicitTargetDir $TargetDir

function Write-ProjectTreePreview {
    param($CurrentLayout)
    Write-Output "定位说明: $($CurrentLayout.ResolutionReason)"
    Write-Output "项目树结构:"
    Write-Output "  $($CurrentLayout.ZmxyolRoot)"
    Write-Output "  ├── app                   ($($CurrentLayout.AppDir))"
    Write-Output "  └── plugin"
    Write-Output "      └── windowsplus       ($($CurrentLayout.WindowsPlusDir))"
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Remove-DirectorySafely {
    param([string]$Path, [switch]$DryRunMode)
    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.LinkType) {
        if ($DryRunMode) {
            Write-Output "[DRYRUN] 将仅解除链接(不删除目标内容): $Path ($($item.LinkType))"
        } else {
            [System.IO.Directory]::Delete($Path)
            Write-Output "[OK] 已解除链接(未影响目标目录): $Path"
        }
        return
    }
    $subItems = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
    foreach ($sub in $subItems) {
        if ($sub.PSIsContainer) {
            Remove-DirectorySafely -Path $sub.FullName -DryRunMode:$DryRunMode
        } else {
            if ($DryRunMode) {
                Write-Output "[DRYRUN] 将删除文件: $($sub.FullName)"
            } else {
                Remove-Item -LiteralPath $sub.FullName -Force -ErrorAction Stop
            }
        }
    }
    if ($DryRunMode) {
        Write-Output "[DRYRUN] 将删除空目录: $Path"
    } else {
        Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
    }
}

function Get-MatchingStartMenuDirs {
    $results = @()
    $sh = New-Object -ComObject WScript.Shell
    $roots = @()
    if (-not $SkipSystem -and $CommonPrograms) {
        $roots += $CommonPrograms
    }
    $userPrograms = [Environment]::GetFolderPath('Programs')
    if ($userPrograms) { $roots += $userPrograms }
    $roots = $roots | Select-Object -Unique

    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $dirs = @(Get-ChildItem -LiteralPath $root -Filter '*4399*' -Directory -Force -ErrorAction SilentlyContinue)
        foreach ($d in $dirs) {
            $lnks = @(Get-ChildItem -LiteralPath $d.FullName -Filter '*.lnk' -Force -ErrorAction SilentlyContinue)
            if ($lnks.Count -gt 0) {
                $matched = @($lnks | Where-Object {
                    try {
                        $t = $sh.CreateShortcut($_.FullName).TargetPath
                        $t -like '*\4399\GameLogin\Zmxyol\*'
                    } catch {
                        $false
                    }
                })
                if ($matched.Count -eq $lnks.Count) {
                    $results += $d.FullName
                }
            }
        }
    }
    return $results
}

function Get-MatchingUninstallKeys {
    $results = @()
    $views = @()
    if (-not $SkipSystem) {
        $views += [pscustomobject]@{
            Hive = [Microsoft.Win32.Registry]::LocalMachine
            HiveName = 'HKLM'
            SubPath = 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
        }
        $views += [pscustomobject]@{
            Hive = [Microsoft.Win32.Registry]::LocalMachine
            HiveName = 'HKLM'
            SubPath = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
        }
    }
    $views += [pscustomobject]@{
        Hive = [Microsoft.Win32.Registry]::CurrentUser
        HiveName = 'HKCU'
        SubPath = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    }

    foreach ($v in $views) {
        $base = $null
        try {
            $base = $v.Hive.OpenSubKey($v.SubPath, $false)
            if (-not $base) { continue }
            foreach ($name in @($base.GetSubKeyNames())) {
                $sk = $base.OpenSubKey($name, $false)
                if ($sk) {
                    $loc = [string]$sk.GetValue('InstallLocation')
                    $ico = [string]$sk.GetValue('DisplayIcon')
                    $sk.Close()
                    if ($loc -like '*\4399\GameLogin\Zmxyol*' -or $ico -like '*\4399\GameLogin\Zmxyol\*') {
                        $results += [pscustomobject]@{
                            Hive = $v.Hive
                            HiveName = $v.HiveName
                            SubPath = $v.SubPath
                            KeyName = $name
                            InstallLocation = $loc
                        }
                    }
                }
            }
        } finally {
            if ($base) { $base.Close() }
        }
    }
    return $results
}

function Get-MatchingHkcuSoftwareExists {
    if ($SkipSystem) { return $false }
    return (Test-Path 'HKCU:\Software\4399\MicroClient\Zmxyol')
}

function Stop-RunningGameProcesses {
    $names = @('Zmxyol_Launcher', 'zmxy_online', 'BugReport')
    $procs = @(Get-Process -Name $names -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return }

    Write-Output '[INFO] 检测到以下相关进程正在运行:'
    foreach ($p in $procs) {
        Write-Output ("  - {0} (PID={1})" -f $p.ProcessName, $p.Id)
    }
    if ($DryRun) {
        Write-Output '[DRYRUN] 跳过关闭进程。'
        return
    }
    if (-not $NonInteractive) {
        $ans = Read-Host '是否自动关闭这些进程后继续? (Y/N)'
        if ($ans -notin @('Y', 'y')) {
            throw '用户取消操作，请先手动关闭相关进程后重试。'
        }
    }
    $procs | Stop-Process -Force -ErrorAction Stop
    Start-Sleep -Seconds 1
    Write-Output '[OK] 已关闭相关进程。'
}

function Sync-WindowsPlusPlugin {
    param($CurrentLayout)
    Write-Output '=== 初始化项目树 plugin\windowsplus ==='
    $dst = $CurrentLayout.WindowsPlusDir
    $srcRepo = $CurrentLayout.DetectedRepoRoot

    if (-not $DryRun) {
        if (-not (Test-Path -LiteralPath $dst)) {
            New-Item -ItemType Directory -Path $dst -Force | Out-Null
            Write-Output "[OK] 已创建插件目录: $dst"
        }
    } else {
        if (-not (Test-Path -LiteralPath $dst)) {
            Write-Output "[DRYRUN] 将创建插件目录: $dst"
        }
    }

    if (-not $srcRepo) {
        Write-Output "[INFO] 未检测到随行 windowsplus 源码目录，已保留空目录骨架: $dst"
        Write-Output '       可将 zmxy-Windowsplus 仓库克隆或解压到该目录。'
        return
    }

    if (Test-SamePath $srcRepo $dst) {
        Write-Output "[OK] 插件仓库已在项目树内就位，无需复制: $dst"
        return
    }

    if ((Test-IsPathInside -Candidate $dst -Parent $srcRepo) -or (Test-IsPathInside -Candidate $srcRepo -Parent $dst)) {
        Write-Output "[WARN] 检测到源仓库 ($srcRepo) 与目标插件目录 ($dst) 存在包含关系，跳过复制以防止循环嵌套。"
        return
    }

    if ($SkipPluginSync) {
        Write-Output "[INFO] 已按参数跳过插件源码同步，保留目录骨架: $dst"
        return
    }

    $shouldSync = $true
    if (-not $SyncPlugin -and -not $NonInteractive -and -not $DryRun) {
        $ans = Read-Host "检测到插件源码 ($srcRepo)，是否同步到 $dst 以便开箱即用? (Y/N，默认 Y)"
        if ($ans -and ($ans.Trim() -notin @('Y', 'y'))) {
            $shouldSync = $false
        }
    }

    if (-not $shouldSync) {
        Write-Output "[INFO] 已跳过同步插件源码，保留目录骨架: $dst"
        return
    }

    $excludedTopDirs = @('.git', 'runtime', 'dist', 'tmp', 'backups', 'captures', 'logs', '__pycache__')
    $excludedExts = @('.log', '.pyc')
    $topEntries = @(Get-ChildItem -LiteralPath $srcRepo -Force | Where-Object {
        if ($_.PSIsContainer) {
            return ($excludedTopDirs -notcontains $_.Name)
        }
        return ($excludedExts -notcontains $_.Extension.ToLowerInvariant())
    })

    if ($DryRun) {
        Write-Output "[DRYRUN] 将同步插件源码 ($($topEntries.Count) 个顶层项) 从 $srcRepo -> $dst（自动排除 runtime/dist/tmp/logs 等缓存目录）"
        if ($IncludeGit -and (Test-Path -LiteralPath (Join-Path $srcRepo '.git')) -and -not (Test-Path -LiteralPath (Join-Path $dst '.git'))) {
            Write-Output "[DRYRUN] 将一并复制 .git 目录以保留 Git 历史"
        }
        return
    }

    foreach ($entry in $topEntries) {
        $destItem = Join-Path $dst $entry.Name
        if ($entry.PSIsContainer) {
            Copy-Item -LiteralPath $entry.FullName -Destination $dst -Recurse -Force
        } else {
            Copy-Item -LiteralPath $entry.FullName -Destination $destItem -Force
        }
    }

    if ($IncludeGit -and (Test-Path -LiteralPath (Join-Path $srcRepo '.git')) -and -not (Test-Path -LiteralPath (Join-Path $dst '.git'))) {
        Copy-Item -LiteralPath (Join-Path $srcRepo '.git') -Destination $dst -Recurse -Force
        Write-Output "[OK] 已一并同步 .git 仓库元数据到: $dst"
    }

    Write-Output "[OK] 插件源码已同步到项目树: $dst"
}

function Invoke-Cleanup {
    Write-Output '=== 清理默认安装位置残留项 ==='
    $isAdmin = Test-IsAdmin

    if (Test-Path -LiteralPath $Local4399) {
        Remove-DirectorySafely -Path $Local4399 -DryRunMode:$DryRun
        if (-not $DryRun) {
            if (-not (Test-Path -LiteralPath $Local4399)) {
                Write-Output "[OK] 已删除目录: $Local4399"
            } else {
                Write-Output "[FAIL] 目录仍存在: $Local4399"
            }
        }
    } else {
        Write-Output "[CLEAN] 目录不存在: $Local4399"
    }

    if (-not $SkipSystem) {
        $zmKey = 'HKCU:\Software\4399\MicroClient\Zmxyol'
        if (Test-Path $zmKey) {
            if ($DryRun) {
                Write-Output "[DRYRUN] 将删除注册表键: $zmKey (并在父键为空时向上清理)"
            } else {
                Remove-Item -Path $zmKey -Recurse -Force -ErrorAction Stop
                Write-Output "[OK] 已删除注册表键: $zmKey"
                foreach ($parent in @('HKCU:\Software\4399\MicroClient', 'HKCU:\Software\4399')) {
                    if (Test-Path $parent) {
                        $subCount = @(Get-ChildItem -Path $parent -ErrorAction SilentlyContinue).Count
                        $valCount = @((Get-Item -Path $parent).Property).Count
                        if ($subCount -eq 0 -and $valCount -eq 0) {
                            Remove-Item -Path $parent -Force -ErrorAction Stop
                            Write-Output "[OK] 父键已空，顺带清理: $parent"
                        }
                    }
                }
            }
        } else {
            Write-Output "[CLEAN] 注册表键不存在: $zmKey"
        }
    }

    $smDirs = @(Get-MatchingStartMenuDirs)
    if ($smDirs.Count -eq 0) {
        Write-Output '[CLEAN] 无匹配的开始菜单残留目录。'
    } else {
        foreach ($d in $smDirs) {
            if ($DryRun) {
                Write-Output "[DRYRUN] 将删除开始菜单目录: $d"
            } else {
                try {
                    Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction Stop
                    Write-Output "[OK] 已删除开始菜单目录: $d"
                } catch {
                    $hint = if (-not $isAdmin) { '（请右键以管理员身份运行）' } else { '' }
                    Write-Output "[FAIL] 无法删除开始菜单目录: $d $hint | $($_.Exception.Message)"
                }
            }
        }
    }

    $uKeys = @(Get-MatchingUninstallKeys)
    if ($uKeys.Count -eq 0) {
        Write-Output '[CLEAN] 无匹配的卸载注册表残留项。'
    } else {
        foreach ($k in $uKeys) {
            $display = "$($k.HiveName)\$($k.SubPath)\$($k.KeyName)"
            if ($DryRun) {
                Write-Output "[DRYRUN] 将删除卸载注册表项: $display"
            } else {
                $base = $null
                try {
                    $base = $k.Hive.OpenSubKey($k.SubPath, $true)
                    $base.DeleteSubKeyTree($k.KeyName)
                    Write-Output "[OK] 已删除卸载注册表项: $display"
                } catch {
                    $hint = if (-not $isAdmin) { '（请右键以管理员身份运行）' } else { '' }
                    Write-Output "[FAIL] 无法删除卸载注册表项: $display $hint | $($_.Exception.Message)"
                } finally {
                    if ($base) { $base.Close() }
                }
            }
        }
    }

    if (-not $SkipSystem) {
        $tmpHits = @(Get-ChildItem -LiteralPath $env:TEMP -Force -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -match '^(Zmxyol|zmxy_online|zmair|4399.*zmxy)' -and $_.Extension -notmatch '^\.(exe|zip|7z|rar)$'
        })
        if ($tmpHits.Count -eq 0) {
            Write-Output '[CLEAN] Temp 目录无匹配的微端临时残留。'
        } else {
            foreach ($th in $tmpHits) {
                if ($DryRun) {
                    Write-Output "[DRYRUN] 将删除 Temp 残留: $($th.FullName)"
                } else {
                    Remove-Item -LiteralPath $th.FullName -Recurse -Force -ErrorAction SilentlyContinue
                    Write-Output "[OK] 已删除 Temp 残留: $($th.FullName)"
                }
            }
        }
    }

    if (-not $SkipSystem -and $CommonDesktop -and (Test-Path -LiteralPath $CommonDesktop)) {
        $sh = New-Object -ComObject WScript.Shell
        $commonLnks = @(Get-ChildItem -LiteralPath $CommonDesktop -Filter '*.lnk' -Force -ErrorAction SilentlyContinue)
        foreach ($cl in $commonLnks) {
            try {
                $t = $sh.CreateShortcut($cl.FullName).TargetPath
                if ($t -like '*\4399\GameLogin\Zmxyol\*') {
                    if ($DryRun) {
                        Write-Output "[DRYRUN] 将删除公共桌面失效快捷方式: $($cl.FullName)"
                    } else {
                        Remove-Item -LiteralPath $cl.FullName -Force -ErrorAction Stop
                        Write-Output "[OK] 已删除公共桌面失效快捷方式: $($cl.FullName)"
                    }
                }
            } catch {}
        }
    }
}

function Invoke-UpdateShortcut {
    param([string]$AppDir)
    Write-Output '=== 更新桌面快捷方式 ==='
    $sh = New-Object -ComObject WScript.Shell
    $targetExe = Join-Path $AppDir 'zmxy_online.exe'
    $launcherExe = Join-Path $AppDir 'Zmxyol_Launcher.exe'
    $iconLoc = if (Test-Path -LiteralPath $launcherExe) { "$launcherExe,0" } else { "$targetExe,0" }
    $finalLnkPath = Join-Path $UserDesktop $ShortcutName

    if (-not (Test-Path -LiteralPath $UserDesktop)) {
        New-Item -ItemType Directory -Path $UserDesktop -Force | Out-Null
    }

    $existingLnks = @(Get-ChildItem -LiteralPath $UserDesktop -Filter '*.lnk' -Force -ErrorAction SilentlyContinue | Where-Object {
        try {
            $t = $sh.CreateShortcut($_.FullName).TargetPath
            ($t -like '*\4399\GameLogin\Zmxyol\*') -or ($t -eq $targetExe) -or ($t -eq $launcherExe)
        } catch {
            $false
        }
    })

    if ($DryRun) {
        Write-Output "[DRYRUN] 将清理旧快捷方式 $($existingLnks.Count) 个，并生成/更新: $finalLnkPath -> $targetExe"
        return
    }

    foreach ($old in $existingLnks) {
        if ($old.FullName -ne $finalLnkPath) {
            Remove-Item -LiteralPath $old.FullName -Force -ErrorAction Stop
            Write-Output "[OK] 已移除旧/乱码快捷方式: $($old.FullName)"
        }
    }

    $lnk = $sh.CreateShortcut($finalLnkPath)
    $lnk.TargetPath = $targetExe
    $lnk.Arguments = ''
    $lnk.WorkingDirectory = $AppDir
    $lnk.IconLocation = $iconLoc
    $lnk.Save()
    Write-Output "[OK] 桌面快捷方式已就绪: $finalLnkPath"
    Write-Output "     目标: $targetExe"
    Write-Output "     图标: $iconLoc"
}

function Invoke-Check {
    param($CurrentLayout)
    Write-Output '=== 检查当前项目树与系统残留状态 ==='
    Write-ProjectTreePreview -CurrentLayout $CurrentLayout
    Write-Output ''
    $issues = 0

    if (Test-Path -LiteralPath $Local4399) {
        $item = Get-Item -LiteralPath $Local4399 -Force
        $extra = if ($item.LinkType) { " ($($item.LinkType) -> $($item.Target))" } else { '' }
        Write-Output "[EXISTS] $Local4399$extra"
        $issues++
    } else {
        Write-Output "[CLEAN]  $Local4399"
    }

    if (-not $IsCustomSource) {
        $extraPaths = @(
            (Join-Path $env:APPDATA '4399'),
            (Join-Path $env:APPDATA 'Zmxyol'),
            (Join-Path $env:APPDATA 'com.4399.zmair'),
            (Join-Path $env:LOCALAPPDATA 'com.4399.zmair'),
            (Join-Path $SystemDriveRoot '4399Debug')
        )
        if ($env:ProgramData) {
            $extraPaths += (Join-Path $env:ProgramData '4399')
        }
        foreach ($extraPath in $extraPaths) {
            if (Test-Path -LiteralPath $extraPath) {
                Write-Output "[EXISTS] $extraPath"
                $issues++
            } else {
                Write-Output "[CLEAN]  $extraPath"
            }
        }
    }

    if (-not $SkipSystem) {
        if (Get-MatchingHkcuSoftwareExists) {
            Write-Output '[EXISTS] HKCU:\Software\4399\MicroClient\Zmxyol'
            $issues++
        } else {
            Write-Output '[CLEAN]  HKCU:\Software\4399\MicroClient\Zmxyol'
        }
    }

    $uKeys = @(Get-MatchingUninstallKeys)
    if ($uKeys.Count -gt 0) {
        foreach ($k in $uKeys) {
            Write-Output "[EXISTS] $($k.HiveName)\$($k.SubPath)\$($k.KeyName)"
            $issues++
        }
    } else {
        Write-Output '[CLEAN]  Uninstall 注册表项'
    }

    $smDirs = @(Get-MatchingStartMenuDirs)
    if ($smDirs.Count -gt 0) {
        foreach ($d in $smDirs) {
            Write-Output "[EXISTS] 开始菜单目录: $d"
            $issues++
        }
    } else {
        Write-Output '[CLEAN]  开始菜单目录'
    }

    $mainExe = Join-Path $CurrentLayout.AppDir 'zmxy_online.exe'
    if (Test-Path -LiteralPath $mainExe) {
        $count = @(Get-ChildItem -LiteralPath $CurrentLayout.AppDir -Recurse -File -Force).Count
        Write-Output "[OK]     项目树 app 完整: $($CurrentLayout.AppDir) (共 $count 个文件，主程序存在)"
    } else {
        Write-Output "[WARN]   项目树 app 缺少主程序: $mainExe"
        $issues++
    }

    if (Test-IsWindowsPlusRepo $CurrentLayout.WindowsPlusDir) {
        Write-Output "[OK]     项目树 plugin\windowsplus 完整: $($CurrentLayout.WindowsPlusDir)"
    } elseif (Test-Path -LiteralPath $CurrentLayout.WindowsPlusDir -PathType Container) {
        Write-Output "[INFO]   项目树 plugin\windowsplus 目录骨架存在（尚未放入源码）: $($CurrentLayout.WindowsPlusDir)"
    } else {
        Write-Output "[WARN]   项目树缺少 plugin\windowsplus 目录: $($CurrentLayout.WindowsPlusDir)"
        $issues++
    }

    $sh = New-Object -ComObject WScript.Shell
    $lnkPath = Join-Path $UserDesktop $ShortcutName
    if (Test-Path -LiteralPath $lnkPath) {
        $sc = $sh.CreateShortcut($lnkPath)
        if ((Test-SamePath $sc.TargetPath $mainExe) -and (Test-Path -LiteralPath $sc.TargetPath)) {
            Write-Output "[OK]     桌面快捷方式正确: $lnkPath -> $($sc.TargetPath)"
        } else {
            Write-Output "[WARN]   桌面快捷方式指向异常: $($sc.TargetPath)"
            $issues++
        }
    } else {
        Write-Output "[WARN]   未找到桌面快捷方式: $lnkPath"
        $issues++
    }

    if (-not $SkipSystem) {
        $flashPaths = @(
            (Join-Path $env:APPDATA 'Adobe\Flash Player\AssetCache'),
            (Join-Path $env:APPDATA 'Macromedia\Flash Player')
        )
        $presentFlash = @($flashPaths | Where-Object { Test-Path -LiteralPath $_ })
        if ($presentFlash.Count -gt 0) {
            Write-Output '[INFO]   Adobe Flash/AIR 公共运行时缓存（保留玩家运行时环境，不含 4399 路径）:'
            foreach ($fp in $presentFlash) { Write-Output "         - $fp" }
        }
    }

    Write-Output ''
    if ($issues -eq 0) {
        Write-Output '=== 体检结论: 全部干净，项目树与快捷方式均正常 ==='
    } else {
        Write-Output "=== 体检结论: 发现 $issues 项需要关注（见上方 [EXISTS]/[WARN]） ==="
    }
}

function Invoke-Migrate {
    param($CurrentLayout)

    Write-ProjectTreePreview -CurrentLayout $CurrentLayout
    Write-Output ''

    if (-not $NonInteractive -and -not $RootArgProvided) {
        $inputRoot = Read-Host "请输入项目根路径（直接回车使用默认: $($CurrentLayout.BaseRoot)）"
        if ($inputRoot -and $inputRoot.Trim()) {
            $CurrentLayout = Resolve-ProjectLayout -AnchorDir $AnchorDir -ExplicitProjectRoot $inputRoot -ExplicitTargetDir ''
            Write-Output ''
            Write-ProjectTreePreview -CurrentLayout $CurrentLayout
            Write-Output ''
        }
    }

    $targetAppDir = $CurrentLayout.AppDir
    if (-not $targetAppDir -or ($targetAppDir.Length -lt 3)) {
        throw "目标路径无效: $targetAppDir"
    }
    if (Test-IsPathInside -Candidate $CurrentLayout.ZmxyolRoot -Parent $Local4399) {
        throw "目标项目树不能位于系统默认安装目录内部: $($CurrentLayout.ZmxyolRoot)"
    }

    Write-Output "源目录:   $SrcGameDir"
    Write-Output "项目树:   $($CurrentLayout.ZmxyolRoot)"
    Write-Output "游戏目录: $targetAppDir"
    Write-Output "插件目录: $($CurrentLayout.WindowsPlusDir)"
    Write-Output "桌面目录: $UserDesktop"
    Write-Output ''

    if (-not (Test-Path -LiteralPath $SrcGameDir)) {
        throw "未找到安装源目录: $SrcGameDir`n请先运行 4399zmxyonline.exe 完成安装后再执行本脚本。"
    }

    $srcItem = Get-Item -LiteralPath $SrcGameDir -Force
    if ($srcItem.LinkType) {
        throw "源目录当前是目录联接/符号链接 ($($srcItem.LinkType) -> $($srcItem.Target))，请先核查后再迁移。"
    }

    $srcFiles = @(Get-ChildItem -LiteralPath $SrcGameDir -Recurse -File -Force | Sort-Object FullName)
    if ($srcFiles.Count -eq 0) {
        throw "源目录为空: $SrcGameDir"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $SrcGameDir 'zmxy_online.exe'))) {
        throw "源目录缺少 zmxy_online.exe，可能不是完整的造梦西游微端安装目录。"
    }

    if (-not $SkipSystem) {
        Stop-RunningGameProcesses
    }

    if ((Test-Path -LiteralPath $targetAppDir) -and (@(Get-ChildItem -LiteralPath $targetAppDir -Force).Count -gt 0)) {
        Write-Output "[WARN] 目标 app 目录已存在且非空: $targetAppDir"
        if (-not $NonInteractive -and -not $DryRun) {
            $ans = Read-Host '将按文件覆盖更新到该目录（不会删除目录内其他文件），是否继续? (Y/N)'
            if ($ans -notin @('Y', 'y')) {
                throw '用户已取消迁移。'
            }
        }
    }

    Write-Output "=== 1/5 生成项目树并复制原版游戏到 zmxyol\app（共 $($srcFiles.Count) 个文件） ==="
    if ($DryRun) {
        Write-Output "[DRYRUN] 将创建项目树 $($CurrentLayout.ZmxyolRoot) 并复制 $($srcFiles.Count) 个文件到 $targetAppDir"
        if (Test-Path -LiteralPath $SrcStatFile) {
            Write-Output "[DRYRUN] 将迁入统计文件: $SrcStatFile -> $(Join-Path $targetAppDir 'Statistic.ini')"
        }
    } else {
        foreach ($dirToMake in @($CurrentLayout.ZmxyolRoot, $targetAppDir, $CurrentLayout.PluginRoot, $CurrentLayout.WindowsPlusDir)) {
            if (-not (Test-Path -LiteralPath $dirToMake)) {
                New-Item -ItemType Directory -Path $dirToMake -Force | Out-Null
            }
        }
        Get-ChildItem -LiteralPath $SrcGameDir -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $targetAppDir -Recurse -Force
        }

        Write-Output '=== 2/5 逐文件校验大小与 SHA256 哈希 ==='
        foreach ($sf in $srcFiles) {
            $rel = $sf.FullName.Substring($SrcGameDir.Length)
            $dfPath = $targetAppDir + $rel
            if (-not (Test-Path -LiteralPath $dfPath)) {
                throw "校验失败，目标缺少文件: $dfPath（已中止，源目录未删除）"
            }
            $df = Get-Item -LiteralPath $dfPath -Force
            if ($sf.Length -ne $df.Length) {
                throw "校验失败，文件大小不一致: $rel（已中止，源目录未删除）"
            }
            $hSrc = (Get-FileHash -LiteralPath $sf.FullName -Algorithm SHA256).Hash
            $hDst = (Get-FileHash -LiteralPath $df.FullName -Algorithm SHA256).Hash
            if ($hSrc -ne $hDst) {
                throw "校验失败，SHA256 不一致: $rel（已中止，源目录未删除）"
            }
        }
        Write-Output "[OK] 全部 $($srcFiles.Count) 个文件大小与 SHA256 校验通过。"

        if (Test-Path -LiteralPath $SrcStatFile) {
            $dstStat = Join-Path $targetAppDir 'Statistic.ini'
            Copy-Item -LiteralPath $SrcStatFile -Destination $dstStat -Force
            $hs1 = (Get-FileHash -LiteralPath $SrcStatFile -Algorithm SHA256).Hash
            $hs2 = (Get-FileHash -LiteralPath $dstStat -Algorithm SHA256).Hash
            if ($hs1 -ne $hs2) {
                throw 'Statistic.ini 校验失败（已中止，源目录未删除）'
            }
            Write-Output "[OK] 已迁入并校验: $dstStat"
        }
    }

    Write-Output '=== 3/5 初始化并同步 plugin\windowsplus ==='
    Sync-WindowsPlusPlugin -CurrentLayout $CurrentLayout

    Write-Output '=== 4/5 更新桌面快捷方式 ==='
    Invoke-UpdateShortcut -AppDir $targetAppDir

    Write-Output '=== 5/5 清理默认安装目录残留 ==='
    Invoke-Cleanup

    Write-Output ''
    if (-not $DryRun) {
        Invoke-Check -CurrentLayout $CurrentLayout
        Write-Output ''
        Write-Output '提示: 1) 原版游戏请通过桌面快捷方式或 zmxyol\app\zmxy_online.exe 启动，不要运行 Zmxyol_Launcher.exe。'
        Write-Output "      2) 如需使用窗口放大补丁，请进入 $($CurrentLayout.WindowsPlusDir) 运行 tools\build.ps1 与 tools\deploy-runtime.ps1。"
        if (-not $NonInteractive -and -not $SkipLaunchPrompt) {
            $launch = Read-Host '是否现在启动原版游戏测试? (Y/N)'
            if ($launch -in @('Y', 'y')) {
                Start-Process -FilePath (Join-Path $UserDesktop $ShortcutName)
                Write-Output '[OK] 已启动桌面快捷方式。'
            }
        }
    } else {
        Write-Output '[DRYRUN] 演练结束，未执行任何真实修改。'
    }
}

try {
    switch ($Mode) {
        'Migrate' { Invoke-Migrate -CurrentLayout $Layout }
        'Cleanup' {
            if (-not $SkipSystem) {
                Stop-RunningGameProcesses
            }
            Invoke-Cleanup
            Write-Output ''
            Invoke-Check -CurrentLayout $Layout
        }
        'Check' {
            Invoke-Check -CurrentLayout $Layout
        }
    }
    exit 0
} catch {
    Write-Output ''
    Write-Output ("[ERROR] " + $_.Exception.Message)
    exit 1
}
