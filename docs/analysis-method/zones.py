import pandas as pd,numpy as np
pd.set_option('display.width',250);pd.set_option('display.max_columns',40)
d=pd.read_pickle('sessions.pkl');H=np.load('hist.npz')
# fix dedup: drop strava-only rows that overlap a garmin row (start within 15 min)
gs=d[d.source=='garmin'].start.values
def overlaps(t): return np.min(np.abs((gs-np.datetime64(t)).astype('timedelta64[s]').astype(float)))<900
mask=(d.source=='strava')&d.start.apply(overlaps)
d=d[~mask].copy()
d['mh']=(d.mov.where(d.mov>0, d.movingDuration).where(lambda x:x>0, d.dur))/3600
d.loc[(d.mh>8)&~((d.mov>0)|(d.movingDuration>0)),'mh']=np.nan
d.loc[d.mh>14,'mh']=np.nan
d=d[d.sport!='Ercolina']
endu=['Langlauf','Rollski','Laufen','Rad','Rad indoor','Skitour/Berg','Wandern/Berg','Schwimmen']
# thresholds (HR) per sport: (LT1, LT2+1) from the athlete's own lactate tests.
# PLACEHOLDERS - fill in from the athlete's selected standard thresholds before running.
BIKE_LT1, BIKE_LT2 = None, None   # bike test
OTHER_LT1, OTHER_LT2 = None, None # run test, used for run/ski/mountain until a ski test exists
assert None not in (BIKE_LT1, BIKE_LT2, OTHER_LT1, OTHER_LT2), 'fill in thresholds'
TH={'Rad':(BIKE_LT1,BIKE_LT2+1),'Rad indoor':(BIKE_LT1,BIKE_LT2+1)}
def th(sp,shift=0):
    a,b=TH.get(sp,(OTHER_LT1,OTHER_LT2+1));return a+shift,b+shift
bpm=np.arange(40,221)
def zones(r,shift=0):
    lo,hi=th(r.sport,shift)
    if isinstance(r.hist_id,str) and r.hist_id in H.files:
        h=H[r.hist_id];tot=h.sum()
        if tot>300:
            f=np.array([h[bpm<lo].sum(),h[(bpm>=lo)&(bpm<hi)].sum(),h[bpm>=hi].sum()])/tot
            return f,'stream',h[(bpm>=lo)&(bpm<hi)].sum()/60,h[bpm>=hi].sum()/60
    gz=[r.get(f'gz{i}') for i in range(1,6)]
    if all(pd.notna(x) for x in gz) and sum(gz)>300:
        gz=np.array(gz,float);f=np.array([gz[:3].sum(),gz[3],gz[4]])/gz.sum()
        return f,'garmin_zones',gz[3]/60,gz[4]/60
    if pd.notna(r.avghr):
        k=0 if r.avghr<lo else (1 if r.avghr<hi else 2);f=np.zeros(3);f[k]=1;return f,'avg_hr',np.nan,np.nan
    return np.array([np.nan]*3),'none',np.nan,np.nan
for sh,suf in [(0,''),(-5,'_m5'),(5,'_p5')]:
    res=d.apply(lambda r:zones(r,sh),axis=1)
    d['z1'+suf]=[x[0][0] for x in res];d['z2'+suf]=[x[0][1] for x in res];d['z3'+suf]=[x[0][2] for x in res]
    if sh==0: d['zsrc']=[x[1] for x in res];d['min_z2']=[x[2] for x in res];d['min_z3']=[x[3] for x in res]
# season May-Apr
d['season']=d.start.apply(lambda t: f"{t.year}/{str(t.year+1)[2:]}" if t.month>=5 else f"{t.year-1}/{str(t.year)[2:]}")
d['year']=d.start.dt.year
d.to_pickle('sessions_z.pkl')
e=d[d.sport.isin(endu)&d.mh.notna()]
def summ(g):
    w=g.mh;ok=g.z1.notna()
    out={'Einheiten':len(g),'Stunden':w.sum(),'h/Woche':w.sum()/52,
         'Z1%':np.average(g.z1[ok],weights=w[ok])*100,'Z2%':np.average(g.z2[ok],weights=w[ok])*100,'Z3%':np.average(g.z3[ok],weights=w[ok])*100,
         'Z1% (-5)':np.average(g.z1_m5[ok],weights=w[ok])*100,'Z1% (+5)':np.average(g.z1_p5[ok],weights=w[ok])*100,
         'HF-Abdeckung%':w[ok].sum()/w.sum()*100,'Stream%':w[g.zsrc=='stream'].sum()/w.sum()*100,
         'Ski h':w[g.sport.isin(['Langlauf','Rollski'])].sum(),'Rad h':w[g.sport.str.startswith('Rad')].sum(),'Lauf h':w[g.sport=='Laufen'].sum(),
         'Berg h':w[g.sport.isin(['Skitour/Berg','Wandern/Berg'])].sum(),
         'Sess Z3≥10min':((g.min_z3>=10)).sum(),'Sess Z2≥20min':((g.min_z2>=20)).sum(),
         'Min Z2+Z3 /Woche':(np.nansum(g.min_z2)+np.nansum(g.min_z3))/52}
    return pd.Series(out)
s=e.groupby('season').apply(summ).round(1);print(s.T.to_string())
y=e.groupby('year').apply(summ).round(1);print(y.T.to_string())
s.to_csv('season_summary.csv');y.to_csv('year_summary.csv')
