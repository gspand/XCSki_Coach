import os,pandas as pd,numpy as np
W=os.environ.get('XC_ANALYSIS_WORK','.')  # work dir with extract.py output
df=pd.read_pickle(W+'/sessions_raw.pkl')
g=df[df.source=='garmin'].copy();s=df[df.source=='strava'].copy()
s=s.sort_values('start');g=g.sort_values('start')
m=pd.merge_asof(g,s[['start','id','dur']].rename(columns={'id':'sid','dur':'sdur','start':'sstart'}),left_on='start',right_on='sstart',direction='nearest',tolerance=pd.Timedelta('15min'))
ok=m.sid.notna()&((m.sdur-m.dur).abs()<=np.maximum(0.25*m.dur,300))
m.loc[~ok,'sid']=np.nan
# a strava may match multiple garmin: keep first
m.loc[m.sid.duplicated()&m.sid.notna(),'sid']=np.nan
sidx=s.set_index('id')
strcols=['hr_secs','p_at_125','p_at_130','p_at_135','p_hr_ratio','decouple','v_at_140','v_at_145','v_at_150','decouple_v','suffer','orig']
for col in strcols:
    m[col]=m.sid.map(sidx[col]) if col in sidx else np.nan
for col in ['avghr','maxhr','avgp','np_','elev','dist']:
    m[col]=m[col].fillna(m.sid.map(sidx[col]))
m['hist_id']=m.sid
used=set(m.sid.dropna())
rest=s[~s.id.isin(used)].copy();rest['hist_id']=rest.id
all_=pd.concat([m.drop(columns=['sstart','sdur']),rest],ignore_index=True).sort_values('start').reset_index(drop=True)
print(len(g),len(s),ok.sum(),len(rest),len(all_))
# unify modality
def sport(r):
    mo=r.modality;gt=str(r.get('gtype') or '');o=str(r.get('orig') or '');t=str(r.title).lower()
    if mo.startswith('ercolina'):return 'Ercolina'
    if mo.startswith('roller') or 'roller' in gt or 'roller' in t or 'rollski' in t: return 'Rollski'
    if mo.startswith('ski') or 'skate_ski' in gt or 'cross_country' in gt or 'NordicSki' in o or 'backcountry' in gt:
        if 'backcountry' in gt or 'backcountry' in t or 'skitour' in t or 'BackcountrySki' in o: return 'Skitour/Berg'
        return 'Langlauf'
    if mo=='running':
        if 'hik' in gt or 'hiking' in t or 'Hike' in o or 'Walk' in o or 'walk' in gt: return 'Wandern/Berg'
        if 'trail' in gt or 'Trail' in o: return 'Laufen'
        return 'Laufen'
    if mo=='cycling':
        return 'Rad indoor' if r.indoor else 'Rad'
    if mo=='strength' or 'strength' in gt or 'WeightTraining' in o: return 'Kraft'
    if 'swim' in gt or 'Swim' in o or 'schwimm' in t: return 'Schwimmen'
    if 'mountaineering' in gt or 'hik' in gt or 'Hike' in o or 'bergsteig' in t or 'Walk' in o or 'walk' in gt: return 'Wandern/Berg'
    return 'Sonstiges'
all_['sport']=all_.apply(sport,axis=1)
# cap absurd durations (multi-day tours): use moving time if available
all_['hours']=all_.dur/3600
all_.loc[all_.hours>8,'hours']=np.nan
all_.to_pickle(W+'/sessions.pkl')
print(all_.groupby('sport').agg(n=('id','size'),h=('hours','sum')).round(0))
print(all_[all_.sport=='Sonstiges'][['orig','gtype','title']].value_counts().head(20))
