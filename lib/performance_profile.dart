/// Where the athlete stands per ability, where the goal requires them to be,
/// and which part of the current plan trains it.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'garmin_personal.dart';
import 'race_estimate.dart';
import 'today_home.dart';
import 'training_targets.dart';
import 'xc_design.dart';

enum AbilityStatus { onTrack, gap, unknown }

class Ability {
  const Ability({
    required this.name,
    required this.meaning,
    required this.now,
    required this.source,
    required this.target,
    required this.status,
    required this.trainedBy,
    this.trend,
  });
  final String name, meaning, now, source, target;
  final AbilityStatus status;

  /// «+6 % in 4 Wochen» etc.
  final String? trend;

  /// What in the current 14-day plan works on it.
  final String trainedBy;
}

/// Best Ercolina cycle power (work ÷ time incl. recovery) of recordings in a
/// duration window, between two dates.
double? ercolinaBest(
  CoachStore store,
  String athlete,
  int minSeconds,
  int maxSeconds,
  DateTime from,
  DateTime to,
) {
  final row = store.db.raw
      .select(
        r'''SELECT MAX(json_extract(COALESCE(analysis_json, data_json), '$.externalMetrics.sessionAveragePowerWatt')) AS w
          FROM xc_normalized_session
         WHERE athlete_id = ? AND source = 'ercolina'
           AND moving_time_seconds BETWEEN ? AND ?
           AND COALESCE(json_extract(COALESCE(analysis_json, data_json), '$.externalMetrics.strokeCount'), 99) >= 5
           AND started_at_utc_us >= ? AND started_at_utc_us < ?''',
        [
          athlete,
          minSeconds,
          maxSeconds,
          from.microsecondsSinceEpoch,
          to.microsecondsSinceEpoch,
        ],
      )
      .firstOrNull;
  return (row?['w'] as num?)?.toDouble();
}

/// Ercolina power windows: (label, min s, max s, meaning).
const ercolinaWindows = [
  ('≤ 30 s', 5, 30, 'Schnelligkeit'),
  ('30 s – 2 min', 31, 120, 'Anaerobe Kapazität'),
  ('2 – 6 min', 121, 360, 'VO₂max-Bereich'),
  ('6 – 20 min', 361, 1200, 'Schwelle'),
  ('> 20 min', 1201, 100000, 'Dauer'),
];

class PerformanceProfile {
  PerformanceProfile(
    this.abilities,
    this.focus,
    this.planByPurpose, [
    this.tests = const [],
  ]);
  final List<Ability> abilities;

  /// The coach's current development needs, highest priority first.
  final List<String> focus;

  /// Minutes per purpose in the 14-day plan.
  final Map<String, int> planByPurpose;

  /// Tests or data the coach is missing to judge an ability.
  final List<String> tests;

  static PerformanceProfile of(
    CoachStore store,
    String athlete,
    CalendarDay day,
    CanonicalToday today,
    List<PlanDay> plan,
    RaceEstimate? estimate,
    int? goalSeconds,
  ) {
    final now = DateTime(day.year, day.month, day.day + 1);
    final w4 = now.subtract(const Duration(days: 28));
    final w8 = now.subtract(const Duration(days: 56));
    final w10 = now.subtract(const Duration(days: 70));
    String w(double v) => '${v.round()} W';
    String trendOf(double? recent, double? before) {
      if (recent == null || before == null || before == 0) return '';
      final p = (recent / before - 1) * 100;
      return '${p >= 0 ? '+' : '−'}${p.abs().round()} % zu den 4 Wochen davor';
    }

    final byPurpose = <String, int>{};
    for (final d in plan) {
      if (d.isRest || d.isUnplanned || d.purpose == null) continue;
      byPurpose.update(
        d.purpose!,
        (v) => v + d.minutes,
        ifAbsent: () => d.minutes,
      );
    }
    String trained(List<String> purposes) {
      final hits = [
        for (final p in purposes)
          if (byPurpose[p] case final m?) '$p ${formatMinutes(m)}',
      ];
      return hits.isEmpty
          ? 'im 14-Tage-Plan nicht gezielt'
          : 'im Plan: ${hits.join(', ')}';
    }

    // Aerobic capacity: Garmin VO₂max and what the goal implies.
    final garmin = GarminArchive(store, athlete);
    double? vo2;
    String? vo2Date;
    for (var i = 0; i < 60 && vo2 == null; i++) {
      final d = day.addDays(-i);
      final v = garmin.read(d.key, 'vo2');
      if (v is List && v.isNotEmpty && v.first is Map) {
        final g = (v.first as Map)['generic'];
        final x = g is Map ? g['vo2MaxPreciseValue'] ?? g['vo2MaxValue'] : null;
        if (x is num) {
          vo2 = x.toDouble();
          vo2Date = '${d.day}.${d.month}.';
        }
      }
    }
    final vo2Needed = vo2 != null && estimate != null && goalSeconds != null
        ? vo2 * estimate.seconds / goalSeconds
        : null;

    // Base volume and long endurance from the coach's own state.
    final base = today.state.aerobic.lowIntensityDurationSeconds28d / 3600;
    final longSki = today.state.durability.longSessionExposureHours28d;
    final skiHours =
        today.state.skiExposure.totalSkiSpecificDurationSeconds28d / 3600;
    String hours(double h) => '${h.toStringAsFixed(1).replaceAll('.', ',')} h';
    final sessions = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: now
            .subtract(const Duration(days: 28))
            .microsecondsSinceEpoch,
        toUtcUs: now.microsecondsSinceEpoch,
        limit: null,
      ),
    );
    final longest = sessions.fold(
      0,
      (a, s) => s.movingTimeSeconds > a ? s.movingTimeSeconds : a,
    );

    final refs = IntensityReferences.load(store, athlete);
    final bikeTest = refs.tests['cycling'];
    final testAge = bikeTest == null
        ? null
        : now.difference(bikeTest.date).inDays ~/ 365;

    Ability ercolina(
      String name,
      String meaning,
      int lo,
      int hi,
      List<String> purposes,
    ) {
      // Training recordings, not maximal tests: a trend between them would
      // mostly show how hard a given day was, so none is shown.
      final best = ercolinaBest(store, athlete, lo, hi, w10, now);
      return Ability(
        name: name,
        meaning: meaning,
        now: best == null ? 'nicht gemessen' : w(best),
        source: best == null
            ? 'keine Ercolina-Aufzeichnung dieser Dauer'
            : 'Ercolina, beste Trainingsaufzeichnung 10 Wochen – kein Maximaltest',
        target: 'Maximaltest fehlt; danach steigern',
        status: AbilityStatus.unknown,
        trainedBy: trained(purposes),
      );
    }

    final abilities = <Ability>[
      Ability(
        name: 'Aerobe Kapazität',
        meaning: 'VO₂max – wie viel Sauerstoff du maximal verwertest',
        now: vo2 == null
            ? 'unbekannt'
            : vo2.toStringAsFixed(1).replaceAll('.', ','),
        source: vo2 == null ? 'kein Garmin-Wert' : 'Garmin (Laufen), $vo2Date',
        target: vo2Needed == null
            ? 'ohne Prognose offen'
            : '≈ ${vo2Needed.toStringAsFixed(1).replaceAll('.', ',')} für ${RaceEstimate.clock(goalSeconds!).substring(0, 4)} h',
        status: vo2Needed == null
            ? AbilityStatus.unknown
            : (vo2! >= vo2Needed ? AbilityStatus.onTrack : AbilityStatus.gap),
        trainedBy: trained(const [
          'VO2max Kapazität',
          'Schwellenkapazität (LT2)',
        ]),
      ),
      Ability(
        name: 'Grundlage',
        meaning: 'lockerer Ausdauerumfang – trägt alles andere',
        now: '${base.toStringAsFixed(1).replaceAll('.', ',')} h / 28 Tage',
        source: 'Einheiten mit Grundlagenreiz (Coach)',
        target: '≥ 12 h / 28 Tage',
        status: base >= 12 ? AbilityStatus.onTrack : AbilityStatus.gap,
        trainedBy: trained(const ['Aerobe Grundlage']),
      ),
      Ability(
        name: 'Langzeitausdauer',
        meaning: 'auf Ski lange Leistung halten, wenn du müde bist',
        now: '${hours(longSki)} lang · ${hours(skiHours)} Ski / 28 Tage',
        source:
            'Skieinheiten ≥ 90 min und Skiumfang wie im Coach'
            '${longest == 0 ? '' : '; längste Einheit insgesamt ${formatMinutes(longest ~/ 60)}'}',
        target: '≥ 4 h lang · ≥ 6 h Ski / 28 Tage',
        status: longSki >= 4 && skiHours >= 6
            ? AbilityStatus.onTrack
            : AbilityStatus.gap,
        trainedBy: trained(const [
          'Langzeitausdauer',
          'Durability & Ermüdungsresistenz',
        ]),
      ),
      Ability(
        name: 'Schwelle',
        meaning: 'höchste Leistung, die du lange halten kannst',
        now: [
          if (refs.ercolinaThreshold != null)
            '${refs.ercolinaThreshold!.round()} W Ercolina',
          if (bikeTest != null) '${bikeTest.lt2Hr} bpm Rad',
        ].join(' · '),
        source: bikeTest == null
            ? 'Ercolina-Dauerleistung'
            : 'Ercolina 8–20 min; Radtest ${bikeTest.date.day}.${bikeTest.date.month}.${bikeTest.date.year}',
        target: 'aktueller Stufentest mit Laktat',
        status: testAge != null && testAge >= 1
            ? AbilityStatus.gap
            : AbilityStatus.onTrack,
        trend: () {
          final t = trendOf(
            ercolinaBest(store, athlete, 361, 1200, w4, now),
            ercolinaBest(store, athlete, 361, 1200, w8, w4),
          );
          return t.isEmpty ? null : 'Ercolina $t';
        }(),
        trainedBy: trained(const [
          'Schwellenkapazität (LT2)',
          'Doppelstock-Ausdauer',
        ]),
      ),
      ercolina(
        'Anaerobe Kapazität',
        'kurze harte Belastung 30 s – 2 min (Anstiege, Antritte)',
        31,
        120,
        const ['Doppelstock-Kraft & Power', 'Schnelligkeit & Neuromuskulär'],
      ),
      ercolina('Schnelligkeit', 'Maximalleistung bis 30 s', 5, 30, const [
        'Schnelligkeit & Neuromuskulär',
        'Doppelstock-Kraft & Power',
      ]),
    ];
    final needs = [...today.needs.developmentNeeds]
      ..sort((a, b) => b.priority.index.compareTo(a.priority.index));
    return PerformanceProfile(
      abilities,
      [for (final n in needs) '${n.type.label} (${n.priority.label})'],
      byPurpose,
      [for (final n in today.needs.informationNeeds) n.type.label],
    );
  }
}

class PerformanceProfileCard extends StatelessWidget {
  const PerformanceProfileCard({
    super.key,
    required this.profile,
    required this.narrow,
  });
  final PerformanceProfile profile;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    Color tone(AbilityStatus s) => switch (s) {
      AbilityStatus.onTrack => c.ok,
      AbilityStatus.gap => c.warn,
      AbilityStatus.unknown => c.muted,
    };
    String label(AbilityStatus s) => switch (s) {
      AbilityStatus.onTrack => 'erreicht',
      AbilityStatus.gap => 'Lücke',
      AbilityStatus.unknown => 'offen',
    };
    final gaps = profile.abilities
        .where((a) => a.status == AbilityStatus.gap)
        .map((a) => a.name)
        .toList();
    return XcCard(
      title: 'Fähigkeiten: Ist und Soll',
      period:
          'Fähigkeiten für dein Ziel · Ist, Soll und was der Plan dafür tut',
      icon: Icons.track_changes,
      source:
          'Soll-VO₂max aus der Prognose (Zeit ∝ 1/VO₂max); Grundlage ≥ 12 h/28 Tage ist die Coach-Schwelle für eine solide Basis; '
          'Langzeitausdauer wie der Coach: ≥ 4 h Skieinheiten ab 90 min und ≥ 6 h Ski in 28 Tagen. Ercolina-Werte sind Zyklusleistung (Arbeit ÷ Zeit). '
          'Für Schnelligkeit und anaerobe Kapazität gibt es keinen Zielwert aus Daten – ein Ercolina-Test 6 × 10 s und 3 min maximal liefert die Ausgangslage.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (gaps.isNotEmpty ||
              profile.focus.isNotEmpty ||
              profile.tests.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(Gap.s + 4),
              margin: const EdgeInsets.only(bottom: Gap.m),
              decoration: BoxDecoration(
                color: c.surfaceMuted,
                borderRadius: BorderRadius.circular(Radii.chip),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    if (gaps.isNotEmpty) ...[
                      const TextSpan(
                        text: 'Lücken zum Ziel: ',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: '${gaps.join(', ')}. '),
                    ],
                    if (profile.focus.isNotEmpty) ...[
                      const TextSpan(
                        text: 'Trainingsschwerpunkte des Coaches: ',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: '${profile.focus.join(', ')}. '),
                    ],
                    if (profile.tests.isNotEmpty) ...[
                      const TextSpan(
                        text: 'Fehlt zur Einschätzung: ',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: '${profile.tests.join(', ')}.'),
                    ],
                  ],
                ),
                style: XcType.small(c).copyWith(color: c.ink),
              ),
            ),
          for (final (i, a) in profile.abilities.indexed) ...[
            if (i > 0) Divider(height: 1, color: c.line),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Flex(
                direction: narrow ? Axis.vertical : Axis.horizontal,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: narrow ? null : 210,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: tone(a.status),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                a.name,
                                style: XcType.number(
                                  c,
                                ).copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          a.meaning,
                          style: XcType.small(c).copyWith(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (narrow) const SizedBox(height: 6),
                  _Cell(
                    narrow: narrow,
                    flex: 3,
                    head: 'IST',
                    value: a.now.isEmpty ? '—' : a.now,
                    note: [a.source, ?a.trend].join(' · '),
                  ),
                  _Cell(
                    narrow: narrow,
                    flex: 3,
                    head: 'FÜR DEIN ZIEL',
                    value: a.target,
                    note: label(a.status),
                    noteColor: tone(a.status),
                  ),
                  _Cell(
                    narrow: narrow,
                    flex: 3,
                    head: 'TRAINING',
                    value: a.trainedBy,
                    small: true,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.narrow,
    required this.flex,
    required this.head,
    required this.value,
    this.note,
    this.noteColor,
    this.small = false,
  });
  final bool narrow, small;
  final int flex;
  final String head, value;
  final String? note;
  final Color? noteColor;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final body = Padding(
      padding: EdgeInsets.only(left: narrow ? 15 : Gap.m, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(head, style: XcType.label(c).copyWith(fontSize: 10)),
          Text(
            value,
            style: small
                ? XcType.small(c).copyWith(color: c.ink)
                : XcType.number(c),
          ),
          if (note != null && note!.isNotEmpty)
            Text(
              note!,
              style: XcType.small(c).copyWith(
                fontSize: 12,
                color: noteColor ?? c.muted,
                fontWeight: noteColor == null ? null : FontWeight.w700,
              ),
            ),
        ],
      ),
    );
    return narrow ? body : Expanded(flex: flex, child: body);
  }
}

/// Ercolina power per duration: best of the last 4 weeks against the 4
/// weeks before – the strength and short-term side of the profile.
class ErcolinaPowerCard extends StatelessWidget {
  const ErcolinaPowerCard({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final now = DateTime(day.year, day.month, day.day + 1);
    final w4 = now.subtract(const Duration(days: 28));
    final w8 = now.subtract(const Duration(days: 56));
    final rows = [
      for (final (label, lo, hi, meaning) in ercolinaWindows)
        (
          label,
          meaning,
          ercolinaBest(store, athlete, lo, hi, w4, now),
          ercolinaBest(store, athlete, lo, hi, w8, w4),
        ),
    ];
    final sprint = rows.first.$3 ?? rows.first.$4;
    if (rows.every((r) => r.$3 == null && r.$4 == null)) {
      return XcCard(
        title: 'Kraft und Kurzzeitleistung',
        icon: Icons.bolt_outlined,
        child: const DataState(
          'Noch keine Ercolina-Aufzeichnungen. Kraft- und Kurzzeittests fehlen ebenfalls.',
        ),
      );
    }
    return XcCard(
      title: 'Kraft und Kurzzeitleistung',
      period: 'Ercolina Doppelstock · beste Zyklusleistung je Dauer',
      figure: sprint == null ? null : '${sprint.round()}',
      figureUnit: sprint == null ? null : 'W bis 30 s',
      icon: Icons.bolt_outlined,
      source:
          'Zyklusleistung = Arbeit ÷ Zeit inklusive Rückholphase, nur Aufzeichnungen mit mindestens 5 Zügen. '
          'Die Aufzeichnungen sind keine standardisierten Tests; Maximalkraft (z. B. 1RM Zug) ist nicht gemessen.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XcBarChart(
            height: 130,
            unit: 'W',
            digits: 0,
            groups: [
              for (final (label, _, recent, before) in rows)
                (
                  label,
                  [
                    [(before ?? 0, c.planned, true)],
                    [(recent ?? 0, c.power, false)],
                  ],
                ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Legend([
            (c.planned, '4 Wochen davor', true),
            (c.power, 'letzte 4 Wochen', false),
          ]),
          const SizedBox(height: Gap.s),
          for (final (label, meaning, recent, before) in rows)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: Text(label, style: XcType.small(c)),
                  ),
                  Expanded(
                    child: Text(
                      meaning,
                      style: XcType.small(c).copyWith(color: c.ink),
                    ),
                  ),
                  Text(
                    recent == null ? '—' : '${recent.round()} W',
                    style: XcType.number(c),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      recent == null || before == null || before == 0
                          ? ''
                          : '${recent >= before ? '+' : '−'}${((recent / before - 1).abs() * 100).round()} %',
                      textAlign: TextAlign.right,
                      style: XcType.small(c).copyWith(
                        color: recent != null && before != null
                            ? (recent >= before ? c.ok : c.warn)
                            : c.muted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
