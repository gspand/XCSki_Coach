/// Vorschläge für Stabi und Mobilisation in der aktuellen Woche.
///
/// Verbindet Plan, Ziele, Verfügbarkeit und Tagesentscheidung mit dem reinen
/// [ActiveRecoveryPlanner]. Trägt nichts ein; übernommen wird ein Vorschlag
/// erst über [CoachPlanService.planRecovery].
library;

import '../domain/training_plan.dart';
import '../intelligence/personal_rules/recovery_frequency.dart';
import '../intelligence/planning/planning_models.dart';
import '../intelligence/workout_selection/daily_coaching_decision.dart';
import '../presentation/decision_card.dart';
import '../training/active_recovery_planner.dart';

/// Wie belastend die Tagesentscheidung ist, aus Sicht der Regeneration.
RecoveryDayLoad recoveryLoadOfDecision(
  DailyCoachingDecision decision, {
  ActiveRecoveryPolicy policy = const ActiveRecoveryPolicy(),
}) {
  if (decision.actionType == CoachingActionType.restDay) {
    return RecoveryDayLoad.rest;
  }
  switch (decision.displayIntensity) {
    case QualitativeIntensityLevel.controlledHard:
    case QualitativeIntensityLevel.veryHard:
    case QualitativeIntensityLevel.allOut:
      return RecoveryDayLoad.hard;
    case QualitativeIntensityLevel.easy:
    case QualitativeIntensityLevel.moderate:
    case QualitativeIntensityLevel.recovery:
      return decision.displayMinutes >= policy.longMinutes
          ? RecoveryDayLoad.long
          : RecoveryDayLoad.easy;
  }
}

/// Die Vorschläge für die Woche, in der [today] liegt.
List<RecoverySuggestion> weekRecoverySuggestions({
  required CalendarDay today,
  required List<PlannedWorkout> weekWorkouts,
  WeeklyAvailability? availability,
  List<TrainingGoal> goals = const [],
  DailyCoachingDecision? todayDecision,
  Map<CalendarDay, RecoveryDayLoad> loads = const {},
  ActiveRecoveryPolicy policy = const ActiveRecoveryPolicy(),
}) {
  final week = recoveryWeekFromPlan(
    weekStart: today.weekStart,
    loads: loads,
    workouts: weekWorkouts,
    availability: availability,
    raceDays: {
      for (final goal in goals)
        if (goal.kind == GoalKind.race && goal.day != null) goal.day!,
    },
    today: today,
    todayLoad: todayDecision == null
        ? null
        : recoveryLoadOfDecision(todayDecision, policy: policy),
    policy: policy,
  );
  return ActiveRecoveryPlanner(
    policy: policy,
  ).suggest(week: week, today: today);
}

/// Vorschläge für jede Kalenderwoche, die [days] Tage ab [today] berühren.
///
/// Der Plan zeigt zwei Wochen. Nur die laufende Woche zu füllen liess am
/// Sonntag einen einzigen Tag übrig, und neue Profile sahen ab Montag keine
/// Stabi und Mobilisation. [loads] sind die Belastungen aus dem Coach-Plan;
/// ohne sie gilt ein offener Tag als ruhig.
List<RecoverySuggestion> horizonRecoverySuggestions({
  required CalendarDay today,
  required List<PlannedWorkout> workouts,
  int days = 14,
  WeeklyAvailability? availability,
  List<TrainingGoal> goals = const [],
  DailyCoachingDecision? todayDecision,
  Map<CalendarDay, RecoveryDayLoad> loads = const {},
  RecoveryFrequency frequency = RecoveryFrequency.defaults,
  ActiveRecoveryPolicy policy = const ActiveRecoveryPolicy(),
}) {
  final last = today.addDays(days - 1);
  // Persönliche Häufigkeit je Woche; die Verteilung bleibt beim Planer.
  ActiveRecoveryPolicy policyOf(CalendarDay weekStart) {
    final f = frequency.forWeek(weekStart);
    return policy.copyWith(
      stabilityPerWeek: f.stability,
      mobilityPerWeek: f.mobility,
      strengthPerWeek: !frequency.strengthOn
          ? 0
          : strengthPerWeekBefore(
              weekStart: weekStart,
              raceDays: [
                for (final goal in goals)
                  if (goal.kind == GoalKind.race && goal.day != null) goal.day!,
              ],
            ),
    );
  }

  return [
    for (
      var start = today.weekStart;
      !last.isBefore(start);
      start = start.addDays(7)
    )
      for (final s in weekRecoverySuggestions(
        today: start.isBefore(today) ? today : start,
        weekWorkouts: [
          for (final w in workouts)
            if (!w.day.isBefore(start) && w.day.isBefore(start.addDays(7))) w,
        ],
        availability: availability,
        goals: goals,
        todayDecision: today.isBefore(start) ? null : todayDecision,
        loads: loads,
        policy: policyOf(start),
      ))
        if (!last.isBefore(s.day)) s,
  ];
}

/// Belastung eines Plantags aus Sicht der Regeneration.
RecoveryDayLoad recoveryLoadOf({
  required bool rest,
  required bool race,
  required bool intense,
  required int minutes,
  ActiveRecoveryPolicy policy = const ActiveRecoveryPolicy(),
}) => race
    ? RecoveryDayLoad.race
    : rest
    ? RecoveryDayLoad.rest
    : intense
    ? RecoveryDayLoad.hard
    : minutes >= policy.longMinutes
    ? RecoveryDayLoad.long
    : RecoveryDayLoad.easy;
