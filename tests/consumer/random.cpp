#include <graphics.h>
#include <climits>
#include <cstddef>
#include <random>

// Independent consumer regression: execute against the installed archive,
// not source-built objects. Check seed, mixed public calls, and LP64/LLP64.
int main() {
    constexpr unsigned int seed = 123456789u;
    std::mt19937 ref(seed);
    if (ege::randomize(seed) != seed) return 1;
    // EGE 25.11 Windows skips one word at the first reseeded state boundary.
    // Count individual raw draws, including the mixed public entry points.
    std::size_t word_index = 0;
    const auto next = [&] {
        if (word_index++ == std::mt19937::state_size - 1) ref.discard(1);
        return ref();
    };
    for (int i = 0; i < 1000; ++i) {
        const auto raw = next();
        if (ege::random(0) != raw) return 2;
        const double fraction = static_cast<double>(next()) / 4294967296.0;
        const double actual = ege::randomf();
        if (actual != fraction || actual < 0 || actual >= 1) return 3;
        const auto bounded = static_cast<unsigned int>(
            static_cast<double>(next()) / 4294967296.0 * UINT_MAX);
        if (ege::random(UINT_MAX) != bounded) return 4;
    }
    return 0;
}
