import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/side_balance.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/ercolina_focus.dart';

final _now = DateTime(2026, 6, 30, 12);

/// Synthetic session: one value per five-minute block = work per stroke of
/// the right side; the left side always does 30 J.
DiagonalSession session(
  int daysAgo,
  List<double> right, {
  int strokes = 200,
  double run = 700,
}) => DiagonalSession(
  sessionId: 's$daysAgo',
  startedAt: _now.subtract(Duration(days: daysAgo)),
  blocks: [
    for (final (i, w) in right.indexed)
      SideBlock(
        index: i,
        seconds: 290,
        leftStrokes: strokes,
        rightStrokes: strokes,
        leftWorkJoule: 30.0 * strokes,
        rightWorkJoule: w * strokes,
        longestRunSeconds: run,
      ),
  ],
);

NormalizedSession normalized({
  Object? blocks,
  double? calibration = 1,
  NormalizedSessionSource source = NormalizedSessionSource.ercolina,
}) => NormalizedSession(
  id: 'n',
  athleteId: 'a',
  source: source,
  sourceId: 'n',
  startedAtUtcUs: _now.toUtc().microsecondsSinceEpoch,
  durationSeconds: 1800,
  movingTimeSeconds: 1800,
  modality: XcModality.ercolinaDoublePoling,
  isIndoor: true,
  title: 'Ercolina',
  dataQuality: SessionDataQuality(
    confidence: 1,
    calibrationConfidence: calibration,
  ),
  rawMetadata: {SideBlock.metadataKey: ?blocks},
);

void main() {
  group('Seitenvergleich', () {
    test('nennt die schwächere Seite mit Prozent', () {
      final d = session(1, [27, 27, 27]).deficit;
      expect(d.weaker, ArmSide.right);
      expect(d.percent, closeTo(10, .01));
      expect(session(1, [33.4, 33.4]).deficit.weaker, ArmSide.left);
    });

    test('Blöcke überstehen JSON', () {
      final b = session(1, [27]).blocks.single;
      final back = SideBlock.fromJson(b.toJson())!;
      expect(back.toJson(), b.toJson());
      expect(SideBlock.fromJson([1, 2]), isNull);
      expect(SideBlock.fromJson('x'), isNull);
    });

    test('ohne Blöcke, mit wenig Zügen oder alter Firmware: keine Aussage', () {
      final few = [
        session(1, [27], strokes: 20).blocks.single.toJson(),
      ];
      final enough = [
        session(1, [27]).blocks.single.toJson(),
      ];
      expect(DiagonalSession.of(normalized()), isNull);
      expect(DiagonalSession.of(normalized(blocks: few)), isNull);
      expect(
        DiagonalSession.of(normalized(blocks: enough, calibration: .5)),
        isNull,
      );
      expect(
        DiagonalSession.of(normalized(blocks: enough, calibration: null)),
        isNull,
      );
      expect(DiagonalSession.of(normalized(blocks: enough)), isNotNull);
    });

    test('keine Daten, ausgeglichen, einmal, wiederkehrend', () {
      SideFindingKind kind(List<DiagonalSession> s) =>
          SideFinding.of(s, now: _now).kind;
      expect(kind([]), SideFindingKind.noData);
      expect(
        kind([
          session(60, [20]),
        ]),
        SideFindingKind.noData,
      );
      expect(
        kind([
          session(3, [29.5]),
        ]),
        SideFindingKind.balanced,
      );
      expect(
        kind([
          session(3, [26]),
        ]),
        SideFindingKind.once,
      );
      expect(
        kind([
          session(3, [26]),
          session(9, [27]),
        ]),
        SideFindingKind.recurring,
      );
      // Two of four, or changing sides, is not recurring.
      expect(
        kind([
          session(3, [26]),
          session(9, [27]),
          session(12, [30]),
          session(15, [30]),
        ]),
        SideFindingKind.once,
      );
      expect(
        kind([
          session(3, [26]),
          session(9, [34]),
        ]),
        SideFindingKind.once,
      );
      for (final s in <List<DiagonalSession>>[
        [],
        [
          session(3, [30]),
        ],
        [
          session(3, [26]),
        ],
        [
          session(3, [26]),
          session(9, [27]),
        ],
      ]) {
        expect(SideFinding.of(s, now: _now).text, isNotEmpty);
      }
    });
  });

  group('Steigerung', () {
    DiagonalProgression of(List<DiagonalSession> s) =>
        DiagonalProgression.of(s, now: _now);
    const even = [30.0, 30.0, 30.0, 30.0];

    test('ohne Daten: kurze Blöcke ohne mehr Widerstand', () {
      expect(of([]).blockMinutes, 5);
      expect(of([]).moreResistance, isFalse);
    });

    test('erst Dauer, dann Widerstand', () {
      final s = [
        for (final d in [27, 20, 13, 6]) session(d, even),
      ];
      expect(of(s.take(1).toList()).blockMinutes, 6);
      expect(of(s.take(2).toList()).blockMinutes, 8);
      expect(of(s.take(3).toList()).blockMinutes, 10);
      expect(of(s.take(3).toList()).moreResistance, isFalse);
      expect(of(s).blockMinutes, 10);
      expect(of(s).moreResistance, isTrue);
    });

    test('höchstens ein Schritt in sieben Tagen', () {
      expect(of([session(5, even), session(3, even)]).level, 1);
    });

    test('fällt eine Seite hinten ab, geht es einen Schritt zurück', () {
      final s = [session(20, even), session(13, even)];
      expect(of(s).level, 2);
      expect(
        of([
          ...s,
          session(6, [29, 28, 25, 23]),
        ]).level,
        1,
      );
    });

    test('ein gleichbleibender Unterschied bremst nicht', () {
      expect(
        of([
          session(6, [25, 25, 25, 25]),
        ]).level,
        1,
      );
    });

    test('kurze Blöcke führen nie zu mehr Widerstand', () {
      final s = [
        for (final d in [27, 20, 13, 6]) session(d, even, run: 300),
      ];
      expect(of(s).blockMinutes, 6);
      expect(of(s).moreResistance, isFalse);
    });

    test('genau 28 Tage Pause gelten noch, mehr nicht', () {
      expect(of([session(28, even)]).level, 1);
      expect(
        DiagonalProgression.of([
          session(28, even),
        ], now: _now.add(const Duration(hours: 1))).level,
        0,
      );
    });

    test('kurze Einheit und lange Pause', () {
      expect(
        of([
          session(6, [30]),
        ]).level,
        0,
      );
      expect(of([session(60, even), session(53, even)]).level, 0);
    });

    test('der eigene Wert gilt', () {
      final own = of([]).withOwn(12);
      expect(own.blockMinutes, 12);
      expect(own.coachBlockMinutes, 5);
      expect(own.moreResistance, isFalse);
      expect(of([]).withOwn(null).blockMinutes, 5);
      expect(of([]).because('Weil.').reason, startsWith('Weil. '));
    });

    test('Fokus-Reihenfolge enthält Diagonal', () {
      expect(ErcolinaFocus.values, contains(ErcolinaFocus.diagonal));
    });
  });
}
