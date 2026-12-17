/* 508 CarPlay window for NAC 44.07.33.32. Wayland client, no evdev or OS input.
 * Use the original foreground permission and the display's existing HID sender. */
#include <stddef.h>
#include "../view508.h"

typedef struct ui {
    unsigned char first[32];
    const volatile uint8_t *enabled;
} ui;
struct hid;
struct hid_api {
    void *rest[18];
    int (*report)(struct hid *, unsigned, const uint8_t *, unsigned);
};
struct hid { const struct hid_api *api; };
struct client {
    uint8_t other[0x28c];
    struct hid *display;
};
_Static_assert(offsetof(ui,enabled)==32 && offsetof(struct hid_api,report)==72 &&
               offsetof(struct client,display)==0x28c, "wrong ABI");
/* Existing ARM-mode DIPO client getter on the sole checked build. */
static struct client *(*const carplay_client)(void)=(struct client *(*)(void))0x2d124u;
static struct {
    struct view view;
    void *window;
    int32_t x, y;
    unsigned has_touch, pointer_down;
} panel;
static void clear(void){ panel.view=(struct view){0}; panel.pointer_down=0; }
static void dispatch(ui *u, enum action action, int32_t id, int32_t x, int32_t y){
    uint8_t out[CP_REPORT];
    if (!u || !u->enabled || !*u->enabled) {clear();return;}
    if(panel.window!=u){panel.window=u; panel.view=(struct view){0};}
    struct view *v=&panel.view;
    if(!v->live){
        if(action!=DOWN) return;
        cp_event(v,START_SESSION,0,0,0,out);
    }
    enum result s=cp_event(v,action,id,x,y,out);
    /* This compositor may omit frame callbacks. Send each complete update
       immediately so even a down/up in one refresh remains a tap. */
    if(s==QUIET && v->dirty) s=cp_event(v,FRAME,0,0,0,out);
    if(s!=REPORT && s!=RELEASE) return;
    struct client *client=carplay_client();
    struct hid *dst=client?client->display:NULL;
    if(!dst || !dst->api || !dst->api->report || !*u->enabled ||
       dst->api->report(dst,0,out,CP_REPORT)!=0) clear();
}
void touch_down(ui *u, void *touch, unsigned serial, unsigned time, void *surface,
                int32_t id, int32_t x, int32_t y){
    if(!surface) return;
    if(panel.pointer_down)dispatch(u,CANCEL,0,0,0);
    panel.has_touch=1;
    panel.pointer_down=0;
    dispatch(u,DOWN,id,x,y);
}
void touch_motion(ui *u,void *touch,unsigned time,int32_t id,int32_t x,int32_t y){
    dispatch(u,MOTION,id,x,y);
}
void touch_up(ui *u,void *touch,unsigned serial,unsigned time,int32_t id){
    dispatch(u,UP,id,0,0);
}
void touch_cancel(ui *u,void *touch){dispatch(u,CANCEL,0,0,0);}
void pointer_motion(ui *u,void *pointer,unsigned time,int32_t x,int32_t y){
    if(panel.has_touch) return;
    panel.x=x;panel.y=y;
    if(panel.pointer_down) dispatch(u,MOTION,0,x,y);
}
void pointer_button(ui *u,void *pointer,unsigned serial,unsigned time,unsigned button,unsigned down){
    if(panel.has_touch) return;
    panel.pointer_down=(down!=0);
    dispatch(u,down?DOWN:UP,0,panel.x,panel.y);
}
void pointer_leave(ui *u,void *pointer,unsigned serial,void *surface){
    if(panel.pointer_down) dispatch(u,LEAVE,0,0,0);
    panel.pointer_down=0;
}
