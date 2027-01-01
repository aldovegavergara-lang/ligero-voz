#include <Accelerate/Accelerate.h>
#include <stdint.h>
#include <math.h>
// Compare the recent microphone buffer with plausible delays of Lola's playback.
// Work at 8 kHz for alignment. A double-talk window can pass without subtracting speech.
float coherence(const int16_t *mic,int count,const float *ref,int length,int cursor){
    if(count<160||count>16384||length<160) return 0;
    int n=count/2;
    float x[8192],best=0,xx=0;
    for(int j=0;j<n;j++){x[j]=(mic[2*j]+mic[2*j+1])*.5f; xx+=x[j]*x[j];}
    if(xx<1) return 0;
    int start=cursor/2-n-2000,stop=cursor/2-n+480;
    if(start<0) start=0;
    if(stop>length-n)stop=length-n;
    if(stop<start)return 0;
    float dots[2481];
    vDSP_conv(ref+start,1,x,1,dots,1,stop-start+1,n);
    double rr=0;
    for(int i=start;i<start+n;i++)rr+=ref[i]*ref[i];
    for(int i=start;i<=stop;i++){
        float dot=dots[i-start];
        if(rr>1)best=fmaxf(best,(float)((double)dot*dot/(xx*rr)));
        if(i<stop)rr+=(double)ref[i+n]*ref[i+n]-(double)ref[i]*ref[i];
    }
    return sqrtf(best);
}
