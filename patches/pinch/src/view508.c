#include "view508.h"

static enum result deactivate(struct view *v,uint8_t out[CP_REPORT]) {
    enum result result=cp_frame(&v->tracker,0,0,0,out);
    *v=(struct view){0};
    return result;
}

enum result cp_event(struct view *v, enum action a, int32_t id,
                     int32_t fixed_x, int32_t fixed_y, uint8_t out[CP_REPORT]){
    if(a==START_SESSION){
        /* Only after a confirmed idle boundary and descriptor negotiation. */
        if(v->live) return deactivate(v,out);
        *v=(struct view){.live=1};
        return cp_frame(&v->tracker,1,0,0,out);
    }
    if(!v->live) return BLOCK;
    if(a==CANCEL || a==LEAVE) return deactivate(v,out);
    if(a==FRAME){
        if(!v->dirty) return QUIET;
        v->dirty=0;
        enum result result=cp_frame(&v->tracker,1,v->active,v->n,out);
        if(!v->tracker.ready) *v=(struct view){0};
        return result;
    }
    if(id<0) return deactivate(v,out);
    unsigned slot=0;
    while(slot<v->n && v->active[slot].id!=id) ++slot;
    if(a==UP){
        if(slot==v->n) return deactivate(v,out);
        v->active[slot]=v->active[--v->n];
        v->active[v->n]=(struct point){0};
    } else {
        if(fixed_x<0 || fixed_y<0 || fixed_x>=CP_WIDTH*256 || fixed_y>=CP_HEIGHT*256)
            return deactivate(v,out);
        if(a==DOWN){
            if(v->n>=2 || slot!=v->n) return deactivate(v,out);
            ++v->n;
        } else if(a!=MOTION || slot==v->n) return deactivate(v,out);
        v->active[slot]=(struct point){id,fixed_x/256,fixed_y/256};
    }
    v->dirty=1;
    return QUIET;
}
