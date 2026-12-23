using Microsoft.UI.Xaml;
using System;
using System.IO;

namespace CoreX.Shell;

public partial class App : Application
{
    private DesktopWindow? _desktop;
    private TaskbarWindow? _taskbar;

    internal static void Log(string message)
    {
        try
        {
            File.AppendAllText(
                Path.Combine(AppContext.BaseDirectory, "shell.log"),
                DateTime.Now.ToString("HH:mm:ss.fff") + " " + message + "\n");
        }
        catch { }
    }

    public App()
    {
        Log("App.ctor");
        InitializeComponent();
        Log("InitializeComponent done");
        UnhandledException += (_, e) => Log("Unhandled: " + e.Exception);
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        Log("OnLaunched");
        try
        {
            _desktop = new DesktopWindow();
            Log("desktop created");
            _desktop.Activate();
            Log("desktop activated");
        }
        catch (Exception ex)
        {
            Log("desktop EX: " + ex);
            throw;
        }
        try
        {
            _taskbar = new TaskbarWindow();
            Log("taskbar created");
            _taskbar.Activate();
            Log("taskbar activated");
        }
        catch (Exception ex)
        {
            Log("taskbar EX: " + ex);
            throw;
        }
    }
}
