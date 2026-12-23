#include "../shell/desktop/model.hpp"
#include "../shell/desktop/wallpaper.hpp"
#include <cassert>
#include "../shell/desktop/navigation.hpp"
#include "../shell/desktop/motion.hpp"
#include "../shell/desktop/layout.hpp"
#include "../gaming/profiles.hpp"
using namespace cx;

struct TestHost final : Platform {
    std::vector<Entry> roots() override { return {{L"Test",fs::current_path().root_path(),true}}; }
    std::vector<Entry> tasks() override { return {{L"Test",{},false,3}}; }
    std::vector<Entry> processes(wstring&) override { return {{L"Test",{},false,0,L"12 MiB"}}; }
    Stats stats() override {return {};}
};
int main(){
    static_assert(!cadence(Mode::balanced,true,true,3000).sample);
    static_assert(!cadence(Mode::low_latency,false,true,3000).motion);
    static_assert(cadence(Mode::custom,false,true,0).interval==1000);
    static_assert(cadence(Mode::custom,false,true,90000).interval==60000);
    constexpr auto wide=arrange(1921,1024,12,false);
    static_assert(wide.left.w+wide.right.w+36==1921);
    static_assert(wide.right.x==wide.left.x+wide.left.w+12);
    constexpr auto tall=arrange(1024,1201,10,true);
    static_assert(tall.right.y==10 && tall.left.y==tall.right.h+20);
    static_assert(tall.left.h+tall.right.h+30==1201);
    assert(transition(0)==0 && transition(280)==1 && transition(2000)==1);
    for(unsigned t=1;t<=transitionMs;t++)assert(transition(t)>=transition(t-1));
    assert(transition(140)>.85f && transition(140)<.99f);
    Workspaces desks;
    assert(!desks.select(-1) && !desks.select(4) && desks.visible(0));
    assert(desks.select(3) && !desks.visible(0) && desks.visible(3));
    Launcher menu;
    assert(menu.count==9 && menu.actionAt(0)==2);
    menu.move(-1);assert(menu.actionAt(menu.selection)==3 && menu.first()==5 && menu.rows()==4);
    menu.move(1);assert(menu.selection==0);
    for(auto term:{L"ТерМ",L"ЕРМИ",L"cmd",L"Terminal"}){
        menu.query=term;menu.filter();assert(menu.count==1 && menu.actionAt(0)==10);
    }
    menu.query=L"???";menu.filter();menu.move(1);assert(!menu.count&&!menu.actionAt(0));
    TestHost host;
    Desktop d(host);
    d.show(Page::files);
    assert(d.rows.size()==1 && d.rows[0].folder);
    d.directory=fs::current_path();
    d.show(Page::files);
    assert(!d.rows.empty() && d.error.empty());
    d.scroll(9999,1);
    assert(d.first==int(d.rows.size())-1);
    d.scroll(-9999,1);
    assert(d.first==0);
    d.directory=fs::current_path().root_path();
    d.back();
    assert(d.directory.empty() && d.rows.size()==1);
    d.directory=fs::current_path()/"missing-corex-test-folder";
    d.show(Page::files);
    assert(!d.error.empty());
    d.show(Page::tasks);
    assert(d.rows.size()==1 && d.rows.front().task==3 && d.error.empty());
    d.back();
    assert(d.page==Page::home);
    d.show(Page::processes);
    assert(d.rows.size()==1 && d.rows[0].detail==L"12 MiB");
    for(int i=0;i<50;++i) d.notify(std::to_wstring(i));
    d.show(Page::events);
    assert(d.rows.size()==32 && d.rows.front().name==L"49");
    History h;
    h.push(200,20);
    assert(h.count==0);
    h.push(300,45);
    assert(h.values.back()==.75f);
    h.push(300,45);
    assert(h.count==1);
    for(unsigned i=4;i<55;++i) h.push(i*100,i*10+5);
    assert(h.count==24 && h.values.back()>.89f);
}
