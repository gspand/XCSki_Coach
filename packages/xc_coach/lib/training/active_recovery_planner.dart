/// Wann in einer Woche Stabi und Mobilisation Platz haben.
///
/// Der Planer schlägt vor, er trägt nichts ein. Er liest nur, wie belastend
/// jeder Tag geplant ist, und verteilt die Einheiten nach festen,
/// nachvollziehbaren Regeln. Herkunft jeder Regel (Register `docs/evidence`):
///
/// * **Stabi** 3× pro Woche, etwa 15 min: Dosis der Langlaufstudie RG01.
///   Nie an harten Tagen: Kraft und hochintensive Ausdauer liegen bei
///   Weltklasse-Langläufern selten am selben Tag (XC14, beobachtete Praxis,
///   nicht experimentell geprüft). Mindestens
///   [ActiveRecoveryPolicy.minDaysBetweenStability] Tage Abstand und nicht
///   am Wettkampftag, am Tag davor oder danach: Vorsichtsregeln ohne
///   Studienbeleg.
/// * **Mobilisation** bevorzugt am Tag nach einer harten oder langen Einheit
///   oder einem Wettkampf: Rollen nach Belastung senkt den wahrgenommenen
///   Muskelschmerz leicht (RG04). Sonst am Ruhetag. Die Wochenzahl ist
///   nicht durch Studien festgelegt; Beweglichkeit braucht regelmässige
///   Anwendung über mehr als vier Wochen (RG05).
///
/// Alle Mengen und Abstände stehen in [ActiveRecoveryPolicy], damit
/// persönliche Trainingsregeln sie überschreiben können, ohne den Planer zu
/// ändern. Bereits geplante Einheiten zählen auf das Wochensoll.
library;

import '../domain/training_plan.dart';
import '../intelligence/planning/planning_models.dart';
import 'active_recovery.dart';

/// Wie belastend ein Tag geplant ist.
enum RecoveryDayLoad {
  /// Kein Training vorgesehen.
  rest,

  /// Ruhige Einheit oder noch offen.
  easy,

  /// Lange Einheit, ruhig.
  long,

  /// Intensive Einheit (Tempo, Schwelle, VO2max, Sprints).
  hard,

  /// Wettkampftag.
  race,
}

/// Ein Tag der Woche, so viel davon, wie der Planer braucht.
class RecoveryDayInput {
  const RecoveryDayInput({
    required this.day,
    required this.load,
    this.trainingMinutes = 0,
    this.planned = const {},
  });

  final CalendarDay day;
  final RecoveryDayLoad load;
  final int trainingMinutes;

  /// Bereits geplante (nicht ausgelassene) Regenerationseinheiten.
  final Set<RecoveryKind> planned;
}

/// Die Stellschrauben des Planers. Standardwerte sind Plan-Vorgaben;
/// persönliche Regeln ersetzen sie über [copyWith].
class ActiveRecoveryPolicy {
  const ActiveRecoveryPolicy({
    this.stabilityPerWeek = 3,
    this.mobilityPerWeek = 2,
    this.minDaysBetweenStability = 2,
    this.maxUnitsPerDay = 1,
    this.longMinutes = 120,
    this.strengthPerWeek = 0,
    this.minDaysBetweenStrength = 3,
  });

  /// RG01: 3× pro Woche.
  final int stabilityPerWeek;
  final int mobilityPerWeek;

  /// 2 heisst: mindestens ein Tag ohne Stabi dazwischen.
  final int minDaysBetweenStability;

  /// Höchstens so viele Regenerationseinheiten an einem Tag.
  final int maxUnitsPerDay;

  /// Ab dieser Dauer gilt eine ruhige Einheit als lang.
  final int longMinutes;

  /// Maximalkraft pro Woche. Der Planer allein plant keine; die Häufigkeit
  /// nach Phase setzt der Aufrufer aus [strengthPerWeekBefore].
  final int strengthPerWeek;

  /// 3 heisst: zwei Tage ohne Kraft dazwischen (etwa 72 h Erholung).
  final int minDaysBetweenStrength;

  int perWeek(RecoveryKind kind) => switch (kind) {
    RecoveryKind.stability => stabilityPerWeek,
    RecoveryKind.mobility => mobilityPerWeek,
    RecoveryKind.strength => strengthPerWeek,
  };

  ActiveRecoveryPolicy copyWith({
    int? stabilityPerWeek,
    int? mobilityPerWeek,
    int? minDaysBetweenStability,
    int? maxUnitsPerDay,
    int? longMinutes,
    int? strengthPerWeek,
    int? minDaysBetweenStrength,
  }) => ActiveRecoveryPolicy(
    stabilityPerWeek: stabilityPerWeek ?? this.stabilityPerWeek,
    mobilityPerWeek: mobilityPerWeek ?? this.mobilityPerWeek,
    minDaysBetweenStability:
        minDaysBetweenStability ?? this.minDaysBetweenStability,
    maxUnitsPerDay: maxUnitsPerDay ?? this.maxUnitsPerDay,
    longMinutes: longMinutes ?? this.longMinutes,
    strengthPerWeek: strengthPerWeek ?? this.strengthPerWeek,
    minDaysBetweenStrength:
        minDaysBetweenStrength ?? this.minDaysBetweenStrength,
  );
}

/// Maximalkraft je Woche nach Abstand zum nächsten Rennen (Trainingspraxis,
/// Konzept 3.4): Grundlage zweimal, wettkampfspezifische Phase (ab sechs
/// Wochen davor, wie Saisonbogen und Intensitätsmodell) einmal – Erhalt
/// mit einer Einheit pro Woche (Rønnestad et al. 2011), keinmal in einer Woche, die weniger als 14 Tage
/// vor dem Rennen beginnt, damit die Beine im Taper frisch sind. Ohne Rennen gilt die Grundlage.
/// Beginn der wettkampfspezifischen Phase in Tagen vor dem Rennen; gleich
/// `IntensityModel.raceApproachDays` (XC-SAISON-2).
const specificPhaseDays = 42;

int strengthPerWeekBefore({
  required CalendarDay weekStart,
  Iterable<CalendarDay> raceDays = const [],
}) {
  final ahead = [
    for (final d in raceDays)
      if (!d.isBefore(weekStart)) weekStart.daysUntil(d),
  ]..sort();
  if (ahead.isEmpty) return 2;
  final days = ahead.first;
  if (days <= 13) return 0;
  if (days <= specificPhaseDays) return 1;
  return 2;
}

/// Ein Vorschlag: diese Einheit an diesem Tag, mit Begründung.
class RecoverySuggestion {
  const RecoverySuggestion({
    required this.day,
    required this.session,
    required this.reason,
  });

  final CalendarDay day;
  final RecoverySession session;
  final String reason;

  RecoveryKind get kind => session.kind;
}

class ActiveRecoveryPlanner {
  const ActiveRecoveryPlanner({this.policy = const ActiveRecoveryPolicy()});

  final ActiveRecoveryPolicy policy;

  /// Vorschläge für die Tage ab [today], nach Tag geordnet.
  List<RecoverySuggestion> suggest({
    required List<RecoveryDayInput> week,
    required CalendarDay today,
  }) {
    final days = [...week]..sort((a, b) => a.day.compareTo(b.day));
    final byKey = {for (final d in days) d.day.key: d};
    final occupancy = {for (final d in days) d.day.key: d.planned.length};
    final result = <RecoverySuggestion>[];

    bool open(RecoveryDayInput d, RecoveryKind kind) =>
        !d.day.isBefore(today) &&
        d.load != RecoveryDayLoad.race &&
        !d.planned.contains(kind) &&
        occupancy[d.day.key]! < policy.maxUnitsPerDay;

    RecoveryDayInput? at(CalendarDay day) => byKey[day.key];

    int missing(RecoveryKind kind) {
      final have = days.where((d) => d.planned.contains(kind)).length;
      final want = policy.perWeek(kind) - have;
      return want < 0 ? 0 : want;
    }

    void take(RecoveryDayInput d, RecoverySession session, String reason) {
      occupancy[d.day.key] = occupancy[d.day.key]! + 1;
      result.add(
        RecoverySuggestion(day: d.day, session: session, reason: reason),
      );
    }

    // 0. Maximalkraft: schwerer als Stabi, deshalb zuerst. Nur an ruhigen
    // Tagen und nie neben einem Wettkampf (XC14); der Tag vor einer harten
    // oder langen Einheit ist erlaubt, aber nachrangig.
    bool nextIsLoaded(RecoveryDayInput d) =>
        switch (at(d.day.addDays(1))?.load) {
          RecoveryDayLoad.hard ||
          RecoveryDayLoad.long ||
          RecoveryDayLoad.race => true,
          _ => false,
        };
    final fixedStrength = [
      for (final d in days)
        if (d.planned.contains(RecoveryKind.strength)) d.day,
    ];
    final strengthDays = _bestSpaced(
      [
        for (final d in days)
          if (open(d, RecoveryKind.strength) &&
              (d.load == RecoveryDayLoad.easy ||
                  d.load == RecoveryDayLoad.rest) &&
              at(d.day.addDays(1))?.load != RecoveryDayLoad.race &&
              at(d.day.addDays(-1))?.load != RecoveryDayLoad.race)
            d,
      ],
      missing(RecoveryKind.strength),
      fixedStrength,
      // Lieber an einem lockeren Trainingstag als am Ruhetag, lieber
      // nicht vor einer harten oder langen Einheit.
      (d) =>
          (d.load == RecoveryDayLoad.easy ? 3 : 2) - (nextIsLoaded(d) ? 2 : 0),
      gap: policy.minDaysBetweenStrength,
    );
    final strength = recoverySessionById('recovery-strength')!;
    for (final d in strengthDays) {
      take(
        d,
        strength,
        [
          d.load == RecoveryDayLoad.rest
              ? 'Freier Tag'
              : 'Lockerer Tag',
          nextIsLoaded(d)
              ? ': Kraft nie am Tag einer intensiven Einheit. Morgen ist es '
                    'fordernd, also sauber, aber ohne Zusatzsätze.'
              : ' mit Abstand zur nächsten harten Einheit: Platz für schwere '
                    'Kraft.',
        ].join(),
      );
    }
    // Die Kraft enthält einen Rumpfblock und zählt als Stabi-Einheit der
    // Woche: so viele Stabi-Einheiten weniger.
    final strengthCount = fixedStrength.length + strengthDays.length;
    final stabilityWanted = (missing(RecoveryKind.stability) - strengthCount)
        .clamp(0, policy.stabilityPerWeek);

    // 1. Stabi: am stärksten eingeschränkt, deshalb zuerst.
    final stabilityCandidates = [
      for (final d in days)
        if (open(d, RecoveryKind.stability) &&
            (d.load == RecoveryDayLoad.easy ||
                d.load == RecoveryDayLoad.rest) &&
            at(d.day.addDays(1))?.load != RecoveryDayLoad.race &&
            at(d.day.addDays(-1))?.load != RecoveryDayLoad.race)
          d,
    ];
    final fixedStability = [
      for (final d in days)
        if (d.planned.contains(RecoveryKind.stability)) d.day,
    ];
    final stabilityDays = _bestSpaced(
      stabilityCandidates,
      stabilityWanted,
      fixedStability,
      // Tage nach hoher Belastung bleiben bevorzugt der Mobilisation.
      (d) =>
          (d.load == RecoveryDayLoad.easy ? 2 : 1) -
          (_afterLoad(at, d) ? 1 : 0),
    );
    var stabilityIndex = fixedStability.length;
    for (final d in stabilityDays) {
      // Die Stabi-Einheiten des Katalogs kommen der Reihe nach dran.
      final variants = recoverySessionsOf(RecoveryKind.stability);
      final session = variants[stabilityIndex % variants.length];
      stabilityIndex++;
      take(
        d,
        session,
        d.load == RecoveryDayLoad.rest
            ? 'Freier Tag ohne intensive Einheit: Platz für Stabi, mit '
                  'Abstand zur nächsten Stabi-Einheit.'
            : 'Lockerer Tag: Stabi nicht am selben Tag wie eine intensive '
                  'Einheit.',
      );
    }

    // 2. Mobilisation: vor allem am Tag nach hoher Belastung (RG04).
    int mobilityScore(RecoveryDayInput d) {
      if (_afterLoad(at, d)) return 4;
      return switch (d.load) {
        RecoveryDayLoad.rest => 3,
        RecoveryDayLoad.easy => 2,
        _ => 1,
      };
    }

    final mobility = recoverySessionById('recovery-mobility')!;
    for (final d in _ranked([
      for (final d in days)
        if (open(d, RecoveryKind.mobility) && d.load != RecoveryDayLoad.hard) d,
    ], mobilityScore).take(missing(RecoveryKind.mobility))) {
      take(d, mobility, switch (at(d.day.addDays(-1))?.load) {
        RecoveryDayLoad.race || RecoveryDayLoad.hard || RecoveryDayLoad.long =>
          'Tag nach hoher Belastung: Rollen kann den Muskelschmerz etwas '
              'mindern. Eine schnellere Erholung ist nicht belegt.',
        _ =>
          d.load == RecoveryDayLoad.rest
              ? 'Ruhetag: regelmässige Mobilisation erhält die '
                    'Beweglichkeit.'
              : 'Ruhiger Tag: regelmässige Mobilisation erhält die '
                    'Beweglichkeit.',
      });
    }

    result.sort((a, b) {
      final byDay = a.day.compareTo(b.day);
      return byDay != 0 ? byDay : a.kind.index.compareTo(b.kind.index);
    });
    return result;
  }

  /// Ob der Vortag hart, lang oder ein Wettkampf war.
  static bool _afterLoad(
    RecoveryDayInput? Function(CalendarDay) at,
    RecoveryDayInput d,
  ) => switch (at(d.day.addDays(-1))?.load) {
    RecoveryDayLoad.hard ||
    RecoveryDayLoad.long ||
    RecoveryDayLoad.race => true,
    _ => false,
  };

  /// Nach Punkten absteigend, bei Gleichstand früher zuerst.
  static List<RecoveryDayInput> _ranked(
    List<RecoveryDayInput> candidates,
    int Function(RecoveryDayInput) score,
  ) => [...candidates]
    ..sort((a, b) {
      final byScore = score(b).compareTo(score(a));
      return byScore != 0 ? byScore : a.day.compareTo(b.day);
    });

  /// Die beste Auswahl von höchstens [count] Tagen mit Mindestabstand,
  /// auch zu den bereits festen Tagen. Eine Woche hat sieben Tage; alle
  /// Kombinationen durchzugehen ist billig und findet sicher die beste.
  List<RecoveryDayInput> _bestSpaced(
    List<RecoveryDayInput> candidates,
    int count,
    List<CalendarDay> fixed,
    int Function(RecoveryDayInput) score, {
    int? gap,
  }) {
    final minGap = gap ?? policy.minDaysBetweenStability;
    bool spaced(CalendarDay a, CalendarDay b) => a.daysUntil(b).abs() >= minGap;
    final usable = [
      for (final c in candidates)
        if (fixed.every((f) => spaced(f, c.day))) c,
    ];
    for (var size = count; size > 0; size--) {
      List<RecoveryDayInput>? best;
      var bestScore = -1 << 30;
      var bestSpread = -1;
      void search(int start, List<RecoveryDayInput> chosen) {
        if (chosen.length == size) {
          final total = chosen.fold(0, (sum, d) => sum + score(d));
          var spread = 99;
          for (var i = 1; i < chosen.length; i++) {
            final distance = chosen[i - 1].day.daysUntil(chosen[i].day);
            if (distance < spread) spread = distance;
          }
          if (total > bestScore ||
              (total == bestScore && spread > bestSpread)) {
            best = [...chosen];
            bestScore = total;
            bestSpread = spread;
          }
          return;
        }
        for (var i = start; i < usable.length; i++) {
          final next = usable[i];
          if (chosen.every((c) => spaced(c.day, next.day))) {
            search(i + 1, [...chosen, next]);
          }
        }
      }

      search(0, const []);
      if (best != null) return best!;
    }
    return const [];
  }
}

const _intensive = {'tempo', 'threshold', 'vo2', 'maximal'};

/// Die Woche ab [weekStart] aus Plan, Verfügbarkeit und Wettkampftagen.
///
/// [todayLoad] ersetzt für [today] die Einordnung aus dem Plan, weil die
/// Tagesentscheidung des Coaches dort maßgeblich ist.
List<RecoveryDayInput> recoveryWeekFromPlan({
  required CalendarDay weekStart,
  required List<PlannedWorkout> workouts,
  WeeklyAvailability? availability,
  Set<CalendarDay> raceDays = const {},
  CalendarDay? today,
  RecoveryDayLoad? todayLoad,
  Map<CalendarDay, RecoveryDayLoad> loads = const {},
  ActiveRecoveryPolicy policy = const ActiveRecoveryPolicy(),
}) => [
  for (var i = 0; i < 7; i++)
    _dayOf(
      weekStart.addDays(i),
      [
        for (final w in workouts)
          if (w.day == weekStart.addDays(i) &&
              w.status != PlannedWorkoutStatus.skipped)
            w,
      ],
      availability?.on(weekStart.addDays(i)).minutes,
      raceDays.contains(weekStart.addDays(i)),
      today == weekStart.addDays(i) && todayLoad != null
          ? todayLoad
          : loads[weekStart.addDays(i)],
      policy,
    ),
];

RecoveryDayInput _dayOf(
  CalendarDay day,
  List<PlannedWorkout> workouts,
  int? availableMinutes,
  bool race,
  RecoveryDayLoad? override,
  ActiveRecoveryPolicy policy,
) {
  final training = workouts.where((w) => !w.isActiveRecovery).toList();
  final minutes = training.fold<int>(
    0,
    (sum, w) => sum + (w.durationSeconds / 60).round(),
  );
  final intensive = training.any(
    (w) =>
        _intensive.contains(w.intensity) ||
        w.structure.any((s) => _intensive.contains(s.intensity)),
  );
  final RecoveryDayLoad load;
  if (race) {
    load = RecoveryDayLoad.race;
  } else if (override != null) {
    load = override;
  } else if (intensive) {
    load = RecoveryDayLoad.hard;
  } else if (minutes >= policy.longMinutes) {
    load = RecoveryDayLoad.long;
  } else if (minutes > 0) {
    load = RecoveryDayLoad.easy;
  } else if (availableMinutes == 0) {
    load = RecoveryDayLoad.rest;
  } else {
    // Noch offen: Der Coach entscheidet am Tag, meist ruhig.
    load = RecoveryDayLoad.easy;
  }
  return RecoveryDayInput(
    day: day,
    load: load,
    trainingMinutes: minutes,
    planned: {
      for (final w in workouts)
        if (w.recoveryKind != null) w.recoveryKind!,
    },
  );
}
