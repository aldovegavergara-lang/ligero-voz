#include "trust.h"
#include <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>
#include <stdio.h>
static int check(const char *name,const char *expected){
 int fd=open(name,O_RDONLY|O_NOFOLLOW_ANY|O_NONBLOCK);
 struct stat s;
 if(fd<0)return 1;
 if(fstat(fd,&s)||!S_ISREG(s.st_mode)||s.st_uid!=getuid()||(s.st_mode&022)||s.st_nlink!=1){
  close(fd);
  return 1;
 }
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

#include <sandbox.h>
#include <sys/resource.h>
int restrictUI(void) {
 struct rlimit r = {0,0};
 if(setrlimit(RLIMIT_CORE,&r)) return -1;
 return sandbox_init("(version 1)(allow default)(deny network*)" LOLA_SOCKET_RULE "(deny mach-lookup (global-name \"com.apple.analyticsd\") (global-name \"com.apple.analyticsd.messagetracer\") (global-name \"com.apple.nsurlsessiond\") (global-name \"com.apple.nsurlsessiond_privileged\") (global-name \"com.apple.networkd\"))",0,0);
}
int trustedLauncher(const char *root){
 struct stat st;
 if(lstat(root,&st)|| !S_ISDIR(st.st_mode)|| st.st_uid!=getuid() || (st.st_mode & 077))return 0;
 char path[4096];
 if(snprintf(path,sizeof path,"%s/iniciar",root)>=(int)sizeof path || check(path,LOLA_LAUNCH))return 0;
 if(snprintf(path,sizeof path,"%s/previo",root)>=(int)sizeof path || check(path,LOLA_CHECK))return 0;
 if(snprintf(path,sizeof path,"%s/manifest.json",root)>=(int)sizeof path || check(path,LOLA_MANIFEST))return 0;
 return 1;
}

#ifdef SUPERVISOR
int trustedPersonal(const char *root){
 struct stat st;
 if(lstat(root,&st)|| !S_ISDIR(st.st_mode)|| st.st_uid!=getuid() || (st.st_mode & 077))return 0;
 char path[4096];
 if(snprintf(path,sizeof path,"%s/iniciar",root)>=(int)sizeof path || check(path,PERSONAL_LAUNCH))return 0;
 if(snprintf(path,sizeof path,"%s/previo",root)>=(int)sizeof path || check(path,PERSONAL_CHECK))return 0;
 if(snprintf(path,sizeof path,"%s/manifest.json",root)>=(int)sizeof path || check(path,PERSONAL_MANIFEST))return 0;
 return 1;
}

#endif
