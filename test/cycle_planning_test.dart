import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/female_athlete_repository.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/female_athlete/female_athlete_models.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_cycle.dart';
import 'package:xc_ski_coach/garmin_personal.dart';

const _karina = 'karina-puercher';

void main() {
  final now = DateTime(2026, 11, 28, 8);
  final today = CalendarDay.ofLocal(now);

  test('Garmin cycle days become periods and steer hard sessions', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: today.addDays(63),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 9000,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _karina,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    // Four weeks of easy training, so the coach plans hard sessions.
    for (var i = 1; i <= 28; i++) {
      final d = today.addDays(-i);
      // Yesterday rest: otherwise today is the rest after six training days.
      if (i == 1) continue;
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'run-$i',
          athleteId: _karina,
          source: NormalizedSessionSource.manual,
          sourceId: 'run-$i',
          startedAtUtcUs: DateTime(
            d.year,
            d.month,
            d.day,
            9,
          ).toUtc().microsecondsSinceEpoch,
          durationSeconds: 50 * 60,
          movingTimeSeconds: 50 * 60,
          modality: XcModality.running,
          isIndoor: false,
          title: 'Lauf',
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
          dataQuality: const SessionDataQuality(confidence: 1),
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    final garmin = GarminArchive(s, _karina)..setCycle(true);
    expect(garmin.cycleEnabled, isTrue);
    // Two full cycles of 28 days; the third starts today.
    final firstStart = today.addDays(-56);
    for (var i = 0; i < 56; i++) {
      final d = firstStart.addDays(i);
      if (today.isBefore(d)) break;
      garmin.save(d.key, 'cycle', {'dayInCycle': i % 28 + 1});
    }
    expect(garminCycleStarts(garmin), [firstStart, firstStart.addDays(28)]);
    expect(syncGarminCycle(s, _karina), 2);
    expect(syncGarminCycle(s, _karina), 0, reason: 'no duplicates');
    final profile = SqliteFemaleAthleteRepository(s.db).getProfile(_karina)!;
    expect(profile.optIn, FemaleCycleTrackingOptIn.enabled);
    s.cycleChanged(_karina);

    final next = firstStart.addDays(56);
    expect(s.cycleOn(_karina, next)?.day, 1);
    expect(s.cycleOn(_karina, next)?.phase, 'Menstruation');
    final week = s.today.week(_karina, now: now, days: 7);
    for (final d in week) {
      final n = s.cycleOn(_karina, d.day)?.day;
      if (n != null && n <= 2) {
        expect(d.isIntense, isFalse, reason: '${d.day.key} Tag $n');
      }
    }
    // Switched off, the rule no longer applies.
    s.setCycleAdapt(_karina, false);
    expect(s.cycleAdapt(_karina), isFalse);
    final free = s.today.week(_karina, now: now, days: 7);
    // Without the rule the coach puts the due hard session on day 1.
    expect(week.first.isIntense, isFalse);
    expect(free.first.isIntense, isTrue);
  });

  test('a male profile never gets cycle planning', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    expect(s.cycleOn('own-athlete', today), isNull);
  });
}
