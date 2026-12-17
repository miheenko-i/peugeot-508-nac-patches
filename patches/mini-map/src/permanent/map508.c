/* 508 personal map v1.0. Consume only two real GEKI modes for NACU 06.
 * No interface to the vehicle bus, framebuffer, service control or network.
 * All state and output are temporary. No generated display commands. */
#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#endif
#define _POSIX_C_SOURCE 200809L
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "../dlt_mode.h"

#ifdef LOCAL_508
#define ROOT "./"
#else
#define ROOT "/"
#endif
#define TMP ROOT "tmp/"
#define PROC ROOT "proc"
#define LOGDIR TMP "dltoffline"
#define MAPIN TMP "nacu06-view.dlt"
#define FEATURES ROOT "opt/nac-unchained/features/"
#define BASE FEATURES "06-aa-cluster-map/"
#define SELF FEATURES "508-personal-map/"
#define VIEWER BASE "nacu06-clustermap"
#define STATE TMP "map508.status"
enum { MAX_RECORD=1024, MAX_BATCH=8192, MAX_AGE=1200 };
static int status_fd;
static unsigned delivered, refused, rotated, ignored;
static enum mode last_sent;
static struct stat viewer, config, self;
static struct {
    unsigned char bytes[MAX_RECORD];
    size_t n;
    int64_t stamp, observed;
    enum mode mode;
} pending;
static struct {
    struct stat inode;
    unsigned char bytes[MAX_BATCH];
    size_t n;
} own;

static int64_t ms(clockid_t id) {
    struct timespec t;
    if (clock_gettime(id,&t)) exit(10);
    return (int64_t)t.tv_sec*1000 + t.tv_nsec/1000000;
}
static int same(const struct stat *a,const struct stat *b) {
    return a->st_dev==b->st_dev && a->st_ino==b->st_ino;
}
static int trusted(const struct stat *s) {
    return S_ISREG(s->st_mode) && s->st_uid==geteuid() && !(s->st_mode&0022)
        && s->st_nlink==1;
}
static int unchanged(const char *p,const struct stat *v) {
    struct stat st;
    return !lstat(p,&st) && trusted(&st) && same(v,&st) &&
        v->st_size==st.st_size && v->st_mtime==st.st_mtime;
}
static int no_marker(const char *p) {
    struct stat st;
    return lstat(p,&st)<0 && errno==ENOENT;
}
static int active(void) {
    return no_marker(BASE "DISABLED") && no_marker(SELF "DISABLED")
        && unchanged(VIEWER,&viewer) && unchanged(BASE "config",&config)
        && unchanged(SELF "map508",&self);
}
static void status(const char *state) {
    char buf[240];
    int n=snprintf(buf,sizeof(buf),
        "%s v1.0 pid=%ld sent=%u last=%s rejected=%u rotated=%u ignored=%u\n",
        state,(long)getpid(),delivered,last_sent?names[last_sent]:"none",refused,rotated,ignored);
    if (n>0 && (size_t)n<sizeof(buf) && pwrite(status_fd,buf,(size_t)n,0)==n)
        (void)ftruncate(status_fd,n);
}
static int decimal(const char *s) {
    return s[0] && strspn(s,"0123456789")==strlen(s) && strlen(s)<=10;
}
static int has_input(long pid,const struct stat *sink) {
    char p[112];
    struct stat st;
    snprintf(p,sizeof(p),PROC "/%ld/exe",pid);
    if (stat(p,&st) || !same(&st,&viewer)) return 0;
    snprintf(p,sizeof(p),PROC "/%ld/fd",pid);
    DIR *fds=opendir(p);
    if (!fds) return 0;
    int present=0;
    struct dirent *e;
    while ((e=readdir(fds))) {
        if (decimal(e->d_name) && !fstatat(dirfd(fds),e->d_name,&st,0) && same(&st,sink)) {
            present=1;
            break;
        }
    }
    closedir(fds);
    return present;
}

/* Check the documented application state only on a real change. An active
 * receiver means the native path takes precedence. No fixed PID or fd. */
static int receiver_ended(const struct stat *sink) {
    DIR *d=opendir(PROC);
    if (!d) return 0;
    long parent=0;
    struct dirent *e;
    while ((e=readdir(d))) {
        if (!decimal(e->d_name)) continue;
        char file[64],buf[112];
        snprintf(file,sizeof(file),"%.10s/stat",e->d_name);
        int fd=openat(dirfd(d),file,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);
        if (fd<0) continue;
        ssize_t k=read(fd,buf,sizeof(buf)-1);
        close(fd);
        if (k<=0) continue;
        buf[k]=0;
        char *q=strchr(buf,' ');
        if (!q || strncmp(q," (dlt-receive) ",15)) continue;
        char type;
        long owner;
        if (sscanf(q+15,"%c %ld",&type,&owner)!=2 || owner<2 || !has_input(owner,sink)) continue;
        if (type!='Z' || parent) {parent=0; break;}
        parent=owner;
    }
    closedir(d);
    return parent>1 && has_input(parent,sink);
}

static int filter_ok(void) {
    int fd=open(TMP "nacu06-view.flt",O_RDONLY|O_NONBLOCK|O_CLOEXEC|O_NOFOLLOW);
    if (fd<0) return 0;
    struct stat s;
    char b[10];
    int ok=!fstat(fd,&s) && trusted(&s) && read(fd,b,sizeof(b))==9 && !memcmp(b,"GEKI 546\n",9);
    close(fd);
    return ok;
}
static int current(int64_t tick) {
    int64_t dt=ms(CLOCK_REALTIME)-pending.stamp;
    return dt>=0 && dt<=MAX_AGE && tick>=pending.observed && tick-pending.observed<=MAX_AGE;
}
static int send_mode(void) {
    if (!active() || !filter_ok()) return 0;
    struct stat s,path;
    if (lstat(MAPIN,&s) || !trusted(&s) || s.st_size<0 ||
        s.st_size>(off_t)(MAX_BATCH-pending.n)) return 0;
    if (s.st_size && (!same(&s,&own.inode) || s.st_size!=(off_t)own.n)) return 0;
    if (!receiver_ended(&s)) return 0;
    int fd=open(MAPIN,O_RDWR|O_APPEND|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    if (fd<0) return 0;
    unsigned char check[MAX_BATCH];
    int valid=!fstat(fd,&path) && trusted(&path) && same(&path,&s) && s.st_size==path.st_size;
    if (valid && s.st_size) valid=pread(fd,check,own.n,0)==(ssize_t)own.n && !memcmp(check,own.bytes,own.n);
    if (!valid || lstat(MAPIN,&path) || !same(&path,&s) || s.st_size!=path.st_size ||
        !active() || !current(ms(CLOCK_MONOTONIC))) {
        close(fd); return 0;
    }
    ssize_t n=write(fd,pending.bytes,pending.n);
    int ok=n==(ssize_t)pending.n && !fstat(fd,&path) && path.st_size==s.st_size+n &&
        !lstat(MAPIN,&path) && same(&path,&s);
    close(fd);
    if (!ok) return 0;
    own.inode=s;
    memcpy(own.bytes+s.st_size,pending.bytes,pending.n);
    own.n=(size_t)s.st_size+pending.n;
    return 1;
}

static uint32_t little(const unsigned char *p) {
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static int64_t epoch_min, last_stamp;
static enum mode last_seen;
static void event(const unsigned char *h,size_t n) {
    if (n>MAX_RECORD) return;
    enum mode m=extract(h+20,n-20,h[16]);
    if (!m || little(h+8)>=1000000u) return;
    int64_t stamp=(int64_t)little(h+4)*1000+little(h+8)/1000;
    int64_t dt=ms(CLOCK_REALTIME)-stamp;
    if (stamp<epoch_min || stamp<last_stamp || dt<0 || dt>MAX_AGE) return;
    if (stamp-last_stamp<160 && last_seen==m) return;
    last_stamp=stamp; last_seen=m;
    /* A different, unsupported mode cancels any pending update. */
    pending.n=0;
    if (m!=WINDOW && m!=FULLSCREEN) { ++ignored; return; }
    memcpy(pending.bytes,h,n);
    pending.mode=m;
    pending.stamp=stamp;
    pending.observed=ms(CLOCK_MONOTONIC);
    pending.n=n;
}

struct source {
    int fd;
    off_t pos;
    struct stat st;
};
static int scan(struct source *src) {
    static unsigned char buf[131072];
    struct stat s;
    if (fstat(src->fd,&s) || !trusted(&s) || s.st_size<src->pos || s.st_size>8388608)
        return 0;
    while (s.st_size-src->pos>=20) {
        ssize_t n=pread(src->fd,buf,sizeof(buf),src->pos);
        if (n<0) return 0;
        size_t i=0;
        while (i+20<=(size_t)n) {
            const unsigned char *h=buf+i;
            size_t len=((size_t)h[18]<<8) + h[19];
            if (memcmp(h,"DLT\001",4) || (h[16]>>5)!=1 || len<4) return 0;
            if (i+16+len>(size_t)n) break;
            event(h,16+len);
            i+=16+len;
        }
        src->pos+=(off_t)i;
        if (!i || (size_t)n<sizeof(buf)) break;
    }
    return 1;
}

/* Observe the newest local trace, following replacements and second changes.
 * Never open other files or transfer trace content off the NAC. */
static void refresh(struct source *src) {
    static const char model[]="dlt_offlinetrace_########_######.dlt";
    DIR *dir=opendir(LOGDIR);
    if (!dir) return;
    char name[sizeof(model)]={0};
    struct dirent *e;
    while ((e=readdir(dir))) {
        const char *s=e->d_name;
        if (strlen(s)!=sizeof(model)-1) continue;
        size_t i=0;
        for (;model[i];++i)
            if (model[i]=='#' ? (s[i]<'0'||s[i]>'9') : model[i]!=s[i]) break;
        if (!model[i] && strcmp(s,name)>0) memcpy(name,s,sizeof(name));
    }
    struct stat info;
    if (name[0] && !fstatat(dirfd(dir),name,&info,AT_SYMLINK_NOFOLLOW) && trusted(&info) &&
        (src->fd<0 || !same(&src->st,&info))) {
        int next=openat(dirfd(dir),name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
        if (next>=0) {
            struct stat s;
            if (fstat(next,&s) || !trusted(&s) || !same(&s,&info)) close(next);
            else {
                if (src->fd>=0) {
                    (void)scan(src);
                    close(src->fd); ++rotated;
                }
                src->fd=next; src->pos=0; src->st=s;
            }
        }
    }
    closedir(dir);
}
static void reset_source(struct source *src) {
    if (src->fd>=0) close(src->fd);
    src->fd=-1;
    pending.n=0;
    last_seen=UNKNOWN; last_stamp=0;
    epoch_min=ms(CLOCK_REALTIME);
}

static int check_only(void) {
    struct stat s,d;
    if (lstat(VIEWER,&viewer) || !trusted(&viewer) ||
        lstat(BASE "config",&config) || !trusted(&config) ||
        lstat(LOGDIR,&d) || !S_ISDIR(d.st_mode) || d.st_uid!=geteuid() ||
        (d.st_mode&0022) || !no_marker(BASE "DISABLED")) return 2;
    if (!filter_ok() || lstat(MAPIN,&s) || !trusted(&s) || s.st_size) return 4;
    if (!receiver_ended(&s)) return 5;
    puts("CHECK_OK: verified viewer, input, trace directory and stopped reader");
    return 0;
}
int main(int argc,char **argv) {
    umask(077);
    if (argc==2 && !strcmp(argv[1],"--check")) return check_only();
    if (argc!=1) return 1;
    if (lstat(VIEWER,&viewer) || lstat(BASE "config",&config) ||
        lstat(SELF "map508",&self) || !active()) return 2;
    status_fd=open(STATE,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK,0600);
    struct stat st;
    if (status_fd<0 || fstat(status_fd,&st) || !trusted(&st) || (st.st_mode&0077)
        || flock(status_fd,LOCK_EX|LOCK_NB)) return 3;
    struct source src={.fd=-1};
    int64_t delta=ms(CLOCK_REALTIME)-ms(CLOCK_MONOTONIC);
    int64_t retry=0, next_poll=0, next_dir=0;
    reset_source(&src);
    status("READY");
    const struct timespec nap={.tv_nsec=100000000};
    for (;;) {
        int64_t now=ms(CLOCK_MONOTONIC);
        if (now>=next_poll) {
            if (!active()) break;
            next_poll=now+500;
            int64_t d=ms(CLOCK_REALTIME)-now;
            if (llabs(d-delta)>1000) {reset_source(&src); delta=d;}
        }
        if (now>=retry) {
            if (now>=next_dir) {refresh(&src);next_dir=now+260;}
            if (src.fd>=0 && !scan(&src)) {
                reset_source(&src); retry=now+5000;
                ++refused; status("INVALID_INPUT");
            }
        }
        if (pending.n) {
            if (!current(ms(CLOCK_MONOTONIC))) {pending.n=0; ++refused;status("SKIPPED");}
            else if (send_mode()) {
                last_sent=pending.mode; ++delivered; pending.n=0;
                status("ACTIVE");
            }
        }
        nanosleep(&nap,NULL);
    }
    if (src.fd>=0) close(src.fd);
    status("STOPPED");
    close(status_fd);
    return 0;
}
