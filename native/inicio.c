#include <Python.h>
#include <mach-o/dyld.h>
#include <sys/param.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#define OK(expr) do{PyStatus status=(expr);if(PyStatus_Exception(status))Py_ExitStatusException(status);}while(0)
static int addpath(PyConfig *cfg,const char *root,const char *part){
 char path[MAXPATHLEN];
 if(snprintf(path,sizeof(path),"%s/env/lib/python3.12/%s",root,part)>=(int)sizeof(path))return 1;
 wchar_t *w=Py_DecodeLocale(path,NULL);
 if(!w)return 1;
 OK(PyWideStringList_Append(&cfg->module_search_paths,w));
 PyMem_RawFree(w);
 return 0;
}
int main(int argc,char **argv){
 char self[MAXPATHLEN],real[MAXPATHLEN],root[MAXPATHLEN];uint32_t n=sizeof(self);
 if(_NSGetExecutablePath(self,&n)||!realpath(self,real))return 77;
 strcpy(root,real);
 for(int i=0;i<3;i++){char *p=strrchr(root,'/'); if(!p)return 77; *p=0;}
 int i=1;
 while(i<argc && (!strcmp(argv[i],"-B")||!strcmp(argv[i],"-S")||!strcmp(argv[i],"-u")||!strcmp(argv[i],"-I")))i++;
 if(i==argc||strncmp(argv[i],root,strlen(root)))return 77;
 const char *entry=argv[i]+strlen(root);
 if(strcmp(entry,"/runner.py")&&strcmp(entry,"/env/boot.py"))return 77;
 if(!strcmp(entry,"/env/boot.py")){
  if(i+1>=argc||strncmp(argv[i+1],root,strlen(root)))return 77;
  const char *file=argv[i+1]+strlen(root);
  if(strcmp(file,"/app/sesion.py")&&strcmp(file,"/app/piloto.py")&&strcmp(file,"/app/stt.py")&&strcmp(file,"/app/lm.py")&&strcmp(file,"/app/texto.py"))return 77;
 }
 PyPreConfig pre; PyPreConfig_InitIsolatedConfig(&pre);pre.utf8_mode=1;OK(Py_PreInitialize(&pre)); PyConfig cfg;
 PyConfig_InitIsolatedConfig(&cfg);
 cfg.site_import=0; cfg.write_bytecode=0; cfg.parse_argv=0; cfg.buffered_stdio=0; cfg.module_search_paths_set=1;
 OK(PyConfig_SetBytesString(&cfg,&cfg.home,root));
 OK(PyConfig_SetBytesString(&cfg,&cfg.executable,real));
 OK(PyConfig_SetBytesString(&cfg,&cfg.run_filename,argv[i]));
 OK(PyConfig_SetBytesArgv(&cfg,argc-i,argv+i));
 if(addpath(&cfg,root,"runtime")||addpath(&cfg,root,"runtime/lib-dynload"))return 77;
 OK(Py_InitializeFromConfig(&cfg));
 PyConfig_Clear(&cfg);
 return Py_RunMain();
}
