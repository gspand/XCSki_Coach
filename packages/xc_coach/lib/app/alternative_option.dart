/// XC-ALTERNATIVE-1 · Alternatives Training nach Belastung.
///
/// Eine Alternative ersetzt die Sportart, nicht den Reiz: derselbe Platz im
/// Wochenplan (Schwelle bleibt Schwelle, locker bleibt locker), dieselbe
/// Zeit in denselben Zonen. Die Zonen gelten je Sportart aus den eigenen
/// Schwellen; damit ist gleiche Zeit in derselben Zone dieselbe innere
/// Belastung – so misst die App Belastung (Herzfrequenz-TRIMP, Banister
/// 1991) und so vergleicht sie hier den Plan.
///
/// Geplante Belastung: Lucías TRIMP aus dem Drei-Zonen-Modell, Minuten
/// unter LT1 × 1, zwischen LT1 und LT2 × 2, über LT2 × 3 (Lucía et al.
/// 2003, doi:10.1249/01.MSS.0000064999.82036.B4; in Langlauf und
/// Ausdauersport verbreitet, z. B. Seiler & Kjerland 2006).
///
/// Nicht gleich ist die lokale Belastung: Ercolina belastet Arme und Rumpf,
/// Laufen Sehnen und Gelenke, Rad die Beine ohne Aufprall. Die Folgeregeln
/// (XC-FOLGE-1) und die eigene Gewöhnung je Sportart (Dosis) decken das ab;
/// eine Umrechnung der Minuten je Sportart wäre Trainingspraxis ohne Beleg
/// und wird nicht gemacht.
library;

import '../intelligence/workout_selection/daily_coaching_decision.dart';
import '../domain/xc_modality.dart';
import '../intelligence/workout_selection/workout_prescription.dart';
import 'planned_zones.dart';

/// Geplante Belastung einer Einheit.
class PlannedLoad {
  const PlannedLoad(this.zones);

  factory PlannedLoad.of(WorkoutPrescription p) =>
      PlannedLoad(ZoneMinutes.of(p));

  final ZoneMinutes zones;

  /// Lucías TRIMP (Lucía et al. 2003).
  int get trimp => zones.low + 2 * zones.mid + 3 * zones.high;

  int get minutes => zones.total;

  /// «60 min · 45/15/0 min in Zone 1/2/3 · Belastung 75»
  String get label =>
      '$minutes min · ${zones.low}/${zones.mid}/${zones.high} min in Zone 1/2/3'
      ' · Belastung $trimp';
}

/// Eine Alternative zum geplanten Tag.
class AlternativeOption {
  const AlternativeOption({
    required this.decision,
    required this.planned,
    required this.load,
    required this.plannedHard,
    required this.hard,
    this.sequenceNote,
  });

  /// Die Entscheidung, wie der Plan sie nach der Wahl hält.
  final DailyCoachingDecision decision;

  /// Der geplante Tag (null: Ruhetag).
  final PlannedLoad? planned;
  final PlannedLoad load;
  final bool plannedHard, hard;

  /// Warum die Folgeregeln diese Sportart an diesem Tag nicht setzen
  /// würden; null: passt.
  final String? sequenceNote;

  WorkoutPrescription get workout => decision.prescribedWorkout!;
  XcModality get modality => workout.modality;

  /// Derselbe Reiz: hart bleibt hart, locker bleibt locker.
  bool get keepsStimulus => planned == null || hard == plannedHard;

  /// Belastung der Alternative minus geplante Belastung (TRIMP).
  int get loadGap => planned == null ? 0 : load.trimp - planned!.trimp;

  /// Abweichung in Prozent der geplanten Belastung.
  int get loadGapPercent {
    final p = planned;
    if (p == null || p.trimp == 0) return 0;
    return (100 * loadGap / p.trimp).round();
  }

  /// Ein Satz zum Vergleich mit dem Plan, für jemanden ohne Fachwissen.
  String get comparison {
    final p = planned;
    if (p == null) {
      return 'Geplant ist Ruhe. Diese Einheit ist zusätzlich und locker.';
    }
    final stimulus = keepsStimulus
        ? (hard ? 'Derselbe harte Reiz wie geplant' : 'Locker wie geplant')
        : (plannedHard
              ? 'Geplant ist ein harter Reiz, in dieser Sportart geht heute nur locker'
              : 'Härter als geplant');
    final gap = loadGapPercent;
    final load = gap.abs() <= 10
        ? 'gleiche Belastung (${load_(this.load)} statt ${load_(p)})'
        : gap < 0
        ? '${-gap} % weniger Belastung (${load_(this.load)} statt ${load_(p)})'
        : '$gap % mehr Belastung (${load_(this.load)} statt ${load_(p)})';
    return '$stimulus, $load.';
  }

  static String load_(PlannedLoad l) => '${l.trimp}';
}
