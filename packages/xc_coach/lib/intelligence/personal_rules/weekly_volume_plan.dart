/// Das Wochenbudget: wie viele Minuten diese Woche vorgesehen sind und wie
/// viel davon auf heute fällt.
///
/// ## Grundlage
///
/// Die eingetragenen Trainingszeiten ergeben den Wochenumfang
/// ([WeeklyAvailability.trainableMinutesPerWeek], dieselbe Größe, auf der
/// die Zielzeit-Prognose rechnet). Drei Faktoren senken ihn, und es gilt
/// immer nur der **stärkste**, nie das Produkt — sonst würden sich zwei
/// berechtigte Vorsichtsmaßnahmen zu einer unbegründeten verrechnen:
///
/// * **Einstieg** — höchstens 30 % über dem größeren Umfang der beiden
///   letzten vollständigen Wochen, mindestens 70 % des Ziels. Ohne Daten
///   also 70 %, nach einer Woche mit 70 % etwa 90 %, danach 100 %.
///   Grundlage: Große Sprünge gegenüber der eigenen jüngsten Belastung
///   gehen mit mehr Überlastungsverletzungen einher (Nielsen et al. 2014,
///   J Orthop Sports Phys Ther 44(10): >30 % in zwei Wochen; Gabbett 2016,
///   Br J Sports Med 50(5)). Eine starre «10-%-Regel» ist dagegen nicht
///   belegt (Buist et al. 2008, Am J Sports Med 36(1), RCT ohne Effekt).
///   Weil der Bezug der gemessene Umfang ist, greift der Einstieg auch nach
///   Krankheit oder Urlaub und endet von selbst.
/// * **Entlastungswoche** — nach drei Aufbauwochen in Folge (jeweils
///   mindestens 80 % des Ziels erreicht) eine Woche mit 65 %. Klassische
///   3:1-Periodisierung im Ausdauersport (Issurin 2010, Sports Med 40(3));
///   sie verhindert, dass sich Ermüdung über Wochen aufsummiert.
/// * **Tapering** vor einem A-Wettkampf — 8 bis 14 Tage vorher 70 %, in den
///   letzten 7 Tagen 50 %, die Intensität bleibt. Metaanalyse: 41–60 %
///   weniger Umfang über 8–14 Tage, Intensität und Häufigkeit gehalten,
///   bringt die größte Leistungssteigerung (Bosquet et al. 2007, Med Sci
///   Sports Exerc 39(8)); typisch 2–3 % (Mujika & Padilla 2003).
///
/// ## Vom Wochen- zum Tagesbudget
///
/// Was diese Woche schon trainiert wurde, wird abgezogen. Der Rest verteilt
/// sich anteilig nach Zeitfenster auf heute und die übrigen Trainingstage
/// bis Sonntag. Ein ausgefallener Tag erhöht so die folgenden — aber nie
/// über deren eingetragene Zeit hinaus.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import '../../domain/training_plan.dart';
import '../planning/planning_models.dart';

/// Welche Anpassungen des Wochenumfangs aktiv sind. Alle standardmäßig an.
class VolumeSettings {
  const VolumeSettings({
    this.autoRampUp = true,
    this.deloadWeeks = true,
    this.taper = true,
  });

  static const defaults = VolumeSettings();

  final bool autoRampUp;
  final bool deloadWeeks;
  final bool taper;

  bool get isDefault => autoRampUp && deloadWeeks && taper;

  VolumeSettings copyWith({bool? autoRampUp, bool? deloadWeeks, bool? taper}) =>
      VolumeSettings(
        autoRampUp: autoRampUp ?? this.autoRampUp,
        deloadWeeks: deloadWeeks ?? this.deloadWeeks,
        taper: taper ?? this.taper,
      );

  Map<String, Object?> toJson() => {
    'autoRampUp': autoRampUp,
    'deloadWeeks': deloadWeeks,
    'taper': taper,
  };

  factory VolumeSettings.fromJson(Object? json) => json is Map
      ? VolumeSettings(
          autoRampUp: json['autoRampUp'] != false,
          deloadWeeks: json['deloadWeeks'] != false,
          taper: json['taper'] != false,
        )
      : defaults;
}

enum VolumeAdjustment {
  none('Normale Woche'),
  rampUp('Einstieg'),
  deload('Entlastungswoche'),
  taper('Tapering');

  const VolumeAdjustment(this.label);
  final String label;
}

class WeeklyVolumePlan {
  const WeeklyVolumePlan({
    required this.weekStart,
    required this.targetMinutes,
    required this.factor,
    required this.adjustment,
    required this.weekBudgetMinutes,
    required this.doneMinutes,
    required this.todayTargetMinutes,
    required this.reason,
  });

  static const rampFloor = 0.70;
  static const rampStep = 1.30;
  static const deloadFactor = 0.65;
  static const buildWeeksBeforeDeload = 3;
  static const buildWeekShare = 0.80;
  static const taperEarlyFactor = 0.70;
  static const taperFinalFactor = 0.50;

  final CalendarDay weekStart;

  /// Eingetragener Wochenumfang.
  final int targetMinutes;

  /// Der stärkste aktive Faktor, 1,0 in einer normalen Woche.
  final double factor;
  final VolumeAdjustment adjustment;

  /// Vorgesehene Minuten dieser Woche: [targetMinutes] × [factor].
  final int weekBudgetMinutes;

  /// Bereits trainierte Minuten dieser Woche, heute eingeschlossen.
  final int doneMinutes;

  /// Anteil von heute. Null an einem Ruhetag oder ohne Trainingszeit.
  final int? todayTargetMinutes;

  /// Ein Satz für die Begründung.
  final String reason;

  /// Null ohne eingetragene Trainingszeiten: Dann gibt es kein Budget, und
  /// die Entscheidung bleibt wie bisher.
  static WeeklyVolumePlan? compute({
    required WeeklyAvailability? availability,
    required CalendarDay today,
    required Map<CalendarDay, int> minutesByDay,
    Iterable<TrainingGoal> goals = const [],
    VolumeSettings settings = VolumeSettings.defaults,
  }) {
    if (availability == null) return null;
    final target = availability.trainableMinutesPerWeek;
    if (target <= 0) return null;
    final weekStart = today.weekStart;

    int weekMinutes(CalendarDay start, {CalendarDay? through}) {
      var sum = 0;
      for (var i = 0; i < 7; i++) {
        final day = start.addDays(i);
        if (through != null && through.isBefore(day)) break;
        sum += minutesByDay[day] ?? 0;
      }
      return sum;
    }

    final candidates = <(VolumeAdjustment, double, String)>[];

    if (settings.taper) {
      final race = goals
          .where(
            (g) =>
                g.priority == GoalPriority.a &&
                g.day != null &&
                !g.day!.isBefore(today) &&
                today.daysUntil(g.day!) <= 14,
          )
          .map((g) => (g, today.daysUntil(g.day!)))
          .fold<(TrainingGoal, int)?>(
            null,
            (best, item) => best == null || item.$2 < best.$2 ? item : best,
          );
      if (race != null) {
        final final7 = race.$2 <= 7;
        candidates.add((
          VolumeAdjustment.taper,
          final7 ? taperFinalFactor : taperEarlyFactor,
          'Tapering: noch ${race.$2} Tage bis ${race.$1.name}, Umfang '
              '${final7 ? 50 : 70} %, Intensität bleibt.',
        ));
      }
    }

    final last = weekMinutes(weekStart.addDays(-7));
    final beforeLast = weekMinutes(weekStart.addDays(-14));

    if (settings.autoRampUp) {
      final reference = last > beforeLast ? last : beforeLast;
      var ramp = reference * rampStep / target;
      if (ramp < rampFloor) ramp = rampFloor;
      if (ramp < 1.0) {
        candidates.add((
          VolumeAdjustment.rampUp,
          ramp,
          'Einstieg: zuletzt ${_hours(reference)} pro Woche trainiert, '
              'diese Woche höchstens ${(ramp * 100).round()} % von '
              '${_hours(target)}.',
        ));
      }
    }

    if (settings.deloadWeeks) {
      var buildWeeks = 0;
      for (var w = 1; w <= buildWeeksBeforeDeload; w++) {
        if (weekMinutes(weekStart.addDays(-7 * w)) >= buildWeekShare * target) {
          buildWeeks++;
        } else {
          break;
        }
      }
      if (buildWeeks >= buildWeeksBeforeDeload) {
        candidates.add((
          VolumeAdjustment.deload,
          deloadFactor,
          'Entlastungswoche nach $buildWeeksBeforeDeload Aufbauwochen: '
              'Umfang 65 %, damit sich die Ermüdung nicht aufsummiert.',
        ));
      }
    }

    var chosen = (VolumeAdjustment.none, 1.0, '');
    for (final c in candidates) {
      if (c.$2 < chosen.$2) chosen = c;
    }
    final budget = (target * chosen.$2).round();
    final done = weekMinutes(weekStart, through: today);
    final doneBefore = weekMinutes(weekStart, through: today.addDays(-1));

    // Verteilung: heute und die übrigen Trainingstage bis Sonntag, nach
    // Zeitfenster gewichtet.
    int windowOf(CalendarDay day) {
      final entry = availability.weekday(
        DateTime.utc(day.year, day.month, day.day).weekday,
      );
      return entry.restDay || entry.modalities.isEmpty ? 0 : entry.minutes;
    }

    final todayWindow = windowOf(today);
    int? todayTarget;
    if (todayWindow > 0) {
      var remainingWindows = 0;
      for (var d = today; !weekStart.addDays(6).isBefore(d); d = d.addDays(1)) {
        remainingWindows += windowOf(d);
      }
      final remaining = budget - doneBefore;
      var share = remaining <= 0
          ? 0
          : (remaining * todayWindow / remainingWindows).round();
      // Heute schon Trainiertes zählt gegen den heutigen Anteil.
      share -= done - doneBefore;
      if (share < 0) share = 0;
      todayTarget = share > todayWindow ? todayWindow : share;
    }

    final status =
        'Wochenbudget ${_hours(budget)}'
        '${budget == target ? '' : ' von ${_hours(target)}'}, '
        'davon ${_hours(done)} erledigt'
        '${todayTarget == null ? '' : '; heute bis $todayTarget min'}.';
    return WeeklyVolumePlan(
      weekStart: weekStart,
      targetMinutes: target,
      factor: chosen.$2,
      adjustment: chosen.$1,
      weekBudgetMinutes: budget,
      doneMinutes: done,
      todayTargetMinutes: todayTarget,
      reason: chosen.$3.isEmpty ? status : '${chosen.$3} $status',
    );
  }

  static String _hours(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
  }
}
