// Core X Bar — lightweight Linux-rice inspired top bar, control center and launcher for the Core X shell.
// Native Win32 + GDI+, layered windows, no runtime dependencies beyond the system.
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objidl.h>
#include <windowsx.h>
#include <gdiplus.h>
#include <shellapi.h>
#include <commctrl.h>
#include <commoncontrols.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <psapi.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <vector>

using namespace Gdiplus;
using std::wstring;
using std::vector;

#pragma comment(lib, "gdiplus.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "shlwapi.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "psapi.lib")

namespace {

const wchar_t* kFamily = L"Inter";
const wchar_t* kIconFamily = L"Segoe Fluent Icons";
const int kBarH = 66;
bool g_fontFallback = false;

Color C(int r, int g, int b, int a = 255) { return Color((BYTE)a, (BYTE)r, (BYTE)g, (BYTE)b); }
Color Accent(int a = 255) { return C(108, 199, 255, a); }
Color Accent2(int a = 255) { return C(77, 141, 255, a); }
Color Text(int a = 255) { return C(244, 248, 255, a); }
Color Muted(int a = 255) { return C(148, 170, 200, a); }
Color Good(int a = 255) { return C(112, 231, 183, a); }
Color Warn(int a = 255) { return C(255, 211, 130, a); }

float Clamp(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
float Mix(float a, float b, float t) { return a + (b - a) * t; }

void BuildRound(GraphicsPath& p, float x, float y, float w, float h, float r) {
    if (r > w / 2) r = w / 2;
    if (r > h / 2) r = h / 2;
    p.Reset();
    float d = r * 2;
    p.AddArc(x, y, d, d, 180, 90);
    p.AddArc(x + w - d, y, d, d, 270, 90);
    p.AddArc(x + w - d, y + h - d, d, d, 0, 90);
    p.AddArc(x, y + h - d, d, d, 90, 90);
    p.CloseFigure();
}

void FillRound(Graphics& g, float x, float y, float w, float h, float r, const Color& c) {
    GraphicsPath p; BuildRound(p, x, y, w, h, r);
    SolidBrush b(c);
    g.FillPath(&b, &p);
}
void StrokeRound(Graphics& g, float x, float y, float w, float h, float r, const Color& c, float width = 1.0f) {
    GraphicsPath p; BuildRound(p, x, y, w, h, r);
    Pen pen(c, width);
    g.DrawPath(&pen, &p);
}

void DrawText(Graphics& g, const wstring& s, float x, float y, float w, float h, float px, const Color& c,
              int style = FontStyleRegular, StringAlignment hal = StringAlignmentNear,
              StringAlignment val = StringAlignmentCenter, bool trim = true, const wchar_t* family = nullptr) {
    const wchar_t* face = family ? family : (g_fontFallback ? L"Segoe UI" : kFamily);
    Font font(face, px, style, UnitPixel);
    SolidBrush brush(c);
    StringFormat fmt;
    fmt.SetAlignment(hal);
    fmt.SetLineAlignment(val);
    if (trim) {
        fmt.SetTrimming(StringTrimmingEllipsisCharacter);
        fmt.SetFormatFlags(StringFormatFlagsNoWrap);
    }
    g.DrawString(s.c_str(), -1, &font, RectF(x, y, w, h), &fmt, &brush);
}

void DrawIcon(Graphics& g, wchar_t glyph, float x, float y, float size, const Color& c) {
    wstring s(1, glyph);
    Font font(kIconFamily, size, FontStyleRegular, UnitPixel);
    SolidBrush brush(c);
    StringFormat fmt;
    fmt.SetAlignment(StringAlignmentCenter);
    fmt.SetLineAlignment(StringAlignmentCenter);
    g.DrawString(s.c_str(), 1, &font, PointF(x, y), &fmt, &brush);
}

void Shadow(Graphics& g, float x, float y, float w, float h, float r, int strength = 26) {
    for (int i = 14; i >= 1; --i) {
        float e = i * 1.35f;
        int a = (int)(strength * (1.0f - i / 15.0f) * (i < 4 ? 0.7f : 1.0f));
        FillRound(g, x - e, y - e + 3, w + 2 * e, h + 2 * e, r + e, Color((BYTE)a, 0, 0, 0));
    }
}

void Glass(Graphics& g, float x, float y, float w, float h, float r, bool shadow = true) {
    if (shadow) Shadow(g, x, y, w, h, r);
    GraphicsPath p; BuildRound(p, x, y, w, h, r);
    LinearGradientBrush lg(PointF(x, y), PointF(x, y + h), C(26, 48, 82, 205), C(7, 13, 26, 232));
    g.FillPath(&lg, &p);
    // Top sheen
    GraphicsState st = g.Save();
    g.SetClip(&p);
    LinearGradientBrush sheen(PointF(x, y), PointF(x, y + h * 0.55f), Color(46, 255, 255, 255), Color(0, 255, 255, 255));
    g.FillRectangle(&sheen, x, y, w, h * 0.55f);
    g.Restore(st);
    Pen border(C(255, 255, 255, 46), 1.0f);
    g.DrawPath(&border, &p);
    Pen inner(C(255, 255, 255, 22), 1.0f);
    GraphicsPath p2; BuildRound(p2, x + 1.5f, y + 1.5f, w - 3, h - 3, r - 1);
    g.DrawPath(&inner, &p2);
}

void Logo(Graphics& g, float cx, float cy, float r) {
    // soft glow
    for (int i = 6; i >= 1; --i) {
        SolidBrush b(Color((BYTE)(7 * (7 - i)), 90, 175, 255));
        g.FillEllipse(&b, cx - r - i * 2.2f, cy - r - i * 2.2f, (r + i * 2.2f) * 2, (r + i * 2.2f) * 2);
    }
    LinearGradientBrush lg(PointF(cx - r, cy - r), PointF(cx + r, cy + r), C(124, 214, 255), C(48, 105, 255));
    g.FillEllipse(&lg, cx - r, cy - r, r * 2, r * 2);
    Pen shine(Color(220, 255, 255, 255), 1.0f);
    g.DrawEllipse(&shine, cx - r + 0.5f, cy - r + 0.5f, r * 2 - 1, r * 2 - 1);
    Pen x(C(255, 255, 255), r * 0.22f);
    x.SetStartCap(LineCapRound); x.SetEndCap(LineCapRound);
    g.DrawLine(&x, cx - r * 0.36f, cy - r * 0.36f, cx + r * 0.36f, cy + r * 0.36f);
    g.DrawLine(&x, cx + r * 0.36f, cy - r * 0.36f, cx - r * 0.36f, cy + r * 0.36f);
}

void Ring(Graphics& g, float cx, float cy, float r, float pct, const Color& color, float thickness = 3.2f) {
    Pen bg(Color(44, 255, 255, 255), thickness);
    g.DrawArc(&bg, cx - r, cy - r, r * 2, r * 2, -90, 360);
    Pen fg(color, thickness);
    fg.SetStartCap(LineCapRound);
    fg.SetEndCap(LineCapRound);
    g.DrawArc(&fg, cx - r, cy - r, r * 2, r * 2, -90, 360.0f * Clamp(pct, 0, 100) / 100.0f);
}

int DayOfWeek(int y, int m, int d) {
    static const int t[] = {0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4};
    if (m < 3) --y;
    return (y + y / 4 - y / 100 + y / 400 + t[m - 1] + d) % 7; // 0 = Sunday
}
int DaysInMonth(int y, int m) {
    static const int dm[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    if (m == 2 && ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0)) return 29;
    return dm[m - 1];
}
const wchar_t* MonthRu(int m) {
    static const wchar_t* n[] = {L"Январь", L"Февраль", L"Март", L"Апрель", L"Май", L"Июнь", L"Июль", L"Август", L"Сентябрь", L"Октябрь", L"Ноябрь", L"Декабрь"};
    return n[(m - 1) % 12];
}
const wchar_t* MonthRuGen(int m) {
    static const wchar_t* n[] = {L"января", L"февраля", L"марта", L"апреля", L"мая", L"июня", L"июля", L"августа", L"сентября", L"октября", L"ноября", L"декабря"};
    return n[(m - 1) % 12];
}
const wchar_t* DayRu(int dow) {
    static const wchar_t* n[] = {L"Вс", L"Пн", L"Вт", L"Ср", L"Чт", L"Пт", L"Сб"};
    return n[dow % 7];
}
wstring Pad2(int v) { wchar_t b[8]; swprintf(b, 8, L"%02d", v); return b; }

// ---------------------------------------------------------------- state

struct Stats {
    int cpu = 0, ram = 0, disk = 0;
    ULONGLONG uptimeSec = 0;
    int processes = 0;
    ULONGLONG totalRam = 0, freeRam = 0, totalDisk = 0, freeDisk = 0;
    vector<int> cpuHist, ramHist, diskHist;
    ULONGLONG lastIdle = 0, lastKernel = 0, lastUser = 0;
    bool first = true;
};
Stats g_stats;

void SampleStats() {
    FILETIME fi{}, fk{}, fu{};
    if (GetSystemTimes(&fi, &fk, &fu)) {
        ULONGLONG idle = ((ULONGLONG)fi.dwHighDateTime << 32) | fi.dwLowDateTime;
        ULONGLONG kern = ((ULONGLONG)fk.dwHighDateTime << 32) | fk.dwLowDateTime;
        ULONGLONG user = ((ULONGLONG)fu.dwHighDateTime << 32) | fu.dwLowDateTime;
        if (!g_stats.first) {
            ULONGLONG di = idle - g_stats.lastIdle;
            ULONGLONG dt = (kern - g_stats.lastKernel) + (user - g_stats.lastUser);
            if (dt > 0) g_stats.cpu = (int)Clamp(100.0f * (1.0f - (float)di / (float)dt), 0, 100);
        }
        g_stats.first = false;
        g_stats.lastIdle = idle; g_stats.lastKernel = kern; g_stats.lastUser = user;
    }
    MEMORYSTATUSEX ms{sizeof(ms)};
    if (GlobalMemoryStatusEx(&ms)) {
        g_stats.ram = (int)ms.dwMemoryLoad;
        g_stats.totalRam = ms.ullTotalPhys;
        g_stats.freeRam = ms.ullAvailPhys;
    }
    ULARGE_INTEGER fr{}, tot{}, fr2{};
    if (GetDiskFreeSpaceExW(L"C:\\", &fr, &tot, &fr2)) {
        g_stats.totalDisk = tot.QuadPart; g_stats.freeDisk = fr.QuadPart;
        g_stats.disk = (int)Clamp(100.0f * (1.0f - (float)fr.QuadPart / (float)tot.QuadPart), 0, 100);
    }
    g_stats.uptimeSec = GetTickCount64() / 1000ULL;
    DWORD pids[4096], bytes = 0;
    if (EnumProcesses(pids, sizeof(pids), &bytes)) g_stats.processes = bytes / sizeof(DWORD);
    g_stats.cpuHist.push_back(g_stats.cpu);
    g_stats.ramHist.push_back(g_stats.ram);
    g_stats.diskHist.push_back(g_stats.disk);
    if (g_stats.cpuHist.size() > 48) {
        g_stats.cpuHist.erase(g_stats.cpuHist.begin());
        g_stats.ramHist.erase(g_stats.ramHist.begin());
        g_stats.diskHist.erase(g_stats.diskHist.begin());
    }
}

bool ReadDnd() {
    HKEY h{};
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Notifications\\Settings", 0, KEY_READ, &h) != ERROR_SUCCESS) return false;
    DWORD v = 1, sz = sizeof(v);
    RegQueryValueExW(h, L"NOC_GLOBAL_SETTING_TOASTS_ENABLED", nullptr, nullptr, (BYTE*)&v, &sz);
    RegCloseKey(h);
    return v == 0;
}
void WriteDnd(bool on) {
    HKEY h{};
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Notifications\\Settings", 0, KEY_SET_VALUE, &h) == ERROR_SUCCESS) {
        DWORD v = on ? 0 : 1;
        RegSetValueExW(h, L"NOC_GLOBAL_SETTING_TOASTS_ENABLED", 0, REG_DWORD, (const BYTE*)&v, sizeof(v));
        RegCloseKey(h);
    }
}

bool g_keepAwake = false;
void SetKeepAwake(bool on) {
    g_keepAwake = on;
    SetThreadExecutionState(ES_CONTINUOUS | (on ? (ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED) : 0));
}

void OpenSettings(const wchar_t* uri) {
    ShellExecuteW(nullptr, L"open", uri, nullptr, nullptr, SW_SHOWNORMAL);
}

// ---------------------------------------------------------------- app drawing

struct AppEntry {
    wstring name, path;
    Bitmap* icon = nullptr;
};
vector<AppEntry> g_apps;
bool g_appsLoaded = false;

Bitmap* LoadIconFor(const wstring& path) {
    SHFILEINFOW sfi{};
    HICON h = nullptr;
    if (SHGetFileInfoW(path.c_str(), 0, &sfi, sizeof(sfi), SHGFI_ICON | SHGFI_LARGEICON | SHGFI_SYSICONINDEX) && sfi.hIcon) h = sfi.hIcon;
    if (!h) return nullptr;
    IImageList* list = nullptr;
    if (SUCCEEDED(SHGetImageList(SHIL_EXTRALARGE, IID_IImageList, (void**)&list)) && list) {
        HICON big = nullptr;
        if (SUCCEEDED(list->GetIcon(sfi.iIcon, ILD_TRANSPARENT, &big)) && big) {
            DestroyIcon(h);
            h = big;
        }
        list->Release();
    }
    Bitmap* bmp = Bitmap::FromHICON(h);
    DestroyIcon(h);
    return bmp;
}

wstring ResolveShortcut(const wstring& lnk) {
    wstring target;
    IShellLinkW* sl = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_IShellLinkW, (void**)&sl)) && sl) {
        IPersistFile* pf = nullptr;
        if (SUCCEEDED(sl->QueryInterface(IID_IPersistFile, (void**)&pf)) && pf) {
            if (SUCCEEDED(pf->Load(lnk.c_str(), STGM_READ))) {
                wchar_t buf[MAX_PATH]{};
                if (SUCCEEDED(sl->GetPath(buf, MAX_PATH, nullptr, 0)) && buf[0]) {
                    if (GetFileAttributesW(buf) != INVALID_FILE_ATTRIBUTES) target = buf;
                }
            }
            pf->Release();
        }
        sl->Release();
    }
    return target;
}

void ScanDir(const wstring& dir, vector<std::pair<wstring, wstring>>& out, int depth = 0) {
    if (depth > 4) return;
    WIN32_FIND_DATAW fd{};
    HANDLE h = FindFirstFileW((dir + L"\\*").c_str(), &fd);
    if (h == INVALID_HANDLE_VALUE) return;
    do {
        if (wcscmp(fd.cFileName, L".") == 0 || wcscmp(fd.cFileName, L"..") == 0) continue;
        wstring full = dir + L"\\" + fd.cFileName;
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
            ScanDir(full, out, depth + 1);
        } else {
            wstring n = fd.cFileName;
            if (n.size() > 4 && _wcsicmp(n.c_str() + n.size() - 4, L".lnk") == 0) {
                wstring base = n.substr(0, n.size() - 4);
                std::transform(base.begin(), base.end(), base.begin(), towlower);
                if (base.find(L"uninstall") != wstring::npos || base.find(L"удал") != wstring::npos || base.find(L"readme") != wstring::npos || base.find(L"help") != wstring::npos) continue;
                wstring target = ResolveShortcut(full);
                out.push_back({n.substr(0, n.size() - 4), target.empty() ? full : target});
            }
        }
    } while (FindNextFileW(h, &fd));
    FindClose(h);
}

void LoadApps() {
    if (g_appsLoaded) return;
    g_appsLoaded = true;
    vector<std::pair<wstring, wstring>> raw;
    wchar_t buf[MAX_PATH];
    if (SUCCEEDED(SHGetFolderPathW(nullptr, CSIDL_COMMON_PROGRAMS, nullptr, 0, buf))) ScanDir(buf, raw);
    if (SUCCEEDED(SHGetFolderPathW(nullptr, CSIDL_PROGRAMS, nullptr, 0, buf))) ScanDir(buf, raw);
    // also include system tools that stripped images hide from Start
    wchar_t windir[MAX_PATH]; GetWindowsDirectoryW(windir, MAX_PATH);
    struct Extra { const wchar_t* name; const wchar_t* rel; };
    Extra extras[] = {
        {L"cmd.exe", L"System32\\cmd.exe"},
        {L"PowerShell", L"System32\\WindowsPowerShell\\v1.0\\powershell.exe"},
        {L"Control Panel", L"System32\\control.exe"},
        {L"Registry Editor", L"System32\\regedit.exe"},
        {L"Task Manager", L"System32\\Taskmgr.exe"},
        {L"Windows Explorer", L"explorer.exe"},
        {L"Notepad", L"System32\\notepad.exe"},
        {L"Paint", L"System32\\mspaint.exe"},
        {L"Calculator", L"System32\\calc.exe"},
    };
    for (auto& e : extras) {
        wstring p = wstring(windir) + L"\\" + e.rel;
        if (GetFileAttributesW(p.c_str()) != INVALID_FILE_ATTRIBUTES) raw.push_back({e.name, p});
    }
    // dedupe by lower-case name, prefer Core X shortcuts
    std::map<wstring, std::pair<wstring, wstring>> seen;
    for (auto& it : raw) {
        wstring key = it.first;
        std::transform(key.begin(), key.end(), key.begin(), towlower);
        if (seen.find(key) == seen.end()) seen[key] = it;
    }
    for (auto& it : seen) {
        AppEntry e; e.name = it.second.first; e.path = it.second.second;
        g_apps.push_back(e);
    }
    std::sort(g_apps.begin(), g_apps.end(), [](const AppEntry& a, const AppEntry& b) {
        wstring x = a.name, y = b.name;
        std::transform(x.begin(), x.end(), x.begin(), towlower);
        std::transform(y.begin(), y.end(), y.begin(), towlower);
        return x < y;
    });
}

// ---------------------------------------------------------------- top bar

struct BarState {
    int hover = 0; // 1 logo, 2 center, 3 stats, 4 gear
    wstring title;
    bool hasTitle = false;
};

BarState g_bar;
HWND g_barWnd = nullptr;
HWND g_dashWnd = nullptr;
HWND g_launchWnd = nullptr;
RECT g_hitLogo{}, g_hitCenter{}, g_hitStats{}, g_hitGear{};
bool g_dashOpen = false, g_launchOpen = false;
bool g_launchHover = false;
HWND g_prevForeground = nullptr;
int g_calendarOffset = 0;
wstring g_query;
int g_selApp = 0;
int g_page = 0;
int g_dashHover = 0;
int g_dashHoverCal = 0;
int g_launchHoverIdx = -1;
bool g_launchClicked = false;

bool OwnWindow(HWND h) {
    return h == g_barWnd || h == g_dashWnd || h == g_launchWnd;
}

void UpdateTitle() {
    HWND fg = GetForegroundWindow();
    if (!fg || OwnWindow(fg)) return;
    wchar_t title[512]{};
    if (GetWindowTextW(fg, title, 512) > 0) {
        g_bar.title = title;
        if (g_bar.title == L"rs-desktop" || g_bar.title == L"Program Manager" || g_bar.title == L"Search" ||
            g_bar.title == L"Start" || g_bar.title == L"CoreXDashboard" || g_bar.title == L"CoreXLauncher")
            g_bar.title = L"Рабочий стол";
        g_bar.hasTitle = true;
    }
}

void BarLayout(int W, int& leftX, int& leftW, int& midX, int& midW, int& rightX, int& rightW) {
    int margin = 16, gap = 12, midWanted = 320, rightWanted = 420;
    leftX = margin;
    rightW = std::min(rightWanted, W / 3);
    midW = std::min(midWanted, W / 4);
    rightX = W - margin - rightW;
    midX = (W - midW) / 2;
    leftW = midX - gap - leftX;
    if (leftW < 220) leftW = 220;
}

void PaintBar(Graphics& g, int W, int H, bool live) {
    g.Clear(Color(0, 0, 0, 0));
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    int lx, lw, mx, mw, rx, rw;
    BarLayout(W, lx, lw, mx, mw, rx, rw);
    int y = 10, h = 44;
    // left island
    Glass(g, (float)lx, (float)y, (float)lw, (float)h, h / 2.0f);
    g_hitLogo = RECT{lx, y, lx + 150, y + h};
    Logo(g, lx + 28.0f, y + h / 2.0f, 12.5f);
    DrawText(g, L"CORE X", (float)(lx + 50), (float)y, 80, (float)h, 13.0f, Text(), FontStyleBold);
    // accent separator
    SolidBrush sep(C(108, 199, 255, 70));
    g.FillRectangle(&sep, (float)(lx + 126), (float)(y + 14), 1.0f, (float)(h - 28));
    wstring title = g_bar.hasTitle ? g_bar.title : L"Рабочий стол";
    DrawText(g, title, (float)(lx + 140), (float)y, (float)(lw - 152), (float)h, 12.0f, Muted(235));
    if (g_bar.hover == 1) StrokeRound(g, (float)lx, (float)y, (float)lw, (float)h, h / 2.0f, Accent(80), 1.0f);

    // center island: clock + date
    Glass(g, (float)mx, 8.0f, (float)mw, 48.0f, 24.0f);
    g_hitCenter = RECT{mx, 8, mx + mw, 56};
    SYSTEMTIME st{}; GetLocalTime(&st);
    wstring t = (st.wHour < 10 ? L"0" : L"") + std::to_wstring(st.wHour) + L":" + Pad2(st.wMinute);
    DrawText(g, t, (float)(mx + 24), 8.0f, 128.0f, 48.0f, 22.0f, Text(), FontStyleBold, StringAlignmentNear);
    SolidBrush vsep(C(255, 255, 255, 44));
    g.FillRectangle(&vsep, (float)(mx + mw / 2 + 4), 20.0f, 1.0f, 24.0f);
    DrawText(g, DayRu(DayOfWeek(st.wYear, st.wMonth, st.wDay)), (float)(mx + mw / 2 + 18), 14.0f, 120, 18, 11.0f, Accent(235));
    DrawText(g, std::to_wstring(st.wDay) + L" " + MonthRuGen(st.wMonth), (float)(mx + mw / 2 + 18), 31.0f, (float)(mw - mw / 2 - 32), 18, 11.0f, Muted(235));
    // tiny accent dot
    SolidBrush dot(Accent(230));
    g.FillEllipse(&dot, (float)(mx + 12), 27.0f, 4.0f, 4.0f);
    if (g_bar.hover == 2) StrokeRound(g, (float)mx, 8.0f, (float)mw, 48.0f, 24.0f, Accent(80), 1.0f);

    // right island: stats + gear
    Glass(g, (float)rx, (float)y, (float)rw, (float)h, h / 2.0f);
    g_hitGear = RECT{rx + rw - 48, y, rx + rw, y + h};
    int statW = 82;
    int sx = rx + 10;
    struct SItem { const wchar_t* label; int val; const wchar_t* glyph; Color color; };
    SItem items[3] = {
        {L"CPU", g_stats.cpu, L"\uE950", Accent()},
        {L"RAM", g_stats.ram, L"\uE964", Accent2()},
        {L"DISK", g_stats.disk, L"\uEDA2", Good()},
    };
    for (int i = 0; i < 3; ++i) {
        int cx = sx + i * statW + 14;
        Ring(g, (float)cx, (float)(y + 15), 8.0f, (float)items[i].val, items[i].color, 2.6f);
        DrawText(g, items[i].label, (float)(cx + 13), (float)(y + 4), 34, 14, 7.5f, Muted(220));
        wstring v = std::to_wstring(items[i].val) + L"%";
        DrawText(g, v, (float)(cx + 13), (float)(y + 17), 40, 16, 10.5f, Text(240), FontStyleBold);
        if (i < 2) {
            SolidBrush s2(C(255, 255, 255, 30));
            g.FillRectangle(&s2, (float)(rx + 10 + (i + 1) * statW + 2), (float)(y + 13), 1.0f, 18.0f);
        }
    }
    g_hitStats = RECT{rx, y, rx + rw - 46, y + h};
    // gear
    bool gearHover = g_bar.hover == 4;
    if (gearHover) FillRound(g, (float)(rx + rw - 42), (float)(y + 3), 36, 38, 19, Color(50, 108, 199, 255));
    DrawIcon(g, (wchar_t)0xE713, (float)(rx + rw - 24), (float)(y + 22), 16.0f, gearHover ? Text() : Muted(240));
    if (g_bar.hover == 3) StrokeRound(g, (float)rx, (float)y, (float)rw, (float)h, h / 2.0f, Accent(80), 1.0f);

    // accent glow line under center island
    for (int i = 0; i < 6; ++i) {
        SolidBrush glow(Color((BYTE)(16 - i * 2), 108, 199, 255));
        float w = (float)(mw - 100 + i * 24);
        g.FillRectangle(&glow, (float)((W - w) / 2), 57.0f + i * 0.6f, w, 1.2f);
    }
}

// ---------------------------------------------------------------- dashboard

void SectionLabel(Graphics& g, const wchar_t* s, float x, float y) {
    DrawText(g, s, x, y, 400, 18, 10.5f, Muted(220), FontStyleBold);
    // letterspacing impossible in GDI+, keep simple
}

struct ToggleTile {
    const wchar_t* label;
    wchar_t glyph;
    bool active;
    int action;
};
bool g_dnd = false;

void DrawGraph(Graphics& g, float x, float y, float w, float h, const vector<int>& v, const Color& color) {
    if (v.size() < 2) return;
    int n = (int)v.size();
    vector<PointF> pts;
    for (int i = 0; i < n; ++i) {
        float px = x + w * i / (float)(n - 1);
        float py = y + h - h * Clamp((float)v[i] / 100.0f, 0.0f, 1.0f);
        pts.push_back(PointF(px, py));
    }
    // area
    GraphicsPath area;
    area.AddLine(x, y + h, pts[0].X, pts[0].Y);
    for (size_t i = 1; i < pts.size(); ++i) area.AddLine(pts[i - 1], pts[i]);
    area.AddLine(pts.back().X, pts.back().Y, x + w, y + h);
    area.CloseFigure();
    LinearGradientBrush lg(PointF(x, y), PointF(x, y + h), Color(80, color.GetR(), color.GetG(), color.GetB()), Color(0, color.GetR(), color.GetG(), color.GetB()));
    g.FillPath(&lg, &area);
    Pen pen(color, 1.8f);
    g.DrawLines(&pen, pts.data(), (int)pts.size());
}

void DrawCalendar(Graphics& g, float x, float y, float w, float h) {
    SYSTEMTIME now{}; GetLocalTime(&now);
    int total = (now.wYear * 12 + (now.wMonth - 1)) + g_calendarOffset;
    int year = total / 12, month = total % 12 + 1;
    Glass(g, x, y, w, h, 22.0f, false);
    DrawText(g, std::wstring(MonthRu(month)) + L" " + std::to_wstring(year), x + 22, y + 14, w - 90, 30, 16.0f, Text(), FontStyleBold);
    // arrows
    for (int i = 0; i < 2; ++i) {
        float bx = x + w - 82 + i * 32;
        bool hov = g_dashHoverCal == (i + 1);
        if (hov) FillRound(g, bx, y + 16, 26, 26, 13, Color(54, 108, 199, 255));
        DrawIcon(g, i == 0 ? (wchar_t)0xE76B : (wchar_t)0xE76C, bx + 13, y + 29, 11.0f, hov ? Text() : Muted(235));
    }
    const wchar_t* wd[] = {L"Пн", L"Вт", L"Ср", L"Чт", L"Пт", L"Сб", L"Вс"};
    float cw = (w - 44) / 7.0f;
    for (int i = 0; i < 7; ++i) DrawText(g, wd[i], x + 22 + i * cw, y + 52, cw, 18, 10.0f, Muted(200), FontStyleRegular, StringAlignmentCenter);
    int first = (DayOfWeek(year, month, 1) + 6) % 7; // Monday = 0
    int days = DaysInMonth(year, month);
    float top = y + 78, rh = (h - 96) / 6.0f;
    for (int d = 1; d <= days; ++d) {
        int idx = first + d - 1;
        int col = idx % 7, row = idx / 7;
        float cx = x + 22 + col * cw, cy = top + row * rh;
        bool today = (g_calendarOffset == 0 && d == now.wDay);
        if (today) {
            for (int k = 5; k >= 1; --k) {
                SolidBrush glow(Color((BYTE)(7 * (6 - k)), 108, 199, 255));
                g.FillEllipse(&glow, cx + cw / 2 - 15 - k * 1.5f, cy + rh / 2 - 15 - k * 1.5f, 30.0f + k * 3.0f, 30.0f + k * 3.0f);
            }
            SolidBrush b(Accent());
            g.FillEllipse(&b, cx + cw / 2 - 14, cy + rh / 2 - 14, 28.0f, 28.0f);
        }
        wstring ds = std::to_wstring(d);
        DrawText(g, ds, cx, cy, cw, rh, 11.5f, today ? C(10, 20, 34) : Text(235), today ? FontStyleBold : FontStyleRegular, StringAlignmentCenter);
    }
}

void DrawDashboard(Graphics& g, int W, int H) {
    g.Clear(Color(0, 0, 0, 0));
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);

    // dim + vignette backdrop
    LinearGradientBrush dim(PointF(0, 0), PointF(0, (float)H), Color(176, 4, 9, 20), Color(206, 2, 5, 12));
    g.FillRectangle(&dim, 0, 0, W, H);
    for (int i = 0; i < 5; ++i) {
        SolidBrush halo(Color((BYTE)(10 - i * 2), 64, 140, 255));
        g.FillEllipse(&halo, W * 0.5f - 380 - i * 80, H * 0.5f - 260 - i * 50, 760.0f + i * 160.0f, 520.0f + i * 100.0f);
    }

    float cw = std::min(1080.0f, W - 120.0f), ch = std::min(664.0f, H - 120.0f);
    float cx = (W - cw) / 2, cy = (H - ch) / 2;
    Glass(g, cx, cy, cw, ch, 30.0f);

    // header
    DrawText(g, L"Центр управления", cx + 42, cy + 26, 540, 40, 26.0f, Text(), FontStyleBold);
    DrawText(g, L"C O R E   X   ·   A U R O R A", cx + 44, cy + 64, 420, 18, 9.5f, Accent(230), FontStyleBold);
    SYSTEMTIME st{}; GetLocalTime(&st);
    wstring time = (st.wHour < 10 ? L"0" : L"") + std::to_wstring(st.wHour) + L":" + Pad2(st.wMinute);
    DrawText(g, time, cx + cw - 170, cy + 22, 110, 34, 22.0f, Text(), FontStyleBold, StringAlignmentFar);
    DrawText(g, std::to_wstring(st.wDay) + L" " + MonthRuGen(st.wMonth) + L" " + std::to_wstring(st.wYear), cx + cw - 250, cy + 58, 190, 20, 11.0f, Muted(230), FontStyleRegular, StringAlignmentFar);
    // close button
    RECT closeRect{(LONG)(cx + cw - 58), (LONG)(cy + 22), (LONG)(cx + cw - 26), (LONG)(cy + 54)};
    bool closeHover = false;
    POINT pt{}; GetCursorPos(&pt); ScreenToClient(g_dashWnd, &pt);
    if (PtInRect(&closeRect, pt)) closeHover = true;
    if (closeHover) FillRound(g, (float)closeRect.left, (float)closeRect.top, 32, 32, 16, Color(70, 255, 90, 90));
    DrawIcon(g, (wchar_t)0xE711, cx + cw - 42, cy + 38, 11.0f, closeHover ? Text() : Muted(230));

    float leftX = cx + 42, rightX = cx + cw - 42 - 470, colW = 470;
    float y = cy + 104;

    SectionLabel(g, L"БЫСТРЫЕ ДЕЙСТВИЯ", leftX, y);
    y += 24;
    ToggleTile tiles[8] = {
        {L"Wi-Fi", (wchar_t)0xE701, false, 1},
        {L"Bluetooth", (wchar_t)0xE702, false, 2},
        {L"Фокус", (wchar_t)0xE7F5, g_dnd, 3},
        {L"Night light", (wchar_t)0xE706, false, 4},
        {L"Keep awake", (wchar_t)0xE945, g_keepAwake, 5},
        {L"Game mode", (wchar_t)0xE7FC, false, 6},
        {L"Airplane", (wchar_t)0xE709, false, 7},
        {L"Параметры", (wchar_t)0xE713, false, 8},
    };
    float tw = (colW - 3 * 10) / 4.0f, th = 78;
    for (int i = 0; i < 8; ++i) {
        int col = i % 4, row = i / 4;
        float tx = leftX + col * (tw + 10), ty = y + row * (th + 10);
        bool hov = false;
        RECT r{(LONG)tx, (LONG)ty, (LONG)(tx + tw), (LONG)(ty + th)};
        if (PtInRect(&r, pt) && g_dashOpen) hov = true;
        if (tiles[i].active) {
            for (int k = 7; k >= 1; --k) FillRound(g, tx - k * 1.4f, ty - k * 1.4f + 2, tw + k * 2.8f, th + k * 2.8f, 18 + k * 1.4f, Color((BYTE)(5 * (8 - k)), 77, 141, 255));
            GraphicsPath p; BuildRound(p, tx, ty, tw, th, 18);
            LinearGradientBrush lg(PointF(tx, ty), PointF(tx + tw, ty + th), C(76, 146, 255), C(48, 100, 235));
            g.FillPath(&lg, &p);
            Pen pen(Color(120, 190, 235, 255), 1.0f); g.DrawPath(&pen, &p);
        } else {
            FillRound(g, tx, ty, tw, th, 18, hov ? C(28, 54, 92, 190) : C(18, 34, 58, 160));
            StrokeRound(g, tx, ty, tw, th, 18, hov ? C(108, 199, 255, 150) : C(255, 255, 255, 34), 1.0f);
        }
        DrawIcon(g, tiles[i].glyph, tx + tw / 2, ty + 26, 19.0f, tiles[i].active ? C(255, 255, 255) : Text(230));
        DrawText(g, tiles[i].label, tx + 4, ty + 46, tw - 8, 22, 10.5f, tiles[i].active ? C(255, 255, 255) : Text(235), FontStyleBold, StringAlignmentCenter);
    }
    y += 2 * th + 10 + 24;

    SectionLabel(g, L"СИСТЕМА", leftX, y);
    y += 24;
    Glass(g, leftX, y, colW, 168, 22.0f, false);
    struct Gauge { const wchar_t* label; int val; Color color; };
    Gauge gs[3] = {{L"Процессор", g_stats.cpu, Accent()}, {L"Память", g_stats.ram, Accent2()}, {L"Диск C:", g_stats.disk, Good()}};
    for (int i = 0; i < 3; ++i) {
        float gx = leftX + 36 + i * 150, gy = y + 36;
        for (int k = 5; k >= 1; --k) {
            Pen glow(Color((BYTE)(8 * (6 - k)), gs[i].color.GetR(), gs[i].color.GetG(), gs[i].color.GetB()), 4.0f + k * 2.0f);
            g.DrawArc(&glow, gx - 29 - k * 1.1f, gy - 29 - k * 1.1f, 58 + k * 2.2f, 58 + k * 2.2f, -90, 360.0f * Clamp((float)gs[i].val, 0, 100) / 100.0f);
        }
        Ring(g, gx, gy, 28.0f, (float)gs[i].val, gs[i].color, 4.6f);
        DrawText(g, std::to_wstring(gs[i].val) + L"%", gx - 28, gy - 16, 56, 24, 13.5f, Text(), FontStyleBold, StringAlignmentCenter);
        DrawText(g, gs[i].label, gx - 55, gy + 36, 110, 20, 10.0f, Muted(225), FontStyleRegular, StringAlignmentCenter);
        DrawGraph(g, leftX + 12 + i * 150, y + 96, 126, 56, i == 0 ? g_stats.cpuHist : (i == 1 ? g_stats.ramHist : g_stats.diskHist), gs[i].color);
    }
    y += 168 + 18;

    // power buttons
    struct Pwr { const wchar_t* label; wchar_t glyph; int action; };
    Pwr pw[4] = {{L"Блокировка", (wchar_t)0xE72E, 1}, {L"Сон", (wchar_t)0xE708, 2}, {L"Перезагрузка", (wchar_t)0xE72C, 3}, {L"Выключение", (wchar_t)0xE7E8, 4}};
    float pwid = (colW - 3 * 10) / 4.0f;
    for (int i = 0; i < 4; ++i) {
        float px = leftX + i * (pwid + 10);
        RECT r{(LONG)px, (LONG)y, (LONG)(px + pwid), (LONG)(y + 42)};
        bool hov = PtInRect(&r, pt) && g_dashOpen;
        FillRound(g, px, y, pwid, 42, 21, hov ? C(40, 72, 120, 200) : C(16, 30, 52, 160));
        StrokeRound(g, px, y, pwid, 42, 21, hov ? Accent(150) : C(255, 255, 255, 34), 1.0f);
        DrawIcon(g, pw[i].glyph, px + pwid / 2, y + 13, 13.0f, i == 3 ? C(255, 150, 150) : Text(230));
        DrawText(g, pw[i].label, px + 2, y + 22, pwid - 4, 16, 8.5f, Muted(235), FontStyleRegular, StringAlignmentCenter);
    }

    // right column: calendar + about
    DrawCalendar(g, rightX, cy + 104, colW, 300);
    float ay = cy + 104 + 300 + 18;
    Glass(g, rightX, ay, colW, 176, 22.0f, false);
    DrawText(g, L"О СИСТЕМЕ", rightX + 22, ay + 16, 200, 18, 10.5f, Muted(220), FontStyleBold);
    DrawText(g, L"Core X Aurora 1.0", rightX + 22, ay + 40, colW - 44, 26, 17.0f, Text(), FontStyleBold);
    DrawText(g, L"Core X Shell · собственный рабочий стол на Rust", rightX + 22, ay + 68, colW - 44, 20, 10.5f, Muted(220));
    wchar_t line[256];
    swprintf(line, 256, L"Процессов: %d    Память: %.1f / %.1f ГБ", g_stats.processes, (g_stats.totalRam - g_stats.freeRam) / 1073741824.0, g_stats.totalRam / 1073741824.0);
    DrawText(g, line, rightX + 22, ay + 98, colW - 44, 20, 10.5f, Text(230));
    swprintf(line, 256, L"Диск C: свободно %.1f ГБ    Аптайм: %llu ч %llu мин", g_stats.freeDisk / 1073741824.0, g_stats.uptimeSec / 3600, (g_stats.uptimeSec / 60) % 60);
    DrawText(g, line, rightX + 22, ay + 122, colW - 44, 20, 10.5f, Text(230));
    DrawText(g, L"Ctrl+Alt+D — центр управления · Esc — закрыть", cx + 42, cy + ch - 34, 600, 18, 9.5f, Muted(180));

    // accent hairline at the top of the card
    LinearGradientBrush lineBrush(PointF(cx + 60, cy), PointF(cx + cw - 60, cy), Color(0, 108, 199, 255), Color(0, 108, 199, 255));
    // draw as three segments: transparent -> accent -> transparent
    {
        LinearGradientBrush b1(PointF(cx + 80, cy + 1), PointF(cx + cw / 2, cy + 1), Color(0, 108, 199, 255), Color(150, 108, 199, 255));
        g.FillRectangle(&b1, cx + 80, cy + 1, cw / 2 - 80, 1.4f);
        LinearGradientBrush b2(PointF(cx + cw / 2, cy + 1), PointF(cx + cw - 80, cy + 1), Color(150, 108, 199, 255), Color(0, 108, 199, 255));
        g.FillRectangle(&b2, cx + cw / 2, cy + 1, cw / 2 - 80, 1.4f);
    }
}

// ---------------------------------------------------------------- launcher

void FilterApps() {
    // filtering is done at draw time from g_apps and g_query
}

void DrawLauncher(Graphics& g, int W, int H) {
    g.Clear(Color(0, 0, 0, 0));
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    LinearGradientBrush dim(PointF(0, 0), PointF(0, (float)H), Color(185, 4, 9, 20), Color(215, 2, 5, 12));
    g.FillRectangle(&dim, 0, 0, W, H);
    for (int i = 0; i < 5; ++i) {
        SolidBrush halo(Color((BYTE)(10 - i * 2), 64, 140, 255));
        g.FillEllipse(&halo, W * 0.5f - 380 - i * 80, H * 0.5f - 260 - i * 50, 760.0f + i * 160.0f, 520.0f + i * 100.0f);
    }
    float cw = std::min(980.0f, W - 120.0f), ch = std::min(640.0f, H - 120.0f);
    float cx = (W - cw) / 2, cy = (H - ch) / 2;
    Glass(g, cx, cy, cw, ch, 30.0f);

    DrawText(g, L"Приложения", cx + 40, cy + 26, 500, 34, 22.0f, Text(), FontStyleBold);
    DrawText(g, L"C O R E   X   ·   L A U N C H E R", cx + 42, cy + 60, 400, 18, 9.0f, Accent(230), FontStyleBold);
    // search pill
    float sx = cx + 40, sy = cy + 88, sw = cw - 80, sh = 50;
    FillRound(g, sx, sy, sw, sh, 25, C(14, 28, 50, 200));
    StrokeRound(g, sx, sy, sw, sh, 25, C(70, 150, 220, 255), 1.2f);
    DrawIcon(g, (wchar_t)0xE721, sx + 28, sy + sh / 2, 15.0f, Accent(230));
    if (g_query.empty()) DrawText(g, L"Поиск приложений…", sx + 46, sy, sw - 80, sh, 13.5f, Muted(180));
    else DrawText(g, g_query, sx + 46, sy, sw - 80, sh, 13.5f, Text(), FontStyleRegular);
    if ((GetTickCount64() / 500) % 2 == 0 && g_launchOpen) {
        // caret position approximate: width measured with a GraphicsPath? keep simple: after text estimate
        Font font(kFamily, 13.5f, FontStyleRegular, UnitPixel);
        RectF box; g.MeasureString(g_query.c_str(), -1, &font, PointF(0, 0), &box);
        SolidBrush caret(Accent());
        g.FillRectangle(&caret, sx + 48 + box.Width, sy + 14, 1.5f, 22.0f);
    }

    // visible app list filtered
    vector<int> vis;
    wstring q = g_query;
    std::transform(q.begin(), q.end(), q.begin(), towlower);
    for (int i = 0; i < (int)g_apps.size(); ++i) {
        if (q.empty()) { vis.push_back(i); continue; }
        wstring n = g_apps[i].name; std::transform(n.begin(), n.end(), n.begin(), towlower);
        if (n.find(q) != wstring::npos) vis.push_back(i);
    }
    if (g_selApp >= (int)vis.size()) g_selApp = std::max(0, (int)vis.size() - 1);
    int cols = 6, rows = 3;
    int perPage = cols * rows;
    int pages = std::max(1, ((int)vis.size() + perPage - 1) / perPage);
    if (g_page >= pages) g_page = pages - 1;
    if (g_page < 0) g_page = 0;
    int base = g_page * perPage;
    float gridX = cx + 40, gridY = cy + 160;
    float tileW = (cw - 80) / cols, tileH = 128;
    if (vis.empty()) {
        DrawText(g, L"Ничего не найдено", cx + 40, cy + 240, cw - 80, 40, 15.0f, Muted(200), FontStyleRegular, StringAlignmentCenter);
    }
    for (int i = 0; i < (int)vis.size() && i < perPage; ++i) {
        int idx = base + i;
        int col = i % cols, row = i / cols;
        float tx = gridX + col * tileW, ty = gridY + row * tileH;
        bool sel = (idx == g_selApp);
        if (sel) {
            for (int k = 6; k >= 1; --k) FillRound(g, tx + 8 - k * 1.4f, ty + 4 - k * 1.4f, tileW - 16 + k * 2.8f, tileH - 16 + k * 2.8f, 20.0f + k, Color((BYTE)(5 * (7 - k)), 77, 141, 255));
            FillRound(g, tx + 8, ty + 4, tileW - 16, tileH - 16, 20, C(30, 56, 96, 190));
            StrokeRound(g, tx + 8, ty + 4, tileW - 16, tileH - 16, 20, Accent(200), 1.2f);
        }
        AppEntry& e = g_apps[vis[i]];
        if (!e.icon) e.icon = LoadIconFor(e.path);
        if (e.icon) g.DrawImage(e.icon, tx + tileW / 2 - 26, ty + 22, 52.0f, 52.0f);
        else { FillRound(g, tx + tileW / 2 - 24, ty + 24, 48, 48, 14, C(50, 80, 130, 220)); DrawIcon(g, (wchar_t)0xE8B7, tx + tileW / 2, ty + 48, 18, Text()); }
        DrawText(g, e.name, tx + 8, ty + 84, tileW - 16, 26, 10.5f, sel ? Text() : Text(225), sel ? FontStyleBold : FontStyleRegular, StringAlignmentCenter);
    }
    // page dots
    if (pages > 1) {
        float dotsW = pages * 14.0f;
        for (int p = 0; p < pages; ++p) {
            SolidBrush b(p == g_page ? Accent() : C(70, 148, 170, 200));
            g.FillEllipse(&b, cx + cw / 2 - dotsW / 2 + p * 14 + 4, cy + ch - 38, 6.0f, 6.0f);
        }
    }
    DrawText(g, L"↑↓←→ — выбор · Enter — открыть · Esc — закрыть", cx + 40, cy + ch - 34, 700, 18, 9.5f, Muted(185));
    DrawText(g, std::to_wstring(vis.size()) + L" приложений", cx + cw - 200, cy + ch - 34, 160, 18, 9.5f, Muted(185), FontStyleRegular, StringAlignmentFar);
}

// ---------------------------------------------------------------- window plumbing

bool PtIn(const RECT& r, LPARAM lp) { POINT p{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)}; return PtInRect(&r, p) != 0; }

void DrawBarToLayered(HWND hwnd) {
    RECT rc{}; GetClientRect(hwnd, &rc);
    int W = rc.right, H = rc.bottom;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    BITMAPINFO bi{};
    bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
    bi.bmiHeader.biWidth = W; bi.bmiHeader.biHeight = -H;
    bi.bmiHeader.biPlanes = 1; bi.bmiHeader.biBitCount = 32; bi.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP hbm = CreateDIBSection(screen, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    HGDIOBJ old = SelectObject(mem, hbm);
    memset(bits, 0, (size_t)W * H * 4);
    {
        Bitmap bmp(W, H, W * 4, PixelFormat32bppPARGB, (BYTE*)bits);
        Graphics g(&bmp);
        PaintBar(g, W, H, true);
    }
    POINT pt{0, 0}; SIZE sz{W, H}; POINT src{0, 0};
    BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(hwnd, screen, &pt, &sz, mem, &src, 0, &bf, ULW_ALPHA);
    SelectObject(mem, old); DeleteObject(hbm); DeleteDC(mem); ReleaseDC(nullptr, screen);
    // Only the three islands take clicks; transparent gaps pass through to windows underneath.
    int lx, lw, mx, mw, rx, rw;
    BarLayout(W, lx, lw, mx, mw, rx, rw);
    HRGN all = CreateRectRgn(0, 0, 0, 0);
    auto add = [&](int x, int y, int w, int h, int r) {
        HRGN part = CreateRoundRectRgn(x, y, x + w + 1, y + h + 1, r, r);
        CombineRgn(all, all, part, RGN_OR);
        DeleteObject(part);
    };
    add(lx, 10, lw, 44, 44);
    add(mx, 8, mw, 48, 48);
    add(rx, 10, rw, 44, 44);
    SetWindowRgn(hwnd, all, TRUE);
}

void PlaceAppBar() {
    if (!g_barWnd) return;
    int W = GetSystemMetrics(SM_CXSCREEN);
    APPBARDATA abd{};
    abd.cbSize = sizeof(abd);
    abd.hWnd = g_barWnd;
    abd.uEdge = ABE_TOP;
    abd.rc = RECT{0, 0, W, kBarH};
    SHAppBarMessage(ABM_QUERYPOS, &abd);
    abd.rc.bottom = abd.rc.top + kBarH;
    SHAppBarMessage(ABM_SETPOS, &abd);
}

void DrawDashToLayered(HWND hwnd) {
    RECT rc{}; GetClientRect(hwnd, &rc);
    int W = rc.right, H = rc.bottom;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    BITMAPINFO bi{}; bi.bmiHeader.biSize = sizeof(bi.bmiHeader); bi.bmiHeader.biWidth = W; bi.bmiHeader.biHeight = -H; bi.bmiHeader.biPlanes = 1; bi.bmiHeader.biBitCount = 32; bi.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP hbm = CreateDIBSection(screen, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    HGDIOBJ old = SelectObject(mem, hbm);
    memset(bits, 0, (size_t)W * H * 4);
    {
        Bitmap bmp(W, H, W * 4, PixelFormat32bppPARGB, (BYTE*)bits);
        Graphics g(&bmp);
        DrawDashboard(g, W, H);
    }
    POINT pt{0, 0}; SIZE sz{W, H}; POINT src{0, 0}; BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(hwnd, screen, &pt, &sz, mem, &src, 0, &bf, ULW_ALPHA);
    SelectObject(mem, old); DeleteObject(hbm); DeleteDC(mem); ReleaseDC(nullptr, screen);
}

void DrawLaunchToLayered(HWND hwnd) {
    RECT rc{}; GetClientRect(hwnd, &rc);
    int W = rc.right, H = rc.bottom;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    BITMAPINFO bi{}; bi.bmiHeader.biSize = sizeof(bi.bmiHeader); bi.bmiHeader.biWidth = W; bi.bmiHeader.biHeight = -H; bi.bmiHeader.biPlanes = 1; bi.bmiHeader.biBitCount = 32; bi.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP hbm = CreateDIBSection(screen, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    HGDIOBJ old = SelectObject(mem, hbm);
    memset(bits, 0, (size_t)W * H * 4);
    {
        Bitmap bmp(W, H, W * 4, PixelFormat32bppPARGB, (BYTE*)bits);
        Graphics g(&bmp);
        DrawLauncher(g, W, H);
    }
    POINT pt{0, 0}; SIZE sz{W, H}; POINT src{0, 0}; BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(hwnd, screen, &pt, &sz, mem, &src, 0, &bf, ULW_ALPHA);
    SelectObject(mem, old); DeleteObject(hbm); DeleteDC(mem); ReleaseDC(nullptr, screen);
}

// actions
void DoAction(int action);

void OpenDashboard(HWND owner) {
    if (g_dashOpen) return;
    g_dashOpen = true;
    g_dnd = ReadDnd();
    g_calendarOffset = 0;
    g_prevForeground = GetForegroundWindow();
    SetWindowPos(g_dashWnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    ShowWindow(g_dashWnd, SW_SHOW);
    SetForegroundWindow(g_dashWnd);
    DrawDashToLayered(g_dashWnd);
}
void CloseDashboard() {
    if (!g_dashOpen) return;
    g_dashOpen = false;
    ShowWindow(g_dashWnd, SW_HIDE);
    if (g_prevForeground && IsWindow(g_prevForeground)) SetForegroundWindow(g_prevForeground);
}
void OpenLauncher() {
    if (g_launchOpen) return;
    LoadApps();
    g_launchOpen = true;
    g_query.clear();
    g_selApp = 0;
    g_page = 0;
    g_prevForeground = GetForegroundWindow();
    SetWindowPos(g_launchWnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    ShowWindow(g_launchWnd, SW_SHOW);
    SetForegroundWindow(g_launchWnd);
    DrawLaunchToLayered(g_launchWnd);
}
void CloseLauncher() {
    if (!g_launchOpen) return;
    g_launchOpen = false;
    ShowWindow(g_launchWnd, SW_HIDE);
    if (g_prevForeground && IsWindow(g_prevForeground)) SetForegroundWindow(g_prevForeground);
}
void LaunchSelected() {
    vector<int> vis;
    wstring q = g_query; std::transform(q.begin(), q.end(), q.begin(), towlower);
    for (int i = 0; i < (int)g_apps.size(); ++i) {
        if (q.empty()) { vis.push_back(i); continue; }
        wstring n = g_apps[i].name; std::transform(n.begin(), n.end(), n.begin(), towlower);
        if (n.find(q) != wstring::npos) vis.push_back(i);
    }
    if (vis.empty()) return;
    int idx = std::min(std::max(g_selApp, 0), (int)vis.size() - 1);
    ShellExecuteW(nullptr, L"open", g_apps[vis[idx]].path.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
    CloseLauncher();
}

void DoAction(int action) {
    switch (action) {
        case 1: OpenSettings(L"ms-settings:network-wifi"); break;
        case 2: OpenSettings(L"ms-settings:bluetooth"); break;
        case 3: g_dnd = !g_dnd; WriteDnd(g_dnd); break;
        case 4: OpenSettings(L"ms-settings:nightlight"); break;
        case 5: SetKeepAwake(!g_keepAwake); break;
        case 6: OpenSettings(L"ms-settings:gaming-gamemode"); break;
        case 7: OpenSettings(L"ms-settings:network-airplanemode"); break;
        case 8: OpenSettings(L"ms-settings:"); break;
        case 11: LockWorkStation(); break;
        case 12: ShellExecuteW(nullptr, L"open", L"rundll32.exe", L"powrprof.dll,SetSuspendState 0,1,0", nullptr, SW_HIDE); break;
        case 13: ShellExecuteW(nullptr, L"open", L"shutdown.exe", L"/r /t 0", nullptr, SW_HIDE); break;
        case 14: ShellExecuteW(nullptr, L"open", L"shutdown.exe", L"/s /t 0", nullptr, SW_HIDE); break;
    }
}

LRESULT CALLBACK BarProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
        case WM_MOUSEMOVE: {
            int hover = 0;
            if (PtIn(g_hitGear, lp)) hover = 4;
            else if (PtIn(g_hitStats, lp)) hover = 3;
            else if (PtIn(g_hitCenter, lp)) hover = 2;
            else if (PtIn(g_hitLogo, lp)) hover = 1;
            if (hover != g_bar.hover) {
                g_bar.hover = hover;
                InvalidateRect(hwnd, nullptr, FALSE);
                TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
                TrackMouseEvent(&tme);
            }
            return 0;
        }
        case WM_MOUSELEAVE:
            if (g_bar.hover) { g_bar.hover = 0; InvalidateRect(hwnd, nullptr, FALSE); }
            return 0;
        case WM_LBUTTONUP: {
            if (PtIn(g_hitLogo, lp)) OpenLauncher();
            else if (PtIn(g_hitCenter, lp) || PtIn(g_hitStats, lp) || PtIn(g_hitGear, lp)) OpenDashboard(hwnd);
            return 0;
        }
        case WM_RBUTTONUP: {
            HMENU m = CreatePopupMenu();
            AppendMenuW(m, MF_STRING, 1, L"Центр управления");
            AppendMenuW(m, MF_STRING, 2, L"Приложения");
            AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
            AppendMenuW(m, MF_STRING, 3, L"Выход");
            POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
            ClientToScreen(hwnd, &pt);
            SetForegroundWindow(hwnd);
            int cmd = TrackPopupMenu(m, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0, hwnd, nullptr);
            PostMessageW(hwnd, WM_NULL, 0, 0);
            DestroyMenu(m);
            if (cmd == 1) OpenDashboard(hwnd);
            else if (cmd == 2) OpenLauncher();
            else if (cmd == 3) PostQuitMessage(0);
            return 0;
        }
        case WM_LBUTTONDBLCLK:
            return 0;
        case WM_TIMER:
            SampleStats();
            UpdateTitle();
            DrawBarToLayered(hwnd);
            if (g_dashOpen) DrawDashToLayered(g_dashWnd);
            if (g_launchOpen) DrawLaunchToLayered(g_launchWnd);
            return 0;
        case WM_APP + 1:
            if (wp == ABN_POSCHANGED) PlaceAppBar();
            return 0;
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            BeginPaint(hwnd, &ps);
            EndPaint(hwnd, &ps);
            return 0;
        }
        case WM_ERASEBKGND: return 1;
        case WM_DESTROY: {
            APPBARDATA abd{};
            abd.cbSize = sizeof(abd);
            abd.hWnd = hwnd;
            SHAppBarMessage(ABM_REMOVE, &abd);
            PostQuitMessage(0);
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT CALLBACK OverlayProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    bool dash = (hwnd == g_dashWnd);
    switch (msg) {
        case WM_MOUSEMOVE: {
            if (dash) {
                int hover = 0;
                POINT p{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
                SYSTEMTIME now{}; GetLocalTime(&now);
                float cw = std::min(1080.0f, (float)GetSystemMetrics(SM_CXSCREEN) - 120.0f), ch = std::min(664.0f, (float)GetSystemMetrics(SM_CYSCREEN) - 120.0f);
                float cx = (GetSystemMetrics(SM_CXSCREEN) - cw) / 2, cy = (GetSystemMetrics(SM_CYSCREEN) - ch) / 2;
                RECT rr{(LONG)(cx + cw - 88), (LONG)(cy + 16), (LONG)(cx + cw - 22), (LONG)(cy + 60)};
                if (PtInRect(&rr, p)) hover = 1;
                if (hover != g_dashHover) { g_dashHover = hover; InvalidateRect(hwnd, nullptr, FALSE); }
            } else if (!dash && g_launchOpen) {
                // hover tracking is optional
            }
            return 0;
        }
        case WM_LBUTTONUP: {
            if (dash) {
                int W = GetSystemMetrics(SM_CXSCREEN), H = GetSystemMetrics(SM_CYSCREEN);
                float cw = std::min(1080.0f, W - 120.0f), ch = std::min(664.0f, H - 120.0f);
                float cx = (W - cw) / 2, cy = (H - ch) / 2;
                int x = GET_X_LPARAM(lp), y = GET_Y_LPARAM(lp);
                RECT closeRect{(LONG)(cx + cw - 58), (LONG)(cy + 22), (LONG)(cx + cw - 26), (LONG)(cy + 54)};
                if (x >= closeRect.left && x <= closeRect.right && y >= closeRect.top && y <= closeRect.bottom) { CloseDashboard(); return 0; }
                if (x < cx || x > cx + cw || y < cy || y > cy + ch) { CloseDashboard(); return 0; }
                float leftX = cx + 42, rightX = cx + cw - 42 - 470;
                // quick toggles
                float y0 = cy + 128;
                float tw = (470 - 3 * 10) / 4.0f, th = 78;
                for (int i = 0; i < 8; ++i) {
                    int col = i % 4, row = i / 4;
                    float tx = leftX + col * (tw + 10), ty = y0 + row * (th + 10);
                    if (x >= tx && x <= tx + tw && y >= ty && y <= ty + th) {
                        int action = i + 1;
                        DoAction(action);
                        if (action == 3 || action == 5) DrawDashToLayered(hwnd);
                        else CloseDashboard();
                        return 0;
                    }
                }
                // calendar arrows
                float calY = cy + 104;
                for (int i = 0; i < 2; ++i) {
                    float bx = rightX + 470 - 82 + i * 32;
                    if (x >= bx && x <= bx + 26 && y >= calY + 16 && y <= calY + 42) { g_calendarOffset += (i == 0 ? -1 : 1); DrawDashToLayered(hwnd); return 0; }
                }
                // power buttons
                float py = y0 + 2 * th + 10 + 24 + 24 + 168 + 18;
                float pwid = (470 - 3 * 10) / 4.0f;
                for (int i = 0; i < 4; ++i) {
                    float px = leftX + i * (pwid + 10);
                    if (x >= px && x <= px + pwid && y >= py && y <= py + 42) { DoAction(11 + i); CloseDashboard(); return 0; }
                }
                return 0;
            }
            if (g_launchOpen) {
                int W = GetSystemMetrics(SM_CXSCREEN), H = GetSystemMetrics(SM_CYSCREEN);
                float cw = std::min(980.0f, W - 120.0f), ch = std::min(640.0f, H - 120.0f);
                float cx = (W - cw) / 2, cy = (H - ch) / 2;
                int x = GET_X_LPARAM(lp), y = GET_Y_LPARAM(lp);
                if (x < cx || x > cx + cw || y < cy || y > cy + ch) { CloseLauncher(); return 0; }
                // tiles
                vector<int> vis;
                wstring q = g_query; std::transform(q.begin(), q.end(), q.begin(), towlower);
                for (int i = 0; i < (int)g_apps.size(); ++i) {
                    if (q.empty()) { vis.push_back(i); continue; }
                    wstring n = g_apps[i].name; std::transform(n.begin(), n.end(), n.begin(), towlower);
                    if (n.find(q) != wstring::npos) vis.push_back(i);
                }
                int perPage = 18;
                int base = g_page * perPage;
                float tileW = (cw - 80) / 6, tileH = 128;
                for (int i = 0; i < (int)vis.size() && i < perPage; ++i) {
                    int idx = base + i;
                    float tx = cx + 40 + (i % 6) * tileW, ty = cy + 160 + (i / 6) * tileH;
                    if (x >= tx && x <= tx + tileW && y >= ty && y <= ty + tileH) {
                        g_selApp = idx;
                        ShellExecuteW(nullptr, L"open", g_apps[vis[idx]].path.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
                        CloseLauncher();
                        return 0;
                    }
                }
                return 0;
            }
            return 0;
        }
        case WM_RBUTTONUP:
            if (dash) CloseDashboard();
            return 0;
        case WM_KEYDOWN: {
            if (dash) {
                if (wp == VK_ESCAPE) { CloseDashboard(); return 0; }
                return 0;
            }
            if (g_launchOpen) {
                if (wp == VK_ESCAPE) { CloseLauncher(); return 0; }
                vector<int> vis;
                wstring q = g_query; std::transform(q.begin(), q.end(), q.begin(), towlower);
                for (int i = 0; i < (int)g_apps.size(); ++i) {
                    if (q.empty()) { vis.push_back(i); continue; }
                    wstring n = g_apps[i].name; std::transform(n.begin(), n.end(), n.begin(), towlower);
                    if (n.find(q) != wstring::npos) vis.push_back(i);
                }
                int perPage = 18;
                if (wp == VK_RETURN) { LaunchSelected(); return 0; }
                if (wp == VK_BACK) { if (!g_query.empty()) { g_query.pop_back(); g_selApp = 0; g_page = 0; DrawLaunchToLayered(hwnd); } return 0; }
                if (wp == VK_LEFT) { g_selApp = std::max(0, g_selApp - 1); if (g_selApp < g_page * perPage) g_page = g_selApp / perPage; DrawLaunchToLayered(hwnd); return 0; }
                if (wp == VK_RIGHT) { g_selApp = std::min((int)vis.size() - 1, g_selApp + 1); if (g_selApp >= (g_page + 1) * perPage) g_page = g_selApp / perPage; DrawLaunchToLayered(hwnd); return 0; }
                if (wp == VK_UP) { g_selApp = std::max(0, g_selApp - 6); if (g_selApp < g_page * perPage) g_page = g_selApp / perPage; DrawLaunchToLayered(hwnd); return 0; }
                if (wp == VK_DOWN) { g_selApp = std::min((int)vis.size() - 1, g_selApp + 6); if (g_selApp >= (g_page + 1) * perPage) g_page = g_selApp / perPage; DrawLaunchToLayered(hwnd); return 0; }
                return 0;
            }
            return 0;
        }
        case WM_CHAR: {
            if (g_launchOpen) {
                wchar_t ch = (wchar_t)wp;
                if (ch >= 32 && ch != 127) { g_query.push_back(ch); g_selApp = 0; g_page = 0; DrawLaunchToLayered(hwnd); }
                return 0;
            }
            return 0;
        }
        case WM_MOUSEWHEEL: {
            if (g_launchOpen) {
                int delta = GET_WHEEL_DELTA_WPARAM(wp);
                vector<int> vis;
                wstring q = g_query; std::transform(q.begin(), q.end(), q.begin(), towlower);
                for (int i = 0; i < (int)g_apps.size(); ++i) {
                    if (q.empty()) { vis.push_back(i); continue; }
                    wstring n = g_apps[i].name; std::transform(n.begin(), n.end(), n.begin(), towlower);
                    if (n.find(q) != wstring::npos) vis.push_back(i);
                }
                int pages = std::max(1, ((int)vis.size() + 17) / 18);
                g_page = std::max(0, std::min(pages - 1, g_page + (delta < 0 ? 1 : -1)));
                DrawLaunchToLayered(hwnd);
                return 0;
            }
            return 0;
        }
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            BeginPaint(hwnd, &ps);
            EndPaint(hwnd, &ps);
            return 0;
        }
        case WM_ERASEBKGND: return 1;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

void RegisterFonts() {
    wchar_t exe[MAX_PATH]; GetModuleFileNameW(nullptr, exe, MAX_PATH);
    wstring dir = exe; size_t pos = dir.find_last_of(L'\\'); if (pos != wstring::npos) dir = dir.substr(0, pos);
    vector<wstring> dirs = {dir, dir + L"\\shell", dir + L"\\..\\shell", L"D:\\windowsx\\installer\\vm\\shell", L"D:\\windowsx\\run\\inter"};
    for (auto& d : dirs) {
        const wchar_t* files[] = {L"Inter-Regular.ttf", L"Inter-Medium.ttf", L"Inter-SemiBold.ttf", L"Inter-Bold.ttf"};
        for (auto* f : files) {
            wstring p = d + L"\\" + f;
            if (GetFileAttributesW(p.c_str()) != INVALID_FILE_ATTRIBUTES) AddFontResourceExW(p.c_str(), FR_PRIVATE, 0);
        }
    }
    FontFamily ff(L"Inter");
    g_fontFallback = (ff.GetLastStatus() != Ok);
}

int GetEncoderClsid(const WCHAR* format, CLSID* pClsid) {
    UINT num = 0, size = 0;
    GetImageEncodersSize(&num, &size);
    if (size == 0) return -1;
    vector<BYTE> buf(size);
    auto* info = (ImageCodecInfo*)buf.data();
    GetImageEncoders(num, size, info);
    for (UINT i = 0; i < num; ++i) {
        if (wcscmp(info[i].MimeType, format) == 0) { *pClsid = info[i].Clsid; return i; }
    }
    return -1;
}

void RenderPreview(const wstring& mode, const wstring& file) {
    RegisterFonts();
    SampleStats();
    int W = 1280, H = 800;
    Bitmap bmp(W, H, PixelFormat32bppARGB);
    Graphics g(&bmp);
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    if (mode == L"bar") {
        H = 66;
        Bitmap bar(W, H, PixelFormat32bppARGB);
        Graphics gb(&bar);
        UpdateTitle();
        g_bar.title = L"Core X — Проводник";
        g_bar.hasTitle = true;
        PaintBar(gb, W, H, false);
        CLSID png{};
        GetEncoderClsid(L"image/png", &png);
        bar.Save(file.c_str(), &png, nullptr);
        return;
    } else if (mode == L"dash") {
        g_query.clear();
        DrawDashboard(g, W, H);
    } else {
        LoadApps();
        g_launchOpen = true;
        // pick a few sample apps for the preview
        g_query.clear();
        DrawLauncher(g, W, H);
    }
    CLSID png{};
    GetEncoderClsid(L"image/png", &png);
    bmp.Save(file.c_str(), &png, nullptr);
}

} // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, LPWSTR args, int) {
    // initialize common controls / COM for shell icons
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    GdiplusStartupInput gi;
    ULONG_PTR token = 0;
    GdiplusStartup(&token, &gi, nullptr);
    int result = 0;
    {
        wstring a = args ? args : L"";
        if (a.rfind(L"--render", 0) == 0) {
            std::wistringstream ss(a);
            wstring cmd, mode, file;
            ss >> cmd >> mode >> file;
            if (mode == L"bar") RenderPreview(L"bar", file);
            else if (mode == L"dash") RenderPreview(L"dash", file);
            else RenderPreview(L"launch", file);
        } else {
            HANDLE single = CreateMutexW(nullptr, TRUE, L"CoreXBar.SingleInstance");
            if (single && GetLastError() == ERROR_ALREADY_EXISTS) {
                GdiplusShutdown(token);
                CoUninitialize();
                return 0;
            }
            RegisterFonts();
            WNDCLASSW wc{};
            wc.hInstance = instance; wc.hCursor = LoadCursorW(nullptr, IDC_ARROW); wc.lpszClassName = L"CoreXBar";
            wc.lpfnWndProc = BarProc;
            RegisterClassW(&wc);
            WNDCLASSW oc = wc;
            oc.lpszClassName = L"CoreXOverlay"; oc.lpfnWndProc = OverlayProc;
            RegisterClassW(&oc);
            int W = GetSystemMetrics(SM_CXSCREEN), H = GetSystemMetrics(SM_CYSCREEN);
            g_barWnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, L"CoreXBar", L"CoreXBar", WS_POPUP, 0, 0, W, kBarH, nullptr, nullptr, instance, nullptr);
            g_dashWnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW, L"CoreXOverlay", L"CoreXDashboard", WS_POPUP, 0, 0, W, H, nullptr, nullptr, instance, nullptr);
            g_launchWnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW, L"CoreXOverlay", L"CoreXLauncher", WS_POPUP, 0, 0, W, H, nullptr, nullptr, instance, nullptr);
            ShowWindow(g_barWnd, SW_SHOW);
            {
                APPBARDATA abd{};
                abd.cbSize = sizeof(abd);
                abd.hWnd = g_barWnd;
                abd.uCallbackMessage = WM_APP + 1;
                SHAppBarMessage(ABM_NEW, &abd);
                PlaceAppBar();
            }
            DrawBarToLayered(g_barWnd);
            RegisterHotKey(g_barWnd, 1, MOD_CONTROL | MOD_ALT, 'D');
            RegisterHotKey(g_barWnd, 2, MOD_CONTROL | MOD_ALT, 'L');
            RegisterHotKey(g_barWnd, 3, MOD_CONTROL | MOD_ALT, VK_SPACE);
            RegisterHotKey(g_barWnd, 4, MOD_CONTROL | MOD_ALT, 'Q');
            SetTimer(g_barWnd, 1, 1000, nullptr);
            SampleStats();
            UpdateTitle();
            MSG msg{};
            while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
                if (msg.message == WM_HOTKEY && msg.wParam == 1) {
                    if (g_dashOpen) CloseDashboard(); else OpenDashboard(g_barWnd);
                } else if (msg.message == WM_HOTKEY && (msg.wParam == 2 || msg.wParam == 3)) {
                    if (g_launchOpen) CloseLauncher(); else OpenLauncher();
                } else if (msg.message == WM_HOTKEY && msg.wParam == 4) {
                    PostQuitMessage(0);
                } else {
                    TranslateMessage(&msg); DispatchMessageW(&msg);
                }
            }
            if (g_keepAwake) SetThreadExecutionState(ES_CONTINUOUS);
        }
    }
    GdiplusShutdown(token);
    CoUninitialize();
    return result;
}
