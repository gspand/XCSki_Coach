/// Tagebuch: week by week, planned against done, with training units and
/// their measured values. The flat list of all recordings stays reachable.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'ski_candidates.dart';
import 'ski_technique.dart';
import 'week_plan_actual.dart';
import 'xc_design.dart';

class DiaryPage extends StatelessWidget {
  const DiaryPage({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.day,
    required this.onList,
    required this.onChanged,
    this.onOpenSession,
  });
  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final VoidCallback onList, onChanged;
  final ValueChanged<NormalizedSession>? onOpenSession;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return ColoredBox(
      color: c.page,
      child: LayoutBuilder(
        builder: (context, box) {
          final pad = box.maxWidth < 600 ? Gap.m : Gap.l;
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, Gap.l, pad, Gap.xl),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '$name · Trainingstagebuch',
                        style: XcType.small(
                          c,
                        ).copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Tagebuch',
                        style: XcType.title(
                          c,
                        ).copyWith(fontSize: box.maxWidth < 600 ? 30 : 36),
                      ),
                      const SizedBox(height: Gap.xs),
                      Text(
                        'Je Tag: was geplant war, was durchgeführt wurde und was davon abweicht. '
                        'Mehrere Aufzeichnungen einer Einheit sind zusammengefasst; ihre Quellen bleiben sichtbar.',
                        style: XcType.small(c),
                      ),
                      const SizedBox(height: Gap.m),
                      OpenTechniqueCard(
                        book: SkiTechniqueBook(store, athlete),
                        onChanged: onChanged,
                      ),
                      SkiCandidateCard(
                        candidates: SkiCandidates(store, athlete),
                        onChanged: onChanged,
                      ),
                      WeekPlanActual(
                        key: ValueKey('week-$athlete-${day.key}'),
                        store: store,
                        athlete: athlete,
                        day: day,
                        onOpenSession: onOpenSession,
                      ),
                      const SizedBox(height: Gap.m),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: onList,
                          icon: const Icon(Icons.list, size: 18),
                          label: const Text('Alle Aufzeichnungen als Liste'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
