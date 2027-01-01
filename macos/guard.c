#include <sandbox.h>
#include <sys/resource.h>
int restrictUI(void) {
 struct rlimit r = {0,0};
 if(setrlimit(RLIMIT_CORE,&r)) return -1;
 return sandbox_init("(version 1)(allow default)(deny network*)",0,0);
}
