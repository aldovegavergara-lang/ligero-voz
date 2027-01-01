/* Defensive sandbox checks, loopback only. No external host, no data. */
#include <arpa/inet.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <assert.h>
#include <stdio.h>
int main(int argc,char**argv){
 for(int i=0;i<2;i++)for(int c=0;c<2;c++){
  int family=i?AF_INET6:AF_INET;
  int fd=socket(family,SOCK_STREAM,0);
  if(fd<0){assert(errno==EPERM||errno==EACCES);continue;}
  struct sockaddr_in v4={.sin_len=sizeof(v4),.sin_family=AF_INET,.sin_port=htons(c),.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
  struct sockaddr_in6 v6={.sin6_len=sizeof(v6),.sin6_family=AF_INET6,.sin6_port=htons(c),.sin6_addr=IN6ADDR_LOOPBACK_INIT};
  struct sockaddr *addr=i?(void*)&v6:(void*)&v4;
  int result=c?connect(fd,addr,addr->sa_len):bind(fd,addr,addr->sa_len);
  assert(result==-1 && (errno==EPERM||errno==EACCES));close(fd);
 }
 for(int i=1;i<argc;i++){
  int f=open(argv[i],O_RDONLY);assert(f==-1 && (errno==EPERM||errno==EACCES));
 }
 puts("ok");
}
