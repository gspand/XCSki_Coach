/// Die eine Rennzeitprognose, weitergerechnet bis zum Renntag.
///
/// Form heute ist die Rennzeitschätzung aus der Übersicht ([RaceEstimate]):
/// dieselbe Zahl an beiden Stellen. [GoalForecastModel] rechnet sie mit den
/// eingetragenen Wochenstunden bis zum Renntag weiter und lernt aus allen
/// rennähnlichen Einheiten, wie stark der Athlet auf Umfang reagiert.
library;

import 'package:clock/clock.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';
import 'package:xc_coach/ui/ercolina/goal_outlook_widgets.dart';

import 'coach_store.dart';
import 'race_estimate.dart';

/// Longer than this is a recording error, not training.
const maxSessionSeconds = 24 * 3600;

GoalOutlookSource goalOutlookSource(
  CoachStore store,
  String athlete, {
  DateTime? now,
}) {
  final moment = now ?? clock.now();
  final today = CalendarDay.ofLocal(moment);
  // Training time is moving time, as in the planner (one Ist for both): a
  // watch left running carries hours of elapsed time that were never
  // trained (Jan, 25.10.2026: 280 h elapsed, 0 moving, 0 km). Without moving
  // time the elapsed time counts, but no session lasts longer than a day.
  final sessions = [
    for (final s in trainingSessions(
      store.storage.loadNormalizedSessions(athlete, limit: null),
    ))
      (
        s.startedAtUtcUs,
        s.movingTimeSeconds > 0
            ? s.movingTimeSeconds
            : s.durationSeconds <= maxSessionSeconds
            ? s.durationSeconds
            : 0,
      ),
  ];
  final current = weeklyHoursBefore(today.addDays(1), sessions);
  final rampOn = store.rules.rulesOf(athlete).volume.autoRampUp;
  // Die Schätzung je Distanz nur einmal: der Zieleditor fragt bei jeder
  // Eingabe neu.
  final cache = <double, (int, List<RaceResult>)?>{};
  (int, List<RaceResult>)? basis(double km) => cache.putIfAbsent(km, () {
    final form = RaceEstimate.of(store, athlete, distanceKm: km, now: moment);
    if (form == null) return null;
    return (
      form.seconds,
      [
        for (final e in RaceEstimate.efforts(
          store,
          athlete,
          distanceKm: km,
          now: moment,
        ))
          RaceResult(
            id: e.basis.id,
            day: CalendarDay.ofLocal(e.basis.startedAtLocal),
            distanceKm: e.basisKm,
            seconds: e.basisSeconds,
          ),
      ],
    );
  });
  return (goal, availability, targetSeconds) {
    final km = goal.distanceKm;
    if (km == null || km <= 0) return null;
    final known = basis(km);
    if (known == null) return null;
    // The forecast trains like the plan: the available time, at most the
    // own weekly budget, and the plan's ramp – 1.3 × per week with the
    // Steigerungsgrenze (XC-UMFANG-2), the full volume at once without it.
    // Before, a fixed +10 %/week ignored both (Jan, 29.11.2026: 10 h from
    // tomorrow, the forecast still assumed under 6 h on race day).
    final available = availability.trainableMinutesPerWeek;
    final budget = store.ownWeeklyMinutes(athlete);
    final planned = budget == null || budget > available ? available : budget;
    return GoalForecastModel(
      maxWeeklyRamp: rampOn
          ? CanonicalTodayService.progressionFactor - 1
          : double.infinity,
    ).outlook(
      formSeconds: known.$1,
      goal: goal,
      plannedWeeklyHours: planned / 60,
      currentWeeklyHours: current,
      today: today,
      targetSeconds: targetSeconds,
      efforts: known.$2,
      hoursOf: (e) => weeklyHoursBefore(e.day, sessions),
    );
  };
}
