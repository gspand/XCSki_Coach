/// Die eine Rennzeitprognose, weitergerechnet bis zum Renntag.
///
/// Form heute ist die Rennzeitschätzung aus der Übersicht ([RaceEstimate]):
/// dieselbe Zahl an beiden Stellen. [GoalForecastModel] rechnet sie mit den
/// eingetragenen Wochenstunden bis zum Renntag weiter und lernt aus allen
/// rennähnlichen Einheiten, wie stark der Athlet auf Umfang reagiert.
library;

import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';
import 'package:xc_coach/ui/ercolina/goal_outlook_widgets.dart';

import 'coach_store.dart';
import 'race_estimate.dart';

GoalOutlookSource goalOutlookSource(
  CoachStore store,
  String athlete, {
  DateTime? now,
}) {
  final moment = now ?? DateTime.now();
  final today = CalendarDay.ofLocal(moment);
  final sessions = [
    for (final s in trainingSessions(
      store.storage.loadNormalizedSessions(athlete, limit: null),
    ))
      (s.startedAtUtcUs, s.durationSeconds),
  ];
  final current = weeklyHoursBefore(today.addDays(1), sessions);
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
    return const GoalForecastModel().outlook(
      formSeconds: known.$1,
      goal: goal,
      plannedWeeklyHours: availability.trainableMinutesPerWeek / 60,
      currentWeeklyHours: current,
      today: today,
      targetSeconds: targetSeconds,
      efforts: known.$2,
      hoursOf: (e) => weeklyHoursBefore(e.day, sessions),
    );
  };
}
