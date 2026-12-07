// XC-RUHE-2 (Jan, 7.12.2026): «das ist ja nur der Pflicht-Pausentag, aber
// wenn ich mehr brauche, musst du mehr einplanen.» Die Ruhetage der
// Trainingswoche sind das Minimum; der Morgen kann einen zusätzlichen
// verlangen – mit HRV, ohne HRV (Ruhepuls) und ohne Uhr (Check-in). Der
// Athlet entscheidet: Wählt er eine Sportart, trainiert er.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/workout_selection/hard_day_readiness.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_coach/intelligence/workout_selection/rest_need.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);

  /// 120 Tage je 50 min locker gelaufen, ohne Lücke ab vorgestern (gestern
  /// trainiert, damit XC-WOCHE-1 heute nicht ohnehin Ruhe setzt, ist
  /// vorgestern frei – außer [trainedBothDays]). [pulse]: Ruhepuls der
  /// letzten Morgen, heute zuerst; sonst 48 bpm. [sleepHours]: Schlaf
  /// heute.
  CoachStore build({
    List<double> pulse = const [],
    double? sleepHours,
    SubjectiveReadinessState? checkIn,
    bool trainedBothDays = true,
  }) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    final us = now.microsecondsSinceEpoch;
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: 75,
            restDay: weekday == DateTime.monday,
            modalities: {TrainingModality.running, TrainingModality.bikeIndoor},
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: us,
    );
    for (var i = 1; i <= 120; i++) {
      final d = today.addDays(-i);
      // Eine Pause vor drei Tagen: keine sechs Tage am Stück bis heute.
      if (i == 3 || (!trainedBothDays && i == 2)) continue;
      final start = DateTime(d.year, d.month, d.day, 7).toUtc();
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'e${d.key}',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'e${d.key}',
          startedAtUtcUs: start.microsecondsSinceEpoch,
          durationSeconds: 3000,
          movingTimeSeconds: 3000,
          modality: XcModality.running,
          isIndoor: false,
          title: 'easy',
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: us,
      );
    }
    for (var i = 0; i <= 28; i++) {
      final d = today.addDays(-i);
      s.platform.setAppState(
        key: 'xc.personal.$_a.day.${d.key}.summary',
        value: jsonEncode({
          'restingHeartRate': i < pulse.length ? pulse[i] : 48.0 + (i % 3) - 1,
        }),
        nowUtcUs: us,
      );
    }
    if (sleepHours != null) {
      s.platform.setAppState(
        key: 'xc.personal.$_a.day.${today.key}.sleep',
        value: jsonEncode({'sleepTimeSeconds': (sleepHours * 3600).round()}),
        nowUtcUs: us,
      );
    }
    if (checkIn != null) {
      s.storage.saveCheckIn(
        athleteId: _a,
        readiness: checkIn,
        recordedAtUtcUs: us,
      );
    }
    return s;
  }

  CoachDay first(CoachStore s) => s.today.week(_a, now: now, days: 14).first;

  bool isRest(CoachDay d) => d.minutes == 0 && d.prescription == null;

  test('a normal morning plans no extra rest day', () {
    final s = build();
    addTearDown(s.db.dispose);
    final d = first(s);
    expect(isRest(d), isFalse, reason: d.reason);
  });

  test('one elevated morning keeps today easy, not rest', () {
    final s = build(pulse: [55]);
    addTearDown(s.db.dispose);
    final d = first(s);
    expect(isRest(d), isFalse, reason: d.reason);
    expect(d.isIntense, isFalse);
  });

  test('the third elevated morning in a row is an extra rest day', () {
    final s = build(pulse: [55, 55, 55]);
    addTearDown(s.db.dispose);
    final d = first(s);
    expect(isRest(d), isTrue, reason: d.reason);
    expect(d.reason, startsWith(RestNeed.prefix));
    expect(d.reason, contains('Ruhepuls'));
    expect(d.reason, contains('dritten Morgen in Folge'));
  });

  test('after a free day the strain keeps the day easy, not rest again', () {
    final s = build(pulse: [55, 55, 55], trainedBothDays: false);
    addTearDown(s.db.dispose);
    final d = first(s);
    expect(isRest(d), isFalse, reason: d.reason);
  });

  test('several values far below the own baseline: rest at once', () {
    final s = build(pulse: [58], sleepHours: 4.5);
    addTearDown(s.db.dispose);
    final d = first(s);
    expect(isRest(d), isTrue, reason: d.reason);
    expect(d.reason, startsWith(RestNeed.prefix));
    expect(d.reason, contains('deutlich unter'));
  });

  test('without a watch the check-in can ask for rest', () {
    final s = build(
      checkIn: SubjectiveReadinessState(
        perceivedRecovery: 2,
        recordedAt: now.toUtc(),
      ),
    );
    addTearDown(s.db.dispose);
    final d = first(s);
    expect(isRest(d), isTrue, reason: d.reason);
    expect(d.reason, contains('Check-in'));
  });

  test('the extra rest day does not push its minutes onto the week', () {
    final normal = build();
    addTearDown(normal.db.dispose);
    final tired = build(pulse: [55, 55, 55]);
    addTearDown(tired.db.dispose);
    int weekMinutes(CoachStore s) => s.today
        .week(_a, now: now, days: 14)
        .where((d) => d.day.weekStart == today.weekStart)
        .fold<int>(0, (a, d) => a + d.minutes);
    final rest = tired.today
        .week(_a, now: now, days: 14)
        .where((d) => d.day.weekStart == today.weekStart && d.day != today);
    final restNormal = normal.today
        .week(_a, now: now, days: 14)
        .where((d) => d.day.weekStart == today.weekStart && d.day != today);
    expect(weekMinutes(tired), lessThan(weekMinutes(normal)));
    // The other days of the week do not grow.
    expect(
      rest.fold<int>(0, (a, d) => a + d.minutes),
      lessThanOrEqualTo(restNormal.fold<int>(0, (a, d) => a + d.minutes)),
    );
  });

  test('the athlete decides: a chosen sport trains today', () {
    final s = build(pulse: [55, 55, 55]);
    addTearDown(s.db.dispose);
    s.chooseModality(_a, today, XcModality.cycling);
    final d = first(s);
    expect(isRest(d), isFalse, reason: d.reason);
  });

  group('RestNeed', () {
    ObjectiveRecoveryContext pulseCtx(double today) =>
        ObjectiveRecoveryContext.fromSeries(
          hrvMs: const [],
          restingHeartRate: [for (var i = 0; i < 14; i++) 48.0, today],
          sleepSeconds: const [],
        );

    test('three held mornings in a row', () {
      final r = pulseCtx(55);
      final need = RestNeed.of(
        recovery: r,
        before: [pulseCtx(55), pulseCtx(55)],
        readiness: HardDayReadiness.of(recovery: r),
      );
      expect(need?.cause, RestNeedCause.persistentHold);
      expect(
        RestNeed.of(
          recovery: r,
          before: [pulseCtx(55), pulseCtx(49)],
          readiness: HardDayReadiness.of(recovery: r),
        ),
        isNull,
      );
      expect(
        RestNeed.of(
          recovery: r,
          before: [pulseCtx(55), pulseCtx(55)],
          restedRecently: true,
          readiness: HardDayReadiness.of(recovery: r),
        ),
        isNull,
      );
    });

    test('no morning signal: no extra rest from load alone', () {
      expect(RestNeed.of(), isNull);
    });
  });
}
