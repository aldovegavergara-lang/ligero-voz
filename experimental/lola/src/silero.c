#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

// Same parameters and layout as app/vad.py. 64 previous samples, hidden and cell states.
static inline float sig(float x){return 1.f/(1.f+expf(-x));}
static void mat(const float *w, const float *x,float *y,int m,int n){
    cblas_sgemv(CblasRowMajor,CblasNoTrans,m,n,1,w,n,x,1,0,y,1);
}
float detect512(const float *weights,float *state,const int16_t *pcm){
    float input[640],a[4][129],b[4][129],z[258],wide[387],gate[512],recur[512];
    memcpy(input,state,64*sizeof(float));
    for(int i=0;i<512;i++) input[64+i]=pcm[i]/32768.f;
    memcpy(state,input+512,64*sizeof(float));
    for(int i=0;i<64;i++) input[576+i]=input[574-i];
    for(int t=0;t<4;t++){
        mat(weights,input+t*128,z,258,256);
        for(int j=0;j<129;j++) a[t][j]=sqrtf(z[j]*z[j]+z[j+129]*z[j+129]);
    }
    weights+=258*256;
    int width=4,channels=129;
    for(int layer=0;layer<4;layer++){
        int stride=(layer==0||layer==3)?1:2,out=stride==1?128:64;
        const float *bias=weights+out*channels*3;
        for(int t=0;t<width;t+=stride){
            for(int j=0;j<channels;j++) for(int k=0;k<3;k++){
                int idx=t+k-1;
                wide[3*j+k]=(idx<0||idx>=width)?0:a[idx][j];
            }
            mat(weights,wide,b[t/stride],out,channels*3);
            for(int j=0;j<out;j++) b[t/stride][j]=fmaxf(0,b[t/stride][j]+bias[j]);
        }
        weights=bias+out; channels=out; width/=stride;
        for(int i=0;i<width;i++) memcpy(a[i],b[i],out*sizeof(float));
    }
    float *h=state+64,*c=h+128;
    mat(weights,a[0],gate,512,128);weights+=512*128;
    mat(weights,h,recur,512,128);weights+=512*128;
    for(int j=0;j<512;j++) gate[j]+=recur[j]+weights[j]+weights[512+j];
    weights+=1024;
    float logit=weights[128];
    for(int j=0;j<128;j++){
        c[j]=sig(gate[128+j])*c[j]+sig(gate[j])*tanhf(gate[256+j]);
        h[j]=sig(gate[384+j])*tanhf(c[j]);
        logit+=weights[j]*fmaxf(0,h[j]);
    }
    return sig(logit);
}
