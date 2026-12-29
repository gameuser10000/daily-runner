#Requires -Version 5.1
<#
    一键日常 —— 四游戏全自动串跑

      1. 绝区零  OneDragon        一条龙    -> 开面板点「启动一条龙」，完成后关游戏关软件
      2. 异环    ok-nte           日常任务  -> 完成后关游戏关软件
      3. 鸣潮    ok-ww            每日任务  -> 先启动游戏本体，再启动脚本点「运行任务」
      4. 崩铁    StarRailCopilot  每日任务  -> 启动后保持运行，不关闭

      2026-12-15 按操作者要求关闭鸣潮（$EnableWuwa = $false），并移除封禁弹窗检测，
      默认三段：绝区零 -> 异环 -> 崩铁。
      鸣潮代码与独立测试入口保留，想临时跑一次加 -WithWuwa，
      想长期恢复把 $EnableWuwa 改回 $true（恢复后也不再做封禁检测）。
      绝区零 2026-12-09 已恢复，仍默认运行。

    当天已经成功跑过的游戏会自动跳过，直接接着跑下一个。
    注意：游戏每日任务每天早上 4:00 刷新，所以"当天"以 4:00 为界划分"任务周期"，
          凌晨 4 点前做完的算上一个周期，4 点刷新后不会被当成"今天已完成"跳过。
    想无视记录强制重跑：加 -Force，或双击「强制重跑.bat」。

    用法：双击同目录的「一键日常.bat」（会自动申请管理员权限）。
          桌面 bat 会带 -AutoClose：全部成功后窗口自动关闭；
          有阶段失败时保留窗口，方便看报错。手动命令行调试默认仍保留窗口。
#>
[CmdletBinding()]
param(
    [int]$WuwaTimeoutMin = 40,
    [int]$NteTimeoutMin  = 40,
    [int]$SpTimeoutMin   = 40,
    [int]$ZzzTimeoutMin  = 150,
    [switch]$SkipWuwa,
    [switch]$SkipNte,
    [switch]$SkipSp,
    [switch]$SkipZZZ,
    [switch]$SkipSRC,
    [switch]$WithNte,
    [switch]$WithSp,
    [switch]$WithWuwa,
    [switch]$WithZZZ,
    [switch]$Force,
    [switch]$ClearToday,
    [switch]$SelfTest,
    [switch]$AutoClose
)

# ==================== 临时开关：绝区零 / 鸣潮 / 异环 / 白银之城 ====================
# 绝区零：2026-12-09 起恢复默认运行；想临时跳过用 -SkipZZZ。
# 鸣潮：2026-12-15 起按操作者要求关闭（$EnableWuwa = $false），一键日常不再跑；
#       想临时跑一次用 -WithWuwa，想长期恢复把 $EnableWuwa 改成 $true。
# 异环：想临时跳过用 -SkipNte，  想永久停用把 $EnableNte  改成 $false。
# 白银之城：2026-12-22 加入一键日常（ok-sp）；想临时跳过用 -SkipSp。
# -SkipXX 优先级最高，传了就一定不跑。
$EnableZZZ    = $true
$RunZzzStage  = (($EnableZZZ -or $WithZZZ) -and (-not $SkipZZZ))
$EnableWuwa   = $false
$RunWuwaStage = (($EnableWuwa -or $WithWuwa) -and (-not $SkipWuwa))
$EnableNte    = $true
$RunNteStage  = (($EnableNte -or $WithNte) -and (-not $SkipNte))
$EnableSp     = $true
$RunSpStage   = (($EnableSp -or $WithSp) -and (-not $SkipSp))

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

# ============================ 路径配置 ============================
$Root = $PSScriptRoot
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Definition }
$LogDir = Join-Path $Root 'logs'
if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
$RunLog = Join-Path $LogDir ('run-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

$CFG = @{
    # ---------------- 1. 鸣潮 ok-ww ----------------
    WuwaExe     = 'D:\APP\ok-ww\ok-ww.exe'
    WuwaPython  = 'D:\APP\ok-ww\data\apps\ok-ww\python\pythonw.exe'
    WuwaWorkDir = 'D:\APP\ok-ww\data\apps\ok-ww\working'
    WuwaLogDir  = 'D:\APP\ok-ww\data\apps\ok-ww\working\logs'
    WuwaBase    = 'D:\APP\ok-ww'
    WuwaGame     = 'Client-Win64-Shipping'
    WuwaGameExe  = 'D:\Wuthering Waves\Wuthering Waves Game\Client\Binaries\Win64\Client-Win64-Shipping.exe'
    # 关键：kuro 校验，裸启 Client-Win64-Shipping.exe 会报 "Use launcher to start game!" 崩溃。
    # 必须带画质包参数（ok-ww 官方 game_launcher.py 的做法：get_game_launch_arguments()）。
    # 本机启动器配置 kr_game_cache\platform_ui_state.bin 里 bundleName=HD，所以这里用 -krqlv=hd。
    WuwaGameArgs = '-krqlv=hd'
    WuwaLauncher = 'Wuthering Waves'   # 库洛启动器，卡死后也会残留，一并清掉
    WuwaTask     = 1         # 旧写法：1 = 每日任务，仅作兜底（3.8.0 起有 bug）
    # ok-ww 3.8.0 起 -t 传数字下标会被 pending-task 机制丢掉，日志出现
    # "DailyTask ... was cancelled while the game was starting"，任务永远不启动、
    # -e 的完成后退出也一起失效。改传任务类名（字符串）即可走正常分支。
    WuwaTaskName = 'src.task.DailyTask.DailyTask'
    WuwaClickPython = 'D:\APP\ok-ww\data\apps\ok-ww\python\python.exe'  # 带控制台，能回收 JSON 输出
    WuwaClickHelper = (Join-Path $Root 'click-run-task.py')              # 看门狗：真去点界面「运行任务」按钮
    # 画面检测：开 okww 前先确认游戏已完全进入（封禁检测已按要求移除，只留崩溃识别）
    WuwaStatePython = 'D:\APP\ok-ww\data\apps\ok-ww\python\python.exe'
    WuwaStateHelper = (Join-Path $Root 'detect-wuwa-state.py')
    # 登录界面「点击连接」：鸣潮启动后停在登录页，须点一下才进游戏（2026-12-13）
    WuwaLoginHelper = (Join-Path $Root 'click-login-connect.py')
    WuwaLoginClickGapSec = 8    # 登录页点击节流：两次点击最少间隔秒数
    WuwaInGameChecks = 2        # 连续 N 次判为"游戏画面"才开 okww（单进程常驻监视，间隔 2 秒）
    WuwaGameWaitMin  = 8        # 游戏起来后最多等这么久确认进入游戏（兼容更新后编译着色器），超时按未进入处理

    # ---------------- 2. 异环 ok-nte ----------------
    NteExe      = 'C:\Users\25034\AppData\Local\ok-nte\ok-nte.exe'
    NtePython   = 'C:\Users\25034\AppData\Local\ok-nte\data\apps\ok-nte\python\pythonw.exe'
    NteWorkDir  = 'C:\Users\25034\AppData\Local\ok-nte\data\apps\ok-nte\working'
    NteLogDir   = 'C:\Users\25034\AppData\Local\ok-nte\data\apps\ok-nte\working\logs'
    NteBase     = 'C:\Users\25034\AppData\Local\ok-nte'
    NteGame     = 'HTGame'
    NteLauncher = @('NTEGame', 'NTEGlobalGame', 'NTETWGame')
    NteTask     = 2          # 2 = 日常任务

    # ---------------- 2.5 白银之城 ok-sp ----------------
    SpExe         = 'C:\Users\25034\AppData\Local\ok-sp-http-update\ok-sp.exe'
    SpPython      = 'C:\Users\25034\AppData\Local\ok-sp-http-update\data\apps\ok-sp\python\pythonw.exe'
    SpWorkDir     = 'C:\Users\25034\AppData\Local\ok-sp-http-update\data\apps\ok-sp\working'
    SpScript      = 'C:\Users\25034\AppData\Local\ok-sp-http-update\data\apps\ok-sp\working\app.py'
    SpAppJson     = 'C:\Users\25034\AppData\Local\ok-sp-http-update\data\apps\ok-sp\app.json'
    SpConfig      = 'C:\Users\25034\AppData\Local\ok-sp-http-update\data\apps\ok-sp\working\settings-standard.json'
    SpLogFile     = 'C:\Users\25034\AppData\Local\ok-sp-http-update\data\apps\ok-sp\working\runtime\assistant.log'
    SpQueue       = 'C:\Users\25034\AppData\Local\ok-sp-http-update\data\apps\ok-sp\working\runtime\automation\queue.json'
    SpBase        = 'C:\Users\25034\AppData\Local\ok-sp-http-update'
    SpLauncherDir = 'E:\SilverPalaceLauncherCN'
    SpLauncherExe = 'E:\SilverPalaceLauncherCN\Launcher.exe'
    SpGame        = @('SilverPalaceClient-Win64-Shipping', 'SilverPalaceClient', 'BootstrapPackagedGame')
    SpLauncher    = @('SilverPalaceLauncherCN', 'SilverPalaceMonitorCN')

    # ---------------- 3. 绝区零 OneDragon ----------------
    ZzzExe      = 'D:\ZZZ-OD\OneDragon-RuntimeLauncher.exe'
    ZzzBase     = 'D:\ZZZ-OD'
    ZzzLogDir   = 'D:\ZZZ-OD\.log'
    ZzzLogFile  = 'D:\ZZZ-OD\.log\log.txt'
    ZzzProc     = 'OneDragon-RuntimeLauncher'
    ZzzGame     = 'ZenlessZoneZero'
    ZzzDone     = '返回状态 全部结束'     # 一条龙跑完的日志标记
    # 走 GUI 面板流程：打开面板 -> 点右下「启动一条龙」按钮（不用 -o -c 命令行）
    ZzzClickPython = 'D:\APP\ok-ww\data\apps\ok-ww\python\python.exe'  # 带 cv2/numpy/PIL
    ZzzClickHelper = (Join-Path $Root 'click-start-one-dragon.py')

    # ---------------- 4. 崩铁 StarRailCopilot ----------------
    SrcExe      = 'C:\Users\25034\Desktop\StarRailCopilot\src.exe'
    SrcBase     = 'C:\Users\25034\Desktop\StarRailCopilot'
    SrcLogDir   = 'C:\Users\25034\Desktop\StarRailCopilot\log'
    SrcDeploy   = 'C:\Users\25034\Desktop\StarRailCopilot\config\deploy.yaml'
    SrcProc     = 'src'
    SrcConfig   = 'src'
    MuMuMgr     = 'D:\Program Files\Netease\MuMu\nx_main\MuMuManager.exe'
    MuMuMain    = 'MuMuNxMain'
    MuMuDevice  = 'MuMuNxDevice'
    MuMuIndex   = '0'
}

# ---- 2026-12-29 还原后新增：OneDragon 安装位置自动探测 ----
# 2026-12-28 起绝区零一条龙从 D:\ZZZ-OD\OneDragon-RuntimeLauncher.exe
# 迁到 D:\ZZZ-OneDragon\OneDragon-Launcher.exe（OneDragon 官方改名 + 换目录），
# 写死单一路径会让绝区零阶段直接报"找不到程序"。按候选顺序选中第一个真实存在的。
foreach ($zzz in @(
        @{ Base = 'D:\ZZZ-OneDragon'; Exe = 'OneDragon-Launcher.exe';         Proc = 'OneDragon-Launcher' },
        @{ Base = 'D:\ZZZ-OneDragon'; Exe = 'OneDragon-RuntimeLauncher.exe';  Proc = 'OneDragon-RuntimeLauncher' },
        @{ Base = 'D:\ZZZ-OD';        Exe = 'OneDragon-RuntimeLauncher.exe';  Proc = 'OneDragon-RuntimeLauncher' },
        @{ Base = 'E:\ZZZ-OD';        Exe = 'OneDragon-RuntimeLauncher.exe';  Proc = 'OneDragon-RuntimeLauncher' })) {
    $zzzExe = Join-Path $zzz.Base $zzz.Exe
    if (Test-Path -LiteralPath $zzzExe) {
        $CFG.ZzzExe     = $zzzExe
        $CFG.ZzzBase    = $zzz.Base
        $CFG.ZzzLogDir  = Join-Path $zzz.Base '.log'
        $CFG.ZzzLogFile = Join-Path $CFG.ZzzLogDir 'log.txt'
        $CFG.ZzzProc    = $zzz.Proc
        break
    }
}

$SUCCESS_PATTERN = 'Successfully Executed Task, Exiting Game and App'
$FATAL_PATTERNS  = @('Task not found', 'is out of range', 'Start task failed')

# ok 框架的致命标记：一次性任务抛异常后会走 logger.error("{任务名} exception stopped")。
# 关键：此时任务已经停了，但进程不会退出（-e 只在任务成功时触发退出），
# 后台触发器还会继续刷日志，看起来像"还在跑"。必须主动识别，否则只能干等超时。
$ABORT_PATTERN = 'exception stopped'

# 日志噪音：这些行会一直重复，不能算作"任务有进展"。
# 2026-11-14 补：ok-ww 3.8.0 抓不到画面时会刷 check_device_error / no frame for /
# WGC target changed / MouseResetTask 心跳等，这些都是"卡住"而不是"在跑"，
# 之前没列进来会不停刷新 lastProgress，把 5 分钟卡死检测彻底骗过去。
$NOISE_PATTERN = 'too many|update_window_size|RefreshAdb|wait_until timeout|' +
                 'no frame available|no frame for|screenshot saved|' +
                 'check_device_error|capturing frame|checking feature_set|checking resolution|' +
                 'start check_frame_and_resolution|start_or_stop|destroy windows capture|' +
                 'WGC target changed|no valid hwnd|did not produce a frame|' +
                 'BitBlt|GetWindowDC|MouseResetTask|capture method|' +
                 'Game window is not connected|wait.*game to start error|未连接'

# 多久没有真实进展就判定卡死（分钟）
$STUCK_MIN = 5

# 抓不到画面 / 设备未连接的日志标记：命中就尝试把游戏窗口拉回前台
$NOFRAME_PATTERN = 'no frame|not connected|未连接|did not produce a frame|no valid hwnd|Game window is not connected'

# ============================ 日志 ============================
function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $ts = Get-Date -Format 'HH:mm:ss'
    $color = switch ($Level) {
        'OK'    { 'Green' }
        'WARN'  { 'Yellow' }
        'ERROR' { 'Red' }
        'STEP'  { 'Cyan' }
        'HEAD'  { 'Magenta' }
        default { 'Gray' }
    }
    Write-Host "[$ts] $Message" -ForegroundColor $color
    try {
        $full = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "] [$Level] $Message"
        [System.IO.File]::AppendAllText($RunLog, $full + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
}

function Write-Banner {
    Write-Host ''
    Write-Host '  ============================================================' -ForegroundColor DarkCyan
    Write-Host '                       一  键  日  常' -ForegroundColor Cyan
    $parts = @()
    if ($RunZzzStage)  { $parts += '绝区零' }
    if ($RunNteStage)  { $parts += '异环' }
    if ($RunSpStage)   { $parts += '白银之城' }
    if ($RunWuwaStage) { $parts += '鸣潮' }
    $parts += '崩铁'
    $off = @()
    if (-not $RunZzzStage)  { $off += '绝区零' }
    if (-not $RunWuwaStage) { $off += '鸣潮' }
    if (-not $RunNteStage)  { $off += '异环' }
    if (-not $RunSpStage)   { $off += '白银之城' }
    $tail = ''
    if ($off.Count -gt 0) { $tail = '（' + ($off -join '、') + '暂时停用）' }
    $cn = @('零', '一', '二', '三', '四', '五', '六')[$parts.Count]
    Write-Host ('   ' + ($parts -join ' -> ') + '    ' + $cn + '游戏全自动' + $tail) -ForegroundColor DarkGray
    Write-Host '  ============================================================' -ForegroundColor DarkCyan
    Write-Host ''
}

function Wait-Key {
    param([string]$Text = '按任意键关闭窗口...', [string]$Color = 'DarkGray')
    Write-Host ''
    Write-Host $Text -ForegroundColor $Color
    try { [void][Console]::ReadKey($true) } catch { Start-Sleep -Seconds 1 }
}

# ============================ 工具函数 ============================
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-LatestLog {
    param([string]$Dir, [string]$Pattern = '*.log')
    if (-not (Test-Path $Dir)) { return $null }
    $f = Get-ChildItem -Path $Dir -Filter $Pattern -File -ErrorAction SilentlyContinue |
         Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f) { return $f.FullName }
    return $null
}

function Read-LogChunk {
    param([string]$Path, [long]$Offset, [long]$Length)
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            [void]$fs.Seek($Offset, [System.IO.SeekOrigin]::Begin)
            $want = [long]($Length - $Offset)
            if ($want -gt 2097152) { $want = 2097152 }
            if ($want -le 0) { return '' }
            $buf = New-Object byte[] ([int]$want)
            $read = $fs.Read($buf, 0, [int]$want)
            if ($read -le 0) { return '' }
            return [System.Text.Encoding]::UTF8.GetString($buf, 0, $read)
        } finally { $fs.Close() }
    } catch { return '' }
}

function Test-PidAlive {
    param([int]$ProcessId)
    if ($ProcessId -le 0) { return $false }
    $p = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    return [bool]$p
}

function Test-ProcAlive {
    param([string]$ProcName)
    $p = Get-Process -Name $ProcName -ErrorAction SilentlyContinue
    return [bool]$p
}

function Test-AnyProcAlive {
    param([string[]]$ProcNames)
    foreach ($n in $ProcNames) { if (Test-ProcAlive $n) { return $true } }
    return $false
}

# 按安装目录判断某个软件还有没有活着的进程。
# 起因：OneDragon v2.6 的 OneDragon-Launcher.exe 只是引导器，它会拉起
# .venv\Scripts\pythonw.exe 之后自己退出。拿启动器 PID 判活会在一条龙刚开跑时
# 就误判"面板意外退出"，接着 Stop-AppTree 按目录把真正的进程连游戏一起杀掉。
function Test-AppAliveByBase {
    param([string]$BaseDir, [int]$SeedPid = 0, [string[]]$ExtraProcNames = @())

    if ($SeedPid -gt 0 -and (Test-PidAlive $SeedPid)) { return $true }

    if ($BaseDir -and (Test-Path -LiteralPath $BaseDir)) {
        try {
            $hit = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                $_.ProcessId -ne $PID -and $_.ExecutablePath -and
                $_.ExecutablePath.StartsWith($BaseDir, [System.StringComparison]::OrdinalIgnoreCase)
            } | Select-Object -First 1
            if ($hit) { return $true }
        } catch {}
    }

    foreach ($n in $ExtraProcNames) { if ($n -and (Test-ProcAlive $n)) { return $true } }
    return $false
}

function Stop-AppTree {
    param([string]$BaseDir, [string]$Label, [string[]]$ProcNames = @())

    # 进程名默认取目录名（ok-ww / ok-nte 都符合）
    if (-not $ProcNames -or $ProcNames.Count -eq 0) {
        $leaf = Split-Path -Leaf $BaseDir
        if ($leaf) { $ProcNames = @($leaf) }
    }

    $pids = New-Object System.Collections.Generic.List[int]

    # 1) 按可执行文件路径匹配，能覆盖内嵌 python 这类没有固定进程名的子进程
    if (Test-Path $BaseDir) {
        try {
            Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                $_.ExecutablePath -and $_.ExecutablePath.StartsWith($BaseDir, [System.StringComparison]::OrdinalIgnoreCase)
            } | ForEach-Object { $pids.Add([int]$_.ProcessId) }
        } catch {}
    }

    # 2) 按进程名兜底：提权进程的 ExecutablePath 有时读不出来，路径匹配会整个落空
    foreach ($n in $ProcNames) {
        try {
            Get-Process -Name $n -ErrorAction SilentlyContinue | ForEach-Object { $pids.Add([int]$_.Id) }
        } catch {}
    }

    $uniq = @($pids | Sort-Object -Unique)
    if ($uniq.Count -gt 0) {
        $idList = $uniq -join ','
        Write-Log "  清理残留进程（$Label，$($uniq.Count) 个，PID: $idList）" 'WARN'
        foreach ($pid2 in $uniq) {
            # 先按进程树杀，能带走内嵌 python 这类子进程
            try { & taskkill.exe /F /T /PID $pid2 2>&1 | Out-Null } catch {}
            try { Stop-Process -Id $pid2 -Force -ErrorAction SilentlyContinue } catch {}
        }
        Start-Sleep -Seconds 2
    }
}

function Set-AppEnv {
    foreach ($v in @('PYTHONHOME', 'PYTHONPATH', 'VIRTUAL_ENV', 'PYTHONSTARTUP', 'PYTHONUSERBASE')) {
        if (Test-Path "Env:$v") { Remove-Item "Env:$v" -ErrorAction SilentlyContinue }
    }
    $env:PYTHONNOUSERSITE = '1'
    $env:PYTHONIOENCODING = 'utf-8'
    $env:PYTHONUNBUFFERED = '1'
}

function Close-Game {
    param([string[]]$GameProcs, [int]$WaitSec = 90)
    $any = Test-AnyProcAlive $GameProcs
    if (-not $any) { return }

    Write-Log "  等待游戏关闭（最多 $WaitSec 秒）..." 'INFO'
    $deadline = (Get-Date).AddSeconds($WaitSec)
    while ((Get-Date) -lt $deadline) {
        if (-not (Test-AnyProcAlive $GameProcs)) { Write-Log '  游戏已关闭' 'OK'; return }
        Start-Sleep -Seconds 2
    }
    Write-Log '  游戏仍在运行，强制关闭' 'WARN'
    foreach ($p in $GameProcs) {
        try {
            Get-Process -Name $p -ErrorAction SilentlyContinue | ForEach-Object {
                try { $_.Kill() } catch {}
            }
        } catch {}
    }
    Start-Sleep -Seconds 3
}

function Convert-Result {
    param([string]$r)
    switch ($r) {
        'success'       { '完成' }
        'timeout'       { '超时中断' }
        'crashed'       { '异常退出' }
        'failed'        { '任务异常中止' }
        'stuck'         { '卡死中断' }
        'partial'       { '部分完成' }
        'fatal'         { '启动失败' }
        'launch-failed' { '无法启动' }
        'missing'       { '程序缺失' }
        'banned'        { '封禁中-跳过' }
        'wuwa-crash'    { '崩溃-跳过' }
        'game-timeout'  { '进游戏超时' }
        'started'       { '已启动(后台运行)' }
        'running'       { '已在运行' }
        'manual'        { '需手动启动' }
        default         { $r }
    }
}

# ============================ 阶段 1/2：ok 框架任务 ============================
# 真的去点 OK-WW 界面右侧蓝色「运行任务」按钮（看门狗兜底）。
# 用 click-run-task.py 找窗口 / 置顶 / 识别蓝色按钮 / 点击，返回 JSON。
function Invoke-ClickRunTask {
    param(
        [string]$PythonExe,
        [string]$Helper,
        [int]$WaitSec = 25,
        [string]$ButtonLabel = '运行任务'
    )
    if (-not $PythonExe -or -not $Helper) { return $false }
    if (-not (Test-Path $PythonExe) -or -not (Test-Path $Helper)) {
        Write-Log '  自动点击器文件缺失，跳过点击' 'WARN'
        return $false
    }
    try {
        $raw = & $PythonExe $Helper --wait $WaitSec 2>&1
        $txt = ($raw | Out-String)
        $line = @($txt -split "`r?`n" | Where-Object { $_ -match '^\s*\{' }) | Select-Object -Last 1
        if (-not $line) { Write-Log '  自动点击器无有效输出' 'WARN'; return $false }
        $j = $line | ConvertFrom-Json
        if ($j.ok) {
            Write-Log "  已自动点击「$ButtonLabel」按钮（$($j.x),$($j.y)）" 'OK'
            return $true
        }
        Write-Log "  自动点击未成功：$($j.msg)" 'WARN'
        return $false
    } catch {
        Write-Log "  自动点击异常：$($_.Exception.Message)" 'WARN'
        return $false
    }
}

# 调用画面检测脚本，返回 hashtable: @{ state; ban; msg }；失败返回 state='error'
function Invoke-WuwaStateCheck {
    param(
        [string]$PythonExe,
        [string]$Helper,
        [int]$WaitSec = 0,
        [int]$GamePid = 0
    )
    $fail = @{ state = 'error'; ban = $false; richness = 0.0; msg = '检测脚本不可用' }
    if (-not $PythonExe -or -not $Helper) { return $fail }
    if (-not (Test-Path $PythonExe) -or -not (Test-Path $Helper)) { return $fail }
    $extra = @()
    if ($GamePid -gt 0) { $extra = @('--pid', [string]$GamePid) }
    try {
        $raw = & $PythonExe $Helper --wait $WaitSec @extra 2>&1
        $txt = ($raw | Out-String)
        $line = @($txt -split "`r?`n" | Where-Object { $_ -match '^\s*\{' }) | Select-Object -Last 1
        if (-not $line) { return @{ state = 'error'; ban = $false; richness = 0.0; msg = '检测脚本无输出' } }
        $j = $line | ConvertFrom-Json
        $rich = if ($null -ne $j.richness) { [double]$j.richness } else { 0.0 }
        return @{ state = [string]$j.state; ban = [bool]$j.ban; richness = $rich; msg = [string]$j.msg }
    } catch {
        return @{ state = 'error'; ban = $false; richness = 0.0; msg = $_.Exception.Message }
    }
}

# 点击鸣潮登录界面的「点击连接」按钮（调用 click-login-connect.py）。
# 返回 @{ ok=bool; clicked=bool; msg=str }。
function Invoke-WuwaLoginClick {
    param(
        [string]$PythonExe,
        [string]$Helper,
        [int]$GamePid = 0,
        [switch]$DismissPopup
    )
    $fail = @{ ok = $false; clicked = $false; msg = '登录点击脚本不可用' }
    if (-not $PythonExe -or -not $Helper) { return $fail }
    if (-not (Test-Path $PythonExe) -or -not (Test-Path $Helper)) { return $fail }
    try {
        $argList = @($Helper)
        if ($GamePid -gt 0) { $argList += @('--pid', [string]$GamePid) }
        if ($DismissPopup) { $argList += '--dismiss-popup' }
        $raw = & $PythonExe @argList 2>&1
        $txt = ($raw | Out-String)
        $line = @($txt -split "`r?`n" | Where-Object { $_ -match '^\s*\{' }) | Select-Object -Last 1
        if (-not $line) { return @{ ok = $false; clicked = $false; msg = '登录点击脚本无输出' } }
        $j = $line | ConvertFrom-Json
        return @{ ok = [bool]$j.ok; clicked = [bool]$j.clicked; msg = [string]$j.msg }
    } catch {
        return @{ ok = $false; clicked = $false; msg = $_.Exception.Message }
    }
}

# 取鸣潮游戏主窗口进程 PID（优先带窗口的，其次按启动时间最早的那个）。
# 传给检测脚本按 PID 精确定位窗口，避免靠标题匹配不到只能抓全屏、封禁弹窗被稀释。
function Get-WuwaGamePid {
    param([string]$ProcName)
    if (-not $ProcName) { return 0 }
    $p = @(Get-Process -Name $ProcName -ErrorAction SilentlyContinue |
           Where-Object { $_.MainWindowHandle -ne 0 } | Sort-Object StartTime)
    if ($p.Count -eq 0) {
        $p = @(Get-Process -Name $ProcName -ErrorAction SilentlyContinue | Sort-Object StartTime)
    }
    if ($p.Count -gt 0) { return [int]$p[0].Id }
    return 0
}

function Invoke-AppTaskOnce {
    param(
        [string]$Label,
        [string]$PythonExe,
        [string]$WorkDir,
        [string]$LogDir,
        [string]$BaseDir,
        [int]$TaskIndex,
        [int]$TimeoutMin,
        [string]$GameProc = '',
        [string]$LauncherProc = '',
        [string]$TaskName = '',
        [string]$ClickPython = '',
        [string]$ClickHelper = '',
        [switch]$NoForeground
    )

    Write-Log "---------------- $Label ----------------" 'STEP'

    if (-not (Test-Path $PythonExe)) { Write-Log "找不到解释器：$PythonExe" 'ERROR'; return 'missing' }
    $mainScript = Join-Path $WorkDir 'main.py'
    if (-not (Test-Path $mainScript)) { Write-Log "找不到入口脚本：$mainScript" 'ERROR'; return 'missing' }

    Stop-AppTree -BaseDir $BaseDir -Label $Label
    Clear-GameProc -ProcName $GameProc -LauncherProc $LauncherProc

    $logFile = Get-LatestLog $LogDir
    $offset  = 0
    if ($logFile -and (Test-Path $logFile)) {
        $offset = (Get-Item $logFile).Length
        Write-Log "  日志：$logFile" 'INFO'
    }

    Set-AppEnv
    if ($TaskName) {
        Write-Log "  启动任务（$TaskName，完成后自动退出游戏与软件）" 'INFO'
        $argLine = '"{0}" -t {1} -e' -f $mainScript, $TaskName
    } else {
        Write-Log "  启动任务（序号 $TaskIndex，完成后自动退出游戏与软件）" 'INFO'
        $argLine = '"{0}" -t {1} -e' -f $mainScript, $TaskIndex
    }
    try {
        $proc = Start-Process -FilePath $PythonExe -ArgumentList $argLine `
                              -WorkingDirectory $WorkDir -PassThru -ErrorAction Stop
    } catch {
        Write-Log "  启动失败：$($_.Exception.Message)" 'ERROR'
        return 'launch-failed'
    }
    $appPid = $proc.Id
    Write-Log "  进程 PID：$appPid，任务执行中..." 'OK'

    $startAt      = Get-Date
    $deadline     = $startAt.AddMinutes($TimeoutMin)
    $lastActivity = Get-Date
    $lastProgress = Get-Date
    $foundSuccess = $false
    $fatalMsg     = $null
    $deadCount    = 0
    $lastBeat     = Get-Date
    $sawTaskStart = $false
    $abortAt      = $null
    $abortLine    = $null
    $nteReportStatus = ''    # ok-nte 日报结果：completed / completed_with_failures / interrupted / already_done
    $nteReportAt     = $null
    $failReason   = $null
    $neverReadLog = $true
    $lastShowAt   = (Get-Date).AddSeconds(-30)
    $showNotified = $false
    $sawDailyStart = $false
    $needClick     = $false
    $clickTries    = 0
    $lastClickAt   = (Get-Date).AddSeconds(-40)

    while ($true) {
        Start-Sleep -Seconds 3
        $cur = Get-LatestLog $LogDir
        if ($cur -and $cur -ne $logFile) { $logFile = $cur; $offset = 0 }

        if ($logFile -and (Test-Path $logFile)) {
            try {
                $len = (Get-Item $logFile).Length
                # ok-ww 每天启动会把旧日志改名归档（ok-script.2026-11-13.log），
                # 再新建同名空文件 ok-script.log。此时文件长度会突然小于上次读取位置，
                # 若不归零，脚本就永远读不到新日志：不打印"任务已接管"、
                # 卡死检测也全瞎，只能干等 40 分钟超时。
                if ($len -lt $offset) {
                    $offset = 0
                    $lastActivity = Get-Date
                    Write-Log '  检测到日志已轮转（新建空文件），重置读取位置' 'INFO'
                }
                if ($len -gt $offset) {
                    $chunk = Read-LogChunk -Path $logFile -Offset $offset -Length $len
                    $offset = $len
                    if ($chunk) {
                        $lastActivity = Get-Date
                        $neverReadLog = $false
                        if ($chunk -match $SUCCESS_PATTERN) { $foundSuccess = $true }
                        if ($chunk -match $NOFRAME_PATTERN) { $needShowGame = $true }
                        # ok-nte 日报协议：不认 ok-ww 的 "Successfully Executed Task"，
                        # 它的收尾是「【ok-nte · 日常任务报告】状态: …」+「结束执行日常任务」，
                        # 然后自己退出（-e）。不识别这个会导致任务早跑完了，脚本却干等到超时。
                        if ($Label -like 'ok-nte*') {
                            if ($chunk -match '状态:\s*[^\r\n]*执行完成') {
                                $nteReportStatus = 'completed'
                                $nteReportAt = Get-Date
                            } elseif ($chunk -match '状态:\s*[^\r\n]*执行结束,\s*存在失败') {
                                $nteReportStatus = 'completed_with_failures'
                                $nteReportAt = Get-Date
                            } elseif ($chunk -match '状态:\s*[^\r\n]*异常中断') {
                                $nteReportStatus = 'interrupted'
                                $nteReportAt = Get-Date
                            } elseif ($chunk -match '状态:\s*[^\r\n]*今日已成功') {
                                $nteReportStatus = 'already_done'
                                $nteReportAt = Get-Date
                            } elseif ($chunk -match '结束执行日常任务' -and $nteReportAt) {
                                $nteReportAt = Get-Date
                            }
                        }
                        foreach ($fp in $FATAL_PATTERNS) {
                            if ($chunk -match [regex]::Escape($fp)) { $fatalMsg = $fp }
                        }
                        if (-not $sawTaskStart -and $chunk -match 'start runtime with task (param|name)') {
                            $sawTaskStart = $true
                            Write-Log '  任务已接管，正在准备游戏...' 'INFO'
                        }
                        if ($chunk -match 'DailyTask:') { $sawDailyStart = $true }
                        if ($chunk -match 'was cancelled while the game was starting') {
                            $needClick = $true
                            Write-Log '  ok-ww 在等游戏时把任务取消了（3.8.0 已知问题），准备点界面「运行任务」按钮' 'WARN'
                        }
                        if ($chunk -match 'starting game') { Write-Log '  正在启动游戏...' 'INFO' }
                        if ($chunk -match 'Successfully Executed Task') {
                            Write-Log '  任务完成，正在关闭游戏与软件...' 'OK'
                        }

                        # 过滤掉会无限重复的噪音，剩下的才算"任务有实质进展"
                        $meaning = @($chunk -split "`r?`n" |
                                    Where-Object { $_.Trim() -and $_ -notmatch $NOISE_PATTERN })
                        if ($meaning.Count -gt 0) { $lastProgress = Get-Date; $needShowGame = $false }
                        if ($meaning.Count -gt 0) { $showNotified = $false }

                        if (-not $abortAt -and $chunk -match $ABORT_PATTERN) {
                            $abortAt   = Get-Date
                            $abortLine = ($meaning | Where-Object { $_ -match $ABORT_PATTERN } | Select-Object -First 1)
                            Write-Log '  检测到任务异常中止（等待 60 秒确认是否还能自行恢复）' 'WARN'
                        }
                    }
                }
            } catch {}
        }

        # ---- 看门狗：任务没真正起来时，真的去点界面右侧蓝色「运行任务」按钮 ----
        # -t 传任务类名已经绕开 3.8.0 的取消 bug，这里是第二道保险：
        # 只要日志里始终没有 DailyTask: ，或出现 "was cancelled"，就点一下按钮。
        # 任务真在跑时蓝色按钮会被隐藏（换成红色 Stop），点击器会识别失败而不乱点。
        if ($ClickHelper -and -not $sawDailyStart -and $clickTries -lt 2) {
            $secSinceStart = ((Get-Date) - $startAt).TotalSeconds
            if (($needClick -or $secSinceStart -ge 90) -and ((Get-Date) - $lastClickAt).TotalSeconds -ge 40) {
                $clickTries++
                $lastClickAt = Get-Date
                Write-Log '  任务未真正启动，自动点击 OK-WW 界面右侧「运行任务」按钮...' 'WARN'
                $clickedOk = Invoke-ClickRunTask -PythonExe $ClickPython -Helper $ClickHelper -WaitSec 25
                if ($clickedOk) {
                    $lastProgress = Get-Date
                    $lastActivity = Get-Date
                    $needClick = $false
                }
            }
        }

        if (((Get-Date) - $lastBeat).TotalMinutes -ge 3) {
            $lastBeat = Get-Date
            $elapsed = [int]((Get-Date) - $startAt).TotalMinutes
            Write-Log "  ...运行中（已 $elapsed 分钟）" 'INFO'
        }

        $alive = Test-PidAlive $appPid
        if (-not $alive) { $deadCount++ } else { $deadCount = 0 }

        if ($nteReportAt -and ((Get-Date) - $nteReportAt).TotalSeconds -ge 30) {
            # 报告已打印超过 30 秒：看进程是否已按 -e 自行退出
            if (-not $alive) {
                if ($nteReportStatus -in @('completed', 'already_done')) {
                    Write-Log '  异环日常全部完成（报告已生成，软件已自动退出）' 'OK'
                    return 'success'
                }
                if ($nteReportStatus -eq 'completed_with_failures') {
                    Write-Log '  异环日常部分完成（存在失败项，详见上方报告）' 'WARN'
                    return 'partial'
                }
                Write-Log '  异环日常异常中断（详见上方报告）' 'ERROR'
                return 'failed'
            }
            if (((Get-Date) - $nteReportAt).TotalSeconds -gt 75) {
                Stop-AppTree -BaseDir $BaseDir -Label $Label
                if ($nteReportStatus -in @('completed', 'already_done')) { return 'success' }
                if ($nteReportStatus -eq 'completed_with_failures') { return 'partial' }
                return 'failed'
            }
        }

        if ($foundSuccess -and -not $alive) { Write-Log '  任务执行成功，软件已退出' 'OK'; return 'success' }

        if ($foundSuccess -and $alive -and ((Get-Date) - $lastActivity).TotalSeconds -gt 60) {
            Write-Log '  任务已完成但软件未退出，强制关闭' 'WARN'
            Stop-AppTree -BaseDir $BaseDir -Label $Label
            return 'success'
        }

        if ($fatalMsg -and -not $alive) { Write-Log "  任务启动失败（$fatalMsg）" 'ERROR'; return 'fatal' }

        if ($deadCount -ge 3 -and ((Get-Date) - $lastActivity).TotalSeconds -gt 30) {
            if ($nteReportStatus -in @('completed', 'already_done')) { Write-Log '  异环日常完成（依据完成报告）' 'OK'; return 'success' }
            if ($nteReportStatus -eq 'completed_with_failures') { Write-Log '  异环日常部分完成（存在失败项）' 'WARN'; return 'partial' }
            if ($foundSuccess) { Write-Log '  任务完成' 'OK'; return 'success' }
            Write-Log '  软件异常退出，未检测到任务完成标记' 'ERROR'
            return 'crashed'
        }

        # ---- 任务已抛异常但进程赖着不退 ----
        # ok 框架：一次性任务抛异常后只把任务停掉，进程继续跑后台触发器，永远不会打印成功标记。
        # 只要中止后再也没有新进展，就直接收尾，不再傻等进程退出。
        if ($abortAt -and ((Get-Date) - $abortAt).TotalSeconds -ge 60 -and $lastProgress -le $abortAt) {
            Write-Log '  任务已异常停止，ok 框架不会自动退出进程，强制收尾' 'ERROR'
            if ($abortLine) { Write-Log "  中止原因：$($abortLine.Trim())" 'ERROR' }
            Stop-AppTree -BaseDir $BaseDir -Label $Label
            return 'failed'
        }

        # ---- 抓不到画面兜底 ----
        # ok-ww 用 WGC 抓帧，游戏最小化时抓不到帧，需要恢复并切到前台。
        # 异环（ok-nte）不同：其它软件盖在它上面也能正常跑，只要不最小化。
        # 传了 -NoForeground（异环固定传）就只取消最小化（SW_SHOWNOACTIVATE），
        # 绝不切前台、不激活，避免抢走用户正在用的其它软件焦点。
        # 注意：$needShowGame 不能在循环开头清零，否则每 90 秒都会重新拉一次前台。
        if (-not $needShowGame -and $GameProc -and ((Get-Date) - $lastProgress).TotalSeconds -ge 90) {
            $needShowGame = $true
        }
        if ($needShowGame -and $GameProc -and ((Get-Date) - $lastShowAt).TotalSeconds -ge 20) {
            $lastShowAt = Get-Date
            $shown = Show-GameWindow -ProcName $GameProc -NoActivate:$NoForeground
            if ($shown -and -not $showNotified) {
                if ($NoForeground) {
                    Write-Log '  检测到游戏窗口被最小化，已恢复显示（不切换前台）' 'INFO'
                } else {
                    Write-Log "  $Label 抓不到画面，已把游戏窗口恢复显示并切到前台（后续静默重试）" 'WARN'
                }
                $showNotified = $true
            }
        }

        # ---- 监控失联兜底：启动 8 分钟仍一行日志都没读到，直接重试 ----
        # 防止日志轮转/路径变化时整段监控瞎掉、干等 40 分钟超时。
        if ($neverReadLog -and ((Get-Date) - $startAt).TotalMinutes -ge 8) {
            Write-Log '  启动 8 分钟仍未读到任何任务日志（监控失联），强制重试' 'ERROR'
            Stop-AppTree -BaseDir $BaseDir -Label $Label
            Clear-GameProc -ProcName $GameProc -LauncherProc $LauncherProc
            return 'stuck'
        }

        # ---- 卡死检测：日志只剩噪音、长时间没有任何新进展 ----
        # 不再要求先看到"任务已接管"，否则日志读不到时这条永远不生效。
        if (((Get-Date) - $lastProgress).TotalMinutes -ge $STUCK_MIN) {
            Write-Log "  连续 $STUCK_MIN 分钟没有任何新进展，判定卡死，强制结束" 'ERROR'
            Stop-AppTree -BaseDir $BaseDir -Label $Label
            return 'stuck'
        }

        if ((Get-Date) -gt $deadline) {
            Write-Log "  超时（$TimeoutMin 分钟），强制结束" 'ERROR'
            Stop-AppTree -BaseDir $BaseDir -Label $Label
            return 'timeout'
        }
    }
}

# 带重试的外层包装：ok 框架的任务偶尔会因为一次 UI 识别失败整段崩掉
# （例如领取奖励弹窗没点掉），重跑一次通常就能过去，不值得让人守着补。
function Invoke-AppTask {
    param(
        [string]$Label,
        [string]$PythonExe,
        [string]$WorkDir,
        [string]$LogDir,
        [string]$BaseDir,
        [int]$TaskIndex,
        [int]$TimeoutMin,
        [int]$Retry = 1,
        [string]$GameProc = '',
        [string]$LauncherProc = '',
        [string]$TaskName = '',
        [string]$ClickPython = '',
        [string]$ClickHelper = '',
        [switch]$NoForeground
    )

    $a = @{
        Label        = $Label
        PythonExe    = $PythonExe
        WorkDir      = $WorkDir
        LogDir       = $LogDir
        BaseDir      = $BaseDir
        TaskIndex    = $TaskIndex
        TimeoutMin   = $TimeoutMin
        GameProc     = $GameProc
        LauncherProc = $LauncherProc
        TaskName     = $TaskName
        ClickPython  = $ClickPython
        ClickHelper  = $ClickHelper
        NoForeground = $NoForeground
    }

    $r = Invoke-AppTaskOnce @a
    $n = 0
    while ($n -lt $Retry -and @('failed', 'stuck', 'crashed') -contains $r) {
        $n++
        Write-Log "  上次异常结束（$(Convert-Result $r)），20 秒后自动重试第 $n 次" 'WARN'
        Start-Sleep -Seconds 20
        $r = Invoke-AppTaskOnce @a
    }
    return $r
}

# ============ 鸣潮专用：先启动游戏本体，再启动 ok-ww 点「运行任务」 ============
# 2026-12-09 按操作者要求改为「先起鸣潮，再起脚本」：
#   1. 脚本先把鸣潮游戏本体拉起来（已在运行则直接复用），等进程稳定 15 秒。
#      不再依赖 ok-ww 的 "Auto Start Game When App Starts"（当前配置为 false）。
#   2. 游戏就绪后才启动 ok-ww 本体（不带 -t / -e），不预先提交每日任务。
#   3. 点界面右侧蓝色「运行任务」按钮，触发每日任务。
#   4. 日志出现 Successfully Executed Task 即判定成功；当前 DailyTask 的
#      "Exit After Task" 为 false，脚本成功等待 90 秒后兜底清理游戏与 ok-ww。
function Invoke-WuwaTask {
    param([int]$TimeoutMin = 40)

    Write-Log "---------------- ok-ww（鸣潮）----------------" 'STEP'
    if (-not (Test-Path $CFG.WuwaPython)) { Write-Log "找不到解释器：$($CFG.WuwaPython)" 'ERROR'; return 'missing' }
    $mainScript = Join-Path $CFG.WuwaWorkDir 'main.py'
    if (-not (Test-Path $mainScript)) { Write-Log "找不到入口脚本：$mainScript" 'ERROR'; return 'missing' }
    if (-not (Test-Path $CFG.WuwaGameExe)) { Write-Log "找不到鸣潮游戏本体：$($CFG.WuwaGameExe)" 'ERROR'; return 'missing' }

    # 先停 ok-ww 本体；游戏进程先不动，下面判断是复用还是重启。
    Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'

    # ---- 阶段 0：先启动鸣潮游戏（已在跑且带窗口就复用，不重复启动）----
    $gameNow = @(Get-Process -Name $CFG.WuwaGame -ErrorAction SilentlyContinue |
                 Where-Object { $_.MainWindowHandle -ne 0 })
    if ($gameNow.Count -gt 0) {
        Write-Log '  鸣潮游戏已在运行，直接复用，不重复启动' 'OK'
    } else {
        Clear-GameProc -ProcName $CFG.WuwaGame -LauncherProc $CFG.WuwaLauncher
        try {
            $gameArgLine = if ($CFG.WuwaGameArgs) { $CFG.WuwaGameArgs } else { '' }
            if ($gameArgLine) {
                Start-Process -FilePath $CFG.WuwaGameExe -ArgumentList $gameArgLine `
                              -WorkingDirectory (Split-Path -Parent $CFG.WuwaGameExe) -ErrorAction Stop
            } else {
                Start-Process -FilePath $CFG.WuwaGameExe `
                              -WorkingDirectory (Split-Path -Parent $CFG.WuwaGameExe) -ErrorAction Stop
            }
            Write-Log "  已先启动鸣潮游戏本体（参数 $gameArgLine），等待进程就绪..." 'OK'
        } catch {
            Write-Log "  启动鸣潮游戏失败：$($_.Exception.Message)" 'ERROR'
            return 'launch-failed'
        }
    }

    # 等游戏进程稳定 15 秒，才算真正就绪
    $gameReady = $false
    $gameSeenAt = $null
    $gameWaitDeadline = (Get-Date).AddMinutes($TimeoutMin)
    while (-not $gameReady) {
        if ((Get-Date) -gt $gameWaitDeadline) {
            Write-Log "  等待鸣潮游戏启动超时（$TimeoutMin 分钟）" 'ERROR'
            Clear-GameProc -ProcName $CFG.WuwaGame -LauncherProc $CFG.WuwaLauncher
            return 'game-timeout'
        }
        if (Test-ProcAlive $CFG.WuwaGame) {
            if (-not $gameSeenAt) { $gameSeenAt = Get-Date }
            if (((Get-Date) - $gameSeenAt).TotalSeconds -ge 15) {
                $gameReady = $true
                Write-Log "  鸣潮游戏已就绪（$($CFG.WuwaGame) 稳定 15 秒），现在启动 ok-ww" 'OK'
            }
        } else {
            $gameSeenAt = $null
        }
        if (-not $gameReady) { Start-Sleep -Seconds 3 }
    }

    # ---- 画面检测：确认已完全进入游戏，才打开 ok-ww ----
    # 单进程常驻监视（--watch）：只启动一次 Python / 导入一次 cv2，
    # 避免进入 3D 世界后反复起子进程被游戏高负载或反作弊卡住长达数分钟。
    $needStreak = [Math]::Max(1, [int]$CFG.WuwaInGameChecks)
    $timeoutSec = [Math]::Max(60, [int]$CFG.WuwaGameWaitMin * 60)
    $wpPid = Get-WuwaGamePid -ProcName $CFG.WuwaGame
    $watchResult = 'timeout'
    $lastStateNote = ''
    $watchArgs = @('-u', $CFG.WuwaStateHelper, '--watch', '--timeout', [string]$timeoutSec, '--need-streak', [string]$needStreak, '--interval', '3')
    if ($wpPid -gt 0) { $watchArgs += @('--pid', [string]$wpPid) }
    try {
        & $CFG.WuwaStatePython @watchArgs 2>&1 | ForEach-Object {
            $line = [string]$_
            if ($line -match '^\s*\{') {
                try {
                    $ev = $line | ConvertFrom-Json
                    $evType = [string]$ev.event
                    if ($evType -eq 'status') {
                        $lastStateNote = [string]$ev.msg
                        if ([string]$ev.state -eq 'in_game') {
                            Write-Log "  画面检测：已确认进入游戏（$($ev.streak)/$($ev.need)，$($ev.msg)）" 'OK'
                        } else {
                            Write-Log "  画面检测：$($ev.state)（$($ev.msg)），继续等待进入游戏..." 'INFO'
                        }
                    } elseif ($evType -eq 'action') {
                        $lvl = if ($ev.ok) { 'OK' } else { 'INFO' }
                        Write-Log "  $($ev.msg)" $lvl
                    } elseif ($evType -eq 'done') {
                        $watchResult = [string]$ev.state
                        $lastStateNote = [string]$ev.msg
                    }
                } catch {}
            }
        }
    } catch {
        $lastStateNote = $_.Exception.Message
    }
    if ($watchResult -eq 'crashed') {
        Write-Log "  检测到鸣潮启动失败/崩溃弹窗，跳过鸣潮（$lastStateNote）" 'WARN'
        Close-Game -GameProcs @($CFG.WuwaGame, $CFG.WuwaLauncher) -WaitSec 20
        Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'
        return 'wuwa-crash'
    }
    if ($watchResult -ne 'in_game') {
        Write-Log "  等待进入游戏画面超时（$($CFG.WuwaGameWaitMin) 分钟，最后：$lastStateNote），本次不打开 ok-ww" 'WARN'
        Close-Game -GameProcs @($CFG.WuwaGame, $CFG.WuwaLauncher) -WaitSec 20
        return 'game-timeout'
    }
    Write-Log '  游戏已完全进入，现在才启动 ok-ww' 'OK'

    $logFile = Get-LatestLog $CFG.WuwaLogDir
    $offset  = 0
    if ($logFile -and (Test-Path $logFile)) {
        $offset = (Get-Item $logFile).Length
        Write-Log "  日志：$logFile" 'INFO'
    }

    Set-AppEnv
    # 传任务类名 + -e：ok-ww 已原生支持 -t src.task.DailyTask.DailyTask -e，
    # 游戏已完全进入，启动后直接调度每日任务并在完成后自动退出，不再强依赖颜色识别按钮。
    Write-Log "  游戏已就绪，启动 ok-ww（-t $($CFG.WuwaTaskName) -e）" 'INFO'
    $argLine = '"{0}" -t {1} -e' -f $mainScript, $CFG.WuwaTaskName
    try {
        $proc = Start-Process -FilePath $CFG.WuwaPython -ArgumentList $argLine `
                              -WorkingDirectory $CFG.WuwaWorkDir -PassThru -ErrorAction Stop
    } catch {
        Write-Log "  启动失败：$($_.Exception.Message)" 'ERROR'
        return 'launch-failed'
    }
    $appPid = $proc.Id
    Write-Log "  ok-ww 进程 PID：$appPid，等待每日任务启动..." 'OK'

    $startAt      = Get-Date
    $deadline     = $startAt.AddMinutes($TimeoutMin)
    $lastActivity = Get-Date
    $lastProgress = Get-Date
    $foundSuccess = $false
    $fatalMsg     = $null
    $abortAt      = $null
    $abortLine    = $null
    $lastBeat     = Get-Date
    # 游戏已在上面先启动并确认就绪，这里直接沿用；下面的等待块会跳过。
    $gameReady    = $true
    $gameSeenAt   = Get-Date
    $sawDaily     = $false
    $clickTries   = 0
    $lastClickAt  = Get-Date
    $lastShowAt   = (Get-Date).AddSeconds(-30)
    $showNotified = $false
    # 运行状态复查：仅识别游戏崩溃（封禁检测已按操作者要求移除）。
    $lastBanCheckAt = (Get-Date).AddSeconds(-15)

    while ($true) {
        Start-Sleep -Seconds 3

        # ---- 读新增日志 ----
        $cur = Get-LatestLog $CFG.WuwaLogDir
        if ($cur -and $cur -ne $logFile) { $logFile = $cur; $offset = 0 }
        if ($logFile -and (Test-Path $logFile)) {
            try {
                $len = (Get-Item $logFile).Length
                if ($len -lt $offset) {
                    $offset = 0
                    $lastActivity = Get-Date
                    Write-Log '  检测到日志已轮转（新建空文件），重置读取位置' 'INFO'
                }
                if ($len -gt $offset) {
                    $chunk = Read-LogChunk -Path $logFile -Offset $offset -Length $len
                    $offset = $len
                    if ($chunk) {
                        $lastActivity = Get-Date
                        if ($chunk -match $SUCCESS_PATTERN) { $foundSuccess = $true }
                        foreach ($fp in $FATAL_PATTERNS) {
                            if ($chunk -match [regex]::Escape($fp)) { $fatalMsg = $fp }
                        }
                        if ($chunk -match 'DailyTask:|start runtime with task name') { $sawDaily = $true }
                        if ($chunk -match 'Successfully Executed Task') {
                            Write-Log '  每日任务完成，ok-ww 正在退出游戏与软件...' 'OK'
                        }
                        if (-not $abortAt -and $chunk -match $ABORT_PATTERN) {
                            $abortAt = Get-Date
                            $abortLine = (@($chunk -split "`r?`n" | Where-Object { $_ -match $ABORT_PATTERN }) | Select-Object -First 1)
                            Write-Log '  检测到任务异常中止（等待 60 秒确认是否还能自行恢复）' 'WARN'
                        }
                        $meaning = @($chunk -split "`r?`n" |
                                     Where-Object { $_.Trim() -and $_ -notmatch $NOISE_PATTERN })
                        if ($meaning.Count -gt 0) { $lastProgress = Get-Date }
                    }
                }
            } catch {}
        }

        # ---- 运行中复查：仅识别游戏崩溃，立即跳过继续下一个（封禁检测已移除）----
        if ($gameReady -and ((Get-Date) - $lastBanCheckAt).TotalSeconds -ge 15) {
            $lastBanCheckAt = Get-Date
            $wpPid = Get-WuwaGamePid -ProcName $CFG.WuwaGame
            $banSt = Invoke-WuwaStateCheck -PythonExe $CFG.WuwaStatePython -Helper $CFG.WuwaStateHelper -WaitSec 0 -GamePid $wpPid
            if ($banSt.state -eq 'crashed') {
                Write-Log "  鸣潮游戏崩溃（$($banSt.msg)），立即跳过，继续下一个" 'WARN'
                Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'
                Close-Game -GameProcs @($CFG.WuwaGame, $CFG.WuwaLauncher) -WaitSec 20
                return 'wuwa-crash'
            }
        }

        # ---- 阶段 1：等游戏真正起来（进程出现并稳定 15 秒）----
        if (-not $gameReady) {
            if (Test-ProcAlive $CFG.WuwaGame) {
                if (-not $gameSeenAt) { $gameSeenAt = Get-Date }
                if (((Get-Date) - $gameSeenAt).TotalSeconds -ge 15) {
                    $gameReady = $true
                    Write-Log "  游戏已启动（$($CFG.WuwaGame) 进程稳定），准备打开每日任务" 'OK'
                    Start-Sleep -Seconds 5
                }
            } else {
                $gameSeenAt = $null
            }
        }

        # ---- 阶段 2：游戏就绪后，点界面「运行任务」按钮触发每日任务 ----
        if ($gameReady -and -not $sawDaily -and -not $foundSuccess -and $clickTries -lt 3) {
            if (((Get-Date) - $lastClickAt).TotalSeconds -ge 40) {
                $clickTries++
                $lastClickAt = Get-Date
                Write-Log '  点击 ok-ww 界面右侧「运行任务」按钮，打开每日任务...' 'WARN'
                $clickedOk = Invoke-ClickRunTask -PythonExe $CFG.WuwaClickPython -Helper $CFG.WuwaClickHelper -WaitSec 25
                if ($clickedOk) {
                    $lastProgress = Get-Date
                    $lastActivity = Get-Date
                }
            }
        }

        # 点按钮时点击器会把 ok-ww 置前，点完把游戏窗口切回前台（WGC 抓帧需要可见窗口）
        if ($gameReady -and -not $foundSuccess -and $CFG.WuwaGame -and ((Get-Date) - $lastShowAt).TotalSeconds -ge 20) {
            $lastShowAt = Get-Date
            if (Show-GameWindow -ProcName $CFG.WuwaGame -and -not $showNotified) {
                Write-Log '  已把游戏窗口切回前台（保证 ok-ww 能抓到画面）' 'INFO'
                $showNotified = $true
            }
        }

        if (((Get-Date) - $lastBeat).TotalMinutes -ge 3) {
            $lastBeat = Get-Date
            $elapsed = [int]((Get-Date) - $startAt).TotalMinutes
            $phase = if ($gameReady) { '每日任务进行中' } else { '等待游戏启动' }
            Write-Log "  ...运行中（已 $elapsed 分钟，$phase）" 'INFO'
        }

        # ---- 成功：等游戏与 ok-ww 自行退出，不主动强杀 ----
        if ($foundSuccess) {
            $selfQuitDeadline = (Get-Date).AddSeconds(90)
            while ((Get-Date) -lt $selfQuitDeadline) {
                if (-not (Test-ProcAlive $CFG.WuwaGame) -and -not (Test-PidAlive $appPid)) {
                    Write-Log '  每日任务完成，游戏与 ok-ww 已自行退出' 'OK'
                    return 'success'
                }
                Start-Sleep -Seconds 3
            }
            # 兜底：确实没自己退，才强制清理
            Write-Log '  任务已完成但进程未自行退出，兜底清理' 'WARN'
            Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'
            Close-Game -GameProcs @($CFG.WuwaGame, $CFG.WuwaLauncher) -WaitSec 30
            return 'success'
        }

        if ($fatalMsg -and -not (Test-PidAlive $appPid)) {
            Write-Log "  任务启动失败（$fatalMsg）" 'ERROR'
            Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'
            return 'fatal'
        }

        # ---- 任务已抛异常但进程赖着不退 ----
        if ($abortAt -and ((Get-Date) - $abortAt).TotalSeconds -ge 60 -and $lastProgress -le $abortAt) {
            Write-Log '  任务已异常停止，ok-ww 不会自动退出进程，强制收尾' 'ERROR'
            if ($abortLine) { Write-Log "  中止原因：$($abortLine.Trim())" 'ERROR' }
            Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'
            Close-Game -GameProcs @($CFG.WuwaGame, $CFG.WuwaLauncher) -WaitSec 30
            return 'failed'
        }

        # ---- 卡死检测：游戏就绪后日志长时间无实质进展 ----
        if ($gameReady -and ((Get-Date) - $lastProgress).TotalMinutes -ge $STUCK_MIN) {
            Write-Log "  连续 $STUCK_MIN 分钟没有任何新进展，判定卡死，强制结束" 'ERROR'
            Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'
            Close-Game -GameProcs @($CFG.WuwaGame, $CFG.WuwaLauncher) -WaitSec 30
            return 'stuck'
        }

        if ((Get-Date) -gt $deadline) {
            Write-Log "  超时（$TimeoutMin 分钟），强制结束" 'ERROR'
            Stop-AppTree -BaseDir $CFG.WuwaBase -Label 'ok-ww'
            Close-Game -GameProcs @($CFG.WuwaGame, $CFG.WuwaLauncher) -WaitSec 30
            return 'timeout'
        }
    }
}

# 启动前清掉残留的游戏进程（仅按进程名，不动其他）。
# 关键用途：某次尝试被卡死强杀后，游戏（如 Client-Win64-Shipping）常常还活着，
# 下次启动 ok-ww 会直接连上这个"半残"窗口，反而更容易卡。
# 清掉它，让 ok-ww 每次都拉起一个干净的游戏。
function Clear-GameProc {
    param([string]$ProcName, [string]$LauncherProc = '')
    $names = @()
    if ($ProcName)     { $names += $ProcName }
    if ($LauncherProc) { $names += $LauncherProc }
    $killed = $false
    foreach ($n in $names) {
        if (-not (Test-ProcAlive $n)) { continue }
        Write-Log "  先清理残留游戏进程（$n）..." 'INFO'
        try { & taskkill.exe /F /T /IM "${n}.exe" 2>&1 | Out-Null } catch {}
        $killed = $true
    }
    if ($killed) { Start-Sleep -Seconds 2 }
}

# 把游戏窗口恢复显示（默认同时切到前台；-NoActivate 只取消最小化，不抢焦点）。
# 鸣潮被最小化 / 藏在后台时 WGC 抓不到帧，ok-ww 会一直报
# 「未连接 / no frame」，一次性任务 DailyTask 就永远起不来。
# 异环用 -NoActivate：最小化时用 SW_SHOWNOACTIVATE 还原，不触发 SetForegroundWindow / AppActivate。
# 用 WScript.Shell.AppActivate 唤醒；窗口若最小化则先 ShowWindow(SW_RESTORE)。
function Show-GameWindow {
    param([string]$ProcName, [switch]$NoActivate)
    if (-not $ProcName) { return $false }
    $p = Get-Process -Name $ProcName -ErrorAction SilentlyContinue |
         Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if (-not $p) { return $false }
    try {
        try {
            if (-not $script:WinApiLoaded) {
                Add-Type -Namespace Win32 -Name Win -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool IsIconic(System.IntPtr hWnd);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetForegroundWindow(System.IntPtr hWnd);
'@ -ErrorAction SilentlyContinue
                $script:WinApiLoaded = $true
            }
            $h = [System.IntPtr]$p.MainWindowHandle
            $iconic = [Win32.Win]::IsIconic($h)
            if ($NoActivate) {
                if ($iconic) {
                    # SW_SHOWNOACTIVATE = 4：恢复显示但不激活、不置前
                    [void][Win32.Win]::ShowWindow($h, 4)
                    return $true
                }
                return $false
            }
            if ($iconic) { [void][Win32.Win]::ShowWindow($h, 9) }
            [void][Win32.Win]::SetForegroundWindow($h)
        } catch {}
        if (-not $NoActivate) {
            if (-not $script:WshShell) {
                $script:WshShell = New-Object -ComObject WScript.Shell
            }
            [void]$script:WshShell.AppActivate($p.Id)
        }
        return $true
    } catch { return $false }
}

# ============================ 公共辅助 ============================
# 等待进程退出（绝区零清场时用）
function Wait-ProcGone {
    param([string]$ProcName, [int]$WaitSec = 20)
    $deadline = (Get-Date).AddSeconds($WaitSec)
    while ((Get-Date) -lt $deadline) {
        if (-not (Test-ProcAlive $ProcName)) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return (-not (Test-ProcAlive $ProcName))
}

# 按安装目录等待退出：OneDragon 真正的进程是 .venv 里的 pythonw，只等启动器名会漏掉。
function Wait-AppGone {
    param([string]$BaseDir, [string[]]$ProcNames = @(), [int]$WaitSec = 20)
    $deadline = (Get-Date).AddSeconds($WaitSec)
    while ((Get-Date) -lt $deadline) {
        if (-not (Test-AppAliveByBase -BaseDir $BaseDir -ExtraProcNames $ProcNames)) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return (-not (Test-AppAliveByBase -BaseDir $BaseDir -ExtraProcNames $ProcNames))
}

# ============ 保留代码：绝区零 OneDragon 一条龙（2026-12-02 起暂时移除） ============
# 按用户要求走 GUI 面板流程：
#   打开桌面「绝区零一条龙」面板（无参数启动） -> 等面板出现 ->
#   点右下「启动一条龙」按钮 -> 盯日志等完成 -> 关掉软件和绝区零。
# 不再使用 -o -c 命令行模式（那条路没有面板）。

function Invoke-ZZZStage {
    param([int]$TimeoutMin = 150)

    Write-Log '---------------- OneDragon（绝区零） ----------------' 'STEP'

    if (-not (Test-Path $CFG.ZzzExe)) { Write-Log "找不到程序：$($CFG.ZzzExe)" 'ERROR'; return 'missing' }

    # 清场：面板模式和一条龙共用运行锁，先退出旧实例
    Stop-AppTree -BaseDir $CFG.ZzzBase -Label 'OneDragon' -ProcNames @($CFG.ZzzProc)
    if (-not (Wait-AppGone -BaseDir $CFG.ZzzBase -ProcNames @('OneDragon-Launcher', 'OneDragon-RuntimeLauncher', 'OneDragon') -WaitSec 25)) {
        Write-Log '  OneDragon 无法关闭' 'ERROR'
        return 'fatal'
    }
    Close-Game -GameProcs @($CFG.ZzzGame) -WaitSec 25

    $logFile  = $CFG.ZzzLogFile
    $lastSize = 0
    if (Test-Path $logFile) { $lastSize = (Get-Item $logFile).Length }
    Write-Log "  日志：$logFile" 'INFO'

    # 无参数启动 = 打开桌面「绝区零一条龙」面板（有 GUI）
    Write-Log '  打开 OneDragon 面板...' 'INFO'
    try {
        $proc = Start-Process -FilePath $CFG.ZzzExe `
                              -WorkingDirectory $CFG.ZzzBase -PassThru -ErrorAction Stop
    } catch {
        Write-Log "  启动失败：$($_.Exception.Message)" 'ERROR'
        return 'launch-failed'
    }
    Write-Log "  面板进程 PID：$($proc.Id)" 'OK'

    # 等面板出现并点右下「启动一条龙」按钮（含识别，非纯坐标）
    Write-Log '  等待面板出现并点击「启动一条龙」...' 'INFO'
    $clicked = Invoke-ClickRunTask -PythonExe $CFG.ZzzClickPython `
                                   -Helper $CFG.ZzzClickHelper `
                                   -WaitSec 90 -ButtonLabel '启动一条龙'
    if (-not $clicked) {
        Write-Log '  自动点击未成功，尝试再点一次...' 'WARN'
        $clicked = Invoke-ClickRunTask -PythonExe $CFG.ZzzClickPython `
                                       -Helper $CFG.ZzzClickHelper `
                                       -WaitSec 20 -ButtonLabel '启动一条龙'
    }
    if (-not $clicked) {
        Write-Log '  无法点击「启动一条龙」按钮，绝区零阶段中止' 'ERROR'
        Close-Game -GameProcs @($CFG.ZzzGame) -WaitSec 20
        Stop-AppTree -BaseDir $CFG.ZzzBase -Label 'OneDragon' -ProcNames @($CFG.ZzzProc)
        return 'click-failed'
    }

    # 关键修复：OneDragon 启动时会轮转 log.txt（旧文件改名 log.txt.日期，新建空文件）。
    # 上面在启动面板前记录的 $lastSize 是旧大文件；点击成功后必须从 0 重新读，
    # 否则新日志永远达不到旧文件大小，完成标记读不到，会一直卡在「等待一条龙开始」。
    $lastSize = 0
    Write-Log '  已重置日志读取位置（OneDragon 启动会轮转 log.txt）' 'INFO'

    $startAt  = Get-Date
    $deadline = $startAt.AddMinutes($TimeoutMin)
    $lastBeat = Get-Date
    $lastClickAt = Get-Date
    $reclickCount = 0
    $started  = $false
    $done     = $false
    $failed   = $false
    # 启动器会先退出，真正在跑的是 .venv 里的 pythonw：用「日志还在长」作为第二层存活依据
    $lastLogGrow  = Get-Date
    $launcherGone = $false

    while ($true) {
        Start-Sleep -Seconds 5

        if (Test-Path $logFile) {
            try {
                $len = (Get-Item $logFile).Length
                # 日志轮转 / 清空：文件变小则从头重读，否则新日志永远达不到旧基准
                if ($len -lt $lastSize) {
                    $lastSize = 0
                    Write-Log '  检测到 OneDragon 日志已轮转（文件变小），重置读取位置' 'INFO'
                }
                if ($len -gt $lastSize) {
                    $chunk = Read-LogChunk -Path $logFile -Offset $lastSize -Length $len
                    $lastSize = $len
                    $lastLogGrow = Get-Date
                    if ($chunk) {
                        if (-not $started -and ($chunk -match '指令\[ 一条龙 \]|一条龙 节点|执行应用组')) {
                            $started = $true
                            Write-Log '  一条龙已开始执行' 'OK'
                        }
                        # 精确认「指令[ 一条龙 ] 执行成功」这一行；
                        # 子节点「执行应用组 one_dragon」也会打「全部结束」，不能算完成。
                        if ($chunk -match '指令\[ 一条龙 \] 执行成功') {
                            $done = $true
                        }
                        if ($chunk -match '一条龙 执行失败|运行应用 one_dragon 失败|创建应用 one_dragon 失败') {
                            $failed = $true
                        }
                    }
                }
            } catch {}
        }

        if ($done) {
            Write-Log '  一条龙全部完成' 'OK'
            break
        }

        # 看门狗：点击后 20 秒内日志仍未出现「一条龙已开始执行」（面板刚起还在加载 OCR/配置，首击落空），自动补点最多 3 次
        if (-not $started -and $reclickCount -lt 3 -and (((Get-Date) - $lastClickAt).TotalSeconds -ge 20)) {
            $reclickCount++
            $lastClickAt = Get-Date
            Write-Log "  20 秒未检测到一条龙开始执行，自动补点「启动一条龙」（第 $reclickCount/3 次）..." 'WARN'
            [void](Invoke-ClickRunTask -PythonExe $CFG.ZzzClickPython `
                                       -Helper $CFG.ZzzClickHelper `
                                       -WaitSec 15 -ButtonLabel '启动一条龙')
        }

        # GUI 模式面板不会自动退出，不能靠进程退出判定完成；只把「整个 OneDragon 都不在了」当异常。
        $zzzAlive = Test-AppAliveByBase -BaseDir $CFG.ZzzBase -SeedPid $proc.Id `
                                        -ExtraProcNames @('OneDragon-Launcher', 'OneDragon-RuntimeLauncher', 'OneDragon')
        if (-not $zzzAlive -and ((Get-Date) - $lastLogGrow).TotalSeconds -ge 180) {
            Start-Sleep -Seconds 3
            if (Test-Path $logFile) {
                try {
                    $len = (Get-Item $logFile).Length
                    if ($len -lt $lastSize) { $lastSize = 0 }
                    if ($len -gt $lastSize) {
                        $chunk = Read-LogChunk -Path $logFile -Offset $lastSize -Length $len
                        $lastSize = $len
                        if ($chunk -match '指令\[ 一条龙 \] 执行成功') { $done = $true }
                        if ($chunk -match '一条龙 执行失败|运行应用 one_dragon 失败|创建应用 one_dragon 失败') { $failed = $true }
                    }
                } catch {}
            }
            if ($done) {
                Write-Log '  一条龙全部完成' 'OK'
            } else {
                Write-Log '  OneDragon 进程已消失且日志 3 分钟无新增，判定为异常退出' 'WARN'
            }
            break
        }

        if ($proc.HasExited -and -not $launcherGone) {
            $launcherGone = $true
            Write-Log '  启动器进程已退出，改为跟踪 OneDragon 主进程（.venv pythonw）' 'INFO'
        }

        if (((Get-Date) - $lastBeat).TotalMinutes -ge 5) {
            $lastBeat = Get-Date
            $elapsed = [int]((Get-Date) - $startAt).TotalMinutes
            if ($started) {
                Write-Log "  ...一条龙运行中（已 $elapsed 分钟）" 'INFO'
            } else {
                Write-Log "  ...等待一条龙开始（已 $elapsed 分钟）" 'INFO'
            }
        }

        if ((Get-Date) -gt $deadline) {
            Write-Log "  超时（$TimeoutMin 分钟），强制结束" 'ERROR'
            Close-Game -GameProcs @($CFG.ZzzGame) -WaitSec 30
            Stop-AppTree -BaseDir $CFG.ZzzBase -Label 'OneDragon' -ProcNames @($CFG.ZzzProc)
            return 'timeout'
        }
    }

    # 收尾：关掉游戏和 OneDragon 面板
    Close-Game -GameProcs @($CFG.ZzzGame) -WaitSec 30
    Stop-AppTree -BaseDir $CFG.ZzzBase -Label 'OneDragon' -ProcNames @($CFG.ZzzProc)

    if ($done) { return 'success' }
    if ($failed) { Write-Log '  一条龙执行失败，请查看 OneDragon 日志' 'ERROR'; return 'crashed' }
    Write-Log '  OneDragon 已关闭，但日志里没找到完成标记' 'WARN'
    return 'crashed'
}

# ============================ 白银之城：ok-sp 每日任务 ============================
function Clear-StaleSpQueue {
    # ok-sp 会把暂停的队列留在 queue.json。跨过当天 4:00 后，旧队列不能再挡住新的每日任务。
    if (-not (Test-Path -LiteralPath $CFG.SpQueue)) { return $false }
    try {
        $queue = Get-Content -LiteralPath $CFG.SpQueue -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Log "  读取 ok-sp 队列失败：$($_.Exception.Message)" 'WARN'
        return $false
    }
    $pending = @($queue.pending)
    $active = [string]$queue.active
    if ($pending.Count -eq 0 -and [string]::IsNullOrWhiteSpace($active)) { return $false }
    if ($null -ne $queue.accounts -and $null -ne $queue.accounts.pending) {
        Write-Log '  ok-sp 有待核对消费，未自动清空队列' 'WARN'
        return $false
    }

    $stamp = $null
    if ($queue.cycles -and $queue.cycles.history) {
        $last = @($queue.cycles.history) | Select-Object -Last 1
        if ($last -and $last.Count -ge 1) {
            try { $stamp = [DateTimeOffset]::FromUnixTimeSeconds([int64]$last[0]).LocalDateTime } catch {}
        }
    }
    if (-not $stamp) { $stamp = (Get-Item -LiteralPath $CFG.SpQueue).LastWriteTime }
    $spent = 0
    if ($queue.accounts -and $queue.accounts.rows -and $queue.accounts.rows.daily -and $queue.accounts.rows.daily.spent) {
        foreach ($prop in $queue.accounts.rows.daily.spent.PSObject.Properties) {
            $spent += [int]$prop.Value
        }
    }
    if ($stamp -ge $cycleStart -and $spent -gt 0) {
        Write-Log ('  ok-sp 今天的队列已消耗资源（' + $stamp.ToString('HH:mm:ss') + '），不自动跳过') 'WARN'
        return $false
    }
    if ($stamp -ge $cycleStart) {
        Write-Log ('  ok-sp 今天的队列在消耗资源前暂停（' + $stamp.ToString('HH:mm:ss') + '），清空后重开') 'WARN'
    }

    $backup = $CFG.SpQueue + '.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    Copy-Item -LiteralPath $CFG.SpQueue -Destination $backup -Force
    $queue.pending = @()
    $queue.active = ''
    $queue.extra = @()
    $queue.exit_from = ''
    if ($null -eq $queue.accounts) {
        $queue | Add-Member -NotePropertyName accounts -NotePropertyValue ([pscustomobject]@{ rows = [pscustomobject]@{}; pending = $null }) -Force
    } else {
        $queue.accounts.rows = [pscustomobject]@{}
        $queue.accounts.pending = $null
    }
    $json = $queue | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($CFG.SpQueue, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Log ('  已跳过 ' + $stamp.ToString('yyyy-MM-dd HH:mm') + ' 留下的未完成队列，备份：' + $backup) 'WARN'
    return $true
}

function Update-SpApp {
    $appDir = Join-Path $CFG.SpBase 'data\apps\ok-sp'
    $python = Join-Path $appDir 'python\python.exe'
    if (-not (Test-Path -LiteralPath $python)) {
        Write-Log '  找不到 ok-sp 更新程序，跳过更新检查' 'WARN'
        return
    }
    Write-Log '  检查 ok-sp 更新...' 'INFO'
    $before = ''
    try {
        Push-Location -LiteralPath $appDir
        $before = (& $python -c "from pyappify.package_update import installed_version; print(installed_version())").Trim()
        Write-Log ("  当前版本 " + $before) 'INFO'
        $output = & $python -c "from pyappify.package_update import main; raise SystemExit(main(['--yes']))" 2>&1
        foreach ($line in @($output)) {
            $text = [string]$line
            if ($text -match 'Installed version|up to date|Update to|newer|Downloaded') {
                Write-Log ("  " + $text.Trim()) 'INFO'
            }
        }
        $deadline = (Get-Date).AddMinutes(8)
        do {
            Start-Sleep -Seconds 3
            $nowVer = (& $python -c "from pyappify.package_update import installed_version; print(installed_version())").Trim()
            if ($nowVer -and $nowVer -ne $before) {
                Write-Log ("  ok-sp 已更新到 " + $nowVer) 'OK'
                return
            }
            $joined = (@($output) | ForEach-Object { [string]$_ }) -join "`n"
            if ($joined -match 'up to date') {
                Write-Log '  ok-sp 已是最新版本' 'OK'
                return
            }
        } while ((Get-Date) -lt $deadline)
        Write-Log '  ok-sp 更新未在时限内完成，继续用当前版本' 'WARN'
    } catch {
        Write-Log ("  检查 ok-sp 更新失败，继续用当前版本：" + $_.Exception.Message) 'WARN'
    } finally {
        Pop-Location
    }
}

function Invoke-SpStageOnce {
    param([int]$TimeoutMin = 40)

    Write-Log '---------------- ok-sp（白银之城） ----------------' 'STEP'

    if (-not (Test-Path $CFG.SpPython)) { Write-Log "找不到解释器：$($CFG.SpPython)" 'ERROR'; return 'missing' }
    if (-not (Test-Path $CFG.SpScript)) { Write-Log "找不到入口脚本：$($CFG.SpScript)" 'ERROR'; return 'missing' }

    Update-SpApp

    # 先清理残留的 ok-sp 实例，避免单实例锁阻止启动
    Stop-AppTree -BaseDir $CFG.SpBase -Label 'ok-sp' -ProcNames @('ok-sp')
    [void](Clear-StaleSpQueue)

    # 从 ok-sp 已保存配置读取清体力预算与派遣开关，确保和界面设置一致
    $budget = 210
    $useDispatch = $true
    if (Test-Path $CFG.SpConfig) {
        try {
            $spCfg = Get-Content -Path $CFG.SpConfig -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $spCfg.daily_spend -and -not [bool]$spCfg.daily_spend) {
                $budget = 0
            } elseif ($null -ne $spCfg.daily_budget) {
                $b = [int]$spCfg.daily_budget
                if ($b -lt 0) { $b = 0 }
                if ($b -gt 210) { $b = 210 }
                $budget = [int]([Math]::Floor($b / 30) * 30)
            }
            if ($null -ne $spCfg.daily_estate) {
                $useDispatch = [bool]$spCfg.daily_estate
            }
        } catch {
            Write-Log "  读取 ok-sp 配置失败，使用默认预算 $budget：$($_.Exception.Message)" 'WARN'
        }
    }

    $logFile = $CFG.SpLogFile
    $offset  = 0
    if (Test-Path $logFile) {
        $offset = (Get-Item $logFile).Length
        Write-Log "  日志：$logFile" 'INFO'
    }

    Set-AppEnv
    $env:PYAPPIFY_APP_PROFILE  = 'Standard'
    $env:PYAPPIFY_APP_JSON_PATH = $CFG.SpAppJson
    $env:PYAPPIFY_UPGRADEABLE  = '0'

    $argParts = @(
        ('"{0}"' -f $CFG.SpScript),
        '-t', 'daily',
        '-e',
        '--budget', [string]$budget,
        '--close-game'
    )
    if ($useDispatch) { $argParts += '--dispatch' }
    $argLine = $argParts -join ' '

    $dispNote = if ($useDispatch) { '开启派遣' } else { '不派遣' }
    Write-Log "  启动 ok-sp 每日任务（体力预算 $budget 点，$dispNote，完成后自动关闭游戏与助手）" 'INFO'
    try {
        $proc = Start-Process -FilePath $CFG.SpPython -ArgumentList $argLine `
                              -WorkingDirectory $CFG.SpWorkDir -PassThru -ErrorAction Stop
    } catch {
        Write-Log "  启动失败：$($_.Exception.Message)" 'ERROR'
        return 'launch-failed'
    }
    $appPid = $proc.Id
    Write-Log "  进程 PID：$appPid，任务执行中..." 'OK'

    $startAt      = Get-Date
    $deadline     = $startAt.AddMinutes($TimeoutMin)
    $lastProgress = Get-Date
    $lastBeat     = Get-Date
    $foundSuccess = $false
    $foundFail    = $false
    $failMsg      = ''
    $spStuckMin   = 10   # 兼容启动器更新与着色器加载

    while ($true) {
        Start-Sleep -Seconds 3

        if (Test-Path $logFile) {
            try {
                $len = (Get-Item $logFile).Length
                if ($len -lt $offset) {
                    $offset = 0
                    Write-Log '  检测到 ok-sp 日志已轮转，重置读取位置' 'INFO'
                }
                if ($len -gt $offset) {
                    $chunk = Read-LogChunk -Path $logFile -Offset $offset -Length $len
                    $offset = $len
                    if ($chunk) {
                        $lines = @($chunk -split "`r?`n" | Where-Object { $_.Trim() })
                        $meaning = @($lines | Where-Object { $_ -notmatch 'onnxocr|QFluentWidgets|检查小月卡提示，剩余' })
                        if ($meaning.Count -gt 0) { $lastProgress = Get-Date }

                        foreach ($ln in $lines) {
                            if ($ln -match 'OK-SP · daily 已完成') {
                                $foundSuccess = $true
                                Write-Log '  白银之城每日任务完成，助手即将退出' 'OK'
                            } elseif ($ln -match 'OK-SP · daily 未完成|OK-SP · 任务异常退出|OK-SP · 启动任务失败|OK-SP · 参数错误|OK-SP · 已有 OK-SP 实例') {
                                $foundFail = $true
                                $failMsg = $ln.Trim()
                                Write-Log "  $failMsg" 'ERROR'
                            } elseif ($ln -match '每日任务 (日常结束 ·|已进入大世界 · 任务完成)') {
                                Write-Log "  $($ln.Trim())" 'OK'
                            } elseif ($ln -match '每日任务 (登录 →|检查游戏并登录|日常中止|日常已停止)') {
                                Write-Log "  $($ln.Trim())" 'INFO'
                            }
                        }
                    }
                }
            } catch {}
        }

        if ($proc.HasExited) {
            Start-Sleep -Seconds 2
            # 退出后再补读一次尾部日志
            if (Test-Path $logFile) {
                try {
                    $len = (Get-Item $logFile).Length
                    if ($len -gt $offset) {
                        $chunk = Read-LogChunk -Path $logFile -Offset $offset -Length $len
                        $offset = $len
                        if ($chunk -match 'OK-SP · daily 已完成') { $foundSuccess = $true }
                        if ($chunk -match 'OK-SP · daily 未完成|OK-SP · 任务异常退出|OK-SP · 启动任务失败') {
                            $foundFail = $true
                            $m = ($chunk -split "`r?`n" | Where-Object { $_ -match 'OK-SP ·' } | Select-Object -Last 1)
                            if ($m) { $failMsg = $m.Trim() }
                        }
                    }
                } catch {}
            }
            $code = -1
            try { $code = $proc.ExitCode } catch {}
            if ($code -eq 0 -or $foundSuccess) {
                Write-Log '  白银之城每日任务执行成功，ok-sp 已退出' 'OK'
                return 'success'
            }
            if ($foundFail) {
                Write-Log "  白银之城每日任务未完成（ExitCode=$code）：$failMsg" 'ERROR'
                return 'failed'
            }
            Write-Log "  ok-sp 异常退出（ExitCode=$code），未检测到完成标记" 'ERROR'
            return 'crashed'
        }

        if (((Get-Date) - $lastBeat).TotalMinutes -ge 3) {
            $lastBeat = Get-Date
            $elapsed = [int]((Get-Date) - $startAt).TotalMinutes
            Write-Log "  ...运行中（已 $elapsed 分钟）" 'INFO'
        }

        if (((Get-Date) - $lastProgress).TotalMinutes -ge $spStuckMin) {
            Write-Log "  连续 $spStuckMin 分钟没有任何新进展，判定卡死，强制结束" 'ERROR'
            Stop-AppTree -BaseDir $CFG.SpBase -Label 'ok-sp' -ProcNames @('ok-sp')
            return 'stuck'
        }

        if ((Get-Date) -gt $deadline) {
            Write-Log "  超时（$TimeoutMin 分钟），强制结束" 'ERROR'
            Stop-AppTree -BaseDir $CFG.SpBase -Label 'ok-sp' -ProcNames @('ok-sp')
            return 'timeout'
        }
    }
}

function Invoke-SpStage {
    param([int]$TimeoutMin = 40, [int]$Retry = 1)
    $r = Invoke-SpStageOnce -TimeoutMin $TimeoutMin
    $n = 0
    $updateStuck = $false
    if ($r -eq 'failed' -and (Test-Path -LiteralPath $CFG.SpLogFile)) {
        $tail = @(Get-Content -LiteralPath $CFG.SpLogFile -Tail 12 -Encoding UTF8)
        $updateStuck = [bool]($tail -match '旧客户端没有退出')
    }
    while ($n -lt $Retry -and ((@('stuck', 'crashed') -contains $r) -or $updateStuck)) {
        $n++
        if ($updateStuck) {
            Write-Log '  游戏更新后旧客户端没有退出，关闭客户端后重试' 'WARN'
        } else {
            Write-Log "  上次异常结束（$(Convert-Result $r)），20 秒后自动重试第 $n 次" 'WARN'
        }
        Close-Game -GameProcs ($CFG.SpGame + $CFG.SpLauncher) -WaitSec 20
        Stop-AppTree -BaseDir $CFG.SpLauncherDir -Label '白银之城启动器' -ProcNames $CFG.SpLauncher
        Stop-AppTree -BaseDir $CFG.SpBase -Label 'ok-sp' -ProcNames @('ok-sp')
        Start-Sleep -Seconds 20
        $r = Invoke-SpStageOnce -TimeoutMin $TimeoutMin
        $updateStuck = $false
        if ($r -eq 'failed' -and (Test-Path -LiteralPath $CFG.SpLogFile)) {
            $tail = @(Get-Content -LiteralPath $CFG.SpLogFile -Tail 12 -Encoding UTF8)
            $updateStuck = [bool]($tail -match '旧客户端没有退出')
        }
    }
    return $r
}

# ============================ 阶段 4：崩铁 SRC + MuMu ============================
function Invoke-SRCStage {
    Write-Log '---------------- StarRailCopilot（崩铁） ----------------' 'STEP'

    if (-not (Test-Path $CFG.SrcExe)) { Write-Log "找不到程序：$($CFG.SrcExe)" 'ERROR'; return 'missing' }

    # ---- 1. 确保模拟器开着 ----
    if (Test-ProcAlive $CFG.MuMuDevice) {
        Write-Log '  模拟器已在运行' 'OK'
    } else {
        Write-Log '  启动 MuMu 模拟器...' 'INFO'
        if (Test-Path $CFG.MuMuMgr) {
            try {
                Start-Process -FilePath $CFG.MuMuMgr -ArgumentList @('control', '-v', $CFG.MuMuIndex, 'launch') `
                              -WindowStyle Hidden -ErrorAction Stop | Out-Null
            } catch {
                Write-Log "  模拟器启动命令失败：$($_.Exception.Message)" 'WARN'
            }
            $dl = (Get-Date).AddMinutes(3)
            while ((Get-Date) -lt $dl) {
                if (Test-ProcAlive $CFG.MuMuDevice) { break }
                Start-Sleep -Seconds 3
            }
            if (Test-ProcAlive $CFG.MuMuDevice) { Write-Log '  模拟器已启动' 'OK' }
            else { Write-Log '  模拟器未能启动，SRC 可能会自己拉起来' 'WARN' }
        } else {
            Write-Log "  找不到 MuMuManager：$($CFG.MuMuMgr)" 'WARN'
        }
    }

    # ---- 2. 让 SRC 启动时自动跑（改 deploy.yaml 的 Webui.Run） ----
    # 空文件会被 Get-Content 读成 $null。$null -notmatch 在 PowerShell 里不成立，
    # 旧逻辑会误报“已配置”，随后 SRC 因读不到 Deploy 直接弹错。
    try {
        $deployBak = $CFG.SrcDeploy + '.bak'
        $deployTpl = Join-Path $CFG.SrcBase 'config\deploy.template.yaml'
        $raw = $null
        if (Test-Path -LiteralPath $CFG.SrcDeploy) {
            $raw = Get-Content -LiteralPath $CFG.SrcDeploy -Raw -Encoding UTF8
        }
        $broken = [string]::IsNullOrWhiteSpace($raw) -or ($raw -notmatch '(?m)^Deploy:')
        if ($broken) {
            $source = $null
            if (Test-Path -LiteralPath $deployBak) {
                $bakRaw = Get-Content -LiteralPath $deployBak -Raw -Encoding UTF8
                if (-not [string]::IsNullOrWhiteSpace($bakRaw) -and $bakRaw -match '(?m)^Deploy:') { $source = $deployBak }
            }
            if (-not $source -and (Test-Path -LiteralPath $deployTpl)) { $source = $deployTpl }
            if (-not $source) {
                Write-Log '  deploy.yaml 损坏，且没有可用备份，SRC 无法自动启动' 'ERROR'
                return 'missing'
            }
            Copy-Item -LiteralPath $source -Destination $CFG.SrcDeploy -Force
            Write-Log ("  deploy.yaml 为空或损坏，已从 " + $source + " 恢复") 'WARN'
            $raw = Get-Content -LiteralPath $CFG.SrcDeploy -Raw -Encoding UTF8
        }
        $runPattern = 'Run:\s*[''\"]?\["' + [regex]::Escape($CFG.SrcConfig) + '"\]'
        if (-not ($raw -match $runPattern)) {
            if (-not (Test-Path -LiteralPath $deployBak)) {
                Copy-Item -LiteralPath $CFG.SrcDeploy -Destination $deployBak -Force
                Write-Log '  已备份 deploy.yaml' 'INFO'
            }
            $new = $raw -replace '(?m)^(\s*Run:\s*).*$', ('$1' + "'[" + '"' + $CFG.SrcConfig + '"' + "]'")
            if ([string]::IsNullOrWhiteSpace($new) -or ($new -notmatch $runPattern)) {
                Write-Log '  修改 deploy.yaml 失败：恢复后仍没有可写入的 Run 配置' 'ERROR'
                return 'missing'
            }
            [System.IO.File]::WriteAllText($CFG.SrcDeploy, $new, (New-Object System.Text.UTF8Encoding($false)))
            Write-Log "  已设置 SRC 启动时自动运行配置「$($CFG.SrcConfig)」" 'OK'
        } else {
            Write-Log '  SRC 已配置为启动时自动运行' 'OK'
        }
    } catch {
        Write-Log "  修改 deploy.yaml 失败：$($_.Exception.Message)" 'WARN'
    }

    # ---- 3. 启动或复用 SRC ----
    $srcRunning = Test-ProcAlive $CFG.SrcProc
    if ($srcRunning) {
        $latest = Get-LatestLog $CFG.SrcLogDir '*_src.txt'
        $active = $false
        if ($latest -and ((Get-Date) - (Get-Item $latest).LastWriteTime).TotalMinutes -lt 3) { $active = $true }
        if ($active) {
            Write-Log '  SRC 已在运行且正在执行任务，直接复用（不重启）' 'OK'
            return 'running'
        }
        Write-Log '  SRC 已在运行但处于空闲，重启以自动开始任务' 'WARN'
        Stop-AppTree -BaseDir $CFG.SrcBase -Label 'SRC' -ProcNames @('src')
    }

    $logFile = Get-LatestLog $CFG.SrcLogDir '*_src.txt'
    $offset  = 0
    if ($logFile -and (Test-Path $logFile)) { $offset = (Get-Item $logFile).Length }

    Write-Log '  启动 SRC...' 'INFO'
    try {
        Start-Process -FilePath $CFG.SrcExe -WorkingDirectory $CFG.SrcBase -ErrorAction Stop | Out-Null
    } catch {
        Write-Log "  启动失败：$($_.Exception.Message)" 'ERROR'
        return 'launch-failed'
    }

    # ---- 4. 等它开始跑任务（不等跑完，SRC 要一直开着） ----
    Write-Log '  等待 SRC 开始执行任务（最多 6 分钟）...' 'INFO'
    $deadline = (Get-Date).AddMinutes(6)
    $lastBeat = Get-Date
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 4

        $cur = Get-LatestLog $CFG.SrcLogDir '*_src.txt'
        if ($cur -and $cur -ne $logFile) { $logFile = $cur; $offset = 0 }

        if ($logFile -and (Test-Path $logFile)) {
            try {
                $len = (Get-Item $logFile).Length
                if ($len -gt $offset) {
                    $chunk = Read-LogChunk -Path $logFile -Offset $offset -Length $len
                    $offset = $len
                    if ($chunk -match 'Start scheduler loop|Scheduler: Start task') {
                        Write-Log '  SRC 已开始执行任务，后续保持后台运行' 'OK'
                        return 'started'
                    }
                }
            } catch {}
        }

        if (((Get-Date) - $lastBeat).TotalMinutes -ge 2) {
            $lastBeat = Get-Date
            Write-Log '  ...等待 SRC 调度器启动' 'INFO'
        }
    }

    Write-Log '  6 分钟内没等到调度开始，可能需要在 SRC 界面手动点「启动」' 'WARN'
    return 'manual'
}

# ==================== 今日完成记录（防止重复跑） ====================
# 游戏每日任务每天早上 4:00 刷新，所以"今天"不能按日历 0 点算，
# 而要以 4:00 为界划分"任务周期"：
#   周期起点 = 今天 4:00（如果当前还没到 4 点，则起点是昨天 4:00）
#   周期终点 = 起点 + 24 小时
# 这样凌晨 3 点做完的活会计入"昨天那个周期"，4 点刷新后不会再被当成"今天已完成"跳过。
# 每天一个纯 ASCII 小文件 logs\done-yyyyMMdd.txt（文件名里的日期是周期起点那天），
# 内容形如 wuwa=10:26:49。除了脚本自己写的记录，还会去认各游戏日志里
# "当前周期内"的成功标记，这样即使手动跑过、或用旧版脚本跑过也不会被重复执行。
$DailyResetHour = 4
function Get-CycleStart {
    param([DateTime]$At = (Get-Date))
    if ($At.Hour -lt $DailyResetHour) {
        return $At.Date.AddDays(-1).AddHours($DailyResetHour)
    }
    return $At.Date.AddHours($DailyResetHour)
}

$cycleStart = Get-CycleStart
$TodayTag  = $cycleStart.ToString('yyyyMMdd')   # 周期起点日期，用作 done 文件名
$TodayDash = $cycleStart.ToString('yyyy-MM-dd')
$CycleEnd  = $cycleStart.AddDays(1)
$DoneFile  = Join-Path $LogDir ("done-$TodayTag.txt")

function Get-DoneMap {
    $map = @{}
    if (Test-Path -LiteralPath $DoneFile) {
        try {
            foreach ($line in [System.IO.File]::ReadAllLines($DoneFile, [System.Text.Encoding]::ASCII)) {
                $t = $line.Trim()
                if (-not $t -or $t.StartsWith('#')) { continue }
                $kv = $t.Split('=', 2)
                if ($kv.Length -eq 2) { $map[$kv[0].Trim()] = $kv[1].Trim() }
            }
        } catch {}
    }
    return $map
}

function Set-Done {
    param([string]$Key, [string]$At = (Get-Date -Format 'HH:mm:ss'))
    try {
        $line = $Key + '=' + $At + "`r`n"
        [System.IO.File]::AppendAllText($DoneFile, $line, [System.Text.Encoding]::ASCII)
    } catch {
        Write-Log ('  今日完成记录写入失败：' + $_.Exception.Message) 'WARN'
    }
}

# 在日志里找"当前周期内"的某条成功标记，返回那行的时间（找不到返回 $null）。
# -FileDate 可选：日志按天分文件、日期写在文件名里时用。
# 用 FileShare.ReadWrite 打开，游戏正在写日志时也能读。
function Find-SuccessInCycle {
    param(
        [string]$Path,
        [string]$Pattern,
        [string]$FileDate = '',          # yyyyMMdd，日志文件名里的日期（可选）
        [DateTime]$CycleStart,
        [DateTime]$CycleEnd
    )
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $fileInfo = $null
    try { $fileInfo = Get-Item -LiteralPath $Path -ErrorAction Stop } catch { return $null }
    $baseDate = $fileInfo.LastWriteTime.Date
    if ($FileDate -match '^\d{8}$') {
        try { $baseDate = [DateTime]::ParseExact($FileDate, 'yyyyMMdd', $null) } catch {}
    }

    $fs = $null; $sr = $null
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8)
        $lastTime = $null
        while (($line = $sr.ReadLine()) -ne $null) {
            # 完整日期时间（ok 框架：2026-11-11 00:31:28）
            $m = [regex]::Match($line, '(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2})')
            $dt = $null
            if ($m.Success) {
                try { $dt = [DateTime]::Parse($m.Groups[1].Value + ' ' + $m.Groups[2].Value) } catch { $dt = $null }
            } else {
                # 只有时间（绝区零等：[01:09:31.577]）
                $m2 = [regex]::Match($line, '\[?(\d{2}:\d{2}:\d{2})')
                if ($m2.Success) {
                    try { $lastTime = [TimeSpan]::Parse($m2.Groups[1].Value) } catch {}
                }
            }
            if ($line.Contains($Pattern)) {
                if ($dt -ne $null) {
                    if ($dt -ge $CycleStart -and $dt -lt $CycleEnd) { return $dt.ToString('HH:mm:ss') }
                } elseif ($lastTime -ne $null) {
                    $cand = $baseDate.Add($lastTime)
                    if ($cand -ge $CycleStart -and $cand -lt $CycleEnd) { return $cand.ToString('HH:mm:ss') }
                } else {
                    # 完全没时间信息：用文件最后修改时间（含时分）估，落到周期里才认
                    if ($fileInfo.LastWriteTime -ge $CycleStart -and $fileInfo.LastWriteTime -lt $CycleEnd) {
                        return $fileInfo.LastWriteTime.ToString('HH:mm:ss')
                    }
                }
            }
        }
    } catch {} finally {
        if ($sr) { try { $sr.Dispose() } catch {} }
        elseif ($fs) { try { $fs.Dispose() } catch {} }
    }
    return $null
}

function Initialize-TodayDone {
    $src = @{}
    # 1) 脚本自己的记录优先
    $saved = Get-DoneMap
    foreach ($k in $saved.Keys) {
        $src[$k] = '完成记录 ' + $saved[$k]
    }
    # 2) 鸣潮 / 异环：ok 框架日志，带完整日期时间，直接卡周期区间。
    #    鸣潮 2026-12-02 起暂时移除，默认不读它的日志/完成记录；
    #    -WithWuwa 或 $EnableWuwa=$true 恢复后才参与判定。
    if ($RunWuwaStage) {
        if (-not $src.ContainsKey('wuwa')) {
            $f = Join-Path $CFG.WuwaLogDir 'ok-script.log'
            $t = Find-SuccessInCycle -Path $f -Pattern 'Successfully Executed Task' -CycleStart $cycleStart -CycleEnd $CycleEnd
            if ($t) { $src['wuwa'] = "ok-ww 日志 $t"; Set-Done 'wuwa' -At $t }
        }
    } else {
        $src.Remove('wuwa')
    }
    if (-not $src.ContainsKey('nte')) {
        $f = Join-Path $CFG.NteLogDir 'ok-script.log'
        $t = Find-SuccessInCycle -Path $f -Pattern 'Successfully Executed Task' -CycleStart $cycleStart -CycleEnd $CycleEnd
        if ($t) { $src['nte'] = "ok-nte 日志 $t"; Set-Done 'nte' -At $t }
    }
    if ($RunSpStage) {
        if (-not $src.ContainsKey('sp')) {
            $f = $CFG.SpLogFile
            $t = Find-SuccessInCycle -Path $f -Pattern '日常结束 ·' -CycleStart $cycleStart -CycleEnd $CycleEnd
            if (-not $t) {
                $t = Find-SuccessInCycle -Path $f -Pattern '已进入大世界 · 任务完成' -CycleStart $cycleStart -CycleEnd $CycleEnd
            }
            if ($t) { $src['sp'] = "ok-sp 日志 $t"; Set-Done 'sp' -At $t }
        }
    } else {
        $src.Remove('sp')
    }
    # 3) 绝区零：2026-12-02 起暂时移除，默认不进日常，也不读它的日志/完成记录；
    #    -WithZZZ 或 $EnableZZZ=$true 恢复后才参与判定。
    #    log.txt 不带日期，用文件最后修改日期当日期；只认「执行成功」那一行。
    if ($RunZzzStage) {
        if (-not $src.ContainsKey('zzz')) {
            $f = $CFG.ZzzLogFile
            $t = Find-SuccessInCycle -Path $f -Pattern '执行成功 返回状态 全部结束' -CycleStart $cycleStart -CycleEnd $CycleEnd
            if ($t) { $src['zzz'] = "OneDragon 日志 $t"; Set-Done 'zzz' -At $t }
        }
    } else {
        $src.Remove('zzz')
    }
    # 4) 崩铁没有"跑完"标记，只在主流程里结合 src 进程存活判断
    return $src
}

if ($ClearToday -and (Test-Path -LiteralPath $DoneFile)) {
    try { Remove-Item -LiteralPath $DoneFile -Force } catch {}
}
$doneMap = @{}
# -ClearToday 时不再扫游戏日志，否则刚删掉的记录会被日志立刻补回来
if (-not $Force -and -not $ClearToday) { $doneMap = Initialize-TodayDone }

# ============================ 自检 ============================
if ($SelfTest) {
    Write-Banner
    Write-Log '自检模式：只检查环境，不启动任何游戏' 'STEP'
    $checks = @(
        @{ n = '鸣潮 ok-ww 内嵌 Python'; p = $CFG.WuwaPython },
        @{ n = '鸣潮 游戏本体';          p = $CFG.WuwaGameExe },
        @{ n = '鸣潮 main.py';           p = (Join-Path $CFG.WuwaWorkDir 'main.py') },
        @{ n = '鸣潮 日志目录';          p = $CFG.WuwaLogDir },
        @{ n = '鸣潮 自动点击器';        p = $CFG.WuwaClickHelper },
        @{ n = '鸣潮 点击器 Python';     p = $CFG.WuwaClickPython },
        @{ n = '鸣潮 画面检测脚本';      p = $CFG.WuwaStateHelper },
        @{ n = '鸣潮 登录点击脚本';      p = $CFG.WuwaLoginHelper },
        @{ n = '鸣潮 登录按钮模板';      p = (Join-Path $Root 'login-connect-tpl.png') },
        @{ n = '鸣潮 画面检测 Python';   p = $CFG.WuwaStatePython },
        @{ n = '绝区零 OneDragon 启动器'; p = $CFG.ZzzExe },
        @{ n = '绝区零 OneDragon 日志';  p = $CFG.ZzzLogDir },
        @{ n = '绝区零 启动点击器';      p = $CFG.ZzzClickHelper },
        @{ n = '绝区零 点击器 Python';   p = $CFG.ZzzClickPython },
        @{ n = '绝区零 游戏本体';        p = 'D:\ZenlessZoneZero Game\ZenlessZoneZero.exe' },
        @{ n = '崩铁 src.exe';           p = $CFG.SrcExe },
        @{ n = '崩铁 SRC 日志目录';      p = $CFG.SrcLogDir },
        @{ n = '崩铁 deploy.yaml';       p = $CFG.SrcDeploy },
        @{ n = 'MuMu 管理器';            p = $CFG.MuMuMgr }
    )
    if ($RunNteStage) {
        $checks += @(
            @{ n = '异环 ok-nte 内嵌 Python'; p = $CFG.NtePython },
            @{ n = '异环 main.py';           p = (Join-Path $CFG.NteWorkDir 'main.py') },
            @{ n = '异环 日志目录';          p = $CFG.NteLogDir }
        )
    }
    if ($RunSpStage) {
        $checks += @(
            @{ n = '白银之城 ok-sp 内嵌 Python'; p = $CFG.SpPython },
            @{ n = '白银之城 ok-sp app.py';      p = $CFG.SpScript },
            @{ n = '白银之城 ok-sp 配置文件';    p = $CFG.SpConfig },
            @{ n = '白银之城 官方启动器';        p = $CFG.SpLauncherExe }
        )
    }
    $bad = 0
    foreach ($c in $checks) {
        if (Test-Path $c.p) { Write-Log ("  OK   " + $c.n) 'OK' }
        else { Write-Log ("  缺失 " + $c.n + " -> " + $c.p) 'ERROR'; $bad++ }
    }
    Write-Log ("  绝区零阶段    : " + $(if ($RunZzzStage) { '启用' } else { '暂时移除（路径仍检查，独立测试入口要用）' })) 'INFO'
    Write-Log ("  白银之城阶段  : " + $(if ($RunSpStage)  { '启用' } else { '停用' })) 'INFO'
    Write-Log ("  鸣潮阶段      : " + $(if ($RunWuwaStage) { '启用' } else { '暂时移除（路径仍检查，独立测试入口要用）' })) 'INFO'
    Write-Log ("管理员权限：" + (Test-IsAdmin)) 'INFO'
    Write-Log '当前进程状态：' 'INFO'
    Write-Log ("  OneDragon     : " + (Test-AppAliveByBase -BaseDir $CFG.ZzzBase -ExtraProcNames @($CFG.ZzzProc))) 'INFO'
    Write-Log ("  绝区零        : " + (Test-ProcAlive $CFG.ZzzGame)) 'INFO'
    Write-Log ("  MuMu 模拟器   : " + (Test-ProcAlive $CFG.MuMuDevice)) 'INFO'
    Write-Log ("  SRC           : " + (Test-ProcAlive 'src')) 'INFO'
    Write-Log ("  鸣潮          : " + (Test-ProcAlive 'Client-Win64-Shipping')) 'INFO'
    if ($RunNteStage) { Write-Log ("  异环          : " + (Test-ProcAlive 'HTGame')) 'INFO' }
    if ($RunSpStage)  { Write-Log ("  白银之城      : " + (Test-AnyProcAlive $CFG.SpGame)) 'INFO' }
    Write-Log ("今日完成记录文件  : " + $DoneFile) 'INFO'
    if ($doneMap.Count -eq 0) { Write-Log '今日完成记录      : 无' 'INFO' }
    else { foreach ($k in ($doneMap.Keys | Sort-Object)) { Write-Log ("  $k = " + $doneMap[$k]) 'INFO' } }
    Write-Host ''
    if ($bad -eq 0) { Write-Log '自检通过' 'OK' } else { Write-Log "自检发现 $bad 项问题" 'ERROR' }
    Wait-Key
    exit 0
}

# ============================ 主流程 ============================
$script:Results = [ordered]@{}

Write-Banner
Write-Log "运行日志：$RunLog" 'INFO'

if (-not (Test-IsAdmin)) {
    Write-Log '当前没有管理员权限，游戏自动化会失败！请通过「一键日常.bat」启动。' 'ERROR'
    Wait-Key -Text '按任意键退出...' -Color 'Yellow'
    exit 1
}

Write-Log '管理员权限：已确认' 'OK'
if ($ClearToday) {
    Write-Log '已清除今日完成记录，本次按全新一天运行' 'WARN'
} elseif ($Force) {
    Write-Log '已指定 -Force：忽略今日完成记录，全部重跑' 'WARN'
} elseif ($doneMap.Count -gt 0) {
    Write-Log ('今日已完成：' + (($doneMap.Keys | Sort-Object) -join '、') + '（这些会跳过）') 'INFO'
}
Write-Host ''

$t0 = Get-Date

# 本次真正要跑的阶段。阶段编号按这个动态算，跳过/停用的不占号。
$planned = @()
if ($RunZzzStage  -and -not $doneMap.ContainsKey('zzz'))  { $planned += '绝区零' }
if ($RunNteStage  -and -not $doneMap.ContainsKey('nte'))  { $planned += '异环' }
if ($RunSpStage   -and -not $doneMap.ContainsKey('sp'))   { $planned += '白银之城' }
if ($RunWuwaStage -and -not $doneMap.ContainsKey('wuwa')) { $planned += '鸣潮' }
# 崩铁是"启动后保持运行"：今天启动过且 src 还在，就没必要再拉一次
$srcStillRunning = (Test-ProcAlive $CFG.SrcProc)
if (-not $SkipSRC -and -not ($doneMap.ContainsKey('src') -and $srcStillRunning)) { $planned += '崩铁' }
$stageTotal = [Math]::Max($planned.Count, 1)
$stageNo = 0

$flowText = '本次流程：' + ($planned -join ' -> ')
if ($planned.Count -eq 0) { $flowText = '本次没有要执行的阶段（今日均已完成）' }
$offList = @()
if (-not $RunZzzStage) {
    if ($SkipZZZ) { $offList += '绝区零(已用 -SkipZZZ 跳过)' }
    else { $offList += '绝区零(加 -WithZZZ 恢复)' }
}
if (-not $RunWuwaStage) {
    if ($SkipWuwa) { $offList += '鸣潮(已用 -SkipWuwa 跳过)' }
    else { $offList += '鸣潮(加 -WithWuwa 恢复)' }
}
if (-not $RunNteStage) {
    if ($SkipNte) { $offList += '异环(已用 -SkipNte 跳过)' }
    else { $offList += '异环(加 -WithNte 恢复)' }
}
if (-not $RunSpStage) {
    if ($SkipSp) { $offList += '白银之城(已用 -SkipSp 跳过)' }
    else { $offList += '白银之城(加 -WithSp 恢复)' }
}
if ($offList.Count -gt 0) { $flowText += '（暂时停用：' + ($offList -join '、') + '）' }
Write-Log $flowText 'INFO'

# ---------- 绝区零（2026-12-02 起暂时移除，保留代码与独立测试入口） ----------
if ($SkipZZZ) {
    Write-Log '已跳过绝区零阶段' 'WARN'
    $script:Results['绝区零 一条龙'] = '跳过'
} elseif (-not $EnableZZZ -and -not $WithZZZ) {
    Write-Log '绝区零已暂时移除，一键日常不再运行（加 -WithZZZ 临时恢复一次，或把 $EnableZZZ 改成 $true 长期恢复）' 'WARN'
    $script:Results['绝区零 一条龙'] = '停用'
} elseif ($doneMap.ContainsKey('zzz')) {
    Write-Log ('  绝区零今天已跑过（' + $doneMap['zzz'] + '），跳过，直接下一个') 'OK'
    $script:Results['绝区零 一条龙'] = '今日已完成'
} else {
    $stageNo++
    Write-Log "【${stageNo}/${stageTotal}】绝区零 · 一条龙" 'HEAD'
    $r = Invoke-ZZZStage -TimeoutMin $ZzzTimeoutMin
    $script:Results['绝区零 一条龙'] = Convert-Result $r
    if ($r -eq 'success') { Set-Done 'zzz' }
    Write-Host ''
}

# ---------- 异环（暂时停用，代码原样保留，放开开关即恢复） ----------
if ($RunNteStage -and $doneMap.ContainsKey('nte')) {
    Write-Log ('  异环今天已跑过（' + $doneMap['nte'] + '），跳过') 'OK'
    $script:Results['异环 日常任务'] = '今日已完成'
} elseif ($RunNteStage) {
    $stageNo++
    Write-Log "【${stageNo}/${stageTotal}】异环 · 日常任务" 'HEAD'
    $r = Invoke-AppTask -Label 'ok-nte（异环）' -PythonExe $CFG.NtePython -WorkDir $CFG.NteWorkDir `
                        -LogDir $CFG.NteLogDir -BaseDir $CFG.NteBase -TaskIndex $CFG.NteTask -TimeoutMin $NteTimeoutMin `
                        -GameProc $CFG.NteGame -NoForeground
    Close-Game -GameProcs (@($CFG.NteGame) + $CFG.NteLauncher) -WaitSec 90
    Stop-AppTree -BaseDir $CFG.NteBase -Label 'ok-nte'
    $script:Results['异环 日常任务'] = Convert-Result $r
    if ($r -eq 'success') { Set-Done 'nte' }
    Write-Host ''
}

# ---------- 白银之城（ok-sp 每日任务，完成后自动关闭游戏与助手） ----------
if ($SkipSp) {
    Write-Log '已跳过白银之城阶段' 'WARN'
    $script:Results['白银之城 每日任务'] = '跳过'
} elseif (-not $EnableSp -and -not $WithSp) {
    Write-Log '白银之城已停用（加 -WithSp 临时恢复一次）' 'WARN'
    $script:Results['白银之城 每日任务'] = '停用'
} elseif ($doneMap.ContainsKey('sp')) {
    Write-Log ('  白银之城今天已跑过（' + $doneMap['sp'] + '），跳过，直接下一个') 'OK'
    $script:Results['白银之城 每日任务'] = '今日已完成'
} else {
    $stageNo++
    Write-Log "【${stageNo}/${stageTotal}】白银之城 · 每日任务" 'HEAD'
    $r = Invoke-SpStage -TimeoutMin $SpTimeoutMin
    Close-Game -GameProcs ($CFG.SpGame + $CFG.SpLauncher) -WaitSec 30
    Stop-AppTree -BaseDir $CFG.SpLauncherDir -Label '白银之城启动器' -ProcNames $CFG.SpLauncher
    Stop-AppTree -BaseDir $CFG.SpBase -Label 'ok-sp' -ProcNames @('ok-sp')
    $script:Results['白银之城 每日任务'] = Convert-Result $r
    if ($r -eq 'success') { Set-Done 'sp' }
    Write-Host ''
}

# ---------- 鸣潮（等游戏起来后再点每日任务，完成后自行退出） ----------
if ($SkipWuwa) {
    Write-Log '已跳过鸣潮阶段' 'WARN'
    $script:Results['鸣潮 每日任务'] = '跳过'
} elseif (-not $EnableWuwa -and -not $WithWuwa) {
    Write-Log '鸣潮已暂时移除，一键日常不再运行（加 -WithWuwa 临时恢复一次，或把 $EnableWuwa 改成 $true 长期恢复）' 'WARN'
    $script:Results['鸣潮 每日任务'] = '停用'
} elseif ($doneMap.ContainsKey('wuwa')) {
    Write-Log ('  鸣潮今天已跑过（' + $doneMap['wuwa'] + '），跳过，直接下一个') 'OK'
    $script:Results['鸣潮 每日任务'] = '今日已完成'
} else {
    $stageNo++
    Write-Log "【${stageNo}/${stageTotal}】鸣潮 · 每日任务" 'HEAD'
    # 先启动鸣潮游戏本体，等就绪后再启动 ok-ww 并点「运行任务」按钮；
    # 任务完成后按日志判定，成功等待自退，超时再兜底清理。
    $r = Invoke-WuwaTask -TimeoutMin $WuwaTimeoutMin
    $script:Results['鸣潮 每日任务'] = Convert-Result $r
    if ($r -eq 'success') { Set-Done 'wuwa' }
    Write-Host ''
}

# ---------- 崩铁 ----------
if ($SkipSRC) {
    Write-Log '已跳过崩铁阶段' 'WARN'
    $script:Results['崩铁 每日任务'] = '跳过'
} elseif ($doneMap.ContainsKey('src') -and $srcStillRunning) {
    Write-Log ('  崩铁今天已启动过（' + $doneMap['src'] + '），SRC 仍在运行，跳过') 'OK'
    $script:Results['崩铁 每日任务'] = '今日已完成'
} else {
    $stageNo++
    Write-Log "【${stageNo}/${stageTotal}】崩铁 · 每日任务（SRC + MuMu，跑完不关闭）" 'HEAD'
    $r = Invoke-SRCStage
    $script:Results['崩铁 每日任务'] = Convert-Result $r
    if ($r -eq 'started' -or $r -eq 'running') { Set-Done 'src' }
    Write-Host ''
}

# ---------- 总结 ----------
$cost = (Get-Date) - $t0
Write-Host '  ============================================================' -ForegroundColor DarkCyan
Write-Host '                         全 部 结 束' -ForegroundColor Cyan
Write-Host '  ============================================================' -ForegroundColor DarkCyan
Write-Host ''
foreach ($k in $script:Results.Keys) {
    $v = $script:Results[$k]
    $c = if ($v -eq '完成' -or $v -eq '已启动(后台运行)' -or $v -eq '已在运行') { 'Green' }
         elseif ($v -eq '今日已完成') { 'Cyan' }
         elseif ($v -eq '跳过' -or $v -eq '封禁中-跳过' -or $v -eq '崩溃-跳过' -or $v -eq '进游戏超时') { 'DarkGray' }
         else { 'Yellow' }
    Write-Host ("    {0,-18} : {1}" -f $k, $v) -ForegroundColor $c
}
Write-Host ''
Write-Host ("    总耗时：{0} 分 {1} 秒" -f [int]$cost.TotalMinutes, $cost.Seconds) -ForegroundColor DarkGray
Write-Host ''

$allOk = $true
foreach ($k in $script:Results.Keys) {
    $v = $script:Results[$k]
    if ($v -ne '完成' -and $v -ne '跳过' -and $v -ne '封禁中-跳过' -and $v -ne '崩溃-跳过' -and $v -ne '进游戏超时' -and $v -ne '停用' -and $v -ne '今日已完成' -and $v -ne '已启动(后台运行)' -and $v -ne '已在运行') { $allOk = $false }
}
if ($allOk) {
    if ($planned.Count -eq 0) {
        Write-Host '    今天这些游戏都已经跑过了，没有需要重复执行的（-Force 可强制重跑）。' -ForegroundColor Green
    } elseif ($planned -contains '崩铁') {
        if ($planned.Count -eq 1) {
            Write-Host '    崩铁已启动，SRC 和模拟器保持运行（用完请自行关闭）。' -ForegroundColor Green
        } else {
            Write-Host '    全部完成。前面的游戏已关闭，崩铁 SRC 和模拟器保持运行。' -ForegroundColor Green
        }
    } else {
        Write-Host '    全部完成。本次运行的游戏和软件均已关闭。' -ForegroundColor Green
    }
} else {
    Write-Host '    有阶段未正常完成，请查看上方日志或 logs 目录。' -ForegroundColor Yellow
}

# 桌面 bat 传 -AutoClose：只在全部成功时自动关窗；失败时仍停住让人看报错。
if ($AutoClose -and $allOk) {
    Write-Log '流程成功结束，窗口即将自动关闭。' 'INFO'
    Start-Sleep -Milliseconds 1200
    exit 0
}
Wait-Key
