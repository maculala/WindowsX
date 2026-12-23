using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace CoreX.Shell;

public sealed partial class FilesWindow : Window
{
    private sealed record Entry(string Name, string Path, bool IsDir, string Glyph);

    private readonly List<string> _back = new();
    private string _current = "";

    public FilesWindow()
    {
        InitializeComponent();
        Ui.Setup(this, border: true, title: true, topmost: false, resizable: true, inSwitchers: true);
        Ui.Move(this, 160, 120, 1000, 640);
        LoadQuick();
        Navigate(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
    }

    private void LoadQuick()
    {
        var links = new List<Entry>
        {
            new("Этот компьютер", "", false, "\uE7F4"),
            new("Рабочий стол", Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), true, "\uE8FC"),
            new("Загрузки", Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) + @"\Downloads", true, "\uE896"),
            new("Документы", Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), true, "\uE8A5"),
            new("Изображения", Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), true, "\uE8B9"),
        };
        foreach (var drive in DriveInfo.GetDrives().Where(d => d.IsReady))
        {
            links.Add(new Entry(drive.Name.TrimEnd('\\') + " (" + drive.DriveFormat + ")", drive.RootDirectory.FullName, true, "\uE7F4"));
        }
        Quick.ItemsSource = links;
    }

    private void Navigate(string path)
    {
        if (string.IsNullOrEmpty(path))
        {
            path = "";
            var roots = DriveInfo.GetDrives().Select(d => new Entry(d.Name, d.RootDirectory.FullName, true, "\uE7F4")).ToList();
            Display(path, roots);
            return;
        }
        try
        {
            _back.Add(_current);
            _current = path;
            var items = new List<Entry>();
            foreach (var dir in Directory.EnumerateDirectories(path))
            {
                try { items.Add(new Entry(System.IO.Path.GetFileName(dir), dir, true, "\uE8B7")); } catch { }
            }
            foreach (var file in Directory.EnumerateFiles(path))
            {
                items.Add(new Entry(System.IO.Path.GetFileName(file), file, false, GlyphFor(file)));
            }
            Display(path, items.OrderBy(e => !e.IsDir).ThenBy(e => e.Name, StringComparer.CurrentCultureIgnoreCase).ToList());
        }
        catch (Exception ex)
        {
            Display(path, new List<Entry> { new Entry("Ошибка: " + ex.Message, "", false, "\uE783") });
        }
    }

    private void Display(string path, List<Entry> items)
    {
        PathText.Text = string.IsNullOrEmpty(path) ? "Core X — диски" : path;
        Items.ItemsSource = items;
    }

    private static string GlyphFor(string file)
    {
        var ext = System.IO.Path.GetExtension(file).ToLowerInvariant();
        return ext switch
        {
            ".exe" or ".lnk" or ".msi" => "\uE70F",
            ".png" or ".jpg" or ".jpeg" or ".webp" or ".bmp" => "\uEB9F",
            ".txt" or ".md" or ".json" or ".xml" or ".log" => "\uE8A5",
            ".zip" or ".7z" or ".rar" or ".wim" or ".iso" => "\uF012",
            ".mp3" or ".wav" or ".flac" => "\uE8D6",
            ".mp4" or ".mkv" or ".avi" => "\uE714",
            _ => "\uE8A5"
        };
    }

    private void Back_Click(object sender, RoutedEventArgs e)
    {
        if (_back.Count == 0) return;
        var prev = _back[^1];
        _back.RemoveAt(_back.Count - 1);
        var saved = _back.ToList();
        Navigate(prev);
        _back.Clear();
        _back.AddRange(saved);
    }

    private void Up_Click(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrEmpty(_current)) return;
        var parent = Directory.GetParent(_current);
        if (parent is null) { Navigate(""); return; }
        Navigate(parent.FullName);
    }

    private void Refresh_Click(object sender, RoutedEventArgs e) => Navigate(_current);

    private void Quick_ItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is Entry entry)
        {
            if (entry.Name == "Этот компьютер") { Navigate(""); return; }
            if (Directory.Exists(entry.Path)) { _back.Clear(); Navigate(entry.Path); }
        }
    }

    private void Items_DoubleTapped(object sender, Microsoft.UI.Xaml.Input.DoubleTappedRoutedEventArgs e)
    {
        if (Items.SelectedItem is not Entry entry) return;
        if (entry.IsDir) { if (!string.IsNullOrEmpty(entry.Path)) Navigate(entry.Path); }
        else Launcher.Launch(entry.Path);
    }
}
