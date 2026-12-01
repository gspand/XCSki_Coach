// XC-ZONEN-2: the measured intensity distribution of the last four weeks
// against the target, and what the planner does with it.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/measured_zones.dart';

const _a = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);

  /// 56 days of 60-min rides, every 4th day with [hardMinutes] at [hardHr]
  /// inside, the rest at 130 bpm; HFmax 190 → borders 156 / 165 bpm.
  CoachStore build({
    required int hardMinutes,
    required int hardHr,
    int raceInDays = 70,
  }) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    final us = now.microsecondsSinceEpoch;
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: 75,
            modalities: {TrainingModality.running, TrainingModality.bikeIndoor},
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: us,
    );
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Rennen',
        day: today.addDays(raceInDays),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 9000,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: us,
    );
    s.platform.recordAttribute(
      id: 'hfmax',
      athleteId: _a,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 190,
      unit: 'bpm',
      effectiveFromUtcUs: DateTime(2026, 1, 1).microsecondsSinceEpoch,
      recordedAtUtcUs: us,
    );
    for (var i = 1; i <= 56; i++) {
      final d = today.addDays(-i);
      final start = DateTime(d.year, d.month, d.day, 7).toUtc();
      final hard = i % 4 == 0;
      final samples = [
        for (var t = 0; t < 3600; t += 5)
          {
            'timestamp': start.add(Duration(seconds: t)).toIso8601String(),
            'heartRate': hard && t >= 1200 && t < 1200 + hardMinutes * 60
                ? hardHr
                : 130,
          },
      ];
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'ride${d.key}',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'ride${d.key}',
          startedAtUtcUs: start.microsecondsSinceEpoch,
          durationSeconds: 3600,
          movingTimeSeconds: 3600,
          modality: XcModality.cycling,
          isIndoor: true,
          title: 'Rad',
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
            peakHeartRateBpm: 150,
          ),
          rawMetadata: {
            'garmin': {'samples': samples},
          },
        ),
        nowUtcUs: us,
      );
    }
    return s;
  }

  test('zone time comes from the heart-rate stream', () {
    final s = build(hardMinutes: 20, hardHr: 160);
    addTearDown(s.db.dispose);
    final z = MeasuredZones.of(s, _a, to: today.addDays(-1));
    // 28 rides, 7 of them with 20 min between the borders.
    expect(z.total, closeTo(28 * 60, 1));
    expect(z.mid, closeTo(7 * 20, 1));
    expect(z.high, closeTo(0, 1));
    expect(z.rough, isFalse);
  });

  test('little zone 2 opens a threshold block', () {
    final s = build(hardMinutes: 5, hardHr: 160);
    addTearDown(s.db.dispose);
    final m = s.today.measuredIntensity(_a, today)!;
    expect(m.midPercent, lessThan(m.targetMid / 2));
    expect(m.midGap, isTrue);
    expect(m.action, contains('zwei Schwelleneinheiten'));
    final week = s.today.seasonArc(_a, now: now).weeks.first;
    expect(
      week.prescription.hard.where((k) => k == SlotKind.threshold).length,
      2,
    );
  });

  test('too much zone 3: no interval day this week and next', () {
    final s = build(hardMinutes: 40, hardHr: 178, raceInDays: 30);
    addTearDown(s.db.dispose);
    final m = s.today.measuredIntensity(_a, today)!;
    expect(m.highOver, isTrue);
    final weeks = s.today.seasonArc(_a, now: now).weeks;
    for (final w in weeks.take(2)) {
      expect(w.prescription.hard, isNot(contains(SlotKind.vo2max)));
    }
    // The same athlete without the zone-3 excess gets interval days in
    // these weeks: the rule, not the phase, removed them.
    final calm = build(hardMinutes: 30, hardHr: 160, raceInDays: 30);
    addTearDown(calm.db.dispose);
    final calmWeeks = calm.today.seasonArc(_a, now: now).weeks;
    expect(
      calmWeeks.take(2).expand((w) => w.prescription.hard),
      contains(SlotKind.vo2max),
    );
  });

  test('balanced: nothing changes', () {
    final s = build(hardMinutes: 30, hardHr: 160);
    addTearDown(s.db.dispose);
    final m = s.today.measuredIntensity(_a, today)!;
    expect(m.midGap, isFalse);
    expect(m.highOver, isFalse);
    expect(m.action, isNull);
  });
}
