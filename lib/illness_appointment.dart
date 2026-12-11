/// XC-KRANK-1 · Eingetragene Termine bei Krankheit: der Coach empfiehlt,
/// der Athlet entscheidet.
///
/// Selbst eingetragene Rennen (Hauptziel und weitere Rennen) und feste,
/// selbst eingetragene Einheiten sagt «Krank» nicht von sich aus ab. Trifft
/// die Krankheit einen solchen Termin ([IllnessReturn.appointmentAdvice]),
/// steht er auf Heute und im Plan mit «Krank – Empfehlung: absagen oder
/// verschieben», einer kurzen Begründung und dem Knopf «Absagen»: Ein Tipp
/// archiviert das Rennen bzw. lässt die feste Einheit aus, eine Meldung
/// bietet «Rückgängig».
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/workout_selection/illness_return.dart';

import 'coach_store.dart';
import 'xc_design.dart';

/// Ein eingetragener Termin, den die Krankheit trifft.
class IllnessAppointment {
  const IllnessAppointment({
    required this.id,
    required this.day,
    required this.title,
    required this.reason,
    this.goal,
    this.workout,
  });

  /// Ziel- bzw. Einheiten-ID.
  final String id;
  final CalendarDay day;
  final String title;
  final String reason;

  /// Das Rennen (ein Rennziel) oder die feste Einheit.
  final TrainingGoal? goal;
  final PlannedWorkout? workout;

  bool get isRace => goal != null;
}

/// Die eingetragenen Termine an [day], die die Krankheit trifft; leer ohne
/// Krankheit, ohne Termin oder vor heute.
List<IllnessAppointment> illnessAppointments(
  CoachStore store,
  String athlete,
  CalendarDay day, {
  DateTime? now,
}) {
  final episodes = store.illnesses(athlete);
  if (episodes.isEmpty) return const [];
  final today = CalendarDay.ofLocal((now ?? clock.now()).toLocal());
  if (day.isBefore(today)) return const [];
  final out = <IllnessAppointment>[];
  for (final g in store.goals.goalsOf(athlete)) {
    if (g.kind != GoalKind.race || g.day != day || g.id == null) continue;
    final reason = IllnessReturn.appointmentAdvice(
      day,
      episodes,
      today: today,
      minutes: SideRaceDay(g, SideRaceRole.race).raceMinutes,
      race: true,
    );
    if (reason == null) continue;
    out.add(
      IllnessAppointment(
        id: g.id!,
        day: day,
        title: 'Rennen: ${g.name}',
        reason: reason,
        goal: g,
      ),
    );
  }
  for (final w in store.plans.planOf(athlete, from: day, to: day).workouts) {
    if (!w.isOpen || w.isStarted) continue;
    final reason = IllnessReturn.appointmentAdvice(
      day,
      episodes,
      today: today,
      minutes: w.durationSeconds ~/ 60,
      hard: CanonicalTodayService.intenseIntensity(w.intensity),
    );
    if (reason == null) continue;
    out.add(
      IllnessAppointment(
        id: w.id,
        day: day,
        title: 'Deine eigene Einheit: ${w.goal}',
        reason: reason,
        workout: w,
      ),
    );
  }
  return out;
}

/// Sagt [a] ab: das Rennen wird archiviert, die feste Einheit ausgelassen.
/// Gibt zurück, was die Absage zurücknimmt.
VoidCallback cancelIllnessAppointment(
  CoachStore store,
  String athlete,
  IllnessAppointment a,
) {
  final us = clock.now().toUtc().microsecondsSinceEpoch;
  if (a.goal != null) {
    store.goals.archiveGoal(a.id, nowUtcUs: us);
    store.today.invalidate(athlete);
    return () {
      store.goals.restoreGoal(
        a.id,
        nowUtcUs: clock.now().toUtc().microsecondsSinceEpoch,
      );
      store.today.invalidate(athlete);
    };
  }
  final service = CoachPlanService(
    repository: store.plans,
    organizationId: organization,
    userId: owner,
  );
  service.skip(a.workout!);
  store.today.invalidate(athlete);
  return () {
    service.replan(a.workout!);
    store.today.invalidate(athlete);
  };
}

/// Die Empfehlung zu den Terminen eines Tages; nichts, wenn keiner
/// betroffen ist.
class IllnessAppointmentNotice extends StatelessWidget {
  const IllnessAppointmentNotice({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
    required this.onChanged,
    this.now,
  });

  final CoachStore store;
  final String athlete;
  final CalendarDay day;

  /// Der Plan muss neu rechnen (abgesagt oder zurückgenommen).
  final VoidCallback onChanged;
  final DateTime? now;

  void _cancel(BuildContext context, IllnessAppointment a) {
    final undo = cancelIllnessAppointment(store, athlete, a);
    final changed = onChanged;
    onChanged();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            a.isRace
                ? 'Abgesagt: ${a.goal!.name}. Der Plan rechnet neu.'
                : 'Abgesagt: ${a.workout!.goal}. Der Plan rechnet neu.',
          ),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: 'Rückgängig',
            onPressed: () {
              undo();
              changed();
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final list = illnessAppointments(store, athlete, day, now: now);
    if (list.isEmpty) return const SizedBox.shrink();
    final c = XcColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final a in list)
          Container(
            key: ValueKey('ill-appointment-${a.id}'),
            margin: const EdgeInsets.only(bottom: Gap.xs),
            padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.s),
            decoration: BoxDecoration(
              color: c.alert.withValues(alpha: .08),
              border: Border.all(color: c.alert.withValues(alpha: .5)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.sick_outlined, size: 20, color: c.alert),
                    const SizedBox(width: Gap.s),
                    Expanded(
                      child: Text(
                        IllnessReturn.appointmentTitle,
                        style: XcType.body(
                          c,
                        ).copyWith(fontWeight: FontWeight.w700, color: c.alert),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Gap.xs),
                Text(
                  a.title,
                  style: XcType.body(c).copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(a.reason, style: XcType.small(c).copyWith(color: c.ink)),
                const SizedBox(height: Gap.xs),
                Wrap(
                  spacing: Gap.s,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      key: ValueKey('ill-cancel-${a.id}'),
                      onPressed: () => _cancel(context, a),
                      style: FilledButton.styleFrom(
                        backgroundColor: c.alert,
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.event_busy_outlined, size: 18),
                      label: const Text('Absagen'),
                    ),
                    Text(
                      'Du entscheidest: ohne Tipp bleibt der Termin.',
                      style: XcType.small(c),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
