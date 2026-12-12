<#
.SYNOPSIS
    到"启动"文件夹放一个常驻图标守护（keeper）的自启快捷方式。

.DESCRIPTION
    为什么需要它：keeper 是靠启动器拉起来的，重启电脑后没有任何进程持有 HICON，
    窗口就会退回 Chromium 的默认图标。把 keeper 放进"启动"文件夹后，登录即常驻，
    之后不管你用快捷方式、命令行还是 Edge 会话恢复打开窗口，只要窗口属于该版本的
    profile，图标就会被补上。

    用"启动"文件夹而不是计划任务：Register-ScheduledTask 写 \ 根目录需要管理员，
    普通用户会被拒绝访问。

    轮询给 2500ms（比启动器里的 800ms 慢），因为它是全天挂着的后台进程，
    每次轮询都要查一遍进程命令行，太快没必要。

.EXAMPLE
    .\Install-KeeperAutostart.ps1 -ProgramFile 'D:\DSH\0.23a4\programfile' `
        -Ico 'dsh023-taskbar.ico' -CmdLineRegex 'DSH-0\.23a4' -Label '0.23'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ProgramFile,
    [Parameter(Mandatory = $true)][string]$Ico,             # 图标文件名（相对 icon-work）或绝对路径
    [Parameter(Mandatory = $true)][string]$CmdLineRegex,    # 用来认出本版本窗口的进程命令行正则
    [string]$Label = '',                                    # 用于快捷方式命名，例如 '0.23'
    [int]$PollMs = 2500,
    [int]$BigSize = 48,
    [int]$SmallSize = 48,
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'
$startup = [Environment]::GetFolderPath('Startup')
$name = if ($Label) { "DSH图标守护-$Label.lnk" } else { 'DSH图标守护.lnk' }
$lnkPath = Join-Path $startup $name

if ($Remove) {
    if (Test-Path -LiteralPath $lnkPath) { Remove-Item -LiteralPath $lnkPath -Force; "已删除启动项: $name" }
    else { "启动项不存在: $name" }
    exit 0
}

$icoPath = if ([System.IO.Path]::IsPathRooted($Ico)) { $Ico } else { Join-Path $ProgramFile ('icon-work\' + $Ico) }
if (-not (Test-Path -LiteralPath $icoPath)) { throw "图标不存在: $icoPath" }
$keeper = Join-Path $ProgramFile 'icon-work\dsh-icon-keeper.ps1'
if (-not (Test-Path -LiteralPath $keeper)) { throw "keeper 脚本不存在: $keeper" }

$arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $keeper + '" ' +
       '-IcoPath "' + $icoPath + '" -BigSize ' + $BigSize + ' -SmallSize ' + $SmallSize + ' -ProcessNames msedge ' +
       '-ClassName "Chrome_WidgetWin_1" -TitleRegex __no_title_match__ -CmdLineRegex "' + $CmdLineRegex + '" ' +
       '-PollMs ' + $PollMs + ' -StayResident'

$sh = New-Object -ComObject WScript.Shell
$lnk = $sh.CreateShortcut($lnkPath)
$lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$lnk.Arguments = $arg
$lnk.WorkingDirectory = $ProgramFile
$lnk.WindowStyle = 7           # 最小化启动，避免闪黑框
$lnk.Description = 'DSH 任务栏图标守护（常驻）'
$lnk.Save()

"已创建启动项: $lnkPath"
"  图标: $icoPath"
"  匹配: $CmdLineRegex   轮询: ${PollMs}ms"