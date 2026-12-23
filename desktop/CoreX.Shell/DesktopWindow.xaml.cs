using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Win32;
using System;
using System.IO;

namespace CoreX.Shell;

public sealed partial class DesktopWindow : Window
{
    public static DesktopWindow? Current { get; private set; }

    public DesktopWindow()
    {
        InitializeComponent();
        Current = this;
        Ui.Setup(this, border: false, title: false, topmost: false, resizable: false, inSwitchers: false);
        var s = Ui.Screen(this);
        Ui.Move(this, s.X, s.Y, s.Width, s.Height);
        LoadWallpaper();
    }

    public static string SelectedWallpaper()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\CoreX\Shell");
            return (key?.GetValue("Wallpaper") as string) ?? "summit";
        }
        catch
        {
            return "summit";
        }
    }

    public void ReloadWallpaper() => LoadWallpaper();

    private void LoadWallpaper()
    {
        var name = SelectedWallpaper();
        if (string.IsNullOrEmpty(name))
        {
            Wall.Source = null;
            return;
        }
        foreach (var candidate in new[]
        {
            $@"C:\Windows\CoreX\{name}.jpg",
            @"C:\Windows\CoreX\summit.jpg",
            Path.Combine(AppContext.BaseDirectory, "Assets", "wallpaper.jpg")
        })
        {
            if (!File.Exists(candidate)) continue;
            try
            {
                Wall.Source = new BitmapImage(new Uri("file:///" + candidate.Replace('\\', '/')));
                return;
            }
            catch (Exception ex)
            {
                App.Log("wallpaper EX: " + ex.Message);
            }
        }
    }
}
