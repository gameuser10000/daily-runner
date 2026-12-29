using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace DailyRunner
{
    /// <summary>
    /// 液态玻璃底层支持：Windows 11 的 DWM 系统背景（Mica / Acrylic）、圆角，
    /// 以及运行时生成的磨砂噪点贴图。所有调用都做了可用性探测，
    /// 在旧系统或不支持时自动退回应用内自绘的玻璃层，界面不会变成黑洞。
    /// </summary>
    internal static class Glass
    {
        private const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
        private const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        private const int DWMWA_SYSTEMBACKDROP_TYPE = 38;

        private const int DWMSBT_AUTO = 0;
        private const int DWMSBT_NONE = 1;
        private const int DWMSBT_MAINWINDOW = 2;   // Mica
        private const int DWMSBT_TRANSIENTWINDOW = 3;   // Acrylic
        private const int DWMSBT_TABBEDWINDOW = 4;   // Tabbed Mica

        private const int DWMWCP_ROUND = 2;

        [StructLayout(LayoutKind.Sequential)]
        private struct MARGINS
        {
            public int Left;
            public int Right;
            public int Top;
            public int Bottom;
        }

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

        [DllImport("dwmapi.dll")]
        private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref MARGINS margins);

        /// <summary>系统背景类型：2 = 真 Acrylic 模糊，1 = 仅 Mica，0 = 都不支持（用自绘玻璃）。</summary>
        public static int BackdropLevel { get; private set; }

        public static bool IsWindows11 => Environment.OSVersion.Version.Build >= 22000;

        /// <summary>给窗口套上 Mica / Acrylic，并让 DWM 绘制圆角。</summary>
        public static void Apply(Window window, bool dark)
        {
            var hwnd = new WindowInteropHelper(window).Handle;
            if (hwnd == IntPtr.Zero) return;

            try { int corner = DWMWCP_ROUND; DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref corner, sizeof(int)); } catch { }
            try { int dm = dark ? 1 : 0; DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref dm, sizeof(int)); } catch { }

            if (!IsWindows11) { BackdropLevel = 0; return; }

            // 先把客户区交给 DWM，透明背景才能透出系统模糊层
            try
            {
                var m = new MARGINS { Left = -1, Right = -1, Top = -1, Bottom = -1 };
                DwmExtendFrameIntoClientArea(hwnd, ref m);
            }
            catch { }

            int build = Environment.OSVersion.Version.Build;
            int wanted = build >= 22621 ? DWMSBT_TRANSIENTWINDOW : DWMSBT_MAINWINDOW;
            int value = wanted;
            int hr = DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref value, sizeof(int));
            if (hr == 0)
            {
                BackdropLevel = wanted == DWMSBT_TRANSIENTWINDOW ? 2 : 1;
                return;
            }

            value = DWMSBT_MAINWINDOW;
            hr = DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ref value, sizeof(int));
            BackdropLevel = hr == 0 ? 1 : 0;
        }

        public static void SetImmersiveDark(IntPtr hwnd, bool dark)
        {
            if (hwnd == IntPtr.Zero) return;
            try { int v = dark ? 1 : 0; DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref v, sizeof(int)); } catch { }
        }

        private static ImageBrush? _noise;

        /// <summary>
        /// 生成一张极细的颗粒贴图并平铺。真玻璃（Acrylic）之上再叠一层颗粒，
        /// 才有 Telegram 那种“磨砂质感”，纯渐变会显得像塑料。
        /// </summary>
        public static ImageBrush Noise(double opacity)
        {
            if (_noise != null)
            {
                var clone = _noise.Clone();
                clone.Opacity = opacity;
                return clone;
            }

            const int size = 140;
            var pixels = new byte[size * size * 4];
            var rnd = new Random(20261229);
            for (int i = 0; i < size * size; i++)
            {
                byte v = (byte)(118 + rnd.Next(0, 40));
                pixels[i * 4 + 0] = v;
                pixels[i * 4 + 1] = v;
                pixels[i * 4 + 2] = v;
                pixels[i * 4 + 3] = (byte)rnd.Next(6, 30);
            }

            var bmp = BitmapSource.Create(size, size, 96, 96, PixelFormats.Bgra32, null, pixels, size * 4);
            bmp.Freeze();

            _noise = new ImageBrush(bmp)
            {
                TileMode = TileMode.Tile,
                Viewport = new Rect(0, 0, size, size),
                ViewportUnits = BrushMappingMode.Absolute,
                Stretch = Stretch.None
            };
            _noise.Freeze();

            var result = _noise.Clone();
            result.Opacity = opacity;
            return result;
        }
    }
}
