#include <graphics.h>
#include <climits>
#include <random>

// Independent consumer regression: execute against the installed archive,
// not source-built objects. Check seed, mixed public calls, and LP64/LLP64.
int main() {
    constexpr unsigned int seed = 123456789u;
    std::mt19937 ref(seed);
    if (ege::randomize(seed) != seed) return 1;
    for (int i = 0; i < 1000; ++i) {
        const auto raw = ref();
        if (ege::random(0) != raw) return 2;
        const double fraction = static_cast<double>(ref()) / 4294967296.0;
        const double actual = ege::randomf();
        if (actual != fraction || actual < 0 || actual >= 1) return 3;
        const auto bounded = static_cast<unsigned int>(
            static_cast<double>(ref()) / 4294967296.0 * UINT_MAX);
        if (ege::random(UINT_MAX) != bounded) return 4;
    }
    return 0;
}
