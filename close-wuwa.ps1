#Requires -Version 5.1
<#
    关闭鸣潮 —— 按真实映像路径精确关闭当前运行的鸣潮游戏 / 启动器 / ok-ww 内嵌 Python。
    用 ctypes QueryFullProcessImageNameW 读路径，绕开提权进程在 Get-CimInstance 里 ExecutablePath 为空的问题。
    需管理员权限（由「关闭鸣潮.bat」提权调用）。
#>
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

# 目标：映像路径（小写比较）
$targets = @(
    'd:\wuthering waves\wuthering waves game\client\binaries\win64\client-win64-shipping.exe',
    'd:\app\ok-ww\data\apps\ok-ww\python\pythonw.exe'
).ToLower()

# 额外的按进程名匹配（启动器 Wuthering Waves.exe 路径可能读不到）
$nameTargets = @('wuthering waves.exe', 'client-win64-shipping.exe')

Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class ProcPath {
    const int PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool QueryFullProcessImageNameW(IntPtr h, int flags, StringBuilder name, ref int size);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);
    public static string GetPath(int pid) {
        IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
        if (h == IntPtr.Zero) return "";
        try {
            var sb = new StringBuilder(1024);
            int size = 1024;
            if (QueryFullProcessImageNameW(h, 0, sb, ref size)) return sb.ToString();
            return "";
        } finally { CloseHandle(h); }
    }
}
'@

$matched = @()
foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
    $real = [ProcPath]::GetPath($p.Id)
    $low = $real.ToLower()
    $hit = $false
    foreach ($t in $targets) { if ($low -eq $t) { $hit = $true; break } }
    if (-not $hit) {
        foreach ($n in $nameTargets) { if ($p.ProcessName.ToLower() + '.exe' -eq $n) { $hit = $true; break } }
    }
    if ($hit) { $matched += [pscustomobject]@{ Id = $p.Id; Name = $p.ProcessName; Path = $real } }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if ($matched.Count -eq 0) {
    Write-Host '  没有正在运行的鸣潮 / ok-ww 进程。'
} else {
    $closed = 0
    $failed = 0
    foreach ($m in $matched) {
        Write-Host ("  关闭 PID {0}  {1}  [{2}]" -f $m.Id, $m.Name, $m.Path)
        $ok = $false
        try { & taskkill.exe /F /T /PID $m.Id 2>&1 | Out-Null; if ($LASTEXITCODE -eq 0) { $ok = $true } } catch {}
        if (-not $ok) {
            try { Stop-Process -Id $m.Id -Force -ErrorAction Stop; $ok = $true } catch {}
        }
        if ($ok) { $closed++ } else { $failed++ }
    }
    Start-Sleep -Seconds 2
    if ($failed -eq 0) {
        Write-Host ("  已关闭 {0} 个进程。" -f $closed)
    } else {
        Write-Host ("  成功关闭 {0} 个，失败 {1} 个（多为权限不足）。" -f $closed, $failed)
        if (-not $isAdmin) {
            Write-Host '  当前不是管理员权限：请关闭本窗口，双击「关闭鸣潮.bat」，在弹出的 UAC 窗口点「是」。' -ForegroundColor Yellow
        }
    }
}
