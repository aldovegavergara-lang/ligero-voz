#include <spawn.h>
#include <signal.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <sys/resource.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <limits.h>

// Private inherited channel. Only the two pinned engines are selectable.
// Engine streams travel through dedicated pipes, never through the supervisor.
static int transfer(int control,int *ends,int sending){
    union {struct cmsghdr align; char buf[CMSG_SPACE(2*sizeof(int))];} u={0};
    char ok='Y';
    struct iovec vec={&ok,1};
    struct msghdr msg={.msg_iov=&vec,.msg_iovlen=1,.msg_control=u.buf,.msg_controllen=sizeof u.buf};
    struct cmsghdr *c=CMSG_FIRSTHDR(&msg);
    if(sending){
        c->cmsg_level=SOL_SOCKET;c->cmsg_type=SCM_RIGHTS;c->cmsg_len=CMSG_LEN(2*sizeof(int));
        memcpy(CMSG_DATA(c),ends,2*sizeof(int));
        return sendmsg(control,&msg,0)==1;
    }
    if(recvmsg(control,&msg,0)!=1 || ok!='Y' || (msg.msg_flags&MSG_CTRUNC)) return 0;
    c=CMSG_FIRSTHDR(&msg);
    if(!c || c->cmsg_level!=SOL_SOCKET || c->cmsg_type!=SCM_RIGHTS || c->cmsg_len!=CMSG_LEN(2*sizeof(int))) return 0;
    memcpy(ends,CMSG_DATA(c),2*sizeof(int));
    for(int i=0;i<2;i++)fcntl(ends[i],F_SETFD,FD_CLOEXEC);
    return 1;
}
static int spawnFixed(const char *file,const char *arg,int in,int out,pid_t *pid) {
    posix_spawn_file_actions_t actions;posix_spawnattr_t attr;
    if(posix_spawn_file_actions_init(&actions)||posix_spawnattr_init(&attr))return 0;
    char *argv[]={(char*)file,(char*)arg,NULL};
    char *env[]={"PATH=/usr/bin:/bin","LANG=en_US.UTF-8",NULL};
    int rc=posix_spawnattr_setflags(&attr,POSIX_SPAWN_CLOEXEC_DEFAULT|POSIX_SPAWN_SETPGROUP)||
      posix_spawnattr_setpgroup(&attr,0)||
      posix_spawn_file_actions_adddup2(&actions,in,0)||
      (out<0?posix_spawn_file_actions_addopen(&actions,1,"/dev/null",O_WRONLY,0):posix_spawn_file_actions_adddup2(&actions,out,1))||
      posix_spawn_file_actions_addopen(&actions,2,"/dev/null",O_WRONLY,0)||
      posix_spawn_file_actions_addchdir_np(&actions,"/")||
      posix_spawn(pid,file,&actions,&attr,argv,env);
    posix_spawn_file_actions_destroy(&actions);posix_spawnattr_destroy(&attr);return !rc;
}
#ifdef SUPERVISOR
#include "paths.h"
int trustedLauncher(const char *);
int trustedPersonal(const char *);
static int reap(pid_t p){
    for(int i=0;i<350;i++){
        int status=0;
        pid_t k=waitpid(p,&status,WNOHANG);
        if(k==p)return 1;
        if(k<0 && errno!=EINTR)return 0;
        if(i==200)kill(-p,SIGTERM);
        if(i==325)kill(-p,SIGKILL);
        usleep(20000);
    }
    return 0;
}
int main(void){
    signal(SIGPIPE,SIG_IGN);
    struct rlimit zero={0,0};if(setrlimit(RLIMIT_CORE,&zero))return 2;
    int type=0;socklen_t len=sizeof type;
    if(getsockopt(0,SOL_SOCKET,SO_TYPE,&type,&len)!=0||type!=SOCK_STREAM)return 3;
    pid_t child=0;char command;
    while(read(0,&command,1)==1){
        if(command=='X'){
            if(child && !reap(child))return 5;
            child=0;if(write(0,"Y",1)!=1)return 4;continue;
        }
        if(child || (command!='P' && command!='C'))break;
        const char *path=command=='P'?PERSONAL "/iniciar":ADAPTIVE "/iniciar";
        if(!(command=='P'?trustedPersonal(PERSONAL):trustedLauncher(ADAPTIVE)))break;
        int in[2],out[2];
        if(pipe(in)||pipe(out))break;
        if(!spawnFixed(path,"--vivo",in[0],out[1],&child))break;
        close(in[0]);close(out[1]);
        int ends[2]={in[1],out[0]};
        int success=transfer(0,ends,1);
        close(in[1]);close(out[0]);
        if(!success)break;
    }
    if(child)reap(child);
    return 0;
}
#else
static pid_t pid;
int bootEngineService(const char *path){
    int s[2];if(socketpair(AF_UNIX,SOCK_STREAM,0,s))return -1;
    int ok=spawnFixed(path,NULL,s[1],-1,&pid);
    close(s[1]);
    if(!ok){close(s[0]);return -1;}
    fcntl(s[0],F_SETFD,FD_CLOEXEC);
    struct timeval tm={9,0};
    setsockopt(s[0],SOL_SOCKET,SO_RCVTIMEO,&tm,sizeof(tm));
    return s[0];
}
int startEngine(int ctl,int personal,int *fds){
    return write(ctl,personal?"P":"C",1)==1 && transfer(ctl,fds,0);
}
int endEngine(int ctl){
    char response=0;
    return write(ctl,"X",1)==1 && read(ctl,&response,1)==1 && response=='Y';
}
void finishService(int ctl){
    close(ctl);if(pid>0)waitpid(pid,NULL,0);
}
#endif

#ifndef SUPERVISOR
// An anonymous socket pair with no address or listener. Inherits the UI sandbox.
int startASR(const char *file,int *child){
    int pair[2];
    if(socketpair(AF_UNIX,SOCK_STREAM,0,pair))return -1;
    struct timeval timeout={4,0};
    if(setsockopt(pair[0],SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof timeout)||
       setsockopt(pair[0],SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof timeout)||
       fcntl(pair[0],F_SETFD,FD_CLOEXEC)<0||
       !spawnFixed(file,NULL,pair[1],pair[1],child)){
        close(pair[0]);close(pair[1]);return -1;
    }
    close(pair[1]);return pair[0];
}
void stopASR(int child){
    if(child<=0)return;
    int status;
    for(int i=0;i<50;i++){
        int r=waitpid(child,&status,WNOHANG);
        if(r==child||(r<0&&errno!=EINTR))return;
        usleep(5000);
    }
    kill(child,SIGKILL);
    while(waitpid(child,&status,0)<0&&errno==EINTR){}
}
#endif
