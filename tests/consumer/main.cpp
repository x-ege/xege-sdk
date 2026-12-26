#include <graphics.h>
int main() {
    PIMAGE img = newimage(64, 64);
    if (!img) return 1;
    putpixel(13, 17, RED, img);
    const bool pass = getpixel(13, 17, img) == RED;
    delimage(img);
    return pass ? 0 : 2;
}
