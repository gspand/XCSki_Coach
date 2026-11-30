# Training-response analysis — method

Scripts in this folder, run in order from a work dir: extract.py → merge.py → zones.py → types.py → effect.py; daily.py for Garmin day values; zones5_diagnostic.py; erco.py (Ercolina, descriptive only). Input: a read-only sqlite backup of xc-coach.db (never the live file), passed as `XC_ANALYSIS_DB`; `XC_ANALYSIS_WORK` is the work dir for intermediate .pkl/.npz files, `XC_ANALYSIS_FROM`/`XC_ANALYSIS_TO` the analysed span for effect.py. No raw data and no personal values are stored here; thresholds and zone bounds are placeholders that have to be filled in from the athlete's own lactate tests.

## 1. Sources and merging
- Table normalized_session_record, athlete_id = the analysed athlete, sources garmin + strava (ercolina handled separately).
- Strava rows: rawMetadata.streams (time, heartrate, watts, velocity_smooth, altitude, distance). Garmin rows: rawMetadata.garmin.personalApi (hrTimeInZone_1..5, vO2MaxValue, movingDuration, activityType).
- Duplicate matching: for each Garmin row, nearest Strava row with |start diff| ≤ 15 min and |duration diff| ≤ max(25 % of duration, 300 s); one Strava row per Garmin row. Second pass: drop any remaining Strava-only row whose start is within 15 min of any Garmin row. Merged row keeps Garmin metadata and Strava stream features.
- Sport mapping from modality + Garmin activityType + Strava sport type + title (Langlauf, Rollski, Laufen, Rad, Rad indoor, Skitour/Berg, Wandern/Berg, Schwimmen, Kraft, Ercolina, Sonstiges). Endurance set = first eight.
- Duration = moving time (Strava moving, else Garmin movingDuration), else elapsed. Set to missing if elapsed > 8 h with no moving time, or result > 14 h (bogus records, e.g. a multi-day "indoor ride").

## 2. Time in zone
- From Strava HR stream: per-sample dt = diff(time), clipped to [0, 10] s (pauses not counted); histogram of seconds per bpm 40–220.
- Fallback 1 (no stream): Garmin hrTimeInZone_1..5 mapped to 3 zones as Z1 = gz1+gz2+gz3, Z2 = gz4, Z3 = gz5 (Garmin's own zones; approximate).
- Fallback 2: whole session assigned to the zone of its average HR.
- Coverage reported per season (share of hours with stream data); seasons with < ~50 % stream coverage are excluded from interpretation.
- 3-zone thresholds (HR) from the athlete's lactate tests, per sport:
  - Bike: Z1 < LT1, Z2 LT1–LT2, Z3 > LT2 from the bike test (LT1 e.g. Hofmann LTP1, LT2 e.g. Bishop modDmax).
  - Run, ski, mountain: the same from the run test until a ski test exists.
  - Sensitivity: every distribution also computed with all bounds −5 and +5 bpm and reported as a range.
- 5-zone variant: the app's "5-Zonen-Standardmodell" HR bounds of the same tests; also tested %HRmax Olympiatoppen (72/82/87/92 % of the athlete's HRmax per sport).
- Season = 1 May – 30 April. Weighted by session hours.
- "Harder session" count: ≥ 10 min in Z3 or ≥ 20 min in Z2 (compensates HR lag in intervals).

## 3. Session types (types.py), sessions ≥ 20 min with zone data
Z2/Z3 minutes from stream (else share × duration):
- Hart: Z3 ≥ 10 min and duration < 2 h
- Lang mit harten Teilen: Z3 ≥ 10 min and ≥ 2 h
- Schwelle/Tempo: Z2 ≥ 20 min and < 2 h (and Z3 < 10)
- Lang mit Tempo: Z2 ≥ 20 min and ≥ 2 h
- Lang locker: ≥ 2.5 h, otherwise easy
- Locker: rest
For block analysis grouped as locker / lang / schwelle (Schwelle + Lang mit Tempo) / hart (Hart + Lang mit harten Teilen).

## 4. Tolerance: next-morning response (types.py)
- Day values from app_state xc.personal.<athlete>.day.<date>.{hrv,summary}: hrvSummary.lastNightAvg, restingHeartRate.
- Only days with exactly one session. Response = value on day+1 minus mean of day−7..day−1 (needs ≥ 4 baseline values).
- Reference: rest days (no session that day nor the day before), same formula.
- Report mean and 95 % CI (mean ± 1.96·SE) per type; also day+2, day+3 for hard sessions.

## 5. Response: blocks vs marker change (effect.py)
- Weekly series (weeks starting Monday) over the analysed span: per group session counts and hours.
- Markers: (a) bike power at HR 130–140 per ride = duration-weighted mean watts over samples with HR in [130,140), watts > 30, time > 10 min into the ride, needs ≥ 600 s of such samples; weekly median. Choose the HR window inside the athlete's lower aerobic zone. (b) Garmin VO2max (generic vo2MaxPreciseValue), weekly median.
- Non-overlapping 6-week blocks: predictors = sessions per week of each group in the 6 weeks before the block boundary, plus total hours/week; outcome = median marker in the 6 weeks after minus median in the 6 weeks before. Power outcome requires ≥ 4 weeks with a value across the 12 weeks.
- Statistics: Spearman rank correlation per predictor; multiple OLS on standardized predictors (hours, schwelle, hart, lang) with 95 % CI. Report block count; treat single significant result among ~10 tests as a hint.
- Also checked: 8-week rolling volume vs 8-week-forward VO2 change, overlapping and non-overlapping.

## 6. Other markers
- Run speed at HR 145–155 on flat ground (|grade| < 2 % from altitude/distance over ±15 samples, speed > 1.5 m/s, after 10 min, ≥ 300 s). Choose the HR window inside the athlete's lower aerobic zone.
- Aerobic decoupling for rides ≥ 90 min: (W/HR first half − second half) / first half.
- Lactate tests: performance_test/test_stage/lactate_sample/threshold_result (is_selected_standard).
- Race forecast check: Riegel exponent 1.06–1.10 from a recent race result.

## 7. Data-quality rules
- Exclude rows of other profiles (athlete_id) and any performance test that belongs to another profile even if stored under the analysed athlete.
- Periods trained without a watch are excluded from conclusions, not treated as rest.
- Ercolina: after a sensor calibration change, no development trend across the change; volume only.
- Garmin VO2max: trend over months only; single jumps treated as noise.
