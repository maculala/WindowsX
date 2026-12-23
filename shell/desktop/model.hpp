#pragma once
#include <algorithm>
#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace cx {
namespace fs = std::filesystem;
using std::wstring;
enum class Page { home, start, files, tasks, status, style, events, processes };
struct Entry {
    wstring name;
    fs::path path;
    bool folder{};
    uintptr_t task{};
    wstring detail;
};
struct Stats {
    uint64_t ram{}, disk{}, resident{};
    bool hasRam{}, hasDisk{}, hasResident{};
};
struct Platform {
    virtual std::vector<Entry> roots() = 0;
    virtual std::vector<Entry> tasks() = 0;
    virtual std::vector<Entry> processes(wstring& failure) = 0;
    virtual Stats stats() = 0;
    virtual ~Platform() = default;
};

struct Desktop {
    Platform& host;
    Page page = Page::home;
    fs::path directory;
    std::vector<Entry> rows;
    wstring error;
    int first = 0;
    bool violet = false;
    std::vector<Entry> events;
    void notify(wstring text) {
        events.insert(events.begin(),Entry{std::move(text),{},false});
        if(events.size()>32) events.pop_back();
    }
    explicit Desktop(Platform& h) : host(h) {}

    void show(Page next) {
        page = next;
        rows.clear();
        first = 0;
        error.clear();
        if (page == Page::processes) rows = host.processes(error);
        if (page == Page::tasks) rows = host.tasks();
        if (page == Page::events) rows = events;
        if (page != Page::files) return;
        if (directory.empty()) {
            rows = host.roots();
            return;
        }
        std::error_code ec;
        for (fs::directory_iterator i(directory, ec), end; !ec && i != end; i.increment(ec)) {
            std::error_code typeError;
            rows.push_back({i->path().filename().wstring(), i->path(), i->is_directory(typeError)});
        }
        if (ec) error = L"Не удалось прочитать папку. Проверьте права доступа.";
        std::sort(rows.begin(), rows.end(), [](const Entry& a, const Entry& b) {
            return a.folder != b.folder ? a.folder : a.name < b.name;
        });
    }
    void back() {
        if (page == Page::files && !directory.empty()) {
            directory = directory == directory.root_path() ? fs::path{} : directory.parent_path();
            show(Page::files);
        } else show(Page::home);
    }
    void scroll(int by, int visible) {
        first = std::clamp(first + by, 0, std::max(0, int(rows.size()) - visible));
    }
};
}
