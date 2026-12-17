#include "view508.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static const struct sample {enum action a; int id,x,y; enum result want;} samples[]={
    {START_SESSION,0,0,0,QUIET},
    {DOWN,31,750,386,QUIET}, {DOWN,47,1170,386,QUIET}, {FRAME,0,0,0,REPORT},
    {MOTION,47,1310,386,QUIET}, {MOTION,31,610,386,QUIET}, {FRAME,0,0,0,REPORT},
    {UP,31,0,0,QUIET}, {FRAME,0,0,0,REPORT},
    {MOTION,47,1300,400,QUIET}, {FRAME,0,0,0,REPORT},
    {UP,47,0,0,QUIET}, {FRAME,0,0,0,RELEASE}
};
int main(void){
    struct view v={0};
    uint8_t out[CP_REPORT]={0};
    unsigned sent=0;
    for(unsigned i=0;i<sizeof(samples)/sizeof(samples[0]);++i){
        const struct sample *s=&samples[i];
        enum result result=cp_event(&v,s->a,s->id,s->x*256+95,s->y*256+2,out);
        assert(result==s->want);
        if(result==REPORT || result==RELEASE){
            assert(out[0]==0 && out[6]==1);
            assert(out[1]==(sent<2) && out[7]==(sent<4));
            if(sent==1){
                assert((out[2]+out[3]*256)==610 && (out[8]+out[9]*256)==1310);
            }
            printf("frame %u | contacts %d | ",++sent,out[1]+out[7]);
            for(unsigned k=0;k<sizeof(out);++k) printf("%02x",out[k]);
            puts("");
        }
    }
    assert(sent==5);
    for(int test=0;test<7;++test){
        memset(&v,0,sizeof(v));
        assert(cp_event(&v,DOWN,0,0,0,out)==BLOCK);
        assert(cp_event(&v,START_SESSION,0,0,0,out)==QUIET);
        assert(cp_event(&v,DOWN,0,0,0,out)==QUIET);
        assert(cp_event(&v,DOWN,1,600,600,out)==QUIET);
        assert(cp_event(&v,FRAME,0,0,0,out)==REPORT);
        assert(cp_event(&v,FRAME,0,0,0,out)==QUIET);
        const struct sample fail[]={{LEAVE,0,0,0,RELEASE},{CANCEL,0,0,0,RELEASE},
            {DOWN,2,0,0,RELEASE},{UP,4,0,0,RELEASE},{MOTION,8,0,0,RELEASE},
            {MOTION,0,-1,0,RELEASE},{DOWN,0,0,0,RELEASE}};
        const struct sample *b=&fail[test];
        assert(cp_event(&v,b->a,b->id,b->x,b->y,out)==b->want);
        assert(!out[1] && !out[7] && !v.live);
        assert(cp_event(&v,FRAME,0,0,0,out)==BLOCK);
        assert(cp_event(&v,MOTION,0,0,0,out)==BLOCK);
    }
    puts("view: 5 frames + 7 stop cases OK");
    return 0;
}
