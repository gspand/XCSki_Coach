/// XC-UMFANG-4 · Herleitung des Wochenumfangs für die Einstellungen.
///
/// Der Planer nimmt das Kleinste aus eingestelltem Umfang (bzw. dem Soll der
/// Zielzeit), Steigerungsgrenze und Entlastungswoche; im Taper zählt der
/// Taper. Was er legen kann, begrenzt zusätzlich die Zeit laut
/// Verfügbarkeit. Diese Klasse hält genau diese Zahlen, damit die App sagen
/// kann, welche Grenze diese Woche greift und wie man sie ändert.
library;

import 'dart:math' as math;

import '../domain/training_plan.dart';

/// Was den Umfang einer Woche begrenzt.
enum VolumeLimit {
  /// Dein eingestellter Wochenumfang.
  budget,

  /// Das Soll für die Zielzeit (XC-SOLL-1), wenn es unter dem Budget liegt.
  goal,

  /// Höchstens 1,3 × der Schnitt der letzten vier Wochen (XC-UMFANG-2).
  ramp,

  /// 65 % nach drei Aufbauwochen (XC-UMFANG-3).
  deload,

  /// Weniger Zeit eingetragen als Umfang vorgesehen.
  availability,

  /// Die letzten Tage vor dem Rennen (XC-PHASE-1).
  taper,

  /// XC-FOLGE-1: Die Tage tragen weniger, als die Woche vorsieht – zum
  /// Beispiel nur Laufen eingetragen, und die Laufgrenze oder der Tag
  /// zwischen zwei Läufen hält den Umfang.
  sports,

  /// Keine Grenze gesetzt: die Verfügbarkeit ist der Rahmen.
  none,
}

class WeekVolumeExplanation {
  const WeekVolumeExplanation({
    required this.monday,
    required this.budgetMinutes,
    required this.budgetLabel,
    required this.availableMinutes,
    required this.chronicMinutes,
    required this.rampOn,
    required this.rampCapMinutes,
    required this.deloadOn,
    required this.deloadMinutes,
    required this.prescribedMinutes,
    required this.label,
    required this.limit,
    required this.taper,
    this.hardSessions = 0,
    this.composedMinutes,
    this.shortRule,
  });

  /// XC-UMFANG-5: the construction rule that keeps the planned week below
  /// its frame although the days have more time – 'unter-eigenem-umfang'
  /// (no second very long day beside the long session, Ercolina dose) or
  /// 'lange-vor-dem-rennen' (long session at race duration) or 'dosis'
  /// (each session at the dose of its sport, XC-DOSIS-PLAN); null: none.
  final String? shortRule;

  /// The plan holds clearly less than its frame (more than a quarter of an
  /// hour and 15 %).
  bool get composedShort =>
      composedMinutes != null &&
      frameMinutes - composedMinutes! > math.max(30, frameMinutes * .15);

  /// Was der Plan diese Woche wirklich hält: trainierte und geplante Tage;
  /// null: keine geplante Woche (Vergangenheit, Vorschau ohne Plan).
  final int? composedMinutes;

  final CalendarDay monday;

  /// Harte Einheiten, die die Wochenvorgabe vorsieht (XC-HART-1).
  final int hardSessions;

  /// Eingestellter Umfang oder Soll der Zielzeit; null: keiner.
  final int? budgetMinutes;

  /// Gesetzt, wenn [budgetMinutes] das Soll der Zielzeit ist.
  final String? budgetLabel;

  /// Summe der Zeit laut Verfügbarkeit (mit Ausnahmen); null: nicht
  /// eingetragen.
  final int? availableMinutes;

  /// Schnitt der vier Wochen vor [monday] (echte Bewegungszeit).
  final int chronicMinutes;
  final bool rampOn;
  final int? rampCapMinutes;
  final bool deloadOn;

  /// Umfang der Entlastungswoche, wenn diese Woche eine ist.
  final int? deloadMinutes;

  /// Wochenvorgabe des Planers.
  final int prescribedMinutes;

  /// «Aufbauwoche», «Entlastungswoche», «Taper» …
  final String label;

  /// Begründung des Planers in Worten.
  final String limit;
  final bool taper;

  bool get budgetIsGoal =>
      budgetLabel != null && budgetLabel!.startsWith('Das Soll');

  /// Was im Plan höchstens stehen kann.
  int get frameMinutes => availableMinutes == null
      ? prescribedMinutes
      : math.min(prescribedMinutes, availableMinutes!);

  /// Was im Plan steht: die geplante Woche, sonst ihr Rahmen.
  int get plannedMinutes => composedMinutes ?? frameMinutes;

  /// Die Tage tragen den Rahmen nicht (mehr als eine Viertelstunde fehlt).
  bool get sportsShort => composedShort && shortRule == null;

  VolumeLimit get binding {
    if (taper) return VolumeLimit.taper;
    final available = availableMinutes;
    if (available != null && available < prescribedMinutes) {
      return VolumeLimit.availability;
    }
    if (sportsShort) return VolumeLimit.sports;
    if (deloadMinutes != null && prescribedMinutes == deloadMinutes) {
      return VolumeLimit.deload;
    }
    final budget = budgetMinutes;
    if (rampCapMinutes != null &&
        prescribedMinutes == rampCapMinutes &&
        (budget == null || rampCapMinutes! < budget)) {
      return VolumeLimit.ramp;
    }
    if (budget != null && prescribedMinutes == budget) {
      return budgetIsGoal ? VolumeLimit.goal : VolumeLimit.budget;
    }
    return VolumeLimit.none;
  }

  /// Fehlende Minuten gegenüber dem eingestellten Umfang (0: erreicht).
  int get shortOfBudget =>
      budgetMinutes == null ? 0 : math.max(0, budgetMinutes! - plannedMinutes);
}
