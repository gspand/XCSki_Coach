import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_ski_coach/session_profile.dart';
import 'package:xc_ski_coach/targets_view.dart';
import 'package:xc_ski_coach/training_targets.dart';
import 'package:xc_ski_coach/unit_kind.dart';
import 'package:xc_ski_coach/xc_design.dart';

import 'layout/phone_fit.dart';

const _easy = TargetBand(hrLow: 120, hrHigh: 140, lactateHigh: 2.0);
const _threshold = TargetBand(
  hrLow: 160,
  hrHigh: 170,
  lactateLow: 2.5,
  lactateHigh: 4.0,
);

const threshold = TrainingTargets(
  phases: [
    TargetPhase(name: 'Einrollen', minutes: 20, band: _easy),
    TargetPhase(name: 'Intervall', minutes: 8, repeats: 4, band: _threshold),
    TargetPhase(name: 'Pause', minutes: 3, repeats: 3, band: _easy),
    TargetPhase(name: 'Ausrollen', minutes: 29, band: _easy),
  ],
  steering: 'Puls',
  deviations: [],
  sources: [],
);

void main() {
  test('Intervalle und Pausen wechseln sich ab, Zonen aus der Vorgabe', () {
    final s = profileSegments(threshold);
    expect(s.map((x) => x.name).toList(), [
      'Einrollen',
      'Intervall',
      'Pause',
      'Intervall',
      'Pause',
      'Intervall',
      'Pause',
      'Intervall',
      'Ausrollen',
    ]);
    expect(s.fold(0, (a, x) => a + x.minutes), threshold.totalMinutes);
    expect(s[1].zone, 2);
    expect(s.first.zone, 0);
    const easy = TrainingTargets(
      phases: [TargetPhase(name: 'Hauptteil', minutes: 70, band: _easy)],
      steering: '',
      deviations: [],
      sources: [],
    );
    expect(profileSegments(easy).single.zone, 1);
  });

  testWidgets('Vorgaben zeigen das Profil', (tester) async {
    usePhone(tester, phones.first, 1);
    await tester.pumpWidget(
      phoneApp(
        const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: TrainingTargetsView(targets: threshold),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SessionProfile), findsOneWidget);
    expect(find.text('Z3'), findsOneWidget);
    await shot(tester, 'Profil Schwelle');
  });

  testWidgets('Platz-Schrift hat auf der Karte mindestens 4,5 : 1', (
    tester,
  ) async {
    for (final palette in [XcColors.light, XcColors.dark]) {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [palette]),
          home: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      double contrast(Color a, Color b) {
        final la = a.computeLuminance(), lb = b.computeLuminance();
        return ((la > lb ? la : lb) + .05) / ((la > lb ? lb : la) + .05);
      }

      for (final k in UnitKind.values) {
        final text = readableOn(unitColor(k, palette), ctx);
        expect(
          contrast(text, palette.surface),
          greaterThanOrEqualTo(4.5),
          reason: '${k.name} ${palette == XcColors.light ? 'hell' : 'dunkel'}',
        );
      }
    }
  });
}
