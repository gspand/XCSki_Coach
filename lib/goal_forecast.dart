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
import 'package:xc_coach/intelligence/planning/planning_models.dart';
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
  // XC-PROGNOSE-3: the Ist weighted like the model's adaptation (τ 6
  // weeks), for today and for every effort the sensitivity learns from.
  const model = GoalForecastModel();
  double? hoursBefore(CalendarDay day) => weeklyHoursBefore(
    day,
    sessions,
    timeConstantWeeks: model.adaptationTimeConstantWeeks,
  );
  final current = hoursBefore(today.addDays(1));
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
    // Without a saved week the plan uses the standard week and takes the
    // sports from the profile: its days have no sports of their own, and
    // trainableMinutesPerWeek counted 0 min. A fresh install then planned
    // its out-of-reach Soll with the Ist alone (Build 102: 150 instead of
    // 345–435 min a week).
    final available = identical(availability, WeeklyAvailability.standard)
        ? availability.days
              .where((d) => !d.restDay)
              .fold(0, (sum, d) => sum + d.minutes)
        : availability.trainableMinutesPerWeek;
    final budget = store.ownWeeklyMinutes(athlete);
    var planned = budget == null || budget > available ? available : budget;
    // XC-PROGNOSE-2: with an own volume the forecast trains what the plan
    // actually lays out in normal weeks, not the setting: the week cannot
    // always carry it (no two very long days in a row, long session at most
    // the race length). Real data 01.12.2026: 780 min set, 625–650 planned,
    // the forecast assumed 780. Without an own volume the Soll comes from
    // this forecast and sets the plan itself, so there is nothing to cap.
    if (budget != null) {
      final laidOut = plannedBuildWeekMinutes(store, athlete, moment);
      if (laidOut != null && laidOut < planned) planned = laidOut;
    }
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
      hoursOf: (e) => hoursBefore(e.day),
    );
  };
}

/// The weekly minutes the plan lays out in normal weeks: the mean of the
/// next (at most four) build weeks of the season arc from this week,
/// without deload and taper; null without such a week.
int? plannedBuildWeekMinutes(CoachStore store, String athlete, DateTime now) {
  final today = CalendarDay.ofLocal(now);
  final normal = [
    for (final w in store.today.seasonArc(athlete, now: now).weeks)
      if (!w.prescription.deload &&
          !w.prescription.taper &&
          !w.monday.isBefore(today.weekStart) &&
          w.plannedMinutes > 0)
        w.plannedMinutes,
  ].take(4).toList();
  return normal.isEmpty
      ? null
      : normal.reduce((a, b) => a + b) ~/ normal.length;
}
