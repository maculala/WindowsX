#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <filesystem>
#include <string>

namespace fs=std::filesystem;
namespace {
constexpr int maxFailures=3;
int recover(const fs::path& directory) {
    auto message=L"Оболочка не запустилась или завершилась несколько раз подряд.\n\n"
        L"Повторить запуск? Нажмите «Нет», чтобы открыть диспетчер задач.\n"
        L"Возврат системной оболочки для текущей учётной записи выполняется через "+
        (directory/L"recover.cmd").wstring();
    return MessageBoxW(nullptr,message.c_str(),L"Core X  /  Восстановление",
                       MB_YESNO|MB_ICONWARNING|MB_DEFBUTTON2|MB_SETFOREGROUND);
}
HANDLE start(const fs::path& path) {
    auto command=L"\""+path.wstring()+L"\"";
    STARTUPINFOW startup{};
    startup.cb=sizeof(startup);
    PROCESS_INFORMATION process{};
    if(!CreateProcessW(path.c_str(),command.data(),nullptr,nullptr,FALSE,0,nullptr,
                       path.parent_path().c_str(),&startup,&process)) return nullptr;
    CloseHandle(process.hThread);
    return process.hProcess;
}
}
int WINAPI wWinMain(HINSTANCE,HINSTANCE,LPWSTR,int) {
    wchar_t file[MAX_PATH]{};
    DWORD length=GetModuleFileNameW(nullptr,file,MAX_PATH);
    if(!length || length>=MAX_PATH) return 1;
    auto directory=fs::path(file).parent_path();
    HANDLE guard=CreateMutexW(nullptr,FALSE,L"Local\\CoreX.Init.0.7");
    if(!guard || GetLastError()==ERROR_ALREADY_EXISTS) {
        if(guard) CloseHandle(guard);
        return 2;
    }
    int failures=0;
    for(;;) {
        auto begin=GetTickCount64();
        auto shell=start(directory/L"cx-desktop.exe");
        if(shell) {
            // No timer, polling, resident UI framework or system service.
            DWORD code=1;
            DWORD result=WaitForSingleObject(shell,INFINITE);
            if(result==WAIT_OBJECT_0) GetExitCodeProcess(shell,&code);
            CloseHandle(shell);
            if(result!=WAIT_OBJECT_0 || code==0) break;
            if(GetTickCount64()-begin>60000) failures=0;
        }
        if(++failures>=maxFailures || !shell) {
            if(recover(directory)!=IDYES) {
                wchar_t sys[MAX_PATH]{};
                auto n=GetSystemDirectoryW(sys,MAX_PATH);
                if(n && n<MAX_PATH) {
                    if(auto mgr=start(fs::path(sys)/L"taskmgr.exe")) CloseHandle(mgr);
                }
                break;
            }
            failures=0;
        }
        Sleep(800);
    }
    CloseHandle(guard);
    return 0;
}
