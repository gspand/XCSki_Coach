import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/response/aerobic_adaptation.dart';
import 'package:xc_coach/intelligence/response/training_response.dart';

void main() {
  const start = CalendarDay(2026, 1, 1);

  /// 140 Tage, jeden 7. Tag intensiv, sonst 40 min locker. Basis-HRV um
  /// 60 ms mit deterministischem Rauschen; nach intensiven Tagen
  /// [drop1]/[drop2] Faktor am nächsten/übernächsten Morgen.
  List<ResponseDay> history({
    double drop1 = 1,
    double drop2 = 1,
    int days = 140,
    int every = 7,
    bool hrv = true,
  }) {
    final intense = {for (var i = 30; i < days; i += every) i};
    return [
      for (var i = 0; i < days; i++)
        ResponseDay(
          day: start.addDays(i),
          minutes: intense.contains(i) ? 60 : 40,
          intense: intense.contains(i),
          hrvMs: !hrv
              ? null
              : 60 *
                    math.exp(0.08 * math.sin(i * 1.7)) *
                    (intense.contains(i - 1)
                        ? drop1
                        : intense.contains(i - 2)
                        ? drop2
                        : 1),
          restingHr: 48 + (intense.contains(i - 1) ? 4 : 0),
        ),
    ];
  }

  group('XC-REAKTION-1 Erholungsreaktion', () {
    test('anhaltend gesenkte HRV nach intensiven Tagen wird gelernt', () {
      final p = TrainingResponseModel.analyse(history(drop1: 0.8, drop2: 0.85));
      final lag2 = p.of(ResponseCategory.intense, 2)!;
      expect(lag2.n, greaterThanOrEqualTo(TrainingResponseModel.minimumN));
      expect(lag2.verdict, ResponseVerdict.costly);
      expect(lag2.meanZ, lessThan(-TrainingResponseModel.swc));
      expect(lag2.ciHigh, lessThan(0));
      expect(p.of(ResponseCategory.intense, 1)!.meanRhrDelta, closeTo(4, 0.5));
      expect(p.intenseNeedsThirdEasyDay, isTrue);
      expect(p.intenseReason, contains('XC-REAKTION-1'));
      // Lockere Tage bleiben unauffällig.
      expect(
        p.of(ResponseCategory.easy, 1)!.verdict,
        ResponseVerdict.tolerated,
      );
    });

    test('schnelle Erholung: keine Planwirkung', () {
      final p = TrainingResponseModel.analyse(history(drop1: 0.9));
      expect(
        p.of(ResponseCategory.intense, 2)!.verdict,
        ResponseVerdict.tolerated,
      );
      expect(p.intenseNeedsThirdEasyDay, isFalse);
      expect(p.intenseReason, isNull);
    });

    test('zu wenige Fälle ändern nichts, auch bei starkem Effekt', () {
      final p = TrainingResponseModel.analyse(
        history(drop1: 0.6, drop2: 0.6, every: 30),
      );
      final lag2 = p.of(ResponseCategory.intense, 2)!;
      expect(lag2.n, lessThan(TrainingResponseModel.minimumN));
      expect(lag2.verdict, ResponseVerdict.insufficient);
      expect(p.intenseNeedsThirdEasyDay, isFalse);
    });

    test('ohne HRV wird nichts gelernt', () {
      final p = TrainingResponseModel.analyse(history(hrv: false));
      expect(p.nights, 0);
      expect(
        p.findings.every((f) => f.verdict == ResponseVerdict.insufficient),
        isTrue,
      );
    });

    test('unbekannte Tage sind keine Ruhetage und keine Vortage', () {
      final days = [
        for (final d in history(drop1: 0.8, drop2: 0.85))
          d.minutes == 40 && d.day.day.isEven
              ? ResponseDay(day: d.day, known: false, hrvMs: d.hrvMs)
              : d,
      ];
      final p = TrainingResponseModel.analyse(days);
      expect(p.of(ResponseCategory.rest, 1)!.n, 0);
      final all = TrainingResponseModel.analyse(
        history(drop1: 0.8, drop2: 0.85),
      );
      expect(
        p.of(ResponseCategory.intense, 1)!.n,
        lessThan(all.of(ResponseCategory.intense, 1)!.n),
      );
    });

    test('ein belastender Vortag schließt den Fall aus', () {
      // Ab Tag 30 täglich intensiv: nur der erste Tag hat einen ruhigen
      // Vortag, alle weiteren sind keinem einzelnen Tag zuzuordnen.
      final p = TrainingResponseModel.analyse(history(every: 1));
      expect(p.of(ResponseCategory.intense, 1)!.n, 1);
      expect(p.of(ResponseCategory.intense, 2)!.n, 0);
    });
  });

  group('XC-REAKTION-2 Trainingswirkung', () {
    const today = CalendarDay(2026, 11, 28);
    final from = today.addDays(-42 * 12);

    /// Zwölf Blöcke mit wechselndem Umfang; der Marker steigt im Folgeblock
    /// um [gain] W je Wochenstunde über 6 h.
    AdaptationProfile run({double gain = 3, bool vary = true}) {
      final hours = [
        for (var k = 0; k < 12; k++)
          vary ? (k.isEven ? 9.0 : 4.0) + k % 3 : 6.0 + (k.isEven ? 0.2 : 0),
      ];
      final training = <CalendarDay, ({int minutes, bool intense})>{};
      final rides = <EfficiencyRide>[];
      var marker = 150.0;
      for (var k = 0; k < 12; k++) {
        final blockStart = from.addDays(k * 42);
        for (var i = 0; i < 42; i++) {
          training[blockStart.addDays(i)] = (
            minutes: (hours[k] * 60 / 7).round(),
            intense: false,
          );
        }
        for (var r = 0; r < 6; r++) {
          final hr = 125.0 + r * 4;
          rides.add(
            EfficiencyRide(
              day: blockStart.addDays(3 + r * 6),
              heartRate: hr,
              watts: marker + 1.5 * (hr - 135) + (r.isEven ? 3 : -3),
            ),
          );
        }
        marker += gain * (hours[k] - 6);
      }
      return AdaptationModel.analyse(
        rides: rides,
        training: training,
        today: today,
        from: from,
      );
    }

    test('Steigung innerhalb der Blöcke und Marker beim Referenzpuls', () {
      final p = run();
      expect(p.slopeWattsPerBpm, closeTo(1.5, 0.2));
      expect(p.referenceHr, isNotNull);
      expect(p.blocks.where((b) => b.markerWatts != null), hasLength(12));
    });

    test('belegter Umfangseffekt wird erkannt', () {
      final p = run(gain: 3);
      expect(p.perWeeklyHour.verdict, EffectVerdict.positive);
      expect(p.perWeeklyHour.estimate, closeTo(3, 0.5));
    });

    test('ohne Wirkung kein Befund', () {
      final p = run(gain: 0);
      expect(p.perWeeklyHour.verdict, isNot(EffectVerdict.positive));
      expect(p.perWeeklyHour.verdict, isNot(EffectVerdict.negative));
    });

    test('zu wenig Unterschied zwischen Blöcken: keine Steigung', () {
      final p = run(vary: false);
      expect(p.perWeeklyHour.verdict, EffectVerdict.insufficient);
      expect(p.perWeeklyHour.note, isNotNull);
      expect(p.perIntenseDay.verdict, EffectVerdict.insufficient);
    });

    test('zu wenige Fahrten: kein Marker', () {
      final p = AdaptationModel.analyse(
        rides: [
          EfficiencyRide(day: today.addDays(-3), watts: 150, heartRate: 135),
        ],
        training: const {},
        today: today,
        from: from,
      );
      expect(p.referenceHr, isNull);
      expect(p.statements.single, contains('Zu wenige'));
    });
  });
}
