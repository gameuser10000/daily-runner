# 一键日常（DailyRunner）

四游戏全自动日常串跑的桌面软件 + 核心脚本。原本开发于 `C:\Users\25034\WorkBuddy AI\2026-10-23-22-57-02\一键日常`，2026-12-28 该目录被一次 C 盘清理误删，本仓库是逐字节还原后的副本，并已迁出 C 盘到 `E:\一键日常`。

| 浅色 | 深色 |
| --- | --- |
| ![light](docs/截图/浅色主题.png) | ![dark](docs/截图/深色主题.png) |

## 运行流程

默认顺序：**绝区零 → 异环 → 白银之城 → 崩铁**（鸣潮 2026-12-15 起按操作者要求停用，代码与入口保留）。

- 每个游戏跑完会自动关游戏、关助手，再进下一个。
- 当天已成功的游戏自动跳过；每日任务按早上 4:00 划分周期，凌晨 4 点前完成的算上一周期。
- 无视记录强制重跑：`-Force`。

## 目录结构

| 路径 | 说明 |
| --- | --- |
| `run-daily.ps1` | 核心编排脚本（约 2140 行），全部阶段逻辑都在这里 |
| `app\一键日常.exe` | WPF 桌面程序（.NET 7 单文件），封装 `run-daily.ps1`，带 UAC 提权清单 |
| `app\daily-runner-config.json` | 程序本机配置（`ScriptPath` 等，已在 `.gitignore` 中） |
| `gui\` | 桌面程序源码（WPF，Telegram 液态玻璃 UI），可重新构建 |
| `click-start-one-dragon.py` | 绝区零：识别并点 OneDragon 面板的「启动一条龙」，带补点看门狗 |
| `click-run-task.py` | 鸣潮：点 ok-ww 界面的「运行任务」按钮 |
| `click-login-connect.py` | 鸣潮：点登录界面「✧ 点击连接 ✧」，并支持 `--dismiss-popup` 消月卡弹窗 |
| `detect-wuwa-state.py` | 鸣潮：纯画面判定 游戏内 / 加载中 / 崩溃（封禁检测已按要求移除），支持 `--watch` 常驻监视 |
| `close-wuwa.ps1` / `test-wuwa-start.ps1` | 鸣潮：精确关闭相关进程 / 单独测试启动链路 |
| `login-connect-tpl.png` | 「点击连接」模板图（1920×1080 登录截图底部裁剪） |
| `使用说明.txt` | 完整使用说明与逐日改动记录，先读这个 |
| `logs\` | 运行日志与当日完成标记 `done-YYYYMMDD.txt`（运行期生成） |

## 用法

```powershell
# 桌面：双击「一键日常」快捷方式（会走 UAC 提权）
# 命令行（需管理员，游戏进程是提权起的）
powershell -NoProfile -ExecutionPolicy Bypass -File E:\一键日常\run-daily.ps1 -SelfTest
powershell -NoProfile -ExecutionPolicy Bypass -File E:\一键日常\run-daily.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File E:\一键日常\run-daily.ps1 -SkipNte -SkipSp -SkipWuwa -SkipSRC   # 只跑绝区零
powershell -NoProfile -ExecutionPolicy Bypass -File E:\一键日常\run-daily.ps1 -WithWuwa                            # 临时补跑鸣潮
```

## 依赖的外部安装位置

脚本里写死的是本机路径，换机器需要改 `run-daily.ps1` 的 `$CFG`：

- 绝区零一条龙：`D:\ZZZ-OneDragon\OneDragon-Launcher.exe`（旧版 `D:\ZZZ-OD\OneDragon-RuntimeLauncher.exe`，脚本已自动探测两者）
- 鸣潮 ok-ww：`D:\APP\ok-ww`（用其内嵌 Python 跑点击/识图脚本）
- 异环 ok-nte、白银之城 ok-sp：`D:\APP\ok-nte`、`C:\Users\25034\AppData\Local\ok-sp-http-update`
- 崩铁 StarRailCopilot：`C:\Users\25034\Desktop\StarRailCopilot`
- MuMu 模拟器：`D:\Program Files\Netease\MuMu`

## 重新构建桌面程序

最省事的方式是仓库根目录的一键脚本（会先清 `obj/bin` 避免清单缓存，构建完自动校验内嵌清单）：

```powershell
cd E:\一键日常
.\build.ps1              # 正式版 -> app\一键日常.exe（requireAdministrator）
.\build.ps1 -Preview     # 预览版 -> tmp-ui\（asInvoker，双击不弹 UAC，用来看界面）
.\build.ps1 -SelfContained   # 免装 .NET 运行时的版本
```

手动构建：

```powershell
cd E:\一键日常\gui
# 正式版：清单为 requireAdministrator，双击会走 UAC
# 注意显式带上 -p:ApplicationManifest，否则切过测试清单后 obj/ 里的缓存会让正式版
# 也带上 asInvoker（那样就关不掉提权运行的游戏进程）
dotnet publish -c Release -r win-x64 --self-contained false -p:PublishSingleFile=true `
  -p:ApplicationManifest=app.manifest -o ..\app

# 只想看界面、不想每次弹 UAC：用随仓库带的 asInvoker 测试清单
dotnet publish -c Release -r win-x64 --self-contained false -p:PublishSingleFile=true `
  -p:ApplicationManifest=test.manifest -o ..\..\tmp-ui
```

## CI

`.github/workflows/build.yml`：每次 push / PR 在 `windows-latest` 上构建依赖框架版单文件 exe，
并校验内嵌清单确实是 `requireAdministrator`（清单被缓存改错是最容易踩的坑），产物以 artifact 形式提供；
打 `v*` 标签时额外产出免运行时的自包含版。同时有一个 lint 任务对所有 `.ps1` / `.py` 做语法检查。

## 界面说明

- 左侧是串跑列表，每张卡片一个游戏：开关决定是否加入本次串跑，「单跑」只跑这一个；
  徽章会显示 `待执行 / 运行中 / 今日已完成 (时间) / 已停用`。
- 顶部进度条统计当前周期（每日 04:00 刷新）已完成的阶段数。
- 三个选项胶囊对应脚本参数：`强制重跑 (-Force)`、`成功后自动关闭 (-AutoClose)`、`打开后自动开始`。
- 当前正在跑的阶段卡片会亮起主题色边框。
- 玻璃效果用 Windows 11 的 DWM 系统背景（Acrylic，22H2+；否则退到 Mica，再否则自绘渐变），
  叠上缓慢流动的彩色光斑与颗粒噪点，实现「液态玻璃」质感；Windows 10 也能正常显示。

需要 .NET 7 SDK（`dotnet --list-sdks` 里有 `7.0.x`）。

## 还原说明（2026-12-29）

原目录 `C:\Users\25034\WorkBuddy AI` 只是指向 `D:\Relocated\WorkBuddy AI` 的目录联接；一次 C 盘空间清理脚本对该联接执行了 `robocopy /MIR` + `Remove-Item -Recurse -Force`，把 D 盘上的真实内容清空了。

还原依据是各工具留下的编辑历史与快照，按时间顺序回放补丁：

- `run-daily.ps1` → 104,402 字节，与原文件逐字节一致
- `使用说明.txt` 28,018 / `detect-wuwa-state.py` 19,798 / `click-login-connect.py` 9,449 / `click-start-one-dragon.py` 8,848 / `click-run-task.py` 9,120 / `close-wuwa.ps1` 3,509 / `test-wuwa-start.ps1` 14,602 → 全部字节数吻合
- `login-connect-tpl.png` → 按原始裁剪参数从留存截图重新生成，22,692 字节
- `app\一键日常.exe` → 使用留存的 2026-12-25 构建产物（263,741 字节）
- 还原版 exe 已在后续提交中被重做的液态玻璃 UI 版本取代，旧版仍保存在 git 历史里

## 还原后新增的改动

- **界面重做**：WPF 桌面程序改成 Telegram 风格的液态玻璃 UI（Mica/Acrylic 系统背景 + 流动光斑 +
  颗粒噪点 + 玻璃卡片 + 渐变开关），浅色 / 深色两套主题，功能与参数与旧版完全一致。
- **OneDragon 路径自动探测**：一条龙已从 `D:\ZZZ-OD\OneDragon-RuntimeLauncher.exe`
  迁到 `D:\ZZZ-OneDragon\OneDragon-Launcher.exe`，脚本会按候选路径自动选中实际存在的那个。
- **模板图读取修复**：`cv2.imread` 读不了含中文的路径，改为 `np.fromfile` + `cv2.imdecode`，
  否则「点击连接」模板匹配会静默失效。

`-SelfTest` 已通过（除 OneDragon 迁移后需自动探测的路径外，全部检查项 OK）。

## 开发日志

`docs\开发日志\` 是从原工作区 `.workbuddy-ai\memory\` 一并还原的逐日改动记录（2026-10-23 ~ 2026-12-15），
记录了每个阶段为什么这么改（例如鸣潮为何停用、封禁检测为何移除、OneDragon 补点看门狗的由来）。
