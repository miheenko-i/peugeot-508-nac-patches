/* Pure state machine. Inputs are complete frames owned by the CarPlay surface. */
#ifndef MAP508_H
#define MAP508_H
#include <stdint.h>
enum { CP_WIDTH = 1920, CP_HEIGHT = 720, CP_REPORT = 12 };
struct point { int32_t id; int32_t x, y; };
struct tracker {
    struct point slot[2];
    uint8_t down[2];
    uint8_t ready;
};
enum result { QUIET, REPORT, RELEASE, BLOCK };
/* Start from {0}. A visible, focused empty frame arms a new session.
   An invalid frame or loss of focus requires an empty frame to re-arm.
   Output is valid only on REPORT or RELEASE. Call once per complete frame. */
enum result cp_frame(struct tracker *t, int owns, const struct point *points,
                     unsigned count, uint8_t out[CP_REPORT]);
extern const uint8_t cp_descriptor[];
extern const unsigned cp_descriptor_size;
#endif
