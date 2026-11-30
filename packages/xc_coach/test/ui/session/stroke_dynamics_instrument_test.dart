import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/core/stroke_metrics.dart';
import 'package:xc_coach/metrics/stroke_curves.dart';
import 'package:xc_coach/ui/session/stroke_dynamics_instrument.dart';

StrokeMetrics _pulling(StrokeSide side, int startUs) => StrokeMetrics(
  side: side,
  startUs: startUs,
  endUs: startUs + 500000,
  workJoule: 20,
  averagePowerWatt: 40,
  peakPowerWatt: 60,
  peakPowerPhase: .2,
  powerPhaseCurve: const [
    PowerPhaseSample(phase: 0, powerWatt: 10),
    PowerPhaseSample(phase: .2, powerWatt: 60),
    PowerPhaseSample(phase: 1, powerWatt: 5),
  ],
);

StrokeMetrics _resting(StrokeSide side, int startUs) => StrokeMetrics(
  side: side,
  startUs: startUs,
  endUs: startUs + 500000,
  workJoule: 0,
  averagePowerWatt: 0,
  peakPowerWatt: 0,
  peakPowerPhase: 0,
  powerPhaseCurve: const [],
);

/// Diagonal-Armzug: abwechselnd zieht links, dann rechts.
List<StrokeSides> _diagonal(int count) => [
  for (var i = 0; i < count; i++)
    i.isEven
        ? StrokeSides(
            left: _pulling(StrokeSide.left, i * 1000000),
            right: _resting(StrokeSide.right, i * 1000000),
          )
        : StrokeSides(
            left: _resting(StrokeSide.left, i * 1000000),
            right: _pulling(StrokeSide.right, i * 1000000),
          ),
];

Future<void> _pump(WidgetTester tester, List<StrokeSides> sides) async {
  tester.view.physicalSize = const Size(1200, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 1200,
          height: 620,
          child: StrokeDynamicsInstrument(
            sides: sides,
            initialSelection: StrokeSelection.all,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('a resting arm or a stroke without duration has not pulled', () {
    expect(_pulling(StrokeSide.left, 0).pulled, isTrue);
    expect(_resting(StrokeSide.right, 0).pulled, isFalse);
    final zeroDuration = StrokeMetrics(
      side: StrokeSide.left,
      startUs: 5,
      endUs: 5,
      workJoule: 12,
      averagePowerWatt: 30,
      peakPowerWatt: 0,
      peakPowerPhase: 0,
      powerPhaseCurve: const [],
    );
    expect(zeroDuration.pulled, isFalse);
  });

  testWidgets('diagonal strokes show each arm with its own pull, not halved', (
    tester,
  ) async {
    await _pump(tester, _diagonal(10));

    // Each arm pulled 40 W; averaged with the resting side it read 20 W.
    expect(
      find.textContaining(RegExp(r'^20( W)?$'), findRichText: true),
      findsNothing,
    );
    expect(find.textContaining('40', findRichText: true), findsWidgets);
    // Peak at 20 % of the stroke on both arms, not dragged toward 10 %.
    expect(find.text('20 %', findRichText: true), findsWidgets);
    expect(find.text('10 %', findRichText: true), findsNothing);
  });
}
