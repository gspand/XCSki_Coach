/// Wochenrückblick-Karte in «Ziel & Entwicklung» (Konzept 3.7, 6):
/// geplant gegen gemacht und was das für diese Woche heißt.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/week_review.dart';

import 'xc_design.dart';

class WeekReviewCard extends StatelessWidget {
  const WeekReviewCard({super.key, required this.review});

  final WeekReview review;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final r = review;
    final end = r.weekStart.addDays(6);
    final share = r.volumeShare;
    return XcCard(
      key: const ValueKey('week-review'),
      title: 'Letzte Woche',
      period:
          '${r.weekStart.day}.${r.weekStart.month}.–${end.day}.${end.month}. · '
          'Plan vom Montagmorgen gegen Aufzeichnung',
      figure: share == null ? null : '${(share * 100).round()}',
      figureUnit: share == null ? null : '% des Plans',
      icon: Icons.fact_check_outlined,
      source:
          'Geplant: der Plan, den der Coach am Montag der Woche gerechnet hat. '
          'Gemacht: Bewegungszeit der aufgezeichneten Einheiten; hart sind '
          'Tage mit belegtem Schwellen-, VO₂max- oder Renntempo-Reiz.',
      child: !r.hasData
          ? const DataState(
              'Für die letzte Woche gibt es weder Plan noch Training.',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Row(
                  label: 'Umfang',
                  done: r.doneMinutes,
                  planned: r.plannedMinutes,
                  unit: 'min',
                  color: c.planned,
                ),
                _Row(
                  label: 'Harte Einheiten',
                  done: r.doneHard,
                  planned: r.plannedHard,
                  color: c.alert,
                ),
                _Row(
                  label: 'Längste Einheit',
                  done: r.doneLongMinutes,
                  planned: r.plannedLongMinutes,
                  unit: 'min',
                  color: c.power,
                ),
                _Row(
                  label: 'Trainingstage',
                  done: r.doneTrainingDays,
                  planned: r.plannedTrainingDays,
                  color: c.ok,
                ),
                if (r.skiShare case final ski?)
                  Padding(
                    padding: const EdgeInsets.only(top: Gap.xs),
                    child: Text(
                      'Skispezifisch (Schnee, Rollski, Ercolina): '
                      '${(ski * 100).round()} % der Minuten',
                      style: XcType.small(c),
                    ),
                  ),
                const SizedBox(height: Gap.s),
                for (final line in r.consequences)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Gap.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6, right: 8),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: c.muted,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        Expanded(child: Text(line, style: XcType.body(c))),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    required this.done,
    required this.planned,
    required this.color,
    this.unit,
  });

  final String label;
  final int done, planned;
  final String? unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final share = planned == 0 ? (done > 0 ? 1.0 : 0.0) : done / planned;
    final u = unit == null ? '' : ' $unit';
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.s),
      child: Semantics(
        label: '$label: $done$u von $planned$u',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: XcType.label(c))),
                Text('$done / $planned$u', style: XcType.small(c)),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: share.clamp(0.0, 1.0),
                minHeight: 6,
                color: color,
                backgroundColor: c.surfaceMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
