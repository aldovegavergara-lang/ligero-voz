#include <assert.h>
#include <errno.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <stdio.h>
#include <signal.h>
int restrictUI(void);
int startASR(const char *,int *);
void stopASR(int);
int main(int argc,char**argv){
    assert(argc==2);
    signal(SIGPIPE,SIG_IGN);
    assert(restrictUI()==0);
    struct sockaddr_in addr={.sin_len=sizeof addr,.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    int fd=socket(AF_INET,SOCK_STREAM,0);
    assert(fd<0||bind(fd,(struct sockaddr*)&addr,sizeof addr)<0);
    assert(errno==EPERM||errno==EACCES);
    if(fd>=0)close(fd);
    puts("Loopback bind denied");
    for(int i=0;i<3;i++){
        int child=0;
        fd=startASR(argv[1],&child);
        assert(fd>=0&&child>0);
        unsigned char reply[5];
        assert(recv(fd,reply,5,MSG_WAITALL)==5&&reply[3]==1&&reply[4]==1);
        unsigned int frame=htonl(i==0?928001:i==1?1:8192);
        assert(write(fd,&frame,4)==4);
        if(i==1)assert(write(fd,"x",1)==1);
        shutdown(fd,SHUT_WR);
        assert(read(fd,reply,5)==0);
        close(fd);
        stopASR(child);
        assert(kill(child,0)<0&&errno==ESRCH);
    }
    puts("Oversized, short, truncated frames closed. Three children reaped.");
}
