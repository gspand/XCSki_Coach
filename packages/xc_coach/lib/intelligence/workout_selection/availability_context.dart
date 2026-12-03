/// Verfügbarkeits- und Umgebungskontext für die tägliche Trainingsentscheidung (Schritt 5).
///
/// WICHTIGE SPORTWISSENSCHAFTLICHE LEITPLANKEN:
/// - Kein Athlet hat jeden Tag unbegrenzt Zeit und Zugriff auf Schnee.
/// - Der Coach muss wissen:
///   1. Zeitbudget heute (Minuten)
///   2. Zugang zu Trainingsumgebungen (Schnee, Rollskibahn, Ercolina, Kraftraum, Strasse)
///   3. Vorausschauende Verfügbarkeit (Look-Ahead): Wenn heute nur 45 min frei sind,
///      aber am Samstag 180 min, wird eine Langzeitausdauer auf den Samstag verschoben,
///      statt sie heute unvollständig abzubrechen.
library;

import '../../domain/side_balance.dart';
import '../../domain/xc_modality.dart';

/// Verfügbare Trainingsumgebung für den heutigen Tag.
enum TrainingEnvironment {
  outdoorSnow('Schnee / Loipe'),
  rollerSkiRoad('Rollskibahn / Asphalt'),
  indoorErcolina('Ercolina Zuggerät / Indoortrainer'),
  outdoorTrailOrRoad('Outdoor Laufen / Trail'),
  indoorBike('Fahrradergometer / Rolle'),
  gym('Kraftraum / Gym'),
  restOnly('Nur Regeneration möglich');

  const TrainingEnvironment(this.label);
  final String label;
}

/// Verfügbarkeitskontext für einen konkreten Tag.
class DayAvailability {
  const DayAvailability({
    required this.date,
    required this.availableMinutes,
    this.assumption,
    this.allowedModalities = const {
      XcModality.skiSkating,
      XcModality.skiClassic,
      XcModality.ercolinaDoublePoling,
      XcModality.rollerSkiSkating,
      XcModality.running,
      XcModality.cycling,
    },
    this.environment = TrainingEnvironment.indoorErcolina,
    this.hasErcolina = true,
    this.hasSnow = false,
    this.hasRollerSki = false,
    this.hasBike = true,
    this.hasRunningShoes = true,
    this.preferredModality,
    this.minuteCaps = const {},
    this.targetMinutes,
    this.doseFollowsTarget = false,
    this.indoorRide = false,
    this.ercolinaMinutes,
    this.ercolinaFocus,
    this.diagonal,
    this.snowMinimumMinutes = 90,
    this.skiAutoNote,
  });

  /// XC-SKI-AUTO: why ski is allowed on a day whose weekday names no ski
  /// sport; the reason of a ski session says it. Null: the weekday names it.
  final String? skiAutoNote;

  /// XC-SKI-MIN: die kürzeste Einheit auf Schnee für diesen Athleten – so
  /// weit ist die Loipe weg (Jan: 90 min, 50 min Anfahrt je Richtung; wer
  /// die Loipe vor der Tür hat, weniger).
  final int snowMinimumMinutes;

  /// XC-ERCOLINA-5: the place of this day in the rotation of the easy
  /// Ercolina session (locker, Technik, Diagonal, Kraftausdauer).
  final int? ercolinaFocus;

  /// XC-SEITE-1: the step of the diagonal pull; null: the first step.
  final DiagonalProgression? diagonal;

  /// XC-ERCOLINA-4: the Ercolina duration the athlete set himself; it
  /// replaces the dose from the history.
  final int? ercolinaMinutes;

  /// XC-ROLLE-1: cycling today means the indoor trainer – the athlete has
  /// one and the day does not list riding outside. The plan then names the
  /// ride «Rolle».
  final bool indoorRide;

  final DateTime date;

  /// XC-UMFANG-4: the athlete set his own weekly volume and switched the
  /// Steigerungsgrenze off – the
  /// coach recommends, the athlete decides. Calm sessions may then reach
  /// [targetMinutes] even above the dose the history shows.
  final bool doseFollowsTarget;

  /// Zieldauer des Tages aus Wochenbudget und Verfügbarkeit. Ein Richtwert
  /// für ruhige Einheiten, keine Pflicht: Die Dosis begrenzt weiterhin.
  final int? targetMinutes;

  /// Personal upper limits per modality, e.g. indoor cycling at most 90 min.
  final Map<XcModality, int> minuteCaps;

  /// Heute verfügbare Netto-Trainingszeit in Minuten.
  final int availableMinutes;
  final String? assumption;

  /// Vom Athleten für heute zugelassene Modalitäten.
  final Set<XcModality> allowedModalities;

  /// Primäre Trainingsumgebung heute.
  final TrainingEnvironment environment;

  final bool hasErcolina;
  final bool hasSnow;
  final bool hasRollerSki;
  final bool hasBike;
  final bool hasRunningShoes;

  /// Explizite Präferenz des Athleten (falls vorhanden).
  final XcModality? preferredModality;

  /// Prüft, ob eine bestimmte Modalität mit dem heutigen Equipment und Umfeld machbar ist.
  bool isModalityFeasible(XcModality modality) {
    if (!allowedModalities.contains(modality)) return false;

    switch (modality) {
      case XcModality.skiSkating:
      case XcModality.skiClassic:
        return hasSnow && environment == TrainingEnvironment.outdoorSnow;
      case XcModality.rollerSkiSkating:
      case XcModality.rollerSkiClassic:
        return hasRollerSki &&
            (environment == TrainingEnvironment.rollerSkiRoad ||
                environment == TrainingEnvironment.outdoorTrailOrRoad);
      case XcModality.ercolinaDoublePoling:
        return hasErcolina;
      case XcModality.cycling:
        return hasBike;
      case XcModality.running:
        return hasRunningShoes;
      default:
        return true;
    }
  }

  DayAvailability copyWith({
    DateTime? date,
    int? availableMinutes,
    Set<XcModality>? allowedModalities,
    TrainingEnvironment? environment,
    bool? hasErcolina,
    bool? hasSnow,
    bool? hasRollerSki,
    bool? hasBike,
    bool? hasRunningShoes,
    XcModality? preferredModality,
    int? targetMinutes,
    Map<XcModality, int>? minuteCaps,
    bool? doseFollowsTarget,
    bool? indoorRide,
    int? ercolinaMinutes,
    int? ercolinaFocus,
    DiagonalProgression? diagonal,
    int? snowMinimumMinutes,
  }) {
    return DayAvailability(
      date: date ?? this.date,
      availableMinutes: availableMinutes ?? this.availableMinutes,
      assumption: assumption,
      allowedModalities: allowedModalities ?? this.allowedModalities,
      environment: environment ?? this.environment,
      hasErcolina: hasErcolina ?? this.hasErcolina,
      hasSnow: hasSnow ?? this.hasSnow,
      hasRollerSki: hasRollerSki ?? this.hasRollerSki,
      hasBike: hasBike ?? this.hasBike,
      hasRunningShoes: hasRunningShoes ?? this.hasRunningShoes,
      preferredModality: preferredModality ?? this.preferredModality,
      minuteCaps: minuteCaps ?? this.minuteCaps,
      targetMinutes: targetMinutes ?? this.targetMinutes,
      doseFollowsTarget: doseFollowsTarget ?? this.doseFollowsTarget,
      indoorRide: indoorRide ?? this.indoorRide,
      ercolinaMinutes: ercolinaMinutes ?? this.ercolinaMinutes,
      ercolinaFocus: ercolinaFocus ?? this.ercolinaFocus,
      diagonal: diagonal ?? this.diagonal,
      snowMinimumMinutes: snowMinimumMinutes ?? this.snowMinimumMinutes,
      skiAutoNote: skiAutoNote,
    );
  }

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String(),
    'availableMinutes': availableMinutes,
    if (assumption != null) 'assumption': assumption,
    'allowedModalities': allowedModalities.map((m) => m.name).toList(),
    'environment': environment.name,
    'hasErcolina': hasErcolina,
    'hasSnow': hasSnow,
    'hasRollerSki': hasRollerSki,
    'hasBike': hasBike,
    'hasRunningShoes': hasRunningShoes,
    'preferredModality': preferredModality?.name,
  };
}

/// Vorausschauende Verfügbarkeit über die kommenden Tage (Look-Ahead Scheduling).
class DayLookAheadContext {
  const DayLookAheadContext({required this.upcomingDays});

  /// Chronologisch geordnete Verfügbarkeiten der kommenden Tage (z. B. morgen bis Sonntag).
  final List<DayAvailability> upcomingDays;

  /// Prüft, ob in den nächsten Tagen ein langes Zeitfenster (z. B. >= minMinutes) vorhanden ist.
  bool hasUpcomingLongWindow(int minMinutes) {
    return upcomingDays.any((d) => d.availableMinutes >= minMinutes);
  }

  /// Liefert den ersten kommenden Tag mit ausreichend Zeit für eine lange Einheit.
  DayAvailability? findNextLongWindow(int minMinutes) {
    for (final day in upcomingDays) {
      if (day.availableMinutes >= minMinutes) return day;
    }
    return null;
  }
}
