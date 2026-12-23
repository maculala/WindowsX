#pragma once
#include "motion.hpp"
#include <shlobj.h>
#include <dwmapi.h>
#include <shellapi.h>
#pragma comment(lib,"shell32.lib")
#pragma comment(lib,"ole32.lib")
#pragma comment(lib,"dwmapi.lib")
#pragma comment(lib,"uuid.lib")
namespace cx {
// Independent top-level windows with native resize, Snap, Alt-Tab and caption buttons.
struct ToolWindow {
    Windows& nt;
    Desktop model;
    Clipboard& clip;
    Page page;
    HWND hwnd{};
    int hover=-1,selected=-1,visible=1;
    HWND controller{};
    Gdiplus::Bitmap* background{};
    bool animate=true,entering=false;
    int space=0;
    ULONGLONG started=0;
    void finishEntry(){
        if(!hwnd||!entering)return;
        KillTimer(hwnd,9);
        entering=false;
        SetLayeredWindowAttributes(hwnd,0,255,LWA_ALPHA);
        SetWindowLongPtrW(hwnd,GWL_EXSTYLE,GetWindowLongPtrW(hwnd,GWL_EXSTYLE)&~WS_EX_LAYERED);
        RedrawWindow(hwnd,nullptr,nullptr,RDW_INVALIDATE|RDW_FRAME);
    }
    void appearance(Gdiplus::Bitmap* image,bool motion) {
        bool changed=background!=image;
        background=image;animate=motion;
        if(!animate)finishEntry();
        if(changed && hwnd)InvalidateRect(hwnd,nullptr,FALSE);
    }
    static constexpr UINT arrangement=WM_APP+43;
    float dpi=1;
    ToolWindow(Windows& system,Clipboard& board,Page p):nt(system),model(system),clip(board),page(p){}
    static fs::path known(REFKNOWNFOLDERID id){
        PWSTR path{};
        if(FAILED(SHGetKnownFolderPath(id,KF_FLAG_DONT_VERIFY,nullptr,&path)))return {};
        fs::path value(path);CoTaskMemFree(path);return value;
    }
    void refresh(){
        selected=-1;hover=-1;
        model.show(page);
        InvalidateRect(hwnd,nullptr,FALSE);
    }
    void open(fs::path start={}){
        bool created=!hwnd;
        if(!hwnd){
            WNDCLASSW cls{};cls.style=CS_DBLCLKS;cls.hInstance=GetModuleHandleW(nullptr);cls.lpfnWndProc=dispatch;
            cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);cls.lpszClassName=L"CoreXTool";
            RegisterClassW(&cls);
            RECT work{};SystemParametersInfoW(SPI_GETWORKAREA,0,&work,0);
            int w=std::min(994L,work.right-work.left-60),h=std::min(646L,work.bottom-work.top-102);
            const int stagger=page==Page::files?-26:26;
            hwnd=CreateWindowExW(0,cls.lpszClassName,page==Page::files?L"Файлы   ·   Core X":L"Процессы   ·   Core X",
                WS_OVERLAPPEDWINDOW,(work.left+work.right-w)/2+stagger,(work.top+work.bottom-h)/2+stagger/2,
                w,h,nullptr,nullptr,cls.hInstance,this);
            if(!hwnd)return;
            BOOL dark=TRUE;DwmSetWindowAttribute(hwnd,20,&dark,sizeof(dark));
            COLORREF caption=RGB(19,30,46);DwmSetWindowAttribute(hwnd,35,&caption,sizeof(caption));
            dpi=GetDpiForWindow(hwnd)/96.f;
        }
        if(!start.empty())model.directory=start;
        refresh();
        if(created && animate){
            SetWindowLongPtrW(hwnd,GWL_EXSTYLE,GetWindowLongPtrW(hwnd,GWL_EXSTYLE)|WS_EX_LAYERED);
            entering=true;
            if(!SetLayeredWindowAttributes(hwnd,0,0,LWA_ALPHA))finishEntry();
        }
        ShowWindow(hwnd,IsIconic(hwnd)?SW_RESTORE:SW_SHOW);
        if(entering){
            UpdateWindow(hwnd);
            started=GetTickCount64();
            if(!SetTimer(hwnd,9,10,nullptr))finishEntry();
        }
        SetForegroundWindow(hwnd);
    }
    void paint(HDC dc,RECT area){
        using namespace Gdiplus;
        int cw=area.right-area.left,ch=area.bottom-area.top;
        if(cw<1||ch<1)return;
        RECT rc{};GetClientRect(hwnd,&rc);
        POINT p{};RECT parent{};
        if(controller){
            ClientToScreen(hwnd,&p);ScreenToClient(controller,&p);
            GetClientRect(controller,&parent);
        }
        Gdiplus::Bitmap frame(cw,ch,PixelFormat32bppPARGB);
        render(frame,area,rc,p,parent);
        Gdiplus::Graphics out(dc);out.DrawImage(&frame,area.left,area.top,cw,ch);
    }
    void render(Gdiplus::Bitmap& frame,RECT area,RECT rc,POINT p,RECT parent){
        using namespace Gdiplus;
        float w=rc.right/dpi,h=rc.bottom/dpi;
        bool files=page==Page::files;
        float start=files?190.f:0.f;
        {
            Graphics g(&frame);
            g.Clear(0xff101825);g.TranslateTransform(-float(area.left),-float(area.top));g.ScaleTransform(dpi,dpi);
            if(background){
                float factor=std::max(parent.right/16.f,parent.bottom/9.f);
                if(factor>0){
                    g.DrawImage(background,RectF(((parent.right-factor*16)*.5f-p.x)/dpi,
                         ((parent.bottom-factor*9)*.5f-p.y)/dpi,16*factor/dpi,9*factor/dpi));
                    SolidBrush shade(0x980d1725);g.FillRectangle(&shade,0.f,0.f,w,h);
                }
            }
            g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
            Font body(L"Segoe UI",14,FontStyleRegular,UnitPixel),captionFont(L"Segoe UI",13,FontStyleRegular,UnitPixel);
            Font semibold(L"Segoe UI Semibold",14,FontStyleRegular,UnitPixel),glyph(L"Segoe MDL2 Assets",16,FontStyleRegular,UnitPixel);
            auto rect=[&](float x,float y,float a,float b,ARGB color){SolidBrush fill(color);g.FillRectangle(&fill,x,y,a,b);};
            auto text=[&](const wstring& value,float x,float y,float width,Font& font,ARGB color=0xffe6eaf4){
                StringFormat fmt;fmt.SetLineAlignment(StringAlignmentCenter);fmt.SetFormatFlags(StringFormatFlagsNoWrap);
                fmt.SetTrimming(StringTrimmingEllipsisCharacter);
                SolidBrush brush(color);g.DrawString(value.c_str(),-1,&font,RectF(x,y,width,32),&fmt,&brush);
            };
            constexpr ARGB blue=0xffa4d6ff,muted=0xffbfcee3;
            if(files){
                rect(0,0,start,h,0x50111b2c);
                rect(start-1,0,1,h,0x18cee2fa);
                text(L"Места",18,11,150,semibold,blue);
                const wchar_t* names[]={L"Этот компьютер",L"Рабочий стол",L"Загрузки",L"Документы",L"Изображения",L"Корзина"};
                const wchar_t* icons[]={L"\uE7F4",L"\uE770",L"\uE896",L"\uE8A5",L"\uEB9F",L"\uE74D"};
                for(int i=0;i<6;i++){
                    bool current=i==0&&model.directory.empty();
                    if(hover==10+i||current)rect(6,54.f+38*i,178,34,current?0x24b8d7ff:0x15d1e1ea);
                    if(current)rect(6,62.f+38*i,2,18,blue);
                    text(icons[i],17,55.f+38*i,24,glyph,blue);text(names[i],45,55.f+38*i,141,body);
                }
            }
            rect(start,0,w-start,54,0x50111b2c);
            auto button=[&](int id,int x,const wchar_t* icon){
                if(hover==id)rect(float(x),10,34,34,0xff343b4e);
                text(icon,float(x+8),11,23,glyph,blue);
            };
            if(files)button(1,201,L"\uE74A");
            button(2,int(start)+50,L"\uE72C");
            if(files){
                button(3,int(w)-128,L"\uE8F4");button(4,int(w)-88,L"\uE8C8");button(5,int(w)-48,L"\uE77F");
            }
            text(files?(model.directory.empty()?L"Этот компьютер":model.directory.wstring()):L"Все процессы",
                 start+96,11,w-start-234,semibold);
            text(files?L"Имя":L"Имя процесса                         PID   /   Потоки",start+18,57,w-start-200,captionFont,muted);
            text(files?L"Тип":L"Память",w-162,57,150,captionFont,muted);
            rect(start,90,w-start,1,0x22b4d4ff);
            visible=std::max(1,int((h-130)/33));model.scroll(0,visible);
            for(int j=0;j<visible && j+model.first<int(model.rows.size());j++){
                int i=j+model.first;float y=94+33.f*j;
                if(!g.IsVisible(RectF(start,y,w-start,33)))continue;
                auto& item=model.rows[i];
                if(i==selected || hover==100+i)rect(start+5,y,w-start-12,32,i==selected?0x47a0c9ff:0x1adfe8ea);
                text(files?(item.folder?L"\uE838":L"\uE8A5"):L"\uE756",start+17,y,24,glyph,item.folder?0xffa3cefa:blue);
                text(item.name,start+47,y,w-start-222,body);
                auto kind=files?(item.folder?wstring(L"Папка"):item.path.extension().wstring()):item.detail;
                text(kind,w-162,y,145,captionFont,muted);
            }
            if(model.rows.empty())text(model.error.empty()?L"Здесь пока пусто":model.error,start+17,111,w-start-30,body,muted);
            if(model.rows.size()>size_t(visible)){
                float step=(h-132)/model.rows.size();rect(w-5,94+step*model.first,3,step*visible,0xff738099);
            }
            rect(start,h-35,w-start,1,0x22b4d4ff);
            wstring status=L"Объектов   "+std::to_wstring(model.rows.size());
            if(files && w>850)status+=L"       Ctrl+C   Копировать      Ctrl+V   Вставить      Ctrl+Shift+N   Новая папка";
            text(status,start+14,h-34,w-start-18,captionFont,muted);
        }
    }
    int hit(int xp,int yp){
        RECT rc{};GetClientRect(hwnd,&rc);float x=xp/dpi,y=yp/dpi,w=rc.right/dpi;
        bool files=page==Page::files;
        if(files&&x<190)return y>=54&&y<282?10+int((y-54)/38):-1;
        if(y>=10&&y<44){
            float a=x-(files?190.f:0);
            if(a>=50&&a<84)return 2;
            if(files && a>=11&&a<45)return 1;
            if(files && x>=w-128&&x<w-14)return 3+int((x-w+128)/40);
        }
        if(y>=94&&y<94+33*visible){
            int i=model.first+int((y-94)/33);
            if(i<int(model.rows.size()))return 100+i;
        }
        return -1;
    }
    void handle(int id,bool activate=false){
        if(id==2){refresh();return;}
        if(id>=100&&id-100<int(model.rows.size())){
            selected=id-100;
            if(!activate||page!=Page::files)return;
            auto e=model.rows[selected];
            if(e.folder){model.directory=e.path;refresh();}
            else if(!_wcsicmp(e.path.extension().c_str(),L".exe")){
                if(MessageBoxW(hwnd,e.path.c_str(),L"Запустить приложение?",MB_YESNO|MB_DEFBUTTON2)==IDYES)nt.launch(e.path);
            }else MessageBoxW(hwnd,L"Пока доступен запуск файлов EXE.",L"Файлы",MB_ICONINFORMATION);
            return;
        }
        if(page!=Page::files)return;
        if(id==1){model.directory=model.directory==model.directory.root_path()?fs::path{}:model.directory.parent_path();refresh();}
        if(id>=10 && id<=14){
            auto& d=model.directory;
            if(id==10)d.clear();
            if(id==11)d=known(FOLDERID_Desktop);
            if(id==12)d=known(FOLDERID_Downloads);
            if(id==13)d=known(FOLDERID_Documents);
            if(id==14)d=known(FOLDERID_Pictures);
            refresh();
        }
        if(id==15){
            SHQUERYRBINFO info{sizeof(info)};
            auto msg=SUCCEEDED(SHQueryRecycleBinW(nullptr,&info))?
                L"Объектов в корзине: "+std::to_wstring(info.i64NumItems)+L"\nЗанято: "+std::to_wstring(info.i64Size>>20)+L" МиБ":wstring(L"Корзина недоступна");
            MessageBoxW(hwnd,msg.c_str(),L"Сведения о корзине",MB_OK);
        }
        if(id>=3&&id<=5){
            std::error_code ec;bool ok=false;
            if(id==3)ok=Clipboard::createFolder(model.directory,ec);
            if(id==4)ok=selected>=0 && selected<int(model.rows.size()) && clip.select(model.rows[selected]);
            if(id==5){
                if(!clip.file.empty() && MessageBoxW(hwnd,clip.file.c_str(),L"Копировать без замены?",MB_YESNO|MB_DEFBUTTON2)!=IDYES)return;
                ok=clip.copyTo(model.directory,ec);
            }
            if(!ok)MessageBoxW(hwnd,L"Выберите файл и доступную папку. Существующие файлы не заменяются.",L"Файлы",MB_ICONINFORMATION);
            else if(id!=4)refresh();
        }
    }
    static LRESULT CALLBACK dispatch(HWND h,UINT m,WPARAM k,LPARAM d){
        if(m==WM_NCCREATE){
            auto self=static_cast<ToolWindow*>(reinterpret_cast<CREATESTRUCTW*>(d)->lpCreateParams);
            self->hwnd=h;SetWindowLongPtrW(h,GWLP_USERDATA,LONG_PTR(self));
        }
        auto t=reinterpret_cast<ToolWindow*>(GetWindowLongPtrW(h,GWLP_USERDATA));
        if(!t)return DefWindowProcW(h,m,k,d);
        switch(m){
        case WM_GETMINMAXINFO:reinterpret_cast<MINMAXINFO*>(d)->ptMinTrackSize={580,380};return 0;
        case WM_PAINT:{PAINTSTRUCT ps{};HDC dc=BeginPaint(h,&ps);t->paint(dc,ps.rcPaint);EndPaint(h,&ps);return 0;}
        case WM_ERASEBKGND:return 1;
        case WM_TIMER:
            if(k!=9 || !t->entering)return 0;
            if(auto elapsed=GetTickCount64()-t->started;elapsed>=transitionMs)t->finishEntry();
            else SetLayeredWindowAttributes(h,0,BYTE(255*transition(elapsed)),LWA_ALPHA);
            return 0;
        case WM_ENTERSIZEMOVE:t->finishEntry();return 0;
        case WM_EXITSIZEMOVE:if(t->background)InvalidateRect(h,nullptr,FALSE);return 0;
        case WM_SIZE:break;
        case WM_ACTIVATE:{
            COLORREF border=LOWORD(k)==WA_INACTIVE?RGB(53,61,79):RGB(144,183,240);
            DwmSetWindowAttribute(h,34,&border,sizeof(border));
            return DefWindowProcW(h,m,k,d);
        }
        case WM_MOUSEMOVE:{
            int id=t->hit(LOWORD(d),HIWORD(d));if(t->hover==id)return 0;
            if(LOWORD(d)>=int(t->dpi*(t->page==Page::files?190:0)) && HIWORD(d)>94*t->dpi && t->hover>=100 && id>=100){
                for(int index:{t->hover,id}){
                    int y=int(t->dpi*(94+33*(index-100-t->model.first)));
                    RECT line{0,y-1,32767,y+int(33*t->dpi)+2};InvalidateRect(h,&line,FALSE);
                }
                t->hover=id;return 0;
            }
            t->hover=id;break;
        }
        case WM_LBUTTONUP: t->handle(t->hit(LOWORD(d),HIWORD(d)));break;
        case WM_LBUTTONDBLCLK:t->handle(t->hit(LOWORD(d),HIWORD(d)),true);break;
        case WM_MOUSEWHEEL:t->model.scroll(GET_WHEEL_DELTA_WPARAM(k)>0?-3:3,t->visible);break;
        case WM_SYSKEYDOWN:
            if(k!=VK_F10 && k!=VK_F11)return DefWindowProcW(h,m,k,d);
            [[fallthrough]];
        case WM_KEYDOWN:
            if((k==VK_F1||k==VK_F12) && t->controller){PostMessageW(t->controller,WM_KEYDOWN,k,0);return 0;}
            if(k==VK_F10||k==VK_F11){if(t->controller)PostMessageW(t->controller,arrangement,k,0);return 0;}
            if(k==VK_BACK)t->handle(1);
            else if(k==VK_F5)t->refresh();
            else if(k==VK_RETURN&&t->selected>=0)t->handle(100+t->selected,true);
            else if(k==VK_DOWN||k==VK_UP){
                int n=int(t->model.rows.size());if(!n)return 0;
                t->selected=std::clamp(t->selected+(k==VK_DOWN?1:-1),0,n-1);
                t->model.first=std::clamp(t->model.first,t->selected-t->visible+1,t->selected);
            }
            else if(GetKeyState(VK_CONTROL)<0){
                if(k=='C')t->handle(4);if(k=='V')t->handle(5);if(k=='N'&&GetKeyState(VK_SHIFT)<0)t->handle(3);
            }
            break;
        case WM_NCDESTROY:
            t->finishEntry();t->hwnd=nullptr;std::vector<Entry>().swap(t->model.rows);
            if(t->controller)PostMessageW(t->controller,arrangement,0,0);
            SetWindowLongPtrW(h,GWLP_USERDATA,0);return DefWindowProcW(h,m,k,d);
        default:return DefWindowProcW(h,m,k,d);
        }
        InvalidateRect(h,nullptr,FALSE);return 0;
    }
};
}
