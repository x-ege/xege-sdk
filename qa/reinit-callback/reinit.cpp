#include <graphics.h>
#include <ege/egecontrolbase.h>
#include <cstdio>
using namespace ege;
static void mark(const char* s) { std::puts(s); std::fflush(stdout); }
class Callback final : public egeControlBase {
public:
    bool armed = false;
    bool finished = false;
    int onUpdate() override {
        if (!armed) return 0;
        armed = false;
        mark("callback-entered");
        closegraph();
        mark("callback-closegraph-returned");
        initgraph(360, 240, INIT_NOFORCEEXIT | INIT_RENDERMANUAL);
        mark("callback-initgraph-manual-returned");
        finished = true;
        return 0;
    }
};
int main() {
    mark("main-entered");
    initgraph(320, 200, INIT_NOFORCEEXIT);
    mark("initial-auto-window-ready");
    if (!IsWindowVisible(getHWnd())) return 2;
    {
        Callback callback;
        callback.armed = true;
        mark("delay-ms-entered");
        delay_ms(100);
        mark("delay-ms-returned");
        if (!callback.finished || !IsWindowVisible(getHWnd())) return 3;
        mark("reinitialized-window-visible");
    }
    closegraph();
    mark("normal-exit");
    return 0;
}
