/// XC-OHNEUHR-1 · Training ohne Aufzeichnung.
///
/// Wer eine Zeit lang ohne Uhr trainiert, hat in der Historie eine Lücke,
/// die wie eine Pause aussieht. Dann hielte der Coach die Belastbarkeit für
/// klein (Steigerungsgrenze aus dem Schnitt der letzten vier Wochen) und
/// plante einen Wiedereinstieg ohne harte Reize. Der Athlet trägt den
/// Zeitraum und seine ungefähren Stunden pro Woche ein; der Coach zählt sie
/// wie Training (sechs Tage pro Woche, Montag frei). Der Coach empfiehlt,
/// der Athlet entscheidet: Seine Angabe gilt.
library;

import '../domain/training_plan.dart';

class UntrackedTraining {
  const UntrackedTraining({
    required this.from,
    required this.to,
    required this.minutesPerWeek,
  });

  final CalendarDay from;
  final CalendarDay to;
  final int minutesPerWeek;

  /// Trainingstage pro Woche der Schätzung.
  static const daysPerWeek = 6;

  /// Geschätzte Minuten an [day]: an sechs Tagen der Woche gleich viel,
  /// montags nichts.
  int minutesOn(CalendarDay day) {
    if (day.isBefore(from) || to.isBefore(day)) return 0;
    if (DateTime(day.year, day.month, day.day).weekday == DateTime.monday) {
      return 0;
    }
    return (minutesPerWeek / daysPerWeek).round();
  }

  /// Gespeicherte Form: `von|bis|Minuten pro Woche`.
  String encode() => '${from.key}|${to.key}|$minutesPerWeek';

  static UntrackedTraining? decode(String? value) {
    final parts = value?.split('|');
    if (parts == null || parts.length != 3) return null;
    try {
      final from = CalendarDay.parse(parts[0]);
      final to = CalendarDay.parse(parts[1]);
      final minutes = int.parse(parts[2]);
      if (to.isBefore(from) || minutes <= 0) return null;
      return UntrackedTraining(from: from, to: to, minutesPerWeek: minutes);
    } catch (_) {
      return null;
    }
  }
}
