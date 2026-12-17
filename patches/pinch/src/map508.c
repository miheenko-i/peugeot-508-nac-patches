#include "map508.h"

/* Candidate USB HID Digitizers schema for lab tests. Two fixed logical
   Finger collections. Per finger: transducer index, Touch + 7 bits of
   padding, two little-endian axes. The display bounds match the NAC fields. */
#define AXIS(usage, max) 0x09, usage, 0x26, (max)&255, (max)>>8, 0x81, 0x02
#define FINGER \
    0x05, 0x0d, 0x09, 0x22, 0xa1, 0x02, \
    0x15, 0, 0x25, 1, 0x95, 1, \
    0x09, 0x38, 0x75, 8, 0x81, 2, \
    0x09, 0x33, 0x75, 1, 0x81, 2, \
    0x95, 7, 0x81, 3, \
    0x05, 1, 0x75, 16, 0x95, 1, AXIS(0x30, CP_WIDTH), AXIS(0x31, CP_HEIGHT), 0xc0
const uint8_t cp_descriptor[] = {0x05,13,0x09,4,0xa1,1,FINGER,FINGER,0xc0};
const unsigned cp_descriptor_size = sizeof cp_descriptor;
#undef FINGER
#undef AXIS

static void put16(uint8_t *out, int32_t n) {
    out[0]=(uint8_t)n;
    out[1]=(uint8_t)(n >> 8);
}

static void encode(const struct tracker *t, uint8_t out[CP_REPORT]) {
    for(unsigned i=0; i<2; ++i){
        uint8_t *p = out + 6*i;
        p[0]=(uint8_t)i;
        p[1]=t->down[i];
        put16(p+2,t->slot[i].x);
        put16(p+4,t->slot[i].y);
    }
}

/* A release keeps the previous coordinates for that one report. */
static enum result stop(struct tracker *t, int idle, uint8_t out[CP_REPORT]) {
    int active=t->down[0] || t->down[1];
    t->down[0]=t->down[1]=0;
    if(active) encode(t,out);
    *t=(struct tracker){.ready=(uint8_t)idle};
    return active ? RELEASE : (idle ? QUIET : BLOCK);
}

enum result cp_frame(struct tracker *t,int owns,const struct point *points,
                     unsigned count,uint8_t out[CP_REPORT]){
    if(!owns || count>2 || (count && !points)) return stop(t,0,out);
    if(!count) return stop(t,1,out);
    if(!t->ready) return BLOCK;
    if(count==2 && points[0].id==points[1].id) return stop(t,0,out);
    struct tracker next=*t;
    next.down[0]=next.down[1]=0;
    for(unsigned i=0;i<count;++i){
        struct point p=points[i];
        if(p.id<0 || p.x<0 || p.x>=CP_WIDTH || p.y<0 || p.y>=CP_HEIGHT)
            return stop(t,0,out);
        unsigned slot=0;
        while(slot<2 && !(t->down[slot] && t->slot[slot].id==p.id)) ++slot;
        if(slot==2){
            /* Never recycle a released index in the same frame. */
            slot=0;
            while(slot<2 && (t->down[slot] || next.down[slot])) ++slot;
            if(slot==2) return stop(t,0,out);
        }
        next.slot[slot]=p;
        next.down[slot]=1;
    }
    encode(&next,out);
    for(unsigned i=0;i<2;++i)
        if(!next.down[i]) next.slot[i]=(struct point){0};
    *t=next;
    return REPORT;
}
