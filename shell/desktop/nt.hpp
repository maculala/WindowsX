#pragma once
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <psapi.h>
#include <tlhelp32.h>
#include "model.hpp"
#include "wallpaper.hpp"

namespace cx {
struct Windows final : Platform {
    HWND window{};
    History history;
    void readCpu() {
        FILETIME idle{},kernel{},user{};
        if(!GetSystemTimes(&idle,&kernel,&user)) return;
        auto ticks=[](FILETIME t){return (uint64_t(t.dwHighDateTime)<<32)|t.dwLowDateTime;};
        history.push(ticks(kernel)+ticks(user),ticks(idle));
    }
    fs::path system, home, binary;
    Windows() {
        wchar_t buf[MAX_PATH]{};
        GetSystemDirectoryW(buf, MAX_PATH);
        system = buf;
        GetWindowsDirectoryW(buf, MAX_PATH);
        home = fs::path(buf).root_path();
        GetModuleFileNameW(nullptr, buf, MAX_PATH);
        binary = fs::path(buf).parent_path();
    }
    std::vector<Entry> roots() override {
        std::vector<Entry> r;
        DWORD mask = GetLogicalDrives();
        for (int i = 0; i < 26; ++i) {
            if (!(mask & (1u << i))) continue;
            wstring path = wstring(1, wchar_t(L'A' + i)) + L":\\";
            r.push_back({path, path, true});
        }
        return r;
    }
    static BOOL CALLBACK collect(HWND hwnd, LPARAM p) {
        if (!IsWindowVisible(hwnd) || GetWindow(hwnd, GW_OWNER) ||
            (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW)) return TRUE;
        wchar_t caption[512]{};
        if (GetWindowTextW(hwnd, caption, 512))
            reinterpret_cast<std::vector<Entry>*>(p)->push_back({caption, {}, false, uintptr_t(hwnd)});
        return TRUE;
    }
    std::vector<Entry> tasks() override {
        std::vector<Entry> r;
        EnumWindows(collect, LPARAM(&r));
        std::erase_if(r, [this](const Entry& e){ return e.task == uintptr_t(window); });
        return r;
    }
    std::vector<Entry> processes(wstring& failure) override {
        struct Snapshot {
            HANDLE handle;
            ~Snapshot(){ if(handle!=INVALID_HANDLE_VALUE) CloseHandle(handle); }
        } snap{CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS,0)};
        PROCESSENTRY32W p{};
        p.dwSize=sizeof(p);
        if(snap.handle==INVALID_HANDLE_VALUE || !Process32FirstW(snap.handle,&p)) {
            failure=L"Список процессов недоступен";
            return {};
        }
        struct Sample { size_t bytes; Entry row; };
        std::vector<Sample> samples;
        do {
            PROCESS_MEMORY_COUNTERS counters{};
            bool ok=false;
            if(auto handle=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,p.th32ProcessID)) {
                ok=GetProcessMemoryInfo(handle,&counters,sizeof(counters))!=FALSE;
                CloseHandle(handle);
            }
            auto bytes=ok?counters.WorkingSetSize:0;
            wstring line=p.szExeFile;
            line+=L"   ·   "+std::to_wstring(p.th32ProcessID)+L"   ·   "+std::to_wstring(p.cntThreads);
            wstring detail=ok?std::to_wstring(bytes/(1024*1024))+L" МиБ":L"—";
            samples.push_back({bytes,{std::move(line),{},false,0,std::move(detail)}});
        } while(Process32NextW(snap.handle,&p));
        if(GetLastError()!=ERROR_NO_MORE_FILES) {
            failure=L"Перечисление процессов прервано";
            return {};
        }
        std::sort(samples.begin(),samples.end(),[](auto& a,auto& b){return a.bytes>b.bytes;});
        std::vector<Entry> result;
        result.reserve(samples.size());
        for(auto& item:samples) result.push_back(std::move(item.row));
        return result;
    }
    Stats stats() override {
        Stats s{};
        MEMORYSTATUSEX m{};
        m.dwLength = sizeof(m);
        if (GlobalMemoryStatusEx(&m)) {
            s.ram = m.ullTotalPhys - m.ullAvailPhys;
            s.hasRam = true;
        }
        ULARGE_INTEGER available{}, total{};
        if (GetDiskFreeSpaceExW(home.c_str(), &available, &total, nullptr) &&
            available.QuadPart <= total.QuadPart) {
            s.disk = total.QuadPart - available.QuadPart;
            s.hasDisk = true;
        }
        PROCESS_MEMORY_COUNTERS pc{};
        if (GetProcessMemoryInfo(GetCurrentProcess(), &pc, sizeof(pc))) {
            s.resident = pc.WorkingSetSize;
            s.hasResident = true;
        }
        return s;
    }
    void focus(uintptr_t task) {
        HWND hwnd = HWND(task);
        if (IsIconic(hwnd)) ShowWindowAsync(hwnd, SW_RESTORE);
        SetForegroundWindow(hwnd);
    }
    bool launch(const fs::path& exe, wstring args = L"") {
        wstring cmd = L"\"" + exe.wstring() + L"\" " + args;
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        PROCESS_INFORMATION pi{};
        if (!CreateProcessW(exe.c_str(), cmd.data(), nullptr, nullptr, FALSE,
                            CREATE_NEW_CONSOLE, nullptr, exe.parent_path().c_str(), &si, &pi)) {
            auto msg = L"Код Windows " + std::to_wstring(GetLastError()) + L"\n" + exe.wstring();
            MessageBoxW(window, msg.c_str(), L"Не удалось запустить", MB_ICONERROR);
            return false;
        }
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return true;
    }
};
}
