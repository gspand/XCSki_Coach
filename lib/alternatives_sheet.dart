/// «Alternatives Training»: two sessions without skiing for one day, one of
/// which the athlete picks. The coach then plans that day in that sport.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/presentation/decision_card.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'day_exception_sheet.dart';
import 'plan_evidence.dart';
import 'targets_view.dart';
import 'today_home.dart';
import 'training_targets.dart';
import 'xc_design.dart';

/// Shows the two suggestions; true when the plan of [day] changed.
Future<bool> showAlternatives(
  BuildContext context, {
  required CoachStore store,
  required String athlete,
  required PlanDay day,
}) async {
  final options = store.today.alternatives(
    athlete,
    day.day,
    minutes: day.isRest ? null : day.minutes,
  );
  final refs = IntensityReferences.load(store, athlete);
  final chosen = store.chosenModality(athlete, day.day);
  var holiday = false;
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 900),
    builder: (context) => _AlternativesSheet(
      day: day,
      options: options,
      refs: refs,
      chosenLabel: chosen?.label,
      onChoose: (d) {
        store.chooseModality(athlete, day.day, d.prescribedWorkout!.modality);
        Navigator.pop(context, true);
      },
      onReset: chosen == null
          ? null
          : () {
              store.chooseModality(athlete, day.day, null);
              Navigator.pop(context, true);
            },
      // XC-TAG-1: a weekday on the trail (holiday, ski trip) – ski instead.
      onSki: (day.modality ?? '').startsWith('Langlauf')
          ? null
          : (m) {
              final old = store.dayException(athlete, day.day);
              store.setDayException(
                athlete,
                day.day,
                day.day,
                DayException(
                  minutes: old != null && old.minutes >= 90
                      ? old.minutes
                      : (day.minutes >= 90 ? day.minutes : 120),
                  modalities: {
                    XcModality.skiSkating,
                    XcModality.skiClassic,
                    ...?old?.modalities,
                  },
                  note: old?.note ?? 'Loipe',
                ),
              );
              store.chooseModality(athlete, day.day, m);
              Navigator.pop(context, true);
            },
      onHoliday: () {
        holiday = true;
        Navigator.pop(context, false);
      },
    ),
  );
  if (holiday && context.mounted) {
    return showDayException(
      context,
      store: store,
      athlete: athlete,
      from: day.day,
      skiTrip: true,
    );
  }
  return changed ?? false;
}

class _AlternativesSheet extends StatelessWidget {
  const _AlternativesSheet({
    required this.day,
    required this.options,
    required this.refs,
    required this.chosenLabel,
    required this.onChoose,
    required this.onReset,
    required this.onSki,
    required this.onHoliday,
  });
  final ValueChanged<XcModality>? onSki;
  final VoidCallback onHoliday;
  final PlanDay day;
  final List<DailyCoachingDecision> options;
  final IntensityReferences refs;
  final String? chosenLabel;
  final ValueChanged<DailyCoachingDecision> onChoose;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = day.day;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .88,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Alternatives Training · ${weekdayOf(d).substring(0, 2)} ${d.day}.${d.month}.',
                    style: XcType.title(c).copyWith(fontSize: 26),
                  ),
                  const SizedBox(height: Gap.xs),
                  Text(
                    day.isRest
                        ? 'Geplant ist ein Ruhetag. Wenn du trotzdem trainieren willst:'
                        : 'Statt „${day.title}“ (${formatMinutes(day.minutes)}). '
                              'Langlauf, wenn du an diesem Tag auf die Loipe kannst, oder zwei '
                              'Vorschläge ohne Langlauf, passend zu Bedarf und Erholung:',
                    style: XcType.small(c),
                  ),
                  if (chosenLabel != null) ...[
                    const SizedBox(height: Gap.s),
                    Text(
                      'Für diesen Tag hast du bereits $chosenLabel gewählt.',
                      style: XcType.small(c).copyWith(color: c.warn),
                    ),
                  ],
                  const SizedBox(height: Gap.m),
                  if (onSki != null) ...[
                    _SkiInstead(onSki: onSki!, onHoliday: onHoliday),
                    const SizedBox(height: Gap.m),
                  ],
                  if (options.isEmpty)
                    const DataState(
                      'Ohne Langlauf passt heute keine Einheit in Zeit und Erholung.',
                    )
                  else
                    LayoutBuilder(
                      builder: (context, box) {
                        final cards = [
                          for (final (i, o) in options.indexed)
                            _Option(
                              rank: i + 1,
                              decision: o,
                              refs: refs,
                              onChoose: () => onChoose(o),
                              fill: box.maxWidth >= 600,
                            ),
                        ];
                        if (box.maxWidth < 600) {
                          return Column(
                            children: [
                              for (final card in cards) ...[
                                card,
                                const SizedBox(height: Gap.m),
                              ],
                            ],
                          );
                        }
                        return IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final (i, card) in cards.indexed) ...[
                                if (i > 0) const SizedBox(width: Gap.m),
                                Expanded(child: card),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  if (onReset != null) ...[
                    const SizedBox(height: Gap.s),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: onReset,
                        icon: const Icon(Icons.undo, size: 18),
                        label: const Text('Zurück zum Vorschlag des Coaches'),
                      ),
                    ),
                  ],
                  const SizedBox(height: Gap.s),
                  Text(
                    'Deine Wahl gilt nur für diesen Tag. Der Coach plant ihn in dieser Sportart neu '
                    '(mit Vorgaben) und passt die folgenden Tage daran an.',
                    style: XcType.small(c).copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «Ich kann auf die Loipe»: the day becomes a ski day (≥ 90 min).
class _SkiInstead extends StatelessWidget {
  const _SkiInstead({required this.onSki, required this.onHoliday});
  final ValueChanged<XcModality> onSki;
  final VoidCallback onHoliday;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Container(
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: c.accent.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: c.accent.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              XcIconBadge(Icons.downhill_skiing, color: c.accent),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Text(
                  'Heute auf die Loipe? (Urlaub, Skitag unter der Woche)',
                  style: XcType.section(c),
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Text(
            'Der Coach plant den Tag als Langlauftag mit mindestens 90 min – '
            'Inhalt nach deinem Bedarf, Wochenbudget gilt weiter.',
            style: XcType.small(c),
          ),
          const SizedBox(height: Gap.s),
          Wrap(
            spacing: Gap.s,
            runSpacing: Gap.xs,
            children: [
              FilledButton.icon(
                onPressed: () => onSki(XcModality.skiSkating),
                icon: const Icon(Icons.downhill_skiing, size: 18),
                label: const Text('Skating'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => onSki(XcModality.skiClassic),
                icon: const Icon(Icons.downhill_skiing, size: 18),
                label: const Text('Klassisch'),
              ),
              TextButton.icon(
                onPressed: onHoliday,
                icon: const Icon(Icons.beach_access_outlined, size: 18),
                label: const Text('Mehrere Tage / Urlaub …'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.rank,
    required this.decision,
    required this.refs,
    required this.onChoose,
    required this.fill,
  });
  final bool fill;
  final int rank;
  final DailyCoachingDecision decision;
  final IntensityReferences refs;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final p = decision.prescribedWorkout!;
    final targets = mainTargetSummary(targetsFor(p, refs));
    final reason = decision.coachingReason.split(RegExp(r'(?<=[.!?])\s')).first;
    final title = p.title.replaceFirst(
      RegExp(r' \((\d+ ?min|\d+[.,]?\d* ?h)\)$'),
      '',
    );
    return Container(
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: rank == 1 ? c.accent : c.line, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: .14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  sportIcon(p.modality.label),
                  color: c.accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: Gap.s + 2),
              Expanded(
                child: Text(
                  rank == 1 ? 'VORSCHLAG 1 · BESTE PASSUNG' : 'VORSCHLAG $rank',
                  style: XcType.label(c),
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.s),
          Text(title, style: XcType.section(c)),
          const SizedBox(height: 4),
          Text(
            [
              formatMinutes(p.totalDurationMinutes),
              workoutIntensityLabel(p),
              p.modality.label,
            ].join(' · '),
            style: XcType.small(c).copyWith(color: c.accent),
          ),
          if (targets != null && targets.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                targets,
                style: XcType.number(c).copyWith(fontSize: 14),
              ),
            ),
          const SizedBox(height: Gap.s),
          Text(
            'Zweck: ${p.primaryNeedAddressed.label}',
            style: XcType.small(c).copyWith(color: c.ink),
          ),
          if (reason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(reason, style: XcType.small(c)),
            ),
          // Side by side the cards share one height; the button sits at the
          // bottom of both.
          if (fill) const Spacer(),
          const SizedBox(height: Gap.m),
          FilledButton.icon(
            onPressed: onChoose,
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Diese Einheit machen'),
          ),
        ],
      ),
    );
  }
}
