import random,math,wave,struct
random.seed(42)
with wave.open('web/noise.wav','wb') as f:
 f.setparams((1,2,16000,0,'NONE',''))
 x=0
 for i in range(16000*7):
  t=i/16000
  x=x*.8+random.uniform(-.22,.22)
  a=.05*math.sin(2*math.pi*120*t)+.03*math.sin(2*math.pi*240*t)+x+(.38*random.uniform(-1,1) if t%1.7<.06 else 0)
  f.writeframesraw(struct.pack('<h',int(a*32767)))
