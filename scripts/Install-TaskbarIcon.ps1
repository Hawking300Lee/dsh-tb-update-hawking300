<#
  Install-TaskbarIcon.ps1
  Install a merged multi-size ICO as a DSH build's taskbar icon.

  What it does, in order:
    1. ensure <programfile>\icon-work (copies keeper + run-keeper.cmd from this skill)
    2. back up the icon currently installed, then copy the new one in
    3. (re)launch the resident keeper with -BigSize/-SmallSize (48 is the sharp
       point on a 150%-scaled 40px taskbar: the shell downsamples instead of up)
    4. read keeper.log and WM_GETICON back to prove the window really got it
    5. optionally capture the taskbar (Capture-Taskbar.ps1) as visual proof

  If the app is not running yet the keeper simply waits, so a later launch is
  still covered. Never touches program binaries; icon-work only.
#>
param(
    [Parameter(Mandatory = $true)][string]$IcoPath,
    [Parameter(Mandatory = $true)][string]$TargetRoot,
    [string]$IcoName = '',
    [int]$BigSize = 48,
    [int]$SmallSize = 48,
    [string[]]$ProcessNames = @('msedge'),
    [string]$ClassName = 'Chrome_WidgetWin_1',
    [string]$TitleRegex = 'DSH|DeepSeek',
    [string]$CmdLineRegex = '127\.0\.0\.1:3200',
    [int]$WaitSeconds = 18,
    [string]$ColorHex = '2563EB',
    [switch]$StayResident,
    [switch]$SkipCapture
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

if (-not (Test-Path -LiteralPath $IcoPath)) { throw "找不到图标: $IcoPath" }
if (-not (Test-Path -LiteralPath $TargetRoot)) { throw "找不到目标目录: $TargetRoot" }

$prog = Join-Path $TargetRoot 'programfile'
if (-not (Test-Path -LiteralPath $prog)) { $prog = $TargetRoot }
$work = Join-Path $prog 'icon-work'
New-Item -ItemType Directory -Force -Path $work | Out-Null

# ---- 1. keeper scripts
$keeperSrc = Join-Path $PSScriptRoot 'dsh-icon-keeper.ps1'
$runSrc = Join-Path $PSScriptRoot 'run-keeper.cmd'
$keeperDst = Join-Path $work 'dsh-icon-keeper.ps1'
$runDst = Join-Path $work 'run-keeper.cmd'
Copy-Item -LiteralPath $keeperSrc -Destination $keeperDst -Force
Copy-Item -LiteralPath $runSrc -Destination $runDst -Force

# ---- 2. pick icon file name and back up
if (-not $IcoName) {
    $old = Get-ChildItem -LiteralPath $work -Filter '*taskbar*.ico' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch 'prev' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $IcoName = if ($old) { $old.Name } else { 'taskbar.ico' }
}
$icoDst = Join-Path $work $IcoName
$backup = ''
if (Test-Path -LiteralPath $icoDst) {
    $backup = Join-Path $work ("{0}.prev-{1}.ico" -f [System.IO.Path]::GetFileNameWithoutExtension($IcoName), (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Copy-Item -LiteralPath $icoDst -Destination $backup -Force
}
Copy-Item -LiteralPath $IcoPath -Destination $icoDst -Force

# ---- 3. stop the old keeper, then launch a fresh one hidden
# 必须先杀掉旧 keeper：它把 ICO 读进内存并持有 HICON，文件换了它也不会重读，
# 窗口就一直显示旧图。下面还会校验新 keeper 真的起来了。
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like ('*' + $keeperDst + '*') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 900

$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
# 注意：-PollMs 只能出现一次。这里写两遍会让 powershell.exe 报
# “参数多次指定”并当场退出，表现是 keeper 看起来起了却一行日志都没有。
$argLine = @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $keeperDst + '"'),
    '-IcoPath', ('"' + $icoDst + '"'),
    '-BigSize', $BigSize, '-SmallSize', $SmallSize,
    '-ProcessNames', ($ProcessNames -join ','),
    '-ClassName', ('"' + $ClassName + '"'),
    '-TitleRegex', ('"' + $TitleRegex + '"'),
    '-CmdLineRegex', ('"' + $CmdLineRegex + '"'),
    '-WaitMinutes', '5', '-IdleMinutes', '0'
) -join ' '
if ($StayResident) { $argLine += ' -StayResident -PollMs 800' } else { $argLine += ' -PollMs 500' }
# Launch through WMI, not Start-Process: a Start-Process child stays inside the
# shell's job object and is torn down the moment the agent command finishes,
# which leaves a "started" keeper that never writes a line to its log.
$spawn = "`"$psExe`" $argLine"
$null = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $spawn }

# 断言新 keeper 真的活着：参数写错时 powershell.exe 会秒退，
# 上层只会看到“安装成功但图标没变”，非常难查。
$alive = $false
for ($k = 0; $k -lt 16; $k++) {
    Start-Sleep -Milliseconds 500
    $hit = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
           Where-Object { $_.CommandLine -like ('*' + $keeperDst + '*') }
    if ($hit) { $alive = $true; break }
}
if (-not $alive) { throw 'keeper 没能启动（进程不存在）。常见原因：命令行参数重复或路径含未转义引号。' }

Start-Sleep -Seconds $WaitSeconds

# ---- 4. verify
$logPath = Join-Path $work 'keeper.log'
$logTail = @()
if (Test-Path -LiteralPath $logPath) { $logTail = Get-Content -LiteralPath $logPath -Tail 4 }

$windowIcon = 0
$windowTitle = ''
try {
    if (-not ('InstallIconNative' -as [type])) {
        Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class InstallIconNative {
    public const int WM_GETICON = 0x007F;
    public const int ICON_BIG = 1;
    [DllImport("user32.dll", CharSet=CharSet.Auto)]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumProc f, IntPtr l);
    public delegate bool EnumProc(IntPtr hWnd, IntPtr l);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr h);
}
"@
    }
    $found = New-Object System.Collections.ArrayList
    $cb = [InstallIconNative+EnumProc]{
        param($hWnd, $l)
        if (-not [InstallIconNative]::IsWindowVisible($hWnd)) { return $true }
        if ($ClassName) {
            $sb = New-Object System.Text.StringBuilder 256
            [void][InstallIconNative]::GetClassName($hWnd, $sb, 256)
            if ($sb.ToString() -ne $ClassName) { return $true }
        }
        $pid2 = 0
        [void][InstallIconNative]::GetWindowThreadProcessId($hWnd, [ref]$pid2)
        if ($pid2 -eq 0) { return $true }
        $pn = ''
        try { $pn = (Get-Process -Id $pid2 -ErrorAction Stop).ProcessName } catch { return $true }
        $okName = $false
        foreach ($p in $ProcessNames) { if ($pn -ieq $p) { $okName = $true; break } }
        if (-not $okName) { return $true }
        $sb2 = New-Object System.Text.StringBuilder 512
        [void][InstallIconNative]::GetWindowText($hWnd, $sb2, 512)
        $t = $sb2.ToString()
        $hit = $false
        if ($TitleRegex -and $t -match $TitleRegex) { $hit = $true }
        if (-not $hit -and $CmdLineRegex) {
            try {
                $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$pid2" -ErrorAction Stop).CommandLine
                if ($cl -and $cl -match $CmdLineRegex) { $hit = $true }
            } catch {}
        }
        if (-not $hit) { return $true }
        [void]$found.Add([pscustomobject]@{ H = $hWnd; T = $t })
        return $true
    }
    [void][InstallIconNative]::EnumWindows($cb, [IntPtr]::Zero)
    if ($found.Count -gt 0) {
        $w = $found[0]
        $windowTitle = $w.T
        $h = [InstallIconNative]::SendMessage($w.H, [InstallIconNative]::WM_GETICON, [IntPtr][InstallIconNative]::ICON_BIG, [IntPtr]::Zero)
        if ($h -ne [IntPtr]::Zero) {
            $ic = [System.Drawing.Icon]::FromHandle($h)
            $windowIcon = $ic.Width
            $ic.Dispose()
        }
    }
}
catch { }

# ---- 5. launcher hints (do not edit automatically)
$hints = @()
Get-ChildItem -LiteralPath $prog -Filter '*.ps1' -File -ErrorAction SilentlyContinue | ForEach-Object {
    $t = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
    if ($t -match "-BigSize'?,?\s*'?(\d+)") {
        $v = $Matches[1]
        if ([int]$v -ne $BigSize) { $hints += "$($_.Name) 里 keeper 的 -BigSize 是 $v，与本次 $BigSize 不一致" }
    }
}

# ---- 6. capture
$cap = $null
if (-not $SkipCapture) {
    $cap = & (Join-Path $PSScriptRoot 'Capture-Taskbar.ps1') -OutDir $work -Prefix 'taskbar-shot' -ColorHex $ColorHex
}

[pscustomobject]@{
    InstalledIco = $icoDst
    Backup       = $backup
    KeeperLog    = $logTail
    WindowTitle  = $windowTitle
    WindowIconPx = $windowIcon
    BigSize      = $BigSize
    Hints        = $hints
    Capture      = $cap
} | ConvertTo-Json -Depth 5