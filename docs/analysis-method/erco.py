import sqlite3,json,os,pandas as pd,numpy as np
pd.set_option('display.width',250);pd.set_option('display.max_rows',300)
c=sqlite3.connect("file:"+os.environ["XC_ANALYSIS_DB"]+"?mode=ro",uri=True)  # read-only copy of xc-coach.db
rows=[]
for sid,st,dur,dj in c.execute("select source_id,started_at_utc_us,duration_seconds,data_json from normalized_session_record where source='ercolina' and athlete_id='own-athlete'"):
    d=json.loads(dj);em=d.get('externalMetrics') or {};im=d.get('internalMetrics') or {}
    rows.append(dict(sid=sid,start=pd.to_datetime(st,unit='us'),dur=dur,work_kj=(em.get('workJoule') or 0)/1000,wp=em.get('workPhaseAveragePowerWatt'),avgp=em.get('sessionAveragePowerWatt'),strokes=em.get('strokeCount'),rate=em.get('strokeOrCadenceRate'),hr=im.get('averageHeartRateBpm'),tech=d.get('technique')))
e=pd.DataFrame(rows)
st=pd.read_sql("select session_id sid,ordinal,start_us,work_j,mean_power_w,peak_power_w,peak_force_n,quality,technique from stroke",c)
agg=st[st.work_j>0].groupby('sid').agg(n=('work_j','size'),med_work=('work_j','median'),p90_work=('work_j',lambda x:x.quantile(.9)),med_p=('mean_power_w','median'),p90_p=('mean_power_w',lambda x:x.quantile(.9)),max_p=('mean_power_w','max'),p90_force=('peak_force_n',lambda x:x.quantile(.9)))
e=e.merge(agg,left_on='sid',right_index=True,how='left')
e=e.sort_values('start');e.to_pickle('erco.pkl')
print(e[['start','dur','work_kj','wp','strokes','rate','hr','n','med_work','p90_work','med_p','p90_p','p90_force']].round(1).to_string())
