// On-demand Windows adapter. No shell replacement, timers, hooks or resident worker.
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shlobj.h>
#include <shellapi.h>
#include <dwmapi.h>
#include <gdiplus.h>
#include <algorithm>
#include <array>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>
#include <cwchar>
using namespace Gdiplus;
namespace fs=std::filesystem;
using std::wstring;

namespace {
fs::path exe,base,systemDir;
constexpr int width=938,height=616;
struct Item {const wchar_t* name;const wchar_t* icon;int section;};
constexpr Item links[]={
    {L"Обзор",L"\uE80F",-1},{L"Персонализация",L"\uE790",1},
    {L"Производительность",L"\uE9D9",2},{L"Игры",L"\uE7FC",3},
    {L"Модули",L"\uE7B8",4},{L"Приложения",L"\uE71D",5},
    {L"Автозагрузка",L"\uE7E8",6},{L"Защита",L"\uE72E",8},
    {L"Восстановление",L"\uE777",12},{L"Все параметры",L"\uE713",0}
};
constexpr int count=int(std::size(links));
constexpr int refresh=count,colors=count+1,taskbar=count+2,actions=count+3;
RectF hitbox(int id){
    if(id==refresh)return {670,24,238,36};
    if(id==colors||id==taskbar)return {262,428.f+78*(id-colors),646,70};
    return {14,id==count-1?550.f:89.f+46*id,218,40};
}
int hit(float x,float y){
    for(int id=0;id<actions;id++)if(hitbox(id).Contains(x,y))return id;
    return -1;
}
struct Range { UINT64 used=0,total=0; };
struct Snapshot {
    Range memory,disk;
    wstring machine,volume,stamp;
    void read(){
        SYSTEMTIME t{};GetLocalTime(&t);
        wchar_t buf[256]{};DWORD len=256;
        swprintf_s(buf,L"Обновлено в %02u:%02u:%02u",t.wHour,t.wMinute,t.wSecond);stamp=buf;
        machine=GetComputerNameW(buf,&len)?buf:L"Этот компьютер";
        MEMORYSTATUSEX m{sizeof(m)};memory={};disk={};
        if(GlobalMemoryStatusEx(&m)&&m.ullTotalPhys>=m.ullAvailPhys)
            memory={m.ullTotalPhys-m.ullAvailPhys,m.ullTotalPhys};
        volume=systemDir.root_name().wstring();
        ULARGE_INTEGER total{},free{};
        if(GetDiskFreeSpaceExW(systemDir.root_path().c_str(),nullptr,&total,&free)&&total.QuadPart>=free.QuadPart)
            disk={total.QuadPart-free.QuadPart,total.QuadPart};
    }
} data;
int hover=-1,keyboard=-1;
bool material=false;
float scale=1,ox=0,oy=0;
std::unique_ptr<Bitmap> wallpaper,blur;
constexpr ARGB white=0xfff1f5fc,muted=0xffb0bacc,blue=0xff88caff;

struct View {
    Graphics& g;
    void rect(float x,float y,float w,float h,ARGB c){
        SolidBrush b(c);g.FillRectangle(&b,x,y,w,h);
    }
    void panel(RectF r,ARGB color,float radius=7,ARGB edge=0){
        auto x=r.X,y=r.Y,w=r.Width,h=r.Height,d=std::min({2*radius,w,h});
        if(d<=0)return;
        GraphicsPath p;
        p.AddArc(x,y,d,d,180,90);p.AddArc(x+w-d,y,d,d,270,90);
        p.AddArc(x+w-d,y+h-d,d,d,0,90);p.AddArc(x,y+h-d,d,d,90,90);p.CloseFigure();
        SolidBrush b(color);g.FillPath(&b,&p);
        if(edge){Pen pen(edge,1);g.DrawPath(&pen,&p);}
    }
    void label(const wstring& s,float x,float y,float w,float h,float size,
               ARGB color=white,bool strong=false,bool icon=false,bool right=false){
        Font font(icon?L"Segoe MDL2 Assets":strong?L"Segoe UI Semibold":L"Segoe UI",size,FontStyleRegular,UnitPixel);
        SolidBrush b(color);StringFormat fmt;
        fmt.SetFormatFlags(StringFormatFlagsNoWrap);fmt.SetLineAlignment(StringAlignmentCenter);
        fmt.SetTrimming(StringTrimmingEllipsisCharacter);
        if(right)fmt.SetAlignment(StringAlignmentFar);
        g.DrawString(s.c_str(),-1,&font,RectF(x,y,w,h),&fmt,&b);
    }
    void glyph(const wchar_t* s,float x,float y,float size=17,ARGB c=white){
        label(s,x,y,32,32,size,c,false,true);
    }
    void graph(float x,const wstring& name,Range v,ARGB accent){
        panel({x,242,317,130},0xff23272f,8,0x1cffffff);
        label(name,x+18,254,283,24,14,muted);
        if(!v.total){label(L"Нет данных",x+18,286,280,40,18);return;}
        wchar_t desc[96]{},percent[16]{};
        swprintf_s(desc,L"%.1f из %.1f ГиБ",v.used/1073741824.,v.total/1073741824.);
        auto fraction=double(v.used)/v.total;
        swprintf_s(percent,L"%.0f %%",100*fraction);
        label(desc,x+18,285,215,38,19,white,true);
        label(percent,x+227,285,70,38,15,accent,true,false,true);
        panel({x+20,339,277,5},0xff414854,3);
        panel({x+20,339,float(277*fraction),5},accent,3);
    }
    void draw(bool offline){
        g.SetSmoothingMode(SmoothingModeAntiAlias);g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        if(offline&&blur&&blur->GetWidth()){
            g.DrawImage(blur.get(),0,0,width,height);
            rect(0,0,246,height,0xab0d1320);
        } else rect(0,0,246,height,material?0x61121a26:0xff162031);
        rect(246,0,width-246,height,0xff191c22);
        rect(245,0,1,height,0x1bffffff);
        Pen logo(blue,3.8f);logo.SetStartCap(LineCapRound);logo.SetEndCap(LineCapRound);
        g.DrawLine(&logo,28,34,45,55);g.DrawLine(&logo,28,55,34,47);g.DrawLine(&logo,39,42,45,34);
        label(L"Core X",59,22,150,44,22,white,true);
        for(int i=0;i<count;i++){
            auto r=hitbox(i);
            if(!i||hover==i)panel(r,hover==i?0x26ffffff:0x18ffffff,6);
            if(!i)panel({r.X,r.Y+10,3,20},blue,1.5f);
            glyph(links[i].icon,28,r.Y+4,16,i?white:blue);
            label(links[i].name,61,r.Y,169,r.Height,14.5f,white,!i);
        }
        rect(25,533,195,1,0x1cffffff);
        label(L"Обзор",260,17,305,48,28,white,true);
        if(hover==refresh)panel(hitbox(refresh),0x15ffffff);
        label(data.stamp,671,24,194,36,13,muted,false,false,true);
        glyph(L"\uE72C",877,26,15,blue);
        auto state=g.Save();
        GraphicsPath clip;
        clip.AddArc(262,81,18,18,180,90);clip.AddArc(890,81,18,18,270,90);
        clip.AddArc(890,208,18,18,0,90);clip.AddArc(262,208,18,18,90,90);clip.CloseFigure();
        g.SetClip(&clip,CombineModeIntersect);
        if(wallpaper&&wallpaper->GetWidth())g.DrawImage(wallpaper.get(),262,-26,646,363);
        LinearGradientBrush shade(Point(262,90),Point(908,90),Color(0xe7091329),Color(0x03001124));
        g.FillRectangle(&shade,262,81,646,145);g.Restore(state);
        label(data.machine,283,112,510,44,24,white,true);
        label(L"Core X  0.10     /     Windows NT  •  x64",284,154,457,30,14,0xffd0e7ff);
        graph(262,L"Оперативная память",data.memory,blue);
        graph(591,L"Системный диск  "+data.volume,data.disk,0xffaaa4ff);
        label(L"Оформление Windows",261,382,491,42,17,white,true);
        for(int i:{colors,taskbar}){
            auto r=hitbox(i);bool first=i==colors;
            panel(r,i==hover?0xff303641:0xff23272f,7,0x18ffffff);
            glyph(first?L"\uE790":L"\uE7F4",281,r.Y+19,19,blue);
            label(first?L"Цвета и прозрачность":L"Панель задач",324,r.Y+8,511,26,15,white,true);
            label(first?L"Светлая или тёмная тема, эффекты стекла и цвет акцента":
                L"Выравнивание кнопок, значки и системный трей",324,r.Y+33,511,24,13,muted);
            glyph(L"\uE76C",872,r.Y+19,12,muted);
        }
        if(keyboard>=0)panel(hitbox(keyboard),0,7,white);
    }
};

bool glassEnabled(){
    HIGHCONTRASTW hc{sizeof(hc)};
    if(!SystemParametersInfoW(SPI_GETHIGHCONTRAST,sizeof(hc),&hc,0)||(hc.dwFlags&HCF_HIGHCONTRASTON))return false;
    DWORD value=1,size=sizeof(value);
    RegGetValueW(HKEY_CURRENT_USER,L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"EnableTransparency",RRF_RT_REG_DWORD,nullptr,&value,&size);
    return value!=0;
}
void configure(HWND hwnd){
    BOOL dark=TRUE;DwmSetWindowAttribute(hwnd,DWMWA_USE_IMMERSIVE_DARK_MODE,&dark,sizeof(dark));
    DWM_SYSTEMBACKDROP_TYPE type=glassEnabled()?DWMSBT_TRANSIENTWINDOW:DWMSBT_NONE;
    material=SUCCEEDED(DwmSetWindowAttribute(hwnd,DWMWA_SYSTEMBACKDROP_TYPE,&type,sizeof(type)))&&type!=DWMSBT_NONE;
    MARGINS margins{material?-1:0,0,0,0};
    if(FAILED(DwmExtendFrameIntoClientArea(hwnd,&margins)))material=false;
}
bool launch(HWND h,int id){
    if(id==refresh||id==0){data.read();return true;}
    if(id==colors||id==taskbar){
        const wchar_t* uri=id==colors?L"ms-settings:personalization-colors":L"ms-settings:taskbar";
        return INT_PTR(ShellExecuteW(h,L"open",uri,nullptr,nullptr,SW_SHOW))>32;
    }
    if(id<1||id>=count)return false;
    auto script=base/L"settings"/L"Control.ps1";
    if(!fs::is_regular_file(script))return false;
    auto ps=systemDir/L"WindowsPowerShell"/L"v1.0"/L"powershell.exe";
    // Packaged preview can use a locally installed, system-wide PowerShell 7.
    if(fs::exists(base/L"windowed.flag")){
        wchar_t host[1024]{};
        auto n=GetEnvironmentVariableW(L"COREX_PREVIEW_PWSH",host,1024);
        if(n&&n<1024&&fs::path(host).is_absolute()&&fs::path(host).filename()==L"pwsh.exe"&&fs::is_regular_file(host))ps=host;
        PWSTR pf{};
        if(SUCCEEDED(SHGetKnownFolderPath(FOLDERID_ProgramFiles,0,nullptr,&pf))){
            auto path=fs::path(pf)/L"PowerShell"/L"7"/L"pwsh.exe";
            CoTaskMemFree(pf);if(fs::is_regular_file(path))ps=path;
        }
    }
    wstring cmd=L"\""+ps.wstring()+L"\" -NoLogo -NoProfile -STA -WindowStyle Hidden -File \""+
        script.wstring()+L"\" -Section "+std::to_wstring(links[id].section);
    STARTUPINFOW si{sizeof(si)};PROCESS_INFORMATION pi{};
    if(!CreateProcessW(ps.c_str(),cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,
                       base.c_str(),&si,&pi))return false;
    CloseHandle(pi.hThread);CloseHandle(pi.hProcess);return true;
}
void activate(HWND h,int id){
    if(!launch(h,id))MessageBoxW(h,L"Не удалось открыть выбранный раздел.",L"Core X",MB_ICONWARNING);
    InvalidateRect(h,nullptr,FALSE);
}
void repaint(HWND hwnd,HDC dc,RECT area){
    RECT r{};GetClientRect(hwnd,&r);int w=r.right,h=r.bottom;
    if(w<1||h<1)return;
    scale=std::min(w/float(width),h/float(height));
    ox=(w-width*scale)/2;oy=(h-height*scale)/2;
    // Keep premultiplied alpha in the DIB so DWM can draw the glass behind the navigation.
    BITMAPINFO info{};auto& hdr=info.bmiHeader;hdr.biSize=sizeof(hdr);
    int cw=area.right-area.left,ch=area.bottom-area.top;
    if(cw<1||ch<1)return;
    hdr.biWidth=cw;hdr.biHeight=-ch;hdr.biPlanes=1;hdr.biBitCount=32;
    void* bits{};HBITMAP dib=CreateDIBSection(dc,&info,DIB_RGB_COLORS,&bits,nullptr,0);
    if(!dib)return;
    {
        Bitmap layer(cw,ch,4*cw,PixelFormat32bppPARGB,static_cast<BYTE*>(bits));Graphics g(&layer);
        g.Clear(material?0x00000000:0xff191c22);
        g.TranslateTransform(ox-area.left,oy-area.top);g.ScaleTransform(scale,scale);
        View{g}.draw(false);
    }
    HDC buffer=CreateCompatibleDC(dc);auto old=SelectObject(buffer,dib);
    BitBlt(dc,area.left,area.top,cw,ch,buffer,0,0,SRCCOPY);
    SelectObject(buffer,old);DeleteDC(buffer);DeleteObject(dib);
}
void dirty(HWND hwnd,int id){
    if(id<0)return;
    auto box=hitbox(id);
    RECT r{LONG(ox+box.X*scale)-2,LONG(oy+box.Y*scale)-2,LONG(ox+box.GetRight()*scale)+3,LONG(oy+box.GetBottom()*scale)+3};
    InvalidateRect(hwnd,&r,FALSE);
}
LRESULT CALLBACK proc(HWND h,UINT m,WPARAM key,LPARAM d){
    auto item=[&](){return hit((short(LOWORD(d))-ox)/scale,(short(HIWORD(d))-oy)/scale);};
    switch(m){
    case WM_PAINT:{PAINTSTRUCT ps{};HDC dc=BeginPaint(h,&ps);repaint(h,dc,ps.rcPaint);EndPaint(h,&ps);return 0;}
    case WM_ERASEBKGND:return 1;
    case WM_SIZE:InvalidateRect(h,nullptr,FALSE);return 0;
    case WM_SETTINGCHANGE:case WM_DWMCOMPOSITIONCHANGED:configure(h);InvalidateRect(h,nullptr,FALSE);return 0;
    case WM_DPICHANGED:{
        RECT r=*reinterpret_cast<RECT*>(d);
        SetWindowPos(h,nullptr,r.left,r.top,r.right-r.left,r.bottom-r.top,SWP_NOZORDER|SWP_NOACTIVATE);return 0;}
    case WM_MOUSEMOVE:{
        int id=item();if(id==hover)return 0;
        if(hover<0){TRACKMOUSEEVENT track{sizeof(track),TME_LEAVE,h,0};TrackMouseEvent(&track);}
        dirty(h,hover);hover=id;dirty(h,hover);return 0;}
    case WM_MOUSELEAVE:dirty(h,hover);hover=-1;return 0;
    case WM_LBUTTONUP:if(int id=item();id>=0){keyboard=-1;activate(h,id);}return 0;
    case WM_KEYDOWN:
        if(key==VK_RETURN&&keyboard>=0)activate(h,keyboard);
        else if(key==VK_F5)activate(h,refresh);
        else if(key==VK_ESCAPE)DestroyWindow(h);
        else if(key==VK_TAB||key==VK_DOWN||key==VK_UP){
            bool prev=key==VK_UP||(key==VK_TAB&&GetKeyState(VK_SHIFT)<0);
            dirty(h,keyboard);
            keyboard=keyboard<0?(prev?actions-1:0):(keyboard+(prev?-1:1)+actions)%actions;
            dirty(h,keyboard);
        }
        return 0;
    case WM_DESTROY:PostQuitMessage(0);return 0;
    default:return DefWindowProcW(h,m,key,d);
    }
}
int link(){
    // Only Windows Setup may register the shortcut. No startup or shell policy.
    DWORD value{},bytes=sizeof(value);
    if(RegGetValueW(HKEY_LOCAL_MACHINE,L"SYSTEM\\Setup",L"SystemSetupInProgress",RRF_RT_REG_DWORD,
          nullptr,&value,&bytes)!=ERROR_SUCCESS||value!=1||!fs::exists(base/L"windows.flag")||
          !fs::equivalent(base,systemDir.parent_path()/L"CoreX"))return 10;
    PWSTR p{};
    if(FAILED(SHGetKnownFolderPath(FOLDERID_CommonPrograms,KF_FLAG_CREATE,nullptr,&p)))return 11;
    auto target=fs::path(p)/L"Core X.lnk";CoTaskMemFree(p);
    if(fs::exists(target))return 12;
    IShellLinkW* shortcut{};IPersistFile* persist{};
    HRESULT hr=CoCreateInstance(CLSID_ShellLink,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&shortcut));
    if(SUCCEEDED(hr))hr=shortcut->SetPath(exe.c_str());
    if(SUCCEEDED(hr))hr=shortcut->SetWorkingDirectory(base.c_str());
    if(SUCCEEDED(hr))hr=shortcut->QueryInterface(IID_PPV_ARGS(&persist));
    if(SUCCEEDED(hr))hr=persist->Save(target.c_str(),TRUE);
    if(persist)persist->Release();if(shortcut)shortcut->Release();
    return FAILED(hr)?13:0;
}
int run(HINSTANCE instance,wstring arg){
    wchar_t file[MAX_PATH]{};if(!GetModuleFileNameW(nullptr,file,MAX_PATH))return 1;
    exe=file;base=exe.parent_path();
    if(!GetSystemDirectoryW(file,MAX_PATH))return 1;systemDir=file;
    if(arg==L"--install-link")return link();
    wallpaper=std::make_unique<Bitmap>((base/L"summit.jpg").c_str());
    if(wallpaper->GetLastStatus()!=Ok)return 2;
    data.read();
    if(arg==L"--preview"){
        if(fs::exists(L"desktop.png"))return 3;
        blur=std::make_unique<Bitmap>((base/L"glass.jpg").c_str());
        if(blur->GetLastStatus()!=Ok)return 4;
        for(int i=0;i<actions;i++){
            auto r=hitbox(i);
            if(hit(r.X+r.Width/2,r.Y+r.Height/2)!=i)return 5;
        }
        Bitmap b(width,height,PixelFormat32bppPARGB);
        {Graphics g(&b);View{g}.draw(true);}
        const CLSID png={0x557cf406,0x1a04,0x11d3,{0x9a,0x73,0,0,0xf8,0x1e,0xf3,0x2e}};
        return int(b.Save(L"desktop.png",&png));
    }
    WNDCLASSW c{};c.hInstance=instance;c.lpszClassName=L"CoreXCenter";c.lpfnWndProc=proc;
    c.hCursor=LoadCursorW(nullptr,IDC_ARROW);c.hIcon=LoadIconW(instance,MAKEINTRESOURCEW(1));
    if(!RegisterClassW(&c))return 6;
    auto style=WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX;
    RECT work{};SystemParametersInfoW(SPI_GETWORKAREA,0,&work,0);
    auto dpi=GetDpiForSystem();
    float factor=std::min({dpi/96.f,(work.right-work.left-32)/float(width),(work.bottom-work.top-72)/float(height)});
    RECT window{0,0,LONG(width*factor),LONG(height*factor)};
    AdjustWindowRectExForDpi(&window,style,FALSE,0,dpi);
    HWND h=CreateWindowExW(0,c.lpszClassName,L"Core X",style,CW_USEDEFAULT,CW_USEDEFAULT,
        window.right-window.left,window.bottom-window.top,nullptr,nullptr,instance,nullptr);
    if(!h)return 7;
    configure(h);ShowWindow(h,SW_SHOW);UpdateWindow(h);
    MSG msg{};while(GetMessageW(&msg,nullptr,0,0)>0){TranslateMessage(&msg);DispatchMessageW(&msg);}
    return 0;
}
}
int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,LPWSTR cmd,int){
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
    ULONG_PTR token{};GdiplusStartupInput input;
    if(GdiplusStartup(&token,&input,nullptr)!=Ok)return 1;
    int result=1;
    try{result=run(instance,cmd);}catch(const fs::filesystem_error&){result=8;}
    wallpaper.reset();blur.reset();GdiplusShutdown(token);CoUninitialize();return result;
}
