using Microsoft.UI.Xaml;
using System;
using System.Collections.Generic;
using System.Text;

namespace CoreX.Shell;

public sealed partial class TaskViewWindow : Window
{
    private sealed record WinEntry(string Title, IntPtr Hwnd);

    public TaskViewWindow()
    {
        InitializeComponent();
        Ui.Setup(this, border: true, title: true, topmost: false, resizable: true, inSwitchers: true);
        Ui.Move(this, 240, 120, 800, 560);
        LoadWindows();
    }

    private void LoadWindows()
    {
        var list = new List<WinEntry>();
        Win.EnumWindows((h, _) =>
        {
            if (!Win.IsWindowVisible(h)) return true;
            var len = Win.GetWindowTextLength(h);
            if (len == 0) return true;
            var sb = new StringBuilder(len + 1);
            Win.GetWindowText(h, sb, sb.Capacity);
            var title = sb.ToString();
            if (!string.IsNullOrWhiteSpace(title)) list.Add(new WinEntry(title, h));
            return true;
        }, IntPtr.Zero);
        WindowsList.ItemsSource = list;
    }

    private void WindowsList_DoubleTapped(object sender, Microsoft.UI.Xaml.Input.DoubleTappedRoutedEventArgs e)
    {
        if (WindowsList.SelectedItem is not WinEntry entry) return;
        if (Win.IsIconic(entry.Hwnd)) Win.ShowWindow(entry.Hwnd, 9);
        Win.SetForegroundWindow(entry.Hwnd);
    }
}
