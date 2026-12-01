// XC-UMFANG-5: a sustained low HRV trend pulls the deload week forward;
// the athlete can switch it off.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/early_deload.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _jan = 'own-athlete';
const _karina = 'karina-puercher';

void main() {
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);
  final lastHard = today.addDays(-3);

  NormalizedSession session(
    String id,
    CalendarDay d,
    int minutes,
    double hr, {
    Map<String, int> zones = const {},
  }) => NormalizedSession(
    id: id,
    athleteId: _jan,
    source: NormalizedSessionSource.manual,
    sourceId: id,
    startedAtUtcUs: DateTime(
      d.year,
      d.month,
      d.day,
      7,
    ).toUtc().microsecondsSinceEpoch,
    durationSeconds: minutes * 60,
    movingTimeSeconds: minutes * 60,
    modality: XcModality.running,
    isIndoor: false,
    title: id,
    internalMetrics: SessionInternalMetrics(
      averageHeartRateBpm: hr,
      peakHeartRateBpm: (hr + 12).round(),
      timeInHrZonesSeconds: zones,
    ),
  );

  /// 120 Tage Historie: jeden 7. Tag intensiv (HF-Zone 5), sonst 40 min
  /// locker. [slowRecovery]: HRV am nächsten und übernächsten Morgen nach
  /// intensiven Tagen deutlich unter der Basis.
  /// [tonight]: this morning's HRV against the usual 60 ms; null: no
  /// measurement last night (XC-ERHOLUNG-3).
  CoachStore build({required double lastWeek}) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    final us = now.microsecondsSinceEpoch;
    for (final a in [_jan, _karina]) {
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var weekday = 1; weekday <= 7; weekday++)
            WeekdayAvailability(
              weekday: weekday,
              minutes: 60,
              modalities: {
                TrainingModality.running,
                TrainingModality.bikeIndoor,
              },
            ),
        ]),
        organizationId: organization,
        athleteId: a,
        nowUtcUs: us,
      );
    }
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: today.addDays(65),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: us,
    );
    s.platform.recordAttribute(
      id: 'hfmax',
      athleteId: _jan,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 190,
      unit: 'bpm',
      effectiveFromUtcUs: DateTime(2026, 1, 1).microsecondsSinceEpoch,
      recordedAtUtcUs: us,
    );
    final hard = <CalendarDay>{
      for (var k = 0; k < 17; k++) lastHard.addDays(-7 * k),
    };
    for (var i = 1; i <= 120; i++) {
      final d = today.addDays(-i);
      // Yesterday was a rest day: after six training days in a row today
      // would be one (XC-WOCHE-1 applies to today since the audit).
      if (i == 1) continue;
      s.storage.saveNormalizedSession(
        hard.contains(d)
            ? session(
                'hard${d.key}',
                d,
                45,
                172,
                zones: const {'z3': 600, 'z4': 600, 'z5': 1200},
              )
            : session('easy${d.key}', d, 40, 135),
        nowUtcUs: us,
      );
    }
    for (var i = 0; i <= 120; i++) {
      final d = today.addDays(-i);
      // The last seven nights at [lastWeek] of the usual value.
      final factor = i < 7 ? lastWeek : 1.0;
      s.platform.setAppState(
        key: 'xc.personal.$_jan.day.${d.key}.hrv',
        value: jsonEncode({
          'hrvSummary': {
            'lastNightAvg': (60 * math.exp(0.08 * math.sin(i * 1.7)) * factor)
                .roundToDouble(),
          },
        }),
        nowUtcUs: us,
      );
    }
    return s;
  }

  test('signal: five of seven low mornings, not fewer', () {
    final base = [
      for (var i = 0; i < 60; i++) 60 * math.exp(0.08 * math.sin(i * 1.7)),
    ];
    String? signal(int lowNights) => EarlyDeloadSignal.of(
      hrvMs: [
        ...base,
        for (var i = 0; i < 7; i++) i >= 7 - lowNights ? 45.0 : base[i],
      ],
    );
    expect(signal(0), isNull);
    // The rolling mean needs a few low nights before it drops.
    expect(signal(2), isNull);
    expect(signal(7), contains('unter deinem Normalbereich'));
  });

  test('low HRV trend makes this week a deload, not a normal week', () {
    final tired = build(lastWeek: 0.75);
    final fresh = build(lastWeek: 1.0);
    addTearDown(tired.db.dispose);
    addTearDown(fresh.db.dispose);
    final monday = today.weekStart;
    final t = tired.today.weekVolume(_jan, monday, now: now);
    final f = fresh.today.weekVolume(_jan, monday, now: now);
    expect(f.deloadMinutes, isNull);
    expect(f.label, isNot('Entlastungswoche'));
    expect(t.deloadMinutes, isNotNull);
    expect(t.label, 'Entlastungswoche');
    expect(t.limit, startsWith('Entlastung vorgezogen'));
    expect(t.prescribedMinutes, lessThan(f.prescribedMinutes));
    expect(
      tired.today.earlyDeloadSignal(_jan, monday),
      contains('HRV-Sieben-Tage-Schnitt'),
    );
    // Weeks ahead have no measured night: no guessed fatigue.
    expect(tired.today.earlyDeloadSignal(_jan, monday.addDays(14)), isNull);
  });

  test('the athlete can switch it off', () {
    final tired = build(lastWeek: 0.75);
    addTearDown(tired.db.dispose);
    tired.rules.save(
      _jan,
      tired.rules
          .rulesOf(_jan)
          .withVolume(const VolumeSettings(earlyDeload: false)),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    tired.today.invalidate(_jan);
    final w = tired.today.weekVolume(_jan, today.weekStart, now: now);
    expect(w.deloadMinutes, isNull);
  });

  test('no second deload right after one was taken', () {
    final minutes = <CalendarDay, int>{};
    final monday = today.weekStart;
    for (var i = 1; i <= 56; i++) {
      final d = monday.addDays(-i);
      // Last week 40 % of usual: a deload taken.
      minutes[d] = i <= 7 ? 16 : 40;
    }
    expect(
      DeloadWeek.brought(monday: monday, signal: 'x', minutesByDay: minutes),
      isNull,
    );
    for (var i = 1; i <= 7; i++) {
      minutes[monday.addDays(-i)] = 40;
    }
    final d = DeloadWeek.brought(
      monday: monday,
      signal: 'x',
      minutesByDay: minutes,
    )!;
    expect(d.minutes, (280 * DeloadWeek.factor).round());
    expect(d.early, isTrue);
  });
}
