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
  const VolumeSettings({
    this.autoRampUp = true,
    this.deloadWeeks = true,
    this.earlyDeload = true,
  });

  static const defaults = VolumeSettings();

  final bool autoRampUp;
  final bool deloadWeeks;

  /// XC-UMFANG-5: Ermüdungszeichen ziehen die Entlastung vor.
  final bool earlyDeload;

  bool get isDefault => autoRampUp && deloadWeeks && earlyDeload;

  VolumeSettings copyWith({
    bool? autoRampUp,
    bool? deloadWeeks,
    bool? earlyDeload,
  }) => VolumeSettings(
    autoRampUp: autoRampUp ?? this.autoRampUp,
    deloadWeeks: deloadWeeks ?? this.deloadWeeks,
    earlyDeload: earlyDeload ?? this.earlyDeload,
  );

  Map<String, Object?> toJson() => {
    'autoRampUp': autoRampUp,
    'deloadWeeks': deloadWeeks,
    'earlyDeload': earlyDeload,
  };

  factory VolumeSettings.fromJson(Object? json) => json is Map
      ? VolumeSettings(
          autoRampUp: json['autoRampUp'] != false,
          deloadWeeks: json['deloadWeeks'] != false,
          earlyDeload: json['earlyDeload'] != false,
        )
      : defaults;
}

/// XC-UMFANG-3: Ist die Kalenderwoche von [day] eine Entlastungswoche?
///
/// Fällig nach drei Kalenderwochen in Folge mit jeweils mindestens 80 % des
/// eigenen Budgets **oder** nach einem dreiwöchigen Aufbau: jede Woche
/// mindestens 5 % über dem Schnitt der vier Wochen davor. Vorher zählte nur das
/// Budget: Wer wegen der Steigerungsgrenze wochenlang unter 80 % des Budgets
/// aufbaute, bekam nie eine Entlastung, und eine Entlastung mit 65 % des
/// Budgets konnte über den Aufbauwochen liegen (Audit 29.11.2026). Die
/// Entlastung hat 65 % des Schnitts der drei Aufbauwochen, höchstens 65 %
/// des Budgets.
class DeloadWeek {
  const DeloadWeek._(
    this.weekStart,
    this.minutes,
    this.reason, {
    this.early = false,
  });

  /// XC-UMFANG-5: vorgezogen wegen Ermüdungszeichen, nicht nach Kalender.
  final bool early;

  static const factor = 0.65;
  static const buildWeeks = 3;
  static const buildShare = 0.80;
  static const buildGrowth = 1.05;

  /// Kleinster Wochenumfang, ab dem eine Entlastung sinnvoll ist.
  static const minimumWeekMinutes = 120;

  final CalendarDay weekStart;

  /// Umfang der Entlastungswoche in Minuten.
  final int minutes;
  final String reason;

  /// Montag der Woche von [day].
  static CalendarDay mondayOf(CalendarDay day) =>
      day.addDays(1 - DateTime(day.year, day.month, day.day).weekday);

  /// [minutesByDay]: Trainingsminuten je Tag, mindestens die sieben
  /// Kalenderwochen vor der Woche von [day]. Null, wenn keine Entlastung
  /// fällig ist.
  static DeloadWeek? of({
    required CalendarDay day,
    int? weeklyBudgetMinutes,
    required Map<CalendarDay, int> minutesByDay,
  }) {
    final monday = mondayOf(day);
    // A deload week starts a new block: the three weeks after it are the
    // next build (3:1, Issurin 2010). Before, the planned deload week
    // counted as a build week and the next week was a deload again
    // (replay with real data, 29.11.2026).
    // Only a deload that was taken starts the block: a due week the
    // athlete trained through leaves the deload due. Before, a week that
    // would have been a deload in hindsight blocked the next one, and the
    // season arc ran five build weeks in a row (XC-SAISON-1, 29.11.2026).
    for (var w = 1; w <= buildWeeks; w++) {
      final start = monday.addDays(-7 * w);
      if (_of(start, weeklyBudgetMinutes, minutesByDay) != null &&
          _weekSum(start, minutesByDay) <=
              takenShare *
                  [
                    for (var k = 1; k <= buildWeeks; k++)
                      _weekSum(start.addDays(-7 * k), minutesByDay),
                  ].reduce((a, b) => a + b) /
                  buildWeeks) {
        return null;
      }
    }
    return _of(monday, weeklyBudgetMinutes, minutesByDay);
  }

  /// XC-UMFANG-5 · Die Woche ab [monday] wird eine vorgezogene Entlastung, weil
  /// [signal] Ermüdung zeigt (siehe [EarlyDeloadSignal]). Umfang wie die
  /// geplante Entlastung: 65 % des Schnitts der drei Wochen davor, höchstens
  /// 65 % des Budgets. Nicht, wenn in den zwei Wochen davor schon eine
  /// Entlastung genommen wurde oder der Umfang zu klein ist.
  static DeloadWeek? brought({
    required CalendarDay monday,
    required String signal,
    int? weeklyBudgetMinutes,
    required Map<CalendarDay, int> minutesByDay,
  }) {
    final totals = [
      for (var w = 1; w <= buildWeeks; w++)
        _weekSum(monday.addDays(-7 * w), minutesByDay),
    ];
    final mean = totals.reduce((a, b) => a + b) / totals.length;
    if (mean < minimumWeekMinutes) return null;
    for (var w = 1; w <= 2; w++) {
      final start = monday.addDays(-7 * w);
      final before =
          [
            for (var k = 1; k <= buildWeeks; k++)
              _weekSum(start.addDays(-7 * k), minutesByDay),
          ].reduce((a, b) => a + b) /
          buildWeeks;
      if (before > 0 && _weekSum(start, minutesByDay) <= takenShare * before) {
        return null;
      }
    }
    var minutes = (mean * factor).round();
    final budget = weeklyBudgetMinutes;
    if (budget != null && budget > 0 && minutes > budget * factor) {
      minutes = (budget * factor).round();
    }
    return DeloadWeek._(
      monday,
      minutes,
      'Entlastung vorgezogen: $signal Diese Woche sind $minutes min '
      'vorgesehen (65 %).',
      early: true,
    );
  }

  /// Eine Woche gilt als genommene Entlastung, wenn sie höchstens 80 % des
  /// Schnitts der drei Wochen davor hatte.
  static const takenShare = 0.80;

  static int _weekSum(CalendarDay start, Map<CalendarDay, int> minutesByDay) {
    var sum = 0;
    for (var i = 0; i < 7; i++) {
      sum += minutesByDay[start.addDays(i)] ?? 0;
    }
    return sum;
  }

  static DeloadWeek? _of(
    CalendarDay monday,
    int? weeklyBudgetMinutes,
    Map<CalendarDay, int> minutesByDay,
  ) {
    int weekSum(CalendarDay start) {
      var sum = 0;
      for (var i = 0; i < 7; i++) {
        sum += minutesByDay[start.addDays(i)] ?? 0;
      }
      return sum;
    }

    final budget = weeklyBudgetMinutes != null && weeklyBudgetMinutes > 0
        ? weeklyBudgetMinutes
        : null;
    final totals = [
      for (var w = 1; w <= buildWeeks; w++) weekSum(monday.addDays(-7 * w)),
    ];
    if (totals.any((t) => t < minimumWeekMinutes)) return null;
    final mean = totals.reduce((a, b) => a + b) / totals.length;
    // Die vier Wochen vor dem Block.
    final before =
        [
          for (var k = buildWeeks + 1; k <= buildWeeks + 4; k++)
            weekSum(monday.addDays(-7 * k)),
        ].reduce((a, b) => a + b) /
        4;
    final full =
        budget != null && totals.every((t) => t >= buildShare * budget);
    // Aufbau: jede der drei Wochen mindestens 5 % über dem Schnitt der vier
    // Wochen davor. Ein Plateau oder eine einzelne höhere Woche ist kein
    // Aufbau.
    // Nur mit Daten aus diesen vier Wochen: Vor dem ersten Datentag ist
    // unbekannt, nicht null – sonst wäre jeder Datenbeginn ein «Aufbau».
    final beforeStart = monday.addDays(-7 * (buildWeeks + 4));
    final earliest = minutesByDay.entries
        .where((e) => e.value > 0)
        .map((e) => e.key)
        .fold<CalendarDay?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    final known = earliest != null && earliest.isBefore(beforeStart.addDays(7));
    // A rise after a break is a return to the earlier level, not an
    // overload: the fatigue a deload dissipates comes from sustained load
    // (Issurin 2010; Mujika & Padilla 2000 on detraining). The four weeks
    // before the block must each be a training week; otherwise the
    // progression limit (XC-UMFANG-2) governs the return alone (Gabbett
    // 2016). Before, 100, 8, 22 min and then 282, 241, 347 min started a
    // deload (replay with real data, 29.11.2026).
    final base = [
      for (var k = buildWeeks + 1; k <= buildWeeks + 4; k++)
        weekSum(monday.addDays(-7 * k)),
    ].every((t) => t >= minimumWeekMinutes);
    final building =
        known &&
        base &&
        before > 0 &&
        totals.every((t) => t >= buildGrowth * before);
    if (!full && !building) return null;
    var minutes = (mean * factor).round();
    if (budget != null && minutes > budget * factor) {
      minutes = (budget * factor).round();
    }
    return DeloadWeek._(
      monday,
      minutes,
      'Entlastungswoche: Nach drei Aufbauwochen mit '
      '${totals.reversed.join(', ')} min sind diese Woche $minutes min '
      'vorgesehen (65 %). In der Entlastung wird die Arbeit der Aufbauwochen '
      'zu Form.',
    );
  }
}
