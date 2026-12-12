<#
  Build-IconSet.ps1
  Build a rounded-square multi-size Windows icon set from ONE source image.

  Pipeline (all deterministic, no external libs):
    1. Normalize source -> white bg + dark glyph, cropped to ink bbox, square, 1024px  (_source-norm.png)
    2. Per size: draw rounded rect mask + glyph at GlyphScale, supersample, box-average downsample
    3. Sizes <=20px: hard-threshold to pure fg/bg (kills muddy anti-aliasing)
    4. Write 小鲸鱼<size>.png / .ico per size, then merge into one multi-frame ICO
    5. Write _preview.png (1:1 row + 4x row on dark bg)

  Runs under Windows PowerShell 5.1 and pwsh 7. File must stay UTF-8 with BOM (PS 5.1 parses GBK otherwise).
#>
param(
    [Parameter(Mandatory = $true)][string]$BasePng,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$ColorHex = "2563EB",
    [string]$Prefix = "小鲸鱼",
    [double]$Radius = 0.22,
    [double]$GlyphScale = 0.8,
    [bool]$Invert = $true,
    [int]$SuperSample = 8,
    [int]$BlurSmallMax = 24,
    [int[]]$Sizes = @(16, 20, 24, 32, 36, 40, 44, 48, 60, 64, 72, 96, 128, 256)
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$cr = [Convert]::ToInt32($ColorHex.Substring(0, 2), 16)
$cg = [Convert]::ToInt32($ColorHex.Substring(2, 2), 16)
$cb = [Convert]::ToInt32($ColorHex.Substring(4, 2), 16)
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function Get-RawBytes {
    param([System.Drawing.Bitmap]$bmp)
    $r = New-Object System.Drawing.Rectangle -ArgumentList 0, 0, $bmp.Width, $bmp.Height
    $bd = $bmp.LockBits($r, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $stride = $bd.Stride
    $buf = New-Object byte[] ($stride * $bmp.Height)
    [System.Runtime.InteropServices.Marshal]::Copy($bd.Scan0, $buf, 0, $buf.Length)
    $bmp.UnlockBits($bd)
    return @{ Buf = $buf; Stride = $stride; W = $bmp.Width; H = $bmp.Height }
}

# ---------------------------------------------------------------- 1. normalize
function New-NormalizedSource {
    param([string]$path, [int]$canvas = 1024)
    $src = [System.Drawing.Bitmap]::FromFile($path)
    $a = Get-RawBytes -bmp $src
    $hasAlpha = $false
    $minA = 255
    for ($i = 3; $i -lt $a.Buf.Length; $i += 4) { if ($a.Buf[$i] -lt $minA) { $minA = $a.Buf[$i] } }
    if ($minA -lt 250) { $hasAlpha = $true }

    $w = $a.W; $h = $a.H
    $ink = New-Object 'byte[]' ($w * $h)
    $minX = $w; $maxX = -1; $minY = $h; $maxY = -1
    for ($y = 0; $y -lt $h; $y++) {
        $row = $y * $a.Stride
        for ($x = 0; $x -lt $w; $x++) {
            $i = $row + $x * 4
            $b = $a.Buf[$i]; $g = $a.Buf[$i + 1]; $r = $a.Buf[$i + 2]; $al = $a.Buf[$i + 3]
            $d = 255 - $r; if ((255 - $g) -gt $d) { $d = 255 - $g }; if ((255 - $b) -gt $d) { $d = 255 - $b }
            if ($hasAlpha) { if ((255 - $al) -gt $d) { $d = 255 - $al } }
            $v = [int]($d * 2.0)
            if ($v -gt 255) { $v = 255 }
            if ($v -lt 70) { $v = 0 } else { $v = [int](($v - 70) * 255 / 185) }
            $ink[$y * $w + $x] = [byte]$v
            if ($v -gt 40) {
                if ($x -lt $minX) { $minX = $x }; if ($x -gt $maxX) { $maxX = $x }
                if ($y -lt $minY) { $minY = $y }; if ($y -gt $maxY) { $maxY = $y }
            }
        }
    }
    $src.Dispose()
    if ($maxX -lt 0) { throw "源图里没有找到任何图形（全白或全透明）: $path" }

    $cw = $maxX - $minX + 1; $ch = $maxY - $minY + 1
    $side = [int]([math]::Max($cw, $ch))                 # exact fit; margin comes from -GlyphScale only
    $out = New-Object System.Drawing.Bitmap -ArgumentList $canvas, $canvas, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $og = [System.Drawing.Graphics]::FromImage($out)
    $og.Clear([System.Drawing.Color]::White)
    $og.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $og.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $scale = $canvas / [double]$side
    $dx = ($canvas - $cw * $scale) / 2.0
    $dy = ($canvas - $ch * $scale) / 2.0
    $tmp = New-Object System.Drawing.Bitmap -ArgumentList $cw, $ch, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    for ($y = 0; $y -lt $ch; $y++) {
        for ($x = 0; $x -lt $cw; $x++) {
            $v = $ink[($y + $minY) * $w + ($x + $minX)]
            $c = 255 - $v
            $tmp.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($c, $c, $c))
        }
    }
    $og.DrawImage($tmp, (New-Object System.Drawing.RectangleF -ArgumentList $dx, $dy, ($cw * $scale), ($ch * $scale)))
    $og.Dispose(); $tmp.Dispose()
    return $out
}

# ---------------------------------------------------------------- 2. render one size
function Render-RoundIcon {
    param([System.Drawing.Bitmap]$baseSrc, [int]$target, [int]$ss, [switch]$invert)
    $big = [int]($target * $ss)

    $rectBmp = New-Object System.Drawing.Bitmap -ArgumentList $big, $big
    $g1 = [System.Drawing.Graphics]::FromImage($rectBmp)
    $g1.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g1.Clear([System.Drawing.Color]::Black)
    $rad = [double]($big * $Radius)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $rad * 2
    $path.AddArc(0, 0, $d, $d, 180, 90)
    $path.AddArc($big - $d, 0, $d, $d, 270, 90)
    $path.AddArc($big - $d, $big - $d, $d, $d, 0, 90)
    $path.AddArc(0, $big - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    $g1.FillPath([System.Drawing.Brushes]::White, $path)
    $g1.Dispose(); $path.Dispose()

    $glyphBmp = New-Object System.Drawing.Bitmap -ArgumentList $big, $big
    $g2 = [System.Drawing.Graphics]::FromImage($glyphBmp)
    $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g2.Clear([System.Drawing.Color]::White)
    # small sizes get a bigger glyph: 16px keeps ~full frame, >=64px uses full GlyphScale
    $gsEff = $GlyphScale
    if ($GlyphScale -lt 1.0) {
        $t = [math]::Min(1.0, ($target - 16) / 48.0)
        $gsEff = $GlyphScale + (1.0 - $GlyphScale) * (1.0 - $t) * 0.75
    }
    $gl = $big * $gsEff
    $off = ($big - $gl) / 2.0
    $g2.DrawImage($baseSrc, (New-Object System.Drawing.RectangleF -ArgumentList $off, $off, $gl, $gl))
    $g2.Dispose()

    $ra = Get-RawBytes -bmp $rectBmp
    $ga = Get-RawBytes -bmp $glyphBmp
    $rectBmp.Dispose(); $glyphBmp.Dispose()

    $out = New-Object System.Drawing.Bitmap -ArgumentList $target, $target, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $n = $ss * $ss
    for ($y = 0; $y -lt $target; $y++) {
        for ($x = 0; $x -lt $target; $x++) {
            $sg = 0.0; $sr = 0.0
            for ($dy = 0; $dy -lt $ss; $dy++) {
                $row = ($y * $ss + $dy) * $ga.Stride
                $rowR = ($y * $ss + $dy) * $ra.Stride
                for ($dx = 0; $dx -lt $ss; $dx++) {
                    $i = $row + ($x * $ss + $dx) * 4
                    $sg += 0.299 * $ga.Buf[$i + 2] + 0.587 * $ga.Buf[$i + 1] + 0.114 * $ga.Buf[$i]
                    $j = $rowR + ($x * $ss + $dx) * 4
                    $sr += 0.299 * $ra.Buf[$j + 2] + 0.587 * $ra.Buf[$j + 1] + 0.114 * $ra.Buf[$j]
                }
            }
            $ag = 1.0 - ($sg / $n) / 255.0     # glyph coverage
            $ar = ($sr / $n) / 255.0           # rounded-mask coverage
            if ($invert) {
                $rr = [int][math]::Round(255 * $ag + $cr * (1 - $ag))
                $gg = [int][math]::Round(255 * $ag + $cg * (1 - $ag))
                $bb = [int][math]::Round(255 * $ag + $cb * (1 - $ag))
            }
            else {
                $rr = [int][math]::Round($cr * $ag + 255 * (1 - $ag))
                $gg = [int][math]::Round($cg * $ag + 255 * (1 - $ag))
                $bb = [int][math]::Round($cb * $ag + 255 * (1 - $ag))
            }
            $aa = [int][math]::Round(255 * $ar)
            $out.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($aa, $rr, $gg, $bb))
        }
    }
    return $out
}

function Set-PureColors {
    param([System.Drawing.Bitmap]$bmp, [switch]$invert)
    $lumColor = 0.299 * $cr + 0.587 * $cg + 0.114 * $cb
    $thr = (255 + $lumColor) / 2.0
    for ($y = 0; $y -lt $bmp.Height; $y++) {
        for ($x = 0; $x -lt $bmp.Width; $x++) {
            $p = $bmp.GetPixel($x, $y)
            if ($p.A -eq 0) { continue }
            $lum = 0.299 * $p.R + 0.587 * $p.G + 0.114 * $p.B
            $isFg = if ($invert) { $lum -ge $thr } else { $lum -lt $thr }
            if ($isFg) {
                if ($invert) { $bmp.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($p.A, 255, 255, 255)) }
                else { $bmp.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($p.A, $cr, $cg, $cb)) }
            }
            else {
                if ($invert) { $bmp.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($p.A, $cr, $cg, $cb)) }
                else { $bmp.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($p.A, 255, 255, 255)) }
            }
        }
    }
}

# ---------------------------------------------------------------- 3. ico writer (single frame)
function Write-IcoSingle {
    param([System.Drawing.Bitmap]$bmpIn, [string]$path)
    $s = $bmpIn.Width
    $r = New-Object System.Drawing.Rectangle -ArgumentList 0, 0, $s, $s
    $bd = $bmpIn.LockBits($r, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $stride = $bd.Stride
    $px = New-Object byte[] ($stride * $s)
    [System.Runtime.InteropServices.Marshal]::Copy($bd.Scan0, $px, 0, $px.Length)
    $bmpIn.UnlockBits($bd)

    if ($s -ge 256) {
        $ms = New-Object System.IO.MemoryStream
        $bmpIn.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $data = $ms.ToArray(); $ms.Dispose()
    }
    else {
        $maskStride = [int]([math]::Ceiling($s / 32.0) * 4)
        $ms = New-Object System.IO.MemoryStream
        $bw = New-Object System.IO.BinaryWriter($ms)
        $bw.Write([int]40); $bw.Write([int]$s); $bw.Write([int]($s * 2))
        $bw.Write([int16]1); $bw.Write([int16]32)
        $bw.Write([int]0); $bw.Write([int]($s * $s * 4)); $bw.Write([int]0); $bw.Write([int]0)
        $bw.Write([int]0); $bw.Write([int]0)
        for ($y = $s - 1; $y -ge 0; $y--) {
            $row = $y * $stride
            for ($x = 0; $x -lt $s; $x++) {
                $i = $row + $x * 4
                $bw.Write($px[$i]); $bw.Write($px[$i + 1]); $bw.Write($px[$i + 2]); $bw.Write($px[$i + 3])
            }
        }
        $mask = New-Object byte[] ($maskStride * $s)
        for ($y = 0; $y -lt $s; $y++) {
            $rowM = ($s - 1 - $y) * $maskStride
            for ($x = 0; $x -lt $s; $x++) {
                $al = $px[$y * $stride + $x * 4 + 3]
                if ($al -eq 0) {
                    $bi = $rowM + [math]::Floor($x / 8)
                    $mask[$bi] = $mask[$bi] -bor (1 -shl (7 - ($x % 8)))
                }
            }
        }
        $bw.Write($mask); $bw.Flush()
        $data = $ms.ToArray(); $bw.Dispose(); $ms.Dispose()
    }

    $fs = [System.IO.File]::Create($path)
    $w = New-Object System.IO.BinaryWriter($fs)
    $w.Write([int16]0); $w.Write([int16]1); $w.Write([int16]1)
    $b = if ($s -ge 256) { 0 } else { $s }
    $w.Write([byte]$b); $w.Write([byte]$b); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([int16]1); $w.Write([int16]32)
    $w.Write([int]$data.Length); $w.Write([int]22)
    $w.Write($data)
    $w.Flush(); $w.Dispose(); $fs.Dispose()
}

# ---------------------------------------------------------------- 4. merge frames into one ICO
function Merge-Ico {
    param([object[]]$frames, [string]$outPath)
    $fs = [System.IO.File]::Create($outPath)
    $w = New-Object System.IO.BinaryWriter($fs)
    $w.Write([int16]0); $w.Write([int16]1); $w.Write([int16]$frames.Count)
    $pos = 6 + 16 * $frames.Count
    $datas = New-Object System.Collections.ArrayList
    foreach ($f in $frames) {
        $b = [System.IO.File]::ReadAllBytes($f.Path)
        $len = [BitConverter]::ToInt32($b, 14)     # keep this expression simple: cast happens on the int below
        $off = [BitConverter]::ToInt32($b, 18)
        $data = New-Object byte[] ([int]$len)
        [Array]::Copy($b, $off, $data, 0, [int]$len)
        [void]$datas.Add($data)
    }
    for ($i = 0; $i -lt $frames.Count; $i++) {
        $s = $frames[$i].Size
        $bb = if ($s -ge 256) { 0 } else { $s }
        $w.Write([byte]$bb); $w.Write([byte]$bb); $w.Write([byte]0); $w.Write([byte]0)
        $w.Write([int16]1); $w.Write([int16]32)
        $flen = [int]$datas[$i].Length              # never inline $datas[$i].Length into [int] cast
        $w.Write([int]$flen); $w.Write([int]$pos)
        $pos += $flen
    }
    foreach ($d in $datas) { $w.Write($d) }
    $w.Flush(); $w.Dispose(); $fs.Dispose()
}

# ---------------------------------------------------------------- 5. preview sheet
function Write-PreviewSheet {
    param([object[]]$frames, [string]$outPath)
    $pad = 18; $gap = 14
    $rowA = @(256, 128, 96, 64, 48)          # 1:1
    $rowB = @(48, 36, 32, 24, 20, 16)        # 4x zoom

    function Measure-Row {
        param([int[]]$sizes, [int]$zoom)
        $w = 0
        foreach ($s in $sizes) { $w += [int]([math]::Max($s * $zoom, 64)) + $gap }
        return $w
    }
    $hA = 256; $hB = 192
    $wA = Measure-Row -sizes $rowA -zoom 1
    $wB = Measure-Row -sizes $rowB -zoom 4
    $cw = [int]([math]::Max($wA, $wB) + $pad * 2)
    $ch = $pad + $hA + 26 + $hB + $pad

    $bmp = New-Object System.Drawing.Bitmap -ArgumentList $cw, $ch
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::FromArgb(32, 32, 32))
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half

    $x = $pad
    foreach ($s in $rowA) {
        $f = $frames | Where-Object { $_.Size -eq $s } | Select-Object -First 1
        if ($f) {
            $img = [System.Drawing.Image]::FromFile($f.Png)
            $cell = [int]([math]::Max($s, 64))
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.DrawImage($img, [int]($x + ($cell - $s) / 2), [int]($pad + $hA - $s), $s, $s)
            $img.Dispose()
            $x += $cell + $gap
        }
    }

    $yB = $pad + $hA + 26
    $x = $pad
    foreach ($s in $rowB) {
        $f = $frames | Where-Object { $_.Size -eq $s } | Select-Object -First 1
        if ($f) {
            $img = [System.Drawing.Image]::FromFile($f.Png)
            $z = $s * 4
            $cell = [int]([math]::Max($z, 64))
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
            $g.DrawImage($img, [int]($x + ($cell - $z) / 2), [int]($yB + $hB - $z), $z, $z)
            $img.Dispose()
            $x += $cell + $gap
        }
    }
    $g.Dispose()
    $bmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}

# ================================================================ main
"源图: $BasePng"
$norm = New-NormalizedSource -path $BasePng -canvas 1024
$normPath = Join-Path $OutDir '_source-norm.png'
$norm.Save($normPath, [System.Drawing.Imaging.ImageFormat]::Png)

# pre-blur copy for small sizes: avoids thin gaps turning into speckle
$sm = New-Object System.Drawing.Bitmap -ArgumentList ([int]($norm.Width / 6)), ([int]($norm.Height / 6))
$gs = [System.Drawing.Graphics]::FromImage($sm)
$gs.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$gs.Clear([System.Drawing.Color]::White)
$gs.DrawImage($norm, 0, 0, $sm.Width, $sm.Height); $gs.Dispose()
$blur = New-Object System.Drawing.Bitmap -ArgumentList $norm.Width, $norm.Height
$gb = [System.Drawing.Graphics]::FromImage($blur)
$gb.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$gb.Clear([System.Drawing.Color]::White)
$gb.DrawImage($sm, 0, 0, $blur.Width, $blur.Height); $gb.Dispose(); $sm.Dispose()

$frames = New-Object System.Collections.ArrayList
foreach ($s in $Sizes) {
    $src = if ($s -le $BlurSmallMax) { $blur } else { $norm }
    $img = Render-RoundIcon -baseSrc $src -target $s -ss $SuperSample -invert:$Invert
    if ($s -le 20) { Set-PureColors -bmp $img -invert:$Invert }
    $png = Join-Path $OutDir "$Prefix$s.png"
    $img.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
    $ico = Join-Path $OutDir "$Prefix$s.ico"
    Write-IcoSingle -bmpIn $img -path $ico
    [void]$frames.Add([pscustomobject]@{ Size = $s; Path = $ico; Png = $png })
    $img.Dispose()
    "  生成 $Prefix$s.ico"
}
$norm.Dispose(); $blur.Dispose()

$merged = Join-Path $OutDir "$Prefix-全尺寸.ico"
Merge-Ico -frames $frames -outPath $merged
Write-PreviewSheet -frames $frames -outPath (Join-Path $OutDir '_preview.png')

# ---- validate merged ico
$b = [System.IO.File]::ReadAllBytes($merged)
$cnt = [BitConverter]::ToInt16($b, 4)
$bad = @()
for ($i = 0; $i -lt $cnt; $i++) {
    $e = 6 + 16 * $i
    $len = [BitConverter]::ToInt32($b, $e + 8)
    if ($len -lt 100) { $bad += $i }
}
"----"
"OUT_MERGED=$merged"
"OUT_PREVIEW=$(Join-Path $OutDir '_preview.png')"
"OUT_NORM=$normPath"
"FRAMES=$cnt  SIZE_KB=$([math]::Round($b.Length/1024,1))  BADFRAMES=$($bad.Count)"
if ($bad.Count -gt 0) { throw "ICO 帧长度异常，索引: $($bad -join ',')" }
"OK"