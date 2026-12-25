// Core X Windows PE installer (Stage B). Reads catalog/components.json directly,
// renders the multi-page wizard, verifies install.wim SHA-256, applies the image
// with wimlib, generates Unattend.xml/provision.ps1/selection.json and reboots.
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <objidl.h>
#include <gdiplus.h>
#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <memory>
#include <set>
#include <string>
#include <vector>
using namespace Gdiplus;
using std::wstring;
namespace fs=std::filesystem;
namespace {


// ---------------- basic helpers ----------------

wstring U8(const std::string& s){
    if(s.empty())return L"";
    int n=MultiByteToWideChar(CP_UTF8,0,s.data(),(int)s.size(),nullptr,0);
    if(n<=0)return L"";
    wstring w((size_t)n,L'\0');
    MultiByteToWideChar(CP_UTF8,0,s.data(),(int)s.size(),w.data(),n);
    return w;
}
wstring AnsiW(const std::string& s){
    if(s.empty())return L"";
    int n=MultiByteToWideChar(CP_ACP,0,s.data(),(int)s.size(),nullptr,0);
    if(n<=0)return U8(s);
    wstring w((size_t)n,L'\0');
    MultiByteToWideChar(CP_ACP,0,s.data(),(int)s.size(),w.data(),n);
    return w;
}
std::string W8(const std::wstring& s){
    if(s.empty())return "";
    int n=WideCharToMultiByte(CP_UTF8,0,s.data(),(int)s.size(),nullptr,0,nullptr,nullptr);
    std::string out((size_t)n,'\0');
    WideCharToMultiByte(CP_UTF8,0,s.data(),(int)s.size(),out.data(),n,nullptr,nullptr);
    return out;
}
std::string trimA(std::string s){
    size_t a=0,b=s.size();
    while(a<b && (unsigned char)s[a]<=' ')++a;
    while(b>a && (unsigned char)s[b-1]<=' ')--b;
    return s.substr(a,b-a);
}
wstring trimW(wstring s){
    size_t a=0,b=s.size();
    while(a<b && s[a]<=L' ')++a;
    while(b>a && s[b-1]<=L' ')--b;
    return s.substr(a,b-a);
}
std::string lowerA(std::string s){ for(char& c:s)c=(char)std::tolower((unsigned char)c); return s; }
bool ieqW(const wstring& a,const wstring& b){
    if(a.size()!=b.size())return false;
    for(size_t i=0;i<a.size();++i)if((wchar_t)towlower(a[i])!=(wchar_t)towlower(b[i]))return false;
    return true;
}
wstring xmlEsc(const wstring& s){
    wstring o;
    for(wchar_t c:s){
        switch(c){
        case L'&':o+=L"&amp;";break; case L'<':o+=L"&lt;";break; case L'>':o+=L"&gt;";break;
        case L'"':o+=L"&quot;";break; case L'\'':o+=L"&apos;";break;
        default:o+=c;
        }
    }
    return o;
}
wstring psSingleQuote(const wstring& s){
    wstring o;
    for(wchar_t c:s){ if(c==L'\'')o+=L"''"; else o+=c; }
    return o;
}
std::string readFileBytes(const fs::path& p){
    std::ifstream in(p,std::ios::binary);
    if(!in)return "";
    return std::string((std::istreambuf_iterator<char>(in)),std::istreambuf_iterator<char>());
}
bool writeFileBytes(const fs::path& p,const std::string& data){
    std::ofstream out(p,std::ios::binary|std::ios::trunc);
    if(!out)return false;
    out.write(data.data(),(std::streamsize)data.size());
    return (bool)out;
}
bool writeFileText(const fs::path& p,const wstring& text){ return writeFileBytes(p,W8(text)); }
wstring fmtSize(unsigned long long bytes){
    wchar_t buf[64]; double gb=(double)bytes/(1024.0*1024.0*1024.0);
    swprintf_s(buf,64,L"%.1f ГБ",gb);
    return buf;
}
wstring fmtRam(double v,bool has,const wstring& kind,const wstring& src){
    if(!has)return L"не измерялось";
    wchar_t buf[160];
    double signedV=(kind==L"saving"?-v:v);
    swprintf_s(buf,160,L"%+.1f МБ (%s, %s)",signedV,kind.c_str(),src.c_str());
    return buf;
}

// ---------------- minimal JSON parser ----------------

struct JVal {
    enum Type {NUL,BOOL,NUM,STR,ARR,OBJ} type=NUL;
    bool b=false;
    double num=0;
    std::string str;
    std::vector<JVal> arr;
    std::vector<std::pair<std::string,JVal>> obj;
    const JVal* get(const char* k) const {
        if(type!=OBJ)return nullptr;
        for(const auto& kv:obj) if(kv.first==k)return &kv.second;
        return nullptr;
    }
    std::string s(const char* k,const char* def="") const { const JVal* v=get(k); return (v&&v->type==STR)?v->str:def; }
    bool bl(const char* k,bool def=false) const { const JVal* v=get(k); return (v&&v->type==BOOL)?v->b:def; }
    double n(const char* k,double def=0) const { const JVal* v=get(k); return (v&&v->type==NUM)?v->num:def; }
};
struct JParser {
    const std::string& t; size_t p=0; bool ok=true;
    explicit JParser(const std::string& text):t(text){}
    void ws(){ while(p<t.size()&&(unsigned char)t[p]<=' ')++p; }
    bool eat(char c){ ws(); if(p<t.size()&&t[p]==c){++p;return true;} return false; }
    static void putUtf8(std::string& o,unsigned cp){
        if(cp<=0x7F)o+=(char)cp;
        else if(cp<=0x7FF){o+=(char)(0xC0|(cp>>6));o+=(char)(0x80|(cp&0x3F));}
        else if(cp<=0xFFFF){o+=(char)(0xE0|(cp>>12));o+=(char)(0x80|((cp>>6)&0x3F));o+=(char)(0x80|(cp&0x3F));}
        else{o+=(char)(0xF0|(cp>>18));o+=(char)(0x80|((cp>>12)&0x3F));o+=(char)(0x80|((cp>>6)&0x3F));o+=(char)(0x80|(cp&0x3F));}
    }
    std::string str(){
        std::string o;
        if(p>=t.size()||t[p]!='"'){ok=false;return o;}
        ++p;
        while(p<t.size()){
            char c=t[p++];
            if(c=='"')return o;
            if(c=='\\'){
                if(p>=t.size()){ok=false;return o;}
                char e=t[p++];
                switch(e){
                case '"':o+='"';break; case '\\':o+='\\';break; case '/':o+='/';break;
                case 'b':o+='\b';break; case 'f':o+='\f';break; case 'n':o+='\n';break; case 'r':o+='\r';break; case 't':o+='\t';break;
                case 'u':{
                    auto hex=[&](int n,unsigned& out)->bool{
                        if(p+(size_t)n>t.size())return false;
                        out=0; for(int i=0;i<n;++i){char h=t[p++]; unsigned d;
                            if(h>='0'&&h<='9')d=(unsigned)(h-'0'); else if(h>='a'&&h<='f')d=(unsigned)(h-'a'+10); else if(h>='A'&&h<='F')d=(unsigned)(h-'A'+10); else return false;
                            out=out*16+d;
                        } return true;
                    };
                    unsigned cp=0; if(!hex(4,cp)){ok=false;return o;}
                    if(cp>=0xD800&&cp<=0xDBFF&&p+6<=t.size()&&t[p]=='\\'&&t[p+1]=='u'){
                        size_t save=p; p+=2; unsigned lo=0; if(hex(4,lo)&&lo>=0xDC00&&lo<=0xDFFF)cp=0x10000+((cp-0xD800)<<10)+(lo-0xDC00); else p=save;
                    }
                    putUtf8(o,cp); break;
                }
                default:o+=e;break;
                }
            } else o+=c;
        }
        ok=false;return o;
    }
    JVal value(int depth=0){
        JVal v; if(depth>64){ok=false;return v;}
        ws(); if(p>=t.size()){ok=false;return v;}
        char c=t[p];
        if(c=='"'){v.type=JVal::STR;v.str=str();return v;}
        if(c=='{'){
            v.type=JVal::OBJ; ++p; ws();
            if(p<t.size()&&t[p]=='}'){++p;return v;}
            while(ok){
                ws(); if(p>=t.size()||t[p]!='"'){ok=false;break;}
                std::string k=str(); if(!ok)break;
                if(!eat(':')){ok=false;break;}
                JVal val=value(depth+1); if(!ok)break;
                v.obj.push_back({k,std::move(val)});
                ws(); if(p<t.size()&&t[p]==','){++p;continue;}
                if(p<t.size()&&t[p]=='}'){++p;return v;}
                ok=false;break;
            }
            return v;
        }
        if(c=='['){
            v.type=JVal::ARR; ++p; ws();
            if(p<t.size()&&t[p]==']'){++p;return v;}
            while(ok){
                JVal val=value(depth+1); if(!ok)break;
                v.arr.push_back(std::move(val));
                ws(); if(p<t.size()&&t[p]==','){++p;continue;}
                if(p<t.size()&&t[p]==']'){++p;return v;}
                ok=false;break;
            }
            return v;
        }
        if(t.compare(p,4,"null")==0){p+=4;v.type=JVal::NUL;return v;}
        if(t.compare(p,4,"true")==0){p+=4;v.type=JVal::BOOL;v.b=true;return v;}
        if(t.compare(p,5,"false")==0){p+=5;v.type=JVal::BOOL;v.b=false;return v;}
        {
            size_t start=p; char* end=nullptr;
            std::string num=t.substr(p,64);
            v.num=std::strtod(num.c_str(),&end);
            if(end==num.c_str()){ok=false;return v;}
            p+= (size_t)(end-num.c_str());
            v.type=JVal::NUM; return v;
        }
    }
};
JVal parseJson(const std::string& text,bool& ok){
    std::string t=text;
    if(t.size()>=3&&(unsigned char)t[0]==0xEF&&(unsigned char)t[1]==0xBB&&(unsigned char)t[2]==0xBF)t.erase(0,3);
    JParser p(t); JVal v=p.value(); ok=p.ok; return v;
}

// ---------------- catalog model ----------------

struct Module {
    wstring id,name,description,kind,category,phase,restoreSource,group;
    int tier=0; bool isDefault=false,reversible=false,isShell=false;
    std::vector<wstring> reqs,conflicts;
    bool hasRam=false; double ramValue=0; wstring ramKind,ramSource,ramNote;
};
struct Profile {
    wstring id,name,description,shellMode;
    std::vector<wstring> keep;
    bool isDefault=false;
};
struct ShellOption { wstring id,module,name; };
struct Catalog {
    wstring schema,version,base;
    std::wstring shellGroup,defaultShell;
    std::vector<Profile> profiles;
    std::vector<ShellOption> shells;
    std::vector<Module> modules;
    int findModule(const wstring& id) const { for(size_t i=0;i<modules.size();++i)if(modules[i].id==id)return (int)i; return -1; }
    int findShell(const wstring& id) const { for(size_t i=0;i<shells.size();++i)if(shells[i].id==id)return (int)i; return -1; }
    int findProfile(const wstring& id) const { for(size_t i=0;i<profiles.size();++i)if(profiles[i].id==id)return (int)i; return -1; }
    int defaultProfile() const { for(size_t i=0;i<profiles.size();++i)if(profiles[i].isDefault)return (int)i; return 0; }
    bool shellModule(const wstring& id) const { int m=findModule(id); return m>=0&&modules[m].isShell; }
    wstring shellName(const wstring& id) const { for(auto& s:shells)if(s.id==id)return s.name; return id; }
};
Catalog g_cat;
bool catalogLoaded=false;
std::wstring catalogError;
std::wstring catalogPathUsed;

std::vector<wstring> strArray(const JVal* v){
    std::vector<wstring> out;
    if(v&&v->type==JVal::ARR)for(auto& x:v->arr)if(x.type==JVal::STR)out.push_back(U8(x.str));
    return out;
}
bool LoadCatalog(const fs::path& path,std::wstring& err){
    std::string text=readFileBytes(path);
    if(text.empty()){err=L"Каталог не найден или пуст: "+path.wstring();return false;}
    bool ok=false; JVal root=parseJson(text,ok);
    if(!ok||root.type!=JVal::OBJ){err=L"Ошибка разбора JSON каталога: "+path.wstring();return false;}
    Catalog c;
    c.schema=U8(root.s("schema")); c.version=U8(root.s("catalogVersion")); c.base=U8(root.s("base"));
    const JVal* sm=root.get("shellModes");
    if(!sm||sm->type!=JVal::OBJ){err=L"В каталоге нет shellModes";return false;}
    c.shellGroup=U8(sm->s("group")); c.defaultShell=U8(sm->s("default"));
    if(const JVal* opts=sm->get("options"); opts&&opts->type==JVal::ARR){
        for(auto& o:opts->arr){
            if(o.type!=JVal::OBJ)continue;
            ShellOption so; so.id=U8(o.s("id")); so.module=U8(o.s("module")); so.name=U8(o.s("name"));
            if(!so.id.empty()&&!so.module.empty())c.shells.push_back(so);
        }
    }
    if(c.shells.empty()){err=L"В каталоге нет режимов оболочки";return false;}
    const JVal* profs=root.get("profiles");
    if(!profs||profs->type!=JVal::ARR||profs->arr.empty()){err=L"В каталоге нет профилей";return false;}
    for(auto& p:profs->arr){
        if(p.type!=JVal::OBJ)continue;
        Profile pr; pr.id=U8(p.s("id")); pr.name=U8(p.s("name")); pr.description=U8(p.s("description")); pr.shellMode=U8(p.s("shellMode"));
        pr.keep=strArray(p.get("keep")); pr.isDefault=p.bl("default",false);
        if(!pr.id.empty())c.profiles.push_back(pr);
    }
    const JVal* mods=root.get("modules");
    if(!mods||mods->type!=JVal::ARR||mods->arr.empty()){err=L"В каталоге нет модулей";return false;}
    for(auto& m:mods->arr){
        if(m.type!=JVal::OBJ)continue;
        Module md;
        md.id=U8(m.s("id")); md.name=U8(m.s("name")); md.description=U8(m.s("description"));
        md.kind=U8(m.s("kind")); md.category=U8(m.s("category")); md.phase=U8(m.s("phase"));
        md.restoreSource=U8(m.s("restoreSource")); md.group=U8(m.s("group"));
        md.tier=(int)m.n("tier",0); md.isDefault=m.bl("default",false); md.reversible=m.bl("reversible",false);
        md.reqs=strArray(m.get("requires")); md.conflicts=strArray(m.get("conflicts"));
        if(const JVal* ram=m.get("ramCostMb"); ram&&ram->type==JVal::OBJ){
            const JVal* rv=ram->get("value"); md.hasRam=(rv&&rv->type==JVal::NUM); md.ramValue=md.hasRam?rv->num:0;
            md.ramKind=U8(ram->s("kind","cost")); md.ramSource=U8(ram->s("source","")); md.ramNote=U8(ram->s("note",""));
        }
        if(!md.id.empty())c.modules.push_back(md);
    }
    for(auto& so:c.shells){ int i=c.findModule(so.module); if(i>=0)c.modules[i].isShell=true; }
    for(auto& md:c.modules){ if(!c.shellGroup.empty()&&md.group==c.shellGroup)md.isShell=true; }
    if(c.findShell(c.defaultShell)<0&&!c.shells.empty())c.defaultShell=c.shells[0].id;
    g_cat=std::move(c); catalogLoaded=true; return true;
}

// ---------------- UI / installer state ----------------
struct DiskInfo { int number=0; unsigned long long bytes=0; };
std::vector<DiskInfo> disks;
std::vector<int> excludedDisks;
struct WimInfo { int index=1; wstring name; };
std::vector<WimInfo> wimIndexes;
bool live=false,russian=true,installing=false,failed=false;
bool previewMode=false;
int percent=-1;
int page=0;
HWND g_window=nullptr;
wstring status;
wstring startupError;
std::vector<wstring> logLines;
std::wstring mediaRoot;
std::wstring expectedHash;
std::wstring mediaWim;
fs::path base;

// page state
int langChoice=0; // 0 RU+EN, 1 EN
int tzChoice=0;   // 0 Russian Standard Time, 1 Belarus Standard Time, 2 UTC
wstring computerName=L"COREX";
int profileIdx=0,shellIdx=0;
bool customMode=false,keepAll=false;
std::set<wstring> customKeep;
std::set<wstring> enabledSet;
wstring resolveError;
std::vector<int> uiModules; // indices into g_cat.modules (non-shell)
int focusModule=0,hoverModule=-1;
int selDisk=0,wimSel=0;
wstring username,password,password2,driverPath,productKey;
bool autoLogon=true;
wstring pageError;
int activeField=-1;
bool confirmClean=false;
int confirmFocus=0; // 0 cancel, 1 confirm
bool accountErrorFlag=false,diskErrorFlag=false;
std::vector<wstring> provisionLog;

static const wchar_t* TZ_NAMES[3]={L"Russian Standard Time",L"Belarus Standard Time",L"UTC"};
static const wchar_t* TZ_LABELS[3]={L"Москва (UTC+3)",L"Минск (UTC+3)",L"UTC"};

int shellIndexOf(const wstring& id){ return g_cat.findShell(id); }
wstring shellId(){ if(g_cat.shells.empty())return L""; if(shellIdx<0||shellIdx>=(int)g_cat.shells.size())shellIdx=0; return g_cat.shells[shellIdx].id; }
int customProfileIndex(){ int i=g_cat.findProfile(L"custom"); return i>=0?i:std::min((int)g_cat.profiles.size()-1,0); }

bool RequiredByAny(const wstring& id,const std::set<wstring>& enabled,const wstring& skip=L""){
    for(const auto& e:enabled){
        if(e==skip||e==id)continue;
        int mi=g_cat.findModule(e); if(mi<0)continue;
        for(auto& r:g_cat.modules[mi].reqs)if(r==id)return true;
    }
    return false;
}
bool ResolveSelection(const std::set<wstring>& explicitKeep,const wstring& shell,bool includeDefaults,std::set<wstring>& out,wstring& err){
    out.clear(); err.clear();
    int si=g_cat.findShell(shell);
    if(si<0){err=L"Неизвестный режим оболочки: "+shell;return false;}
    wstring shellModule=g_cat.shells[si].module;
    if(includeDefaults){
        for(auto& m:g_cat.modules)if(m.isDefault&&!m.isShell)out.insert(m.id);
    }
    for(auto& k:explicitKeep){ if(g_cat.findModule(k)<0){err=L"Неизвестный модуль в выборе: "+k;return false;} out.insert(k); }
    out.insert(shellModule);
    bool changed=true;
    while(changed){
        changed=false;
        std::vector<wstring> add;
        for(auto& id:out){
            int mi=g_cat.findModule(id); if(mi<0)continue;
            for(auto& r:g_cat.modules[mi].reqs)if(!out.count(r))add.push_back(r);
        }
        for(auto& r:add){ if(g_cat.findModule(r)<0){err=L"requires ссылается на неизвестный модуль: "+r;return false;} if(!out.count(r)){out.insert(r);changed=true;} }
    }
    std::set<wstring> explicitSet=explicitKeep; explicitSet.insert(shellModule);
    auto droppable=[&](const wstring& id)->bool{
        int mi=g_cat.findModule(id); if(mi<0)return false;
        const Module& m=g_cat.modules[mi];
        return !explicitSet.count(id)&&m.kind==L"optimization"&&m.isDefault&&!RequiredByAny(id,out);
    };
    for(;;){
        wstring drop; wstring conflictA,conflictB;
        for(auto& a:out){
            int ai=g_cat.findModule(a); if(ai<0)continue;
            for(auto& b:g_cat.modules[ai].conflicts){
                if(!out.count(b))continue;
                if(droppable(b)){drop=b;break;}
                if(droppable(a)){drop=a;break;}
                conflictA=a;conflictB=b;break;
            }
            if(!drop.empty()||!(conflictA.empty()&&conflictB.empty()))break;
        }
        if(!conflictA.empty()||!conflictB.empty()){
            auto nm=[&](const wstring& id){ int mi=g_cat.findModule(id); return mi>=0?g_cat.modules[mi].name:id; };
            err=L"Конфликт модулей: "+nm(conflictA)+L" ↔ "+nm(conflictB);return false;
        }
        if(!drop.empty()){out.erase(drop);continue;}
        break;
    }
    return true;
}
void RecomputeSelection(){
    resolveError.clear();
    if(!catalogLoaded)return;
    if(keepAll){
        std::set<wstring> comps;
        for(auto& m:g_cat.modules)if(m.kind==L"component"&&!m.isShell)comps.insert(m.id);
        ResolveSelection(comps,shellId(),true,enabledSet,resolveError);
    } else if(customMode){
        ResolveSelection(customKeep,shellId(),false,enabledSet,resolveError);
    } else {
        if(profileIdx<0||profileIdx>=(int)g_cat.profiles.size())profileIdx=g_cat.defaultProfile();
        std::set<wstring> keep;
        for(auto& k:g_cat.profiles[profileIdx].keep)keep.insert(k);
        ResolveSelection(keep,shellId(),true,enabledSet,resolveError);
    }
}
void EnsureCustomMode(){
    if(customMode&&!keepAll)return;
    std::set<wstring> k;
    for(auto& id:enabledSet){ int mi=g_cat.findModule(id); if(mi>=0&&!g_cat.modules[mi].isShell)k.insert(id); }
    customKeep=k; customMode=true; keepAll=false; profileIdx=customProfileIndex();
}
void ApplyProfileChoice(int i){
    if(!catalogLoaded)return;
    if(i<0||i>=(int)g_cat.profiles.size())return;
    keepAll=false; profileIdx=i;
    if(g_cat.profiles[i].id==L"custom"){
        customMode=true; customKeep.clear();
        int d=shellIndexOf(g_cat.profiles[i].shellMode); if(d>=0)shellIdx=d;
        // custom starts from defaults + shell
        for(auto& m:g_cat.modules)if(m.isDefault&&!m.isShell)customKeep.insert(m.id);
    } else {
        customMode=false;
        int d=shellIndexOf(g_cat.profiles[i].shellMode); if(d>=0)shellIdx=d;
    }
    resolveError.clear(); RecomputeSelection();
}
void ApplyKeepAllChoice(){
    if(!catalogLoaded)return;
    keepAll=true; customMode=false; resolveError.clear(); RecomputeSelection();
}
void ApplyShellChoice(int idx){
    if(idx<0||idx>=(int)g_cat.shells.size())return;
    shellIdx=idx; resolveError.clear(); RecomputeSelection();
}
void ToggleModuleByUiIndex(int ui){
    if(ui<0||ui>=(int)uiModules.size())return;
    int mi=uiModules[ui];
    if(mi<0||mi>=(int)g_cat.modules.size())return;
    const Module& mod=g_cat.modules[mi];
    if(mod.isShell)return;
    std::set<wstring> beforeKeep=customKeep; bool beforeCustom=customMode,beforeKeepAll=keepAll; int beforeProfile=profileIdx; int beforeShell=shellIdx; std::set<wstring> beforeEnabled=enabledSet;
    EnsureCustomMode();
    std::set<wstring> trial=customKeep;
    bool wasOn=beforeEnabled.count(mod.id)>0;
    if(wasOn){
        // dependents must be removed first
        for(const auto& id:trial){
            if(id==mod.id)continue;
            int oi=g_cat.findModule(id); if(oi<0)continue;
            for(auto& r:g_cat.modules[oi].reqs){
                if(r==mod.id){ pageError=L"«"+mod.name+L"» требуется модулем «"+g_cat.modules[oi].name+L"»"; customKeep=beforeKeep; customMode=beforeCustom; keepAll=beforeKeepAll; profileIdx=beforeProfile; shellIdx=beforeShell; enabledSet=beforeEnabled; return; }
            }
        }
        trial.erase(mod.id);
    } else {
        trial.insert(mod.id);
        // requires closure
        bool changed=true;
        while(changed){
            changed=false;
            std::vector<wstring> add;
            for(auto& id:trial){ int xi=g_cat.findModule(id); if(xi<0)continue; for(auto& r:g_cat.modules[xi].reqs)if(!trial.count(r))add.push_back(r); }
            for(auto& r:add){ if(g_cat.findModule(r)<0){pageError=L"requires неизвестен: "+r; customKeep=beforeKeep; customMode=beforeCustom; keepAll=beforeKeepAll; profileIdx=beforeProfile; shellIdx=beforeShell; enabledSet=beforeEnabled; return;} if(!trial.count(r)){trial.insert(r);changed=true;} }
        }
        // conflict resolution: default optimizations are droppable unless they are the toggled module
        auto droppable=[&](const wstring& id)->bool{
            int xi=g_cat.findModule(id); if(xi<0)return false;
            const Module& m=g_cat.modules[xi];
            if(id==mod.id)return false;
            return m.kind==L"optimization"&&m.isDefault&&!RequiredByAny(id,trial);
        };
        for(;;){
            wstring drop,confA,confB;
            for(auto& a:trial){
                int ai=g_cat.findModule(a); if(ai<0)continue;
                for(auto& b:g_cat.modules[ai].conflicts){
                    if(!trial.count(b))continue;
                    if(droppable(b)){drop=b;break;}
                    if(droppable(a)){drop=a;break;}
                    confA=a;confB=b;break;
                }
                if(!drop.empty()||!(confA.empty()&&confB.empty()))break;
            }
            if(!confA.empty()||!confB.empty()){
                auto nm=[&](const wstring& id){ int xi=g_cat.findModule(id); return xi>=0?g_cat.modules[xi].name:id; };
                pageError=L"Конфликт: «"+nm(confA)+L"» ↔ «"+nm(confB)+L"»";
                customKeep=beforeKeep; customMode=beforeCustom; keepAll=beforeKeepAll; profileIdx=beforeProfile; shellIdx=beforeShell; enabledSet=beforeEnabled; return;
            }
            if(!drop.empty()){trial.erase(drop);continue;}
            break;
        }
    }
    customKeep=trial; RecomputeSelection();
    if(!resolveError.empty()){
        pageError=resolveError;
        customKeep=beforeKeep; customMode=beforeCustom; keepAll=beforeKeepAll; profileIdx=beforeProfile; shellIdx=beforeShell; enabledSet=beforeEnabled;
    }
}
void BuildUiModules(){
    uiModules.clear();
    for(size_t i=0;i<g_cat.modules.size();++i)if(!g_cat.modules[i].isShell)uiModules.push_back((int)i);
    if(uiModules.empty())focusModule=0; else focusModule=std::clamp(focusModule,0,(int)uiModules.size()-1);
}
wstring restoreLabel(const wstring& src){
    if(src==L"baseline")return L"baseline (исходные значения)";
    if(src==L"vault")return L"vault.wim (образ)";
    if(src==L"feature")return L"DISM feature (WinSxS)";
    if(src==L"quarantine")return L"карантин";
    return src.empty()?L"—":src;
}
wstring listNames(const std::vector<wstring>& ids,const wchar_t* empty=L"—"){
    if(ids.empty())return empty;
    wstring o; for(size_t i=0;i<ids.size();++i){ if(i)o+=L", "; o+=ids[i]; } return o;
}
wstring moduleDisplayName(const wstring& id){ int i=g_cat.findModule(id); return i>=0?g_cat.modules[i].name:id; }

// validation helpers
bool ValidComputerName(wstring s,wstring& err){
    if(s.empty()||s.size()>15){err=L"Имя ПК: 1–15 символов.";return false;}
    bool allDigits=true,hasAlpha=false;
    for(wchar_t c:s){
        if((c>=L'A'&&c<=L'Z')||(c>=L'a'&&c<=L'z')){hasAlpha=true;allDigits=false;}
        else if(c>='0'&&c<='9'){}
        else if(c=='-'){}
        else {err=L"Имя ПК: только латиница, цифры и дефис.";return false;}
    }
    if(!hasAlpha||allDigits){err=L"Имя ПК не может состоять только из цифр.";return false;}
    return true;
}
bool ValidUserName(wstring s,wstring& err){
    if(s.empty()||s.size()>20){err=L"Имя пользователя: 1–20 символов.";return false;}
    for(size_t i=0;i<s.size();++i){
        wchar_t c=s[i];
        bool ok=(c>='A'&&c<='Z')||(c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='.'||c=='_'||c=='-';
        if(i==0)ok=(c>='A'&&c<='Z')||(c>='a'&&c<='z');
        if(!ok){err=L"Имя пользователя: латиница/цифры/._- и начинается с буквы.";return false;}
    }
    std::string low=lowerA(W8(s));
    if(low=="administrator"||low=="system"||low=="localsystem"||low=="defaultaccount"||low=="guest"||low=="wdagutilityaccount"){err=L"Это имя зарезервировано Windows.";return false;}
    return true;
}
bool ValidPassword(wstring s,wstring& err){
    if(s.empty()){err=L"Пароль не может быть пустым.";return false;}
    if(s.size()>64){err=L"Пароль слишком длинный (до 64 символов).";return false;}
    for(wchar_t c:s)if(c<32||c>126){err=L"Пароль: только печатные ASCII-символы.";return false;}
    return true;
}
bool ValidateAccountFields(wstring& err){
    if(!ValidUserName(username,err))return false;
    if(!ValidPassword(password,err))return false;
    if(password!=password2){err=L"Пароль и подтверждение не совпадают.";return false;}
    return true;
}
wstring canonicalProductKey(const wstring& raw){
    wstring s; for(wchar_t c:raw){ if(c=='-'||c==' ')continue; if(c>='a'&&c<='z')c=(wchar_t)(c-'a'+'A'); s+=c; }
    if(s.empty())return L"";
    if(s.size()!=25)return L"";
    for(wchar_t c:s)if(!((c>='A'&&c<='Z')||(c>='0'&&c<='9')))return L"";
    wstring out;
    for(size_t i=0;i<25;++i){ if(i&&i%5==0)out+='-'; out+=s[i]; }
    return out;
}
bool ValidateProductKeyField(wstring& err){
    if(trimW(productKey).empty())return true;
    wstring k=canonicalProductKey(productKey);
    if(k.empty()){err=L"Ключ продукта: формат XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.";return false;}
    return true;
}
bool HasInfFiles(const fs::path& dir){
    std::error_code ec;
    if(!fs::exists(dir,ec)||!fs::is_directory(dir,ec))return false;
    for(auto it=fs::recursive_directory_iterator(dir,fs::directory_options::skip_permission_denied,ec);it!=fs::recursive_directory_iterator();it.increment(ec)){
        if(ec){ec.clear();continue;}
        if(it->is_regular_file(ec)&&ieqW(it->path().extension().wstring(),L".inf"))return true;
    }
    return false;
}
bool ValidateDiskPage(wstring& err){
    if(disks.empty()){err=L"Нет подходящего диска для установки.";return false;}
    if(selDisk<0||selDisk>=(int)disks.size()){err=L"Диск не выбран.";return false;}
    if(!ValidateProductKeyField(err))return false;
    if(live){
        if(expectedHash.empty()){err=L"Не найден эталон SHA-256 install.wim (expected-wim.sha256).";return false;}
        if(mediaWim.empty()||!fs::exists(mediaWim)){err=L"install.wim не найден на установочном носителе.";return false;}
        wstring dp=trimW(driverPath);
        if(!dp.empty()){
            fs::path p(dp);
            if(!fs::exists(p)||!fs::is_directory(p)){err=L"Папка драйверов не найдена: "+dp;return false;}
            if(!HasInfFiles(p)){err=L"В папке драйверов нет .inf-файлов: "+dp;return false;}
        }
        if(wimIndexes.empty()){err=L"Не удалось определить индексы install.wim.";return false;}
        if(wimSel<0||wimSel>=(int)wimIndexes.size()){err=L"Индекс WIM не выбран.";return false;}
    }
    return true;
}

// ---------------- log / process helpers ----------------

void RequestRepaint(){ if(g_window){InvalidateRect(g_window,nullptr,FALSE);UpdateWindow(g_window);} }
bool logToTargetReady(){
    static int cached=-1;
    if(cached==-1){ wchar_t win[MAX_PATH]{}; UINT n=GetWindowsDirectoryW(win,MAX_PATH); cached=(n>2&&win[0]=='C')?1:0; }
    return cached==1;
}
void LogLine(const wstring& text){
    SYSTEMTIME t{};GetLocalTime(&t);
    wchar_t stamp[64];swprintf_s(stamp,64,L"%04u-%02u-%02u %02u:%02u:%02u ",t.wYear,t.wMonth,t.wDay,t.wHour,t.wMinute,t.wSecond);
    wstring line=wstring(stamp)+text;
    std::string utf8=W8(line)+"\r\n";
    { std::ofstream f((base/L"install.log").string(),std::ios::app|std::ios::binary); f<<utf8; }
    if(fs::exists(L"C:\\Windows")){ std::ofstream f("C:\\install.log",std::ios::app|std::ios::binary); f<<utf8; }
    logLines.push_back(line);
    if(logLines.size()>200)logLines.erase(logLines.begin(),logLines.begin()+100);
    if(installing)RequestRepaint();
}
DWORD RunWait(const wstring& command,std::string* output=nullptr){
    STARTUPINFOW si{};si.cb=sizeof(si);PROCESS_INFORMATION pi{};
    wstring cmd=command;
    HANDLE rd=nullptr,wr=nullptr;
    if(output){
        SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};
        if(!CreatePipe(&rd,&wr,&sa,0)){rd=wr=nullptr;}
        else {SetHandleInformation(rd,HANDLE_FLAG_INHERIT,0);si.dwFlags=STARTF_USESTDHANDLES;si.hStdOutput=wr;si.hStdError=wr;}
    }
    if(!CreateProcessW(nullptr,cmd.data(),nullptr,nullptr,output?TRUE:FALSE,CREATE_NO_WINDOW,nullptr,nullptr,&si,&pi)){
        if(wr)CloseHandle(wr); if(rd)CloseHandle(rd); return 0xFFFFFFFF;
    }
    if(wr)CloseHandle(wr);
    if(rd&&output){
        char buf[4096];DWORD got=0;std::string all;
        while(ReadFile(rd,buf,sizeof(buf),&got,nullptr)&&got>0){all.append(buf,got);if(all.size()>65536)all.erase(0,all.size()-65536);}
        *output=all;
    }
    if(rd)CloseHandle(rd);
    WaitForSingleObject(pi.hProcess,INFINITE);
    DWORD code=0xFFFFFFFF;GetExitCodeProcess(pi.hProcess,&code);
    CloseHandle(pi.hThread);CloseHandle(pi.hProcess);
    return code;
}
DWORD RunCapture(const wstring& command,std::string& output){ return RunWait(command,&output); }
void Fail(HWND window,const wstring& message){
    failed=true;installing=false;status=message;LogLine(L"FAILED: "+message);
    if(window){InvalidateRect(window,nullptr,FALSE);UpdateWindow(window);}
}

// ---------------- hashing ----------------

struct Sha256Ctx {
    uint32_t h[8]; unsigned char buf[64]; uint64_t total; size_t used;
    Sha256Ctx(){ h[0]=0x6a09e667;h[1]=0xbb67ae85;h[2]=0x3c6ef372;h[3]=0xa54ff53a;h[4]=0x510e527f;h[5]=0x9b05688c;h[6]=0x1f83d9ab;h[7]=0x5be0cd19; total=0; used=0; }
    static uint32_t rotr(uint32_t x,unsigned n){ return (x>>n)|(x<<(32-n)); }
    void block(const unsigned char* p){
        static const uint32_t K[64]={
            0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
            0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
            0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
            0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
            0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
            0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
            0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
            0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2 };
        uint32_t w[64];
        for(int i=0;i<16;++i)w[i]=((uint32_t)p[i*4]<<24)|((uint32_t)p[i*4+1]<<16)|((uint32_t)p[i*4+2]<<8)|p[i*4+3];
        for(int i=16;i<64;++i){
            uint32_t s0=rotr(w[i-15],7)^rotr(w[i-15],18)^(w[i-15]>>3);
            uint32_t s1=rotr(w[i-2],17)^rotr(w[i-2],19)^(w[i-2]>>10);
            w[i]=w[i-16]+s0+w[i-7]+s1;
        }
        uint32_t a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],hh=h[7];
        for(int i=0;i<64;++i){
            uint32_t S1=rotr(e,6)^rotr(e,11)^rotr(e,25);
            uint32_t ch=(e&f)^((~e)&g);
            uint32_t t1=hh+S1+ch+K[i]+w[i];
            uint32_t S0=rotr(a,2)^rotr(a,13)^rotr(a,22);
            uint32_t maj=(a&b)^(a&c)^(b&c);
            uint32_t t2=S0+maj;
            hh=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2;
        }
        h[0]+=a;h[1]+=b;h[2]+=c;h[3]+=d;h[4]+=e;h[5]+=f;h[6]+=g;h[7]+=hh;
    }
    void update(const unsigned char* p,size_t n){
        total+=n;
        while(n){
            size_t k=std::min(n,(size_t)(64-used));
            std::memcpy(buf+used,p,k); used+=k; p+=k; n-=k;
            if(used==64){ block(buf); used=0; }
        }
    }
    void final(unsigned char out[32]){
        uint64_t bits=total*8;
        unsigned char pad[72]; size_t padLen=(used<56)?(56-used):(120-used);
        std::memset(pad,0,sizeof(pad)); pad[0]=0x80;
        update(pad,padLen);
        unsigned char lenb[8]; for(int i=0;i<8;++i)lenb[i]=(unsigned char)(bits>>(56-8*i));
        update(lenb,8);
        for(int i=0;i<8;++i){ out[i*4]=(unsigned char)(h[i]>>24); out[i*4+1]=(unsigned char)(h[i]>>16); out[i*4+2]=(unsigned char)(h[i]>>8); out[i*4+3]=(unsigned char)h[i]; }
    }
};
bool Sha256File(const wstring& path,std::string& hex,const std::function<void(int)>& progress){
    hex.clear();
    HANDLE h=CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_FLAG_SEQUENTIAL_SCAN,nullptr);
    if(h==INVALID_HANDLE_VALUE)return false;
    LARGE_INTEGER size{};GetFileSizeEx(h,&size);
    Sha256Ctx ctx; std::vector<unsigned char> buf(1024*1024); unsigned long long done=0; bool ok=true;
    for(;;){
        DWORD got=0;if(!ReadFile(h,buf.data(),(DWORD)buf.size(),&got,nullptr)){ok=false;break;}
        if(got==0)break;
        ctx.update(buf.data(),got);
        done+=got;
        if(progress){
            int pct=size.QuadPart>0?(int)((done*100ull)/(unsigned long long)size.QuadPart):0;
            progress(std::clamp(pct,0,100));
        }
    }
    CloseHandle(h);
    if(!ok)return false;
    unsigned char digest[32]; ctx.final(digest);
    static const char* hx="0123456789abcdef";
    for(int i=0;i<32;++i){hex+=hx[digest[i]>>4];hex+=hx[digest[i]&15];}
    return true;
}
void ApplyOfflineTweaks(){
    {
        const wchar_t* hosts=L"C:\\Windows\\System32\\drivers\\etc\\hosts";
        std::string text=readFileBytes(hosts);
        if(text.find("sdx.microsoft.com")==std::string::npos){
            std::ofstream out(hosts,std::ios::app|std::ios::binary);
            out<<"\r\n127.0.0.1 sdx.microsoft.com\r\n";
        }
    }
    if(RunWait(L"reg.exe load HKLM\\CXSOFT C:\\Windows\\System32\\config\\SOFTWARE")==0){
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows\\CurrentVersion\\OOBE\" /v SkipMachineOOBE /t REG_DWORD /d 1 /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows\\CurrentVersion\\OOBE\" /v SkipUserOOBE /t REG_DWORD /d 1 /f");
        RunWait(L"reg.exe add \"HKLM\\CXSOFT\\Microsoft\\Windows\\CurrentVersion\\OOBE\" /v UnattendCreatedUser /t REG_DWORD /d 1 /f");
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

// ---------------- discovery ----------------
bool GetDiskNumberForDrive(wchar_t drive,DWORD& number){
    wchar_t mp[4]={drive,L':',L'\\',0};
    wchar_t vol[MAX_PATH]{};
    if(!GetVolumeNameForVolumeMountPointW(mp,vol,MAX_PATH))return false;
    wstring path=vol;
    while(!path.empty()&&path.back()==L'\\')path.pop_back();
    HANDLE h=CreateFileW(path.c_str(),0,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,0,nullptr);
    if(h==INVALID_HANDLE_VALUE)return false;
    STORAGE_DEVICE_NUMBER sdn{};DWORD bytes=0;
    bool ok=DeviceIoControl(h,IOCTL_STORAGE_GET_DEVICE_NUMBER,nullptr,0,&sdn,sizeof(sdn),&bytes,nullptr)!=0;
    CloseHandle(h);
    if(!ok||bytes<sizeof(sdn))return false;
    number=sdn.DeviceNumber;
    return true;
}
void DiscoverDisks(bool isLive){
    disks.clear();excludedDisks.clear();
    if(!isLive){
        disks.push_back({0,40ull<<30});
        disks.push_back({2,60ull<<30});
        excludedDisks.push_back(1);
        selDisk=0;return;
    }
    std::set<int> mediaDisks;
    for(wchar_t d=L'D';d<=L'Z';++d){
        wstring drive=wstring(1,d)+L":";
        std::error_code fec;
        bool hasWim=fs::exists(drive+L"\\sources\\install.wim",fec);
        if(!hasWim||fec)continue;
        if(GetDriveTypeW((drive+L"\\").c_str())==DRIVE_CDROM)continue;
        DWORD dn=0; if(GetDiskNumberForDrive(d,dn))mediaDisks.insert((int)dn);
    }
    for(int i=0;i<16;++i){
        wchar_t path[64];swprintf_s(path,64,L"\\\\.\\PhysicalDrive%d",i);
        HANDLE h=CreateFileW(path,GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,0,nullptr);
        if(h==INVALID_HANDLE_VALUE)continue;
        unsigned long long bytes=0;GET_LENGTH_INFORMATION len{};DWORD got=0;
        if(DeviceIoControl(h,IOCTL_DISK_GET_LENGTH_INFO,nullptr,0,&len,sizeof(len),&got,nullptr)&&len.Length.QuadPart>0)bytes=(unsigned long long)len.Length.QuadPart;
        else {DISK_GEOMETRY_EX geo{};DWORD g2=0;if(DeviceIoControl(h,IOCTL_DISK_GET_DRIVE_GEOMETRY_EX,nullptr,0,&geo,sizeof(geo),&g2,nullptr)&&geo.DiskSize.QuadPart>0)bytes=(unsigned long long)geo.DiskSize.QuadPart;}
        CloseHandle(h);
        if(bytes==0)continue;
        if(mediaDisks.count(i)){excludedDisks.push_back(i);continue;}
        disks.push_back({i,bytes});
    }
    selDisk=0;
}
void ParseWimIndexes(bool isLive){
    wimIndexes.clear();
    if(!isLive){
        wimIndexes.push_back({1,L"Windows 11 Enterprise LTSC 2024 Evaluation"});
        wimIndexes.push_back({2,L"Windows 11 Enterprise N LTSC Evaluation"});
        wimSel=0;return;
    }
    std::string out;
    wstring exe=(base/L"wimlib-imagex.exe").wstring();
    DWORD rc=RunCapture(L"\""+exe+L"\" info \""+mediaWim+L"\"",out);
    if(rc==0){
        size_t pos=0;int curIdx=0;wstring curName,curDisplay;
        auto flush=[&](){
            if(curIdx>0){wstring nm=!curDisplay.empty()?curDisplay:curName;wimIndexes.push_back({curIdx,nm});}
        };
        while(pos<out.size()){
            size_t e=out.find('\n',pos); if(e==std::string::npos)e=out.size();
            std::string line=trimA(out.substr(pos,e-pos)); pos=e+1;
            if(line.rfind("Index:",0)==0){
                flush(); curIdx=atoi(trimA(line.substr(6)).c_str());curName.clear();curDisplay.clear();
            } else if(line.rfind("Display Name:",0)==0){curDisplay=AnsiW(trimA(line.substr(13)));}
            else if(line.rfind("Name:",0)==0&&curName.empty()){curName=AnsiW(trimA(line.substr(5)));}
        }
        flush();
    }
    if(wimIndexes.empty())wimIndexes.push_back({1,L"Windows 11"});
    wimSel=0;
}
wstring ReadExpectedHash(const fs::path& p){
    std::string t=trimA(readFileBytes(p));
    if(t.empty())return L"";
    size_t sp=t.find_first_of(" \t\r\n");
    if(sp!=std::string::npos)t=t.substr(0,sp);
    t=lowerA(t);
    if(t.size()!=64)return L"";
    for(char c:t)if(!((c>='0'&&c<='9')||(c>='a'&&c<='f')))return L"";
    return U8(t);
}
bool FindMedia(){
    mediaRoot.clear();mediaWim.clear();
    for(wchar_t d=L'D';d<=L'Z';++d){
        wstring drive=wstring(1,d)+L":";
        if(fs::exists(drive+L"\\sources\\install.wim")){mediaRoot=drive+L"\\";mediaWim=drive+L"\\sources\\install.wim";return true;}
    }
    return false;
}

// ---------------- generated files ----------------

bool WriteProvisionPs1(const fs::path& dst,wstring& err){
    wstring u=psSingleQuote(username), p=psSingleQuote(password);
    wstring s;
    s+=L"$ErrorActionPreference='Continue'\r\n";
    s+=L"$user='"+u+L"'\r\n";
    s+=L"$pass='"+p+L"'\r\n";
    s+=L"try {\r\n";
    s+=L"  Write-Output ('provision start user='+$user)\r\n";
    s+=L"  & net.exe user $user 2>$null | Out-Null\r\n";
    s+=L"  $exists=($LASTEXITCODE -eq 0)\r\n";
    s+=L"  if(-not $exists){ $r = & net.exe user $user $pass /add 2>&1; $rc=$LASTEXITCODE; $r | ForEach-Object { Write-Output $_ }; if($rc -ne 0){ & net.exe user $user 2>$null | Out-Null; if($LASTEXITCODE -ne 0){ throw ('net user add failed ('+$rc+')') } else { Write-Output ('user created with warning rc='+$rc) } } }\r\n";
    s+=L"  else { $r = & net.exe user $user $pass 2>&1; if($LASTEXITCODE -ne 0){ throw ('net user set failed ('+$LASTEXITCODE+'): '+($r -join ' ')) } }\r\n";
    s+=L"  Add-LocalGroupMember -Group 'Administrators' -Member $user -ErrorAction SilentlyContinue\r\n";
    s+=L"  $sid=(New-Object System.Security.Principal.NTAccount($user)).Translate([System.Security.Principal.SecurityIdentifier]).Value\r\n";
    s+=L"  $a=New-ScheduledTaskAction -Execute 'cmd.exe' -Argument '/c C:\\\\Windows\\\\CoreX\\\\postsetup.cmd' -ErrorAction Stop\r\n";
    s+=L"  $t=New-ScheduledTaskTrigger -AtLogOn -ErrorAction Stop\r\n";
    s+=L"  $pr=New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Highest -ErrorAction Stop\r\n";
    s+=L"  Register-ScheduledTask -TaskName 'CoreXPostSetup' -Action $a -Trigger $t -Principal $pr -Force -ErrorAction Stop | Out-Null\r\n";
    s+=L"  Write-Output ('task registered sid='+$sid)\r\n";
    s+=L"  Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue\r\n";
    s+=L"} catch { Write-Output ('FAILED: '+$_.Exception.Message); exit 1 }\r\n";
    s+=L"exit 0\r\n";
    if(!writeFileText(dst,s)){err=L"Не удалось записать provision.ps1";return false;}
    return true;
}
bool WriteUnattend(const fs::path& dst,wstring& err){
    std::string tpl=readFileBytes(base/L"answer-full.xml");
    if(tpl.empty()){err=L"Нет шаблона answer-full.xml";return false;}
    wstring inputLocale,userLocale;
    std::string themeLang;
    if(langChoice==0){inputLocale=L"0419:00000419;0409:00000409";userLocale=L"ru-RU";themeLang="ru";}
    else {inputLocale=L"0409:00000409";userLocale=L"en-US";themeLang="en";}
    std::string comp=W8(trimW(computerName));
    wstring compEsc=xmlEsc(trimW(computerName));
    wstring userEsc=xmlEsc(username);
    wstring passEsc=xmlEsc(password);
    wstring tz=xmlEsc(TZ_NAMES[std::clamp(tzChoice,0,2)]);
    wstring wimIdx=std::to_wstring(wimIndexes.empty()?1:wimIndexes[std::clamp(wimSel,0,(int)wimIndexes.size()-1)].index);
    wstring keyCanon=canonicalProductKey(productKey);
    wstring keyBlock,keyCmdBlock;
    if(!keyCanon.empty()){
        wstring ke=xmlEsc(keyCanon);
        keyBlock=L"<ProductKey><Key>"+ke+L"</Key><WillShowUI>Never</WillShowUI></ProductKey>";
        wstring cmd=L"cmd.exe /d /c cscript //nologo %SystemRoot%\\System32\\slmgr.vbs /ipk "+keyCanon+L" >nul 2>&1 || exit /b 0";
        keyCmdBlock=L"<RunSynchronousCommand wcm:action=\"add\"><Order>5</Order><Path>"+xmlEsc(cmd)+L"</Path></RunSynchronousCommand>";
    }
    wstring autoBlock;
    if(autoLogon){
        autoBlock=L"<AutoLogon><Password><Value>"+passEsc+L"</Value><PlainText>true</PlainText></Password><Enabled>true</Enabled><Username>"+userEsc+L"</Username><LogonCount>2</LogonCount></AutoLogon>";
    }
    std::vector<std::pair<std::string,std::string>> tokens={
        {"{{INPUT_LOCALE}}",W8(inputLocale)},
        {"{{USER_LOCALE}}",W8(userLocale)},
        {"{{COMPUTER_NAME}}",W8(compEsc)},
        {"{{TIME_ZONE}}",W8(tz)},
        {"{{USER_NAME}}",W8(userEsc)},
        {"{{PASSWORD_XML}}",W8(passEsc)},
        {"{{WIM_INDEX}}",W8(wimIdx)},
        {"{{PRODUCT_KEY_BLOCK}}",W8(keyBlock)},
        {"{{PRODUCT_KEY_CMD_BLOCK}}",W8(keyCmdBlock)},
        {"{{AUTOLOGON_BLOCK}}",W8(autoBlock)},
    };
    for(auto& kv:tokens){
        size_t pos=0;
        while((pos=tpl.find(kv.first,pos))!=std::string::npos){ tpl.replace(pos,kv.first.size(),kv.second); pos+=kv.second.size(); }
    }
    if(tpl.find("{{")!=std::string::npos){err=L"В шаблоне Unattend остались неизвестные плейсхолдеры.";return false;}
    if(!writeFileBytes(dst,tpl)){err=L"Не удалось записать Unattend.xml";return false;}
    // locale flag consumed by theme.cmd/theme.ps1
    fs::path flag=L"C:\\Windows\\CoreX\\locale.flag";
    writeFileBytes(flag,themeLang);
    return true;
}
wstring BuildSelectionArgs(){
    wstring shell=shellId();
    if(!customMode&&!keepAll){
        if(profileIdx<0||profileIdx>=(int)g_cat.profiles.size())profileIdx=g_cat.defaultProfile();
        return L"--profile \""+g_cat.profiles[profileIdx].id+L"\" --shell "+shell;
    }
    if(keepAll){
        wstring csv;
        for(auto& m:g_cat.modules)if(m.kind==L"component"&&!m.isShell){ if(!csv.empty())csv+=L","; csv+=m.id; }
        return L"--profile custom --shell "+shell+L" --keep \""+csv+L"\"";
    }
    wstring csv;
    // exact explicit set (all non-shell modules, including optimizations); --no-defaults
    for(auto& id:enabledSet){
        int mi=g_cat.findModule(id); if(mi>=0&&g_cat.modules[mi].isShell)continue;
        if(!csv.empty())csv+=L","; csv+=id;
    }
    return L"--profile custom --shell "+shell+L" --keep \""+csv+L"\" --no-defaults";
}
wstring BuildCatalogSummary(){
    wchar_t buf[256];
    swprintf_s(buf,256,L"%s · %d модулей · %d профилей",g_cat.version.c_str(),(int)g_cat.modules.size(),(int)g_cat.profiles.size());
    return buf;
}
wstring DisplayProfileName(){
    if(keepAll)return L"Не убирать (все компоненты)";
    if(customMode)return L"Свой выбор";
    if(profileIdx>=0&&profileIdx<(int)g_cat.profiles.size())return g_cat.profiles[profileIdx].name;
    return L"—";
}

// ---------------- install ----------------

bool ApplyWim(HWND window,const fs::path& wim,int index){
    SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};
    HANDLE rd=nullptr,wr=nullptr;
    if(!CreatePipe(&rd,&wr,&sa,0))return false;
    SetHandleInformation(rd,HANDLE_FLAG_INHERIT,0);
    STARTUPINFOW si{};si.cb=sizeof(si);si.dwFlags=STARTF_USESTDHANDLES;si.hStdOutput=wr;si.hStdError=wr;
    PROCESS_INFORMATION pi{};
    wstring cmd=L"\""+(base/L"wimlib-imagex.exe").wstring()+L"\" apply \""+wim.wstring()+L"\" "+std::to_wstring(index)+L" C:\\";
    LogLine(L"wimlib apply: "+cmd);
    if(!CreateProcessW(nullptr,cmd.data(),nullptr,nullptr,TRUE,CREATE_NO_WINDOW,nullptr,nullptr,&si,&pi)){CloseHandle(rd);CloseHandle(wr);return false;}
    CloseHandle(wr);
    std::string tail;char buffer[4096];DWORD got=0;
    while(ReadFile(rd,buffer,sizeof(buffer),&got,nullptr)&&got>0){
        tail.append(buffer,got);
        if(tail.size()>256)tail.erase(0,tail.size()-256);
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
void StartInstall(HWND window){
    g_window=window;page=6;installing=true;failed=false;percent=-1;logLines.clear();status.clear();
    auto setStatus=[&](const wstring& s){ status=s; LogLine(s); };
    auto failHere=[&](const wstring& s){ Fail(window,s); };
    setStatus(L"Проверка параметров установки…");
    wstring err;
    if(!ValidateAccountFields(err)){failHere(err);return;}
    wstring vcn; if(!ValidComputerName(computerName,vcn)){failHere(vcn);return;}
    if(disks.empty()||selDisk<0||selDisk>=(int)disks.size()){failHere(L"Нет выбранного диска.");return;}
    if(!ValidateDiskPage(err)){failHere(err);return;}
    if(!resolveError.empty()){failHere(L"Выбор компонентов невалиден: "+resolveError);return;}
    if(live){
        wstring wim=mediaWim;
        if(wim.empty()||!fs::exists(wim)){failHere(L"Не найден install.wim.");return;}
        // 1) SHA-256 before touching the target disk
        setStatus(L"Проверка SHA-256 install.wim…");
        std::string actual;
        bool hok=Sha256File(wim,actual,[&](int pct){ if(pct!=percent){percent=pct;RequestRepaint();} });
        if(!hok){failHere(L"Не удалось вычислить SHA-256 install.wim.");return;}
        LogLine(L"SHA-256 install.wim: "+U8(actual));
        if(lowerA(actual)!=W8(expectedHash)){failHere(L"SHA-256 install.wim не совпадает с эталоном.");return;}
        LogLine(L"SHA-256 install.wim: совпадает с эталоном");
        percent=-1;
        // 2) optional drivers in WinPE (drvload) before disk work
        wstring dp=trimW(driverPath);
        if(!dp.empty()){
            setStatus(L"Загрузка драйверов в WinPE (drvload)…");
            std::vector<wstring> infs;
            std::error_code ec;
            for(auto it=fs::recursive_directory_iterator(fs::path(dp),fs::directory_options::skip_permission_denied,ec);it!=fs::recursive_directory_iterator();it.increment(ec)){
                if(ec){ec.clear();continue;}
                if(it->is_regular_file(ec)&&ieqW(it->path().extension().wstring(),L".inf"))infs.push_back(it->path().wstring());
            }
            for(auto& inf:infs){
                std::string out; wstring cmd=L"drvload.exe \""+inf+L"\"";
                DWORD rc=RunCapture(cmd,out);
                LogLine(L"drvload: "+inf+L" rc="+std::to_wstring(rc));
                if(rc!=0){failHere(L"drvload не загрузил драйвер: "+inf);return;}
            }
        }
        // 3) diskpart using the real PhysicalDriveN
        setStatus(L"Разметка диска PhysicalDrive"+std::to_wstring(disks[selDisk].number)+L"…");
        fs::path script=base/L"disk.txt";
        {
            std::ofstream f(script);
            f<<"select disk "<<disks[selDisk].number<<"\r\nclean\r\nconvert gpt\r\ncreate partition efi size=100\r\nformat quick fs=fat32 label=\"System\"\r\nassign letter=S\r\ncreate partition msr size=16\r\ncreate partition primary\r\nformat quick fs=ntfs label=\"Windows\"\r\nassign letter=C\r\nexit\r\n";
        }
        LogLine(L"diskpart: select disk "+std::to_wstring(disks[selDisk].number)+L" (PhysicalDrive"+std::to_wstring(disks[selDisk].number)+L")");
        std::string dpOut;DWORD dpRc=RunCapture(L"diskpart.exe /s \""+script.wstring()+L"\"",dpOut);
        if(dpRc!=0){ LogLine(L"diskpart output: "+AnsiW(dpOut)); failHere(L"diskpart не смог разметить диск.");return; }
        // 4) apply image with selected WIM index
        int idx=wimIndexes[std::clamp(wimSel,0,(int)wimIndexes.size()-1)].index;
        setStatus(L"Применение образа install.wim (индекс "+std::to_wstring(idx)+L")…");
        percent=0;RequestRepaint();
        if(!ApplyWim(window,fs::path(wim),idx)){failHere(L"wimlib-imagex apply завершился с ошибкой.");return;}
        if(!fs::exists(L"C:\\Windows\\System32\\ntoskrnl.exe")){failHere(L"После apply нет C:\\Windows.");return;}
        // 5) inject drivers into offline Windows image
        if(!dp.empty()){
            setStatus(L"Инъекция драйверов в образ (DISM)…");
            std::string dout; wstring cmd=L"dism.exe /Image:C:\\ /Add-Driver /Driver:\""+dp+L"\" /Recurse";
            DWORD rc=RunCapture(cmd,dout);
            LogLine(L"dism add-driver rc="+std::to_wstring(rc));
            if(rc!=0){ LogLine(L"dism output: "+AnsiW(dout)); failHere(L"DISM не добавил драйверы в образ.");return; }
        }
    } else {
        // preview never installs
        failHere(L"Предпросмотр не выполняет установку.");
        return;
    }
    // 6) payload copy
    setStatus(L"Копирование Core X…");
    fs::path payload=fs::path(mediaRoot)/L"sources"/L"$OEM$"/L"$$"/L"*";
    std::string xout; DWORD xrc=RunCapture(L"cmd.exe /c xcopy \""+payload.wstring()+L"\" C:\\Windows\\ /e /i /y /q",xout);
    if(xrc!=0){ LogLine(L"xcopy output: "+AnsiW(xout)); failHere(L"Не удалось скопировать пакет Core X.");return; }
    if(!fs::exists(L"C:\\Windows\\CoreX")){failHere(L"Пакет Core X не найден после копирования.");return;}
    {
        std::ofstream mode(L"C:\\Windows\\CoreX\\shell.mode",std::ios::binary);
        mode<<"corex";
    }
    // 7) selection.json via corex-offline build-selection
    setStatus(L"Генерация selection.json…");
    {
        wstring exe=(fs::path(mediaRoot)/L"sources"/L"$OEM$"/L"$$"/L"CoreX"/L"bin"/L"corex-offline.exe").wstring();
        wstring cat=catalogPathUsed;
        wstring out=L"C:\\Windows\\CoreX\\selection.json";
        wstring cmd=L"\""+exe+L"\" build-selection --catalog \""+cat+L"\" "+BuildSelectionArgs()+L" --out \""+out+L"\"";
        std::string sout; DWORD rc=RunCapture(cmd,sout);
        LogLine(L"build-selection: "+cmd);
        if(rc!=0){ LogLine(L"build-selection output: "+AnsiW(sout)); failHere(L"corex-offline build-selection завершился с ошибкой.");return; }
        if(!fs::exists(out)){failHere(L"selection.json не создан.");return;}
    }
    // 7b) offline phase: corex-offline.exe apply against the offline SYSTEM/SOFTWARE hives
    setStatus(L"Применение офлайн-настроек (corex-offline apply)…");
    {
        wstring exe=L"C:\\Windows\\CoreX\\bin\\corex-offline.exe";
        wstring cat=L"C:\\Windows\\CoreX\\catalog\\components.json";
        wstring cmd=L"\""+exe+L"\" apply --catalog \""+cat+L"\" --selection \"C:\\Windows\\CoreX\\selection.json\" --baseline \"C:\\Windows\\CoreX\\baseline-offline.json\" --system-hive \"C:\\Windows\\System32\\config\\SYSTEM\" --software-hive \"C:\\Windows\\System32\\config\\SOFTWARE\" --report \"C:\\Windows\\CoreX\\offline-report.json\"";
        LogLine(L"corex-offline apply: "+cmd);
        std::string oout; DWORD orc=RunCapture(cmd,oout);
        LogLine(L"corex-offline apply rc="+std::to_wstring(orc));
        if(orc!=0){ LogLine(L"corex-offline output: "+AnsiW(oout)); failHere(L"corex-offline apply (WinPE) завершился с ошибкой, код "+std::to_wstring(orc)); return; }
        if(!fs::exists(L"C:\\Windows\\CoreX\\baseline-offline.json")){failHere(L"baseline-offline.json не создан.");return;}
    }
    // 8) generated provision.ps1 (credentials never stored in registry/task /rp)
    setStatus(L"Подготовка учетной записи…");
    if(!WriteProvisionPs1(L"C:\\Windows\\CoreX\\provision.ps1",err)){failHere(err);return;}
    // 9) generated Unattend.xml + locale flag
    setStatus(L"Генерация Unattend.xml…");
    {
        std::error_code ec;fs::create_directories(L"C:\\Windows\\Panther",ec);
        if(!WriteUnattend(L"C:\\Windows\\Panther\\Unattend.xml",err)){failHere(err);return;}
    }
    // 10) offline tweaks (OOBE, pagefile, sdx hosts; no auto-logon/password values)
    setStatus(L"Настройка первого запуска…");
    ApplyOfflineTweaks();
    // 11) boot files
    setStatus(L"Загрузочные файлы…");
    if(RunWait(L"bcdboot.exe C:\\Windows /s S: /f UEFI")!=0){failHere(L"bcdboot не смог записать загрузчик.");return;}
    // 12) persist install log inside the installed system
    LogLine(L"Установка завершена: профиль="+DisplayProfileName()+L"; оболочка="+shellId()+L"; ПК="+computerName+L"; WIM индекс="+std::to_wstring(wimIndexes.empty()?1:wimIndexes[std::clamp(wimSel,0,(int)wimIndexes.size()-1)].index));
    CopyFileW((base/L"install.log").c_str(),L"C:\\Windows\\CoreX\\install.log",FALSE);
    setStatus(L"Перезагрузка…");
    RunWait(L"wpeutil.exe reboot");
}

// ---------------- View ----------------

float scale=1,ox=0,oy=0;
static const ARGB C_ACCENT=0xffbbd6ff, C_MUTED=0xffbac3d4, C_TEXT=0xfff4f6ff, C_DARK=0xff121b27;
std::unique_ptr<Bitmap> sky,glass;
struct View {
    Graphics& g;
    void box(float x,float y,float w,float h,float r,ARGB color,ARGB edge=0){
        GraphicsPath p;
        p.AddArc(x,y,2*r,2*r,180.f,90.f);p.AddArc(x+w-2*r,y,2*r,2*r,270.f,90.f);
        p.AddArc(x+w-2*r,y+h-2*r,2*r,2*r,0.f,90.f);p.AddArc(x,y+h-2*r,2*r,2*r,90.f,90.f);
        p.CloseFigure();
        SolidBrush b(color);g.FillPath(&b,&p);
        if(edge){Pen pen(edge,1.f);g.DrawPath(&pen,&p);}
    }
    void label(wstring s,float x,float y,float w,float h,float size,ARGB color=C_TEXT,bool bold=false,bool center=false){
        Font f(bold?L"Segoe UI Semibold":L"Segoe UI",size,FontStyleRegular,UnitPixel);
        SolidBrush b(color);StringFormat fmt;
        fmt.SetAlignment(center?StringAlignmentCenter:StringAlignmentNear);
        fmt.SetLineAlignment(StringAlignmentCenter);
        fmt.SetFormatFlags(StringFormatFlagsNoWrap);
        fmt.SetTrimming(StringTrimmingEllipsisCharacter);
        g.DrawString(s.c_str(),-1,&f,RectF(x,y,w,h),&fmt,&b);
    }
    void clipLabel(wstring s,float x,float y,float w,float h,float size,ARGB color=C_TEXT,bool bold=false){
        auto state=g.Save();
        g.SetClip(RectF(x,y,w,h));
        label(s,x,y,w,h,size,color,bold,false);
        g.Restore(state);
    }
    void paragraph(wstring s,float x,float y,float w,float h,float size,ARGB color=C_TEXT,bool bold=false){
        Font f(bold?L"Segoe UI Semibold":L"Segoe UI",size,FontStyleRegular,UnitPixel);
        SolidBrush b(color);StringFormat fmt;
        fmt.SetAlignment(StringAlignmentNear);fmt.SetLineAlignment(StringAlignmentNear);
        fmt.SetTrimming(StringTrimmingEllipsisWord);fmt.SetFormatFlags(StringFormatFlagsLineLimit);
        g.DrawString(s.c_str(),-1,&f,RectF(x,y,w,h),&fmt,&b);
    }
    void field(float x,float y,float w,float h,const wstring& value,const wstring& placeholder,bool mask,bool focused){
        box(x,y,w,h,9,focused?0x483e689a:0x14ffffff,focused?0xff94bfff:0x30ffffff);
        wstring shown;
        if(value.empty()) shown=placeholder;
        else if(mask) shown=wstring(value.size(),L'*');
        else shown=value;
        if(focused)shown+=L"|";
        clipLabel(shown,x+14,y+2,w-28,h-4,15,value.empty()?C_MUTED:C_TEXT,false);
    }
    void drawHeader(){
        Pen mark(C_ACCENT,4.f);mark.SetStartCap(LineCapRound);mark.SetEndCap(LineCapRound);
        g.DrawLine(&mark,42,32,57,51);g.DrawLine(&mark,42,51,47,45);g.DrawLine(&mark,52,38,57,32);
        label(L"Core X",68,24,170,36,19,0xfff6f7fc,true);
        label(previewMode?L"Предпросмотр":L"Установка",166,26,188,33,14,C_MUTED);
        for(int i=0;i<6;i++)box(704.f+i*34,40,28,4,2,((page>5)||i<=page)?C_ACCENT:0x30ffffff);
    }
    void footer(const wstring& left,const wstring& nextLabel,bool showBack,bool showNext,ARGB leftColor=C_MUTED){
        box(40,576,840,1,.5f,0x20ffffff);
        clipLabel(left,42,596,480,46,14,leftColor,false);
        if(showBack){
            box(544,596,130,46,10,0x17ffffff,0x27ffffff);
            label(L"Назад",544,596,130,46,15,0xffffffff,true,true);
        }
        if(showNext){
            box(686,596,194,46,10,C_ACCENT);
            label(nextLabel,686,596,194,46,16,C_DARK,true,true);
        }
    }
    void drawFatal(){
        g.SetSmoothingMode(SmoothingModeAntiAlias);g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        box(0,0,920,660,14,0xc8131923,0x41ffffff);
        drawHeader();
        label(L"Ошибка установщика",42,92,820,46,30,0xffff9a9a,true);
        paragraph(startupError,44,160,830,300,16,0xffffe2e2);
        label(L"Лог: X:\\CoreXSetup\\install.log",44,596,820,40,14,C_MUTED);
    }
    void drawLang(){
        label(L"Язык и регион",42,86,820,44,31,0xffffffff,true);
        label(L"Раскладка, локаль, часовой пояс и имя компьютера.",44,132,820,28,14,C_MUTED);
        for(int i=0;i<2;i++){
            float y=168+i*74.f;bool sel=langChoice==i;
            box(42,y,836,64,12,sel?0x483e689a:0x10ffffff,sel?0xff94bfff:0x20ffffff);
            label(i?L"English (US)":L"Русская и английская",64,y+8,720,26,17,C_TEXT,true);
            label(i?L"Раскладка US · локаль en-US":L"Раскладка RU+EN · локаль пользователя ru-RU",64,y+33,720,22,13,C_MUTED);
            Pen ring(sel?C_ACCENT:C_MUTED,1.6f);g.DrawEllipse(&ring,840.f,y+24,20.f,20.f);
            if(sel){SolidBrush b(C_ACCENT);g.FillEllipse(&b,845.f,y+29,10.f,10.f);}
        }
        label(L"Часовой пояс",44,322,190,28,15,C_TEXT,true);
        for(int i=0;i<3;i++){
            float x=244+i*208.f;bool sel=tzChoice==i;
            box(x,316,194,42,9,sel?0x483e689a:0x14ffffff,sel?0xff94bfff:0x30ffffff);
            label(TZ_LABELS[i],x,316,194,42,13.5,sel?0xffffffff:C_MUTED,sel,true);
        }
        label(L"Имя компьютера",44,398,200,28,15,C_TEXT,true);
        field(250,386,360,44,computerName,L"например COREX",false,activeField==0);
        label(L"1–15 символов: латиница, цифры, дефис; не только цифры.",42,442,830,22,12,C_MUTED);
        paragraph(L"Базовая Windows использует английский интерфейс. Выбранная раскладка и локаль записываются в Unattend.xml; для русской раскладки локаль пользователя — ru-RU.",44,492,830,54,13,C_MUTED);
        footer(pageError.empty()?wstring(L"Шаг 1 из 6"):pageError,L"Далее",false,true,pageError.empty()?C_MUTED:0xffff9a9a);
    }
    void drawProfile(){
        label(L"Профиль установки",42,86,820,44,31,0xffffffff,true);
        label(L"Профиль задаёт набор компонентов; оболочка выбирается отдельно.",44,132,820,28,14,C_MUTED);
        int cards=(int)g_cat.profiles.size()+1;
        for(int i=0;i<cards;i++){
            int col=i%2,row=i/2;float x=42+col*436.f,y=164+row*82.f;
            bool sel=false;wstring nm,desc;
            if(i<(int)g_cat.profiles.size()){
                const Profile& p=g_cat.profiles[i];
                if(p.id==L"custom")sel=customMode; else sel=(!customMode&&!keepAll&&profileIdx==i);
                nm=p.name; if(p.isDefault)nm+=L"  ·  по умолчанию"; desc=p.description;
            } else {
                sel=keepAll; nm=L"Не убирать"; desc=L"Оставить все компоненты Windows; оптимизации по умолчанию и выбранная оболочка сохраняются.";
            }
            box(x,y,424,74,11,sel?0x483e689a:0x10ffffff,sel?0xff94bfff:0x20ffffff);
            clipLabel(nm,x+16,y+8,392,24,15.5,0xffffffff,true);
            paragraph(desc,x+16,y+33,392,36,11.5,C_MUTED);
            Pen ring(sel?C_ACCENT:C_MUTED,1.5f);g.DrawEllipse(&ring,x+390.f,y+24,18.f,18.f);
            if(sel){SolidBrush b(C_ACCENT);g.FillEllipse(&b,x+395.f,y+29,8.f,8.f);}
        }
        label(L"Оболочка",44,434,100,30,15,C_TEXT,true);
        float widths[3]={212,212,268};float xs[3]={150,370,590};
        for(int i=0;i<3&&i<(int)g_cat.shells.size();i++){
            bool sel=shellIdx==i;float x=xs[i],w=widths[i];
            box(x,424,w,42,9,sel?0x483e689a:0x14ffffff,sel?0xff94bfff:0x30ffffff);
            Pen ring(sel?C_ACCENT:C_MUTED,1.4f);g.DrawEllipse(&ring,x+12.f,441.f,14.f,14.f);
            if(sel){SolidBrush b(C_ACCENT);g.FillEllipse(&b,x+16.f,445.f,6.f,6.f);}
            clipLabel(g_cat.shells[i].name,x+34,426,w-40,38,13,sel?0xffffffff:C_MUTED,sel);
        }
        int enabledCount=(int)enabledSet.size();
        double ram=0;bool any=false;
        for(auto& id:enabledSet){int mi=g_cat.findModule(id);if(mi>=0&&g_cat.modules[mi].hasRam){any=true;ram+=(g_cat.modules[mi].ramKind==L"saving"?-g_cat.modules[mi].ramValue:g_cat.modules[mi].ramValue);}}
        wchar_t buf[256];
        swprintf_s(buf,256,L"Включено модулей: %d из %d · оболочка: %s",enabledCount,(int)g_cat.modules.size(),g_cat.shellName(shellId()).c_str());
        label(buf,44,486,830,26,14,C_TEXT);
        if(any)swprintf_s(buf,256,L"Измеренная оценка M0 (только модули с данными): %+.1f МБ",ram);
        else swprintf_s(buf,256,L"Оценка RAM: нет измеренных модулей в выборке");
        label(buf,44,514,830,24,13,C_MUTED);
        if(!resolveError.empty())clipLabel(resolveError,44,542,830,24,12.5,0xffff9a9a);
        footer(L"Шаг 2 из 6 · "+DisplayProfileName(),L"Далее",true,true);
    }
    void drawComponents(){
        label(L"Компоненты",42,86,820,44,31,0xffffffff,true);
        label(L"Клик отключает/включает модуль; изменение выборки переводит профиль в «Свой выбор».",44,132,830,28,13.5,C_MUTED);
        clipLabel(L"Профиль: "+DisplayProfileName()+L"  ·  Оболочка: "+g_cat.shellName(shellId())+L"  ·  включено "+std::to_wstring(enabledSet.size())+L" из "+std::to_wstring(g_cat.modules.size()),44,156,830,22,13,C_ACCENT);
        int n=(int)uiModules.size();int rows=(n+1)/2;
        for(int i=0;i<n;i++){
            int col=i/rows,row=i%rows;float x=44+col*426.f,y=180+row*19.f;
            int mi=uiModules[i];const Module& m=g_cat.modules[mi];
            bool on=enabledSet.count(m.id)>0;
            if(i==focusModule||i==hoverModule)box(x-4,y-1,414,18,6,0x14ffffff);
            box(x,y+1,15,15,4,on?C_ACCENT:0x18ffffff,on?C_ACCENT:0x40ffffff);
            if(on)label(L"✓",x,y+1,15,15,12,C_DARK,true,true);
            clipLabel(m.name,x+22,y-1,378,18,12,C_TEXT,false);
        }
        // details
        box(40,496,840,72,10,0x10ffffff,0x20ffffff);
        if(focusModule>=0&&focusModule<n){
            const Module& m=g_cat.modules[uiModules[focusModule]];
            wstring l1=L"Модуль: "+m.name;
            wstring l2=L"RAM: "+fmtRam(m.ramValue,m.hasRam,m.ramKind,m.ramSource)+L"  ·  Возврат: "+restoreLabel(m.restoreSource);
            wstring req=listNames(m.reqs), conf=listNames(m.conflicts);
            wstring l3=L"Требует: "+req+L"  ·  Конфликтует: "+conf;
            clipLabel(l1,52,500,816,18,13,C_TEXT,true);
            clipLabel(l2,52,517,816,18,12,C_MUTED);
            clipLabel(l3,52,534,816,18,12,C_MUTED);
            clipLabel(m.description,52,551,816,16,11.5,C_MUTED);
        }
        wstring left=L"Шаг 3 из 6";
        if(!pageError.empty())left=pageError;
        footer(left,L"Далее",true,true,pageError.empty()?C_MUTED:0xffff9a9a);
    }
    void drawAccount(){
        label(L"Учётная запись",42,86,820,44,31,0xffffffff,true);
        label(L"Локальный администратор Windows. Пароль хранится только в Unattend.xml и временном provision.ps1.",44,132,830,28,13.5,C_MUTED);
        label(L"Имя пользователя",44,190,210,28,14,C_TEXT,true);
        field(260,174,440,44,username,L"например corex",false,activeField==0);
        label(L"Пароль",44,256,210,28,14,C_TEXT,true);
        field(260,240,440,44,password,L"введите пароль",true,activeField==1);
        label(L"Подтверждение",44,322,210,28,14,C_TEXT,true);
        field(260,306,440,44,password2,L"повторите пароль",true,activeField==2);
        box(44,378,22,22,6,autoLogon?C_ACCENT:0x18ffffff,autoLogon?C_ACCENT:0x40ffffff);
        if(autoLogon)label(L"✓",44,378,22,22,16,C_DARK,true,true);
        label(L"Автоматический вход в систему",78,374,520,30,15,C_TEXT,true);
        label(autoLogon?L"Включён: Unattend создаёт AutoLogon с выбранным паролем (LogonCount=2).":L"Выключен: вход по паролю вручную; CoreXPostSetup запустится при первом входе пользователя.",78,406,760,40,12.5,C_MUTED);
        if(accountErrorFlag&&!pageError.empty())clipLabel(pageError,44,462,830,26,13.5,0xffff9a9a);
        paragraph(L"DefaultPassword и пароли в /rp задач не используются. CoreXPostSetup регистрируется для пользователя без сохранения пароля (интерактивный вход).",44,498,830,46,12.5,C_MUTED);
        footer(L"Шаг 4 из 6",L"Далее",true,true,accountErrorFlag?0xffff9a9a:C_MUTED);
    }
    void drawDisk(){
        label(L"Диск и образ",42,86,820,44,31,0xffffffff,true);
        label(L"Выберите PhysicalDriveN (реальный номер) и параметры образа.",44,132,830,28,13.5,C_MUTED);
        int maxRows=5;int shown=std::min((int)disks.size(),maxRows);
        for(int i=0;i<shown;i++){
            float y=166+i*52.f;bool sel=selDisk==i;
            box(42,y,430,46,10,sel?0x483e689a:0x10ffffff,sel?0xff94bfff:0x20ffffff);
            Pen ring(sel?C_ACCENT:C_MUTED,1.5f);g.DrawEllipse(&ring,52.f,y+14,16.f,16.f);
            if(sel){SolidBrush b(C_ACCENT);g.FillEllipse(&b,56.f,y+18,8.f,8.f);}
            wchar_t nm[96];swprintf_s(nm,96,L"PhysicalDrive%d  ·  %s",disks[i].number,fmtSize(disks[i].bytes).c_str());
            label(nm,80,y+5,370,22,15.5,C_TEXT,true);
            label(L"будет очищен и размечен GPT: EFI 100 МБ, MSR 16 МБ, Windows",80,y+25,380,18,11.5,C_MUTED);
        }
        if(disks.empty())label(L"Подходящих дисков нет.",44,172,400,28,15,0xffff9a9a,true);
        wstring note=L"Установочный носитель защищён: диски с sources\\install.wim не предлагаются для установки.";
        if(!excludedDisks.empty()){
            wstring ex;for(size_t i=0;i<excludedDisks.size();++i){if(i)ex+=L", ";ex+=L"PhysicalDrive"+std::to_wstring(excludedDisks[i]);}
            note+=L" Исключены: "+ex+L".";
        }
        paragraph(note,44,438,424,70,11.5,C_MUTED);
        label(L"Индекс WIM",486,164,392,24,14,C_TEXT,true);
        {
            box(486,186,392,42,9,0x14ffffff,0x30ffffff);
            wstring txt=L"Индекс WIM: ";
            if(wimIndexes.empty())txt+=L"—";
            else {const WimInfo& wi=wimIndexes[std::clamp(wimSel,0,(int)wimIndexes.size()-1)];txt+=std::to_wstring(wi.index)+L" — "+wi.name;}
            clipLabel(txt,500,190,364,34,13.5,C_TEXT,false);
            if(wimIndexes.size()>1)label(L"клик — сменить",760,236,118,18,11,C_MUTED);
        }
        label(L"Папка драйверов (.inf), необязательно",486,252,392,24,14,C_TEXT,true);
        field(486,274,392,42,driverPath,L"например E:\\drivers",false,activeField>=0&&page==4&&activeField==0);
        label(L"Ключ продукта, необязательно",486,330,392,24,14,C_TEXT,true);
        field(486,352,392,42,productKey,L"XXXXX-XXXXX-XXXXX-XXXXX-XXXXX",false,activeField>=0&&page==4&&activeField==1);
        paragraph(L"SHA-256 install.wim проверяется до разметки диска. Драйверы: drvload в WinPE и DISM /Add-Driver в образ.",486,408,392,60,11.5,C_MUTED);
        paragraph(L"Формат: PhysicalDriveN — реальный номер накопителя, а не индекс списка.",486,474,392,42,11.5,C_MUTED);
        wstring left=L"Шаг 5 из 6";
        if(diskErrorFlag&&!pageError.empty()){left=pageError;}
        footer(left,L"Далее",true,true,diskErrorFlag?0xffff9a9a:C_MUTED);
    }
    void drawSummary(){
        label(L"Проверка и установка",42,86,820,44,31,0xffffffff,true);
        label(L"Проверьте параметры. Установка начнётся только после подтверждения очистки диска.",44,132,830,28,13.5,C_MUTED);
        std::vector<wstring> lines;
        lines.push_back(L"Профиль: "+DisplayProfileName());
        lines.push_back(L"Оболочка: "+g_cat.shellName(shellId()));
        lines.push_back(L"Компонентов включено: "+std::to_wstring(enabledSet.size())+L" из "+std::to_wstring(g_cat.modules.size()));
        lines.push_back(L"Пользователь: "+(username.empty()?wstring(L"(не задан)"):username)+L" · автологин: "+(autoLogon?L"вкл":L"выкл"));
        lines.push_back(L"Имя ПК: "+computerName);
        lines.push_back(L"Язык: "+(langChoice==0?wstring(L"RU+EN"):wstring(L"EN-US"))+L" · локаль: "+(langChoice==0?wstring(L"ru-RU"):wstring(L"en-US")));
        lines.push_back(L"Часовой пояс: "+wstring(TZ_LABELS[std::clamp(tzChoice,0,2)]));
        if(disks.empty()||selDisk<0||selDisk>=(int)disks.size())lines.push_back(L"Диск: (не выбран)");
        else lines.push_back(L"Диск: PhysicalDrive"+std::to_wstring(disks[selDisk].number)+L" · "+fmtSize(disks[selDisk].bytes));
        if(wimIndexes.empty())lines.push_back(L"WIM: —"); else {
            const WimInfo& wi=wimIndexes[std::clamp(wimSel,0,(int)wimIndexes.size()-1)];
            lines.push_back(L"WIM: индекс "+std::to_wstring(wi.index)+L" — "+wi.name);
        }
        lines.push_back(L"Драйверы: "+(trimW(driverPath).empty()?wstring(L"нет"):trimW(driverPath)));
        lines.push_back(L"Ключ продукта: "+(canonicalProductKey(productKey).empty()?wstring(L"нет"):wstring(L"задан")));
        lines.push_back(L"SHA-256: проверка включена");
        float y=166;
        for(auto& l:lines){clipLabel(l,44,y,408,22,13,C_TEXT,false);y+=23;}
        box(470,164,410,392,10,0x10ffffff,0x20ffffff);
        label(L"Будут включены:",484,174,380,24,13,C_ACCENT,true);
        wstring names;
        int idx=0;
        for(auto& m:g_cat.modules){
            if(!enabledSet.count(m.id))continue;
            if(idx++)names+=L", ";
            names+=m.name;
        }
        paragraph(names,484,202,382,346,11.5,C_TEXT);
        footer(L"Шаг 6 из 6",live?L"Установить":L"Закрыть",true,true);
    }
    void drawConfirm(){
        // scrim + modal above summary
        SolidBrush scrim(0xE610131A);g.FillRectangle(&scrim,0,0,920,660);
        box(110,150,700,340,14,0xf2161d29,0x80ffffff);
        label(L"Подтверждение очистки диска",140,170,640,40,24,0xffffffff,true);
        wstring dname=disks.empty()?L"(диск не выбран)":L"PhysicalDrive"+std::to_wstring(disks[selDisk].number);
        wstring dsize=disks.empty()?L"":fmtSize(disks[selDisk].bytes);
        label(L"Цель: "+dname+L"  ·  "+dsize,140,224,640,30,17,0xffff9a9a,true);
        paragraph(L"ВСЕ разделы и данные на этом диске будут безвозвратно удалены (diskpart clean). Windows будет установлена заново. Это действие нельзя отменить.",140,268,640,78,14,C_TEXT);
        paragraph(L"Установочный носитель защищён. Убедитесь, что выбрано правильное устройство.",140,340,640,34,12,C_MUTED);
        bool cf=confirmFocus==1;
        box(300,424,170,46,10,cf?0x17ffffff:0x483e689a,0x60ffffff);
        label(L"Отмена",300,424,170,46,15,0xffffffff,true,true);
        box(486,424,300,46,10,cf?0xffffb0b0:0xfff2c4c4);
        label(L"Стереть диск и установить",486,424,300,46,15,0xff2a0e0e,true,true);
    }
    void drawInstall(){
        if(failed){
            label(L"Установка не завершена",42,86,820,44,31,0xffff9a9a,true);
            paragraph(status,44,140,830,80,16,0xffffe2e2);
        } else {
            label(L"Установка",42,86,820,44,31,0xffffffff,true);
            label(L"Идёт установка Core X. Не выключайте компьютер.",44,132,830,28,14,C_MUTED);
            clipLabel(status,44,176,830,34,17,C_TEXT,true);
            box(44,222,830,10,5,0x20ffffff);
            if(percent>=0)box(44,222,830*std::clamp(percent,0,100)/100.f,10,5,C_ACCENT);
            label(percent>=0?std::to_wstring(percent)+L"%":L"…",44,238,830,22,13,C_MUTED,false,true);
        }
        int start=(int)logLines.size()-10;if(start<0)start=0;
        float y=282;
        for(int i=start;i<(int)logLines.size();++i){clipLabel(logLines[i],44,y,830,18,11.5,C_MUTED,false);y+=17;}
        label(L"Лог: X:\\CoreXSetup\\install.log → C:\\Windows\\CoreX\\install.log",44,596,830,40,12,C_MUTED);
    }
    void draw(int w,int h){
        g.SetSmoothingMode(SmoothingModeAntiAlias);
        g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        float z=std::max(w/1920.f,h/1080.f);
        RectF image((w-z*1920)/2,(h-z*1080)/2,z*1920,z*1080);
        if(sky->GetWidth())g.DrawImage(sky.get(),image); else g.Clear(0xff171b25);
        scale=std::min({w/980.f,h/740.f,1.42f});
        ox=(w-920*scale)/2;oy=(h-660*scale)/2;
        g.TranslateTransform(ox,oy);g.ScaleTransform(scale,scale);
        box(-2,6,924,660,22,0x33101318);
        auto state=g.Save();g.SetClip(RectF(3,14,914,632));
        if(glass->GetWidth())g.DrawImage(glass.get(),RectF((image.X-ox)/scale,(image.Y-oy)/scale,image.Width/scale,image.Height/scale));
        g.Restore(state);
        box(0,0,920,660,14,0xc8131923,0x41ffffff);
        if(!startupError.empty()){drawFatal();return;}
        if(page==6||installing||failed){ if(failed||installing||page==6){ drawHeader(); drawInstall(); return; } }
        drawHeader();
        switch(page){
        case 0:drawLang();break; case 1:drawProfile();break; case 2:drawComponents();break;
        case 3:drawAccount();break; case 4:drawDisk();break; case 5:drawSummary();break;
        default:drawLang();break;
        }
        if(confirmClean)drawConfirm();
    }
};

// ---------------- geometry / interaction ----------------

struct R { float x,y,w,h; bool hit(float px,float py)const{return px>=x&&px< x+w&&py>=y&&py<y+h;} };
R rectComputerName(){return {250,386,360,44};}
R rectFieldUser(){return {260,174,440,44};}
R rectFieldPass(){return {260,240,440,44};}
R rectFieldPass2(){return {260,306,440,44};}
R rectAutoLogon(){return {38,368,700,58};}
R rectWimSel(){return {486,186,392,42};}
R rectDriver(){return {486,274,392,42};}
R rectProductKey(){return {486,352,392,42};}
R rectBack(){return {544,596,130,46};}
R rectNext(){return {686,596,194,46};}
R rectConfirmCancel(){return {300,424,170,46};}
R rectConfirmOk(){return {486,424,300,46};}
int hitProfileCard(float x,float y){
    if(x<42||x>878)return -1;
    if(y<164||y>410)return -1;
    int row=(int)((y-164)/82); if(row<0||row>2)return -1;
    float yy=164+row*82; if(y>=yy+74)return -1;
    int col=(x<470)?0:1; int i=row*2+col;
    if(i>=(int)g_cat.profiles.size()+1)return -1;
    return i;
}
int hitShellPill(float x,float y){
    if(y<424||y>466)return -1;
    float widths[3]={212,212,268};float xs[3]={150,370,590};
    for(int i=0;i<3&&i<(int)g_cat.shells.size();i++)if(x>=xs[i]&&x<xs[i]+widths[i])return i;
    return -1;
}
int hitLangCard(float x,float y){
    if(x<42||x>878)return -1;
    if(y>=168&&y<232)return 0; if(y>=242&&y<306)return 1; return -1;
}
int hitTzPill(float x,float y){
    if(y<316||y>358)return -1;
    for(int i=0;i<3;i++){float xx=244+i*208.f;if(x>=xx&&x<xx+194)return i;}
    return -1;
}
int hitUiModule(float x,float y){
    int n=(int)uiModules.size();int rows=(n+1)/2;
    if(y<180||y>=180+rows*19.f)return -1;
    int col=(x>=470)?1:0; if((col==0&&x>462)||(col==1&&x>888))return -1;
    int row=(int)((y-180)/19.f); int i=col*rows+row;
    return (i>=0&&i<n)?i:-1;
}
int hitDiskRow(float x,float y){
    if(!(x>=42&&x<472))return -1;
    if(y<166)return -1;
    int i=(int)((y-166)/52.f);
    if(i<0||i>=(int)disks.size()||i>=5)return -1;
    float yy=166+i*52.f; if(y>=yy+46)return -1;
    return i;
}
void ClearPageError(){pageError.clear();accountErrorFlag=false;diskErrorFlag=false;}

void proceed(HWND window){
    if(installing||failed||!startupError.empty())return;
    ClearPageError();
    if(page==0){
        wstring err;
        if(!ValidComputerName(computerName,err)){pageError=err;RequestRepaint();return;}
        page=1;activeField=-1;RequestRepaint();return;
    }
    if(page==1){
        if(!resolveError.empty()){pageError=resolveError;RequestRepaint();return;}
        page=2;activeField=-1;RequestRepaint();return;
    }
    if(page==2){
        if(!resolveError.empty()){pageError=resolveError;RequestRepaint();return;}
        page=3;activeField=-1;RequestRepaint();return;
    }
    if(page==3){
        wstring err;
        if(!ValidateAccountFields(err)){pageError=err;accountErrorFlag=true;RequestRepaint();return;}
        page=4;activeField=-1;RequestRepaint();return;
    }
    if(page==4){
        wstring err;
        if(!ValidateDiskPage(err)){pageError=err;diskErrorFlag=true;RequestRepaint();return;}
        page=5;activeField=-1;RequestRepaint();return;
    }
    if(page==5){
        if(!live){DestroyWindow(window);return;}
        confirmClean=true;confirmFocus=0;RequestRepaint();return;
    }
}
int NextField(int page,int cur){
    if(page==0)return 0;
    if(page==3){ int n=3; return cur<0?0:(cur+1)%n; }
    if(page==4){ int n=2; if(cur<0)return 0; if(cur==0)return 1; return 0; }
    return -1;
}

// ---------------- window proc ----------------

LRESULT CALLBACK proc(HWND window,UINT msg,WPARAM key,LPARAM data){
    switch(msg){
    case WM_ERASEBKGND:return 1;
    case WM_PAINT:{
        PAINTSTRUCT ps{};auto dc=BeginPaint(window,&ps);RECT r{};GetClientRect(window,&r);
        if(r.right&&r.bottom){
            HDC mem=CreateCompatibleDC(dc);
            HBITMAP bmp=mem?CreateCompatibleBitmap(dc,r.right,r.bottom):nullptr;
            if(mem&&bmp){
                HGDIOBJ old=SelectObject(mem,bmp);
                {Graphics g(mem);View{g}.draw(r.right,r.bottom);}
                BitBlt(dc,0,0,r.right,r.bottom,mem,0,0,SRCCOPY);
                SelectObject(mem,old);DeleteObject(bmp);DeleteDC(mem);
            } else { Graphics g(dc);View{g}.draw(r.right,r.bottom); }
        }
        EndPaint(window,&ps);return 0;
    }
    case WM_MOUSEMOVE:{
        if(installing||failed||!startupError.empty())return 0;
        if(page==2&&!confirmClean){
            int x=(int)((short)LOWORD(data)),y=(int)((short)HIWORD(data));
            float bx=(x-ox)/scale,by=(y-oy)/scale;int h=hitUiModule(bx,by);
            if(h!=hoverModule){hoverModule=h;InvalidateRect(window,nullptr,FALSE);}
        }
        return 0;
    }
    case WM_CHAR:{
        if(installing||failed||confirmClean||!startupError.empty())return 0;
        if(activeField<0)return 0;
        wchar_t ch=(wchar_t)key;
        if(ch==8){
            wstring* target=nullptr;
            if(page==0&&activeField==0)target=&computerName;
            else if(page==3){ if(activeField==0)target=&username; else if(activeField==1)target=&password; else if(activeField==2)target=&password2; }
            else if(page==4){ if(activeField==0)target=&driverPath; else if(activeField==1)target=&productKey; }
            if(target&&!target->empty())target->pop_back();
            ClearPageError();InvalidateRect(window,nullptr,FALSE);return 0;
        }
        if(ch<32||ch>126)return 0;
        auto allow=[&](wchar_t c)->bool{
            if(page==0)return isalnum((unsigned char)c)||c=='-';
            if(page==3){
                if(activeField==0)return isalnum((unsigned char)c)||c=='.'||c=='_'||c=='-';
                return true;
            }
            if(page==4){
                if(activeField==0)return true;
                if(isalnum((unsigned char)c)||c=='-'){ if(c>='a'&&c<='z')c=(wchar_t)(c-'a'+'A'); return true; }
                return false;
            }
            return false;
        };
        auto append=[&](wstring& s,size_t maxLen){
            if(!allow(ch))return;
            if(s.size()<maxLen){ if(page==4&&activeField==1&&ch>='a'&&ch<='z')ch=(wchar_t)(ch-'a'+'A'); s+=ch; }
        };
        if(page==0&&activeField==0)append(computerName,15);
        else if(page==3){
            if(activeField==0)append(username,20); else if(activeField==1)append(password,64); else if(activeField==2)append(password2,64);
        } else if(page==4){
            if(activeField==0)append(driverPath,180); else if(activeField==1)append(productKey,29);
        }
        ClearPageError();InvalidateRect(window,nullptr,FALSE);return 0;
    }
    case WM_KEYDOWN:{
        if(installing||failed)return 0;
        if(!startupError.empty()){ if(key==VK_ESCAPE&&!live)DestroyWindow(window); return 0; }
        if(confirmClean){
            if(key==VK_ESCAPE){confirmClean=false;RequestRepaint();return 0;}
            if(key==VK_LEFT||key==VK_RIGHT||key==VK_TAB){confirmFocus=1-confirmFocus;RequestRepaint();return 0;}
            if(key==VK_RETURN){
                if(confirmFocus==1){confirmClean=false;StartInstall(window);} else {confirmClean=false;RequestRepaint();}
                return 0;
            }
            return 0;
        }
        if(activeField>=0){
            if(key==VK_TAB){ activeField=NextField(page,activeField);RequestRepaint();return 0; }
            if(key==VK_DELETE){
                if(page==0&&activeField==0)computerName.clear();
                else if(page==3){ if(activeField==0)username.clear(); else if(activeField==1)password.clear(); else if(activeField==2)password2.clear(); }
                else if(page==4){ if(activeField==0)driverPath.clear(); else if(activeField==1)productKey.clear(); }
                ClearPageError();RequestRepaint();return 0;
            }
            if(key==VK_RETURN){ activeField=-1;proceed(window);return 0; }
            if(key==VK_ESCAPE){ activeField=-1;RequestRepaint();return 0; }
            return 0;
        }
        if(key==VK_RETURN){proceed(window);return 0;}
        if(key==VK_ESCAPE||key==VK_BACK||key==VK_LEFT){
            if(page>0){page--;activeField=-1;ClearPageError();RequestRepaint();}
            else if(!live)DestroyWindow(window);
            return 0;
        }
        switch(page){
        case 0:
            if(key==VK_UP||key==VK_DOWN||key==VK_SPACE){langChoice=1-langChoice;RequestRepaint();return 0;}
            if(key==VK_TAB){activeField=0;RequestRepaint();return 0;}
            break;
        case 1:
            if(key==VK_UP||key==VK_DOWN||key==VK_SPACE){
                int n=(int)g_cat.profiles.size()+1;int cur=keepAll?((int)g_cat.profiles.size()):(customMode?g_cat.findProfile(L"custom"):profileIdx);
                int nxt=(cur+(key==VK_UP?n-1:1))%n;
                if(nxt==(int)g_cat.profiles.size())ApplyKeepAllChoice(); else ApplyProfileChoice(nxt);
                RequestRepaint();return 0;
            }
            if(key==VK_RIGHT){ApplyShellChoice((shellIdx+1)%(int)g_cat.shells.size());RequestRepaint();return 0;}
            if(key==VK_TAB){ApplyShellChoice((shellIdx+1)%(int)g_cat.shells.size());RequestRepaint();return 0;}
            break;
        case 2:
            if(key==VK_DOWN||key==VK_UP){focusModule=(focusModule+(key==VK_UP?(int)uiModules.size()-1:1))%std::max(1,(int)uiModules.size());RequestRepaint();return 0;}
            if(key==VK_SPACE||key==VK_TAB){ToggleModuleByUiIndex(focusModule);RequestRepaint();return 0;}
            break;
        case 3:
            if(key==VK_TAB){activeField=0;RequestRepaint();return 0;}
            if(key==VK_SPACE){autoLogon=!autoLogon;RequestRepaint();return 0;}
            break;
        case 4:
            if(key==VK_UP||key==VK_DOWN){if(!disks.empty()){selDisk=(selDisk+(key==VK_UP?(int)disks.size()-1:1))%disks.size();RequestRepaint();}return 0;}
            if(key==VK_SPACE||key==VK_RIGHT){if(!wimIndexes.empty()){wimSel=(wimSel+1)%wimIndexes.size();RequestRepaint();}return 0;}
            if(key==VK_TAB){activeField=0;RequestRepaint();return 0;}
            break;
        case 5:break;
        default:break;
        }
        return 0;
    }
    case WM_LBUTTONUP:{
        if(installing||failed||!startupError.empty())return 0;
        int px=(int)(short)LOWORD(data),py=(int)(short)HIWORD(data);
        float x=(px-ox)/scale,y=(py-oy)/scale;
        if(confirmClean){
            if(rectConfirmCancel().hit(x,y)){confirmClean=false;RequestRepaint();}
            else if(rectConfirmOk().hit(x,y)){confirmClean=false;StartInstall(window);}
            return 0;
        }
        if(page<=5&&rectBack().hit(x,y)&&page>0){page--;activeField=-1;ClearPageError();RequestRepaint();return 0;}
        if(page<=5&&rectNext().hit(x,y)&&!startupError.empty()==false){proceed(window);return 0;}
        activeField=-1;
        if(page==0){
            int l=hitLangCard(x,y); if(l>=0){langChoice=l;RequestRepaint();return 0;}
            int t=hitTzPill(x,y); if(t>=0){tzChoice=t;RequestRepaint();return 0;}
            if(rectComputerName().hit(x,y)){activeField=0;RequestRepaint();return 0;}
        } else if(page==1){
            int p=hitProfileCard(x,y);
            if(p>=0){if(p==(int)g_cat.profiles.size())ApplyKeepAllChoice(); else ApplyProfileChoice(p);RequestRepaint();return 0;}
            int s=hitShellPill(x,y); if(s>=0){ApplyShellChoice(s);RequestRepaint();return 0;}
        } else if(page==2){
            int ui=hitUiModule(x,y);
            if(ui>=0){focusModule=ui;ToggleModuleByUiIndex(ui);RequestRepaint();return 0;}
        } else if(page==3){
            if(rectFieldUser().hit(x,y)){activeField=0;RequestRepaint();return 0;}
            if(rectFieldPass().hit(x,y)){activeField=1;RequestRepaint();return 0;}
            if(rectFieldPass2().hit(x,y)){activeField=2;RequestRepaint();return 0;}
            if(rectAutoLogon().hit(x,y)){autoLogon=!autoLogon;RequestRepaint();return 0;}
        } else if(page==4){
            int d=hitDiskRow(x,y); if(d>=0){selDisk=d;RequestRepaint();return 0;}
            if(rectWimSel().hit(x,y)){if(wimIndexes.size()>1){wimSel=(wimSel+1)%wimIndexes.size();RequestRepaint();return 0;}}
            if(rectDriver().hit(x,y)){activeField=0;RequestRepaint();return 0;}
            if(rectProductKey().hit(x,y)){activeField=1;RequestRepaint();return 0;}
        }
        RequestRepaint();return 0;
    }
    case WM_CLOSE:if((!live||failed)&&!installing)DestroyWindow(window);return 0;
    case WM_DESTROY:PostQuitMessage(0);return 0;
    default:return DefWindowProcW(window,msg,key,data);
    }
    InvalidateRect(window,nullptr,FALSE);return 0;
}

// ---------------- entry ----------------

int run(HINSTANCE instance,wstring arg){
    wchar_t file[MAX_PATH]{};GetModuleFileNameW(nullptr,file,MAX_PATH);
    base=fs::path(file).parent_path();
    bool render=false;int renderPage=0;
    if(arg.rfind(L"--render",0)==0){
        render=true;
        wstring rest=trimW(arg.substr(8));
        if(!rest.empty()&&rest[0]==L'=')rest=trimW(rest.substr(1));
        if(!rest.empty())renderPage=_wtoi(rest.c_str());
        previewMode=true;
    }
    HKEY pe{};
    bool inPE=false;
    if(RegOpenKeyExW(HKEY_LOCAL_MACHINE,L"SYSTEM\\CurrentControlSet\\Control\\MiniNT",0,KEY_READ,&pe)==ERROR_SUCCESS){inPE=true;RegCloseKey(pe);}
    live=inPE&&arg.empty()&&base.filename()==L"CoreXSetup";
    previewMode=!live;

    if(live){
        RunWait(L"wpeinit.exe");

        bool fm=FindMedia();
        if(!fm){startupError=L"Образ install.wim не найден на установочном носителе.";}

        DiscoverDisks(true);

        if(startupError.empty()){
            ParseWimIndexes(true);

            fs::path cat=base/L"components.json";
            if(!fs::exists(cat)){
                std::error_code ec;cat=fs::path(mediaRoot)/L"sources"/L"$OEM$"/L"$$"/L"CoreX"/L"catalog"/L"components.json";
            }
            if(!fs::exists(cat)){startupError=L"Каталог components.json не найден.";}
            else {
                catalogPathUsed=cat.wstring();
                std::wstring err;
                if(!LoadCatalog(cat,err)){startupError=err;catalogLoaded=false;}
            }

            expectedHash=ReadExpectedHash(base/L"expected-wim.sha256");
            if(expectedHash.empty()&&!mediaRoot.empty())expectedHash=ReadExpectedHash(fs::path(mediaRoot)/L"sources"/L"install.wim.sha256");
        }
    } else {
        DiscoverDisks(false);
        ParseWimIndexes(false);
        std::vector<fs::path> candidates={base/L"components.json",base/L"catalog"/L"components.json",fs::path(L"..")/L".."/L"catalog"/L"components.json"};
        fs::path cat;
        for(auto& c:candidates){if(fs::exists(c)){cat=c;break;}}
        if(cat.empty()){startupError=L"Каталог components.json не найден рядом с cx-setup.exe.";}
        else {
            catalogPathUsed=cat.wstring();
            std::wstring err;
            if(!LoadCatalog(cat,err)){startupError=err;catalogLoaded=false;}
        }
        expectedHash=ReadExpectedHash(base/L"expected-wim.sha256");
        profileIdx=catalogLoaded?g_cat.defaultProfile():0;
        // language defaults
        computerName=L"COREX";langChoice=0;tzChoice=0;autoLogon=true;
    }
    sky=std::make_unique<Bitmap>((base/L"summit.jpg").c_str());
    glass=std::make_unique<Bitmap>((base/L"glass.jpg").c_str());
    if(catalogLoaded){
        BuildUiModules();
        if(profileIdx<0||profileIdx>=(int)g_cat.profiles.size())profileIdx=g_cat.defaultProfile();
        if(live){
            shellIdx=shellIndexOf(g_cat.profiles[profileIdx].shellMode);
            if(shellIdx<0)shellIdx=shellIndexOf(g_cat.defaultShell);
            if(shellIdx<0)shellIdx=0;
            RecomputeSelection();
        } else {
            shellIdx=shellIndexOf(g_cat.profiles[profileIdx].shellMode);
            if(shellIdx<0)shellIdx=shellIndexOf(g_cat.defaultShell);
            if(shellIdx<0)shellIdx=0;
            RecomputeSelection();
        }
    }

    if(render){
        page=std::clamp(renderPage,0,7);
        if(page==6){page=5;confirmClean=true;confirmFocus=0;}
        else if(page==7){page=6;installing=true;failed=false;percent=42;status=L"Применение образа install.wim (индекс 1)…";
            logLines={L"Проверка SHA-256 install.wim…",L"SHA-256 install.wim: совпадает с эталоном",L"Разметка диска PhysicalDrive0…",L"Применение образа install.wim (индекс 1)…"};
        }
        if(confirmClean&&page==5){} // modal over summary
        Bitmap bmp(1280,800,PixelFormat32bppPARGB);
        {Graphics g(&bmp);View{g}.draw(1280,800);}
        CLSID id{};UINT count=0,size=0;GetImageEncodersSize(&count,&size);
        auto buf=std::make_unique<BYTE[]>(size);auto enc=reinterpret_cast<ImageCodecInfo*>(buf.get());
        GetImageEncoders(count,size,enc);
        for(UINT i=0;i<count;++i)if(wcscmp(enc[i].MimeType,L"image/png")==0)id=enc[i].Clsid;
        fs::remove(L"setup.png");
        return bmp.Save(L"setup.png",&id)==Ok?0:2;
    }
    WNDCLASSW cls{};cls.hInstance=instance;cls.lpszClassName=L"CoreXSetup";
    cls.lpfnWndProc=proc;cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);
    if(!RegisterClassW(&cls))return 1;
    int w=GetSystemMetrics(SM_CXSCREEN),h=GetSystemMetrics(SM_CYSCREEN);
    int cw=live?w:std::min(1180,w-32),ch=live?h:std::min(760,h-64);
    g_window=CreateWindowW(cls.lpszClassName,L"Core X   /   Установка",live?WS_POPUP:WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX,
        (w-cw)/2,(h-ch)/2,cw,ch,nullptr,nullptr,instance,nullptr);
    if(!g_window)return 2;
    ShowWindow(g_window,SW_SHOW);MSG msg{};

    while(GetMessageW(&msg,nullptr,0,0)>0){TranslateMessage(&msg);DispatchMessageW(&msg);}
    return 0;
}
}
int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,LPWSTR args,int){

    SetProcessDPIAware();ULONG_PTR token{};GdiplusStartupInput input;
    if(GdiplusStartup(&token,&input,nullptr)!=Ok)return 1;

    int st=run(instance,args?args:L"");sky.reset();glass.reset();GdiplusShutdown(token);
    return st;
}
