using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using System;
using System.Runtime.InteropServices;
using Windows.Graphics;

namespace CoreX.Shell;

internal static class Ui
{
    private static AppWindow? Get(Window w)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(w);
        return AppWindow.GetFromWindowId(Win32Interop.GetWindowIdFromWindow(hwnd));
    }

    public static RectInt32 Screen(Window w)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(w);
        var id = Win32Interop.GetWindowIdFromWindow(hwnd);
        var area = DisplayArea.GetFromWindowId(id, DisplayAreaFallback.Primary);
        return area.OuterBounds;
    }

    public static AppWindow Setup(Window w, bool border, bool title, bool topmost, bool resizable, bool inSwitchers)
    {
        var app = Get(w)!;
        var p = (OverlappedPresenter)app.Presenter;
        p.SetBorderAndTitleBar(border, title);
        p.IsAlwaysOnTop = topmost;
        p.IsResizable = resizable;
        p.IsMaximizable = resizable;
        p.IsMinimizable = resizable;
        app.IsShownInSwitchers = inSwitchers;
        return app;
    }

    public static void Move(Window w, int x, int y, int width, int height)
    {
        Get(w)!.MoveAndResize(new RectInt32(x, y, width, height));
    }

    public static void Activate(Window w)
    {
        w.Activate();
    }
}

internal static class Win
{
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, System.Text.StringBuilder sb, int max);

    [DllImport("user32.dll")]
    public static extern int GetWindowTextLength(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int cmd);

    [DllImport("user32.dll")]
    public static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);

    [StructLayout(LayoutKind.Sequential)]
    private struct MemoryStatusEx
    {
        public uint Length;
        public uint MemoryLoad;
        public ulong TotalPhys;
        public ulong AvailPhys;
        public ulong TotalPageFile;
        public ulong AvailPageFile;
        public ulong TotalVirtual;
        public ulong AvailVirtual;
        public ulong AvailExtendedVirtual;
    }

    [DllImport("kernel32.dll")]
    private static extern bool GlobalMemoryStatusEx(ref MemoryStatusEx status);

    public static (ulong Total, ulong Available) Memory()
    {
        var status = new MemoryStatusEx { Length = (uint)Marshal.SizeOf<MemoryStatusEx>() };
        GlobalMemoryStatusEx(ref status);
        return (status.TotalPhys, status.AvailPhys);
    }
}
