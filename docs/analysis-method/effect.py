import os,pandas as pd,numpy as np
pd.set_option('display.width',250)
e=pd.read_pickle('typed.pkl');dl=pd.read_pickle('daily.pkl').set_index('day');d=pd.read_pickle('sessions_z.pkl')
grp={'Locker (<2,5 h)':'locker','Lang locker (≥2,5 h)':'lang','Schwelle/Tempo (≥20 min LT1–LT2)':'schwelle','Lang mit Tempo':'schwelle','Hart (≥10 min über LT2)':'hart','Lang mit harten Teilen':'hart'}
e['g']=e.typ.map(grp)
idx=pd.date_range(os.environ['XC_ANALYSIS_FROM'],os.environ['XC_ANALYSIS_TO'],freq='W-MON')  # first/last Monday of the analysed span
W=pd.DataFrame(index=idx)
for g in ['locker','lang','schwelle','hart']:
    x=e[e.g==g];W[g+'_n']=x.groupby(x.start.dt.to_period('W-SUN').dt.start_time).size().reindex(idx).fillna(0)
    W[g+'_h']=x.groupby(x.start.dt.to_period('W-SUN').dt.start_time).mh.sum().reindex(idx).fillna(0)
W['h']=W[[c for c in W if c.endswith('_h')]].sum(axis=1)
vo=dl.vo2_run.resample('W-MON',label='left',closed='left').median()
vo.index=vo.index
W['vo2']=vo.reindex(idx)
b=d[d.sport.str.startswith('Rad')&d.p_at_130.notna()]
pw=b.groupby(b.start.dt.to_period('W-SUN').dt.start_time).p_at_130.median().reindex(idx)
W['p130']=pw
rows=[]
K=6
for i in range(K,len(idx)-K,K):
    past=W.iloc[i-K:i];fut=W.iloc[i:i+K]
    r={'t':idx[i]}
    for g in ['locker','lang','schwelle','hart']: r[g]=past[g+'_n'].sum()/K
    r['h']=past.h.sum()/K
    r['dvo2']=fut.vo2.median()-past.vo2.median()
    r['dp']=fut.p130.median()-past.p130.median()
    r['np']=past.p130.notna().sum()+fut.p130.notna().sum()
    rows.append(r)
B=pd.DataFrame(rows)
from scipy.stats import spearmanr
for out in ['dvo2','dp']:
    X=B.dropna(subset=[out]); 
    if out=='dp': X=X[X.np>=4]
    print(out,'n blocks',len(X))
    for p in ['h','locker','lang','schwelle','hart']:
        s=spearmanr(X[p],X[out]);print('  ',p,round(s.statistic,2),round(s.pvalue,3))
    # OLS standardized multi
    Z=X[['h','schwelle','hart','lang']];Z=(Z-Z.mean())/Z.std();y=X[out]
    A=np.c_[np.ones(len(Z)),Z.values];coef,res,_,_=np.linalg.lstsq(A,y,rcond=None)
    yhat=A@coef;sig=np.sqrt(((y-yhat)**2).sum()/(len(y)-A.shape[1]));cov=sig**2*np.linalg.inv(A.T@A);se=np.sqrt(np.diag(cov))
    print('   multi (per SD):',dict(zip(['const','h','schwelle','hart','lang'],[f'{c:.2f}±{1.96*s:.2f}' for c,s in zip(coef,se)])))
B.to_pickle('blocks.pkl')
# top / bottom blocks by dvo2
print(B.sort_values('dvo2').dropna(subset=['dvo2']).iloc[[0,1,2,-3,-2,-1]].round(2))
