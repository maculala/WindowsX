using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;

namespace CoreX.Shell;

internal sealed record AppInfo(string Name, string Path, string Symbol);

internal static class Launcher
{
    private static readonly string[] Roots =
    {
        Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms),
        Environment.GetFolderPath(Environment.SpecialFolder.Programs),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "System32")
    };

    public static List<AppInfo> Scan()
    {
        var result = new List<AppInfo>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var root in Roots.Take(2))
        {
            if (!Directory.Exists(root)) continue;
            try
            {
                foreach (var lnk in Directory.EnumerateFiles(root, "*.lnk", SearchOption.AllDirectories))
                {
                    var name = Path.GetFileNameWithoutExtension(lnk);
                    if (string.IsNullOrWhiteSpace(name) || !seen.Add(name)) continue;
                    result.Add(new AppInfo(name, lnk, SymbolFor(name)));
                }
            }
            catch { }
        }
        // Always available system tools (standard Windows programs, standard icons).
        foreach (var (name, path, symbol) in new[]
        {
            ("Терминал", Path.Combine(Environment.SystemDirectory, "cmd.exe"), "CommandPrompt"),
            ("Блокнот", Path.Combine(Environment.SystemDirectory, "notepad.exe"), "Edit"),
            ("Диспетчер задач", Path.Combine(Environment.SystemDirectory, "taskmgr.exe"), "Manage"),
            ("Параметры", "corex:settings", "Setting"),
            ("Проводник", "corex:files", "Folder"),
        })
        {
            if (seen.Add(name)) result.Add(new AppInfo(name, path, symbol));
        }
        return result.OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
    }

    public static string SymbolFor(string name)
    {
        var n = name.ToLowerInvariant();
        if (n.Contains("explorer") || n.Contains("проводник")) return "Folder";
        if (n.Contains("param") || n.Contains("настройк") || n.Contains("settings")) return "Setting";
        if (n.Contains("cmd") || n.Contains("терминал") || n.Contains("powershell") || n.Contains("terminal")) return "CommandPrompt";
        if (n.Contains("notepad") || n.Contains("блокнот")) return "Edit";
        if (n.Contains("edge") || n.Contains("browser") || n.Contains("браузер")) return "Globe";
        if (n.Contains("store") || n.Contains("магазин")) return "Shop";
        if (n.Contains("photo") || n.Contains("фото")) return "Pictures";
        if (n.Contains("music") || n.Contains("музык")) return "Audio";
        if (n.Contains("video") || n.Contains("кино")) return "Video";
        return "Application";
    }

    public static void Launch(string path)
    {
        try
        {
            if (path == "corex:files") { new FilesWindow().Activate(); return; }
            if (path == "corex:settings") { new SettingsWindow().Activate(); return; }
            if (File.Exists(path) || path.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase))
            {
                Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
            }
        }
        catch { }
    }
}
