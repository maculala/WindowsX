#pragma once
#include <array>
#include <string>
#include <string_view>

namespace cx {
struct Workspaces {
    static constexpr int count=4;
    int current=0;
    bool select(int n) {
        if(n<0 || n>=count || n==current)return false;
        current=n;return true;
    }
    bool visible(int space)const{return space==current;}
};
struct Launcher {
    static constexpr int appIds[]={2,16,11,10,17,5,4,18,3};
    static constexpr const wchar_t* appNames[]={L"Файлы",L"Настройки",L"Процессы",L"Терминал",
        L"Игры",L"Оформление",L"Система",L"Уведомления",L"Окна"};
    static constexpr const wchar_t* aliases[]={L"files",L"settings",L"processes",L"terminal cmd",
        L"gaming",L"appearance",L"system",L"notifications",L"windows"};
    static constexpr const wchar_t* shortcuts[]={L"F2",L"F6",L"F9",L"",L"F7",L"F5",L"F4",L"F8",L"F3"};
    static constexpr int size=std::size(appIds);
    static_assert(size==std::size(aliases)&&size==std::size(appNames)&&size==std::size(shortcuts));
    std::wstring query;
    std::array<int,size> indices{};
    int count=0,selection=0;
    Launcher(){filter();}
    // The built-in catalog is bilingual. Do not rely on the host's default locale.
    static wchar_t fold(wchar_t c){
        if(c>=L'A'&&c<=L'Z')return c-L'A'+L'a';
        if(c>=L'А'&&c<=L'Я')return c-L'А'+L'а';
        return c==L'Ё'?L'ё':c;
    }
    bool contains(std::wstring_view name)const{
        for(size_t i=0;i+query.size()<=name.size();++i){
            size_t j=0;
            while(j<query.size()&&fold(query[j])==fold(name[i+j]))++j;
            if(j==query.size())return true;
        }
        return false;
    }
    void filter(){
        count=selection=0;
        for(int i=0;i<size;i++)if(contains(appNames[i])||contains(aliases[i]))indices[count++]=i;
    }
    static constexpr int limit=4;
    int rows()const{return count>limit?limit:count;}
    int first()const{return selection>=limit?selection-limit+1:0;}
    void move(int delta){if(count)selection=(selection+delta+count)%count;}
    int actionAt(int row)const{return row>=0&&row<count?appIds[indices[row]]:0;}
};
}
