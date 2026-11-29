/// Der Platz einer Einheit in der Woche und seine Farbe (Konzept 6.2):
/// Farbe hat eine Bedeutung, und sie ist in Plan, Heute, Tagebuch und
/// Analyse dieselbe. Die Farben kommen aus den Intensitätszonen, damit
/// Schwelle und VO₂max so aussehen wie ihre Zonen in den Kurven.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';

import 'xc_design.dart';

enum UnitKind {
  rest('Ruhe'),
  easy('Locker'),
  long('Lang'),
  technique('Technik'),
  threshold('Schwelle'),
  vo2max('VO₂max'),
  racePace('Renntempo'),
  test('Test'),
  race('Wettkampf');

  const UnitKind(this.label);
  final String label;

  bool get isHard =>
      this == threshold ||
      this == vo2max ||
      this == racePace ||
      this == test ||
      this == race;

  static UnitKind? tryParse(String? name) =>
      UnitKind.values.where((k) => k.name == name).firstOrNull;
}

/// Ab dieser Dauer ist eine ruhige Einheit «lang» (wie im Wochenplaner).
const longUnitMinutes = 120;

/// Der Platz eines Plantags aus dem, was der Coach verschrieben hat.
UnitKind? unitKindOf(CoachDay d) {
  if (d.phase == CoachPhase.race && d.special != null) return UnitKind.race;
  final p = d.prescription;
  if (p != null) return unitKindOfPrescription(p);
  if (d.minutes == 0) return UnitKind.rest;
  if (d.isIntense) return UnitKind.threshold;
  return d.minutes >= longUnitMinutes ? UnitKind.long : UnitKind.easy;
}

UnitKind unitKindOfPrescription(WorkoutPrescription p) {
  if (p.isAssessmentWorkout) return UnitKind.test;
  final first = p.intendedStimuli.isEmpty ? null : p.intendedStimuli.first;
  switch (first) {
    case StimulusType.raceSpecific:
      return UnitKind.racePace;
    case StimulusType.vo2max:
    case StimulusType.speedNeuromuscular:
      return UnitKind.vo2max;
    case StimulusType.threshold:
    case StimulusType.doublePolingPower:
      return UnitKind.threshold;
    case StimulusType.technique:
      return UnitKind.technique;
    default:
      return p.totalDurationMinutes >= longUnitMinutes
          ? UnitKind.long
          : UnitKind.easy;
  }
}

/// Platzfarbe. Locker Zone-2-Grün, lang Blau, Schwelle Zone-3-Bernstein,
/// VO₂max Zone-5-Rot, Renntempo und Wettkampf Zone-4-Orange, Technik
/// Türkis, Test Violett (Laktat), Ruhe Grau.
Color unitColor(UnitKind kind, XcColors c) => switch (kind) {
  UnitKind.rest => c.planned,
  UnitKind.easy => c.zones[1],
  UnitKind.long => c.power,
  UnitKind.technique => c.accent,
  UnitKind.threshold => c.zones[2],
  UnitKind.vo2max => c.zones[4],
  UnitKind.racePace => c.zones[3],
  UnitKind.race => c.zones[3],
  UnitKind.test => c.lactate,
};

/// Eine Platz- oder Datenfarbe als Schrift: zur Tinte hin gemischt, bis
/// sie auf der Fläche mindestens 4,5 : 1 Kontrast hat (WCAG AA).
Color readableOn(Color color, BuildContext context) {
  final c = XcColors.of(context);
  double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + .05) / (lo + .05);
  }

  var out = color;
  for (var step = 1; contrast(out, c.surface) < 4.5 && step <= 10; step++) {
    out = Color.lerp(color, c.ink, step / 10)!;
  }
  return out;
}

/// Der Platz als kleines Etikett in seiner Farbe.
class UnitChip extends StatelessWidget {
  const UnitChip(this.kind, {super.key});
  final UnitKind kind;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final color = unitColor(kind, c);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(Radii.chip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            kind.label,
            style: XcType.small(
              c,
            ).copyWith(color: c.ink, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
