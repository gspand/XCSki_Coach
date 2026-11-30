import sqlite3,json,os,pandas as pd
c=sqlite3.connect("file:"+os.environ["XC_ANALYSIS_DB"]+"?mode=ro",uri=True)  # read-only copy of xc-coach.db
rows={}
def g(day): return rows.setdefault(day,{'day':day})
for k,v in c.execute("select key,value from app_state where key like 'xc.personal.own-athlete.day.%'"):
    parts=k.split('.');day=parts[4];kind='.'.join(parts[5:])
    try: j=json.loads(v)
    except: continue
    r=g(day)
    if kind=='vo2' and isinstance(j,list) and j:
        gen=j[0].get('generic') or {};cy=j[0].get('cycling') or {}
        r['vo2_run']=gen.get('vo2MaxPreciseValue');r['vo2_bike']=cy.get('vo2MaxPreciseValue') if cy else None
    elif kind=='hrv' and isinstance(j,dict):
        h=j.get('hrvSummary') or {};r['hrv']=h.get('lastNightAvg');r['hrv_week']=h.get('weeklyAvg')
    elif kind=='summary' and isinstance(j,dict):
        r['rhr']=j.get('restingHeartRate');r['vig_min']=j.get('vigorousIntensityMinutes');r['mod_min']=j.get('moderateIntensityMinutes');r['active_kcal']=j.get('activeKilocalories');r['steps']=j.get('totalSteps');r['stress']=j.get('averageStressLevel')
    elif kind=='sleep' and isinstance(j,dict):
        s=j.get('dailySleepDTO') or {};r['sleep_h']=(s.get('sleepTimeSeconds') or 0)/3600 or None
        sc=(s.get('sleepScores') or {}).get('overall') or {};r['sleep_score']=sc.get('value')
d=pd.DataFrame(rows.values());d['day']=pd.to_datetime(d.day);d=d.sort_values('day')
d.to_pickle('daily.pkl');print(d.describe().T[['count','mean','min','max']]);print(d.dropna(subset=['hrv']).day.min(),d.dropna(subset=['vo2_run']).day.agg(['min','max']))
