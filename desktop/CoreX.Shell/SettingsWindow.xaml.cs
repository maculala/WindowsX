using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Win32;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;

namespace CoreX.Shell;

public sealed partial class SettingsWindow : Window
{
    private static readonly (string Name, string File)[] Wallpapers =
    {
        ("Core X Blue", "summit"),
        ("Фудзи (Glass)", "glass"),
        ("Тёмный (без обоев)", ""),
    };

    private bool _loading = true;

    public SettingsWindow()
    {
        InitializeComponent();
        Ui.Setup(this, border: true, title: true, topmost: false, resizable: true, inSwitchers: true);
        Ui.Move(this, 220, 140, 980, 640);
        FillAbout();
        FillWallpapers();
        FillModules();
        Nav.SelectedItem = Nav.MenuItems[0];
        _loading = false;
    }

    private void FillAbout()
    {
        var (total, _) = Win.Memory();
        AboutText.Text =
            $"Платформа: Windows NT (фундамент совместимости)\n" +
            $"Среда Core X: Shell (WinUI 3 + C#), версия 0.1\n" +
            $"Компьютер: {Environment.MachineName}\n" +
            $"Система: {Environment.OSVersion.VersionString}\n" +
            $"Процессоры: {Environment.ProcessorCount}\n" +
            $"ОЗУ: {total / 1024 / 1024} МиБ";
    }

    private void FillWallpapers()
    {
        WallpaperBox.ItemsSource = Wallpapers.Select(w => w.Name).ToList();
        var current = DesktopWindow.SelectedWallpaper();
        var index = Array.FindIndex(Wallpapers, w => w.File == current);
        WallpaperBox.SelectedIndex = index >= 0 ? index : 0;
    }

    private void FillModules()
    {
        var items = new List<string>();
        var dir = @"C:\Windows\CoreX\system\modules\manifests";
        if (Directory.Exists(dir))
        {
            foreach (var file in Directory.EnumerateFiles(dir, "*.json").OrderBy(f => f))
            {
                try
                {
                    using var doc = JsonDocument.Parse(File.ReadAllText(file));
                    var root = doc.RootElement;
                    var id = root.TryGetProperty("id", out var idEl) ? idEl.GetString() : Path.GetFileNameWithoutExtension(file);
                    var desc = root.TryGetProperty("description", out var dEl) ? dEl.GetString() : "";
                    var removable = root.TryGetProperty("removable", out var rEl) && rEl.ValueKind == JsonValueKind.True;
                    items.Add($"{id} — {desc}{(removable ? "  [съёмный]" : "")}");
                }
                catch { }
            }
        }
        if (items.Count == 0) items.Add("Манифесты модулей не найдены (C:\\Windows\\CoreX\\system\\modules\\manifests)");
        ModulesList.ItemsSource = items;
    }

    private void Nav_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (args.SelectedItem is not NavigationViewItem item) return;
        var tag = item.Tag as string;
        AboutPanel.Visibility = tag == "about" ? Visibility.Visible : Visibility.Collapsed;
        ThemePanel.Visibility = tag == "theme" ? Visibility.Visible : Visibility.Collapsed;
        ModulesPanel.Visibility = tag == "modules" ? Visibility.Visible : Visibility.Collapsed;
    }

    private void WallpaperBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || WallpaperBox.SelectedIndex < 0) return;
        var file = Wallpapers[WallpaperBox.SelectedIndex].File;
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(@"Software\CoreX\Shell");
            key.SetValue("Wallpaper", file);
        }
        catch { }
        DesktopWindow.Current?.ReloadWallpaper();
    }
}
