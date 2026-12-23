#pragma once
#include <algorithm>
namespace cx {
struct Area {int x,y,w,h;};
struct PairLayout {Area left,right;};
inline constexpr PairLayout arrange(int width,int height,int gap,bool swap) {
    const bool horizontal=width>=2*580+gap*3;
    int a=(width-3*gap)/2, b=(height-3*gap)/2;
    Area first{gap,gap,horizontal?a:width-2*gap,horizontal?height-2*gap:b};
    Area second=horizontal?Area{a+2*gap,gap,width-3*gap-a,height-2*gap}
                          :Area{gap,b+2*gap,width-2*gap,height-3*gap-b};
    return swap?PairLayout{second,first}:PairLayout{first,second};
}
}
