import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'health_trend.dart';
import 'plan_actual.dart';

/// Training and recovery of one 28-day window.
class FormWindow {
  const FormWindow({
    required this.end,
    required this.days,
    required this.trainingHours,
    required this.skiHours,
    required this.sessions,
    required this.restingHr,
    required this.hrv,
    required this.sleepHours,
    required this.vo2,
    required this.healthDays,
  });

  final CalendarDay end;
  final int days;
  final double trainingHours, skiHours;
  final int sessions;

  /// Averages over the days with a value; null without any.
  final double? restingHr, hrv, sleepHours;

  /// Latest Garmin VO₂max in the window.
  final double? vo2;

  /// Days with at least one Garmin health value.
  final int healthDays;

  CalendarDay get start => end.addDays(1 - days);

  static FormWindow of(
    CoachStore store,
    String athlete,
    CalendarDay end, {
    int days = 28,
  }) {
    final start = end.addDays(1 - days);
    final sessions = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: DateTime(
          start.year,
          start.month,
          start.day,
        ).microsecondsSinceEpoch,
        toUtcUs:
            DateTime(end.year, end.month, end.day + 1).microsecondsSinceEpoch -
            1,
        limit: null,
      ),
    );
    final garmin = GarminArchive(store, athlete);
    double? average(HealthMeasure m) {
      final v = m.series(garmin, end, days: days).nonNulls.toList();
      return v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;
    }

    final pulse = HealthMeasure.pulse.series(garmin, end, days: days);
    final vo2 = HealthMeasure.vo2.series(garmin, end, days: days).nonNulls;
    final sleep = average(HealthMeasure.sleep);
    return FormWindow(
      end: end,
      days: days,
      trainingHours: sessions.fold(0, (a, s) => a + s.movingTimeSeconds) / 3600,
      skiHours:
          sessions
              .where((s) => s.modality.isSkiing && !s.modality.isErcolina)
              .fold(0, (a, s) => a + s.movingTimeSeconds) /
          3600,
      // One training = recordings less than 20 min apart (as in the diary).
      sessions: trainingUnits(
        sessions.where((s) => s.movingTimeSeconds >= 120).toList(),
      ).length,
      restingHr: average(HealthMeasure.pulse),
      hrv: average(HealthMeasure.hrv),
      sleepHours: sleep == null ? null : sleep / 3600,
      vo2: vo2.isEmpty ? null : vo2.last,
      healthDays: pulse.nonNulls.length,
    );
  }
}

/// Now against the previous 28 days and the same 28 days a year earlier.
class FormComparison {
  const FormComparison(this.now, this.previousMonth, this.previousYear);
  final FormWindow now, previousMonth, previousYear;

  static FormComparison of(CoachStore store, String athlete, CalendarDay day) =>
      FormComparison(
        FormWindow.of(store, athlete, day),
        FormWindow.of(store, athlete, day.addDays(-28)),
        // 52 weeks back: same weekdays, no leap-day edge.
        FormWindow.of(store, athlete, day.addDays(-364)),
      );
}
