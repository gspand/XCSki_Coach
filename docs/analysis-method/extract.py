import sqlite3,json,os,numpy as np,pandas as pd,sys
DB="file:"+os.environ["XC_ANALYSIS_DB"]+"?mode=ro"  # read-only copy of xc-coach.db, never the live file
c=sqlite3.connect(DB,uri=True)
rows=[];hist={}
def grade_series(alt,dist,w=15):
    alt=np.asarray(alt,float);dist=np.asarray(dist,float)
    n=len(alt);g=np.full(n,np.nan)
    if n<2*w+1: return g
    da=alt[2*w:]-alt[:-2*w];dd=dist[2*w:]-dist[:-2*w]
    with np.errstate(all='ignore'): g[w:-w]=np.where(dd>20,da/dd,np.nan)
    return g
for (sid,src,st,dur,mov,mod,ind,title,dj) in c.execute("select id,source,started_at_utc_us,duration_seconds,moving_time_seconds,modality,is_indoor,title,data_json from normalized_session_record where athlete_id='own-athlete' and source in ('garmin','strava')"):
    d=json.loads(dj);rm=d.get('rawMetadata',{});em=d.get('externalMetrics',{}) or {};im=d.get('internalMetrics',{}) or {}
    r=dict(id=sid,source=src,start=pd.to_datetime(st,unit='us'),dur=dur,mov=mov,modality=mod,indoor=ind,title=title,
           dist=d.get('distanceMetres'),elev=d.get('elevationGainMetres'),avghr=im.get('averageHeartRateBpm'),maxhr=im.get('peakHeartRateBpm'),
           avgp=em.get('averagePowerWatt'),np_=em.get('normalizedPowerWatt'),orig=rm.get('originalSportType'),suffer=rm.get('sufferScore'))
    if src=='garmin':
        g=rm.get('garmin',{});pa=g.get('personalApi') or {}
        r['elev']=r['elev'] or g.get('elevationGain')
        for k in ['vO2MaxValue','aerobicTrainingEffect','anaerobicTrainingEffect','activityTrainingLoad','max20MinPower','maxAvgPower_1200','maxAvgPower_300','maxAvgPower_3600','trainingStressScore','locationName','lactateThresholdBpm','movingDuration','deviceId']:
            r[k]=pa.get(k)
        for z in range(1,6): r[f'gz{z}']=pa.get(f'hrTimeInZone_{z}')
        r['gtype']=(pa.get('activityType') or {}).get('typeKey')
        r['device']=g.get('deviceName')
    else:
        s=rm.get('streams') or {}
        if 'heartrate' in s and 'time' in s:
            hr=np.asarray(s['heartrate']['data'],float);t=np.asarray(s['time']['data'],float)
            if len(hr)==len(t) and len(t)>10:
                dt=np.diff(t,prepend=t[0]);dt=np.clip(dt,0,10)
                h=np.bincount(np.clip(hr,40,220).astype(int),weights=dt,minlength=221)[40:221]
                hist[sid]=h.astype(np.float32)
                r['hr_secs']=float(dt[hr>40].sum())
                # efficiency markers, skip first 10 min
                m0=t>600
                if 'watts' in s and len(s['watts']['data'])==len(t):
                    w=np.asarray([x if x is not None else np.nan for x in s['watts']['data']],float)
                    for lo,hi in [(125,135),(130,140),(135,145)]:
                        sel=m0&(hr>=lo)&(hr<hi)&(w>30)
                        if dt[sel].sum()>=600: r[f'p_at_{lo}']=float(np.average(w[sel],weights=dt[sel]))
                    sel=m0&(w>30)
                    if dt[sel].sum()>1800: r['p_hr_ratio']=float(np.average(w[sel],weights=dt[sel])/np.average(hr[sel],weights=dt[sel]))
                    # decoupling
                    if t[-1]>=5400:
                        mid=t[-1]/2; a=m0&(t<mid)&(w>30); b=(t>=mid)&(w>30)
                        if dt[a].sum()>900 and dt[b].sum()>900:
                            ea=np.average(w[a],weights=dt[a])/np.average(hr[a],weights=dt[a]); eb=np.average(w[b],weights=dt[b])/np.average(hr[b],weights=dt[b])
                            r['decouple']=float((ea-eb)/ea*100)
                if 'velocity_smooth' in s and 'altitude' in s and 'distance' in s and len(s['distance']['data'])==len(t):
                    v=np.asarray([x or 0 for x in s['velocity_smooth']['data']],float)
                    gr=grade_series(s['altitude']['data'],s['distance']['data'])
                    flat=np.abs(gr)<0.02
                    for lo,hi in [(140,150),(145,155),(150,160)]:
                        sel=m0&flat&(hr>=lo)&(hr<hi)&(v>1.5)
                        if dt[sel].sum()>=300: r[f'v_at_{lo}']=float(np.average(v[sel],weights=dt[sel]))
                    if t[-1]>=5400:
                        mid=t[-1]/2; a=m0&(t<mid)&(v>1.5)&flat; b=(t>=mid)&(v>1.5)&flat
                        if dt[a].sum()>600 and dt[b].sum()>600:
                            ea=np.average(v[a],weights=dt[a])/np.average(hr[a],weights=dt[a]); eb=np.average(v[b],weights=dt[b])/np.average(hr[b],weights=dt[b])
                            r['decouple_v']=float((ea-eb)/ea*100)
    rows.append(r)
df=pd.DataFrame(rows);df.to_pickle(sys.argv[1]+'/sessions_raw.pkl')
np.savez_compressed(sys.argv[1]+'/hist.npz',**hist)
print(len(df),len(hist))
