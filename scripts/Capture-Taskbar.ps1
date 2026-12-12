<#
  Capture-Taskbar.ps1
  Screenshot the Windows taskbar WITHOUT needing it visible.

  The taskbar is usually auto-hidden, so a normal screen capture gets nothing.
  PrintWindow on Shell_TrayWnd paints the bar into a bitmap even while hidden.

  Outputs into -OutDir:
    <Prefix>-bar.png        native pixels, full bar
    <Prefix>-bar-x2.png     full bar, 2x for reading
    <Prefix>-icon-x8.png    auto-cropped icon, 8x nearest-neighbour
  The crop is located by matching -ColorHex inside the bar (a fixed crop
  coordinate lands on the wrong app once the bar rearranges).
#>
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$Prefix = 'taskbar',
    [string]$ColorHex = '2563EB',
    [int]$Tolerance = 26,
    [int]$IconPad = 14
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

if (-not ('TrayCaptureNative' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public struct TRAYCAP_RECT { public int Left, Top, Right, Bottom; }
public class TrayCaptureNative {
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern IntPtr FindWindow(string cls, string name);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr h, out TRAYCAP_RECT r);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
}
"@
}

$tray = [TrayCaptureNative]::FindWindow('Shell_TrayWnd', $null)
if ($tray -eq [IntPtr]::Zero) { throw '找不到任务栏窗口 Shell_TrayWnd' }
$r = New-Object TRAYCAP_RECT
[void][TrayCaptureNative]::GetWindowRect($tray, [ref]$r)

$bar = New-Object System.Drawing.Bitmap -ArgumentList ($r.Right - $r.Left), ($r.Bottom - $r.Top)
$g = [System.Drawing.Graphics]::FromImage($bar)
$hdc = $g.GetHdc()
$ok = [TrayCaptureNative]::PrintWindow($tray, $hdc, 2)   # 2 = PW_RENDERFULLCONTENT
$g.ReleaseHdc($hdc); $g.Dispose()
if (-not $ok) { throw 'PrintWindow 抓取任务栏失败' }

$barPath = Join-Path $OutDir "$Prefix-bar.png"
$bar.Save($barPath, [System.Drawing.Imaging.ImageFormat]::Png)

# ---- full bar 2x
$x2 = New-Object System.Drawing.Bitmap -ArgumentList ($bar.Width * 2), ($bar.Height * 2)
$x2g = [System.Drawing.Graphics]::FromImage($x2)
$x2g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$x2g.DrawImage($bar, 0, 0, $x2.Width, $x2.Height)
$x2g.Dispose()
$x2Path = Join-Path $OutDir "$Prefix-bar-x2.png"
$x2.Save($x2Path, [System.Drawing.Imaging.ImageFormat]::Png)

# ---- locate the icon by colour
$cr = [Convert]::ToInt32($ColorHex.Substring(0, 2), 16)
$cg = [Convert]::ToInt32($ColorHex.Substring(2, 2), 16)
$cb = [Convert]::ToInt32($ColorHex.Substring(4, 2), 16)
$colHit = New-Object 'int[]' $bar.Width
for ($x = 0; $x -lt $bar.Width; $x++) {
    $n = 0
    for ($y = 0; $y -lt $bar.Height; $y++) {
        $p = $bar.GetPixel($x, $y)
        if ([math]::Abs($p.R - $cr) -le $Tolerance -and [math]::Abs($p.G - $cg) -le $Tolerance -and [math]::Abs($p.B - $cb) -le $Tolerance) { $n++ }
    }
    $colHit[$x] = $n
}
$thr = [math]::Max(3, [int]($bar.Height * 0.10))
$runs = New-Object System.Collections.ArrayList
$start = -1; $lastHit = -1
for ($x = 0; $x -lt $bar.Width; $x++) {
    if ($colHit[$x] -ge $thr) {
        if ($start -lt 0) { $start = $x }
        $lastHit = $x
    }
    elseif ($start -ge 0 -and ($x - $lastHit) -gt 2) {
        [void]$runs.Add(@{ S = $start; E = $lastHit }); $start = -1
    }
}
if ($start -ge 0) { [void]$runs.Add(@{ S = $start; E = $lastHit }) }

$found = $false
$cropX = 0; $cropW = 0
if ($runs.Count -gt 0) {
    # 按"这块区域里有多少像素真的接近目标色"打分，而不是按宽度取最宽的一段。
    # 任务栏左边常有绿色的别的图标（微信、OneDrive 之类），宽度相近但绿色像素少得多，
    # 只用宽度会裁到错误的位置。
    foreach ($run in $runs) {
        $score = 0
        for ($x = $run.S; $x -le $run.E; $x++) { $score += $colHit[$x] }
        $run['Score'] = $score
        $run['W'] = $run.E - $run.S + 1
    }
    $plausible = $runs | Where-Object { $_.W -le 72 -and $_.W -ge 12 }
    $pick = if ($plausible) { $plausible | Sort-Object Score -Descending | Select-Object -First 1 }
            else { $runs | Sort-Object Score -Descending | Select-Object -First 1 }
    $cropX = [math]::Max(0, $pick.S - $IconPad)
    $cropW = [math]::Min($bar.Width - $cropX, $pick.W + $IconPad * 2)
    $found = $true
}

$iconPath = ''
if ($found) {
    $crop = New-Object System.Drawing.Bitmap -ArgumentList $cropW, $bar.Height
    $cg2 = [System.Drawing.Graphics]::FromImage($crop)
    $cg2.DrawImage($bar, (New-Object System.Drawing.Rectangle -ArgumentList 0, 0, $cropW, $bar.Height), (New-Object System.Drawing.Rectangle -ArgumentList $cropX, 0, $cropW, $bar.Height), [System.Drawing.GraphicsUnit]::Pixel)
    $cg2.Dispose()
    $z = New-Object System.Drawing.Bitmap -ArgumentList ($cropW * 8), ($bar.Height * 8)
    $zg = [System.Drawing.Graphics]::FromImage($z)
    $zg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
    $zg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
    $zg.DrawImage($crop, 0, 0, $z.Width, $z.Height)
    $zg.Dispose()
    $iconPath = Join-Path $OutDir "$Prefix-icon-x8.png"
    $z.Save($iconPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $crop.Dispose(); $z.Dispose()
}
$x2.Dispose(); $bar.Dispose()

[pscustomobject]@{
    Bar      = $barPath
    BarX2    = $x2Path
    IconX8   = $iconPath
    Found    = $found
    CropX    = $cropX
    CropW    = $cropW
    BarSize  = "$($r.Right - $r.Left)x$($r.Bottom - $r.Top)"
} | ConvertTo-Json