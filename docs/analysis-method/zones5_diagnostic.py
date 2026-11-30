# 5-zone time-in-zone per season using the app's "5-Zonen-Standardmodell" zone sets from LaLa
# (bike: the athlete's bike test zone set; run/ski/mountain: the run test zone set).
# HR bounds copied from training_zone.lower/upper_heart_rate_exact of those sets.
# Run from the work dir after extract.py, merge.py, zones.py.
import pandas as pd, numpy as np
d = pd.read_pickle('sessions_z.pkl'); H = np.load('hist.npz')
endu = ['Langlauf','Rollski','Laufen','Rad','Rad indoor','Skitour/Berg','Wandern/Berg','Schwimmen']
e = d[d.sport.isin(endu) & d.mh.notna() & d.hist_id.notna()].copy(); e = e[e.hist_id.isin(H.files)]
b = np.arange(40, 221)
# PLACEHOLDERS - four HR bounds (Z1/Z2, Z2/Z3, Z3/Z4, Z4/Z5) per zone set, fill in before running.
BIKE_BOUNDS = None
OTHER_BOUNDS = None
assert BIKE_BOUNDS and OTHER_BOUNDS, 'fill in zone bounds'
def bounds(sp): return BIKE_BOUNDS if sp.startswith('Rad') else OTHER_BOUNDS
res = []
for r in e.itertuples():
    h = H[r.hist_id]
    if h.sum() < 300: continue
    z = np.digitize(b, bounds(r.sport)); res.append([r.season, r.start] + [h[z == k].sum() for k in range(5)])
R = pd.DataFrame(res, columns=['season','start','z1','z2','z3','z4','z5'])
FIRST_SEASON = None  # PLACEHOLDER: first season with enough stream coverage, e.g. 'YYYY/YY'
assert FIRST_SEASON, 'fill in first season'
R = R[R.season >= FIRST_SEASON]
out = R.groupby('season')[['z1','z2','z3','z4','z5']].sum(); out = out.div(out.sum(axis=1), axis=0) * 100
print(out.round(1))
