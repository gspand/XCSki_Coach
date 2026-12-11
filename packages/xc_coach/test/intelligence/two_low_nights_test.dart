// XC-ERHOLUNG-4 · Zwei tiefe Nächte in Folge, zwei erhöhte Ruhepuls-Morgen
// und «nicht fit nach schlechter Nacht» halten die harte Einheit zurück.
// Synthetische Werte, keine echten Athletendaten.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/intelligence/workout_selection/hard_day_readiness.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';

List<double?> _base(double value, double spread, int days) => [
  for (var i = 0; i < days; i++) value + (i % 3 - 1) * spread,
];

ObjectiveRecoveryContext _hrv(List<double?> last) =>
    ObjectiveRecoveryContext.fromSeries(
      hrvMs: [..._base(72, 12, 28), ...last],
      restingHeartRate: [..._base(42, 1, 28), 43],
      sleepSeconds: [..._base(30000, 600, 28), 31000],
    );

void main() {
  group('HRV: zwei tiefe Nächte in Folge', () {
    test('two low nights with a falling week hold the hard session', () {
      // Neither night is «very low» and the week is above the SWC line.
      final c = _hrv([77, 70, 72, 89, 67, 77, 64, 56, 55]);
      expect(c.hrvLowTwice, isTrue);
      expect(c.holdsHard, isTrue);
      final r = HardDayReadiness.of(recovery: c);
      expect(r.source, ReadinessSource.hrv);
      expect(r.hold, isTrue);
      expect(r.ready, isFalse);
      expect(r.basis, contains('zweite tiefe Nacht in Folge'));
    });

    test('one low night alone does not hold', () {
      // 60 ms is low but not «very low»; 55 ms after 75 would be.
      final c = _hrv([77, 70, 72, 89, 67, 77, 64, 75, 60]);
      expect(c.hrvLowTwice, isFalse);
      expect(HardDayReadiness.of(recovery: c).hold, isFalse);
    });

    test('a missing night in between breaks the run', () {
      final c = _hrv([77, 70, 72, 89, 67, 77, 55, null, 55]);
      expect(c.hrvLowTwice, isFalse);
    });

    test('two low nights inside a high week do not hold', () {
      final c = _hrv([95, 98, 96, 99, 97, 56, 55]);
      expect(c.hrvLowTwice, isFalse);
    });
  });

  group('Ruhepuls ohne HRV: zwei erhöhte Morgen', () {
    ObjectiveRecoveryContext pulse(List<double?> last) =>
        ObjectiveRecoveryContext.fromSeries(
          hrvMs: const [],
          restingHeartRate: [..._base(50, 1, 28), ...last],
          sleepSeconds: [..._base(28000, 600, 28), 28000],
        );

    test('+3 bpm two mornings in a row holds', () {
      final c = pulse([53, 53]);
      expect(c.pulseHighTwice, isTrue);
      final r = HardDayReadiness.of(recovery: c);
      expect(r.source, ReadinessSource.restingPulse);
      expect(r.hold, isTrue);
      expect(r.basis, contains('den zweiten Morgen in Folge erhöht'));
    });

    test('+3 bpm on one morning only does not hold', () {
      final c = pulse([50, 53]);
      expect(c.pulseHighTwice, isFalse);
      expect(HardDayReadiness.of(recovery: c).hold, isFalse);
    });
  });

  group('Check-in: nicht fit nach schlechter Nacht', () {
    test('recovery 5 and sleep 4 hold the hard session', () {
      final r = HardDayReadiness.of(
        checkIn: const SubjectiveReadinessState(
          perceivedRecovery: 5,
          sleepQuality: 4,
        ),
      );
      expect(r.source, ReadinessSource.checkIn);
      expect(r.hold, isTrue);
    });

    test('recovery 5 after a good night does not hold', () {
      final r = HardDayReadiness.of(
        checkIn: const SubjectiveReadinessState(
          perceivedRecovery: 5,
          sleepQuality: 8,
        ),
      );
      expect(r.hold, isFalse);
    });
  });
}
