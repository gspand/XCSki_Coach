import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/race_forecast/race_forecast_model.dart';

// Software-Tests der Modelllogik. Sie prüfen Rechnung und Zustandsregeln,
// NICHT die Prognosegüte gegenüber echten Rennzeiten.

ForecastBasis _basis({int seconds = 3600, CalendarDay? day}) => ForecastBasis(
  key: 'garmin-activity-1',
  day: day ?? CalendarDay(2026, 12, 1),
  distanceKm: 25,
  seconds: seconds,
);

ForecastInput _input({
  ForecastBasis? basis,
  double form = 1.0,
  double? tsb,
  List<int> alt = const [],
}) => ForecastInput(
  basis: basis ?? _basis(),
  targetDistanceKm: 50,
  formFactor: form,
  alternativeSeconds: alt,
  tsb: tsb,
);

void main() {
  group('Riegel-Übertragung', () {
    test('rechnet 25 km → 50 km mit Exponent 1,06 nach', () {
      final expected = (3600 * math.pow(2, 1.06)).round();
      final s = computeRaceForecast(
        today: CalendarDay(2026, 12, 2),
        input: _input(),
      );
      expect(s.centralSeconds, expected);
      expect(s.status, ForecastStatus.newBasis);
    });

    test('Band liegt zwischen Exponent 1,06 und 1,10 (plus Alternativen)', () {
      final s = computeRaceForecast(
        today: CalendarDay(2026, 12, 2),
        input: _input(alt: [9000]),
      );
      final low = (3600 * math.pow(2, 1.10)).floor();
      expect(s.highSeconds, greaterThanOrEqualTo(9000));
      expect(s.lowSeconds, lessThanOrEqualTo(s.centralSeconds));
      expect(s.lowSeconds, lessThanOrEqualTo(low));
    });
  });

  group('Abnahmefall 1: neue positive Trainingsdaten', () {
    test(
      'schnellere Bezugseinheit senkt die Zeit und wird als neu markiert',
      () {
        final day1 = CalendarDay(2026, 12, 2);
        final before = computeRaceForecast(today: day1, input: _input());

        final faster = _basis(seconds: 3500, day: CalendarDay(2026, 12, 10));
        final after = computeRaceForecast(
          today: CalendarDay(2026, 12, 11),
          input: _input(basis: faster),
          previous: before,
        );

        expect(after.centralSeconds, lessThan(before.centralSeconds));
        expect(after.status, ForecastStatus.newBasis);
        expect(after.basis.day, CalendarDay(2026, 12, 10));
      },
    );
  });

  group('Abnahmefall 2: deutliche Ermüdung', () {
    test('TSB −35 ändert die Zeit nicht und wird als Ermüdung benannt', () {
      final day1 = CalendarDay(2026, 12, 2);
      final rested = computeRaceForecast(today: day1, input: _input(tsb: 5));
      final tired = computeRaceForecast(
        today: CalendarDay(2026, 12, 3),
        input: _input(tsb: -35),
        previous: rested,
      );

      expect(tired.centralSeconds, rested.centralSeconds);
      expect(tired.lowSeconds, rested.lowSeconds);
      expect(tired.highSeconds, rested.highSeconds);
      expect(tired.fatigueLabel, contains('Deutliche Ermüdung'));
      expect(rested.fatigueLabel, contains('Keine deutliche Ermüdung'));
    });
  });

  group('Abnahmefall 3: keine neuen Daten', () {
    final day1 = CalendarDay(2026, 12, 2);
    late RaceForecastSnapshot first;

    setUp(() {
      first = computeRaceForecast(today: day1, input: _input());
    });

    test('Zahl bleibt unverändert, Status carriedForward', () {
      final next = computeRaceForecast(
        today: CalendarDay(2026, 12, 9),
        input: _input(),
        previous: first,
      );
      expect(next.centralSeconds, first.centralSeconds);
      expect(next.lowSeconds, first.lowSeconds);
      expect(next.highSeconds, first.highSeconds);
      expect(next.status, ForecastStatus.carriedForward);
    });

    test('Band wird erst nach 42 Tagen einmalig um 60 s je Seite breiter', () {
      final stale = computeRaceForecast(
        today: CalendarDay(2027, 1, 14),
        input: _input(),
        previous: first,
      );
      expect(stale.status, ForecastStatus.stale);
      expect(stale.lowSeconds, first.lowSeconds - 60);
      expect(stale.highSeconds, first.highSeconds + 60);
      expect(stale.centralSeconds, first.centralSeconds);

      final later = computeRaceForecast(
        today: CalendarDay(2027, 1, 30),
        input: _input(),
        previous: stale,
      );
      expect(later.lowSeconds, stale.lowSeconds);
      expect(later.highSeconds, stale.highSeconds);
      expect(later.centralSeconds, first.centralSeconds);
    });

    test('Veraltung hält die Tagesprognose nicht in einer Schleife fest', () {
      var prev = first;
      for (var d = 3; d <= 60; d++) {
        prev = computeRaceForecast(
          today: CalendarDay(2026, 12, 2).addDays(d),
          input: _input(),
          previous: prev,
        );
      }
      expect(prev.highSeconds - first.highSeconds, 60);
    });
  });

  group('Signatur', () {
    test('Änderung des VO₂-Faktors startet eine Neuberechnung', () {
      final first = computeRaceForecast(
        today: CalendarDay(2026, 12, 2),
        input: _input(),
      );
      final changed = computeRaceForecast(
        today: CalendarDay(2026, 12, 3),
        input: _input(form: 1.05),
        previous: first,
      );
      expect(changed.centralSeconds, isNot(first.centralSeconds));
      expect(changed.status, ForecastStatus.newBasis);
    });

    test('inputsJson enthält Modellversion und Bezugseinheit', () {
      final s = computeRaceForecast(
        today: CalendarDay(2026, 12, 2),
        input: _input(),
      );
      expect(s.inputsJson, contains(ForecastRules.modelVersion));
      expect(s.inputsJson, contains('garmin-activity-1'));
      expect(s.reasoning, isNotEmpty);
    });
  });
}
