import pandas as pd,numpy as np
pd.set_option('display.width',250);pd.set_option('display.max_columns',30)
d=pd.read_pickle('sessions_z.pkl');dl=pd.read_pickle('daily.pkl').set_index('day')
endu=['Langlauf','Rollski','Laufen','Rad','Rad indoor','Skitour/Berg','Wandern/Berg','Schwimmen']
e=d[d.sport.isin(endu)&d.mh.notna()&(d.mh>=0.33)].copy()
def typ(r):
    z3=r.min_z3 if pd.notna(r.min_z3) else (r.mh*60*r.z3 if pd.notna(r.z3) else np.nan)
    z2=r.min_z2 if pd.notna(r.min_z2) else (r.mh*60*r.z2 if pd.notna(r.z2) else np.nan)
    if pd.isna(z3): return None
    if z3>=10 and r.mh<2: return 'Hart (≥10 min über LT2)'
    if z3>=10: return 'Lang mit harten Teilen'
    if z2>=20 and r.mh<2: return 'Schwelle/Tempo (≥20 min LT1–LT2)'
    if z2>=20: return 'Lang mit Tempo'
    if r.mh>=2.5: return 'Lang locker (≥2,5 h)'
    return 'Locker (<2,5 h)'
e['typ']=e.apply(typ,axis=1);e=e[e.typ.notna()]
e['day']=e.start.dt.normalize()
print(e.typ.value_counts())
# next-morning response: HRV/RHR on day+1 vs mean of day-7..day-1 ; only days where exactly one session that day and no session previous day and next day
cnt=e.groupby('day').size()
rows=[]
for _,r in e.iterrows():
    dd=r.day
    if cnt.get(dd,0)!=1: continue
    nxt=dd+pd.Timedelta(days=1)
    base=dl.loc[dd-pd.Timedelta(days=7):dd-pd.Timedelta(days=1)]
    if nxt not in dl.index: continue
    rows.append(dict(typ=r.typ,sport=r.sport,mh=r.mh,hrv=dl.at[nxt,'hrv']-base.hrv.mean() if pd.notna(dl.at[nxt,'hrv']) and base.hrv.notna().sum()>=4 else np.nan,
       rhr=dl.at[nxt,'rhr']-base.rhr.mean() if pd.notna(dl.at[nxt,'rhr']) and base.rhr.notna().sum()>=4 else np.nan,
       sleep=dl.at[nxt,'sleep_score'] if 'sleep_score' in dl else np.nan,day=dd))
R=pd.DataFrame(rows)
# rest-day reference: days with no session, next day response
rest=[]
sd=set(e.day)
for dd in dl.index:
    if dd in sd or (dd-pd.Timedelta(days=1)) in sd: continue
    nxt=dd+pd.Timedelta(days=1)
    if nxt not in dl.index: continue
    base=dl.loc[dd-pd.Timedelta(days=7):dd-pd.Timedelta(days=1)]
    rest.append(dict(typ='Ruhetag (Referenz)',hrv=dl.at[nxt,'hrv']-base.hrv.mean() if pd.notna(dl.at[nxt,'hrv']) and base.hrv.notna().sum()>=4 else np.nan,
       rhr=dl.at[nxt,'rhr']-base.rhr.mean() if pd.notna(dl.at[nxt,'rhr']) and base.rhr.notna().sum()>=4 else np.nan,day=dd))
R=pd.concat([R,pd.DataFrame(rest)])
def ci(x):
    x=x.dropna();n=len(x)
    if n<3: return pd.Series(dict(n=n,mean=np.nan,lo=np.nan,hi=np.nan))
    m=x.mean();s=x.std(ddof=1)/np.sqrt(n);return pd.Series(dict(n=n,mean=round(m,1),lo=round(m-1.96*s,1),hi=round(m+1.96*s,1)))
print('HRV next morning (ms vs 7d mean)');print(R.groupby('typ').hrv.apply(ci).unstack())
print('RHR next morning (bpm vs 7d mean)');print(R.groupby('typ').rhr.apply(ci).unstack())
e.to_pickle('typed.pkl');R.to_pickle('resp.pkl')
