<#
  dsh-icon-keeper.ps1  (v3, generic)
  Keep a DSH window's taskbar icon sharp by HOLDING a large HICON for as long as
  the window lives.

  Why a resident process: an HICON belongs to the process that created it. A
  fire-and-forget script sets WM_SETICON then exits, the handle dies, and the
  window falls back to Chromium's 16px favicon -> blurry taskbar icon. This
  process stays alive, keeps the handle valid, and re-applies it periodically so
  Chromium repaints / title changes cannot revert it.

  Usage (hidden, via run-keeper.cmd):
    powershell -NoProfile -ExecutionPolicy Bypass -File dsh-icon-keeper.ps1 `
        -IcoPath dsh023-taskbar.ico -BigSize 48 -SmallSize 48 `
        -ProcessNames msedge -ClassName Chrome_WidgetWin_1 `
        -TitleRegex 'DSH|DeepSeek' -CmdLineRegex '127\.0\.0\.1:3200'

  MUST stay UTF-8 with BOM: Windows PowerShell 5.1 parses BOM-less files as GBK
  and a stray Chinese comment breaks the whole script.
#>
param(
    [string]$IcoPath = (Join-Path $PSScriptRoot 'taskbar.ico'),
    [int]$BigSize = 48,
    [int]$SmallSize = 48,
    [int]$PollMs = 500,
    [int]$WaitMinutes = 3,
    [int]$IdleMinutes = 3,
    [string[]]$ProcessNames = @('msedge'),
    [string]$ClassName = 'Chrome_WidgetWin_1',
    [string]$TitleRegex = 'DSH|DeepSeek',
    [string]$CmdLineRegex = '127\.0\.0\.1:3200',
    [string]$StateDir = $PSScriptRoot,
    [switch]$StayResident          # never exit when the window is closed; re-apply whenever it comes back
)
Add-Type -AssemblyName System.Drawing

# single instance: take over via pid file (a mutex deadlocks when the old owner
# is being killed at the same moment, which silently kills the new keeper)
$pidFile = Join-Path $StateDir 'keeper.pid'
if (Test-Path -LiteralPath $pidFile) {
    $oldPid = (Get-Content -LiteralPath $pidFile -Raw -ErrorAction SilentlyContinue)
    if ($oldPid) { $oldPid = $oldPid.Trim() }
    if ($oldPid -match '^\d+$' -and [int]$oldPid -ne $PID) {
        try { Stop-Process -Id ([int]$oldPid) -Force -ErrorAction Stop; Start-Sleep -Milliseconds 400 } catch {}
    }
}
$PID | Out-File -LiteralPath $pidFile -Encoding ascii -Force

if (-not ('DshIconNative' -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing @"
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;

public class DshIconNative {
    public const int WM_SETICON = 0x0080;
    public const int WM_GETICON = 0x007F;
    public const int ICON_SMALL = 0;
    public const int ICON_BIG   = 1;

    [DllImport("user32.dll", CharSet=CharSet.Auto)]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    public static extern IntPtr LoadImage(IntPtr hInst, string name, uint type, int cx, int cy, uint load);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);
}
"@
}

$LR_LOADFROMFILE = 0x0010
$IMAGE_ICON = 1

if (-not (Test-Path -LiteralPath $IcoPath)) { Write-Error "找不到图标文件: $IcoPath"; exit 2 }

$hBig = [DshIconNative]::LoadImage([IntPtr]::Zero, $IcoPath, $IMAGE_ICON, $BigSize, $BigSize, $LR_LOADFROMFILE)
$hSmall = [DshIconNative]::LoadImage([IntPtr]::Zero, $IcoPath, $IMAGE_ICON, $SmallSize, $SmallSize, $LR_LOADFROMFILE)
if ($hBig -eq [IntPtr]::Zero -or $hSmall -eq [IntPtr]::Zero) { Write-Error "LoadImage 失败，图标文件可能损坏"; exit 3 }

$LogPath = Join-Path $StateDir 'keeper.log'
function Write-Log([string]$m) {
    try { "$(Get-Date -Format 'MM-dd HH:mm:ss')  $m" | Out-File -LiteralPath $LogPath -Append -Encoding utf8 } catch {}
}
Write-Log "启动 keeper v3  pid=$PID  图标=$(Split-Path -Leaf $IcoPath)  BIG=$BigSize SMALL=$SmallSize  proc=$($ProcessNames -join '/')  cls=$ClassName  title=$TitleRegex  cmd=$CmdLineRegex"

function Test-WindowMatch {
    param($hWnd, $procId, $title)
    if ($ClassName) {
        $sbCls = New-Object System.Text.StringBuilder 256
        [void][DshIconNative]::GetClassName($hWnd, $sbCls, 256)
        if ($sbCls.ToString() -ne $ClassName) { return $false }
    }
    $pname = ''
    try { $pname = (Get-Process -Id $procId -ErrorAction Stop).ProcessName } catch { return $false }
    if ($ProcessNames.Count -gt 0) {
        $hitName = $false
        foreach ($pn in $ProcessNames) { if ($pname -ieq $pn) { $hitName = $true; break } }
        if (-not $hitName) { return $false }
    }
    if ($TitleRegex -and $title -match $TitleRegex) { return $true }
    if ($CmdLineRegex) {
        try {
            $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$procId" -ErrorAction Stop).CommandLine
            if ($cl -and $cl -match $CmdLineRegex) { return $true }
        } catch {}
    }
    # no title/cmd filters at all -> process match alone is enough
    if (-not $TitleRegex -and -not $CmdLineRegex) { return $true }
    return $false
}

function Get-TargetWindows {
    $list = New-Object System.Collections.ArrayList
    $sbTxt = New-Object System.Text.StringBuilder 512
    $cb = [DshIconNative+EnumProc]{
        param($hWnd, $l)
        if (-not [DshIconNative]::IsWindowVisible($hWnd)) { return $true }
        $procId = 0
        [void][DshIconNative]::GetWindowThreadProcessId($hWnd, [ref]$procId)
        if ($procId -eq 0) { return $true }
        $sbTxt.Clear() | Out-Null
        [void][DshIconNative]::GetWindowText($hWnd, $sbTxt, 512)
        $title = $sbTxt.ToString()
        if (Test-WindowMatch -hWnd $hWnd -procId $procId -title $title) {
            [void]$list.Add([pscustomobject]@{ Handle = $hWnd; Title = $title })
        }
        return $true
    }
    [void][DshIconNative]::EnumWindows($cb, [IntPtr]::Zero)
    return $list
}

# message / index constants MUST be defined here; an undefined $WM_SETICON
# becomes 0 and the call silently sends "message 0" = nothing happens
$WM_SETICON = [DshIconNative]::WM_SETICON
$ICON_BIG = [DshIconNative]::ICON_BIG
$ICON_SMALL = [DshIconNative]::ICON_SMALL

$waitTicks = [int]($WaitMinutes * 60 * 1000 / $PollMs)
$maxIdle = [int]($IdleMinutes * 60 * 1000 / $PollMs)
$idleTicks = 0
$seenOnce = $false
$logged = $false

try {
    while ($true) {
        $targets = Get-TargetWindows
        if ($targets.Count -eq 0) {
            if (-not $StayResident) {
                if (-not $seenOnce) {
                    $waitTicks--
                    if ($waitTicks -le 0) { Write-Log "等待窗口超时，退出"; break }
                }
                else {
                    $idleTicks++
                    if ($IdleMinutes -gt 0 -and $idleTicks -ge $maxIdle) { Write-Log "窗口已消失，退出"; break }
                    $seenOnce = $false; $waitTicks = [int]($WaitMinutes * 60 * 1000 / $PollMs)
                }
            }
            else {
                $seenOnce = $false
                $logged = $false
            }
        }
        else {
            $seenOnce = $true
            $idleTicks = 0
            foreach ($w in $targets) {
                [void][DshIconNative]::SendMessage($w.Handle, $WM_SETICON, [IntPtr]$ICON_BIG, $hBig)
                [void][DshIconNative]::SendMessage($w.Handle, $WM_SETICON, [IntPtr]$ICON_SMALL, $hSmall)
            }
            if (-not $logged) {
                Write-Log ("已对 $(@($targets).Count) 个窗口设置图标: " + (($targets | ForEach-Object { $_.Title }) -join ' | '))
                $logged = $true
            }
        }
        Start-Sleep -Milliseconds $PollMs
    }
}
catch {
    Write-Log "异常退出: $($_.Exception.Message)"
}

Write-Host "keeper 结束"