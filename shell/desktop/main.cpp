#include "nt.hpp"
#include "navigation.hpp"
#include "preferences.hpp"
#include "file_actions.hpp"
#include "tools.hpp"
#include "layout.hpp"
#include "wallpaper.hpp"
#include <memory>
#include <cwchar>
using namespace cx;
using namespace Gdiplus;
using std::to_wstring;

namespace {
Windows nt;
Desktop desktop(nt);
cx::Clipboard clipboard;
ToolWindow filesWindow(nt,clipboard,Page::files),processWindow(nt,clipboard,Page::processes);
std::vector<Entry> running;
extern bool windowed;
extern float zoom;
Workspaces spaces;
void switchSpace(int n){
    if(!spaces.select(n))return;
    for(auto* tool:{&filesWindow,&processWindow})if(tool->hwnd){
        tool->finishEntry();
        ShowWindow(tool->hwnd,!spaces.visible(tool->space)?SW_HIDE:
            (IsIconic(tool->hwnd)?SW_SHOWMINNOACTIVE:SW_SHOWNA));
        if(spaces.visible(tool->space))SetWindowPos(tool->hwnd,HWND_TOP,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE);
    }
}
bool tiled=false,swapped=false;
WINDOWPLACEMENT previous[2]={{sizeof(WINDOWPLACEMENT)},{sizeof(WINDOWPLACEMENT)}};
void arrangeTools(HWND owner,WPARAM key){
    HWND windows[]={filesWindow.hwnd,processWindow.hwnd};
    if(tiled && (key==VK_F10 || !windows[0] || !windows[1])){
        tiled=false;
        for(int i=0;i<2;i++)if(windows[i])SetWindowPlacement(windows[i],&previous[i]);
        return;
    }
    if(!tiled && key!=VK_F10)return;
    RECT work{};
    MONITORINFO info{sizeof(info)};
    if(!GetMonitorInfoW(MonitorFromWindow(owner,MONITOR_DEFAULTTONEAREST),&info))return;
    work=info.rcWork;
    if(!windowed) work.bottom=std::min(work.bottom,info.rcMonitor.bottom-LONG(78*zoom));
    int w=work.right-work.left,h=work.bottom-work.top;
    int gap=std::clamp(int(10*zoom),8,18);
    if(w<1160+3*gap && h<760+3*gap){
        MessageBoxW(owner,L"Недостаточно места для двух окон. Увеличьте разрешение.",L"Core X",MB_ICONINFORMATION);return;
    }
    if(!tiled){
        filesWindow.space=processWindow.space=spaces.current;
        if(!windows[0])filesWindow.open();
        if(!windows[1])processWindow.open();
        windows[0]=filesWindow.hwnd;windows[1]=processWindow.hwnd;
        if(!windows[0]||!windows[1])return;
        for(int i=0;i<2;i++)GetWindowPlacement(windows[i],&previous[i]);
        tiled=true;
    }
    if(key==VK_F11)swapped=!swapped;
    const auto layout=arrange(w,h,gap,swapped);
    for(auto window:windows)if(IsIconic(window)||IsZoomed(window))ShowWindow(window,SW_RESTORE);
    HDWP batch=BeginDeferWindowPos(2);
    for(int i=0;i<2 && batch;i++){
        auto a=i?layout.right:layout.left;
        batch=DeferWindowPos(batch,windows[i],HWND_TOP,work.left+a.x,work.top+a.y,a.w,a.h,SWP_NOACTIVATE|SWP_SHOWWINDOW);
    }
    if(batch)EndDeferWindowPos(batch);
    if(key)SetForegroundWindow(windows[0]);
}
float reveal=1,highlight=1;
int lastHover=0;
ULONGLONG revealStart=0,highlightStart=0;
float ease(ULONGLONG elapsed,float duration) {
    float x=std::min(1.f,elapsed/duration);return 1-(1-x)*(1-x)*(1-x);
}
void notify(const wstring& message) {
    SYSTEMTIME time{}; GetLocalTime(&time);
    wchar_t prefix[12]{};
    swprintf_s(prefix,L"%02d:%02d   ",time.wHour,time.wMinute);
    desktop.notify(wstring(prefix)+message);
}
Stats sample;
Bitmap *mountain{};
std::unique_ptr<Bitmap> frosted;
bool glassReady=false;
void updateGlass() {
    if(desktop.violet) {
        frosted.reset();
        glassReady=false;
    } else if(!frosted) {
        frosted=std::make_unique<Bitmap>((nt.binary/L"glass.jpg").c_str());
        glassReady=frosted->GetLastStatus()==Ok;
    }
}

RectF backdrop;
constexpr ARGB white=0xfff4f4f5, soft=0xffa6a6ae;
ARGB accent=0xfff4f4f5;
const wchar_t* labels[]={L"Домой",L"Приложения",L"Файлы",L"Окна",L"Система",L"Оформление",L"Уведомления",L"Процессы"};
struct Hit { RectF rect; int action; };
std::vector<Hit> hits;
int hover=0, visible=1;
float zoom=1;

Cadence behavior=cadence(Mode::balanced,false,true,3000);
bool windowed=false;
bool covered=false;
Launcher search;
HWND menu{};
int menuHover=0;
bool allApps=false;
float gridW=0,gridH=0;
RectF appCell(int i,float w,float h){
    int row=i/5,cols=std::min(5,search.count-5*row);
    return {w/2+(i%5-cols*.5f)*170+10,h*.26f+row*153,150,119};
}
float menuHeight(){return 84.f+45*std::max(1,search.rows());}
constexpr auto& appIds=Launcher::appIds;
const wchar_t* glyphs[]={L"\uE8B7",L"\uE713",L"\uE9D9",L"\uE756",L"\uE7FC",L"\uE790",L"\uE770",L"\uEA8F",L"\uE7F4"};
bool widgets=true,showCalendar=true;
bool defaultWidgets=true;
bool motionEnabled=true;
constexpr UINT refreshWindow=WM_APP+37;
bool refreshQueued=false;
HWND currentForeground{};
ULONGLONG nextSample{};
bool needsMetrics() {
    return behavior.sample && ((widgets && desktop.page==Page::home) || desktop.page==Page::status);
}
// Use an absolute deadline so mouse input cannot keep postponing the next sample.
void schedule(HWND hwnd) {
    SYSTEMTIME now{};
    GetLocalTime(&now);
    UINT delay=60000u-1000u*now.wSecond-now.wMilliseconds;
    if(covered) delay=60000; // Fallback for a missed window event. No metrics or paint.
    else if(needsMetrics()) {
        auto tick=GetTickCount64();
        delay=std::min(delay,nextSample<=tick?16u:UINT(nextSample-tick));
    }
    SetTimer(hwnd,1,std::max(16u,delay),nullptr);
}
void CALLBACK foregroundChanged(HWINEVENTHOOK,DWORD,HWND,LONG,LONG,DWORD,DWORD) {
    if(nt.window && !refreshQueued) refreshQueued=PostMessageW(nt.window,refreshWindow,0,0)!=FALSE;
}
void collect() {
    sample=nt.stats();
    nt.readCpu();
    nextSample=GetTickCount64()+behavior.interval;
}
bool paused=false;
void applyPreferences(HWND hwnd) {
    HWND foreground=GetForegroundWindow();
    currentForeground=foreground;
    bool wasCovered=covered;
    auto oldInterval=behavior.interval;
    covered=foreground!=menu&&Preferences::covers(foreground,hwnd);
    BOOL allow=TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION,0,&allow,0);
    motionEnabled=Preferences::read(L"Motion",1)!=0;
    behavior=cadence(covered?Mode::balanced:Preferences::effective(foreground,hwnd),covered,
        allow && motionEnabled,Preferences::read(L"CustomMs",3000));
    desktop.violet=Preferences::read(L"Opaque",0)!=0;
    updateGlass();
    for(auto* tool:{&filesWindow,&processWindow})
        tool->appearance(glassReady?frosted.get():nullptr,behavior.motion);
    showCalendar=Preferences::read(L"Calendar",1)!=0;
    widgets=Preferences::read(L"Widgets",defaultWidgets?1:0)!=0;
    paused=!behavior.sample;
    if(!behavior.motion) {KillTimer(hwnd,2);reveal=highlight=1;lastHover=0;}
    if(wasCovered!=covered || behavior.interval!=oldInterval) nextSample=0;
}
void dirty(HWND hwnd,RectF rect) {
    RECT area{LONG(rect.X*zoom)-2,LONG(rect.Y*zoom)-2,
              LONG(rect.GetRight()*zoom)+3,LONG(rect.GetBottom()*zoom)+3};
    InvalidateRect(hwnd,&area,FALSE);
}
void dirtyAction(HWND hwnd,int id) {
    if(id) for(const auto& item:hits) if(item.action==id && item.rect.Height<100) dirty(hwnd,item.rect);
}
int hit(float x,float y) {
    for (const auto& h:hits) if(h.rect.Contains(x/zoom,y/zoom)) return h.action;
    return 0;
}
void theme() { accent=0xfff4f4f5; }
wstring mib(uint64_t bytes) { return to_wstring(bytes>>20)+L" МиБ"; }

struct View {
    Graphics& g;
    void box(float x,float y,float w,float h,float r,ARGB color,ARGB edge=0) {
        if(!g.IsVisible(RectF(x,y,w,h))) return;
        GraphicsPath p;
        p.AddArc(x,y,2*r,2*r,180.f,90.f);
        p.AddArc(x+w-2*r,y,2*r,2*r,270.f,90.f);
        p.AddArc(x+w-2*r,y+h-2*r,2*r,2*r,0.f,90.f);
        p.AddArc(x,y+h-2*r,2*r,2*r,90.f,90.f);
        p.CloseFigure();
        SolidBrush b(color);
        g.FillPath(&b,&p);
        if(edge){ Pen pen(edge,1.f); g.DrawPath(&pen,&p); }
    }
    void text(const wstring& s,float x,float y,float width,float height,float size,
              ARGB color=white,bool bold=false,bool center=false,bool mono=false) {
        if(!g.IsVisible(RectF(x,y,width,height))) return;
        Font f(mono?L"Consolas":L"Segoe UI",size,bold?FontStyleBold:FontStyleRegular,UnitPixel);
        SolidBrush b(color);
        StringFormat fmt;
        fmt.SetLineAlignment(StringAlignmentCenter);
        fmt.SetAlignment(center?StringAlignmentCenter:StringAlignmentNear);
        fmt.SetFormatFlags(StringFormatFlagsNoWrap);
        fmt.SetTrimming(StringTrimmingEllipsisCharacter);
        g.DrawString(s.c_str(),-1,&f,RectF(x,y,width,height),&fmt,&b);
    }
    void icon(int n,float x,float y,ARGB color) {
        Pen p(color,1.9f);
        p.SetLineJoin(LineJoinRound);
        p.SetLineCap(LineCapRound,LineCapRound,DashCapRound);
        auto line=[&](float a,float b,float c,float d){g.DrawLine(&p,x+a,y+b,x+c,y+d);};
        switch(n) {
        case 0:
            p.SetWidth(3.2f); line(2,2,18,22); line(3,22,9,14); line(15,9,21,2); break;
        case 1:
            for(int i=0;i<4;i++) box(x+(i%2)*13,y+(i/2)*13,9,9,2,color);
            break;
        case 2:
            line(1,5,9,5); line(9,5,12,8); line(12,8,23,8); line(23,8,23,21);
            line(23,21,1,21); line(1,21,1,5); line(1,11,23,11); break;
        case 3:
            g.DrawRectangle(&p,x+1,y+7,16.f,14.f);
            line(6,3,22,3); line(22,3,22,16); break;
        case 4:
            line(0,13,5,13); line(5,13,9,3); line(9,3,14,21); line(14,21,18,11); line(18,11,23,11); break;
        case 6:
            g.DrawRectangle(&p,x+1,y+3,22.f,18.f);
            line(6,8,10,12);line(10,12,6,16);line(13,16,18,16);break;
        case 5:
            g.DrawEllipse(&p,x+1,y+1,21.f,21.f);
            { SolidBrush brush(color);g.FillPie(&brush,x+4,y+4,15.f,15.f,270.f,180.f); } break;
        }
    }
    void symbol(const wchar_t* value,float x,float y,float size,ARGB color=white) {
        Font f(L"Segoe MDL2 Assets",size,FontStyleRegular,UnitPixel);
        SolidBrush brush(color);
        StringFormat fmt;
        fmt.SetAlignment(StringAlignmentCenter);
        fmt.SetLineAlignment(StringAlignmentCenter);
        g.DrawString(value,-1,&f,RectF(x-24,y-23,48,46),&fmt,&brush);
    }
    void row(int id,const wstring& name,const wstring& hint,float x,float y,float w,bool active=false) {
        hits.push_back({{x,y,w,42},id});
        if(active || (id && hover==id))box(x,y,w,42,4,active?0x23d7dcff:0x15ffffff);
        box(x,y+41,w,1,.5f,0x1effffff);
        text(name,x+13,y,w-144,42,15,white);
        text(hint,x+w-127,y,120,42,13,active?accent:soft,false,true);
    }
    void launcher(float x,float y) {
        const int count=search.count,selection=search.selection;
        const auto& query=search.query;
        const float h=menuHeight();
        glass(x,y,600,h,15,168);
        symbol(L"\uE721",x+34,y+32,20);
        text(query.empty()?L"Поиск приложений":query+L"  │",x+58,y,477,64,20,query.empty()?0xffbac3cb:white);
        symbol(L"\uE7E8",x+568,y+32,17,menuHover==13?0xffffb9a2:soft);
        box(x+1,y+64,598,1,.5f,0x32ffffff);
        if(!count)text(L"Нет совпадений",x+25,y+74,520,45,15,soft);
        if(count>search.rows()){
            text(to_wstring(selection+1)+L"  /  "+to_wstring(count),x+444,y,86,64,13,soft,false,true,true);
            box(x+590,y+74+45.f*search.rows()*search.first()/count,2,45.f*search.rows()*search.rows()/count,1,0x90b5d8ff);
        }
        for(int i=0;i<search.rows();i++){
            int n=search.indices[search.first()+i];
            float b=y+74+45*i;
            bool selected=search.first()+i==selection;
            if(selected||menuHover==appIds[n])box(x+10,b,574,44,8,selected?0x2d98c8ff:0x10ffffff);
            if(n==0)icon(2,x+20,b+10,0xffb8dbff);
            else symbol(glyphs[n],x+32,b+22,18,selected?0xffb8dbff:0xffe6ebed);
            text(Launcher::appNames[n],x+52,b,405,44,15,selected?0xffd7dcff:white);
            text(selected?L"Enter":Launcher::shortcuts[n],x+485,b,92,44,13,soft,false,true);
        }
    }
    void panel(float w,float h) {
        auto page=desktop.page;
        float width=std::min(630.f,w-52),height=std::min(h-170,456.f);
        if(page==Page::start){launcher((w-600)/2,(h-menuHeight()-60)/2);return;}
        float x=page==Page::events?w-width-12:(w-width)/2,y=h-height-72+26*(1-reveal);
        if(page==Page::status){
            width=518;height=340;x=(w-width)/2;y=45-36*(1-reveal);
        }
        box(x-1,y+4,width+2,height,12,0x33101826);
        glass(x,y,width,height,11,220);
        x+=20;width-=40;y+=16;
        {
            text(labels[int(page)],x,y,width-64,35,19,white,true);
            hits.push_back({{x+width-36,y,36,35},20});
            symbol(L"\uE8BB",x+width-18,y+18,13);
            y+=46;
        }
        if(page==Page::style) {
            row(14,L"Матовое стекло",L"Размытие",x,y,width,!desktop.violet);
            row(15,L"Плотный фон",L"Без размытия",x,y+49,width,desktop.violet);
            row(26,L"Виджеты рабочего стола",widgets?L"Вкл":L"Выкл",x,y+98,width,widgets);
            bool motion=motionEnabled;
            row(27,L"Плавное движение · 280 мс",motion?L"Вкл":L"Выкл",x,y+147,width,motion);
            row(32,L"День недели и часы на обоях",showCalendar?L"Вкл":L"Выкл",x,y+196,width,showCalendar);
            text(L"Игровой профиль может приостановить эффекты и сбор данных.",x,y+247,width,34,14,soft);
        } else if(page==Page::status) {
            auto value=[](uint64_t v,bool ok){return ok?mib(v):wstring(L"Нет данных");};
            text(paused?L"Замеры на паузе · последний снимок":L"Занято сейчас",x,y,width,32,14,accent);
            row(0,L"Оперативная память",value(sample.ram,sample.hasRam),x,y+34,width);
            row(0,L"Системный том",value(sample.disk,sample.hasDisk),x,y+83,width);
            row(0,L"Рабочий набор Core X Desktop",value(sample.resident,sample.hasResident),x,y+132,width);
            text(L"Цели после простоя     500 МиБ ОЗУ   /   5 ГиБ на диске",x,y+180,width,35,14,soft);
            row(12,L"Проверить цели",L"cx-bench",x,y+222,width);
        } else {
            bool files=page==Page::files;
            bool events=page==Page::events;
            bool processes=page==Page::processes;
            wstring title=processes?L"Имя   ·   PID   ·   Потоки     /     ОЗУ":events?L"События текущего сеанса":files?(desktop.directory.empty()?L"Диски":desktop.directory.wstring()):L"Открытые окна";
            row(21,title,events?L"Очистить":files?L"↑  Назад":L"Обновить",x,y,width);
            y+=52;
            if(files && !desktop.directory.empty()) {
                hits.push_back({{x,y,width*.46f,30},24});
                text(L"+  Новая папка",x,y,width*.46f,30,14,hover==24?white:soft);
                if(!clipboard.file.empty()){
                    hits.push_back({{x+width*.46f,y,width*.54f,30},25});
                    text(L"Вставить    "+clipboard.file.filename().wstring(),x+width*.46f,y,width*.54f,30,14,hover==25?white:soft);
                } else text(L"Правая кнопка   ·   копировать",x+width*.46f,y,width*.54f,30,14,soft);
                y+=36;
            }
            visible=std::max(1,int((height-(files?204:164))/46));
            desktop.scroll(0,visible);
            int total=int(desktop.rows.size());
            if (!desktop.error.empty() || !total)
                text(desktop.error.empty()?L"Здесь пока пусто":desktop.error,x,y,width,44,15,soft);
            for(int j=0;j<visible && desktop.first+j<total;j++) {
                int i=desktop.first+j;
                const auto& item=desktop.rows[i];
                row(events||processes?0:100+i,item.name,processes?item.detail:item.task?L"Перейти":item.folder?L"Папка  ›":item.path.extension().wstring(),x,y+46*j,width);
            }
            if(total>visible) {
                float bottom=y+46*visible;
                text(to_wstring(desktop.first+1)+L" – "+to_wstring(std::min(total,desktop.first+visible))+L"  /  "+to_wstring(total),x,bottom,width,32,14,soft);
                for(int i=0;i<2;++i){
                    float left=x+width-96+48*i;
                    hits.push_back({{left,bottom,46,32},22+i});
                    text(i?L"↓":L"↑",left,bottom,46,32,20,accent,false,true);
                }
            }
        }
    }

    void glass(float x,float y,float width,float height,float r,int alpha=126) {
        if(!g.IsVisible(RectF(x,y,width,height))) return;
        GraphicsPath p;
        p.AddArc(x,y,2*r,2*r,180.f,90.f);
        p.AddArc(x+width-2*r,y,2*r,2*r,270.f,90.f);
        p.AddArc(x+width-2*r,y+height-2*r,2*r,2*r,0.f,90.f);
        p.AddArc(x,y+height-2*r,2*r,2*r,90.f,90.f);
        p.CloseFigure();
        auto state=g.Save();
        g.SetClip(&p,CombineModeIntersect);
        if(glassReady && !desktop.violet)
            g.DrawImage(frosted.get(),backdrop);
        g.Restore(state);
        box(x,y,width,height,r,desktop.violet?0xf21a1b1b:ARGB((unsigned(alpha)<<24)|0x0b1628),0x21ffffff);
    }
    void capsule(float x,float y,float width) { glass(x,y,width,38,19,166); }
    void command(int id,float x,float y,float w,const wstring& label) {
        hits.push_back({{x,y,w,34},id});
        if(hover==id) box(x,y,w,34,15,0x24ffffff);
        text(label,x,y,w,34,14,white,false,true);
    }
    void appIcon(int index,float cx,float cy,float size){
        auto state=g.Save();
        g.TranslateTransform(cx-size/2,cy-size/2);g.ScaleTransform(size/40,size/40);
        static constexpr ARGB top[]={0xffa3e6ff,0xffd9e3ed,0xff2c4858,0xff374250,0xffb49aff,0xfff29f81,0xff559bff,0xffffbe60,0xff8ca6c8};
        static constexpr ARGB bottom[]={0xff328dec,0xff657586,0xff0a151d,0xff080d19,0xff5d42bb,0xffc44879,0xff2856bd,0xffdf613c,0xff3f597b};
        box(0,2,40,40,10,0x51000916);
        GraphicsPath outline;
        outline.AddArc(0,0,20,20,180,90);outline.AddArc(20,0,20,20,270,90);
        outline.AddArc(20,20,20,20,0,90);outline.AddArc(0,20,20,20,90,90);outline.CloseFigure();
        LinearGradientBrush fill(Point(0,0),Point(0,40),Color(top[index]),Color(bottom[index]));
        g.FillPath(&fill,&outline);
        Pen edge(0x71ffffff,1);g.DrawPath(&edge,&outline);
        switch(index){
        case 0:
            box(5,9,14,9,2,0xff2777be);box(5,12,30,18,3,0xff2475b7);
            box(8,14,24,7,1,white);box(5,16,30,15,3,0xffcef0ff);break;
        case 1:symbol(glyphs[1],20,20,27,0xff1a2e47);break;
        case 2:
            for(int j=0;j<4;j++)box(4,8.f+j*8,32,.8f,.4f,0x38affee7);
            icon(4,8,8,0xff75f5d0);break;
        case 3:{
            Pen pen(0xffc1ecff,2.4f);
            g.DrawLine(&pen,9,12,17,20);g.DrawLine(&pen,17,20,9,28);
            g.DrawLine(&pen,20,28,31,28);break;}
        case 8:icon(3,8,8,white);break;
        default:symbol(glyphs[index],20,20,24);break;
        }
        g.Restore(state);
    }
    void grid(float w,float h){
        if(glassReady&&!desktop.violet)g.DrawImage(frosted.get(),backdrop);
        SolidBrush shade(glassReady?0x59071025:0xff101928);
        g.FillRectangle(&shade,0.f,0.f,w,h);
        float x=w*.5f-188;
        box(x,54,376,43,12,0x26ecf6ff,0x36ffffff);
        symbol(L"\uE721",x+22,75,16);
        text(search.query.empty()?L"Поиск приложений":search.query+L"  │",x+42,54,323,43,16);
        if(!search.count)text(L"Нет совпадений",x,145,376,40,16,soft,false,true);
        for(int i=0;i<search.count;i++){
            int n=search.indices[i];auto cell=appCell(i,w,h);
            float a=cell.X+cell.Width/2,b=cell.Y;
            if(menuHover==appIds[n]||i==search.selection)
                box(cell.X,b,cell.Width,cell.Height,15,0x24ffffff,0x39ffffff);
            appIcon(n,a,b+46,64);
            text(Launcher::appNames[n],cell.X,b+85,cell.Width,27,15,white,false,true);
        }
    }
    void chrome(float w,float h,const SYSTEMTIME& now,const wchar_t* time){
        wchar_t date[70]{};
        GetDateFormatEx(L"ru-RU",0,&now,L"d MMM",date,70,nullptr);
        glass(14,10,104,27,12,125);
        for(int i=0;i<4;i++){
            float a=22.f+i*22;
            hits.push_back({{a,10,22,27},70+i});
            bool active=spaces.visible(i);
            box(a+(active?3:8),21,active?16.f:5.f,5,2.5f,active||hover==70+i?white:0x9fe0eeff);
        }
        float mid=w/2;
        glass(mid-86,7,172,31,15,desktop.page==Page::status?228:159);
        hits.push_back({{mid-86,7,172,31},4});
        text(wstring(date)+L"     "+time,mid-78,7,133,31,13,white,true,true);
        symbol(desktop.page==Page::status?L"\uE70E":L"\uE70D",mid+62,23,10,hover==4?white:0xffb0c5d8);
        glass(w-158,10,144,27,12,125);
        const int tray[]={29,30,18,13};
        const wchar_t* glyph[]={L"\uE701",L"\uE767",L"\uEA8F",L"\uE7E8"};
        for(int i=0;i<4;i++){
            float a=w-152+33*i;
            hits.push_back({{a,10,33,27},tray[i]});
            if(hover==tray[i])box(a+1,11,31,25,11,0x2dffffff);
            symbol(glyph[i],a+16,23,14);
        }
        int extra=std::min(int(running.size()),4);
        float x=mid-(8+extra)*23.f,y=h-63;
        glass(x-9,y,18+(8+extra)*46.f,53,16,144);
        auto button=[&](int id,float a,bool active=false){
            hits.push_back({{a,y-4,46,57},id});
            float t=hover==id?highlight:(lastHover==id?1-highlight:0.f);
            if(active)box(a+20,y+47,6,2,1,0xffe6f4ff);
            return 5.f*t;
        };
        auto lift=button(28,x);
        symbol(L"\uE721",x+23,y+26-lift,22);
        const int pinned[]={8,0,3,1,2,4};
        for(int i=0;i<6;i++){
            int n=pinned[i],id=appIds[n];
            float a=x+46*(i+1);
            float offset=button(id,a,(id==2&&filesWindow.hwnd&&filesWindow.space==spaces.current)||
                (id==11&&processWindow.hwnd&&processWindow.space==spaces.current)||(id==3&&desktop.page==Page::tasks));
            appIcon(n,a+23,y+26-offset,34+offset);
        }
        for(int j=0;j<extra;++j) {
            HWND app=HWND(running[j].task);float left=x+322+j*46;
            float b=y+26-button(60+j,left,app==currentForeground);
            HICON ico=HICON(GetClassLongPtrW(app,GCLP_HICONSM));
            if(ico){Bitmap image(ico);g.DrawImage(&image,RectF(left+9,b-14,28,28));}
            else symbol(L"\uE737",left+23,b,20);
        }
        float end=x+322+extra*46;
        lift=button(1,end,menu!=nullptr);
        for(int i=0;i<9;i++)box(end+13+i%3*8,y+16+i/3*8-lift,4,4,2,white);
    }
    void calendar(float w,float h) {
        if(!g.IsVisible(RectF((w-720)/2,h*.46f-60,720,150)))return;
        SYSTEMTIME now{};GetLocalTime(&now);
        wchar_t day[40]{},date[70]{},stamp[12]{};
        GetDateFormatEx(L"ru-RU",0,&now,L"dddd",day,40,nullptr);
        GetDateFormatEx(L"ru-RU",0,&now,L"dd MMMM yyyy",date,70,nullptr);
        CharUpperBuffW(day,DWORD(wcslen(day)));
        CharUpperBuffW(date,DWORD(wcslen(date)));
        swprintf_s(stamp,L"%02d:%02d",now.wHour,now.wMinute);
        auto tracked=[&](wstring s,float y,float size,float gap,ARGB color){
            FontFamily font(L"Segoe UI Light");
            GraphicsPath path;
            float pen=0;
            for(wchar_t c:s){
                if(c==L' '){pen+=gap+size*.4f;continue;}
                GraphicsPath letter;
                letter.AddString(&c,1,&font,FontStyleRegular,size,PointF(0,0),StringFormat::GenericTypographic());
                RectF bounds;letter.GetBounds(&bounds);
                Matrix m;m.Translate(pen-bounds.X,0);letter.Transform(&m);
                path.AddPath(&letter,FALSE);pen+=bounds.Width+gap;
            }
            Matrix m;m.Translate((w-pen+gap)/2,y);path.Transform(&m);
            SolidBrush brush(color);g.FillPath(&brush,&path);
        };
        float center=h*.46f;
        tracked(day,center-52,60,13,0xffedf5ff);
        tracked(date,center+22,15,3,0xffdae7f8);
        text(stamp,w/2-55,center+51,110,24,16,white,false,true,true);
        for(int i:{-1,1})box(w/2+57*i-8,center+63,16,1,.5f,0x88d2e8ff);

    }
    void home(float w,float h) {
        if(showCalendar)calendar(w,h);
        if(widgets && !paused){
            float x=w-241,y=52;
            glass(x,y,218,87,9,180);
            hits.push_back({{x,y,218,87},4});
            text(L"CPU",x+16,y+11,58,26,13,0xffbed7ff,true);
            auto& history=nt.history;
            if(history.count)text(to_wstring(int(100*history.values.back()))+L" %",x+62,y+11,55,26,13);
            if(sample.hasRam)text(L"RAM    "+mib(sample.ram),x+16,y+45,173,26,13,white,false,false,true);
            for(size_t i=history.values.size()-history.count;i<history.values.size();i++){
                float b=std::max(2.f,24*history.values[i]);box(x+119+3.4f*i,y+35-b,2,b,1,0xffb7d0f9);
            }
        }
    }
    void paint(int px,int py) {
        hits.clear();
        zoom=std::clamp(std::min(px/1024.f,py/720.f),.55f,2.4f);
        auto w=px/zoom,h=py/zoom;
        g.ScaleTransform(zoom,zoom);
        g.SetSmoothingMode(SmoothingModeAntiAlias);
        g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        float scale=std::max(w/736.f,h/414.f);
        backdrop=RectF((w-736*scale)/2,(h-414*scale)/2,736*scale,414*scale);
        if(mountain && mountain->GetLastStatus()==Ok) g.DrawImage(mountain,backdrop);
        else g.Clear(0xff242929);
        SYSTEMTIME now{}; GetLocalTime(&now);
        wchar_t time[12]{};
        swprintf_s(time,L"%02d:%02d",now.wHour,now.wMinute);
        if(desktop.page==Page::home) home(w,h);
        else panel(w,h);
        chrome(w,h,now,time);
    }
};

// NT adapter for the transient launcher. Moving the cached layered window
// does not redraw the desktop, even when the file manager is underneath.
constexpr UINT launchRequest=WM_APP+49;
ULONGLONG menuStarted=0;
POINT menuBase{};
void positionMenu(float t,bool layout){
    if(!menu)return;
    RECT host{};GetClientRect(nt.window,&host);
    gridW=host.right/zoom;gridH=host.bottom/zoom;
    const int width=allApps?host.right:int(600*zoom),height=allApps?host.bottom:int(menuHeight()*zoom);
    if(layout){
        RECT rc{};GetClientRect(nt.window,&rc);
        menuBase={(rc.right-width)/2,allApps?0:(rc.bottom-height-int(60*zoom))/2};
        ClientToScreen(nt.window,&menuBase);
        auto region=allApps?CreateRectRgn(0,0,width,height):CreateRoundRectRgn(0,0,width+1,height+1,int(30*zoom),int(30*zoom));
        if(region && !SetWindowRgn(menu,region,FALSE))DeleteObject(region);
    }
    SetLayeredWindowAttributes(menu,0,BYTE(t*255),LWA_ALPHA);
    if(layout||!allApps)SetWindowPos(menu,nullptr,menuBase.x,menuBase.y+int((allApps?0:32)*zoom*(1-t)),width,height,
        SWP_NOZORDER|SWP_NOACTIVATE|(layout?0:SWP_NOSIZE));
    if(layout)InvalidateRect(menu,nullptr,FALSE);
}
int menuItem(float x,float y){
    if(allApps){
        for(int i=0;i<search.count;i++)if(appCell(i,gridW,gridH).Contains(x,y))return search.actionAt(i);
        return 0;
    }
    if(y<64 && x>540)return 13;
    if(y<74)return 0;
    int index=int((y-74)/45);
    return index<search.rows()?search.actionAt(search.first()+index):0;
}
LRESULT CALLBACK menuProc(HWND hwnd,UINT msg,WPARAM key,LPARAM data){
    int id=0;
    switch(msg){
    case WM_TIMER:
        if(key==9 && hwnd==menu){
            float t=behavior.motion?transition(GetTickCount64()-menuStarted):1;
            positionMenu(t,false);
            if(t>=1)KillTimer(hwnd,9);
        }
        return 0;
    case WM_ACTIVATE:
        if(LOWORD(key)==WA_INACTIVE)PostMessageW(hwnd,WM_CLOSE,0,0);
        return DefWindowProcW(hwnd,msg,key,data);
    case WM_NCDESTROY:
        if(hwnd==menu)menu=nullptr;
        if(nt.window)PostMessageW(nt.window,refreshWindow,0,0);
        return DefWindowProcW(hwnd,msg,key,data);
    case WM_MOUSEWHEEL:
        search.move(GET_WHEEL_DELTA_WPARAM(key)>0?-1:1);
        menuHover=0;InvalidateRect(hwnd,nullptr,FALSE);return 0;
    case WM_MOUSEMOVE:{
        int item=menuItem(LOWORD(data)/zoom,HIWORD(data)/zoom);
        if(menuHover!=item){
            if(allApps){
                for(int i=0;i<search.count;i++)if(auto id=search.actionAt(i);id==menuHover||id==item)
                    dirty(hwnd,appCell(i,gridW,gridH));
            } else InvalidateRect(hwnd,nullptr,FALSE);
            menuHover=item;
        }
        return 0;
    }
    case WM_LBUTTONUP:
        id=menuItem(LOWORD(data)/zoom,HIWORD(data)/zoom);
        if(!id){if(allApps&&HIWORD(data)>105*zoom)DestroyWindow(hwnd);return 0;}
        break;
    case WM_KEYDOWN:
        if(key==VK_ESCAPE||key==VK_F1){DestroyWindow(hwnd);return 0;}
        if(key==VK_UP||key==VK_DOWN||key==VK_RIGHT||key==VK_LEFT){
            int step=(allApps&&search.count>5&&(key==VK_UP||key==VK_DOWN))?5:1;
            menuHover=0;search.move((key==VK_DOWN||key==VK_RIGHT)?step:-step);InvalidateRect(hwnd,nullptr,FALSE);return 0;
        }
        if(key==VK_RETURN)id=search.actionAt(search.selection);
        else if(key>=VK_F2&&key<=VK_F9){
            const int actions[]={2,3,4,5,16,17,18,11};
            id=actions[key-VK_F2];
        }
        if(!id)return 0;
        break;
    case WM_CHAR:
        if(key==8&&!search.query.empty())search.query.pop_back();
        else if(key>=32&&key<65535&&search.query.size()<45)search.query.push_back(wchar_t(key));
        else return 0;
        search.filter();menuHover=0;KillTimer(hwnd,9);positionMenu(1,true);return 0;
    case WM_ERASEBKGND:return 1;
    case WM_PAINT:{
        PAINTSTRUCT ps{};HDC dc=BeginPaint(hwnd,&ps);
        Graphics g(dc);
        if(!allApps)g.Clear(0xff171c20);
        g.ScaleTransform(zoom,zoom);
        g.SetSmoothingMode(SmoothingModeAntiAlias);
        g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        auto saved=backdrop;
        POINT p=menuBase;ScreenToClient(nt.window,&p);
        backdrop.X-=p.x/zoom;backdrop.Y-=p.y/zoom;
        if(allApps)View{g}.grid(gridW,gridH);else View{g}.launcher(0,0);
        backdrop=saved;
        g.Flush(FlushIntentionSync);
        EndPaint(hwnd,&ps);return 0;
    }
    default:return DefWindowProcW(hwnd,msg,key,data);
    }
    DestroyWindow(hwnd);
    PostMessageW(nt.window,launchRequest,id,0);
    return 0;
}
void toggleMenu(bool grid){
    if(menu){DestroyWindow(menu);return;}
    allApps=grid;search=Launcher{};menuHover=0;
    WNDCLASSW c{};c.hInstance=GetModuleHandleW(nullptr);c.lpfnWndProc=menuProc;
    c.hCursor=LoadCursorW(nullptr,IDC_ARROW);c.lpszClassName=L"CoreXLauncher";
    RegisterClassW(&c);
    menu=CreateWindowExW(WS_EX_LAYERED|WS_EX_TOOLWINDOW,c.lpszClassName,L"Поиск Core X",
        WS_POPUP,0,0,0,0,nullptr,nullptr,c.hInstance,nullptr);
    if(!menu){notify(L"Не удалось открыть поиск");return;}
    positionMenu(behavior.motion?0.f:1.f,true);
    ShowWindow(menu,SW_SHOW);SetForegroundWindow(menu);UpdateWindow(menu);
    // Settle pending owner paint before starting the timed portion.
    UpdateWindow(nt.window);
    menuStarted=GetTickCount64();
    if(behavior.motion&&!SetTimer(menu,9,10,nullptr))positionMenu(1,false);
}

void action(int id) {
    if(id==1||id==28){desktop.show(Page::home);toggleMenu(id==1);return;}
    if(id>=70&&id<70+Workspaces::count){
        desktop.show(Page::home);switchSpace(id-70);return;
    }
    if(id==31){desktop.show(Page::home);arrangeTools(nt.window,VK_F10);return;}
    if(id==2||id==11||id==40||id==41||id==42){
        desktop.show(Page::home);
        auto& tool=id==11?processWindow:filesWindow;
        if(tool.hwnd)switchSpace(tool.space);
        else tool.space=spaces.current;
        if(id==11)processWindow.open();
        else if(id==42)filesWindow.handle(15);
        else {
            if(id==40)filesWindow.model.directory.clear();
            filesWindow.open(id==41?ToolWindow::known(FOLDERID_Profile):fs::path{});
        }
        return;
    }
    if(id>=60&&id<64&&size_t(id-60)<running.size()){nt.focus(running[id-60].task);return;}
    if(id==0 && desktop.page!=Page::home){desktop.show(Page::home);return;}
    if(id==29) nt.launch(nt.system/L"control.exe",L"ncpa.cpl");
    else if(id==30) nt.launch(nt.system/L"SndVol.exe");
    else if(id==13 && windowed) { PostMessageW(nt.window,WM_CLOSE,0,0); return; }
    else if(id>=1 && id<=5) desktop.show(int(desktop.page)==id?Page::home:Page(id));
    else if(id==34) {desktop.directory=nt.binary;desktop.show(Page::files);}
    else if(id==10) nt.launch(nt.system/L"cmd.exe",L"/d");
    else if(id==11) desktop.show(Page::processes);
    else if(id==12) nt.launch(nt.system/L"cmd.exe",L"/d /k \"\"" + (nt.binary/L"cx-bench.exe").wstring()+L"\" budget\"");
    else if(id==13 && MessageBoxW(nt.window,L"Сохраните документы перед выходом.\nЗавершить сеанс?",L"Core X",MB_YESNO|MB_DEFBUTTON2)==IDYES)
        ExitWindowsEx(EWX_LOGOFF,0);
    else if(id==14||id==15) {
        if(Preferences::save(L"Opaque",id==15)) {applyPreferences(nt.window);theme();notify(L"Оформление изменено");}
        else MessageBoxW(nt.window,L"Не удалось сохранить настройку",L"Core X",MB_ICONWARNING);
    }
    else if(id==26 || id==27 || id==32) {
        auto name=id==32?L"Calendar":id==26?L"Widgets":L"Motion";
        bool current=id==32?showCalendar:id==26?widgets:Preferences::read(L"Motion",1)!=0;
        if(Preferences::save(name,!current)) {
            applyPreferences(nt.window);
            nextSample=0;
            notify(id==32?L"Настройка часов изменена":id==26?L"Настройка виджетов изменена":L"Настройка анимаций изменена");
        } else MessageBoxW(nt.window,L"Не удалось сохранить настройку",L"Core X",MB_ICONWARNING);
    }
    else if(id==16||id==17) {
        wstring args=L"-NoLogo -NoProfile -STA -File \""+(nt.binary/L"settings"/L"Control.ps1").wstring()+L"\"";
        if(id==17) args+=L" -Section 3";
        auto ps=nt.system/L"WindowsPowerShell"/L"v1.0"/L"powershell.exe";
        if(windowed) {
            wchar_t path[1024]{};
            auto count=GetEnvironmentVariableW(L"COREX_PREVIEW_PWSH",path,1024);
            if(count && count<1024 && fs::path(path).is_absolute() && fs::path(path).filename()==L"pwsh.exe") ps=path;
        }
        nt.launch(ps,L"-WindowStyle Hidden "+args);
    }
    else if(id==18) desktop.show(Page::events);
    else if(id==20) desktop.show(Page::home);
    else if(id==21) {
        if(desktop.page==Page::events) {desktop.events.clear();desktop.show(Page::events);}
        else if(desktop.page==Page::tasks || desktop.page==Page::processes) desktop.show(desktop.page);
        else desktop.back();
    } else if(id==22||id==23) desktop.scroll(id==22?-visible:visible,visible);
    else if((id==24 || id==25) && desktop.page==Page::files && !desktop.directory.empty()){
        std::error_code ec;
        bool ok=false;
        if(id==24) ok=cx::Clipboard::createFolder(desktop.directory,ec);
        else {
            auto target=desktop.directory/clipboard.file.filename();
            if(MessageBoxW(nt.window,target.c_str(),L"Копировать файл без замены?",MB_YESNO|MB_DEFBUTTON2)!=IDYES) return;
            ok=clipboard.copyTo(desktop.directory,ec);
        }
        desktop.show(Page::files);
        if(!ok) {
            desktop.error=ec==std::errc::file_exists?L"Имя занято. Файл сохранён без изменений.":L"Не удалось выполнить операцию.";
            notify(desktop.error);
            MessageBoxW(nt.window,desktop.error.c_str(),L"Core X",MB_ICONWARNING);
            desktop.error.clear();
        } else notify(id==24?L"Создана папка":L"Файл скопирован");
    }
    else if(id>=100 && size_t(id-100)<desktop.rows.size() && desktop.page!=Page::events && desktop.page!=Page::processes){
        auto item=desktop.rows[id-100];
        if(item.task) {desktop.show(Page::home);nt.focus(item.task);}
        else if(item.folder){ desktop.directory=item.path;desktop.show(Page::files); }
        else if(!_wcsicmp(item.path.extension().c_str(),L".exe")){
            if(MessageBoxW(nt.window,item.path.c_str(),L"Запустить приложение?",MB_YESNO|MB_DEFBUTTON2)==IDYES)
                nt.launch(item.path);
        } else MessageBoxW(nt.window,L"Доступны просмотр каталогов и запуск файлов .exe.",L"Core X",MB_ICONINFORMATION);
    }
}

LRESULT CALLBACK procedure(HWND hwnd,UINT msg,WPARAM key,LPARAM data) {
    auto priorPage=desktop.page;
    switch(msg) {
    case refreshWindow:
        refreshQueued=false;
        if(!Preferences::covers(GetForegroundWindow(),hwnd)){
            running=nt.tasks();
            std::erase_if(running,[](const Entry& e){return HWND(e.task)==filesWindow.hwnd||HWND(e.task)==processWindow.hwnd;});
            RECT r{};GetClientRect(hwnd,&r);dirty(hwnd,{0,r.bottom/zoom-71,r.right/zoom,71});
        }
        [[fallthrough]];
    case WM_SETTINGCHANGE:
    case WM_TIMECHANGE:
    case WM_ACTIVATE: {
        bool wasCovered=covered, oldWidgets=widgets, oldOpaque=desktop.violet, oldPaused=paused;
        applyPreferences(hwnd);
        if(covered || ((msg==refreshWindow||msg==WM_ACTIVATE) && !wasCovered && oldWidgets==widgets &&
                       oldOpaque==desktop.violet && oldPaused==paused)) {
            schedule(hwnd);
            return 0;
        }
        break;
    }
    case WM_SYSKEYDOWN:
        if(key!=VK_F10 && key!=VK_F11)return DefWindowProcW(hwnd,msg,key,data);
        [[fallthrough]];
    case ToolWindow::arrangement:
        arrangeTools(hwnd,key);break;
    case launchRequest:
        action(int(key));break;
    case WM_MOUSEACTIVATE:
        if(HIWORD(data)==WM_LBUTTONDOWN){
            POINT p{};GetCursorPos(&p);ScreenToClient(hwnd,&p);
            int id=hit(float(p.x),float(p.y));
            if(id==1||id==28||(id>=70&&id<74))return MA_NOACTIVATE;
        }
        return DefWindowProcW(hwnd,msg,key,data);
    case WM_HOTKEY:
        if(key!=1) return 0;
        action(28);
        break;
    case WM_TIMER: {
        if(key==2) {
            auto now=GetTickCount64();
            if(reveal<1){
                reveal=transition(now-revealStart);
                RECT r{};GetClientRect(hwnd,&r);
                float w=r.right/zoom;
                if(desktop.page==Page::status)dirty(hwnd,{(w-540)/2,0,540,400});
                else dirty(hwnd,{desktop.page==Page::events?w-650:(w-650)/2,r.bottom/zoom-540,650,510});
            }
            if(highlight<1){
                highlight=ease(now-highlightStart,115);
                dirtyAction(hwnd,lastHover);dirtyAction(hwnd,hover);
            }
            if(highlight>=1 && reveal>=1)KillTimer(hwnd,2);
            return 0;
        }
        if(key!=1 || IsIconic(hwnd)) return 0;
        const auto oldCovered=covered,oldPaused=paused,oldWidgets=widgets,oldOpaque=desktop.violet;
        auto front=GetForegroundWindow();
        if(front!=currentForeground || covered!=(front!=menu&&Preferences::covers(front,hwnd))) applyPreferences(hwnd);
        if(covered) {schedule(hwnd);return 0;}
        if(oldCovered || oldPaused!=paused || oldWidgets!=widgets || oldOpaque!=desktop.violet)
            InvalidateRect(hwnd,nullptr,FALSE);
        SYSTEMTIME now{}; GetLocalTime(&now);
        static WORD minute=60;
        RECT rc{}; GetClientRect(hwnd,&rc);
        float w=rc.right/zoom,h=rc.bottom/zoom;
        if(minute!=now.wMinute) {
            minute=now.wMinute;
            dirty(hwnd,{(w-176)/2,5,176,35});
            if(desktop.page==Page::home)dirty(hwnd,{(w-700)/2,h*.46f-54,700,140});
        }
        if(needsMetrics() && GetTickCount64()>=nextSample) {
            collect();
            if(desktop.page==Page::home) {
                dirty(hwnd,{w-241,52,218,87});
            } else dirty(hwnd,{(w-518)/2,45,518,340});
        }
        schedule(hwnd);
        return 0;
    }
    case WM_KEYDOWN:
        if(key==VK_F10||key==VK_F11)arrangeTools(hwnd,key);
        else if(key==VK_SPACE&&GetKeyState(VK_CONTROL)<0)action(28);
        else if(key==VK_F12)action(70+(spaces.current+1)%Workspaces::count);
        else if(key==VK_ESCAPE) action(20);
        else if(key==VK_BACK && desktop.page!=Page::start) desktop.back();
        else if(key==VK_F8) action(18);
        else if(key==VK_F9) action(11);
        else if(key==VK_F6 || key==VK_F7) action(key==VK_F6?16:17);
        else if(key==VK_NEXT||key==VK_PRIOR) action(key==VK_NEXT?23:22);
        else if(key>=VK_F1 && key<=VK_F5) action(int(key-VK_F1+1));
        else return 0;
        break;
    case WM_MOUSEWHEEL:
        desktop.scroll(GET_WHEEL_DELTA_WPARAM(key)>0?-3:3,visible); break;
    case WM_MOUSEMOVE:{
        int id=hit(LOWORD(data),HIWORD(data));
        if(hover==id) return 0;
        if(!hover && id){TRACKMOUSEEVENT tracking{sizeof(tracking),TME_LEAVE,hwnd,0};TrackMouseEvent(&tracking);}
        dirtyAction(hwnd,lastHover);
        lastHover=hover;
        dirtyAction(hwnd,hover);
        hover=id;
        RECT rc{};GetClientRect(hwnd,&rc);
        highlight=1;
        if(behavior.motion && HIWORD(data)>rc.bottom-70*zoom){
            highlightStart=GetTickCount64();highlight=0;SetTimer(hwnd,2,10,nullptr);
        }
        dirtyAction(hwnd,id);
        return 0;
    }
    case WM_MOUSELEAVE:
        dirtyAction(hwnd,lastHover);dirtyAction(hwnd,hover);
        hover=lastHover=0;highlight=1;return 0;
    case WM_RBUTTONUP: {
        int id=hit(LOWORD(data),HIWORD(data));
        if(desktop.page==Page::files && id>=100 && size_t(id-100)<desktop.rows.size()){
            if(clipboard.select(desktop.rows[id-100])) notify(L"Файл выбран для копирования");
        }
        break;
    }
    case WM_LBUTTONUP: action(hit(LOWORD(data),HIWORD(data))); break;
    case WM_ERASEBKGND: return 1;
    case WM_PAINT:{
        PAINTSTRUCT ps{};
        HDC hdc=BeginPaint(hwnd,&ps);
        RECT r{}; GetClientRect(hwnd,&r);
        auto clip=ps.rcPaint;
        int cw=clip.right-clip.left,ch=clip.bottom-clip.top;
        // Avoid allocating an extra full-frame bitmap for large invalidations.
        if(int64_t(cw)*ch>1024*1024) {
            Graphics direct(hdc);
            View{direct}.paint(r.right,r.bottom);
        } else if(cw>0 && ch>0) {
            Bitmap buffer(cw,ch,PixelFormat32bppPARGB);
            { Graphics g(&buffer);
              g.TranslateTransform(float(-clip.left),float(-clip.top));
              View{g}.paint(r.right,r.bottom); }
            Graphics screen(hdc);
            screen.DrawImage(&buffer,clip.left,clip.top,cw,ch);
        }
        EndPaint(hwnd,&ps); return 0;
    }
    case WM_GETMINMAXINFO:
        if(windowed) { reinterpret_cast<MINMAXINFO*>(data)->ptMinTrackSize={840,630};return 0; }
        return DefWindowProcW(hwnd,msg,key,data);
    case WM_SIZE: if(!IsIconic(hwnd)) InvalidateRect(hwnd,nullptr,FALSE);return 0;
    case WM_DISPLAYCHANGE: if(windowed) break; SetWindowPos(hwnd,HWND_BOTTOM,0,0,LOWORD(data),HIWORD(data),SWP_NOACTIVATE); break;
    case WM_CLOSE:
        if(windowed){DestroyWindow(hwnd);return 0;}
        if(MessageBoxW(hwnd,L"Закрыть рабочий стол и открыть диспетчер задач? Для возврата запустите cx-init.exe.",L"Core X",MB_YESNO|MB_DEFBUTTON2)==IDYES) {
            if(nt.launch(nt.system/L"taskmgr.exe")) DestroyWindow(hwnd);
        }
        return 0;
    case WM_DESTROY:
        if(menu)DestroyWindow(menu);
        filesWindow.controller=processWindow.controller=nullptr;
        if(filesWindow.hwnd)DestroyWindow(filesWindow.hwnd);
        if(processWindow.hwnd)DestroyWindow(processWindow.hwnd);
        UnregisterHotKey(hwnd,1);PostQuitMessage(0); return 0;
    default: return DefWindowProcW(hwnd,msg,key,data);
    }
    if(priorPage!=desktop.page){
        reveal=1;
        if(desktop.page!=Page::home && behavior.motion){
            reveal=0;revealStart=GetTickCount64();SetTimer(hwnd,2,10,nullptr);
        }
    }
    if(needsMetrics() && GetTickCount64()>=nextSample) collect();
    schedule(hwnd);
    // Opening the overlay leaves the desktop intact. Repainting the entire
    // wallpaper here would delay WM_TIMER, especially on software displays.
    if(!covered && !(menu && priorPage==Page::home && desktop.page==Page::home))
        InvalidateRect(hwnd,nullptr,FALSE);
    return 0;
}
int run(HINSTANCE instance, const wstring& arg) {
    windowed=arg==L"--windowed" || fs::exists(nt.binary/L"windowed.flag");
    Bitmap wallpaper((nt.binary/L"summit.jpg").c_str());
    mountain=&wallpaper;
    if(!arg.empty()) updateGlass();
    defaultWidgets=GetFileAttributesW((nt.binary/L"minimal.flag").c_str())==INVALID_FILE_ATTRIBUTES;
    desktop.show(Page::home);
    theme();
    if(!arg.empty() && arg!=L"--windowed") collect();
    if(arg==L"--preview")widgets=defaultWidgets;
    if(arg==L"--measure") {
        for(int i=0;i<8;i++){
            if(i) Sleep(3000);
            nt.readCpu(); sample=nt.stats();
            Bitmap image(1280,800,PixelFormat32bppPARGB);
            Graphics g(&image);
            View{g}.paint(1280,800);
            if(g.GetLastStatus()!=Ok) return 3;
        }
        return 0;
    }
    if(arg==L"--preview" || arg==L"--grid" || arg==L"--scene" || arg==L"--files" || arg==L"--start") {
        if(arg==L"--start")desktop.show(Page::start);
        if(arg==L"--files") {desktop.directory=nt.binary;desktop.show(Page::files);}
        for(int i=0;i<24;i++){ Sleep(55);nt.readCpu(); }
        Bitmap image(1280,800,PixelFormat32bppPARGB);
        { Graphics g(&image);
          if(arg==L"--scene")widgets=false;
          View{g}.paint(1280,800);
          if(arg==L"--grid")View{g}.grid(1280/zoom,800/zoom);
          if(arg==L"--scene"){
              // Offscreen render of the real client area, without the OS nonclient frame.
              RECT client{0,0,792,442},parent{0,0,1280,800};
              POINT pos{96,105};
              filesWindow.appearance(frosted.get(),false);
              filesWindow.model.directory=nt.binary;
              filesWindow.model.show(Page::files);
              Bitmap tool(client.right,client.bottom,PixelFormat32bppPARGB);
              filesWindow.render(tool,client,client,pos,parent);
              g.ResetTransform();
              g.DrawImage(&tool,int(pos.x),int(pos.y),int(client.right),int(client.bottom));
              g.ScaleTransform(zoom,zoom);
              View{g}.launcher(431,260);
          }
        }
        const CLSID png={0x557cf406,0x1a04,0x11d3,{0x9a,0x73,0,0,0xf8,0x1e,0xf3,0x2e}};
        if(fs::exists(L"desktop.png")) return 2;
        return int(image.Save(L"desktop.png",&png));
    }
    widgets=defaultWidgets;
    WNDCLASSW cls{};
    cls.hInstance=instance;
    cls.lpszClassName=L"CoreXDesktop";
    cls.lpfnWndProc=procedure;
    cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);
    if(!RegisterClassW(&cls)) return 1;
    if(windowed){
        RECT work{};SystemParametersInfoW(SPI_GETWORKAREA,0,&work,0);
        int width=std::min(1440L,work.right-work.left-48),height=std::min(902L,work.bottom-work.top-48);
        nt.window=CreateWindowExW(0,cls.lpszClassName,L"Core X OS   /   Glass 0.9     •     Оконный режим",
            WS_OVERLAPPEDWINDOW,(work.right+work.left-width)/2,(work.bottom+work.top-height)/2,
            width,height,nullptr,nullptr,instance,nullptr);
    } else nt.window=CreateWindowExW(WS_EX_TOOLWINDOW,cls.lpszClassName,L"Core X Desktop",
        WS_POPUP,0,0,GetSystemMetrics(SM_CXSCREEN),GetSystemMetrics(SM_CYSCREEN),
        nullptr,nullptr,instance,nullptr);
    if(!nt.window) return 1;
    BOOL dark=TRUE;DwmSetWindowAttribute(nt.window,20,&dark,sizeof(dark));
    filesWindow.controller=processWindow.controller=nt.window;
    ShowWindow(nt.window,SW_SHOW);
    applyPreferences(nt.window);
    schedule(nt.window);
    // Receive only window state changes on our own thread. No DLL loaded in other processes.
    HWINEVENTHOOK subscriptions[3]{};
    DWORD events[]={EVENT_SYSTEM_FOREGROUND,EVENT_SYSTEM_MOVESIZEEND,EVENT_SYSTEM_MINIMIZEEND};
    for(int i=0;i<3;i++)
        subscriptions[i]=SetWinEventHook(events[i],events[i],nullptr,foregroundChanged,0,0,WINEVENT_OUTOFCONTEXT);
    notify(L"Рабочий стол Core X запущен");
    if(!windowed && !RegisterHotKey(nt.window,1,MOD_CONTROL|MOD_ALT|MOD_NOREPEAT,VK_SPACE))
        notify(L"Сочетание Ctrl + Alt + Пробел занято");
    MSG msg{};
    while(GetMessageW(&msg,nullptr,0,0)>0) { TranslateMessage(&msg);DispatchMessageW(&msg); }
    for(auto sub:subscriptions) if(sub) UnhookWinEvent(sub);
    nt.window=nullptr;
    return 0;
}
}
int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,LPWSTR cmd,int) {
    SetProcessDPIAware();
    CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
    ULONG_PTR token{};
    GdiplusStartupInput input;
    if(GdiplusStartup(&token,&input,nullptr)!=Ok) return 1;
    int result=run(instance,cmd);
    frosted.reset();
    GdiplusShutdown(token);
    CoUninitialize();
    return result;
}
