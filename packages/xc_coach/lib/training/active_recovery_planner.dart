/// Wann in einer Woche Dehnen, Blackroll und Stabi Platz haben.
///
/// Der Planer schlägt vor, er trägt nichts ein. Er liest nur, wie belastend
/// jeder Tag geplant ist, und verteilt die Regenerationseinheiten nach festen,
/// nachvollziehbaren Regeln:
///
/// * **Stabi** an lockeren oder freien Tagen, nie an harten Tagen, nicht am
///   Wettkampftag oder am Tag davor und mit mindestens
///   [ActiveRecoveryPolicy.minDaysBetweenStability] Tagen Abstand.
/// * **Blackroll** bevorzugt am Tag nach einer harten oder langen Einheit
///   oder einem Wettkampf, sonst am Ruhetag.
/// * **Dehnen** kurz nach harten oder langen Einheiten, ausführlich am Ruhetag.
///
/// Alle Mengen und Abstände stehen in [ActiveRecoveryPolicy], damit
/// persönliche Trainingsregeln sie überschreiben können, ohne den Planer zu
/// ändern. Bereits geplante Regenerationseinheiten zählen auf das
/// Wochensoll.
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
    this.stabilityPerWeek = 2,
    this.foamRollingPerWeek = 2,
    this.stretchingPerWeek = 3,
    this.minDaysBetweenStability = 2,
    this.maxUnitsPerDay = 1,
    this.longMinutes = 120,
  });

  final int stabilityPerWeek;
  final int foamRollingPerWeek;
  final int stretchingPerWeek;

  /// 2 heisst: mindestens ein Tag ohne Stabi dazwischen.
  final int minDaysBetweenStability;

  /// Höchstens so viele Regenerationseinheiten an einem Tag.
  final int maxUnitsPerDay;

  /// Ab dieser Dauer gilt eine ruhige Einheit als lang.
  final int longMinutes;

  int perWeek(RecoveryKind kind) => switch (kind) {
    RecoveryKind.stability => stabilityPerWeek,
    RecoveryKind.foamRolling => foamRollingPerWeek,
    RecoveryKind.stretching => stretchingPerWeek,
  };

  ActiveRecoveryPolicy copyWith({
    int? stabilityPerWeek,
    int? foamRollingPerWeek,
    int? stretchingPerWeek,
    int? minDaysBetweenStability,
    int? maxUnitsPerDay,
    int? longMinutes,
  }) => ActiveRecoveryPolicy(
    stabilityPerWeek: stabilityPerWeek ?? this.stabilityPerWeek,
    foamRollingPerWeek: foamRollingPerWeek ?? this.foamRollingPerWeek,
    stretchingPerWeek: stretchingPerWeek ?? this.stretchingPerWeek,
    minDaysBetweenStability:
        minDaysBetweenStability ?? this.minDaysBetweenStability,
    maxUnitsPerDay: maxUnitsPerDay ?? this.maxUnitsPerDay,
    longMinutes: longMinutes ?? this.longMinutes,
  );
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

    // 1. Stabi: am stärksten eingeschränkt, deshalb zuerst.
    final stabilityCandidates = [
      for (final d in days)
        if (open(d, RecoveryKind.stability) &&
            (d.load == RecoveryDayLoad.easy ||
                d.load == RecoveryDayLoad.rest) &&
            at(d.day.addDays(1))?.load != RecoveryDayLoad.race)
          d,
    ];
    final fixedStability = [
      for (final d in days)
        if (d.planned.contains(RecoveryKind.stability)) d.day,
    ];
    final stabilityDays = _bestSpaced(
      stabilityCandidates,
      missing(RecoveryKind.stability),
      fixedStability,
      // Tage nach hoher Belastung bleiben bevorzugt der Blackroll.
      (d) =>
          (d.load == RecoveryDayLoad.easy ? 2 : 1) -
          (_afterLoad(at, d) ? 1 : 0),
    );
    var stabilityIndex = fixedStability.length;
    for (final d in stabilityDays) {
      final session = recoverySessionById(
        stabilityIndex.isEven
            ? 'recovery-stability-core'
            : 'recovery-stability-xc',
      )!;
      stabilityIndex++;
      take(
        d,
        session,
        d.load == RecoveryDayLoad.rest
            ? 'Freier Tag ohne harten Reiz: Platz für Rumpf- und '
                  'Hüftstabilität, mit Abstand zur nächsten Stabi-Einheit.'
            : 'Lockerer Tag: Stabi ergänzt die ruhige Einheit, ohne einem '
                  'harten Reiz die Frische zu nehmen.',
      );
    }

    // 2. Blackroll: vor allem am Tag nach hoher Belastung.
    int rollScore(RecoveryDayInput d) {
      if (_afterLoad(at, d)) return 4;
      return switch (d.load) {
        RecoveryDayLoad.rest => 3,
        RecoveryDayLoad.easy => 2,
        _ => 1,
      };
    }

    for (final d in _ranked([
      for (final d in days)
        if (open(d, RecoveryKind.foamRolling)) d,
    ], rollScore).take(missing(RecoveryKind.foamRolling))) {
      if (occupancy[d.day.key]! >= policy.maxUnitsPerDay) continue;
      final before = at(d.day.addDays(-1))?.load;
      final full =
          d.load == RecoveryDayLoad.rest || d.load == RecoveryDayLoad.easy;
      take(
        d,
        recoverySessionById(
          full ? 'recovery-roll-long' : 'recovery-roll-short',
        )!,
        switch (before) {
          RecoveryDayLoad.race =>
            'Tag nach dem Wettkampf: Blackroll lockert die beanspruchte '
                'Muskulatur.',
          RecoveryDayLoad.hard =>
            'Tag nach der intensiven Einheit: Blackroll lockert die '
                'beanspruchte Muskulatur.',
          RecoveryDayLoad.long =>
            'Tag nach der langen Einheit: Blackroll lockert Beine und '
                'Rücken.',
          _ =>
            d.load == RecoveryDayLoad.rest
                ? 'Ruhetag: Zeit für eine ausführliche Blackroll-Einheit.'
                : 'Ruhiger Tag: Blackroll als Ausgleich zur Trainingswoche.',
        },
      );
    }

    // 3. Dehnen: nach harten oder langen Einheiten, sonst am Ruhetag.
    int stretchScore(RecoveryDayInput d) => switch (d.load) {
      RecoveryDayLoad.hard || RecoveryDayLoad.long => 3,
      RecoveryDayLoad.rest => 2,
      _ => 1,
    };
    final stretchCandidates = _ranked([
      for (final d in days)
        if (open(d, RecoveryKind.stretching)) d,
    ], stretchScore);
    var stretchMissing = missing(RecoveryKind.stretching);
    for (final d in stretchCandidates) {
      if (stretchMissing == 0) break;
      if (occupancy[d.day.key]! >= policy.maxUnitsPerDay) continue;
      stretchMissing--;
      final full = d.load == RecoveryDayLoad.rest;
      take(
        d,
        recoverySessionById(
          full ? 'recovery-stretch-long' : 'recovery-stretch-short',
        )!,
        switch (d.load) {
          RecoveryDayLoad.hard =>
            'Nach der intensiven Einheit, nicht davor: kurz dehnen, solange '
                'die Muskulatur warm ist.',
          RecoveryDayLoad.long =>
            'Nach der langen Einheit: kurz dehnen, solange die Muskulatur '
                'warm ist.',
          RecoveryDayLoad.rest =>
            'Ruhetag: ausführliche Mobilität ohne Trainingsbelastung.',
          _ => 'Nach der ruhigen Einheit: kurz dehnen.',
        },
      );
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
    int Function(RecoveryDayInput) score,
  ) {
    final gap = policy.minDaysBetweenStability;
    bool spaced(CalendarDay a, CalendarDay b) => a.daysUntil(b).abs() >= gap;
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
      today == weekStart.addDays(i) ? todayLoad : null,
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
