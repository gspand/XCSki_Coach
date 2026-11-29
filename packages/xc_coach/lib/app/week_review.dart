/// Wochenrückblick (Konzept 3.7): Was war geplant, was wurde gemacht, und
/// was heißt das für diese Woche. Damit schließt sich der Regelkreis für
/// den Athleten sichtbar.
///
/// «Geplant» ist der Plan, wie ihn der Coach am Montagmorgen der Woche mit
/// dem damaligen Datenstand gerechnet hat. Der Coach plant jeden Tag neu;
/// der Montagsplan ist der Vorsatz der Woche. «Gemacht» sind die
/// aufgezeichneten Einheiten (Bewegungszeit), «hart» sind Tage mit einem
/// belegten intensiven Reiz.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import '../domain/training_plan.dart';
import '../intelligence/planning/week_composer.dart';

class WeekReview {
  const WeekReview({
    required this.weekStart,
    required this.plannedMinutes,
    required this.doneMinutes,
    required this.plannedHard,
    required this.doneHard,
    required this.plannedLongMinutes,
    required this.doneLongMinutes,
    required this.plannedTrainingDays,
    required this.doneTrainingDays,
    required this.doneSkiSpecificMinutes,
    required this.thisWeek,
  });

  /// Montag der vergangenen Woche.
  final CalendarDay weekStart;
  final int plannedMinutes;
  final int doneMinutes;
  final int plannedHard;
  final int doneHard;
  final int plannedLongMinutes;
  final int doneLongMinutes;
  final int plannedTrainingDays;
  final int doneTrainingDays;

  /// Schnee, Rollski und Ercolina.
  final int doneSkiSpecificMinutes;

  /// Die Wochenvorgabe der laufenden Woche.
  final WeekPrescription thisWeek;

  /// Anteil des geplanten Umfangs; null ohne Plan.
  double? get volumeShare =>
      plannedMinutes == 0 ? null : doneMinutes / plannedMinutes;

  /// Anteil skispezifischer Minuten am Gemachten; null ohne Training.
  double? get skiShare =>
      doneMinutes == 0 ? null : doneSkiSpecificMinutes / doneMinutes;

  bool get hasData => plannedMinutes > 0 || doneMinutes > 0;

  /// Unter diesem Anteil zählt eine Woche als deutlich verfehlt.
  static const missedShare = .75;

  /// Über diesem Anteil war die Woche deutlich umfangreicher als geplant.
  static const overShare = 1.15;

  /// Was der Rückblick für diese Woche bedeutet, in Sätzen. Jeder Satz
  /// beschreibt, was der Planer tatsächlich tut (XC-PLAN-2), keine
  /// Empfehlung neben dem Plan.
  List<String> get consequences {
    final out = <String>[];
    final share = volumeShare;
    if (share != null && share < missedShare) {
      out.add(
        'Umfang ${_pct(share)} des Plans. Fehlende Minuten werden nicht '
        'nachgeholt; die Steigerung rechnet vom echten Schnitt der letzten '
        'vier Wochen.',
      );
    } else if (share != null && share > overShare) {
      out.add(
        'Umfang ${_pct(share)} des Plans. Mehr Umfang hebt den Schnitt, aber '
        'die Steigerungsgrenze bleibt bei 1,3 × pro Woche.',
      );
    } else if (share != null) {
      out.add('Umfang ${_pct(share)} des Plans: im Rahmen.');
    }
    if (plannedHard > 0 && doneHard < plannedHard) {
      out.add(
        '$doneHard von $plannedHard harten Einheiten. Ein ausgelassener Reiz '
        'wird nicht nachgeholt, indem harte Tage zusammenrücken.',
      );
    } else if (plannedHard > 0) {
      out.add('Alle $plannedHard harten Einheiten gemacht.');
    }
    if (plannedLongMinutes >= 90 && doneLongMinutes < plannedLongMinutes * .8) {
      out.add(
        'Die lange Einheit war kürzer als geplant ($doneLongMinutes statt '
        '$plannedLongMinutes min).',
      );
    }
    final hard = thisWeek.hard;
    final next = hard.isEmpty
        ? 'ohne harte Einheit'
        : hard.length == 2 && hard.every((k) => k == SlotKind.threshold)
        ? '2 × Schwelle, weil die Schwellenarbeit fehlt'
        : hard.map((k) => k.label).join(' und ');
    out.add('Diese Woche: ${thisWeek.frame}; $next.');
    return out;
  }

  static String _pct(double share) => '${(share * 100).round()} %';
}
