/// XC-SCHWELLE-1 · Schwellentest ohne Laktat in der Auswertung einer
/// Einheit: Die App rechnet LT2 aus dem Pulsverlauf, der Athlet entscheidet
/// mit «Als Schwellentest übernehmen», ob der Test gelungen war.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/threshold_field_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'training_targets.dart';
import 'xc_design.dart';

/// The field test this recording would give, or null: shorter than 30
/// continuous minutes or not hard enough (under 80 % of the HFmax).
/// [heartRate]: (seconds since start, bpm), oldest first.
ThresholdFieldResult? fieldTestOf(
  CoachStore store,
  String athlete,
  NormalizedSession session,
  List<(double, double)> heartRate,
) {
  if (session.movingTimeSeconds < ThresholdFieldTest.effortMinutes * 60) {
    return null;
  }
  final refs = IntensityReferences.load(store, athlete);
  final lt2 = ThresholdFieldTest.lt2From(heartRate, maxHr: refs.maxHr);
  if (lt2 == null) return null;
  // LT1 from the own ratio of the latest lactate step test.
  final reference = refs.tests['cycling'] ?? refs.tests['running'];
  final ratio = reference == null ? null : reference.lt1Hr / reference.lt2Hr;
  final own = ratio != null && ratio > .8 && ratio < .97;
  return ThresholdFieldResult(
    day: CalendarDay.ofLocal(session.startedAtLocal),
    sport: lactateSportOf(session.modality),
    lt2Hr: lt2,
    lt1Hr: ThresholdFieldTest.lt1From(lt2, ownRatio: ratio),
    lt1Basis: own
        ? 'aus deinem Verhältnis LT1/LT2 im '
              '${reference!.sport == 'cycling' ? 'Rad' : 'Lauf'}-Stufentest'
        : '90 % von LT2 (Trainingspraxis)',
    sessionId: session.id,
  );
}

/// The card in the session analysis.
class FieldTestCard extends StatelessWidget {
  const FieldTestCard({
    super.key,
    required this.store,
    required this.athlete,
    required this.result,
    required this.onChanged,
  });

  final CoachStore store;
  final String athlete;
  final ThresholdFieldResult result;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final r = result;
    final taken = store
        .fieldTests(athlete)
        .any(
          (t) =>
              t.day == r.day &&
              t.sport == r.sport &&
              t.sessionId == r.sessionId,
        );
    return XcCard(
      title: 'Schwellentest ohne Laktat',
      icon: Icons.speed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: Gap.s),
          Text(
            'Mittlerer Puls der letzten 20 der stärksten 30 Minuten: '
            '${r.lt2Hr} bpm. Bist du diese 30 Minuten gleichmäßig so schnell '
            'gegangen, wie du konntest, liegt deine zweite Schwelle (LT2) '
            'dort, LT1 bei ${r.lt1Hr} bpm (${r.lt1Basis}). Eine Schätzung '
            '(Friel 2009; McGehee et al. 2005), ungenauer als ein Stufentest '
            'mit Laktat. Gilt zwölf Wochen und setzt deine Pulsbereiche in '
            'dieser Sportart.',
            style: XcType.small(c),
          ),
          const SizedBox(height: Gap.s),
          taken
              ? OutlinedButton(
                  key: const ValueKey('field-test-remove'),
                  onPressed: () {
                    store.deleteFieldTest(athlete, r);
                    onChanged();
                  },
                  child: const Text('Übernommen · zurücknehmen'),
                )
              : FilledButton(
                  key: const ValueKey('field-test-take'),
                  onPressed: () {
                    store.saveFieldTest(athlete, r);
                    onChanged();
                  },
                  child: const Text('Als Schwellentest übernehmen'),
                ),
        ],
      ),
    );
  }
}
