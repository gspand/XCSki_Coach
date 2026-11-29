/// Persönliche Trainingsregeln: was ein Athlet für sich festlegt, über das
/// hinaus, was Plan und Coach vorschlagen.
///
/// ## Grundsatz
///
/// **Ohne Regel gilt der Plan, unverändert.** Eine leere [PersonalRuleSet]
/// verändert keine einzige Minute. Regeln sind eine Schicht *über* der
/// Vorgabe, keine zweite Planungslogik: Sie wählen keine Sportart und keinen
/// Reiz, sie verschieben nur die Dauer der bereits gewählten Einheit.
///
/// ## Vorrang, von oben nach unten
///
/// 1. **Schutz.** Ruhetag, aktive Erholung und Diagnostik bleiben, wie sie
///    sind. Bei aktiven Schutzeinschränkungen (Schmerz, beginnender Infekt)
///    wird nicht verlängert; Kürzungen gelten weiter.
/// 2. **Zeitfenster.** Mehr als heute verfügbar ist, wird nie verschrieben.
/// 3. **Persönliche Regeln**, in dieser Reihenfolge:
///    a. Mindest- und Höchstdauer. Mehrere Mindestregeln: die größte gilt.
///       Mehrere Höchstregeln: die kleinste. Widersprechen sich beide, gewinnt
///       die Höchstdauer (die vorsichtigere Seite).
///    b. Einstiegsphase. Sie skaliert das Ergebnis aus a — also auch eine
///       Mindestdauer. «Mindestens 90 min, aber die ersten zwei Wochen
///       weniger» heißt genau das: Woche 1 ≈ 65 min, Woche 2 ≈ 75 min,
///       danach 90 min. Mehrere Einstiegsphasen: die stärkste Reduktion gilt.
/// 4. **Plan- und Coach-Vorgabe** — die Ausgangsdauer.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import 'dart:convert';

import '../../domain/training_plan.dart';
import '../../domain/xc_modality.dart';
import '../workout_selection/workout_prescription.dart';
import 'recovery_frequency.dart';
import 'weekly_volume_plan.dart';

export 'recovery_frequency.dart';
export 'weekly_volume_plan.dart' show VolumeSettings;

/// Für welche Sportart eine Regel gilt.
enum RuleSportScope {
  all('Alle Sportarten'),
  snowSkiing('Skilanglauf draußen'),
  skiSkating('Langlauf Skating'),
  skiClassic('Langlauf Klassisch'),
  rollerSki('Skiroller'),
  ercolina('Ercolina'),
  running('Laufen'),
  cycling('Radfahren'),

  /// Rad auf der Rolle. Die Einheit selbst kennt nur «Rad»; drinnen ist ein
  /// Tag, dessen Verfügbarkeit kein Rad draußen erlaubt. Auf Tagen mit Rad
  /// draußen lässt [CanonicalTodayService] diese Regeln weg.
  indoorCycling('Rolle (Rad drinnen)'),
  strength('Krafttraining');

  const RuleSportScope(this.label);
  final String label;

  bool matches(XcModality modality) => switch (this) {
    RuleSportScope.all => true,
    RuleSportScope.snowSkiing => modality.isSnowSkiing,
    RuleSportScope.skiSkating => modality == XcModality.skiSkating,
    RuleSportScope.skiClassic => modality == XcModality.skiClassic,
    RuleSportScope.rollerSki => modality.isRollerSkiing,
    RuleSportScope.ercolina => modality == XcModality.ercolinaDoublePoling,
    RuleSportScope.running => modality == XcModality.running,
    RuleSportScope.cycling ||
    RuleSportScope.indoorCycling => modality == XcModality.cycling,
    RuleSportScope.strength => modality == XcModality.strength,
  };
}

/// Für welche Art von Einheit eine Regel gilt.
enum RuleIntensityScope {
  all('Alle Einheiten'),
  easy('Nur lockere Einheiten'),
  intense('Nur intensive Einheiten');

  const RuleIntensityScope(this.label);
  final String label;

  static const _intense = {
    WorkoutFamilyType.thresholdIntervals,
    WorkoutFamilyType.vo2maxIntervals,
    WorkoutFamilyType.speedNeuromuscular,
  };

  bool matches(WorkoutFamilyType family) => switch (this) {
    RuleIntensityScope.all => true,
    RuleIntensityScope.easy => !_intense.contains(family),
    RuleIntensityScope.intense => _intense.contains(family),
  };
}

enum PersonalRuleKind {
  minDuration('Mindestdauer'),
  maxDuration('Höchstdauer'),
  rampUp('Einstiegsphase'),

  /// Diese Sportart an den gewählten Tagen nicht planen, z. B. «Mo–Fr kein
  /// Skilanglauf draußen». Der Coach wählt aus den übrigen Sportarten des
  /// Tages die Einheit, die den heutigen Bedarf am besten trifft.
  exclude('Ausschließen');

  const PersonalRuleKind(this.label);
  final String label;
}

const _weekdayShort = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

String _formatMinutes(int minutes) {
  if (minutes < 60 || minutes % 30 != 0) return '$minutes min';
  final hours = minutes / 60;
  final text = hours == hours.roundToDouble()
      ? hours.toStringAsFixed(0)
      : hours.toStringAsFixed(1).replaceAll('.', ',');
  return '$text h';
}

/// Eine einzelne Regel.
class PersonalTrainingRule {
  const PersonalTrainingRule({
    required this.id,
    required this.kind,
    this.sport = RuleSportScope.all,
    this.intensity = RuleIntensityScope.all,
    this.weekdays = const {},
    this.enabled = true,
    this.minutes,
    this.rampStart,
    this.rampWeeks = 2,
    this.rampStartPercent = 70,
    this.note,
  });

  final String id;
  final PersonalRuleKind kind;
  final RuleSportScope sport;
  final RuleIntensityScope intensity;

  /// ISO-Wochentage (1 = Montag … 7 = Sonntag). Leer: jeden Tag.
  final Set<int> weekdays;
  final bool enabled;

  /// Grenze in Minuten für [PersonalRuleKind.minDuration] und
  /// [PersonalRuleKind.maxDuration].
  final int? minutes;

  /// Erster Tag der Einstiegsphase.
  final CalendarDay? rampStart;

  /// Dauer der Einstiegsphase in Wochen.
  final int rampWeeks;

  /// Anteil der normalen Dauer in der ersten Woche, in Prozent. Danach
  /// steigt er Woche für Woche gleichmäßig auf 100 %.
  final int rampStartPercent;

  /// Optionale eigene Notiz, z. B. «damit sich die Anfahrt lohnt».
  final String? note;

  CalendarDay? get rampEnd => rampStart?.addDays(rampWeeks * 7 - 1);

  /// Ob die Regel für diese Einheit an diesem Tag gilt — ohne Rücksicht auf
  /// die Einstiegsphase, deren Zeitraum [rampFactorOn] prüft.
  bool appliesTo(WorkoutPrescription prescription, CalendarDay day) {
    if (!enabled || kind == PersonalRuleKind.exclude) return false;
    if (!sport.matches(prescription.modality)) return false;
    if (!intensity.matches(prescription.family)) return false;
    if (weekdays.isNotEmpty &&
        !weekdays.contains(DateTime(day.year, day.month, day.day).weekday)) {
      return false;
    }
    if (kind == PersonalRuleKind.rampUp) return rampFactorOn(day) < 1.0;
    return true;
  }

  /// Ob diese Regel [modality] an [day] ausschließt.
  bool excludes(XcModality modality, CalendarDay day) =>
      enabled &&
      kind == PersonalRuleKind.exclude &&
      sport.matches(modality) &&
      _onWeekday(day);

  bool _onWeekday(CalendarDay day) =>
      weekdays.isEmpty ||
      weekdays.contains(DateTime(day.year, day.month, day.day).weekday);

  /// Faktor der Einstiegsphase an [day]; 1,0 außerhalb des Zeitraums.
  double rampFactorOn(CalendarDay day) {
    final start = rampStart;
    if (kind != PersonalRuleKind.rampUp || start == null) return 1.0;
    final elapsed = start.daysUntil(day);
    if (elapsed < 0 || elapsed >= rampWeeks * 7) return 1.0;
    final week = elapsed ~/ 7;
    final first = rampStartPercent.clamp(10, 100) / 100;
    return first + (1 - first) * week / rampWeeks;
  }

  /// Ein Satz, der die Regel beschreibt — für Liste und Begründung.
  String get summary {
    final scope = [
      sport.label,
      if (intensity != RuleIntensityScope.all) intensity.label.toLowerCase(),
      if (weekdays.isNotEmpty)
        (weekdays.toList()..sort()).map((d) => _weekdayShort[d - 1]).join(', '),
    ].join(' · ');
    return switch (kind) {
      PersonalRuleKind.minDuration =>
        '$scope: mindestens ${_formatMinutes(minutes ?? 0)}',
      PersonalRuleKind.maxDuration =>
        '$scope: höchstens ${_formatMinutes(minutes ?? 0)}',
      PersonalRuleKind.rampUp =>
        '$scope: Einstieg über $rampWeeks '
            '${rampWeeks == 1 ? 'Woche' : 'Wochen'} ab '
            '${_formatDay(rampStart)}, beginnend mit $rampStartPercent %',
      PersonalRuleKind.exclude =>
        'Kein ${sport.label}'
            '${weekdays.isEmpty ? '' : ' am ${_weekdayRange(weekdays)}'}',
    };
  }

  /// «Mo–Fr» für zusammenhängende Tage, sonst «Mo, Mi, Fr».
  static String _weekdayRange(Set<int> days) {
    final sorted = days.toList()..sort();
    final contiguous =
        sorted.length >= 3 && sorted.last - sorted.first == sorted.length - 1;
    return contiguous
        ? '${_weekdayShort[sorted.first - 1]}–${_weekdayShort[sorted.last - 1]}'
        : sorted.map((d) => _weekdayShort[d - 1]).join(', ');
  }

  static String _formatDay(CalendarDay? day) => day == null
      ? '–'
      : '${day.day.toString().padLeft(2, '0')}.'
            '${day.month.toString().padLeft(2, '0')}.${day.year}';

  /// Null, wenn die Regel vollständig ist; sonst der Grund auf Deutsch.
  String? validate() {
    switch (kind) {
      case PersonalRuleKind.minDuration:
      case PersonalRuleKind.maxDuration:
        final value = minutes;
        if (value == null || value < 5 || value > 600) {
          return 'Bitte eine Dauer zwischen 5 und 600 Minuten angeben.';
        }
      case PersonalRuleKind.rampUp:
        if (rampStart == null) return 'Bitte den Starttag angeben.';
        if (rampWeeks < 1 || rampWeeks > 12) {
          return 'Die Einstiegsphase dauert 1 bis 12 Wochen.';
        }
        if (rampStartPercent < 30 || rampStartPercent > 95) {
          return 'Der Einstieg beginnt mit 30 bis 95 % der normalen Dauer.';
        }
      case PersonalRuleKind.exclude:
        if (sport == RuleSportScope.all) {
          return 'Bitte eine Sportart wählen. Für ganze freie Tage gibt es '
              'die Ruhetage in der Verfügbarkeit.';
        }
    }
    if (weekdays.any((d) => d < 1 || d > 7)) return 'Ungültiger Wochentag.';
    return null;
  }

  PersonalTrainingRule copyWith({
    PersonalRuleKind? kind,
    RuleSportScope? sport,
    RuleIntensityScope? intensity,
    Set<int>? weekdays,
    bool? enabled,
    int? minutes,
    CalendarDay? rampStart,
    int? rampWeeks,
    int? rampStartPercent,
    String? note,
  }) => PersonalTrainingRule(
    id: id,
    kind: kind ?? this.kind,
    sport: sport ?? this.sport,
    intensity: intensity ?? this.intensity,
    weekdays: weekdays ?? this.weekdays,
    enabled: enabled ?? this.enabled,
    minutes: minutes ?? this.minutes,
    rampStart: rampStart ?? this.rampStart,
    rampWeeks: rampWeeks ?? this.rampWeeks,
    rampStartPercent: rampStartPercent ?? this.rampStartPercent,
    note: note ?? this.note,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'sport': sport.name,
    'intensity': intensity.name,
    'weekdays': (weekdays.toList()..sort()),
    'enabled': enabled,
    'minutes': ?minutes,
    if (kind == PersonalRuleKind.rampUp) ...{
      'rampStart': rampStart?.key,
      'rampWeeks': rampWeeks,
      'rampStartPercent': rampStartPercent,
    },
    if (note != null && note!.isNotEmpty) 'note': note,
  };

  /// Unbekannte Werte (etwa aus einer neueren App-Version) ergeben null —
  /// eine Regel, die nicht verstanden wird, gilt lieber gar nicht als falsch.
  static PersonalTrainingRule? tryFromJson(Map<String, Object?> json) {
    T? byName<T extends Enum>(List<T> values, Object? name) =>
        values.where((v) => v.name == name).firstOrNull;
    final kind = byName(PersonalRuleKind.values, json['kind']);
    final sport = byName(RuleSportScope.values, json['sport'] ?? 'all');
    final intensity = byName(
      RuleIntensityScope.values,
      json['intensity'] ?? 'all',
    );
    final id = json['id'];
    if (kind == null || sport == null || intensity == null || id is! String) {
      return null;
    }
    CalendarDay? start;
    final rawStart = json['rampStart'];
    if (rawStart is String) {
      try {
        start = CalendarDay.parse(rawStart);
      } on FormatException {
        return null;
      }
    }
    final rule = PersonalTrainingRule(
      id: id,
      kind: kind,
      sport: sport,
      intensity: intensity,
      weekdays: {
        for (final d in json['weekdays'] as List? ?? const [])
          if (d is num) d.toInt(),
      },
      enabled: json['enabled'] != false,
      minutes: (json['minutes'] as num?)?.toInt(),
      rampStart: start,
      rampWeeks: (json['rampWeeks'] as num?)?.toInt() ?? 2,
      rampStartPercent: (json['rampStartPercent'] as num?)?.toInt() ?? 70,
      note: json['note'] as String?,
    );
    return rule.validate() == null ? rule : null;
  }
}

/// Was die Regeln für eine Einheit an einem Tag verlangen — noch ohne
/// Zeitfenster und Schutz, die [PersonalRuleSet] nicht kennt.
class PersonalRuleEvaluation {
  const PersonalRuleEvaluation({
    required this.baseMinutes,
    required this.targetMinutes,
    required this.applied,
    this.minMinutes,
    this.maxMinutes,
    this.rampFactor = 1.0,
    this.conflict,
  });

  /// Dauer der Plan- bzw. Coach-Vorgabe.
  final int baseMinutes;

  /// Dauer nach allen Regeln, auf 5 Minuten gerundet.
  final int targetMinutes;
  final int? minMinutes;
  final int? maxMinutes;
  final double rampFactor;

  /// Die Regeln, die heute greifen.
  final List<PersonalTrainingRule> applied;

  /// Gesetzt, wenn sich Mindest- und Höchstdauer widersprechen.
  final String? conflict;

  bool get changesDuration => targetMinutes != baseMinutes;
}

/// Alle Regeln eines Athleten.
class PersonalRuleSet {
  const PersonalRuleSet([
    this.rules = const [],
    this.volume = VolumeSettings.defaults,
    this.recovery = RecoveryFrequency.defaults,
  ]);

  static const empty = PersonalRuleSet();
  static const schemaVersion = 1;

  final List<PersonalTrainingRule> rules;

  /// Einstieg, Entlastungswochen und Tapering des Wochenbudgets.
  final VolumeSettings volume;

  /// Wie oft Stabi und Mobilisation pro Woche vorgeschlagen werden.
  final RecoveryFrequency recovery;

  PersonalRuleSet withVolume(VolumeSettings volume) =>
      PersonalRuleSet(rules, volume, recovery);

  PersonalRuleSet withRecovery(RecoveryFrequency recovery) =>
      PersonalRuleSet(rules, volume, recovery);

  /// Ob keine Dauerregel aktiv ist. [volume] zählt hier nicht: Es wirkt auf
  /// das Wochenbudget, nicht auf die einzelne Einheit. Ausschlüsse auch
  /// nicht: Sie wirken auf die Sportarten des Tages, bevor entschieden wird.
  bool get isEmpty => rules.every(
    (rule) => !rule.enabled || rule.kind == PersonalRuleKind.exclude,
  );

  /// Ohne die Regeln für die Rolle — für einen Tag mit Rad draußen.
  PersonalRuleSet withoutIndoorCycling() => PersonalRuleSet([
    for (final r in rules)
      if (r.sport != RuleSportScope.indoorCycling) r,
  ], volume);

  /// Die Regeln, die [modality] an [day] ausschließen.
  List<PersonalTrainingRule> exclusionsOf(
    XcModality modality,
    CalendarDay day,
  ) => [
    for (final rule in rules)
      if (rule.excludes(modality, day)) rule,
  ];

  PersonalRuleEvaluation evaluate(
    WorkoutPrescription prescription,
    CalendarDay day,
  ) {
    final base = prescription.totalDurationMinutes;
    final applied = [
      for (final rule in rules)
        if (rule.appliesTo(prescription, day)) rule,
    ];
    if (applied.isEmpty) {
      return PersonalRuleEvaluation(
        baseMinutes: base,
        targetMinutes: base,
        applied: const [],
      );
    }
    int? lower;
    int? upper;
    var factor = 1.0;
    for (final rule in applied) {
      switch (rule.kind) {
        case PersonalRuleKind.minDuration:
          final m = rule.minutes!;
          if (lower == null || m > lower) lower = m;
        case PersonalRuleKind.maxDuration:
          final m = rule.minutes!;
          if (upper == null || m < upper) upper = m;
        case PersonalRuleKind.rampUp:
          final f = rule.rampFactorOn(day);
          if (f < factor) factor = f;
        case PersonalRuleKind.exclude:
          break;
      }
    }
    String? conflict;
    var minutes = base.toDouble();
    if (lower != null && minutes < lower) minutes = lower.toDouble();
    if (upper != null && minutes > upper) minutes = upper.toDouble();
    if (lower != null && upper != null && lower > upper) {
      conflict =
          'Mindestdauer ${_formatMinutes(lower)} und Höchstdauer '
          '${_formatMinutes(upper)} widersprechen sich; die Höchstdauer gilt.';
    }
    minutes *= factor;
    var target = (minutes / 5).round() * 5;
    if (target < 5) target = 5;
    return PersonalRuleEvaluation(
      baseMinutes: base,
      targetMinutes: target,
      minMinutes: lower,
      maxMinutes: upper,
      rampFactor: factor,
      applied: List.unmodifiable(applied),
      conflict: conflict,
    );
  }

  PersonalRuleSet upsert(PersonalTrainingRule rule) {
    final index = rules.indexWhere((r) => r.id == rule.id);
    return PersonalRuleSet(
      [
        if (index < 0) ...[
          ...rules,
          rule,
        ] else
          for (var i = 0; i < rules.length; i++) i == index ? rule : rules[i],
      ],
      volume,
      recovery,
    );
  }

  PersonalRuleSet remove(String id) => PersonalRuleSet(
    [
      for (final r in rules)
        if (r.id != id) r,
    ],
    volume,
    recovery,
  );

  String encode() => jsonEncode({
    'schemaVersion': schemaVersion,
    'rules': [for (final rule in rules) rule.toJson()],
    'volume': volume.toJson(),
    'recovery': recovery.toJson(),
  });

  /// Liest gespeicherte Regeln. Beschädigte oder unbekannte Einträge werden
  /// übergangen, nie geraten.
  static PersonalRuleSet decode(String? raw) {
    if (raw == null || raw.isEmpty) return empty;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return empty;
      final list = json['rules'];
      if (list is! List) return empty;
      return PersonalRuleSet(
        [
          for (final item in list)
            if (item is Map)
              ?PersonalTrainingRule.tryFromJson(item.cast<String, Object?>()),
        ],
        VolumeSettings.fromJson(json['volume']),
        RecoveryFrequency.fromJson(json['recovery']),
      );
    } on FormatException {
      return empty;
    }
  }
}
