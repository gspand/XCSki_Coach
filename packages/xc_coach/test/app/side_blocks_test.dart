import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/session_recap.dart';
import 'package:xc_coach/core/models.dart';

Stroke _stroke(double atSeconds, StrokeTechnique t, double work) => Stroke(
  startUs: (atSeconds * 1e6).round(),
  endUs: (atSeconds * 1e6).round() + 300000,
  recoveryUs: 200000,
  workJoule: work,
  impulseNewtonSecond: 1,
  meanPowerWatt: 80,
  peakPowerWatt: 120,
  peakForceNewton: 70,
  leftWorkJoule: t == StrokeTechnique.leftArm ? work : 0,
  rightWorkJoule: t == StrokeTechnique.rightArm ? work : 0,
  quality: SignalQuality.good,
  technique: t,
);

void main() {
  test('Blöcke zählen Züge, Arbeit, Zeit und den längsten Lauf', () {
    final blocks = SessionRecapReader.sideBlocks([
      // 0–400 s alternating every 5 s, a slow but valid rhythm.
      for (var i = 0; i < 80; i++)
        _stroke(
          i * 5.0,
          i.isEven ? StrokeTechnique.leftArm : StrokeTechnique.rightArm,
          i.isEven ? 30 : 27,
        ),
      // Two stray double poles do not break the run, ten do.
      for (var i = 0; i < 12; i++)
        _stroke(400.0 + i, StrokeTechnique.doublePole, 60),
      _stroke(412, StrokeTechnique.leftArm, 30),
      _stroke(413, StrokeTechnique.rightArm, 27),
    ]);
    expect(blocks.map((b) => b.index), [0, 1]);
    expect(blocks.first.leftStrokes, 30);
    expect(blocks.first.rightStrokes, 30);
    expect(blocks.first.rightWorkJoule, 30 * 27);
    expect(blocks.first.seconds, closeTo(295, 1));
    expect(blocks.last.longestRunSeconds, closeTo(395, 1));
  });
}
