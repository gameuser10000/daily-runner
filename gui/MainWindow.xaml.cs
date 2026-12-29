using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;

namespace DailyRunner
{
    public partial class MainWindow : Window
    {
        [DllImport("dwmapi.dll", PreserveSig = true)]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        private const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
        private const int MaxLogLines = 3000;

        private readonly AppConfig _cfg;
        private readonly DispatcherTimer _elapsedTimer;
        private readonly StringBuilder _rawLog = new();
        private Process? _runningProc;
        private DateTime _runStart;
        private int _logLineCount;
        private bool _isInitializing = true;
        private bool _isSelfTestRun;
        private bool _sawFailureInSummary;
        private bool _userStopped;

        private static SolidColorBrush Hex(string hex) =>
            (SolidColorBrush)new BrushConverter().ConvertFromString(hex)!;

        // Theme-aware semantic log brushes（Telegram 深 / 浅玻璃配色）
        private Brush LogDefault => _cfg.DarkMode ? Hex("#DCE6F0") : Hex("#1B2733");
        private Brush LogMuted   => _cfg.DarkMode ? Hex("#8395A7") : Hex("#8496A6");
        private Brush LogAccent  => _cfg.DarkMode ? Hex("#72B8FF") : Hex("#1E7BCC");
        private Brush LogGreen   => _cfg.DarkMode ? Hex("#5BD690") : Hex("#1B9C57");
        private Brush LogAmber   => _cfg.DarkMode ? Hex("#F3C071") : Hex("#B4761B");
        private Brush LogRed     => _cfg.DarkMode ? Hex("#FF8A8A") : Hex("#C62F35");

        private Brush CardBorderNormal  => (Brush)Application.Current.Resources["BorderHairline"];
        private Brush CardBorderRunning => (Brush)Application.Current.Resources["AccentPrimary"];
        private Brush CardGlowRunning   => (Brush)Application.Current.Resources["AccentSoft"];

        public MainWindow()
        {
            InitializeComponent();
            _cfg = AppConfig.Load();

            SourceInitialized += (_, _) => InitGlass();
            StateChanged += Window_StateChanged;

            ToggleZzz.IsChecked = _cfg.EnableZzz;
            ToggleNte.IsChecked = _cfg.EnableNte;
            ToggleSp.IsChecked = _cfg.EnableSp;
            ToggleWuwa.IsChecked = _cfg.EnableWuwa;
            ToggleSrc.IsChecked = _cfg.EnableSrc;
            ChkAutoClose.IsChecked = _cfg.AutoCloseOnSuccess;
            ChkAutoStart.IsChecked = _cfg.AutoStartOnLaunch;

            TxtScriptPath.Text = _cfg.ScriptPath;
            TxtZzzMin.Text = _cfg.ZzzTimeoutMin.ToString();
            TxtNteMin.Text = _cfg.NteTimeoutMin.ToString();
            TxtSpMin.Text = _cfg.SpTimeoutMin.ToString();
            TxtWuwaMin.Text = _cfg.WuwaTimeoutMin.ToString();

            _elapsedTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            _elapsedTimer.Tick += (_, _) =>
            {
                var span = DateTime.Now - _runStart;
                TimerText.Text = span.TotalHours >= 1
                    ? $"{(int)span.TotalHours:D2}:{span.Minutes:D2}:{span.Seconds:D2}"
                    : $"{span.Minutes:D2}:{span.Seconds:D2}";
            };

            ApplyTheme(_cfg.DarkMode);
            _isInitializing = false;
            RefreshStatus();

            AppendLog($"就绪 · 核心脚本：{_cfg.ScriptPath}", LogMuted);
            Loaded += MainWindow_Loaded;
        }

        private void ApplyTheme(bool dark)
        {
            var res = Application.Current.Resources;
            if (dark)
            {
                // Telegram Night — 深蓝灰玻璃
                res["BgPage"]           = Hex("#0E1621");
                res["GlassFill"]        = Hex("#B01B2735");
                res["GlassFillStrong"]  = Hex("#D922303E");
                res["GlassFillSoft"]    = Hex("#731F2C3A");
                res["GlassBorder"]      = Hex("#3DFFFFFF");
                res["GlassHighlight"]   = Hex("#1FFFFFFF");
                res["BgSurface"]        = Hex("#17212B");
                res["BgSubtle"]         = Hex("#1D2836");
                res["BgTerminal"]       = Hex("#A6101A24");
                res["BgHover"]          = Hex("#253444");
                res["BorderHairline"]   = Hex("#3A4B5C");
                res["BorderStrong"]     = Hex("#516679");
                res["TextPrimary"]      = Hex("#F1F5F8");
                res["TextSecondary"]    = Hex("#B4C2CE");
                res["TextMuted"]        = Hex("#8395A7");
                res["AccentPrimary"]    = Hex("#3390EC");
                res["AccentHover"]      = Hex("#4FA3FF");
                res["AccentPressed"]    = Hex("#2B81D4");
                res["AccentSoft"]       = Hex("#3D3390EC");
                res["Accent2"]          = Hex("#8774E1");
                res["DangerBg"]         = Hex("#E5393F");
                res["DangerHover"]      = Hex("#F0575C");
                res["SwitchOffTrack"]   = Hex("#5C6E80");
                res["SwitchThumb"]      = Hex("#F1F5F8");
                res["GlowAccent"]       = Hex("#663390EC");
                ThemeToggleBtn.Content = "☀ 浅色";
            }
            else
            {
                // Telegram Day — 冷白蓝玻璃
                res["BgPage"]           = Hex("#EAF0F8");
                res["GlassFill"]        = Hex("#A6FFFFFF");
                res["GlassFillStrong"]  = Hex("#CCFFFFFF");
                res["GlassFillSoft"]    = Hex("#73FFFFFF");
                res["GlassBorder"]      = Hex("#66FFFFFF");
                res["GlassHighlight"]   = Hex("#99FFFFFF");
                res["BgSurface"]        = Hex("#FFFFFF");
                res["BgSubtle"]         = Hex("#EDF1F7");
                res["BgTerminal"]       = Hex("#A8FFFFFF");
                res["BgHover"]          = Hex("#DCEBF9");
                res["BorderHairline"]   = Hex("#339AA9BC");
                res["BorderStrong"]     = Hex("#598494A8");
                res["TextPrimary"]      = Hex("#0E1621");
                res["TextSecondary"]    = Hex("#4E5F70");
                res["TextMuted"]        = Hex("#8496A6");
                res["AccentPrimary"]    = Hex("#3390EC");
                res["AccentHover"]      = Hex("#2B81D4");
                res["AccentPressed"]    = Hex("#2470BC");
                res["AccentSoft"]       = Hex("#333390EC");
                res["Accent2"]          = Hex("#8774E1");
                res["DangerBg"]         = Hex("#E5393F");
                res["DangerHover"]      = Hex("#C92F35");
                res["SwitchOffTrack"]   = Hex("#40A6B4C4");
                res["SwitchThumb"]      = Hex("#FFFFFF");
                res["GlowAccent"]       = Hex("#4D3390EC");
                ThemeToggleBtn.Content = "☾ 深色";
            }

            UpdateTitleBarTheme(dark);
            UpdateAdminBadge();
            ApplyGlassLayerTint(dark);
            if (!_isInitializing) RefreshStatus();
        }

        /// <summary>
        /// 挂上系统背景（Acrylic / Mica）后把底板改成半透明，让桌面模糊真正透出来；
        /// 不支持时退回不透明的自绘渐变，界面不会出现黑洞。
        /// </summary>
        private void InitGlass()
        {
            Glass.Apply(this, _cfg.DarkMode);
            ApplyGlassLayerTint(_cfg.DarkMode);
            NoiseLayer.Fill = Glass.Noise(_cfg.DarkMode ? 0.55 : 0.4);
            StartBlobMotion();
            _maxFixHook = Glass.InstallMaximizeFix(this, MinWidth, MinHeight);
        }

        private HwndSourceHook? _maxFixHook;

        private void Window_StateChanged(object? sender, EventArgs e)
        {
            // 最大化时窗口是方角，保留 18 圆角会让四角透出桌面
            BgLayer.CornerRadius = WindowState == WindowState.Maximized ? new CornerRadius(0) : new CornerRadius(18);
        }

        private void ApplyGlassLayerTint(bool dark)
        {
            if (Glass.BackdropLevel == 2)
            {
                // 真模糊：底板只留极淡染色，颗粒感交给 NoiseLayer
                BgLayer.Background = new SolidColorBrush(dark ? Color.FromArgb(0x59, 0x0E, 0x16, 0x21)
                                                              : Color.FromArgb(0x40, 0xFF, 0xFF, 0xFF));
            }
            else if (Glass.BackdropLevel == 1)
            {
                BgLayer.Background = new SolidColorBrush(dark ? Color.FromArgb(0x8C, 0x0E, 0x16, 0x21)
                                                              : Color.FromArgb(0x80, 0xF4, 0xF8, 0xFC));
            }
            else
            {
                var g = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(1, 1) };
                if (dark)
                {
                    g.GradientStops.Add(new GradientStop(Color.FromRgb(0x0E, 0x16, 0x21), 0));
                    g.GradientStops.Add(new GradientStop(Color.FromRgb(0x17, 0x24, 0x33), 0.55));
                    g.GradientStops.Add(new GradientStop(Color.FromRgb(0x1D, 0x22, 0x38), 1));
                }
                else
                {
                    g.GradientStops.Add(new GradientStop(Color.FromRgb(0xF2, 0xF6, 0xFB), 0));
                    g.GradientStops.Add(new GradientStop(Color.FromRgb(0xE7, 0xEE, 0xF8), 0.5));
                    g.GradientStops.Add(new GradientStop(Color.FromRgb(0xEF, 0xF0, 0xFA), 1));
                }
                BgLayer.Background = g;
            }
        }

        /// <summary>四团光斑以不同周期缓慢游动，形成“液态”呼吸感。</summary>
        private void StartBlobMotion()
        {
            AnimateBlob(Blob1, 90, 40, 40, 120, 26);
            AnimateBlob(Blob2, -110, 60, 70, -140, 34);
            AnimateBlob(Blob3, 120, -70, -80, 90, 30);
            AnimateBlob(Blob4, -70, -110, 90, 60, 40);
            AnimateBlob(Blob5, 140, -90, -60, 110, 46);
        }

        private static void AnimateBlob(TranslateTransform t, double x1, double x2, double y1, double y2, double seconds)
        {
            var sb = new Storyboard { RepeatBehavior = RepeatBehavior.Forever };
            var ease = new SineEase { EasingMode = EasingMode.EaseInOut };

            var ax = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(seconds) };
            ax.KeyFrames.Add(new EasingDoubleKeyFrame(0, KeyTime.FromPercent(0)) { EasingFunction = ease });
            ax.KeyFrames.Add(new EasingDoubleKeyFrame(x1, KeyTime.FromPercent(0.33)) { EasingFunction = ease });
            ax.KeyFrames.Add(new EasingDoubleKeyFrame(x2, KeyTime.FromPercent(0.66)) { EasingFunction = ease });
            ax.KeyFrames.Add(new EasingDoubleKeyFrame(0, KeyTime.FromPercent(1)) { EasingFunction = ease });
            Storyboard.SetTarget(ax, t);
            Storyboard.SetTargetProperty(ax, new PropertyPath(TranslateTransform.XProperty));
            sb.Children.Add(ax);

            var ay = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(seconds) };
            ay.KeyFrames.Add(new EasingDoubleKeyFrame(0, KeyTime.FromPercent(0)) { EasingFunction = ease });
            ay.KeyFrames.Add(new EasingDoubleKeyFrame(y1, KeyTime.FromPercent(0.33)) { EasingFunction = ease });
            ay.KeyFrames.Add(new EasingDoubleKeyFrame(y2, KeyTime.FromPercent(0.66)) { EasingFunction = ease });
            ay.KeyFrames.Add(new EasingDoubleKeyFrame(0, KeyTime.FromPercent(1)) { EasingFunction = ease });
            Storyboard.SetTarget(ay, t);
            Storyboard.SetTargetProperty(ay, new PropertyPath(TranslateTransform.YProperty));
            sb.Children.Add(ay);

            sb.Begin();
        }

        private void UpdateTitleBarTheme(bool dark)
        {
            try
            {
                var hwnd = new WindowInteropHelper(this).Handle;
                if (hwnd == IntPtr.Zero) return;
                Glass.SetImmersiveDark(hwnd, dark);
                Dispatcher.BeginInvoke(new Action(() => Glass.Apply(this, dark)), DispatcherPriority.Background);
            }
            catch { }
        }

        private void UpdateAdminBadge()
        {
            bool isAdmin = false;
            try
            {
                using var id = WindowsIdentity.GetCurrent();
                isAdmin = new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
            }
            catch { }

            if (isAdmin)
            {
                AdminBadge.Background = _cfg.DarkMode ? Hex("#1F3328") : Hex("#E6F2EB");
                AdminBadgeText.Text = "管理员权限";
                AdminBadgeText.Foreground = _cfg.DarkMode ? Hex("#6CC497") : Hex("#266D49");
            }
            else
            {
                AdminBadge.Background = _cfg.DarkMode ? Hex("#3D2222") : Hex("#FCEAEA");
                AdminBadgeText.Text = "非管理员";
                AdminBadgeText.Foreground = _cfg.DarkMode ? Hex("#E87B7B") : Hex("#B83B3B");
            }
        }

        private static DateTime GetCycleStart()
        {
            var now = DateTime.Now;
            return now.Hour < 4 ? now.Date.AddDays(-1).AddHours(4) : now.Date.AddHours(4);
        }

        private string GetDoneFilePath()
        {
            var tag = GetCycleStart().ToString("yyyyMMdd");
            return Path.Combine(_cfg.LogsDir, $"done-{tag}.txt");
        }

        private Dictionary<string, string> ReadDoneMap()
        {
            var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var path = GetDoneFilePath();
            if (!File.Exists(path)) return map;
            try
            {
                foreach (var line in File.ReadAllLines(path, Encoding.ASCII))
                {
                    var t = line.Trim();
                    if (string.IsNullOrEmpty(t) || t.StartsWith("#")) continue;
                    var parts = t.Split('=', 2);
                    if (parts.Length == 2)
                        map[parts[0].Trim()] = parts[1].Trim();
                }
            }
            catch { }
            return map;
        }

        private static bool IsAnyProcessRunning(params string[] names)
        {
            foreach (var name in names)
            {
                try
                {
                    if (Process.GetProcessesByName(name).Length > 0) return true;
                }
                catch { }
            }
            return false;
        }

        private void RefreshStatus()
        {
            var cs = GetCycleStart();
            CycleText.Text = $"任务周期：{cs:yyyy-MM-dd HH:mm} ~ {cs.AddDays(1):MM-dd HH:mm}（每日 04:00 刷新）";

            if (_runningProc != null && !_runningProc.HasExited) return;

            var done = ReadDoneMap();
            ResetCardBorders();
            UpdateHeroProgress();

            UpdateGameCardIdle("zzz", ToggleZzz.IsChecked == true, done,
                // OneDragon v2.6 起进程名改成 OneDragon-Launcher（真正的面板是 .venv pythonw），
                // 旧名继续保留以兼容 D:\ZZZ-OD 老安装
                IsAnyProcessRunning("ZenlessZoneZero", "OneDragon-RuntimeLauncher", "OneDragon-Launcher"),
                StatusBgZzz, StatusZzz, SubZzz, "完成后自动关闭游戏与软件");

            UpdateGameCardIdle("nte", ToggleNte.IsChecked == true, done,
                IsAnyProcessRunning("HTGame"),
                StatusBgNte, StatusNte, SubNte, "完成后自动关闭游戏与软件");

            UpdateGameCardIdle("sp", ToggleSp.IsChecked == true, done,
                IsAnyProcessRunning("SilverPalaceClient-Win64-Shipping", "SilverPalaceClient"),
                StatusBgSp, StatusSp, SubSp, "完成后自动关闭游戏与助手");

            UpdateGameCardIdle("wuwa", ToggleWuwa.IsChecked == true, done,
                IsAnyProcessRunning("Client-Win64-Shipping"),
                StatusBgWuwa, StatusWuwa, SubWuwa,
                ToggleWuwa.IsChecked == true ? "先启游戏本体，再开 ok-ww" : "已停用 · 开开关即加入串跑");

            bool srcAlive = IsAnyProcessRunning("src");
            bool mumuAlive = IsAnyProcessRunning("MuMuNxDevice");
            string srcNote = srcAlive
                ? (mumuAlive ? "SRC 与 MuMu 模拟器正在后台运行" : "SRC 正在后台运行")
                : "启动后保持后台运行，不自动关闭";
            UpdateGameCardIdle("src", ToggleSrc.IsChecked == true, done, srcAlive,
                StatusBgSrc, StatusSrc, SubSrc, srcNote, isSrc: true);
        }

        private enum BadgeTone { Neutral, Muted, Success, Info, Running, Danger }

        private void SetBadgeTone(Border bg, TextBlock txt, string text, BadgeTone tone)
        {
            bool d = _cfg.DarkMode;
            (string b, string f) = tone switch
            {
                BadgeTone.Success => d ? ("#332B7A4F", "#6FE0A0") : ("#331B9C57", "#12813F"),
                BadgeTone.Info    => d ? ("#33245A8A", "#8CC8FF") : ("#333390EC", "#1E72BE"),
                BadgeTone.Running => d ? ("#388774E1", "#C9BEFF") : ("#338774E1", "#5A48B8"),
                BadgeTone.Danger  => d ? ("#38E5393F", "#FF9A9E") : ("#33C62F35", "#B02429"),
                BadgeTone.Muted   => d ? ("#2AFFFFFF", "#8395A7") : ("#260E1621", "#8496A6"),
                _                 => d ? ("#33FFFFFF", "#B4C2CE") : ("#1A0E1621", "#4E5F70")
            };
            bg.Background = Hex(b);
            txt.Text = text;
            txt.Foreground = Hex(f);
        }

        /// <summary>顶部进度：统计本周期已完成的阶段数，进度条用宽度动画而不是缩放，避免圆角变形。</summary>
        private void UpdateHeroProgress()
        {
            var done = ReadDoneMap();
            int n = 0;
            if (done.ContainsKey("zzz")) n++;
            if (done.ContainsKey("nte")) n++;
            if (done.ContainsKey("sp")) n++;
            if (done.ContainsKey("wuwa")) n++;
            if (done.ContainsKey("src")) n++;
            DoneCountText.Text = $"{n} / 5";
            LayoutProgress(n / 5.0);
        }

        private void LayoutProgress(double fraction)
        {
            double target = Math.Max(0, Math.Min(1, fraction)) * ProgressTrack.ActualWidth;
            var cur = ProgressFill.Width;
            var anim = new DoubleAnimation(cur, target, TimeSpan.FromMilliseconds(420))
            {
                EasingFunction = new SineEase { EasingMode = EasingMode.EaseOut }
            };
            ProgressFill.BeginAnimation(Border.WidthProperty, anim);
        }

        private void ProgressTrack_SizeChanged(object sender, SizeChangedEventArgs e)
        {
            if (double.TryParse(DoneCountText.Text?.Split('/')[0].Trim(), out double n))
                LayoutProgress(n / 5.0);
        }

        private void UpdateGameCardIdle(
            string key, bool enabled, Dictionary<string, string> done, bool procAlive,
            Border badgeBg, TextBlock badgeText, TextBlock subText, string defaultSub, bool isSrc = false)
        {
            subText.Text = procAlive && !isSrc ? "检测到进程运行中 · " + defaultSub : defaultSub;

            if (!enabled)
            {
                SetBadgeTone(badgeBg, badgeText, "已停用", BadgeTone.Muted);
                return;
            }

            if (done.TryGetValue(key, out var time))
            {
                if (isSrc && procAlive)
                    SetBadgeTone(badgeBg, badgeText, $"今日已启动 ({time}) · 后台运行中", BadgeTone.Success);
                else if (isSrc)
                    SetBadgeTone(badgeBg, badgeText, $"今日已记录 ({time}) · 进程未运行", BadgeTone.Info);
                else
                    SetBadgeTone(badgeBg, badgeText, $"今日已完成 ({time})", BadgeTone.Success);
            }
            else if (isSrc && procAlive)
            {
                SetBadgeTone(badgeBg, badgeText, "已在后台运行", BadgeTone.Success);
            }
            else
            {
                SetBadgeTone(badgeBg, badgeText, "待执行", BadgeTone.Neutral);
            }
        }

        private void ResetCardBorders()
        {
            CardZzz.BorderBrush = CardBorderNormal;
            CardNte.BorderBrush = CardBorderNormal;
            CardSp.BorderBrush = CardBorderNormal;
            CardWuwa.BorderBrush = CardBorderNormal;
            CardSrc.BorderBrush = CardBorderNormal;
            var idle = (Brush)Application.Current.Resources["GlassFillSoft"];
            CardZzz.Background = idle;
            CardNte.Background = idle;
            CardSp.Background = idle;
            CardWuwa.Background = idle;
            CardSrc.Background = idle;
        }

        /// <summary>当前阶段：边框换成主题色 + 卡片轻微抬起发光。</summary>
        private void HighlightCard(Border card)
        {
            ResetCardBorders();
            card.BorderBrush = CardBorderRunning;
            card.Background = CardGlowRunning;
            UpdateHeroProgress();
        }

        private void SetRunningUiState(bool running, string stateLabel)
        {
            RunStateText.Text = stateLabel;
            RunDot.Fill = running ? LogAccent : LogMuted;
            HeroTitle.Text = running ? "日常正在串跑" : "四游戏全自动串跑";
            HeroSub.Text = running
                ? "保持窗口打开可实时查看日志，每个阶段完成后自动接下一个"
                : "绝区零 → 异环 → 白银之城 → 崩铁，跑完自动接下一个";

            if (running)
            {
                StartStopBtn.Content = "■  停止运行";
                StartStopBtn.Style = (Style)FindResource("DangerBtn");
            }
            else
            {
                StartStopBtn.Content = "▶  开始一键日常";
                StartStopBtn.Style = (Style)FindResource("PrimaryBtn");
            }

            bool idle = !running;
            ToggleZzz.IsEnabled = idle;
            ToggleNte.IsEnabled = idle;
            ToggleSp.IsEnabled = idle;
            ToggleWuwa.IsEnabled = idle;
            ToggleSrc.IsEnabled = idle;
            BtnSoloZzz.IsEnabled = idle;
            BtnSoloNte.IsEnabled = idle;
            BtnSoloSp.IsEnabled = idle;
            BtnSoloWuwa.IsEnabled = idle;
            BtnSoloSrc.IsEnabled = idle;
            BtnSelfTest.IsEnabled = idle;
            BtnClearToday.IsEnabled = idle;
            ChkForce.IsEnabled = idle;
        }

        private void StartScript(List<string> extraArgs, string runTitle, bool isSelfTest = false)
        {
            if (_runningProc != null && !_runningProc.HasExited) return;

            if (!File.Exists(_cfg.ScriptPath))
            {
                MessageBox.Show($"找不到核心脚本：\n{_cfg.ScriptPath}\n\n请点击「设置」修正脚本路径。",
                    "脚本缺失", MessageBoxButton.OK, MessageBoxImage.Error);
                return;
            }

            _isSelfTestRun = isSelfTest;
            _sawFailureInSummary = false;
            _userStopped = false;
            _runStart = DateTime.Now;
            TimerText.Text = "00:00";
            _elapsedTimer.Start();

            ClearLog();
            AppendLog($"── {runTitle} · {DateTime.Now:yyyy-MM-dd HH:mm:ss} ──", LogAccent);

            var escapedPath = _cfg.ScriptPath.Replace("'", "''");
            var argStr = string.Join(" ", extraArgs);
            var psCmd = $"[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; $OutputEncoding = [System.Text.Encoding]::UTF8; & '{escapedPath}' {argStr}";

            var psi = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = $"-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \"{psCmd.Replace("\"", "\\\"")}\"",
                WorkingDirectory = _cfg.ScriptDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                RedirectStandardInput = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };

            try
            {
                var proc = new Process { StartInfo = psi, EnableRaisingEvents = true };
                proc.OutputDataReceived += (_, e) =>
                {
                    if (e.Data != null)
                        Dispatcher.BeginInvoke(() => HandleScriptLine(e.Data, false));
                };
                proc.ErrorDataReceived += (_, e) =>
                {
                    if (e.Data != null)
                        Dispatcher.BeginInvoke(() => HandleScriptLine(e.Data, true));
                };
                proc.Exited += (_, _) =>
                {
                    int code = 0;
                    try { code = proc.ExitCode; } catch { }
                    Dispatcher.BeginInvoke(() => OnProcessExited(code));
                };

                _runningProc = proc;
                SetRunningUiState(true, runTitle);

                proc.Start();
                proc.BeginOutputReadLine();
                proc.BeginErrorReadLine();
            }
            catch (Exception ex)
            {
                _runningProc = null;
                _elapsedTimer.Stop();
                SetRunningUiState(false, "启动失败");
                AppendLog($"[启动失败] {ex.Message}", LogRed);
            }
        }

        private void OnProcessExited(int exitCode)
        {
            _elapsedTimer.Stop();
            try { _runningProc?.Dispose(); } catch { }
            _runningProc = null;

            string finalLabel = _userStopped
                ? "已手动停止"
                : (exitCode == 0 && !_sawFailureInSummary ? "运行完成" : "运行结束（有警告）");

            SetRunningUiState(false, finalLabel);
            RunDot.Fill = _userStopped ? LogAmber : (exitCode == 0 && !_sawFailureInSummary ? LogGreen : LogAmber);
            ResetCardBorders();

            if (!_isSelfTestRun && _userStopped)
                RefreshStatus();
            else if (!_isSelfTestRun)
            {
                var cs = GetCycleStart();
                CycleText.Text = $"任务周期：{cs:yyyy-MM-dd HH:mm} ~ {cs.AddDays(1):MM-dd HH:mm}（每日 04:00 刷新）";
            }

            AppendLog($"── 进程已退出（ExitCode={exitCode} · 耗时 {TimerText.Text}）──",
                exitCode == 0 && !_userStopped ? LogGreen : LogAmber);

            if (!_isSelfTestRun && !_userStopped && exitCode == 0 && !_sawFailureInSummary && ChkAutoClose.IsChecked == true)
            {
                AppendLog("全部阶段成功，2 秒后自动关闭窗口...", LogAccent);
                var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
                t.Tick += (_, _) => { t.Stop(); Close(); };
                t.Start();
            }
        }

        private void HandleScriptLine(string line, bool isError)
        {
            var trimmed = line.Trim();
            if (trimmed == "按任意键关闭窗口..." || trimmed == "按任意键退出...")
                return;
            if (isError && (trimmed.StartsWith("#< CLIXML") || trimmed.StartsWith("<Objs ") || trimmed.Contains("xmlns=\"http://schemas.microsoft.com/powershell/")))
                return;

            AppendLog(line, PickLineBrush(line, isError));

            if (!_isSelfTestRun)
                ParseLiveProgress(line);
        }

        private Brush PickLineBrush(string line, bool isError)
        {
            if (isError) return LogRed;
            if (line.Contains("【") && line.Contains("】")) return LogAccent;
            if (line.Contains("=======") || line.Contains("一  键  日  常") || line.Contains("全 部 结 束")) return LogAccent;
            if (line.Contains("失败") || line.Contains("错误") || line.Contains("缺失") || line.Contains("异常") || line.Contains("超时") || line.Contains("卡死")) return LogRed;
            if (line.Contains("跳过") || line.Contains("停用") || line.Contains("警告") || line.Contains("残留") || line.Contains("强制")) return LogAmber;
            if (line.Contains("完成") || line.Contains("成功") || line.Contains("已确认") || line.Contains("已启动") || line.Contains("OK   ") || line.Contains("自检通过")) return LogGreen;
            return LogDefault;
        }

        private void ParseLiveProgress(string line)
        {
            if (line.Contains("】绝区零"))
            {
                HighlightCard(CardZzz);
                SetBadgeTone(StatusBgZzz, StatusZzz, "运行中...", BadgeTone.Running);
            }
            else if (line.Contains("】异环"))
            {
                HighlightCard(CardNte);
                SetBadgeTone(StatusBgNte, StatusNte, "运行中...", BadgeTone.Running);
            }
            else if (line.Contains("】白银之城"))
            {
                HighlightCard(CardSp);
                SetBadgeTone(StatusBgSp, StatusSp, "运行中...", BadgeTone.Running);
            }
            else if (line.Contains("】鸣潮"))
            {
                HighlightCard(CardWuwa);
                SetBadgeTone(StatusBgWuwa, StatusWuwa, "运行中...", BadgeTone.Running);
            }
            else if (line.Contains("】崩铁"))
            {
                HighlightCard(CardSrc);
                SetBadgeTone(StatusBgSrc, StatusSrc, "启动中...", BadgeTone.Running);
            }

            var m = Regex.Match(line, @"^\s*(绝区零 一条龙|异环 日常任务|白银之城 每日任务|鸣潮 每日任务|崩铁 每日任务)\s*:\s*(.+)$");
            if (m.Success)
                ApplySummaryBadge(m.Groups[1].Value, m.Groups[2].Value.Trim());

            if (line.Contains("有阶段未正常完成"))
                _sawFailureInSummary = true;
        }

        private void ApplySummaryBadge(string name, string status)
        {
            Border bg;
            TextBlock txt;
            if (name.StartsWith("绝区零")) { bg = StatusBgZzz; txt = StatusZzz; }
            else if (name.StartsWith("异环")) { bg = StatusBgNte; txt = StatusNte; }
            else if (name.StartsWith("白银之城")) { bg = StatusBgSp; txt = StatusSp; }
            else if (name.StartsWith("鸣潮")) { bg = StatusBgWuwa; txt = StatusWuwa; }
            else { bg = StatusBgSrc; txt = StatusSrc; }

            if (status == "完成" || status == "已启动(后台运行)" || status == "已在运行")
                SetBadgeTone(bg, txt, status, BadgeTone.Success);
            else if (status == "今日已完成")
                SetBadgeTone(bg, txt, status, BadgeTone.Info);
            else if (status.Contains("跳过") || status == "停用")
                SetBadgeTone(bg, txt, status, BadgeTone.Muted);
            else
            {
                _sawFailureInSummary = true;
                SetBadgeTone(bg, txt, status, BadgeTone.Danger);
            }
            UpdateHeroProgress();
        }

        private void AppendLog(string text, Brush brush)
        {
            _rawLog.AppendLine(text);
            var doc = LogBox.Document;
            LogHint.Visibility = Visibility.Collapsed;
            if (_logLineCount >= MaxLogLines && doc.Blocks.FirstBlock != null)
                doc.Blocks.Remove(doc.Blocks.FirstBlock);
            else
                _logLineCount++;

            var p = new Paragraph(new Run(text) { Foreground = brush })
            {
                Margin = new Thickness(0, 1.5, 0, 1.5)
            };
            doc.Blocks.Add(p);
            LogCountText.Text = $"· {_logLineCount} 行";
            LogBox.ScrollToEnd();
        }

        private void ClearLog()
        {
            LogBox.Document.Blocks.Clear();
            _rawLog.Clear();
            _logLineCount = 0;
            LogCountText.Text = "· 0 行";
            LogHint.Visibility = Visibility.Visible;
        }

        private void StopRunningProcess()
        {
            if (_runningProc == null || _runningProc.HasExited) return;
            _userStopped = true;
            int pid = _runningProc.Id;
            AppendLog($"正在停止运行（终止进程树 PID={pid}）...", LogAmber);
            try
            {
                var kill = Process.Start(new ProcessStartInfo
                {
                    FileName = "taskkill.exe",
                    Arguments = $"/F /T /PID {pid}",
                    UseShellExecute = false,
                    CreateNoWindow = true
                });
                kill?.WaitForExit(3000);
            }
            catch
            {
                try { _runningProc.Kill(entireProcessTree: true); } catch { }
            }
        }

        private List<string> BuildRunArgs(bool zzz, bool nte, bool sp, bool wuwa, bool src)
        {
            var args = new List<string>
            {
                $"-ZzzTimeoutMin {_cfg.ZzzTimeoutMin}",
                $"-NteTimeoutMin {_cfg.NteTimeoutMin}",
                $"-SpTimeoutMin {_cfg.SpTimeoutMin}",
                $"-WuwaTimeoutMin {_cfg.WuwaTimeoutMin}"
            };

            args.Add(zzz ? "-WithZZZ" : "-SkipZZZ");
            args.Add(nte ? "-WithNte" : "-SkipNte");
            args.Add(sp ? "-WithSp" : "-SkipSp");
            args.Add(wuwa ? "-WithWuwa" : "-SkipWuwa");
            if (!src) args.Add("-SkipSRC");
            if (ChkForce.IsChecked == true) args.Add("-Force");
            args.Add("-AutoClose");
            return args;
        }

        // ==================== Event Handlers ====================

        private void ThemeToggleBtn_Click(object sender, RoutedEventArgs e)
        {
            _cfg.DarkMode = !_cfg.DarkMode;
            _cfg.Save();
            ApplyTheme(_cfg.DarkMode);
        }

        private void StartStopBtn_Click(object sender, RoutedEventArgs e)
        {
            if (_runningProc != null && !_runningProc.HasExited)
            {
                StopRunningProcess();
                return;
            }

            bool zzz = ToggleZzz.IsChecked == true;
            bool nte = ToggleNte.IsChecked == true;
            bool sp = ToggleSp.IsChecked == true;
            bool wuwa = ToggleWuwa.IsChecked == true;
            bool src = ToggleSrc.IsChecked == true;

            if (!zzz && !nte && !sp && !wuwa && !src)
            {
                MessageBox.Show("请至少开启一个游戏开关。", "提示", MessageBoxButton.OK, MessageBoxImage.Information);
                return;
            }

            StartScript(BuildRunArgs(zzz, nte, sp, wuwa, src), "一键日常运行中");
        }

        private void SoloZzz_Click(object sender, RoutedEventArgs e) =>
            StartScript(BuildRunArgs(true, false, false, false, false), "单跑：绝区零 一条龙");

        private void SoloNte_Click(object sender, RoutedEventArgs e) =>
            StartScript(BuildRunArgs(false, true, false, false, false), "单跑：异环 日常任务");

        private void SoloSp_Click(object sender, RoutedEventArgs e) =>
            StartScript(BuildRunArgs(false, false, true, false, false), "单跑：白银之城 每日任务");

        private void SoloWuwa_Click(object sender, RoutedEventArgs e) =>
            StartScript(BuildRunArgs(false, false, false, true, false), "单跑：鸣潮 每日任务");

        private void SoloSrc_Click(object sender, RoutedEventArgs e) =>
            StartScript(BuildRunArgs(false, false, false, false, true), "单跑：崩铁 每日任务");

        private void SelfTestBtn_Click(object sender, RoutedEventArgs e)
        {
            var args = new List<string> { "-SelfTest" };
            if (ToggleWuwa.IsChecked == true) args.Add("-WithWuwa");
            if (ToggleSp.IsChecked == true) args.Add("-WithSp");
            StartScript(args, "环境自检中", isSelfTest: true);
        }

        private void ClearTodayBtn_Click(object sender, RoutedEventArgs e)
        {
            var doneFile = GetDoneFilePath();
            if (!File.Exists(doneFile))
            {
                AppendLog("当前周期没有已保存的完成记录文件。", LogMuted);
                RefreshStatus();
                return;
            }
            var res = MessageBox.Show($"确定清除当前周期的完成记录吗？\n{doneFile}",
                "清除今日记录", MessageBoxButton.YesNo, MessageBoxImage.Question);
            if (res == MessageBoxResult.Yes)
            {
                try
                {
                    File.Delete(doneFile);
                    AppendLog("已清除当前周期完成记录。", LogAmber);
                }
                catch (Exception ex)
                {
                    AppendLog($"清除失败：{ex.Message}", LogRed);
                }
                RefreshStatus();
            }
        }

        private void RefreshBtn_Click(object sender, RoutedEventArgs e) => RefreshStatus();

        private void OpenLogsBtn_Click(object sender, RoutedEventArgs e)
        {
            try
            {
                Directory.CreateDirectory(_cfg.LogsDir);
                Process.Start(new ProcessStartInfo("explorer.exe", _cfg.LogsDir) { UseShellExecute = true });
            }
            catch (Exception ex)
            {
                AppendLog($"无法打开日志目录：{ex.Message}", LogRed);
            }
        }

        private void ToggleSettingsBtn_Click(object sender, RoutedEventArgs e)
        {
            SettingsPanel.Visibility = SettingsPanel.Visibility == Visibility.Visible
                ? Visibility.Collapsed
                : Visibility.Visible;
        }

        private void SaveSettingsBtn_Click(object sender, RoutedEventArgs e)
        {
            _cfg.ScriptPath = TxtScriptPath.Text.Trim();
            if (int.TryParse(TxtZzzMin.Text.Trim(), out int z) && z > 0) _cfg.ZzzTimeoutMin = z;
            if (int.TryParse(TxtNteMin.Text.Trim(), out int n) && n > 0) _cfg.NteTimeoutMin = n;
            if (int.TryParse(TxtSpMin.Text.Trim(), out int s) && s > 0) _cfg.SpTimeoutMin = s;
            if (int.TryParse(TxtWuwaMin.Text.Trim(), out int w) && w > 0) _cfg.WuwaTimeoutMin = w;
            _cfg.Save();
            SettingsPanel.Visibility = Visibility.Collapsed;
            AppendLog("设置已保存。", LogGreen);
            RefreshStatus();
        }

        private void ToggleGame_Changed(object sender, RoutedEventArgs e)
        {
            if (_isInitializing) return;
            _cfg.EnableZzz = ToggleZzz.IsChecked == true;
            _cfg.EnableNte = ToggleNte.IsChecked == true;
            _cfg.EnableSp = ToggleSp.IsChecked == true;
            _cfg.EnableWuwa = ToggleWuwa.IsChecked == true;
            _cfg.EnableSrc = ToggleSrc.IsChecked == true;
            _cfg.Save();
            RefreshStatus();
        }

        private void AutoClose_Changed(object sender, RoutedEventArgs e)
        {
            if (_isInitializing) return;
            _cfg.AutoCloseOnSuccess = ChkAutoClose.IsChecked == true;
            _cfg.Save();
        }

        private void AutoStart_Changed(object sender, RoutedEventArgs e)
        {
            if (_isInitializing) return;
            _cfg.AutoStartOnLaunch = ChkAutoStart.IsChecked == true;
            _cfg.Save();
        }

        private void MainWindow_Loaded(object sender, RoutedEventArgs e)
        {
            if (!_cfg.AutoStartOnLaunch) return;
            Dispatcher.BeginInvoke(() =>
            {
                if (_runningProc != null && !_runningProc.HasExited) return;
                AppendLog("已开启打开后自动开始，正在启动一键日常。", LogAccent);
                StartStopBtn_Click(StartStopBtn, new RoutedEventArgs());
            }, DispatcherPriority.Background);
        }

        private void CopyLogBtn_Click(object sender, RoutedEventArgs e)
        {
            try
            {
                Clipboard.SetText(_rawLog.ToString());
                AppendLog("日志已复制到剪贴板。", LogMuted);
            }
            catch { }
        }

        private void ClearLogBtn_Click(object sender, RoutedEventArgs e) => ClearLog();

        // ==================== 自绘标题栏 ====================

        private void TitleBar_MouseDown(object sender, System.Windows.Input.MouseButtonEventArgs e)
        {
            if (e.ClickCount == 2)
            {
                Window_Maximize_Click(sender, e);
                return;
            }
            try { DragMove(); } catch { }
        }

        private void Window_Minimize_Click(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;

        private void Window_Maximize_Click(object sender, RoutedEventArgs e) =>
            WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;

        private void Window_Close_Click(object sender, RoutedEventArgs e) => Close();

        private void Window_Closing(object sender, CancelEventArgs e)
        {
            if (_runningProc != null && !_runningProc.HasExited)
            {
                var res = MessageBox.Show("日常脚本正在运行中，关闭软件将同时停止脚本进程。确定退出吗？",
                    "确认退出", MessageBoxButton.YesNo, MessageBoxImage.Warning);
                if (res != MessageBoxResult.Yes)
                {
                    e.Cancel = true;
                    return;
                }
                StopRunningProcess();
            }
        }
    }
}
