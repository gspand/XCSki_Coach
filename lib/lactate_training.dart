/// Laktat im Training: the samples of each sport over heart rate (and power
/// on the bike and the Ercolina), with the fitted curve and the thresholds
/// the coach derives from them (XC-LAKTAT-1/2).
library;

import 'package:flutter/material.dart';

import 'coach_store.dart';
import 'training_targets.dart';
import 'xc_design.dart';

const _sports = [
  ('ski', 'Langlauf'),
  ('ercolina', 'Ercolina'),
  ('cycling', 'Rad'),
  ('running', 'Laufen'),
];

class TrainingLactateCharts extends StatelessWidget {
  const TrainingLactateCharts({
    super.key,
    required this.store,
    required this.athlete,
  });
  final CoachStore store;
  final String athlete;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final refs = IntensityReferences.load(store, athlete);
    final reference = refs.tests['cycling'] ?? refs.tests['running'];
    final la1 = reference?.lt1Lactate ?? 2.0,
        la2 = reference?.lt2Lactate ?? 4.0;
    final byHr = LactateHeartRelation.samplesBySport(
      store,
      athlete,
      'heartRate',
    );
    final byW = LactateHeartRelation.samplesBySport(store, athlete, 'powerW');
    final charts = <Widget>[];
    void chart(
      String title,
      String unit,
      List<(double, double, DateTime)> samples,
      LactateHeartRelation? fit,
      Color color,
    ) {
      final t1 = fit?.loadAt(la1), t2 = fit?.loadAt(la2);
      charts.addAll([
        const SizedBox(height: Gap.s),
        Row(
          children: [
            Expanded(child: Text(title, style: XcType.small(c))),
            Text(
              fit == null
                  ? '${samples.length} von 4 Proben'
                  : '${fit.n} Proben · persönlich',
              style: XcType.small(c).copyWith(
                color: fit == null ? c.warn : c.ok,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        XcLactateChart(
          unit: unit,
          height: 150,
          curve: fit?.lactateAt,
          tests: [
            (
              'Probe',
              color,
              [for (final s in samples) (s.$1, s.$2)],
              [if (t1 != null) ('LT1', t1), if (t2 != null) ('LT2', t2)],
            ),
          ],
        ),
      ]);
    }

    for (final (key, name) in _sports) {
      final hr = byHr[key] ?? const [];
      final w = byW[key] ?? const [];
      if (hr.isNotEmpty) {
        chart('$name · Puls', 'bpm', hr, refs.lactate[key], c.heartRate);
      }
      if (w.isNotEmpty && (key == 'cycling' || key == 'ercolina')) {
        chart('$name · Leistung', 'W', w, refs.lactatePower[key], c.power);
      }
    }
    if (charts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: Gap.s),
        child: Text(
          'Laktat im Training: noch keine Probe. In jeder Einheit unter '
          '„Auswertung › Laktatprobe erfassen“ – ab vier Proben über verschiedene '
          'Intensitäten setzt der Coach deine Bereiche je Sportart selbst.',
          style: XcType.small(c),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Gap.s),
        Text('LAKTAT IM TRAINING', style: XcType.label(c)),
        ...charts,
      ],
    );
  }
}
