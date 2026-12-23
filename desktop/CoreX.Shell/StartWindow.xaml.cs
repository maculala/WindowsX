using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using System.Collections.Generic;
using System.Linq;

namespace CoreX.Shell;

public sealed partial class StartWindow : Window
{
    private readonly List<AppInfo> _apps = Launcher.Scan();

    public StartWindow()
    {
        InitializeComponent();
        Ui.Setup(this, border: false, title: false, topmost: true, resizable: false, inSwitchers: false);
        var s = Ui.Screen(this);
        const int w = 640, h = 620;
        Ui.Move(this, s.X + (s.Width - w) / 2, s.Y + s.Height - 48 - h - 12, w, h);
        Show(_apps);
        Activated += (_, e) =>
        {
            if (e.WindowActivationState == WindowActivationState.Deactivated) Close();
        };
    }

    public void FocusSearch()
    {
        Search.Focus(FocusState.Programmatic);
    }

    private void Search_TextChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        var q = sender.Text?.Trim() ?? "";
        if (q.Length == 0) { SectionTitle.Text = "Закреплено"; Show(_apps); return; }
        SectionTitle.Text = "Результаты поиска";
        Show(_apps.Where(a => a.Name.Contains(q, System.StringComparison.OrdinalIgnoreCase)).Take(30));
    }

    private void Show(IEnumerable<AppInfo> apps)
    {
        Results.ItemsSource = apps.Select(a => new { a.Name, a.Path, Glyph = GlyphFor(a.Symbol) }).ToList();
    }

    private static string GlyphFor(string symbol) => symbol switch
    {
        "Folder" => "\uE8B7",
        "Setting" => "\uE713",
        "CommandPrompt" => "\uE756",
        "Edit" => "\uE70F",
        "Manage" => "\uE912",
        "Globe" => "\uE774",
        "Shop" => "\uE719",
        "Pictures" => "\uE8B9",
        "Audio" => "\uE8D6",
        "Video" => "\uE714",
        _ => "\uE71D"
    };

    private void Results_ItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is { } item)
        {
            var path = item.GetType().GetProperty("Path")?.GetValue(item) as string;
            if (!string.IsNullOrEmpty(path)) Launcher.Launch(path);
        }
        Close();
    }
}
