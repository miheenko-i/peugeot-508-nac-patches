#ifndef CLUSTER_508_DLT_MODE_H
#define CLUSTER_508_DLT_MODE_H
#include <stdint.h>
#include <string.h>

/* DLT v1. GEKI and its 546 context are the only input allowed here. */
enum mode { UNKNOWN, FULLSCREEN, WINDOW, POPUP };
static const char *const names[] = {"", "FULLSCREEN", "WINDOW", "POPUP"};

static enum mode extract(const unsigned char *p, size_t size, unsigned flags) {
    size_t extra = 4u * (!!(flags & 4u) + !!(flags & 8u) + !!(flags & 16u));
    if (!(flags & 1u) || size < extra + 10u) return UNKNOWN;
    const unsigned char *id = p + extra + 2;
    if (memcmp(id, "GEKI546", 7) || (id[7] && id[7] != ' ')) return UNKNOWN;
    p += extra + 10u;
    size -= extra + 10u;
    static const char key[] = "displayMode ";
    const size_t nk = sizeof(key)-1;
    enum mode result = UNKNOWN;
    for (size_t i = 0; i + nk < size; ++i) {
        if (p[i] != 'd' || memcmp(p+i, key, nk)) continue;
        size_t start = i+nk;
        for (enum mode m = FULLSCREEN; m <= POPUP; ++m) {
            size_t end = start + strlen(names[m]);
            if (end > size || memcmp(p+start, names[m], end-start)) continue;
            if (end < size && p[end] > 32 && p[end] != ',' && p[end] != ')') continue;
            if (result && result != m) return UNKNOWN;
            result = m;
        }
    }
    return result;
}

#endif
