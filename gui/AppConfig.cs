using System;
using System.IO;
using System.Text.Json;

namespace DailyRunner
{
    public class AppConfig
    {
        public string ScriptPath { get; set; } = @"E:\一键日常\run-daily.ps1";
        public bool EnableZzz { get; set; } = true;
        public bool EnableNte { get; set; } = true;
        public bool EnableSp { get; set; } = true;
        public bool EnableWuwa { get; set; } = false;
        public bool EnableSrc { get; set; } = true;
        public bool AutoCloseOnSuccess { get; set; } = false;
        public bool AutoStartOnLaunch { get; set; } = false;
        public bool DarkMode { get; set; } = false;
        public int ZzzTimeoutMin { get; set; } = 150;
        public int NteTimeoutMin { get; set; } = 40;
        public int SpTimeoutMin { get; set; } = 40;
        public int WuwaTimeoutMin { get; set; } = 40;

        public string ScriptDir => Path.GetDirectoryName(ScriptPath) ?? AppContext.BaseDirectory;
        public string LogsDir => Path.Combine(ScriptDir, "logs");

        private static string ConfigPath => Path.Combine(AppContext.BaseDirectory, "daily-runner-config.json");

        public static AppConfig Load()
        {
            try
            {
                if (File.Exists(ConfigPath))
                {
                    var json = File.ReadAllText(ConfigPath);
                    var cfg = JsonSerializer.Deserialize<AppConfig>(json);
                    if (cfg != null) return cfg;
                }
            }
            catch { }

            var def = new AppConfig();
            // If exe is placed inside <scriptDir>\app\, auto-detect parent run-daily.ps1
            try
            {
                var parentScript = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "run-daily.ps1"));
                if (File.Exists(parentScript))
                    def.ScriptPath = parentScript;
            }
            catch { }
            return def;
        }

        public void Save()
        {
            try
            {
                var opts = new JsonSerializerOptions { WriteIndented = true };
                File.WriteAllText(ConfigPath, JsonSerializer.Serialize(this, opts));
            }
            catch { }
        }
    }
}
