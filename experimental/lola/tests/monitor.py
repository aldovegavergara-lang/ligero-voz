import ctypes as c,subprocess as sp,time,statistics as st,json,plistlib,sys
from pathlib import Path
l=c.CDLL(None);l.mach_absolute_time.restype=c.c_uint64
t=(c.c_uint32*2)();l.mach_timebase_info(c.byref(t));scale=t[0]/t[1]/1e9
def clock():return l.mach_absolute_time()*scale
def hardware():
 temp=[(k,float(v)) for line in sp.check_output(['../acoustic/sensors'],text=True).splitlines() for k,v in [line.split(':')]]
 td=[v for k,v in temp if k.startswith('PMU tdie')]
 bt=[v for k,v in temp if k=='gas gauge battery']
 b=plistlib.loads(sp.check_output(['ioreg','-rn','AppleSmartBattery','-a']))[0]
 power=b['PowerTelemetryData']
 return dict(temp=st.median(td),max_temp=max(td),battery_temp=max(bt),charge=b['CurrentCapacity'],raw=b['AppleRawCurrentCapacity'],ac=b['ExternalConnected'],charging=b['IsCharging'],ma=b['InstantAmperage'],mv=b['Voltage'],watts=power['SystemLoad']/1000,batmw=power['BatteryPower'])
def proc(root):
 rows=[tuple(map(int,line.split())) for line in sp.check_output(['ps','-axo','pid=,ppid='],text=True).splitlines() if line.strip()]
 ids={root}
 for _ in range(9):ids.update(i for i,p in rows if p in ids)
 out={}
 for i in ids:
  r=(c.c_uint64*32)()
  if l.proc_pid_rusage(i,2,c.byref(r))==0:out[i]=[(r[2]+r[3])*scale,r[8]/1048576,r[9]/1048576]
 return out
name="out/"+sys.argv[1]
p=sp.Popen(sys.argv[2:],stdout=open(name+'.log','w'),stderr=open(name+'.err','w'),stdin=sp.DEVNULL)
prev={};last=start=clock();records=[]
with open(name+'.jsonl','w') as f:
 while p.poll()==None:
  now=clock();ps=proc(p.pid)
  if ps:
   cpu=sum(max(0,v[0]-prev.get(i,[0])[0]) for i,v in ps.items())
   row=dict(t=now,elapsed=now-last,cpu_s=cpu,cpu=cpu*100/max(.01,now-last),rss=sum(v[1] for v in ps.values()),physical=sum(v[2] for v in ps.values()),n=len(ps))
   if len(records)%3==0:
    try:row.update(hardware())
    except Exception:pass
   records.append(row);print(json.dumps(row),file=f,flush=True)
  prev=ps;last=now
  time.sleep(max(.01,.5-clock()+last))
print(p.returncode,len(records),flush=True)
sys.exit(p.returncode)
