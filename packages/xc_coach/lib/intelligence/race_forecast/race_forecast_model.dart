import 'dart:convert';
import 'dart:math' as math;

import 'package:xc_coach/domain/training_plan.dart';

/// Regeln der täglichen Rennzeitprognose. Jede Konstante nennt ihre Herkunft:
/// keine davon ist eine geschätzte Verbesserungsrate oder Wahrscheinlichkeit.
class ForecastRules {
  const ForecastRules._();

  static const modelVersion = 'race-forecast-v1';

  /// Riegel-Exponent für die Übertragung auf die Renndistanz (Riegel 1981,
  /// übliche Näherung 1,06 – Übertragung auf Skating ist eine Annahme).
  static const exponent = 1.06;

  /// Sensitivitätsgrenze des Exponenten. Produktannahme, keine Literaturspanne.
  static const exponentSensitivity = 1.10;

  /// Ab diesem Alter der Bezugseinheit gilt die Prognose als veraltet.
  /// Produktregel.
  static const staleAfterDays = 42;

  /// Zusätzliche Bandbreite je Seite bei veralteter Bezugseinheit (Sekunden).
  /// Produktregel, keine statistische Größe.
  static const staleWidenSeconds = 60;

  /// TSB unter diesem Wert gilt als deutliche Ermüdung (Trainerkonvention
  /// nach dem TrainingPeaks-Schema). Ermüdung ändert die Zeit NICHT, solange
  /// keine persönlich kalibrierte Kopplung vorliegt.
  static const fatigueTsb = -30.0;
}

/// Die schnellste rennähnliche Skieinheit, auf die sich die Prognose stützt.
class ForecastBasis {
  const ForecastBasis({
    required this.key,
    required this.day,
    required this.distanceKm,
    required this.seconds,
  });

  final String key;
  final CalendarDay day;
  final double distanceKm;
  final int seconds;
}

/// Alle Eingaben einer Tagesprognose. Die Funktion rechnet nur mit diesen
/// Werten, damit jede Prognose aus ihnen vollständig nachvollziehbar ist.
class ForecastInput {
  const ForecastInput({
    required this.basis,
    required this.targetDistanceKm,
    required this.formFactor,
    this.alternativeSeconds = const [],
    this.tsb,
  });

  final ForecastBasis basis;
  final double targetDistanceKm;

  /// VO₂max an der Bezugseinheit ÷ VO₂max heute (1: unverändert).
  final double formFactor;

  /// Andere rennähnliche Einheiten, bereits auf die Zieldistanz gebracht.
  final List<int> alternativeSeconds;

  /// Training-Stress-Balance (Form) heute, falls bekannt.
  final double? tsb;
}

enum ForecastStatus {
  /// Neue Bezugseinheit gegenüber dem letzten Stand.
  newBasis,

  /// Keine neuen Eingaben: letzter Wert übernommen.
  carriedForward,

  /// Bezugseinheit älter als [ForecastRules.staleAfterDays].
  stale,
}

class RaceForecastSnapshot {
  const RaceForecastSnapshot({
    required this.day,
    required this.distanceKm,
    required this.centralSeconds,
    required this.lowSeconds,
    required this.highSeconds,
    required this.status,
    required this.basis,
    required this.basisAgeDays,
    required this.formFactor,
    required this.alternativeSeconds,
    required this.signature,
    required this.reasoning,
    this.fatigueTsb,
  });

  final CalendarDay day;
  final double distanceKm;
  final int centralSeconds;
  final int lowSeconds;
  final int highSeconds;
  final ForecastStatus status;
  final ForecastBasis basis;
  final int basisAgeDays;
  final double formFactor;
  final List<int> alternativeSeconds;
  final double? fatigueTsb;

  /// Eingabe-Signatur: ändert sie sich nicht, bleibt die Zahl unverändert.
  final String signature;

  final String reasoning;

  /// Ermüdungsstatus als Text; die Zeit bleibt davon unberührt.
  String get fatigueLabel {
    final t = fatigueTsb;
    if (t == null) return 'Ermüdung unbekannt';
    return t <= ForecastRules.fatigueTsb
        ? 'Deutliche Ermüdung (TSB ${t.toStringAsFixed(0)})'
        : 'Keine deutliche Ermüdung (TSB ${t.toStringAsFixed(0)})';
  }

  /// Die Eingaben, aus denen dieser Tageswert entstanden ist.
  String get inputsJson => jsonEncode({
    'model_version': ForecastRules.modelVersion,
    'distance_km': distanceKm,
    'basis_key': basis.key,
    'basis_day': basis.day.key,
    'basis_km': basis.distanceKm,
    'basis_seconds': basis.seconds,
    'form_factor': formFactor,
    'alternative_seconds': alternativeSeconds,
    'tsb': fatigueTsb,
    'signature': signature,
  });
}

/// Die Zeit nach Riegel auf eine andere Distanz übertragen.
int riegelCarry(int seconds, double fromKm, double toKm, double exponent) =>
    (seconds * math.pow(toKm / fromKm, exponent)).round();

String _signature(ForecastInput input) {
  final b = input.basis;
  final f = input.formFactor.toStringAsFixed(4);
  final alt = ([...input.alternativeSeconds]..sort()).join(',');
  return '${b.key}|${b.day.key}|${b.distanceKm}|${b.seconds}|'
      '${input.targetDistanceKm}|$f|$alt';
}

/// Rechnet die Tagesprognose. [previous] ist der letzte gespeicherte Stand.
/// Ohne neue Eingaben bleibt die Zahl erhalten; das Band wird nur bei einer
/// veralteten Bezugseinheit breiter.
RaceForecastSnapshot computeRaceForecast({
  required CalendarDay today,
  required ForecastInput input,
  RaceForecastSnapshot? previous,
}) {
  final b = input.basis;
  final age = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(b.day.year, b.day.month, b.day.day)).inDays;
  final stale = age > ForecastRules.staleAfterDays;
  final widen = stale ? ForecastRules.staleWidenSeconds : 0;
  final signature = _signature(input);

  if (previous != null && previous.signature == signature) {
    // The stale step is applied once, when the basis first becomes stale.
    final step = stale && previous.status != ForecastStatus.stale ? widen : 0;
    return RaceForecastSnapshot(
      day: today,
      distanceKm: input.targetDistanceKm,
      centralSeconds: previous.centralSeconds,
      lowSeconds: previous.lowSeconds - step,
      highSeconds: previous.highSeconds + step,
      status: stale ? ForecastStatus.stale : ForecastStatus.carriedForward,
      basis: b,
      basisAgeDays: age,
      formFactor: input.formFactor,
      alternativeSeconds: input.alternativeSeconds,
      fatigueTsb: input.tsb,
      signature: signature,
      reasoning: _reasoning(input, age, stale, previous: previous),
    );
  }

  double scaled(double exponent) =>
      riegelCarry(b.seconds, b.distanceKm, input.targetDistanceKm, exponent) *
      input.formFactor;

  final central = scaled(ForecastRules.exponent).round();
  final sensitivity = scaled(ForecastRules.exponentSensitivity);
  final values = [
    central.toDouble(),
    sensitivity,
    for (final s in input.alternativeSeconds) s.toDouble(),
  ];
  final low = values.reduce(math.min).floor() - widen;
  final high = values.reduce(math.max).ceil() + widen;

  final ForecastStatus status;
  if (stale) {
    status = ForecastStatus.stale;
  } else {
    status = ForecastStatus.newBasis;
  }

  return RaceForecastSnapshot(
    day: today,
    distanceKm: input.targetDistanceKm,
    centralSeconds: central,
    lowSeconds: low,
    highSeconds: high,
    status: status,
    basis: b,
    basisAgeDays: age,
    formFactor: input.formFactor,
    alternativeSeconds: input.alternativeSeconds,
    fatigueTsb: input.tsb,
    signature: signature,
    reasoning: _reasoning(input, age, stale, previous: previous),
  );
}

String _reasoning(
  ForecastInput input,
  int age,
  bool stale, {
  RaceForecastSnapshot? previous,
}) {
  final b = input.basis;
  final unchanged = previous != null && previous.signature == _signature(input);
  final tsb = input.tsb;
  return [
    'Bezugseinheit ${b.day.key}: ${b.distanceKm.toStringAsFixed(1)} km in ${b.seconds} s, '
        'nach Riegel (Exponent ${ForecastRules.exponent}) auf '
        '${input.targetDistanceKm.toStringAsFixed(1)} km, '
        'VO₂-Faktor ${input.formFactor.toStringAsFixed(4)}.',
    unchanged
        ? 'Keine neuen Eingaben seit ${previous.day.key}: Zeit unverändert.'
        : 'Neue Eingaben: Zeit neu berechnet.',
    'Band = Exponent ${ForecastRules.exponent} bis ${ForecastRules.exponentSensitivity}'
        '${input.alternativeSeconds.isEmpty ? '' : ' sowie ${input.alternativeSeconds.length} weitere Einheiten'}. '
        'Keine statistische Vertrauensspanne.',
    stale
        ? 'Bezugseinheit $age Tage alt (> ${ForecastRules.staleAfterDays}): '
              'Band je Seite +${ForecastRules.staleWidenSeconds} s.'
        : 'Bezugseinheit $age Tage alt.',
    tsb == null
        ? 'Ermüdung nicht bekannt.'
        : tsb <= ForecastRules.fatigueTsb
        ? 'Deutliche Ermüdung: Zeit unverändert, da keine kalibrierte Kopplung existiert.'
        : 'Ermüdung beeinflusst die Zeit nicht (keine kalibrierte Kopplung).',
  ].join(' ');
}
