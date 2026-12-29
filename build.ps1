<#
.SYNOPSIS
    一键重新构建桌面程序并替换 app\一键日常.exe。
.DESCRIPTION
    默认产出「依赖框架版」单文件 exe（体积小，需要本机装有 .NET 7 桌面运行时）。
    加 -SelfContained 产出免装运行时的版本（体积大）。
    加 -Preview 用 asInvoker 测试清单构建到 tmp-ui\，双击不弹 UAC，方便只看界面。
.EXAMPLE
    .\build.ps1
    .\build.ps1 -SelfContained
    .\build.ps1 -Preview
#>
[CmdletBinding()]
param(
    [switch]$SelfContained,
    [switch]$Preview
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

$Root = $PSScriptRoot
$Proj = Join-Path $Root 'gui\DailyRunner.csproj'

if ($Preview) {
    $Out = Join-Path $Root 'tmp-ui'
    $Manifest = Join-Path $Root 'gui\test.manifest'
    $Level = 'asInvoker'
} else {
    $Out = Join-Path $Root 'app'
    $Manifest = Join-Path $Root 'gui\app.manifest'
    $Level = 'requireAdministrator'
}

Write-Host "构建中：SelfContained=$SelfContained  执行级别=$Level" -ForegroundColor Cyan

# 目标 exe 正在运行时无法覆盖，先给出可读提示而不是 MSB4018
$target = Join-Path $Out '一键日常.exe'
if (Test-Path -LiteralPath $target) {
    try {
        $fs = [IO.File]::Open($target, 'Open', 'ReadWrite', 'None')
        $fs.Close()
    } catch {
        throw "「一键日常」正在运行，请先关闭窗口再构建（$target）"
    }
}

# 单文件打包会把内嵌清单一起缓存在 obj/ 里，只改 -p:ApplicationManifest 不会重新嵌入，
# 结果就是"正式版带 asInvoker / 预览版带 requireAdministrator"。构建前先清 obj/bin。
foreach ($d in @((Join-Path $Root 'gui\obj'), (Join-Path $Root 'gui\bin'))) {
    if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }
}

$args1 = @(
    'publish', $Proj, '-c', 'Release', '-r', 'win-x64',
    '--self-contained', $(if ($SelfContained) { 'true' } else { 'false' }),
    '-p:PublishSingleFile=true',
    "-p:ApplicationManifest=$Manifest",
    '-o', $Out
)
& dotnet @args1
if ($LASTEXITCODE -ne 0) { throw "dotnet publish 失败（$LASTEXITCODE）" }

$exe = Join-Path $Out '一键日常.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw "没找到产出：$exe" }
Remove-Item (Join-Path $Out '一键日常.pdb') -Force -ErrorAction SilentlyContinue

# 读回内嵌清单，确认执行级别没被悄悄改掉
Add-Type @'
using System;using System.Runtime.InteropServices;using System.Text;
public static class Res{
// 显式 Unicode：exe 名含中文，ANSI 封送在非 936 代码页上会变 '?' 导致加载失败
[DllImport("kernel32.dll",SetLastError=true,CharSet=CharSet.Unicode)] static extern IntPtr LoadLibraryEx(string f,IntPtr h,uint fl);
[DllImport("kernel32.dll")] static extern IntPtr FindResource(IntPtr m,IntPtr n,IntPtr t);
[DllImport("kernel32.dll")] static extern IntPtr LoadResource(IntPtr m,IntPtr r);
[DllImport("kernel32.dll")] static extern IntPtr LockResource(IntPtr d);
[DllImport("kernel32.dll")] static extern uint SizeofResource(IntPtr m,IntPtr r);
[DllImport("kernel32.dll")] static extern bool FreeLibrary(IntPtr m);
public static string M(string p){IntPtr m=LoadLibraryEx(p,IntPtr.Zero,0x12);if(m==IntPtr.Zero)return "LOADFAIL:"+Marshal.GetLastWin32Error();
try{IntPtr r=FindResource(m,new IntPtr(1),new IntPtr(24));if(r==IntPtr.Zero)return "NO_MANIFEST";
byte[] b=new byte[SizeofResource(m,r)];Marshal.Copy(LockResource(LoadResource(m,r)),b,0,b.Length);
return Encoding.UTF8.GetString(b);}finally{FreeLibrary(m);} } }
'@
$txt = [Res]::M((Resolve-Path -LiteralPath $exe).Path)
if ($txt -notmatch "level=`"$Level`"") {
    Write-Host "警告：内嵌清单不是 $Level" -ForegroundColor Yellow
} else {
    Write-Host "清单校验通过：$Level" -ForegroundColor Green
}

$size = [math]::Round((Get-Item -LiteralPath $exe).Length / 1KB, 1)
Write-Host ("完成：{0}  ({1} KB)" -f $exe, $size) -ForegroundColor Green
if (-not $Preview) {
    Write-Host '双击桌面「一键日常」快捷方式即可使用新版本。' -ForegroundColor Cyan
}
