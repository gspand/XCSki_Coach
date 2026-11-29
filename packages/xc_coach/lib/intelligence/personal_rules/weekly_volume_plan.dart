/// Persönliche Schalter für den Wochenumfang und die Entlastungswoche.
///
/// Das Wochenbudget selbst rechnet [CanonicalTodayService]: eigenes Budget
/// oder Profil-Obergrenze, die Steigerungsgrenze aus dem Schnitt der letzten
/// vier Wochen (XC-UMFANG-2) und das Tapering der Wettkampfphase
/// ([CoachPhase.minuteFactor], Bosquet et al. 2007). Hier liegt nur, was dort
/// fehlte, damit es keinen zweiten Rechenweg gibt:
///
/// * **Einstieg abschaltbar** — die Steigerungsgrenze ist Standard. Wer nach
///   einer Pause bewusst gleich mit vollem Umfang startet, kann sie für sein
///   Profil abschalten; das Budget gilt dann allein.
/// * **Entlastungswoche** (XC-UMFANG-3) — nach drei Kalenderwochen in Folge
///   mit jeweils mindestens 80 % des Wochenbudgets folgt eine Woche mit 65 %.
///   Klassische 3:1-Periodisierung im Ausdauersport (Issurin 2010, Sports
///   Med 40(3); Bompa & Haff 2009, Periodization, 5. Aufl.): Ermüdung
///   summiert sich sonst über Wochen auf, bevor sie sich meldet. Die Woche
///   wird nicht erzwungen, wenn der Umfang ohnehin nicht erreicht wurde.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import '../../domain/training_plan.dart';

/// Welche Anpassungen des Wochenumfangs aktiv sind. Standardmäßig alle an.
class VolumeSettings {
  const VolumeSettings({this.autoRampUp = true, this.deloadWeeks = true});

  static const defaults = VolumeSettings();

  final bool autoRampUp;
  final bool deloadWeeks;

  bool get isDefault => autoRampUp && deloadWeeks;

  VolumeSettings copyWith({bool? autoRampUp, bool? deloadWeeks}) =>
      VolumeSettings(
        autoRampUp: autoRampUp ?? this.autoRampUp,
        deloadWeeks: deloadWeeks ?? this.deloadWeeks,
      );

  Map<String, Object?> toJson() => {
    'autoRampUp': autoRampUp,
    'deloadWeeks': deloadWeeks,
  };

  factory VolumeSettings.fromJson(Object? json) => json is Map
      ? VolumeSettings(
          autoRampUp: json['autoRampUp'] != false,
          deloadWeeks: json['deloadWeeks'] != false,
        )
      : defaults;
}

/// XC-UMFANG-3: Ist die Kalenderwoche von [day] eine Entlastungswoche?
class DeloadWeek {
  const DeloadWeek._(this.weekStart, this.factor, this.reason);

  static const factorOfBudget = 0.65;
  static const buildWeeks = 3;
  static const buildShare = 0.80;

  final CalendarDay weekStart;
  final double factor;
  final String reason;

  /// Montag der Woche von [day].
  static CalendarDay mondayOf(CalendarDay day) =>
      day.addDays(1 - DateTime(day.year, day.month, day.day).weekday);

  /// [minutesByDay]: echte Trainingsminuten je Tag, mindestens die drei
  /// Kalenderwochen vor der Woche von [day]. Null, wenn keine Entlastung
  /// fällig ist.
  static DeloadWeek? of({
    required CalendarDay day,
    required int weeklyBudgetMinutes,
    required Map<CalendarDay, int> minutesByDay,
  }) {
    if (weeklyBudgetMinutes <= 0) return null;
    final monday = mondayOf(day);
    final threshold = buildShare * weeklyBudgetMinutes;
    final totals = <int>[];
    for (var w = 1; w <= buildWeeks; w++) {
      final start = monday.addDays(-7 * w);
      var sum = 0;
      for (var i = 0; i < 7; i++) {
        sum += minutesByDay[start.addDays(i)] ?? 0;
      }
      if (sum < threshold) return null;
      totals.add(sum);
    }
    final budget = (weeklyBudgetMinutes * factorOfBudget).round();
    return DeloadWeek._(
      monday,
      factorOfBudget,
      'Entlastungswoche: Nach drei Wochen mit ${totals.reversed.join(', ')} '
      'min (Budget $weeklyBudgetMinutes min) sind diese Woche $budget min '
      'vorgesehen. In der Entlastung wird die Arbeit der Aufbauwochen zu '
      'Form.',
    );
  }
}
