#pragma once
#include "../../gaming/profiles.hpp"

namespace cx {
struct Preferences {
    static constexpr auto key = L"Software\\CoreX\\Desktop";
    static constexpr auto games = L"Software\\CoreX\\Games";
    static DWORD read(const wchar_t* name,DWORD fallback,const wchar_t* path=key) {
        DWORD data{},len=sizeof(data);
        return RegGetValueW(HKEY_CURRENT_USER,path,name,RRF_RT_REG_DWORD,nullptr,&data,&len)==ERROR_SUCCESS
            ? data : fallback;
    }
    static bool save(const wchar_t* name,DWORD value) {
        return RegSetKeyValueW(HKEY_CURRENT_USER,key,name,REG_DWORD,&value,sizeof(value))==ERROR_SUCCESS;
    }
    static Mode mode(DWORD raw) {
        return raw<=static_cast<DWORD>(Mode::custom)?Mode(raw):Mode::balanced;
    }
    static Mode effective(HWND foreground, HWND desktop) {
        auto normal=mode(read(L"Profile",0));
        if(!foreground || foreground==desktop) return normal;
        DWORD pid{};
        GetWindowThreadProcessId(foreground,&pid);
        auto process=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
        if(!process) return normal;
        wchar_t exe[1024]{};
        DWORD length=1024;
        bool ok=QueryFullProcessImageNameW(process,0,exe,&length)!=0;
        CloseHandle(process);
        if(!ok) return normal;
        return mode(read(exe,DWORD(normal),games));
    }
    static bool covers(HWND foreground,HWND desktop) {
        if(!foreground || foreground==desktop || IsIconic(foreground)) return false;
        RECT front{},back{};
        return GetWindowRect(foreground,&front) && GetWindowRect(desktop,&back)
            && front.left<=back.left && front.top<=back.top
            && front.right>=back.right && front.bottom>=back.bottom;
    }
};
}
