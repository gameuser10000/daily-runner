<#
    鸣潮 ok-ww「每日任务到底起没起来」独立测试

    由  单项测试\测试鸣潮启动.bat  双击调用。
    特点：
      * 不写 logs\done-*.txt，不影响正式一键日常的「今日已完成」判定
      * 不改 run-daily.ps1、不跑完整条日常，可以反复测
      * 自动启动 ok-ww（用修好的任务类名参数）-> 必要时真去点「运行任务」按钮
        -> 盯日志判断每日任务是否真正开始 -> 打印 PASS / FAIL 和原因
      * 详细过程写到 logs\test-wuwa-<时间>.log，方便发回排查

    参数：
      -MonitorSec N   最多观察 N 秒（默认 240）
      -NoClick        只观察、不点按钮（用来对比：参数本身是否就够了）
      -Keep           结束后不询问、直接保留 ok-ww 与游戏界面
#>
[CmdletBinding()]
param(
    [int]$MonitorSec = 240,
    [switch]$NoClick,
    [switch]$Keep
)

$ErrorActionPreference = 'Continue'
$Root   = $PSScriptRoot
$LogDir = Join-Path $Root 'logs'
if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
$TestLog = Join-Path $LogDir ('test-wuwa-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')

# ---- 路径与 run-daily.ps1 的 CFG 保持一致 ----
$Pyw      = 'D:\APP\ok-ww\data\apps\ok-ww\python\pythonw.exe'
$Py       = 'D:\APP\ok-ww\data\apps\ok-ww\python\python.exe'
$Wd       = 'D:\APP\ok-ww\data\apps\ok-ww\working'
$Main     = Join-Path $Wd 'main.py'
$AppLog   = Join-Path $Wd 'logs\ok-script.log'
$Clicker  = Join-Path $Root 'click-run-task.py'
$TaskName = 'src.task.DailyTask.DailyTask'

$PASS_RE = 'DailyTask:|TaskExecutor:start execute|Successfully Executed Task'
$FAIL_RE = 'was cancelled while the game was starting'
$NOFRAME = 'no frame|未连接|did not produce a frame|Game window is not connected'
$KEY_RE  = 'start runtime with task|DailyTask:|start execute|was cancelled|' +
           'Successfully Executed Task|exception stopped|Start task failed|' +
           'no frame|未连接|ERROR'

function Say {
    param([string]$Text, [string]$Tag = '')
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Text
    switch ($Tag) {
        'OK'   { Write-Host $line -ForegroundColor Green }
        'BAD'  { Write-Host $line -ForegroundColor Red }
        'WARN' { Write-Host $line -ForegroundColor Yellow }
        'STEP' { Write-Host $line -ForegroundColor Cyan }
        default { Write-Host $line }
    }
    try { Add-Content -Path $TestLog -Value $line -Encoding UTF8 } catch {}
}

function Clear-Before {
    # 只清 ok-ww 自己的 pythonw，避免误杀别的 pythonw 进程
    try {
        Get-Process -Name 'pythonw' -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowTitle -like '*OK-WW*' } |
            ForEach-Object { & taskkill.exe /F /T /PID $_.Id 2>&1 | Out-Null }
    } catch {}
    foreach ($n in @('Client-Win64-Shipping', 'Wuthering Waves')) {
        if (Get-Process -Name $n -ErrorAction SilentlyContinue) {
            Say ('  清理残留进程：' + $n) ''
            & taskkill.exe /F /T /IM ($n + '.exe') 2>&1 | Out-Null
        }
    }
}

function Bring-GameFront {
    # WGC 抓帧要求游戏窗口可见；把鸣潮窗口还原并切到前台
    try {
        if (-not ('WbTest.U' -as [type])) {
            Add-Type -Namespace WbTest -Name U -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool IsIconic(System.IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h, int c);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
'@ -ErrorAction SilentlyContinue
        }
        $gp = Get-Process -Name 'Client-Win64-Shipping' -ErrorAction SilentlyContinue |
              Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        if (-not $gp) { return $false }
        if ([WbTest.U]::IsIconic($gp.MainWindowHandle)) {
            [WbTest.U]::ShowWindow($gp.MainWindowHandle, 9) | Out-Null
        }
        [WbTest.U]::SetForegroundWindow($gp.MainWindowHandle) | Out-Null
        return $true
    } catch { return $false }
}

function Click-RunButton {
    # 返回 @{ Ok = 布尔; Msg = 说明 }，不用 [ref]，避免作用域/绑定歧义
    try {
        $raw = & $Py $Clicker --wait 25 2>&1
        $txt = ($raw | Out-String)
        $line = @($txt -split "`r?`n" | Where-Object { $_ -match '^\s*\{' }) | Select-Object -Last 1
        if (-not $line) {
            return [pscustomobject]@{ Ok = $false; Msg = '点击器无有效输出' }
        }
        $j = $line | ConvertFrom-Json
        if ($j.ok) {
            return [pscustomobject]@{
                Ok  = $true
                Msg = ('已点击「运行任务」按钮 屏幕坐标=(' + $j.x + ',' + $j.y + ') ' + $j.msg)
            }
        }
        return [pscustomobject]@{ Ok = $false; Msg = ('点击器未成功：' + $j.msg) }
    } catch {
        return [pscustomobject]@{ Ok = $false; Msg = ('点击器异常：' + $_.Exception.Message) }
    }
}

Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
Write-Host '       鸣潮 每日任务启动测试（独立，不影响一键日常）' -ForegroundColor Cyan
Write-Host '  ============================================================' -ForegroundColor Cyan
Say ('详细日志：' + $TestLog) ''
Say '纯测试：不写今日完成记录、不改正式流程、不跑完整条日常。' ''
Write-Host ''

# ---------------- 1. 环境检查 ----------------
Say '[1/4] 检查环境' 'STEP'
$isAdmin = (New-Object Security.Principal.WindowsPrincipal(
              [Security.Principal.WindowsIdentity]::GetCurrent()
            )).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Say ('  管理员权限：' + $isAdmin) $(if ($isAdmin) { 'OK' } else { 'WARN' })
if (-not $isAdmin) {
    Say '  非管理员可能点不动提权的 OK-WW 窗口（UIPI），建议用 bat 自提权启动' 'WARN'
}

$missing = @()
foreach ($p in @($Pyw, $Py, $Main, $AppLog, $Clicker)) {
    if (-not (Test-Path $p)) { $missing += $p }
}
if ($missing.Count -gt 0) {
    foreach ($m in $missing) { Say ('  缺失：' + $m) 'BAD' }
    Say '环境不完整，测试中止' 'BAD'
    if (-not $Keep) { Read-Host '按回车关闭' | Out-Null }
    exit 1
}
Say '  ok-ww / 内嵌 Python / 日志 / 点击器 均存在' 'OK'

# ---------------- 2. 清残留并启动 ----------------
Say '[2/4] 清理残留并启动 ok-ww' 'STEP'
Clear-Before
Start-Sleep -Seconds 2

$offset = (Get-Item $AppLog).Length
$argLine = '"{0}" -t {1} -e' -f $Main, $TaskName
Say ('  启动参数：-t ' + $TaskName + ' -e') ''
Say '  （3.8.0 用数字序号会被 pending 机制取消，必须传任务类名）' ''
try {
    $proc = Start-Process -FilePath $Pyw -ArgumentList $argLine -WorkingDirectory $Wd -PassThru
    Say ('  ok-ww 已启动，PID=' + $proc.Id) 'OK'
} catch {
    Say ('  启动失败：' + $_.Exception.Message) 'BAD'
    if (-not $Keep) { Read-Host '按回车关闭' | Out-Null }
    exit 1
}

# ---------------- 3. 监控日志 ----------------
Say ('[3/4] 观察日志（最多 ' + $MonitorSec + ' 秒），判断每日任务是否真正开始') 'STEP'
Say '  判定标记：TaskExecutor DailyTask:  /  TaskExecutor:start execute' ''
if ($NoClick) {
    Say '  本次为 -NoClick 模式：只观察，不点按钮' 'WARN'
} else {
    Say '  若 45 秒后仍未开始，会自动点一次右侧蓝色「运行任务」按钮' ''
}
Write-Host ''

$startAt     = Get-Date
$lastBeat    = Get-Date
$lastFrontAt = (Get-Date).AddSeconds(-30)
$clickTimes  = 0
$lastClickAt = $startAt
$clickInfo   = @()
$sawCancel   = $false
$sawNoFrame  = $false
$verdict     = ''
$passLine    = ''
$keyLines    = New-Object 'System.Collections.Generic.List[string]'
$neverRead   = $true
$appProc     = $proc

while (((Get-Date) - $startAt).TotalSeconds -lt $MonitorSec) {
    Start-Sleep -Seconds 2
    $elapsed = [int]((Get-Date) - $startAt).TotalSeconds

    # --- 读新增日志（FileShare.ReadWrite，游戏正在写也能读）---
    try {
        $fs = [System.IO.File]::Open($AppLog, [System.IO.FileMode]::Open,
                                    [System.IO.FileAccess]::Read,
                                    [System.IO.FileShare]::ReadWrite)
        $len = $fs.Length
        if ($len -lt $offset) {
            $offset = 0
            Say ('  [' + $elapsed + 's] 检测到日志轮转（新文件更短），重置读取位置') 'WARN'
        }
        if ($len -gt $offset) {
            $fs.Seek($offset, [System.IO.SeekOrigin]::Begin) | Out-Null
            $sr = New-Object System.IO.StreamReader($fs)
            $chunk = $sr.ReadToEnd()
            $sr.Close()
            $fs.Close()
            $offset = $len
            $neverRead = $false
            foreach ($ln in ($chunk -split "`r?`n")) {
                $t = $ln.Trim()
                if (-not $t) { continue }
                if ($t -match $KEY_RE -and $keyLines.Count -lt 30) { $keyLines.Add($t) }
                if ($t -match $FAIL_RE) { $sawCancel = $true }
                if ($t -match $NOFRAME) { $sawNoFrame = $true }
                if (-not $verdict -and $t -match $PASS_RE) {
                    $verdict  = 'PASS'
                    $passLine = $t
                }
            }
        } else {
            $fs.Close()
        }
    } catch {}

    if ($verdict -eq 'PASS') {
        Say ('  [' + $elapsed + 's] 检测到任务真正开始执行！') 'OK'
        break
    }

    # --- 游戏窗口置前，避免 WGC 抓不到画面误判 ---
    if (($sawNoFrame -or $elapsed -ge 60) -and
        ((Get-Date) - $lastFrontAt).TotalSeconds -ge 20) {
        $lastFrontAt = Get-Date
        if (Bring-GameFront) {
            Say ('  [' + $elapsed + 's] 已把鸣潮窗口切到前台（WGC 需要可见窗口）') 'WARN'
        }
    }

    # --- 看门狗：没起来就真的去点按钮（最多 2 次，间隔 45 秒）---
    if (-not $NoClick -and $clickTimes -lt 2) {
        $due = (($sawCancel -and $elapsed -ge 15) -or ($elapsed -ge 45))
        if ($due -and ((Get-Date) - $lastClickAt).TotalSeconds -ge 45) {
            $clickTimes++
            $lastClickAt = Get-Date
            Say ('  [' + $elapsed + 's] 任务仍未开始，第 ' + $clickTimes + ' 次自动点击「运行任务」按钮...') 'WARN'
            $res = Click-RunButton
            $clickInfo += $res.Msg
            if ($res.Ok) { Say '  按钮点击完成，继续观察日志' 'OK' }
            else         { Say ('  ' + $res.Msg) 'WARN' }
        }
    }

    if (((Get-Date) - $lastBeat).TotalSeconds -ge 30) {
        $lastBeat = Get-Date
        Say ('  [' + $elapsed + 's] 仍在观察...（已读日志=' + (-not $neverRead) +
             '，取消标记=' + $sawCancel + '，点击次数=' + $clickTimes + '）') ''
    }
}

# ---------------- 4. 结论 ----------------
Say '[4/4] 测试结论' 'STEP'
Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
if ($verdict -eq 'PASS') {
    Write-Host '   测试结果：PASS  —— 每日任务已真正启动' -ForegroundColor Green
    Say '  PASS：检测到任务执行标记' 'OK'
    Say ('  标记行：' + $passLine) ''
    if ($clickTimes -gt 0 -and $clickInfo.Count -gt 0) {
        Say '  注意：本次是「自动点按钮」之后才起来的，说明参数路径仍需点击兜底' 'WARN'
    } else {
        Say '  参数修好后无需点按钮，任务自行启动（3.8.0 取消 bug 已绕开）' 'OK'
    }
} else {
    Write-Host '   测试结果：FAIL  —— 每日任务没有启动' -ForegroundColor Red
    if ($sawCancel) {
        Say '  原因：日志出现 "DailyTask was cancelled while the game was starting"' 'BAD'
        Say '        即 ok-ww 3.8.0 的取消 bug 复现（任务类名参数没生效，或启动方式被覆盖）' 'BAD'
    } elseif ($neverRead) {
        Say '  原因：整个观察期一行新日志都没读到（监控失联 / 日志轮转 / 进程没起来）' 'BAD'
    } else {
        Say ('  原因：观察 ' + $MonitorSec + ' 秒内没有出现 DailyTask: / start execute 标记') 'BAD'
        if ($sawNoFrame) { Say '        日志里有抓不到画面的记录，检查游戏窗口是否被遮挡 / 独占全屏' 'BAD' }
    }
}
Write-Host '  ------------------------------------------------------------' -ForegroundColor DarkGray
Write-Host ('   按钮点击  : ' + $(if ($NoClick) { '本次 -NoClick，未点击' }
                              elseif ($clickTimes -eq 0) { '未触发（任务在 45 秒前就起来了，或未到触发时点）' }
                              else { ('触发 ' + $clickTimes + ' 次') }))
foreach ($ci in $clickInfo) { Write-Host ('               ' + $ci) }
Write-Host ('   取消标记  : ' + $sawCancel)
Write-Host ('   抓帧异常  : ' + $sawNoFrame)
Write-Host '  ------------------------------------------------------------' -ForegroundColor DarkGray
Write-Host '   关键日志（最多 12 行）：'
$shown = 0
foreach ($kl in $keyLines) {
    if ($shown -ge 12) { break }
    $s = $kl
    if ($s.Length -gt 150) { $s = $s.Substring(0, 150) + '...' }
    Write-Host ('     ' + $s)
    $shown++
}
if ($shown -eq 0) { Write-Host '     （无）' }
Write-Host '  ============================================================' -ForegroundColor Cyan
Write-Host ''
Say ('完整过程日志：' + $TestLog) ''
Write-Host ''

# ---------------- 5. 收尾 ----------------
$keepIt = $Keep
if (-not $Keep) {
    $ans = Read-Host '结束测试？ Y=关闭 ok-ww 和鸣潮（默认，纯测试不跑完） / N=保留界面让它继续跑'
    if ($ans -eq 'N' -or $ans -eq 'n') { $keepIt = $true }
}
if ($keepIt) {
    Say '按你的选择保留 ok-ww 与游戏界面。提示：测试脚本不会写今日完成记录。' 'WARN'
    if ($verdict -eq 'PASS') {
        Say '若让它跑完日常，正式「一键日常.bat」仍会再跑一次鸣潮（因为没有完成记录）。' 'WARN'
    }
} else {
    Say '正在清理 ok-ww / 鸣潮 / 库洛启动器...' ''
    Clear-Before
    Say '已清理。可以再次双击本测试反复验证。' 'OK'
}
Say '测试结束' 'STEP'
