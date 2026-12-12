---
name: dsh-tb-update-hawking300
description: 【Windows only】把自带成品图标或现场生成的图片做成 DSH（DeepSeek Harness）在 Windows 任务栏上的清晰图标，支持蓝/青蓝/墨绿/紫/橙/近黑预设色与任意自定义十六进制色。当用户输入 /dsh-tb-update-hawking300，或要求更换、修复 DSH 任务栏图标，抱怨图标发糊、说"图标只有 16px"，或要为 DSH 某个版本做任务栏图标时使用。
---

# DSH 任务栏图标更新

把一张图片做成"圆角方块 + 单色底 + 白色图形"的多尺寸 Windows ICO，并把它装成某个 DSH（DeepSeek Harness）版本在任务栏上的图标。一条命令走完"选图标 → 生成或直接用 → 交付 → 由用户决定是否换上"。默认只生成，不动系统。

> **Windows only.** 只用 Windows 10/11 + Windows PowerShell 5.1（`powershell.exe`，不要用 pwsh 7，部分 COM/WMI 行为不同），依赖 Win32 `WM_SETICON`、`PrintWindow` 与 Edge/Chromium 窗口，macOS 和 Linux 上没有等价做法。
>
> License: MIT（见 `LICENSE`）。目标窗口可以是 Electron 独立程序，也可以是 Edge `--app` 窗口。

## 仓库内容

```
SKILL.md                          本文
LICENSE                           MIT
README.md                         仓库首页
assets/default-icon.ico           成品图标：蓝底白鲸，14 帧，图形占边 64%
assets/preview.png                该图标的尺寸预览
assets/base-1024.png              现场制作用的底图（白底黑鲸）
scripts/Find-DshTargets.ps1       扫描已安装的 DSH 版本
scripts/Build-IconSet.ps1         底图 → 14 帧 ICO + PNG + 预览
scripts/Install-TaskbarIcon.ps1   备份、覆盖、起 keeper、回读校验、抓任务栏
scripts/Install-KeeperAutostart.ps1  登录自启守护（重启后图标不丢）
scripts/dsh-icon-keeper.ps1       常驻进程，持有 HICON 并周期重设
scripts/run-keeper.cmd            给"用户自己点"的隐藏包装（agent 不要直接用）
scripts/Capture-Taskbar.ps1       单独抓任务栏
```

## 默认参数

| 参数 | 默认 |
|---|---|
| 图标来源 | **自带成品**（`assets/default-icon.ico`）优先；要改样式才走现场制作 |
| 底图 | `<skill>\assets\base-1024.png`（也可换任意白底黑形图） |
| 主色 | `#2563EB`（蓝底白图，`-Invert $true`）；预设见第 0 步，也支持自定义 `#RRGGBB` |
| 圆角 | 0.22（iOS 风格） |
| 留白 | `-GlyphScale 0.64`（图形包围盒占边 64%，鲸鱼四周留白舒服；要更满用 0.73 / 0.8） |
| 尺寸 | 16/20/24/32/36/40/44/48/60/64/72/96/128/256 共 14 帧 |
| 输出 | `<产出根>\whale-taskbar-icons\<NN>`，`NN` 自动取下一个空位；产出根默认 `<当前目录>\out\whale-icons`，用户有固定规矩就用他的根 |
| 任务栏尺寸 | `-BigSize 48 -SmallSize 48` |

## 流程

### 0. 找目标

先扫磁盘把候选准备好，再去问用户；不要先问再找。

```powershell
& "<skill>\scripts\Find-DshTargets.ps1" -Root 'D:\AI' | ConvertFrom-Json
```

按目录写入时间倒序返回候选（`Rank=1` 即最新构建），每项含 `Kind`、`Version`、`Port`、`ProfileDir`、`IcoName`、`Suggest`。认不出的目录默认不返回（要看得加 `-IncludeUnknown`），`-Root` 不传时扫当前目录。

- `web-edge`：Edge `--app` 窗口（如 0.23a4，端口 3200）→ 可设图标
- `electron`：独立 exe（如 0.22 桌面版 `DeepSeek Harness.exe`）→ 可设图标
- `node-server`：只有 node 服务，任务栏属于浏览器标签 → 说明限制后交给用户决定

`Suggest.CmdLineRegex` 是给 keeper 用的窗口匹配串：启动器里有独立 `--user-data-dir` 时给的是版本目录名（如 `DSH\-0\.23a4`），否则退回端口（如 `127\.0\.0\.1:3200`）。

**扫描根不要只扫当前目录**。DSH 常装在 `D:\AI\`、`D:\DSH\` 这类自定目录，只扫 `.` 会一个候选都找不到。按 `D:\AI` → `D:\DSH` → 当前目录依次试，用第一个有结果的；用户直接报了文件夹就跳过扫描，用他给的路径。

### 1. 第一个对话框：目标、来源、去哪（3 题）

用 `interaction_ask` 一次问 3 题：

1. **目标版本** —— 扫描结果前 3 个，`Rank=1` 标"推荐（最新构建）"；单题最多 4 个选项，所以第 4 项固定是 **"我给你路径"**，选它就在正文追问目录
2. **图标来源** —— `用自带成品`（蓝底白鲸 64%，推荐）、`现场制作`（可换色、换底图、调留白）
3. **输出目录** —— `自动编号（推荐）`、`沿用上次目录`、`我指定路径`

输出目录的默认规则：`<产出根>\whale-taskbar-icons\<NN>`，`NN` 取该根下下一个空位（从 `01` 递增，保留历史版本）。产出根默认 `<当前目录>\out\whale-icons`；用户有固定规矩（例如统一放某个项目的 `DB-project\<任务名>` 下）就以那个根为准，别每次另起。

### 2. 第二个对话框：只有"现场制作"才问（2 题）

1. **颜色** —— 预设一屏放不下，按钮给 `蓝（默认）`、`墨绿`、`紫`、`自定义`；**青蓝 `0EA5E9`、橙 `EA580C`、近黑 `111827`** 写在正文提示里，用户直接说色名或色值即可
2. **留白** —— `64%（推荐）`、`73% 更满`、`80% 满框`

颜色预设对照（正文提示用）：

| 名称 | 色值 |
|---|---|
| 蓝（默认） | `2563EB` |
| 青蓝 | `0EA5E9` |
| 墨绿 | `059669` |
| 紫 | `7C3AED` |
| 橙 | `EA580C` |
| 近黑 | `111827` |
| 自定义 | 用户在正文里给 `#RRGGBB` |

**自定义颜色不能在选项里手填**：用户选"自定义"后，在正文追问十六进制（如 `#D946EF`），拿到再传 `-ColorHex D946EF`（不带 `#`）。说不出具体值时给 3 个候选让他挑。

**底图不占选项**（对话框放不了"上传图片"）：正文补一句"要换底图就把图拖进来"，用户给了图再用 `-BasePng <他的图>`。

选"用自带成品"就跳过第 3、4 步，直接进第 5 步安装。

### 3. 生成（仅"现场制作"时执行）

```powershell
$out = "D:\work\icons\09"   # 编号取下一个空位
& "<skill>\scripts\Build-IconSet.ps1" -BasePng "<skill>\assets\base-1024.png" -OutDir $out -ColorHex 2563EB -GlyphScale 0.64 -Prefix 小鲸鱼
```

脚本自动做：归一化源图（裁到墨迹外框、白底黑形）→ 逐尺寸渲染（8 倍超采样 + 盒式平均，≤20px 硬二值化）→ 每尺寸 PNG/ICO → 合并 `小鲸鱼-全尺寸.ico` → `_preview.png` → 校验帧长度。输出行里读 `OUT_MERGED / FRAMES / SIZE_KB / BADFRAMES`，`BADFRAMES` 必须为 0，否则报错停下。

### 4. 交付 + 替换对话框（1 题）

`_preview.png` 用 RichMediaCard 给图；ICO 走 `present_files`。然后 `interaction_ask` 只问一件事：

1. 仅保留文件，先不替换（默认）
2. 替换到任务栏并验证
3. 只替换，不抓图验证

选 1 就停，明确告诉用户目录路径和"以后说一声就能换上"。用自带成品时这是第二个对话框，现场制作时是第三个——总共不超过三个，不要再多问。

### 5. 安装

选"用自带成品"时，`-IcoPath` 直接指向 `<skill>\assets\default-icon.ico`，不用先生成；选"现场制作"就用第 3 步的 `$out\小鲸鱼-全尺寸.ico`。

```powershell
& "<skill>\scripts\Install-TaskbarIcon.ps1" -IcoPath "$out\小鲸鱼-全尺寸.ico" -TargetRoot 'D:\DSH\0.23a4' `
    -BigSize 48 -SmallSize 48 -ProcessNames msedge -ClassName 'Chrome_WidgetWin_1' `
    -CmdLineRegex 'DSH-0\.23a4' -TitleRegex '__no_title_match__' -ColorHex 2563EB -StayResident
```

脚本：建 `programfile\icon-work` → 铺 keeper → 备份旧 ICO（`.prev-<时间戳>.ico`）→ 覆盖 → **杀掉旧 keeper** → 隐藏启动新 keeper 并断言进程活着 → 读 `keeper.log` → `WM_GETICON` 回读尺寸 → 抓任务栏。

匹配窗口有两种写法，优先第一种：

- **按 profile 目录**（推荐）：Edge `--app --user-data-dir=<版本目录>` 启动时，用 `-CmdLineRegex 'DSH-0\.23a4'` 这类版本目录片段。多个版本共用默认 profile 时只有这种写法可靠。
- **按端口**：窗口由带端口 URL 的进程托管时（例如 `--app=http://127.0.0.1:3200/` 且没有独立 profile），用 `-CmdLineRegex '127\.0\.0\.1:3200'`。

`electron` 目标改传 `-ProcessNames "DeepSeek Harness" -TitleRegex '' -CmdLineRegex ''`。

**必须用这个脚本起 keeper，不要在 agent shell 里调 `run-keeper.cmd`**：cmd 里的 `start` 拉起的子进程会随父进程被回收，keeper 起来就死、日志里什么都不留。`run-keeper.cmd` 只给用户点快捷方式时用（`open-*.ps1` 里调它没问题）。

**一台机器上装了多个 DSH 时**，keeper 一律传 `-TitleRegex '' -CmdLineRegex '<端口>'`：各版本窗口标题都叫 `DeepSeek Harness`，只靠标题会串版，两个 keeper 每 500ms 互相覆盖，任务栏图标会闪。抓图也要传同色 `-ColorHex`，否则按默认蓝色定位不到青蓝/深蓝版本。

**装完一定要补自启，否则用户重启电脑后图标全都退回默认**（keeper 是启动器拉起的，重启后没有任何进程持有 HICON）。这一步不用问用户，装完直接做：

```powershell
& "<skill>\scripts\Install-KeeperAutostart.ps1" -ProgramFile 'D:\DSH\0.23a4\programfile' -Ico 'dsh023-taskbar.ico' -CmdLineRegex 'DSH-0\.23a4' -Label '0.23'
```

它往"启动"文件夹放一个隐藏快捷方式，登录即常驻（`-PollMs 2500`）。不要用 `Register-ScheduledTask`：写 `\` 根目录需要管理员，普通账户直接"拒绝访问"。自启项比启动器更可靠，因为启动器只在你点快捷方式时才生效。

### 6. 判读与交付

- `WindowIconPx` 应等于 `BigSize`；为 0 说明窗口没运行 → keeper 在等（5 分钟），让用户启动后再看，或重跑安装脚本
- `Capture.Found` 为 false 说明任务栏里没匹配到主色，用 `-Prefix` 换个裁剪或直接看图判读
- 把 `taskbar-shot-bar-x2.png` 和 `taskbar-shot-icon-x8.png` 用 RichMediaCard 交付
- `Hints` 非空 → 说明该版本启动脚本里 keeper 的 `-BigSize` 与本次不一致，用 Edit 改成 48（只改数字，别改别的）

## 硬性约束

1. **任务栏要 48px**：150% 缩放下 40px 高的任务栏按约 44px 取图，给 36 会被放大变软，给 48 是缩小变锐。100%/125%/150%/200% 对应 24/30/36/48，但实践以 48 最稳。
2. **一切 .ps1 存 UTF-8 with BOM**：Windows PowerShell 5.1 会把无 BOM 文件按 GBK 解析，中文注释直接语法崩溃。改完脚本必须 `[System.Text.UTF8Encoding]::new($true)` 重写。
3. **keeper 的 `$WM_SETICON / $ICON_BIG / $ICON_SMALL` 必须显式定义**：未定义会变成 0，等于发"消息 0"，静默无效。
4. **HICON 必须由常驻进程持有**：一次性脚本设完就退出 → 句柄失效 → 退回 16px favicon。所以 keeper 必须常驻并周期性重设。
5. **单实例用 pid 文件**，不要用 Mutex（替换时旧实例句柄释放延迟会挡掉新实例）。
6. **抓任务栏用 `PrintWindow(Shell_TrayWnd)`**，任务栏自动隐藏时屏幕截图抓不到。
7. **合并 ICO 时先取 `[int]$f.Data.Length` 再写**，不要内联 `[int]$datas[$i].Length`（强制转换优先级会把长度写成 1，帧全坏）。
8. 只碰 `<DSH>\programfile\icon-work`，**不修改程序本体**；覆盖前必须备份。
9. 多版本共存时**按 `--user-data-dir` 的版本目录匹配窗口**（`-CmdLineRegex 'DSH-0\.23a4'`）；没有独立 profile 时才退回按端口匹配，不要用标题判断。
10. **不要用 `Start-Process -ArgumentList` 传空字符串**：Windows PowerShell 5.1 会直接报 “参数为 Null 或空”。要么给哨兵值 `__no_title_match__`，要么拼一整条命令行交给 WMI `Win32_Process.Create`。
11. **起 keeper、起 Edge 窗口都用 WMI 创建**（`Invoke-CimMethod -ClassName Win32_Process -MethodName Create`）。`Start-Process` / `cmd start` 出来的子进程待在 agent shell 的作业对象里，命令一结束就被回收，表现为“脚本说启动成功、日志里一行都没有”。
12. **每个版本必须有独立的 `--user-data-dir`**。共用 profile 时第二个 `--app` 会被已有浏览器进程接管，那个进程命令行里没有端口 URL，keeper 永远匹配不到 → 图标一直不换。
13. 任务栏默认“合并按钮”，同一 Edge 的多个应用窗口并成一个按钮，只显示其中一个窗口的图标。验证时先单独留下目标窗口再抓图，否则会误判成“没替换”。
14. **桌面快捷方式可能还指着旧启动器**。改完 `open-0X.ps1` 后要检查 `.lnk` 的 `TargetPath`；最省事的做法是把旧脚本改成一行委托（`& (Join-Path $PSScriptRoot 'open-03.ps1'); exit $LASTEXITCODE`），这样指错的历史快捷方式也能自愈。旧脚本先备份成 `.bak-<日期>`。
15. **keeper 进程状态不等于图标已生效**：拿 `WM_GETICON(ICON_BIG)` 回读每个窗口的图标尺寸和主色（取 `(0.5W, 0.18H)` 这个点，落在圆角瓦片上而不是鲸鱼身上），比看进程列表可靠。另注：在 `EnumWindows` 回调脚本块里直接用字符串输出会被静默吃掉（返回值要转 bool），要收集到 `ArrayList` 里再打印。
16. **换图前必须先杀掉旧 keeper**：它启动时把 ICO 读进内存并持有 HICON，文件换了不会重读，窗口会一直显示旧图——现象是“换完没反应”，而文件时间戳明明是新的。`Install-TaskbarIcon.ps1` 已内置这一步（kill → 等 900ms → 起新 → 断言进程活着）。另外 `-PollMs` 在命令行里只能出现一次，出现两次 `powershell.exe` 会因参数重复当场退出。
17. **判断图标新旧别只看颜色**：两个版本可能同色。量“白色墨迹包围盒占画面比例”，256px 帧上 GlyphScale 与占边比近似 1:1；48px 帧因为有抗锯齿，读数会比标称值高 6~7 个百分点（64% 会量成 70.8%），这是正常的。

## 回滚

用安装脚本把备份原样装回去最简单（它会自己重启 keeper）：

```powershell
& "<skill>\scripts\Install-TaskbarIcon.ps1" -IcoPath "<icon-work>\<原名>.prev-<时间戳>.ico" `
    -TargetRoot 'D:\DSH\0.23a4' -CmdLineRegex 'DSH-0\.23a4' -TitleRegex '__no_title_match__' -StayResident
```

任务栏仍显示旧图 → keeper 没重读图标，看 `keeper.log` 最后几行：没有新的"启动 keeper"行，说明新进程起不来（参数重复或路径引号没转义）。

## 排错对照表

| 症状 | 最可能的原因 | 处理 |
|---|---|---|
| 图标发糊、边缘有锯齿感 | 给的帧太小（16/32）被系统放大 | 改 48px，`-BigSize 48 -SmallSize 48` |
| 换完没反应，文件时间戳却是新的 | 旧 keeper 把 ICO 读进内存了 | 杀 keeper 再装，`Install-TaskbarIcon.ps1` 已内置 |
| 日志里连"启动 keeper"都没有 | `-PollMs` 重复 / 空参数 / 路径引号 | 看进程是否秒退，改成单次参数 + WMI 启动 |
| 两个版本图标互相覆盖 | 共用 Edge profile，两个 keeper 抢同一窗口 | 每个版本独立 `--user-data-dir`，keeper 按目录匹配 |
| 任务栏只有一个鲸鱼按钮 | Windows 默认合并同 App 按钮 | 属预期；要分开就把任务栏设为"从不合并" |
| 重启电脑后图标全没了 | 没有进程守护 | 跑 `Install-KeeperAutostart.ps1` 放进启动文件夹 |
| 窗口图标尺寸读到 0 | 窗口没开或不是该进程的窗口 | 先把窗口打开，再让 keeper 轮询生效 |