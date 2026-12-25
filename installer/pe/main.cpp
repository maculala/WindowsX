// Core X Windows PE installer. Applies the Windows image with wimlib, copies the
// Core X payload, writes the answer file and reboots. Windows Setup is not used.
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <objidl.h>
#include <gdiplus.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
using namespace Gdiplus;
using std::wstring;
namespace fs=std::filesystem;
namespace {
fs::path base;
std::unique_ptr<Bitmap> sky,glass;
bool live=false,russian=true,installing=false,failed=false;
int step=0,choice=0,percent=-1;
int selDisk=0,diskCount=0;
ULONGLONG diskSizes[8]{};
bool compSel=0;
int compIndex=0;
bool keepComp[10]={false,false,false,false,false,false,false,false,false,true};
const wchar_t* compNames[10]={L"Store",L"Xbox / GamingServices / GameInput",L"Photos, Calculator, Notepad, Paint, Terminal",L"Microsoft Defender",L"Microsoft Edge",L"OneDrive",L"BitLocker / Hyper-V / WSL2",L"Speech",L"Windows Update",L"WinRust shell (снять = Explorer)"};
float scale=1,ox=0,oy=0;
wstring status,media;
struct View {
    Graphics& g;
    void box(float x,float y,float w,float h,float r,ARGB color,ARGB edge=0) {
        GraphicsPath p;
        p.AddArc(x,y,2*r,2*r,180.f,90.f);p.AddArc(x+w-2*r,y,2*r,2*r,270.f,90.f);
        p.AddArc(x+w-2*r,y+h-2*r,2*r,2*r,0.f,90.f);p.AddArc(x,y+h-2*r,2*r,2*r,90.f,90.f);
        p.CloseFigure();
        SolidBrush b(color);g.FillPath(&b,&p);
        if(edge){Pen pen(edge,1.f);g.DrawPath(&pen,&p);}
    }
    void label(wstring s,float x,float y,float w,float h,float size,ARGB color=0xfffafaff,bool bold=false,bool center=false) {
        Font f(live||bold?L"Segoe UI Semibold":L"Segoe UI",size,FontStyleRegular,UnitPixel);
        SolidBrush b(color);StringFormat fmt;
        fmt.SetAlignment(center?StringAlignmentCenter:StringAlignmentNear);
        fmt.SetLineAlignment(StringAlignmentCenter);
        g.DrawString(s.c_str(),-1,&f,RectF(x,y,w,h),&fmt,&b);
    }
    void draw(int w,int h){
        g.SetSmoothingMode(SmoothingModeAntiAlias);
        g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        float z=std::max(w/1920.f,h/1080.f);
        RectF image((w-z*1920)/2,(h-z*1080)/2,z*1920,z*1080);
        if(sky->GetWidth())g.DrawImage(sky.get(),image);
        else g.Clear(0xff171b25);
        scale=std::min({w/850.f,h/570.f,1.42f});
        ox=(w-770*scale)/2;oy=(h-492*scale)/2;
        g.TranslateTransform(ox,oy);g.ScaleTransform(scale,scale);
        box(-2,6,774,492,22,0x33101318);
        auto state=g.Save();
        g.SetClip(RectF(3,14,764,464));
        if(glass->GetWidth())g.DrawImage(glass.get(),RectF((image.X-ox)/scale,(image.Y-oy)/scale,image.Width/scale,image.Height/scale));
        g.Restore(state);
        box(0,0,770,492,11,0xc8131923,0x41ffffff);
        constexpr ARGB muted=0xffbac3d4, accent=0xffbbd6ff;
        Pen mark(accent,4.f);mark.SetStartCap(LineCapRound);mark.SetEndCap(LineCapRound);
        g.DrawLine(&mark,42,38,57,57);g.DrawLine(&mark,42,57,47,51);g.DrawLine(&mark,52,44,57,38);
        label(L"Core X",68,29,170,38,19,0xfff6f7fc,true);
        label(live?L"Установка":L"Предпросмотр",166,31,188,35,14,muted);
        for(int i=0;i<3;i++)box(564.f+i*42,46,36,4,2,i<=step?accent:0x30ffffff);
        const wchar_t* headings[]={L"Язык и клавиатура",L"Компоненты",L"Диск и установка"};
        label(headings[step],39,91,690,50,31,0xffffffff,true);
        const wchar_t* sub[]={
#ifdef CX_WINDOWS
            L"Меню Windows 11 на английском. Инструменты Core X на русском.",
#else
            L"Рабочий стол Core X на русском. Язык базовой Windows — английский.",
#endif
            L"Отметьте, что нужно оставить. Всё остальное будет вырезано; вернуть можно в Core X Components.",
            L"Прямая установка через wimlib-imagex. Оболочка — Core X Shell (WinRust)"};
        label(sub[step],41,138,696,34,14,muted);
        if(step==0){
            for(int i=0;i<2;++i){
                float y=207+i*86.f;
                bool selected=choice==i;
                box(40,y,690,74,12,selected?0x483e689a:0x10ffffff,selected?0xff94bfff:0x20ffffff);
                const wchar_t* name=i?L"English (US)":L"Русская и английская";
                const wchar_t* detail=i?L"Одна раскладка США":L"Переключение между русской и американской раскладками";
                label(name,60,y+9,600,26,17,0xfff4f6ff,true);
                label(detail,60,y+35,613,32,14,muted);
                Pen ring(selected?accent:muted,1.6f);g.DrawEllipse(&ring,685.f,y+28,18.f,18.f);
                if(selected){SolidBrush b(accent);g.FillEllipse(&b,689.f,y+32,10.f,10.f);}
            }
        } else if(step==1){
            for(int i=0;i<10;++i){
                int col=i/5,row=i%5;
                float x=44+col*350.f,y=176+row*42.f;
                if(i==compIndex)box(x-6,y-4,338,30,8,0x00000000,0x55bbd6ff);
                bool on=keepComp[i];
                box(x,y,22,22,6,on?0xffbbd6ff:0x18ffffff,on?0xffbbd6ff:0x40ffffff);
                if(on)label(L"✓",x,y,22,22,16,0xff121b27,true,true);
                label(compNames[i],x+30,y-2,300,26,13,0xfff4f6ff);
            }
            label(L"По умолчанию всё вырезано, WinRust оставлен. Пробел/↑↓ — выбрать, клик — переключить.",44,384,690,24,13,muted);
        } else {
            int rows=std::min(diskCount,4);
            for(int i=0;i<rows;++i){
                float y=176+i*56.f;
                bool selected=selDisk==i;
                box(40,y,690,50,10,selected?0x483e689a:0x10ffffff,selected?0xff94bfff:0x20ffffff);
                wchar_t name[160]{};
                swprintf_s(name,L"PhysicalDrive%d  ·  %llu ГБ",i,(unsigned long long)(diskSizes[i]>>30));
                label(name,60,y+5,560,24,16,0xfff4f6ff,true);
                label(L"Будет очищен и размечен GPT: EFI 100 МБ, MSR 16 МБ, раздел Windows",60,y+27,600,20,12,muted);
                Pen ring(selected?accent:muted,1.6f);g.DrawEllipse(&ring,685.f,y+16,18.f,18.f);
                if(selected){SolidBrush b(accent);g.FillEllipse(&b,689.f,y+20,10.f,10.f);}
            }
            if(diskCount==0)label(russian?L"Диски не найдены":L"No disks found",60,182,560,24,15,0xffff9a9a);
            float sy=176+(rows?rows:1)*56.f+4.f;
            if(diskCount>0&&sy<354){
                box(40,sy,690,36,9,0x10ffffff,0x20ffffff);
                label(russian?L"Язык: русский и английский  ·  Оболочка: Core X Shell (WinRust)  ·  wimlib-imagex"
                             :L"Language: English (US)  ·  Shell: Core X Shell (WinRust)  ·  wimlib-imagex",58,sy+4,660,28,13,0xfff4f6ff);
            }
        }
        box(40,400,690,1,.5f,0x20ffffff);
        if(installing){
            label(status,40,410,690,34,15,0xfff4f6ff);
            box(40,452,690,8,4,0x20ffffff);
            if(percent>=0)box(40,452,690*std::clamp(percent,0,100)/100.f,8,4,accent);
            label(percent>=0?std::to_wstring(percent)+L"%":L"",40,466,690,22,13,muted,false,true);
        } else {
            label(failed?status:(L"Шаг "+std::to_wstring(step+1)+L" из 3"),40,410,690,34,15,failed?0xffff9a9a:muted);
            if(!failed){
                if(step){
                    box(436,419,122,44,10,0x17ffffff,0x27ffffff);
                    label(L"Назад",436,419,122,44,15,0xffffffff,true,true);
                }
                box(570,419,160,44,10,accent);
                label(step==2?(live?L"Установить":L"Закрыть"):L"Далее",570,419,160,44,16,0xff121b27,true,true);
            }
        }
    }
};
void LogLine(const wstring& text){
    SYSTEMTIME t{};GetLocalTime(&t);
    wchar_t stamp[64];swprintf_s(stamp,L"%04u-%02u-%02u %02u:%02u:%02u ",t.wYear,t.wMonth,t.wDay,t.wHour,t.wMinute,t.wSecond);
    wstring line=wstring(stamp)+text+L"\r\n";
    int bytes=WideCharToMultiByte(CP_UTF8,0,line.c_str(),(int)line.size(),nullptr,0,nullptr,nullptr);
    std::string utf8(bytes,'\0');
    WideCharToMultiByte(CP_UTF8,0,line.c_str(),(int)line.size(),utf8.data(),bytes,nullptr,nullptr);
    { std::ofstream f((base/L"install.log").string(),std::ios::app|std::ios::binary); f<<utf8; }
    if(fs::exists(L"C:\\Windows")){ std::ofstream f("C:\\install.log",std::ios::app|std::ios::binary); f<<utf8; }
}
DWORD RunWait(const wstring& command){
    STARTUPINFOW si{};si.cb=sizeof(si);PROCESS_INFORMATION pi{};
    wstring cmd=command;
    if(!CreateProcessW(nullptr,cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,nullptr,&si,&pi))return 0xFFFFFFFF;
    WaitForSingleObject(pi.hProcess,INFINITE);
    DWORD code=0xFFFFFFFF;GetExitCodeProcess(pi.hProcess,&code);
    CloseHandle(pi.hThread);CloseHandle(pi.hProcess);
    return code;
}
bool ApplyWim(HWND window,const fs::path& wim){
    SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};
    HANDLE rd=nullptr,wr=nullptr;
    if(!CreatePipe(&rd,&wr,&sa,0))return false;
    SetHandleInformation(rd,HANDLE_FLAG_INHERIT,0);
    STARTUPINFOW si{};si.cb=sizeof(si);si.dwFlags=STARTF_USESTDHANDLES;si.hStdOutput=wr;si.hStdError=wr;
    PROCESS_INFORMATION pi{};
    wstring cmd=L"\""+(base/L"wimlib-imagex.exe").wstring()+L"\" apply \""+wim.wstring()+L"\" 1 C:\\";
    if(!CreateProcessW(nullptr,cmd.data(),nullptr,nullptr,TRUE,CREATE_NO_WINDOW,nullptr,nullptr,&si,&pi)){CloseHandle(rd);CloseHandle(wr);return false;}
    CloseHandle(wr);
    std::string tail;char buffer[4096];DWORD got=0;
    while(ReadFile(rd,buffer,sizeof(buffer),&got,nullptr)&&got>0){
        tail.append(buffer,got);
        if(tail.size()>128)tail.erase(0,tail.size()-128);
        auto p=tail.rfind('%');
        if(p!=std::string::npos){
            size_t s=p;while(s>0&&tail[s-1]>='0'&&tail[s-1]<='9')--s;
            if(s<p){int v=std::atoi(tail.substr(s,p-s).c_str());if(v>=0&&v<=100&&v!=percent){percent=v;if(v==100||v%2==0){InvalidateRect(window,nullptr,FALSE);UpdateWindow(window);}}}
        }
    }
    CloseHandle(rd);
    WaitForSingleObject(pi.hProcess,INFINITE);
    DWORD code=1;GetExitCodeProcess(pi.hProcess,&code);
    CloseHandle(pi.hThread);CloseHandle(pi.hProcess);
    return code==0;
}
void Fail(HWND window,const wstring& message){
    failed=true;installing=false;status=message;LogLine(L"FAILED: "+message);
    InvalidateRect(window,nullptr,FALSE);UpdateWindow(window);
}
void ApplyOfflineTweaks(){
    // OOBE update / first-boot speed: applied to the offline hives before the first boot,
    // because policies written in specialize are too late for the initial OOBE check.
    {
        const wchar_t* hosts=L"C:\\Windows\\System32\\drivers\\etc\\hosts";
        std::ifstream in(hosts);
        std::string text((std::istreambuf_iterator<char>(in)),std::istreambuf_iterator<char>());
        if(text.find("sdx.microsoft.com")==std::string::npos){
            std::ofstream out(hosts,std::ios::app|std::ios::binary);
            out<<"\r\n127.0.0.1 sdx.microsoft.com\r\n";
        }
    }
    if(RunWait(L"reg.exe load HKLM\\CXSOFT C:\\Windows\\System32\\config\\SOFTWARE")==0){
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows\\CurrentVersion\\OOBE\" /v SkipMachineOOBE /t REG_DWORD /d 1 /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows\\CurrentVersion\\OOBE\" /v SkipUserOOBE /t REG_DWORD /d 1 /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows\\CurrentVersion\\OOBE\" /v UnattendCreatedUser /t REG_DWORD /d 1 /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon\" /v AutoAdminLogon /t REG_SZ /d 1 /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon\" /v DefaultUserName /t REG_SZ /d corex /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon\" /v DefaultDomainName /t REG_SZ /d COREX /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon\" /v DefaultPassword /t REG_SZ /d CoreX!123 /f");
        RunWait(L"reg.exe unload HKLM\\CXSOFT");
    }
    if(RunWait(L"reg.exe load HKLM\\CXSYS C:\\Windows\\System32\\config\\SYSTEM")==0){
        ULONGLONG kb=0;
        if(GetPhysicallyInstalledSystemMemory(&kb)){
            int mb=kb<(6ull*1024*1024)?3072:1024;
            wchar_t cmd[512]{};
            swprintf(cmd,512,L"reg.exe add \"HKLM\\CXSYS\\ControlSet001\\Control\\Session Manager\\Memory Management\" /v PagingFiles /t REG_MULTI_SZ /d \"C:\\pagefile.sys %d %d\" /f",mb,mb);
            RunWait(cmd);
            RunWait(L"reg.exe add \"HKLM\\CXSYS\\ControlSet001\\Control\\Session Manager\\Memory Management\" /v AutomaticManagedPagefile /t REG_DWORD /d 0 /f");
        }
        RunWait(L"reg.exe unload HKLM\\CXSYS");
    }
}
bool RunCoreXOffline(HWND window){
    // Core X offline phase runs strictly in WinPE, after wimlib-imagex apply and before reboot:
    // the offline SYSTEM/SOFTWARE hives are not locked yet, so corex-offline.exe can load them.
    auto corex=fs::path(L"C:\\Windows\\CoreX");
    auto exe=corex/L"bin"/L"corex-offline.exe";
    auto catalog=corex/L"catalog"/L"components.json";
    if(!fs::exists(exe)||!fs::exists(catalog)){
        Fail(window,L"В payload нет corex-offline.exe или catalog\\components.json.");
        return false;
    }
    wstring keep;
    auto addKeep=[&](const wchar_t* name){ if(!keep.empty())keep+=L","; keep+=name; };
    if(keepComp[0])addKeep(L"store");
    if(keepComp[1]){addKeep(L"xbox");addKeep(L"gaming_services");addKeep(L"gameinput");}
    if(keepComp[2])addKeep(L"base_uwp");
    if(keepComp[3])addKeep(L"defender");
    if(keepComp[4])addKeep(L"edge");
    if(keepComp[5])addKeep(L"onedrive");
    if(keepComp[6]){addKeep(L"bitlocker");addKeep(L"hyperv");addKeep(L"wsl2");addKeep(L"virtual_machine_platform");}
    if(keepComp[7])addKeep(L"speech");
    if(keepComp[8])addKeep(L"windows_update");
    const wchar_t* shell=keepComp[9]?L"winrust_only":L"stock_explorer";
    wstring sel=L"C:\\Windows\\CoreX\\selection.json";
    wstring build=L"\""+exe.wstring()+L"\" build-selection --catalog \""+catalog.wstring()+L"\" --profile ultra_light --shell "+shell+(keep.empty()?L"":L" --keep "+keep)+L" --out \""+sel+L"\"";
    LogLine(L"offline selection: "+build);
    if(RunWait(build)!=0){Fail(window,L"corex-offline build-selection завершился с ошибкой.");return false;}
    wstring apply=L"\""+exe.wstring()+L"\" apply --catalog \""+catalog.wstring()+L"\" --selection \""+sel+L"\" --baseline \"C:\\Windows\\CoreX\\baseline-offline.json\" --system-hive \"C:\\Windows\\System32\\config\\SYSTEM\" --software-hive \"C:\\Windows\\System32\\config\\SOFTWARE\" --report \"C:\\Windows\\CoreX\\offline-report.json\"";
    LogLine(L"offline apply: "+apply);
    DWORD rc=RunWait(apply);
    if(rc!=0){Fail(window,L"corex-offline apply (WinPE) завершился с ошибкой, код "+std::to_wstring(rc));return false;}
    return true;
}
void StartInstall(HWND window){
    installing=true;failed=false;percent=-1;
    auto setStatus=[&](const wstring& s){status=s;LogLine(s);InvalidateRect(window,nullptr,FALSE);UpdateWindow(window);};
    setStatus(L"Поиск образа install.wim…");
    media.clear();
    for(wchar_t d=L'D';d<=L'Z';++d){
        wstring drive=wstring(1,d)+L":";
        if(fs::exists(drive+L"\\sources\\install.wim")){media=drive;break;}
    }
    if(media.empty()){Fail(window,L"Образ install.wim не найден на носителе.");return;}
    auto wim=fs::path(media)/L"sources"/L"install.wim";
    setStatus(L"Разметка диска…");
    fs::path script=base/L"disk.txt";
    { std::ofstream f(script);f<<"select disk "<<selDisk<<"\r\nclean\r\nconvert gpt\r\ncreate partition efi size=100\r\nformat quick fs=fat32 label=\"System\"\r\nassign letter=S\r\ncreate partition msr size=16\r\ncreate partition primary\r\nformat quick fs=ntfs label=\"Windows\"\r\nassign letter=C\r\nexit\r\n"; }
    if(RunWait(L"diskpart.exe /s \""+script.wstring()+L"\"")!=0){Fail(window,L"diskpart не смог разметить диск.");return;}
    setStatus(L"Применение образа…");
    if(!ApplyWim(window,wim)){Fail(window,L"wimlib-imagex apply завершился с ошибкой.");return;}
    if(!fs::exists(L"C:\\Windows\\System32\\ntoskrnl.exe")){Fail(window,L"После apply нет C:\\Windows.");return;}
    setStatus(L"Копирование Core X…");
    if(RunWait(L"cmd.exe /c xcopy \""+(fs::path(media)/L"sources"/L"$OEM$"/L"$$"/L"*").wstring()+L"\" C:\\Windows\\ /e /i /y /q")!=0){Fail(window,L"Не удалось скопировать пакет Core X.");return;}
    {
        std::ofstream mode(L"C:\\Windows\\CoreX\\shell.mode",std::ios::binary);
        mode<<"corex";
    }
    {
        std::ofstream cfg(L"C:\\Windows\\CoreX\\components.cmd",std::ios::binary);
        cfg<<"@echo off\r\nset \"keep_store="<<(keepComp[0]?1:0)<<"\"\r\n"
           <<"set \"keep_xbox="<<(keepComp[1]?1:0)<<"\"\r\n"
           <<"set \"keep_apps="<<(keepComp[2]?1:0)<<"\"\r\n"
           <<"set \"keep_defender="<<(keepComp[3]?1:0)<<"\"\r\n"
           <<"set \"keep_edge="<<(keepComp[4]?1:0)<<"\"\r\n"
           <<"set \"keep_onedrive="<<(keepComp[5]?1:0)<<"\"\r\n"
           <<"set \"keep_features="<<(keepComp[6]?1:0)<<"\"\r\n"
           <<"set \"keep_speech="<<(keepComp[7]?1:0)<<"\"\r\n"
           <<"set \"keep_wu="<<(keepComp[8]?1:0)<<"\"\r\n"
           <<"set \"keep_winrust="<<(keepComp[9]?1:0)<<"\"\r\n";
    }
    setStatus(L"Оффлайн-настройка (corex-offline)…");
    if(!RunCoreXOffline(window))return;
    setStatus(L"Подготовка ответов…");
    std::error_code ec;fs::create_directories(L"C:\\Windows\\Panther",ec);
    if(!fs::exists(base/L"answer-full.xml")){Fail(window,L"Нет answer-full.xml в CoreXSetup.");return;}
    fs::copy_file(base/L"answer-full.xml",L"C:\\Windows\\Panther\\Unattend.xml",fs::copy_options::overwrite_existing,ec);
    if(ec){Fail(window,L"Не удалось записать Unattend.xml.");return;}
    setStatus(L"Настройка первого запуска…");
    ApplyOfflineTweaks();
    setStatus(L"Загрузочные файлы…");
    if(RunWait(L"bcdboot.exe C:\\Windows /s S: /f UEFI")!=0){Fail(window,L"bcdboot не смог записать загрузчик.");return;}
    setStatus(L"Перезагрузка…");
    RunWait(L"wpeutil.exe reboot");
}
void syncChoice(){choice=russian?0:1;}
void select(int value){choice=value;russian=!value;}
void proceed(HWND window){
    if(installing||failed)return;
        if(step<2){++step;syncChoice();return;}
    if(!live){DestroyWindow(window);return;}
    StartInstall(window);
}
LRESULT CALLBACK proc(HWND window,UINT msg,WPARAM key,LPARAM data){
    switch(msg){
    case WM_ERASEBKGND:return 1;
    case WM_PAINT:{
        PAINTSTRUCT ps{};auto dc=BeginPaint(window,&ps);RECT r{};GetClientRect(window,&r);
        if(r.right && r.bottom){
            HDC mem=CreateCompatibleDC(dc);
            HBITMAP bmp=mem?CreateCompatibleBitmap(dc,r.right,r.bottom):nullptr;
            if(mem&&bmp){
                HGDIOBJ old=SelectObject(mem,bmp);
                {Graphics g(mem);View{g}.draw(r.right,r.bottom);}
                BitBlt(dc,0,0,r.right,r.bottom,mem,0,0,SRCCOPY);
                SelectObject(mem,old);DeleteObject(bmp);DeleteDC(mem);
            }else{
                {Graphics g(dc);View{g}.draw(r.right,r.bottom);}
                if(bmp)DeleteObject(bmp);if(mem)DeleteDC(mem);
            }
        }
        EndPaint(window,&ps);return 0;
    }
    case WM_KEYDOWN:
        if(installing||failed)return 0;
        if(key==VK_RETURN)proceed(window);
        else if((key==VK_LEFT||key==VK_BACK||key==VK_ESCAPE)&&step){--step;syncChoice();}
        else if((key==VK_UP||key==VK_DOWN||key==VK_SPACE||key==VK_TAB)&&step==0)select(1-choice);
        else if((key==VK_UP||key==VK_DOWN)&&step==1){ compIndex=(compIndex+(key==VK_DOWN?1:9))%10; }
        else if((key==VK_SPACE||key==VK_TAB)&&step==1){ keepComp[compIndex]=!keepComp[compIndex]; }
        else if((key==VK_UP||key==VK_DOWN)&&step==2&&diskCount>1){ selDisk=(selDisk+(key==VK_DOWN?1:diskCount-1))%diskCount; }
        else return 0;
        break;
    case WM_LBUTTONUP:{
        if(installing||failed)return 0;
        float x=(LOWORD(data)-ox)/scale,y=(HIWORD(data)-oy)/scale;
        if(step==0&&x>=40&&x<730&&y>=207&&y<281)select(0);
        else if(step==0&&x>=40&&x<730&&y>=293&&y<367)select(1);
        else if(step==1&&y>=170&&y<176+5*42){ int col=(x>=394)?1:0; int row=int((y-176)/42.f); int i=col*5+row; if(i>=0&&i<10){compIndex=i;keepComp[i]=!keepComp[i];} }
        else if(step==2&&x>=40&&x<730&&y>=176&&y<176+std::min(diskCount,4)*56.f){int i=int((y-176)/56.f);if(i>=0&&i<diskCount)selDisk=i;}
        else if(step&&x>=436&&x<558&&y>=419&&y<=463){--step;syncChoice();}
        else if(x>=570&&x<730&&y>=419&&y<=463)proceed(window);
        else return 0;
        break;
    }
    case WM_CLOSE:if((!live||failed)&&!installing)DestroyWindow(window);return 0;
    case WM_DESTROY:PostQuitMessage(0);return 0;
    default:return DefWindowProcW(window,msg,key,data);
    }
    InvalidateRect(window,nullptr,FALSE);return 0;
}
int run(HINSTANCE instance,wstring arg){
    wchar_t file[MAX_PATH]{};GetModuleFileNameW(nullptr,file,MAX_PATH);
    base=fs::path(file).parent_path();
    HKEY pe{};
    if(RegOpenKeyExW(HKEY_LOCAL_MACHINE,L"SYSTEM\\\\CurrentControlSet\\\\Control\\\\MiniNT",0,KEY_READ,&pe)==ERROR_SUCCESS){
        live=arg.empty() && base.filename()==L"CoreXSetup";RegCloseKey(pe);
    }
    // Running from winpeshl.ini skips wpeinit: initialize PnP/storage before listing disks.
    if(live){
        RunWait(L"wpeinit.exe");
        for(int attempt=0;attempt<10&&diskCount==0;++attempt){
            for(int i=0;i<8;++i){
                wchar_t path[64];swprintf_s(path,L"\\\\.\\PhysicalDrive%d",i);
                HANDLE h=CreateFileW(path,GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,0,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
                if(h==INVALID_HANDLE_VALUE)continue;
                GET_LENGTH_INFORMATION len{};DWORD got=0;
                if(DeviceIoControl(h,IOCTL_DISK_GET_LENGTH_INFO,nullptr,0,&len,sizeof(len),&got,nullptr)&&len.Length.QuadPart>0){diskSizes[diskCount]=(ULONGLONG)len.Length.QuadPart;++diskCount;}
                else {
                    DISK_GEOMETRY_EX geo{};DWORD got2=0;
                    if(DeviceIoControl(h,IOCTL_DISK_GET_DRIVE_GEOMETRY_EX,nullptr,0,&geo,sizeof(geo),&got2,nullptr)&&geo.DiskSize.QuadPart>0){diskSizes[diskCount]=(ULONGLONG)geo.DiskSize.QuadPart;++diskCount;}
                }
                CloseHandle(h);
            }
            if(diskCount==0)Sleep(500);
        }
    } else {
        for(int i=0;i<8;++i){
            wchar_t path[64];swprintf_s(path,L"\\\\.\\PhysicalDrive%d",i);
            HANDLE h=CreateFileW(path,GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,0,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,0);
            if(h==INVALID_HANDLE_VALUE)continue;
            GET_LENGTH_INFORMATION len{};DWORD got=0;
            if(DeviceIoControl(h,IOCTL_DISK_GET_LENGTH_INFO,nullptr,0,&len,sizeof(len),&got,nullptr)&&len.Length.QuadPart>0){diskSizes[diskCount]=(ULONGLONG)len.Length.QuadPart;++diskCount;}
            else {
                DISK_GEOMETRY_EX geo{};DWORD got2=0;
                if(DeviceIoControl(h,IOCTL_DISK_GET_DRIVE_GEOMETRY_EX,nullptr,0,&geo,sizeof(geo),&got2,nullptr)&&geo.DiskSize.QuadPart>0){diskSizes[diskCount]=(ULONGLONG)geo.DiskSize.QuadPart;++diskCount;}
            }
            CloseHandle(h);
        }
    }
    sky=std::make_unique<Bitmap>((base/L"summit.jpg").c_str());
    glass=std::make_unique<Bitmap>((base/L"glass.jpg").c_str());
    if(arg.rfind(L"--render",0)==0){
        if(arg.size()>8){step=arg[8]-L'0';if(step<0||step>2)step=0;}
        syncChoice();
        Bitmap bmp(1280,800,PixelFormat32bppPARGB);
        {Graphics g(&bmp);View{g}.draw(1280,800);}
        CLSID id{};
        UINT count=0,size=0;GetImageEncodersSize(&count,&size);
        auto buf=std::make_unique<BYTE[]>(size);auto enc=reinterpret_cast<ImageCodecInfo*>(buf.get());
        GetImageEncoders(count,size,enc);
        for(UINT i=0;i<count;++i)if(wcscmp(enc[i].MimeType,L"image/png")==0)id=enc[i].Clsid;
        return fs::exists(L"setup.png")?2:int(bmp.Save(L"setup.png",&id));
    }
    WNDCLASSW cls{};cls.hInstance=instance;cls.lpszClassName=L"CoreXSetup";
    cls.lpfnWndProc=proc;cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);
    if(!RegisterClassW(&cls))return 1;
    int w=GetSystemMetrics(SM_CXSCREEN),h=GetSystemMetrics(SM_CYSCREEN);
    int cw=live?w:std::min(1180,w-32),ch=live?h:std::min(750,h-64);
    HWND window=CreateWindowW(cls.lpszClassName,L"Core X   /   Установка",live?WS_POPUP:WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX,
        (w-cw)/2,(h-ch)/2,cw,ch,nullptr,nullptr,instance,nullptr);
    if(!window)return 2;
    syncChoice();
    ShowWindow(window,SW_SHOW);MSG msg{};
    while(GetMessageW(&msg,nullptr,0,0)>0){TranslateMessage(&msg);DispatchMessageW(&msg);}
    return 0;
}
}
int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,LPWSTR args,int){
    SetProcessDPIAware();ULONG_PTR token{};GdiplusStartupInput input;
    if(GdiplusStartup(&token,&input,nullptr)!=Ok)return 1;
    int status=run(instance,args?args:L"");sky.reset();glass.reset();GdiplusShutdown(token);
    return status;
}
