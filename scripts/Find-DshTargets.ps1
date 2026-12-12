<#
  Find-DshTargets.ps1
  Scan a root folder for installed DSH builds and describe how each one can be
  reached on the Windows taskbar. Output is JSON array, newest build first.

  Detection kinds:
    web-edge    Edge "--app" window onto a local port (e.g. 127.0.0.1:3200)
    electron    standalone exe (e.g. "DeepSeek Harness.exe")
    node-server bare node server; no controllable taskbar window -> browser tab only
    unknown     nothing recognizable; only usable if the user supplies launch info

  Ranking = folder write time desc ("newest build"), version string reported alongside.
#>
param(
    [string]$Root = '.',
    [string]$NameFilter = 'DSH',
    [switch]$IncludeUnknown   # 默认丢掉认不出的目录，避免扫出一堆无关文件夹
)
$ErrorActionPreference = 'Stop'

$result = New-Object System.Collections.ArrayList

$dirs = Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like "$NameFilter*" }

foreach ($d in $dirs) {
    $prog = Join-Path $d.FullName 'programfile'
    $hasProg = Test-Path -LiteralPath $prog
    # 认不出的目录（只有个 DSH* 名字）默认不计入，否则扫根目录会刷出几十上百条噪音
    if (-not $hasProg -and -not $IncludeUnknown) { continue }
    $mtime = if ($hasProg) { (Get-Item -LiteralPath $prog).LastWriteTime } else { $d.LastWriteTime }

    $kind = 'unknown'
    $port = ''
    $exe = ''
    $launcher = ''
    $profileDir = ''
    $hasProfile = $false

    # 1) web edge app launcher: programfile\open-*.ps1 containing --app=
    Get-ChildItem -LiteralPath $prog -Filter 'open-*.ps1' -ErrorAction SilentlyContinue | ForEach-Object {
        if ($kind -ne 'unknown') { return }
        $t = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
        if ($t -match '--app=') {
            $kind = 'web-edge'
            $launcher = $_.FullName
            $m = [regex]::Match($t, '(?:127\.0\.0\.1|localhost):(\d{2,5})')
            if ($m.Success) { $port = $m.Groups[1].Value }
            # 独立 profile 才能把同机的多个版本区分开；profile 常写成 $profile 变量，
            # 所以不解析变量值，直接用"版本目录名"做窗口匹配（profile 就挂在这层目录下）
            $pm = [regex]::Match($t, '--user-data-dir=(?:"([^"]+)"|(\S+))')
            if ($pm.Success) {
                $hasProfile = $true
                $profileDir = if ($pm.Groups[1].Success) { $pm.Groups[1].Value } else { $pm.Groups[2].Value }
                # 启动器里常写成变量（--user-data-dir=$profile），显示时标一下即可
                if ($profileDir -match '^\$') { $profileDir = '(脚本变量)' }
            }
        }
    }

    # 2) standalone exe launcher: programfile\run-*.cmd / start-*.cmd with a quoted .exe
    if ($kind -eq 'unknown') {
        $cmds = @()
        $cmds += Get-ChildItem -LiteralPath $prog -Include 'run-*.cmd','start-*.cmd','*.lnk' -File -ErrorAction SilentlyContinue
        $cmds += Get-ChildItem -LiteralPath $d.FullName -Include 'run-*.cmd','start-*.cmd' -File -ErrorAction SilentlyContinue
        foreach ($c in $cmds) {
            if ($c.Extension -eq '.lnk') { continue }
            $t = Get-Content -LiteralPath $c.FullName -Raw -ErrorAction SilentlyContinue
            $m = [regex]::Match($t, '"([^"]+\.exe)"')
            if ($m.Success) {
                $cand = $m.Groups[1].Value
                if ($cand -notmatch 'node\.exe|cmd\.exe|powershell') {
                    $kind = 'electron'; $exe = $cand; $launcher = $c.FullName
                    break
                }
            }
        }
    }

    # 3) bare node server launcher at build root
    if ($kind -eq 'unknown') {
        Get-ChildItem -LiteralPath $d.FullName -Filter 'start-*.cmd' -File -ErrorAction SilentlyContinue | ForEach-Object {
            $t = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
            if ($t -match 'node\.exe' -and $t -match 'bin\.js') { $kind = 'node-server'; $launcher = $_.FullName }
        }
    }

    $iconWork = Join-Path $prog 'icon-work'
    $hasIconWork = Test-Path -LiteralPath $iconWork
    $existingIco = ''
    if ($hasIconWork) {
        $hit = Get-ChildItem -LiteralPath $iconWork -Filter '*taskbar*.ico' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch 'prev' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($hit) { $existingIco = $hit.Name }
    }

    $ver = ''
    $vm = [regex]::Match($d.Name, '(\d+\.\d+[0-9A-Za-z.]*)')
    if ($vm.Success) { $ver = $vm.Groups[1].Value }
    if (-not $ver) {
        $pj = Join-Path $prog 'package.json'
        if (Test-Path -LiteralPath $pj) {
            try { $ver = (Get-Content -LiteralPath $pj -Raw | ConvertFrom-Json).version } catch {}
        }
    }

    switch ($kind) {
        'web-edge' {
            # 有独立 profile 就按"版本目录名"匹配窗口：同机多版本共用默认 profile 时，
            # 这是唯一稳定的写法（profile 路径里带着这个目录名）
            $rx = if ($hasProfile) { [regex]::Escape($d.Name) } elseif ($port) { '127\.0\.0\.1:' + [regex]::Escape($port) } else { '' }
            $suggest = @{ ProcessNames = @('msedge'); ClassName = 'Chrome_WidgetWin_1'; TitleRegex = '__no_title_match__'; CmdLineRegex = $rx }
        }
        'electron' {
            $pn = [System.IO.Path]::GetFileNameWithoutExtension($exe)
            $suggest = @{ ProcessNames = @($pn); ClassName = 'Chrome_WidgetWin_1'; TitleRegex = ''; CmdLineRegex = '' }
        }
        'node-server' { $suggest = @{ ProcessNames = @('msedge', 'chrome'); ClassName = 'Chrome_WidgetWin_1'; TitleRegex = 'DSH|DeepSeek'; CmdLineRegex = '' } }
        default { $suggest = @{ ProcessNames = @('msedge'); ClassName = 'Chrome_WidgetWin_1'; TitleRegex = 'DSH|DeepSeek'; CmdLineRegex = '' } }
    }

    if ($kind -eq 'unknown' -and -not $IncludeUnknown) { continue }

    [void]$result.Add([pscustomobject]@{
            Name        = $d.Name
            Root        = $d.FullName
            ProgramFile = $prog
            Version     = $ver
            Kind        = $kind
            Port        = $port
            ProfileDir  = $profileDir
            ExePath     = $exe
            Launcher    = $launcher
            IconWork    = $iconWork
            HasIconWork = $hasIconWork
            ExistingIco = $existingIco
            MTime       = $mtime.ToString('yyyy-MM-dd HH:mm')
            Suggest     = $suggest
        })
}

$sorted = $result | Sort-Object -Property @{ Expression = { [datetime]::Parse($_.MTime) }; Descending = $true }
$i = 0
$out = foreach ($r in $sorted) { $i++; $r | Add-Member -NotePropertyName Rank -NotePropertyValue $i -PassThru }
ConvertTo-Json -InputObject @($out) -Depth 5