#pragma once
#include <algorithm>
#include <cstdint>

namespace cx {
inline constexpr unsigned transitionMs=280;
// Solve x(t) for the approved cubic-bezier(.16,.76,.22,1) and evaluate y(t).
inline float transition(std::uint64_t ms) {
    if(!ms)return 0;
    if(ms>=transitionMs)return 1;
    const auto bez=[](float t,float a,float b) {
        const float u=1-t;
        return 3*u*u*t*a+3*u*t*t*b+t*t*t;
    };
    float x=float(ms)/transitionMs,lo=0,hi=1;
    for(int i=0;i<14;i++){
        float t=(lo+hi)*.5f;
        if(bez(t,.16f,.22f)<x)lo=t;else hi=t;
    }
    return bez((lo+hi)*.5f,.76f,1);
}
}
