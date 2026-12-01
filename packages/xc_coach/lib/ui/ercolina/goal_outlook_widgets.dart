/// Form heute, realistische Zeit am Renntag und die Lücke zur Zielzeit.
library;

import 'package:flutter/material.dart';

import '../../intelligence/planning/planning_models.dart';
import '../../intelligence/training_need/personal_performance_calibration.dart';
import '../design_system.dart';

/// Liefert die Prognose für ein Ziel bei den gegebenen Wochenzeiten. Die
/// App setzt sie aus ihrer Rennzeitschätzung zusammen; null ohne Formstand.
typedef GoalOutlookSource =
    GoalOutlook? Function(
      TrainingGoal goal,
      WeeklyAvailability availability,
      int? targetSeconds,
    );

String hoursMinutes(int seconds) {
  final minutes = (seconds / 60).round();
  return '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
}

/// Eine Zeile für die Zielliste.
String outlookSummary(GoalOutlook o) {
  final r = o.raceDay;
  final tail = o.targetOutOfReach
      ? ' · Ziel bis dahin nicht erreichbar'
      : o.needsMoreHours
      ? ' · braucht ca. ${formatWeeklyHours(o.requiredWeeklyHours!)}/Wo'
      : '';
  return 'Prognose am Renntag: ${hoursMinutes(r.seconds)} '
      '(${hoursMinutes(r.fastest)}–${hoursMinutes(r.slowest)})$tail';
}

Color outlookColor(GoalOutlook o) => o.targetOutOfReach
    ? GiuliaTokens.error
    : o.needsMoreHours
    ? GiuliaTokens.warning
    : GiuliaTokens.success;

/// Wo du stehst, wo du mit deinen Stunden am Renntag ankommst, und was die
/// Zielzeit verlangt.
class GoalOutlookCard extends StatelessWidget {
  const GoalOutlookCard({super.key, required this.outlook});

  final GoalOutlook outlook;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final o = outlook;
    final target = o.targetSeconds;
    final gap = o.gapSeconds;
    final hours = formatWeeklyHours(o.plannedWeeklyHours);
    final verdict = target == null
        ? 'Trag eine Zielzeit ein, dann zeigt der Coach die Lücke.'
        : o.targetOutOfReach
        ? 'Bis zum Renntag auch mit 20 h pro Woche nicht erreichbar. Der '
              'Coach plant mit der Zeit, die deine Woche hergibt; realistisch '
              'damit: ${hoursMinutes(o.raceDay.seconds)} h.'
        : o.needsMoreHours
        ? 'Mit $hours pro Woche schließt sich die Lücke nicht. Dafür bräuchte '
              'es ab jetzt etwa ${formatWeeklyHours(o.requiredWeeklyHours!)} '
              'pro Woche.'
        : 'Mit $hours pro Woche erreichbar.';
    return GiuliaPanel(
      key: const Key('goal-outlook'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Deine Prognose', style: text.titleSmall),
          const SizedBox(height: GiuliaTokens.spacingS),
          _Row(label: 'Form heute', range: o.currentForm),
          _Row(label: 'Am Renntag mit $hours/Wo', range: o.raceDay),
          if (target != null)
            Padding(
              padding: const EdgeInsets.only(bottom: GiuliaTokens.spacingXs),
              child: Row(
                children: [
                  Expanded(child: Text('Zielzeit', style: text.bodyMedium)),
                  Text(hoursMinutes(target), style: text.titleMedium),
                  const SizedBox(width: GiuliaTokens.spacingS),
                  SizedBox(
                    width: 120,
                    child: Text(
                      gap! > 0
                          ? '${(gap / 60).round()} min zu langsam'
                          : '${(-gap / 60).round()} min Reserve',
                      textAlign: TextAlign.right,
                      style: text.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: GiuliaTokens.spacingS),
          Text(
            verdict,
            key: const Key('goal-outlook-verdict'),
            style: text.bodyMedium?.copyWith(color: outlookColor(o)),
          ),
          if (o.targetProbability case final p?) ...[
            const SizedBox(height: GiuliaTokens.spacingXs),
            Text(
              'Wahrscheinlichkeit, die Zielzeit zu erreichen: '
              '${(p * 100).round()} %',
              style: text.bodySmall,
            ),
          ],
          const SizedBox(height: GiuliaTokens.spacingXs),
          Text(
            describeOutlook(o),
            style: text.bodySmall?.copyWith(color: GiuliaTokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.range});

  final String label;
  final TimeRange range;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: GiuliaTokens.spacingXs),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.bodyMedium)),
          Text(hoursMinutes(range.seconds), style: text.titleMedium),
          const SizedBox(width: GiuliaTokens.spacingS),
          SizedBox(
            width: 120,
            child: Text(
              '${hoursMinutes(range.fastest)}–${hoursMinutes(range.slowest)}',
              textAlign: TextAlign.right,
              style: text.bodySmall?.copyWith(
                color: GiuliaTokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
