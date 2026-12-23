
#pragma once
#include <array>
#include <cstdint>
#include <algorithm>
namespace cx {
// A missing or first CPU interval is never a measured zero.
struct History {
    std::array<float,24> values{};
    size_t count{};
    uint64_t previous{}, idle{};
    void push(uint64_t total,uint64_t rest) {
        if(previous && total>previous && rest>=idle && rest-idle<=total-previous){
            std::move(values.begin()+1,values.end(),values.begin());
            values.back()=1.f-float(rest-idle)/float(total-previous);
            count=std::min(count+1,values.size());
        }
        previous=total; idle=rest;
    }
};
}
