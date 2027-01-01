#include <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>
#include <stdio.h>
static int check(const char *name,const char *expected){
 int fd=open(name,O_RDONLY|O_NOFOLLOW_ANY|O_NONBLOCK);
 struct stat s;
 if(fd<0||fstat(fd,&s)||!S_ISREG(s.st_mode)||s.st_uid!=getuid()||(s.st_mode&022)||s.st_nlink!=1)return 1;
 unsigned char buf[65536],hash[32];char hex[65];ssize_t n;
 CC_SHA256_CTX ctx;
 CC_SHA256_Init(&ctx);
 while((n=read(fd,buf,sizeof buf))>0)CC_SHA256_Update(&ctx,buf,n);
 close(fd);
 if(n<0)return 1;
 CC_SHA256_Final(hash,&ctx);
 for(int i=0;i<32;i++)snprintf(hex+i*2,3,"%02x",hash[i]);
 return strcmp(hex,expected);
}
#include <fts.h>
#include <errno.h>
static int tree(int expected){
 char *paths[]={"env",NULL};
 FTS *ft=fts_open(paths,FTS_PHYSICAL|FTS_NOCHDIR,NULL);
 if(!ft)return 1;
 FTSENT *p;
 while((p=fts_read(ft))){
  if(p->fts_info==FTS_DP)continue;
  if(p->fts_info!=FTS_D && p->fts_info!=FTS_F)return 1;
  if(p->fts_statp->st_uid!=getuid() || p->fts_statp->st_mode&022)return 1;
  if(--expected<0)return 1;
 }
 int bad=errno || expected;
 return fts_close(ft) || bad;
}
int main(void){
#include "lista.h"
 return 0;
}
