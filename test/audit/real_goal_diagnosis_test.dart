// Diagnosis of the goal Soll (XC-SOLL-1) on a copy of a real coach database:
// which link of the chain form → race day → required hours is missing.
//
//   XC_GOAL_DB=/path/to/xc-coach.db \
//   flutter test test/audit/real_goal_diagnosis_test.dart
//
// Optional: XC_GOAL_ATHLETE (default own-athlete), XC_GOAL_NOW (ISO time),
// XC_GOAL_OUT (report file). Prints aggregates only, no raw samples. Opens
// the database read-only (no copy needed); everything here only reads.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/goal_forecast.dart';
import 'package:xc_ski_coach/race_estimate.dart';
import 'package:xc_ski_coach/training_targets.dart';

void main() {
  final path = Platform.environment['XC_GOAL_DB'];
  final athlete = Platform.environment['XC_GOAL_ATHLETE'] ?? 'own-athlete';
  test(
    'diagnose the goal Soll',
    () {
      final s = CoachStore(GiuliaDatabase.readOnly(path!));
      final now =
          DateTime.tryParse(Platform.environment['XC_GOAL_NOW'] ?? '') ??
          DateTime.now();
      final today = CalendarDay.ofLocal(now);
      final out = StringBuffer('# Ziel-Diagnose $athlete, ${today.key}\n\n');
      final refs = IntensityReferences.load(s, athlete, now: now);
      out.writeln('HFmax ${refs.maxHr} (geschätzt ${refs.maxHrEstimated})');
      for (final t in refs.tests.values) {
        out.writeln(
          '- Stufentest ${t.sport} ${t.date.toIso8601String().split('T').first}: '
          'LT1 ${t.lt1Load} ${t.unit} / ${t.lt1Hr} bpm, '
          'LT2 ${t.lt2Load} ${t.unit} / ${t.lt2Hr} bpm',
        );
      }
      final goals = s.goals
          .goalsOf(athlete)
          .where((g) => g.day == null || !g.day!.isBefore(today));
      final goal = TrainingGoal.primary(goals, today);
      out.writeln(
        'Ziel: ${goal?.name} ${goal?.day?.key} ${goal?.distanceKm} km '
        'Zielzeit ${goal?.targetSeconds}',
      );
      final km = goal?.distanceKm ?? 50;

      // Ski sessions of the window and why each one is or is not race-like.
      final maxHr = refs.maxHr;
      final ski = s.storage
          .loadNormalizedSessions(
            athlete,
            fromUtcUs: now
                .subtract(const Duration(days: 548))
                .microsecondsSinceEpoch,
            toUtcUs: now.microsecondsSinceEpoch,
            limit: null,
          )
          .where((x) => x.modality.isSkiing)
          .toList();
      final reasons = <String, int>{};
      for (final x in ski) {
        final km = (x.distanceMetres ?? 0) / 1000;
        final hr = x.internalMetrics.averageHeartRateBpm;
        final elapsed = x.durationSeconds, moving = x.movingTimeSeconds;
        final why = x.modality.isErcolina || x.modality.isRollerSkiing
            ? 'kein Schnee'
            : km < RaceEstimate.minKm
            ? '< 15 km'
            : hr == null
            ? 'keine Ø-HF'
            : elapsed <= 0 || moving <= 0 || elapsed > moving * 1.1
            ? 'Pausen > 10 %'
            : maxHr == null || hr < RaceEstimate.minHeartRateShare * maxHr
            ? 'Ø-HF < 85 %'
            : 'rennähnlich';
        reasons[why] = (reasons[why] ?? 0) + 1;
      }
      out.writeln('Ski-Einheiten 18 Monate: ${ski.length}, $reasons');
      final best = [...ski]
        ..retainWhere(
          (x) =>
              !x.modality.isErcolina &&
              !x.modality.isRollerSkiing &&
              (x.distanceMetres ?? 0) >= 15000 &&
              x.internalMetrics.averageHeartRateBpm != null,
        )
        ..sort(
          (a, b) => b.internalMetrics.averageHeartRateBpm!.compareTo(
            a.internalMetrics.averageHeartRateBpm!,
          ),
        );
      for (final x in best.take(5)) {
        out.writeln(
          '- ${CalendarDay.ofLocal(x.startedAtLocal).key} '
          '${((x.distanceMetres ?? 0) / 1000).toStringAsFixed(1)} km '
          '${x.durationSeconds ~/ 60}/${x.movingTimeSeconds ~/ 60} min '
          'Ø ${x.internalMetrics.averageHeartRateBpm} bpm',
        );
      }

      final estimate = RaceEstimate.of(s, athlete, distanceKm: km, now: now);
      out.writeln(
        'RaceEstimate: ${estimate == null ? 'null' : '${RaceEstimate.clock(estimate.seconds)} aus ${estimate.basisLabel}, Form ${estimate.formNote ?? '-'} (${estimate.formFactor})'}',
      );
      final efforts = RaceEstimate.efforts(
        s,
        athlete,
        distanceKm: km,
        now: now,
      );
      out.writeln('Rennähnliche Einheiten: ${efforts.length}');
      final sessions = [
        for (final x in trainingSessions(
          s.storage.loadNormalizedSessions(athlete, limit: null),
        ))
          (x.startedAtUtcUs, x.movingTimeSeconds),
      ];
      out.writeln(
        'Ist-Stunden Bewegungszeit (12 Wo): ${weeklyHoursBefore(today.addDays(1), sessions)}',
      );
      if (goal != null) {
        final av =
            s.goals.availabilityOf(athlete) ?? WeeklyAvailability.fallback;
        final o = goalOutlookSource(s, athlete, now: now)(
          goal,
          av,
          goal.targetSeconds,
        );
        out.writeln(
          'Outlook: ${o == null ? 'null' : 'Renntag ${RaceEstimate.clock(o.raceDay.seconds)} '
                    '(${RaceEstimate.clock(o.raceDay.fastest)}–${RaceEstimate.clock(o.raceDay.slowest)}), '
                    'geplant ${o.plannedWeeklyHours.toStringAsFixed(1)} h, Ist ${o.currentWeeklyHours.toStringAsFixed(1)} h, '
                    'nötig ${o.requiredWeeklyHours}, P ${o.targetProbability?.toStringAsFixed(2)}, '
                    's ${o.sensitivity.toStringAsFixed(2)}±${o.sensitivitySd.toStringAsFixed(2)} (n ${o.effortCount})'}',
        );
      }
      out.writeln('Soll: ${s.goalWeeklyMinutes(athlete, now: now)}');
      // ignore: avoid_print
      print(out);
      final target = Platform.environment['XC_GOAL_OUT'];
      if (target != null) File(target).writeAsStringSync(out.toString());
    },
    skip: path == null ? 'XC_GOAL_DB not set' : false,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
