using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using System;
using System.Globalization;

namespace CoreX.Shell;

public sealed partial class TaskbarWindow : Window
{
    private readonly DispatcherTimer _clock = new() { Interval = TimeSpan.FromSeconds(10) };
    private StartWindow? _start;
    private FilesWindow? _files;
    private SettingsWindow? _settings;
    private TaskViewWindow? _taskview;

    public TaskbarWindow()
    {
        InitializeComponent();
        Ui.Setup(this, border: false, title: false, topmost: true, resizable: false, inSwitchers: false);
        Place();
        UpdateClock();
        _clock.Tick += (_, _) => UpdateClock();
        _clock.Start();
    }

    public void Place()
    {
        var s = Ui.Screen(this);
        Ui.Move(this, s.X, s.Y + s.Height - 48, s.Width, 48);
    }

    private void UpdateClock()
    {
        var ru = CultureInfo.GetCultureInfo("ru-RU");
        var now = DateTime.Now;
        ClockTime.Text = now.ToString("HH:mm", ru);
        ClockDate.Text = now.ToString("dd.MM.yyyy", ru);
    }

    private void StartButton_Click(object sender, RoutedEventArgs e) => ToggleStart();
    private void SearchButton_Click(object sender, RoutedEventArgs e) => ToggleStart(focusSearch: true);
    private void FilesButton_Click(object sender, RoutedEventArgs e) => OpenFiles();
    private void SettingsButton_Click(object sender, RoutedEventArgs e) => OpenSettings();
    private void DesksButton_Click(object sender, RoutedEventArgs e) => OpenTaskView();
    private void TrayInfo_Click(object sender, RoutedEventArgs e) => OpenSettings();

    private void ToggleStart(bool focusSearch = false)
    {
        if (_start is not null)
        {
            if (focusSearch) _start.FocusSearch();
            else { _start.Close(); _start = null; }
            return;
        }
        _start = new StartWindow();
        _start.Closed += (_, _) => _start = null;
        _start.Activate();
        if (focusSearch) _start.FocusSearch();
    }

    private void OpenFiles()
    {
        _files ??= new FilesWindow();
        _files.Closed += (_, _) => _files = null;
        _files.Activate();
    }

    private void OpenSettings()
    {
        _settings ??= new SettingsWindow();
        _settings.Closed += (_, _) => _settings = null;
        _settings.Activate();
    }

    private void OpenTaskView()
    {
        _taskview ??= new TaskViewWindow();
        _taskview.Closed += (_, _) => _taskview = null;
        _taskview.Activate();
    }
}
