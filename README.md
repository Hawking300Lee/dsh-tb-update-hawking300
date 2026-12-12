# dsh-tb-update-hawking300

**Windows only** · [MIT License](LICENSE)

[中文](#中文) · [English](#english)

![图标预览](assets/preview.png)

## 中文

给 DSH（DeepSeek Harness）换 Windows 任务栏图标的技能包。自带一套成品图标，clone 下来就能直接装；也可以拿任意白底黑形图现场生成 14 帧多尺寸 ICO，备份旧图、装到指定版本、回读校验、任务栏实拍一条龙。

它解决的不是"把 ico 换成 48px"这么简单的问题：**Windows 任务栏要 36px，Chromium 只交 16px，而 HICON 必须由一个长期存活的进程持有**。所以除了生成图标，还有一个常驻进程守着窗口，重启后也能自动恢复。

### 适用环境

- **Windows 10 / 11**（macOS、Linux 上没有等价的 `WM_SETICON` 路径，不支持）
- **Windows PowerShell 5.1**（`powershell.exe`，不要用 pwsh 7）
- 目标窗口是 Edge `--app` 窗口，或 Electron 独立程序
- 修改范围仅 `<程序目录>\programfile\icon-work`，不动程序本体

### 两种用法

| 方式 | 适合 | 做法 |
|---|---|---|
| 用自带成品 | 想马上有图标 | 直接用 `assets/default-icon.ico`（蓝底白鲸，14 帧，图形占边 64%） |
| 现场制作 | 要换颜色、换底图、调留白 | 跑 `Build-IconSet.ps1` 重新生成 |

调用技能时会先弹对话框让你选，不用记参数。会问的是这些：

- **第一轮（3 题）**：目标版本（扫磁盘，最新构建标“推荐”，也可自己给路径）、图标来源（自带成品 / 现场制作）、输出目录（自动编号 / 沿用上次 / 自己指定）
- **第二轮（2 题，仅现场制作）**：颜色、留白；底图想换就在正文里把图拖进来
- **第三轮（1 题，图标做好后）**：仅保留文件 / 替换并验证 / 只替换不验证

装完会顺手把“登录自启”的守护项补上，重启后图标不会掉。

### 安装

放到技能目录，文件夹名即斜杠命令：

```
%USERPROFILE%\.agents\skills\dsh-tb-update-hawking300\
```

### 快速开始

```powershell
$skill = "$env:USERPROFILE\.agents\skills\dsh-tb-update-hawking300"

# A. 用自带成品，直接装（备份 + 起守护 + 校验 + 抓图）
& "$skill\scripts\Install-TaskbarIcon.ps1" -IcoPath "$skill\assets\default-icon.ico" `
    -TargetRoot 'D:\DSH\0.23a4' -CmdLineRegex 'DSH-0\.23a4' -TitleRegex '__no_title_match__' -StayResident

# B. 现场制作（改色 / 改留白）
& "$skill\scripts\Build-IconSet.ps1" -BasePng "$skill\assets\base-1024.png" `
    -OutDir '.\out\icons\01' -ColorHex 0EA5E9 -GlyphScale 0.64 -Prefix 小鲸鱼

# C. 让它扛住重启（登录自启，常驻）
& "$skill\scripts\Install-KeeperAutostart.ps1" -ProgramFile 'D:\DSH\0.23a4\programfile' `
    -Ico 'dsh023-taskbar.ico' -CmdLineRegex 'DSH-0\.23a4' -Label '0.23'
```

### 颜色

预设：蓝 `2563EB`（默认）、青蓝 `0EA5E9`、墨绿 `059669`、紫 `7C3AED`、橙 `EA580C`、近黑 `111827`。

其他颜色直接传十六进制即可，不带 `#`：`-ColorHex D946EF`。生成脚本会把底色铺成圆角方块，图形反白。

### 参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `-ColorHex` | `2563EB` | 底色 |
| `-GlyphScale` | `0.64` | 图形包围盒占边；0.64 留白舒服，0.73 / 0.8 更满 |
| `-Radius` | `0.22` | 圆角（iOS 风格） |
| `-Invert` | `$true` | 底图是白底黑形时保持默认 |
| `-BigSize/-SmallSize` | `48` | 150% 缩放下 48 最锐；36 会被系统上采样变软 |

### 它是怎么生效的

1. Chromium 给窗口设置的图标只有 16px favicon，任务栏一放大就糊。
2. 脚本把 48px（以及 14 个尺寸）的 ICO 读成 HICON，用 `WM_SETICON` 塞给窗口。
3. HICON 的句柄由设置它的进程持有 —— 脚本一退出句柄就失效，图标退回 favicon。所以 `dsh-icon-keeper.ps1` 必须常驻，每 0.8s 重设一次。
4. 重启电脑后没有进程守着，图标就会消失，因此需要 `Install-KeeperAutostart.ps1` 往启动文件夹放一个隐藏快捷方式。

### 已知限制

- **任务栏合并按钮**：Edge 多个 `--app` 窗口共用 AppUserModelID，Windows 默认合并成一个按钮，只显示其中一个窗口的图标。两个版本不可能同时各显示各的图标，除非把任务栏设为"从不合并"。
- **多版本必须各自独立 `--user-data-dir`**：共用 profile 时后开的窗口会被已有浏览器进程接管，那个进程的命令行里没有端口，守护匹配不到。
- 计划任务方式自启需要管理员权限，普通账户会被拒绝访问，所以用启动文件夹。

### 排错

见 `SKILL.md` 末尾的排错对照表：发糊、换完没反应、keeper 秒退、两版互抢、重启丢失。

### License

[MIT](LICENSE) © 2026 dsh-tb-update-hawking300 contributors

---

## English

A skill pack that gives DSH (DeepSeek Harness) a crisp Windows taskbar icon. It ships a ready-made icon you can install as-is, or turns any black-on-white artwork into a 14-frame multi-size ICO — then backs up the old one, installs into the build you pick, reads the result back, and photographs the taskbar.

The problem it solves is not "just swap the ico for a 48px one": **the Windows taskbar asks for 36px, Chromium only hands over a 16px favicon, and an HICON must be held by a process that stays alive.** So besides building the icon, a resident process sits on the window and restores the icon after a reboot.

### Requirements

- **Windows 10 / 11** (macOS and Linux have no equivalent `WM_SETICON` path, unsupported)
- **Windows PowerShell 5.1** (`powershell.exe`, not pwsh 7)
- Target window is either an Edge `--app` window or a standalone Electron app
- Writes only inside `<program dir>\programfile\icon-work`, never touches the program itself

### Two ways to use it

| Mode | Good for | How |
|---|---|---|
| Use the bundled icon | You want an icon right now | Install `assets/default-icon.ico` directly (blue tile, white whale, 14 frames, glyph fills 64% of the edge) |
| Build one on the spot | Changing colour, artwork or padding | Run `Build-IconSet.ps1` to regenerate |

The skill opens dialogs first, so you never have to remember flags:

- **Round 1 (3 questions)**: target build (scanned from disk, newest marked "recommended", or give your own path), icon source (bundled / build), output folder (auto-numbered / reuse last / your own path)
- **Round 2 (2 questions, build mode only)**: colour, padding; drop an image into the chat to replace the base artwork
- **Round 3 (1 question, after the icon exists)**: keep the file only / install and verify / install without verification

Installation also registers the logon autostart entry, so the icon survives a reboot.

### Install

Drop it into your skills directory — the folder name is the slash command:

```
%USERPROFILE%\.agents\skills\dsh-tb-update-hawking300\
```

### Quick start

```powershell
$skill = "$env:USERPROFILE\.agents\skills\dsh-tb-update-hawking300"

# A. Bundled icon, straight install (backup + keeper + readback + capture)
& "$skill\scripts\Install-TaskbarIcon.ps1" -IcoPath "$skill\assets\default-icon.ico" `
    -TargetRoot 'D:\DSH\0.23a4' -CmdLineRegex 'DSH-0\.23a4' -TitleRegex '__no_title_match__' -StayResident

# B. Build one (colour / padding)
& "$skill\scripts\Build-IconSet.ps1" -BasePng "$skill\assets\base-1024.png" `
    -OutDir '.\out\icons\01' -ColorHex 0EA5E9 -GlyphScale 0.64 -Prefix whale

# C. Survive a reboot (logon autostart, resident)
& "$skill\scripts\Install-KeeperAutostart.ps1" -ProgramFile 'D:\DSH\0.23a4\programfile' `
    -Ico 'dsh023-taskbar.ico' -CmdLineRegex 'DSH-0\.23a4' -Label '0.23'
```

### Colours

Presets: blue `2563EB` (default), cyan-blue `0EA5E9`, teal `059669`, purple `7C3AED`, orange `EA580C`, near-black `111827`.

Any other colour is just a hex value without `#`: `-ColorHex D946EF`. The builder paints the tile as a rounded square and inverts the glyph to white.

### Parameters

| Parameter | Default | Notes |
|---|---|---|
| `-ColorHex` | `2563EB` | Tile colour |
| `-GlyphScale` | `0.64` | Glyph bounding box as a share of the edge; 0.64 breathes, 0.73 / 0.8 are fuller |
| `-Radius` | `0.22` | Corner radius (iOS-like) |
| `-Invert` | `$true` | Keep the default when the source is black-on-white |
| `-BigSize/-SmallSize` | `48` | At 150% scaling 48 is sharpest; 36 gets upsampled and goes soft |

### How it takes effect

1. Chromium only sets a 16px favicon on the window, which blurs as soon as the taskbar scales it.
2. The script loads the 48px ICO (plus 14 other sizes) as an HICON and pushes it to the window with `WM_SETICON`.
3. The handle is owned by whichever process set it — the script exits, the handle dies, the icon falls back to the favicon. That is why `dsh-icon-keeper.ps1` stays resident and re-applies every 0.8s.
4. After a reboot nothing holds the handle, so `Install-KeeperAutostart.ps1` drops a hidden shortcut into the Startup folder.

### Known limitations

- **Taskbar button grouping**: several Edge `--app` windows share an AppUserModelID, and Windows merges them into one button showing a single window's icon. Two builds cannot each show their own icon unless you set the taskbar to "never combine".
- **Each build needs its own `--user-data-dir`**: with a shared profile the second window is taken over by the existing browser process, whose command line carries no port, so the keeper can never match it.
- Autostart via Scheduled Tasks needs admin rights and is refused for normal accounts, hence the Startup folder.

### Troubleshooting

See the table at the end of `SKILL.md`: blurry icon, install looks like a no-op, keeper exits immediately, two builds fighting over one window, icon lost after reboot.

### License

[MIT](LICENSE) © 2026 dsh-tb-update-hawking300 contributors
