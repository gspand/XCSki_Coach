/// The stored coach plan for today and the following 13 days.
///
/// The coach recalculates the plan once per day and whenever new data
/// arrives (training, check-in, Garmin). Each day keeps its revisions, so a
/// change stays traceable. After a restart the stored plan is shown as is
/// until new data or a new day triggers the next calculation. Today, the
/// preview, the plan tab and the calendar all read this one plan.
library;

import 'package:clock/clock.dart';
import 'dart:convert';

import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/day_description.dart';
import 'package:xc_coach/app/coach_plan_service.dart' show blueprintById;
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_description.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/presentation/decision_card.dart';

import 'coach_store.dart';
import 'training_targets.dart';
import 'unit_kind.dart';

enum PlanDayKind {
  training('Training'),
  rest('Ruhetag'),
  race('Wettkampf'),
  unplanned('Noch nicht geplant');

  const PlanDayKind(this.label);
  final String label;
}

/// XC-DOPPEL-1 · The easy second session of a double day.
class PlanSecond {
  const PlanSecond({
    required this.title,
    required this.minutes,
    required this.time,
    this.fasted = false,
    this.modality,
    this.description,
  });

  final String title;
  final int minutes;

  /// «Früh», «Mittag», «Abend».
  final String time;
  final bool fasted;
  final String? modality;
  final WorkoutDescription? description;

  static PlanSecond? of(SecondSession? s) {
    final p = s?.prescription;
    if (s == null || p == null) return null;
    final base = describePrescription(
      p,
      blueprint: blueprintById(p.blueprintId),
    );
    return PlanSecond(
      title: p.title.replaceFirst(RegExp(r' \(\d+ ?min\)$'), ''),
      minutes: s.minutes,
      time: s.attached ? 'direkt danach' : s.time.label,
      fasted: s.fasted,
      modality: p.modality.label,
      description: s.fasted
          ? WorkoutDescription(
              goal: base.goal,
              warmup: base.warmup,
              main: base.main,
              intensity: base.intensity,
              pauses: base.pauses,
              cooldown: base.cooldown,
              place: '${base.place} ${SecondSession.fastedGuidance}',
              test: base.test,
              isTest: base.isTest,
            )
          : base,
    );
  }

  Map<String, Object?> toJson() => {
    'title': title,
    'minutes': minutes,
    'time': time,
    'fasted': fasted,
    'modality': modality,
    'description': description?.toJson(),
  };

  static PlanSecond? decode(String? json) {
    if (json == null) return null;
    final j = jsonDecode(json) as Map<String, dynamic>;
    return PlanSecond(
      title: j['title'] as String,
      minutes: j['minutes'] as int,
      time: j['time'] as String,
      fasted: j['fasted'] == true,
      modality: j['modality'] as String?,
      description: WorkoutDescription.fromJson(
        j['description'] as Map<String, dynamic>?,
      ),
    );
  }
}

/// Intensity label of a day version written after the training was done.
const doneIntensity = 'Absolviert';

class PlanDay {
  const PlanDay({
    required this.day,
    required this.kind,
    required this.title,
    required this.minutes,
    required this.revision,
    required this.computedFor,
    this.intensity,
    this.modality,
    this.purpose,
    this.reason,
    this.phase,
    this.fixed = false,
    this.changeNote,
    this.intense = false,
    this.targets,
    this.description,
    this.unit,
    this.second,
  });

  /// XC-DOPPEL-1: the easy second session; [minutes] includes it.
  final PlanSecond? second;

  /// Minutes of the main session alone.
  int get mainMinutes => minutes - (second?.minutes ?? 0);

  /// Platz der Einheit (locker, lang, Schwelle …) für Farbe und Etikett.
  final UnitKind? unit;

  final CalendarDay day;
  final PlanDayKind kind;
  final String title;
  final int minutes;
  final String? intensity, modality, purpose, reason, phase, changeNote;
  final bool fixed, intense;
  final int revision;

  /// Personal heart-rate, power and lactate targets per section.
  final TrainingTargets? targets;

  /// The full procedure: goal, warm-up, main set, intensity, pauses,
  /// cool-down, material and, for tests, how to test. Every training day
  /// that the coach plans has one.
  final WorkoutDescription? description;

  /// Day on which the coach calculated this version.
  final CalendarDay computedFor;

  bool get isRest => kind == PlanDayKind.rest;
  bool get isUnplanned => kind == PlanDayKind.unplanned;

  /// Content that matters to the athlete; a change creates a revision.
  String get _content => [
    kind.name,
    title,
    minutes,
    intensity,
    modality,
    fixed,
    second?.title,
    second?.minutes,
    second?.time,
    second?.fasted,
  ].join('|');

  static PlanDay fromCoachDay(
    CoachDay d,
    CalendarDay today, [
    IntensityReferences? refs,
  ]) {
    final p = d.prescription;
    final rest =
        d.special == 'Ruhetag' ||
        (d.fixed == null &&
            d.special == null &&
            p == null &&
            d.decision?.actionType == CoachingActionType.restDay);
    final kind = d.isRace
        ? PlanDayKind.race
        : rest
        ? PlanDayKind.rest
        : (d.fixed != null ||
              d.special != null ||
              p != null ||
              d.doneMinutes != null)
        ? PlanDayKind.training
        : PlanDayKind.unplanned;
    return PlanDay(
      day: d.day,
      kind: kind,
      title: kind == PlanDayKind.unplanned ? kind.label : d.title,
      minutes: kind == PlanDayKind.unplanned ? 0 : d.minutes,
      intensity: switch (kind) {
        PlanDayKind.rest => null,
        PlanDayKind.unplanned => null,
        PlanDayKind.race => 'Wettkampf',
        PlanDayKind.training when d.doneMinutes != null => doneIntensity,
        PlanDayKind.training =>
          d.fixed?.intensity ??
              (d.special != null
                  ? (d.isIntense ? 'Kurz zügig' : 'Locker · kontrolliert')
                  : workoutIntensityLabel(p)),
      },
      modality: p?.modality.label,
      purpose: p?.primaryNeedAddressed.label,
      reason: kind == PlanDayKind.unplanned
          ? (d.reason.isEmpty
                ? 'Der Coach fand innerhalb deiner Zeit und Erholung keine passende Einheit. Verfügbarkeit oder Ziel prüfen.'
                : d.reason)
          : d.reason,
      phase: d.phase.label,
      fixed: d.fixed != null,
      intense: d.isIntense,
      revision: 0,
      computedFor: today,
      targets: refs == null || kind != PlanDayKind.training || d.fixed != null
          ? null
          : targetsFor(p, refs),
      description: kind == PlanDayKind.training || kind == PlanDayKind.race
          ? describeCoachDay(d)
          : null,
      unit: switch (kind) {
        PlanDayKind.rest => UnitKind.rest,
        PlanDayKind.unplanned => null,
        _ => unitKindOf(d),
      },
      second: kind == PlanDayKind.training ? PlanSecond.of(d.second) : null,
    );
  }
}

class CoachPlan {
  CoachPlan(this.store);
  final CoachStore store;

  static const horizon = 14;
  static const _table = 'xc_coach_plan_day';
  final _seen = <String, int>{};
  bool _ready = false;

  void _ensure() {
    if (_ready) return;
    store.db.raw.execute('''
      CREATE TABLE IF NOT EXISTS $_table (
        athlete_id TEXT NOT NULL,
        day TEXT NOT NULL,
        revision INTEGER NOT NULL,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        minutes INTEGER NOT NULL,
        intensity TEXT,
        modality TEXT,
        purpose TEXT,
        reason TEXT,
        phase TEXT,
        fixed INTEGER NOT NULL DEFAULT 0,
        intense INTEGER NOT NULL DEFAULT 0,
        computed_for TEXT NOT NULL,
        change_note TEXT,
        created_at_utc_us INTEGER NOT NULL,
        PRIMARY KEY (athlete_id, day, revision)
      )''');
    final columns = store.db.raw
        .select('PRAGMA table_info($_table)')
        .map((r) => r['name'])
        .toSet();
    if (!columns.contains('targets_json')) {
      store.db.raw.execute('ALTER TABLE $_table ADD COLUMN targets_json TEXT');
    }
    if (!columns.contains('description_json')) {
      store.db.raw.execute(
        'ALTER TABLE $_table ADD COLUMN description_json TEXT',
      );
    }
    if (!columns.contains('unit_kind')) {
      store.db.raw.execute('ALTER TABLE $_table ADD COLUMN unit_kind TEXT');
    }
    if (!columns.contains('second_json')) {
      store.db.raw.execute('ALTER TABLE $_table ADD COLUMN second_json TEXT');
    }
    _ready = true;
  }

  String _computedKey(String athlete) => 'xc.plan.$athlete.computedFor';

  /// Today and the following 13 days of [athlete].
  List<PlanDay> days(String athlete, {DateTime? now}) {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment);
    final generation = store.today.generation(athlete);
    // Read-only archive (preview, audit): show the plan without storing.
    List<PlanDay> unstored() {
      final refs = IntensityReferences.load(store, athlete, now: moment);
      return [
        for (final d in store.today.week(athlete, now: moment, days: horizon))
          PlanDay.fromCoachDay(d, today, refs),
      ];
    }

    if (store.db.isReadOnly) return unstored();
    try {
      _ensure();
    } on Object {
      return unstored();
    }
    // Recalculated on a new day, after new data and once per app start;
    // unchanged days keep their stored revision.
    final stale =
        store.platform.appState(_computedKey(athlete)) != today.key ||
        _seen[athlete] != generation;
    if (stale) _recalculate(athlete, today, moment);
    _seen[athlete] = generation;
    final stored = _latest(athlete, today, today.addDays(horizon - 1));
    return [
      for (var i = 0; i < horizon; i++)
        stored[today.addDays(i)] ??
            PlanDay(
              day: today.addDays(i),
              kind: PlanDayKind.unplanned,
              title: PlanDayKind.unplanned.label,
              minutes: 0,
              revision: 0,
              computedFor: today,
              reason: 'Noch nicht berechnet.',
            ),
    ];
  }

  /// The version of [day] that was valid on that day (computed on or before
  /// it), or null when the coach had not planned the day yet.
  PlanDay? validOn(String athlete, CalendarDay day) {
    try {
      _ensure();
    } on Object {
      return null;
    }
    return store.db.raw
        .select(
          // The prescription, not the «Absolviert» version written after
          // the training: plan against done compares with what was asked.
          '''SELECT * FROM $_table WHERE athlete_id=? AND day=? AND computed_for<=?
              AND COALESCE(intensity, '') <> ?
              ORDER BY revision DESC LIMIT 1''',
          [athlete, day.key, day.key, doneIntensity],
        )
        .map(_row)
        .firstOrNull;
  }

  /// All versions of one day, newest first.
  List<PlanDay> history(String athlete, CalendarDay day) {
    _ensure();
    return store.db.raw
        .select(
          'SELECT * FROM $_table WHERE athlete_id=? AND day=? ORDER BY revision DESC',
          [athlete, day.key],
        )
        .map(_row)
        .toList();
  }

  void _recalculate(String athlete, CalendarDay today, DateTime moment) {
    final week = store.today.week(athlete, now: moment, days: horizon);
    final previous = _latest(athlete, today, today.addDays(horizon - 1));
    final now = clock.now().microsecondsSinceEpoch;
    final refs = IntensityReferences.load(store, athlete, now: moment);
    store.db.transaction(() {
      for (final d in week) {
        final next = PlanDay.fromCoachDay(d, today, refs);
        final old = previous[d.day];
        if (old != null && old._content == next._content) {
          // Same session; personal targets and the explanation follow the
          // newest data without counting as a change of the plan.
          store.db.raw.execute(
            'UPDATE $_table SET targets_json = ?, reason = ?, description_json = ?, unit_kind = ?, second_json = ? WHERE athlete_id = ? AND day = ? AND revision = ?',
            [
              next.targets?.encode(),
              next.reason,
              _encode(next.description),
              next.unit?.name,
              _encodeSecond(next.second),
              athlete,
              d.day.key,
              old.revision,
            ],
          );
          continue;
        }
        final note = old == null
            ? null
            : 'Am ${_date(today)} angepasst. Vorher: ${old.title}'
                  '${old.minutes > 0 ? ' · ${old.minutes} min' : ''}. '
                  'Neu gerechnet mit dem Training, Check-in und den Erholungswerten bis heute.';
        store.db.raw.execute(
          '''INSERT INTO $_table (athlete_id, day, revision, kind, title, minutes,
               intensity, modality, purpose, reason, phase, fixed, intense,
               computed_for, change_note, created_at_utc_us, targets_json,
               description_json, unit_kind, second_json)
             VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)''',
          [
            athlete,
            d.day.key,
            (old?.revision ?? 0) + 1,
            next.kind.name,
            next.title,
            next.minutes,
            next.intensity,
            next.modality,
            next.purpose,
            next.reason,
            next.phase,
            next.fixed ? 1 : 0,
            next.intense ? 1 : 0,
            today.key,
            note,
            now,
            next.targets?.encode(),
            _encode(next.description),
            next.unit?.name,
            _encodeSecond(next.second),
          ],
        );
      }
      store.platform.setAppState(
        key: _computedKey(athlete),
        value: today.key,
        nowUtcUs: now,
      );
    });
  }

  Map<CalendarDay, PlanDay> _latest(
    String athlete,
    CalendarDay from,
    CalendarDay to,
  ) => {
    for (final r in store.db.raw.select(
      '''SELECT p.* FROM $_table p
          WHERE athlete_id=? AND day BETWEEN ? AND ?
            AND revision = (SELECT MAX(revision) FROM $_table q
                             WHERE q.athlete_id=p.athlete_id AND q.day=p.day)''',
      [athlete, from.key, to.key],
    ))
      CalendarDay.parse(r['day'] as String): _row(r),
  };

  static PlanDay _row(Map<String, Object?> r) => PlanDay(
    day: CalendarDay.parse(r['day'] as String),
    kind: PlanDayKind.values.byName(r['kind'] as String),
    title: r['title'] as String,
    minutes: r['minutes'] as int,
    intensity: r['intensity'] as String?,
    modality: r['modality'] as String?,
    purpose: r['purpose'] as String?,
    reason: r['reason'] as String?,
    phase: r['phase'] as String?,
    fixed: r['fixed'] == 1,
    intense: r['intense'] == 1,
    revision: r['revision'] as int,
    computedFor: CalendarDay.parse(r['computed_for'] as String),
    changeNote: r['change_note'] as String?,
    targets: TrainingTargets.decode(r['targets_json'] as String?),
    description: switch (r['description_json']) {
      final String j => WorkoutDescription.fromJson(
        jsonDecode(j) as Map<String, dynamic>,
      ),
      _ => null,
    },
    unit: UnitKind.tryParse(r['unit_kind'] as String?),
    second: PlanSecond.decode(r['second_json'] as String?),
  );

  static String? _encodeSecond(PlanSecond? s) =>
      s == null ? null : jsonEncode(s.toJson());

  static String? _encode(WorkoutDescription? d) =>
      d == null ? null : jsonEncode(d.toJson());

  static String _date(CalendarDay d) => '${d.day}.${d.month}.';
}
