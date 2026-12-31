#include <graphics.h>
#include <algorithm>
#include <cstdio>

namespace {
constexpr int Width = 320;
constexpr int Height = 64;

struct Canvas {
    ege::PIMAGE image = ege::newimage(Width, Height);
    Canvas()
    {
        ege::setbkcolor(BLACK, image);
        ege::cleardevice(image);
        ege::setfont(26, 0, L"Arial", image);
        ege::settextcolor(WHITE, image);
        ege::setcolor(WHITE, image);
        ege::setbkmode(TRANSPARENT, image);
    }
    ~Canvas() { ege::delimage(image); }
};
}

int main()
{
    if (ege::getcodepage() != EGE_CODEPAGE_ANSI) {
        std::fputs("Unexpected default Windows code page\n", stderr);
        return 1;
    }

#ifdef EGE_TEST_UTF8
    const char text[] = "中文";
    const wchar_t wide[] = L"中文";
    const unsigned char bytes[] = {0xe4, 0xb8, 0xad, 0xe6, 0x96, 0x87, 0};
    ege::setcodepage(EGE_CODEPAGE_UTF8);
#elif defined(EGE_TEST_CP1252)
    // The explicit execution charset is independent of the runner's ACP.
    const char text[] = "café";
    const wchar_t wide[] = L"café";
    const unsigned char bytes[] = {'c', 'a', 'f', 0xe9, 0};
    ege::setcodepage(1252);
#else
    // Default ACP is runner-specific; do not assume Chinese or CP1252.
    // ASCII is representable across Windows ANSI code pages.
    const char text[] = "ANSI";
    const wchar_t wide[] = L"ANSI";
    const unsigned char bytes[] = {'A', 'N', 'S', 'I', 0};
    std::printf("Default ANSI code page: %u\n", static_cast<unsigned>(GetACP()));
#endif
    if (sizeof(text) != sizeof(bytes) ||
        !std::equal(bytes, bytes + sizeof(bytes),
                    reinterpret_cast<const unsigned char*>(text))) {
        std::fputs("Incorrect compiler execution encoding\n", stderr);
        return 2;
    }

    Canvas expected;
    Canvas actual;
    ege::outtextxy(4, 4, wide, expected.image);
    ege::outtextxy(4, 4, text, actual.image);
    const auto* a = ege::getbuffer(expected.image);
    const auto* b = ege::getbuffer(actual.image);
    const auto marked = std::count_if(a, a + Width * Height,
        [](ege::color_t color) { return (color & 0xffffffu) != 0; });
    if (marked <= 20 || !std::equal(a, a + Width * Height, b)) {
        std::fputs("Narrow/wide text pixels differ\n", stderr);
        return 3;
    }
    std::puts("MSVC consumer charset contract passed");
    return 0;
}
