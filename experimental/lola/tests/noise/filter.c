#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdint.h>
#include <string.h>
enum {N=512, H=256};
static void analysis(const int16_t *x, int len, int start, float *window, DSPSplitComplex *z, FFTSetup s){
    for(int j=0;j<N;j++){
        int t=start+j;
        z->realp[j]=(t>=0 && t<len ? x[t]:0)*window[j];
        z->imagp[j]=0;
    }
    vDSP_fft_zip(s,z,1,9,FFT_FORWARD);
}
int lite_filter(const int16_t *x,int n,int16_t *out,float strength){
    if(!x || !out || n<8192 || n>464000 || x==out)return 0;
    float win[N],r[N],i[N],overlap[H]={0},p[N]={0};
    DSPSplitComplex z={r,i};
    FFTSetup s=vDSP_create_fftsetup(9,kFFTRadix2);
    if(!s)return 0;
    for(int j=0;j<N;j++)win[j]=sinf((j+0.5f)*(float)M_PI/N);
    for(int t=0;t<6;t++){
        analysis(x,n,n-(t+1)*N,win,&z,s);
        for(int j=0;j<N;j++)p[j]+=(r[j]*r[j]+i[j]*i[j])/6;
    }
    for(int t=-H;t<n;t+=H){
        analysis(x,n,t,win,&z,s);
        for(int j=0;j<N;j++){
            float a=r[j]*r[j]+i[j]*i[j];
            float f=fmaxf(0.13f,1-strength*p[j]/(a+0.25f*p[j]+1e-6f));
            r[j]*=f;i[j]*=f;
        }
        vDSP_fft_zip(s,&z,1,9,FFT_INVERSE);
        for(int j=0;j<H;j++){
            if(t>=0 && t+j<n){
                float v=overlap[j]+r[j]*win[j]/N;
                out[t+j]=(int16_t)lrintf(fminf(32767,fmaxf(-32768,v)));
            }
            overlap[j]=r[j+H]*win[j+H]/N;
        }
    }
    vDSP_destroy_fftsetup(s);
    return 1;
}
