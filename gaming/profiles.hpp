#pragma once
#include <algorithm>
#include <cstdint>

namespace cx {
enum class Mode : uint32_t { balanced, maximum, low_latency, battery, custom };
struct Cadence { uint32_t interval; bool sample; bool motion; };

// Only the shell's own work is affected. The foreground application keeps all its settings.
constexpr Cadence cadence(Mode mode, bool covered, bool animations, uint32_t custom) {
    if (covered) return {10000, false, false};
    switch(mode) {
        case Mode::maximum: return {10000, true, false};
        case Mode::low_latency: return {15000, false, false};
        case Mode::battery: return {30000, true, false};
        case Mode::custom: return {std::clamp(custom, 1000u, 60000u), true, animations};
        default: return {3000, true, animations};
    }
}
}
