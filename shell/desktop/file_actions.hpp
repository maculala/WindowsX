#pragma once
#include "model.hpp"

namespace cx {
// User data operations never replace an existing destination.
struct Clipboard {
    fs::path file;
    bool select(const Entry& e) {
        std::error_code ec;
        if(e.folder || e.task || !fs::is_regular_file(fs::symlink_status(e.path,ec)) || ec) return false;
        file=e.path;
        return true;
    }
    bool copyTo(const fs::path& directory,std::error_code& ec) const {
        if(file.empty() || directory.empty()) {
            ec=std::make_error_code(std::errc::invalid_argument);
            return false;
        }
        auto status=fs::symlink_status(file,ec);
        if(ec || !fs::is_regular_file(status)) return false;
        return fs::copy_file(file,directory/file.filename(),fs::copy_options::none,ec);
    }
    static bool createFolder(const fs::path& directory,std::error_code& ec) {
        if(directory.empty()) return false;
        for(int i=1;i<=100;i++){
            wstring name=L"Новая папка";
            if(i>1) name+=L" ("+std::to_wstring(i)+L")";
            if(fs::create_directory(directory/name,ec)) return true;
            if(ec && ec!=std::errc::file_exists) return false;
            ec.clear();
        }
        ec=std::make_error_code(std::errc::file_exists);
        return false;
    }
};
}
