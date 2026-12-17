#ifndef VIEW508_H
#define VIEW508_H
#include "map508.h"
/* Input comes only from the owning application for one CarPlay surface.
   No OS device access. The caller supplies confirmation of the negotiated
   descriptor and routes the resulting reports to that session only. */
enum action { START_SESSION, DOWN, MOTION, UP, FRAME, CANCEL, LEAVE };
struct view {
    struct tracker tracker;
    struct point active[2];
    unsigned n;
    int live, dirty;
};
enum result cp_event(struct view *v, enum action a, int32_t id,
                     int32_t fixed_x, int32_t fixed_y, uint8_t out[CP_REPORT]);
#endif
