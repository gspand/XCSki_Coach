/// Where the athlete stands per ability, where the goal requires them to be,
/// and which part of the current plan trains it.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/domain/xc_modality.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'garmin_personal.dart';
import 'race_estimate.dart';
import 'steiralauf_results.dart';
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

/// One realistic source of race speed and how much it can bring.
class SpeedLever {
  const SpeedLever(this.name, this.basis, this.lowPercent, this.highPercent);
  final String name, basis;
  final double lowPercent, highPercent;
}

/// The distance between forecast and target time, split into levers.
class RaceGap {
  const RaceGap({
    required this.forecastSeconds,
    required this.targetSeconds,
    required this.levers,
    this.reference,
  });
  final int forecastSeconds, targetSeconds;

  /// (label, seconds), e.g. the typical third place of the age group.
  final (String, int)? reference;
  final List<SpeedLever> levers;

  /// Share of race time to save, as on the goal card ("14 % schneller").
  double get percent => (1 - targetSeconds / forecastSeconds) * 100;

  /// Same for a reference such as third place in the age group.
  double percentTo(int seconds) => (1 - seconds / forecastSeconds) * 100;
  double get low => levers.fold(0.0, (a, l) => a + l.lowPercent);
  double get high => levers.fold(0.0, (a, l) => a + l.highPercent);
}

class PerformanceProfile {
  PerformanceProfile(
    this.abilities,
    this.focus,
    this.planByPurpose, [
    this.tests = const [],
    this.gap,
  ]);
  final List<Ability> abilities;

  /// Forecast against target, split into realistic levers.
  final RaceGap? gap;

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
    double? vo2LastYear;
    for (var i = 0; i < 30 && vo2LastYear == null; i++) {
      for (final d in [day.addDays(-365 - i), day.addDays(-365 + i)]) {
        final v = garmin.read(d.key, 'vo2');
        if (vo2LastYear == null &&
            v is List &&
            v.isNotEmpty &&
            v.first is Map) {
          final g = (v.first as Map)['generic'];
          final x = g is Map
              ? g['vo2MaxPreciseValue'] ?? g['vo2MaxValue']
              : null;
          if (x is num) vo2LastYear = x.toDouble();
        }
      }
    }
    // Realistic within a season: back to last year's level, at least +3 %.
    // All of the gap from VO₂max alone would mean +10–20 % – not plausible.
    final vo2Target = vo2 == null
        ? null
        : [vo2 * 1.03, ?vo2LastYear].reduce((a, b) => a > b ? a : b);
    String de(double v) => v.toStringAsFixed(1).replaceAll('.', ',');

    // Base volume and long endurance from the coach's own state.
    final base = today.state.aerobic.lowIntensityDurationSeconds28d / 3600;
    final longSki = today.state.durability.longSessionExposureHours28d;
    String hours(double h) => '${h.toStringAsFixed(1).replaceAll('.', ',')} h';
    final exposure = today.state.skiExposure;
    final snowHours = [
      for (final m in XcModality.values)
        if (m.isSkiing && !m.isErcolina)
          exposure.exposureOf(m).durationHours28d,
    ].fold(0.0, (a, h) => a + h);
    final skatingHours = [
      XcModality.skiSkating,
      XcModality.rollerSkiSkating,
    ].fold(0.0, (a, m) => a + exposure.exposureOf(m).durationHours28d);
    final plannedSki = plan
        .where(
          (d) =>
              !d.isRest &&
              (d.modality?.startsWith('Langlauf') == true ||
                  d.modality?.startsWith('Skiroller') == true),
        )
        .fold(0, (a, d) => a + d.minutes);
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
        target: vo2Target == null
            ? 'ohne Garmin-Wert offen'
            : '≥ ${de(vo2Target)}${vo2LastYear != null && vo2LastYear >= vo2! * 1.03 ? ' (Vorjahr)' : ' (+3 %)'}',
        status: vo2Target == null
            ? AbilityStatus.unknown
            : (vo2! >= vo2Target - .05
                  ? AbilityStatus.onTrack
                  : AbilityStatus.gap),
        trend: vo2LastYear == null || vo2 == null
            ? null
            : 'Vorjahr ${de(vo2LastYear)} (${vo2 >= vo2LastYear ? '+' : '−'}${((vo2 / vo2LastYear - 1).abs() * 100).round()} %)',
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
        name: 'Skitechnik',
        meaning: 'Bewegungsökonomie auf Ski – wie viel Tempo pro Watt',
        now: '${hours(snowHours)} Schnee/Skiroller / 28 Tage',
        source: snowHours == 0
            ? 'keine Skieinheit; Ercolina trainiert Kraft, nicht die Technik'
            : 'davon Skating ${hours(skatingHours)}',
        target: '≥ 6 h / 28 Tage, mehrheitlich Skating',
        status: snowHours >= 6 ? AbilityStatus.onTrack : AbilityStatus.gap,
        trainedBy: plannedSki == 0
            ? 'im 14-Tage-Plan keine Skieinheit'
            : 'im Plan: ${formatMinutes(plannedSki)} auf Ski',
      ),
      Ability(
        name: 'Langzeitausdauer',
        meaning: 'auf Ski lange Leistung halten, wenn du müde bist',
        now: '${hours(longSki)} in Skieinheiten ≥ 90 min / 28 Tage',
        source:
            'wie im Coach'
            '${longest == 0 ? '' : '; längste Einheit insgesamt ${formatMinutes(longest ~/ 60)}'}',
        target: '≥ 4 h / 28 Tage, eine Einheit ≥ 2:30 bis Mitte Jänner',
        status: longSki >= 4 ? AbilityStatus.onTrack : AbilityStatus.gap,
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
        target: 'Skating-Stufentest mit Laktat',
        status: testAge != null && testAge >= 1
            ? AbilityStatus.gap
            : AbilityStatus.unknown,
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
    // Rules of thumb, not measurements: what each lever can bring until
    // the race, depending on where the athlete stands now.
    final mainGoal = TrainingGoal.primary(
      store.goals
          .goalsOf(athlete)
          .where((g) => g.day == null || !g.day!.isBefore(day)),
      day,
    );
    final thirds = [for (final y in steiralaufResults) y.ageGroup3rd]..sort();
    final topThree =
        mainGoal != null &&
            mainGoal.name.toLowerCase().contains('steiralauf') &&
            mainGoal.distanceKm == 50
        ? thirds[thirds.length ~/ 2]
        : null;
    final vo2Gain = vo2 == null || vo2Target == null
        ? 0.0
        : (1 - vo2 / vo2Target) * 100;
    final gap = estimate == null || goalSeconds == null
        ? null
        : RaceGap(
            forecastSeconds: estimate.seconds,
            targetSeconds: goalSeconds,
            levers: [
              SpeedLever(
                'VO₂max',
                vo2 == null
                    ? 'kein Garmin-Wert'
                    : '${de(vo2)} → ${de(vo2Target!)}; Zeit ∝ 1/VO₂max',
                vo2Gain * .6,
                vo2Gain,
              ),
              SpeedLever(
                'Skitechnik und Skikilometer',
                snowHours < 6
                    ? 'Saisonbeginn mit ${hours(snowHours)} auf Ski – viel Luft'
                    : 'schon ${hours(snowHours)} auf Ski – weniger Luft',
                snowHours < 6 ? 3 : 1,
                snowHours < 6 ? 5 : 2,
              ),
              SpeedLever(
                'Schwelle und Ausdauer im letzten Renndrittel',
                longSki < 4
                    ? 'noch keine langen Skieinheiten'
                    : 'lange Skieinheiten vorhanden',
                longSki < 4 ? 2 : 1,
                longSki < 4 ? 3 : 2,
              ),
            ],
            reference: topThree == null
                ? null
                : ('Platz 3 AK (Median 2015–2026)', topThree),
          );
    return PerformanceProfile(
      abilities,
      [for (final n in needs) '${n.type.label} (${n.priority.label})'],
      byPurpose,
      [for (final n in today.needs.informationNeeds) n.type.label],
      gap,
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
          'VO₂max-Soll: Vorjahreswert, mindestens +3 % – realistisch für eine Saison. Den ganzen Rückstand nur über die VO₂max '
          'aufzuholen hieße +10–20 %, das ist nicht plausibel. Hebel-Prozente sind Faustregeln, keine Messungen; Schnee und Wachs am Renntag sind offen. Grundlage ≥ 12 h/28 Tage ist die Coach-Schwelle für eine solide Basis; '
          'Langzeitausdauer wie der Coach: ≥ 4 h in Skieinheiten ab 90 min in 28 Tagen; Skitechnik: ≥ 6 h auf Schnee oder Skiroller. Prozente = eingesparte Rennzeit. Ercolina-Werte sind Zyklusleistung (Arbeit ÷ Zeit). '
          'Für Schnelligkeit und anaerobe Kapazität gibt es keinen Zielwert aus Daten – ein Ercolina-Test 6 × 10 s und 3 min maximal liefert die Ausgangslage.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (profile.gap case final g?) _GapBlock(gap: g),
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

/// Forecast against target and what each lever can realistically bring.
class _GapBlock extends StatelessWidget {
  const _GapBlock({required this.gap});
  final RaceGap gap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    String pct(double v) => v.toStringAsFixed(0);
    final need = gap.percent;
    final minutes = ((gap.forecastSeconds - gap.targetSeconds) / 60).round();
    final (verdict, tone) = need <= 0
        ? ('Prognose liegt schon im Ziel.', c.ok)
        : need <= gap.low
        ? ('Mit diesen Hebeln realistisch erreichbar.', c.ok)
        : need <= gap.high
        ? ('Erreichbar, wenn alle Hebel greifen.', c.warn)
        : (
            'Mehr als die Hebel realistisch hergeben – das Ziel braucht zusätzlich gute Bedingungen.',
            c.alert,
          );
    final scale = [need, gap.high, 1.0].reduce((a, b) => a > b ? a : b);
    return Container(
      margin: const EdgeInsets.only(bottom: Gap.m),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: c.surfaceMuted,
        borderRadius: BorderRadius.circular(Radii.chip),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: need <= 0
                      ? 'Kein Rückstand'
                      : '${pct(need)} % schneller zum Ziel',
                  style: XcType.figure(c, size: 24),
                ),
                TextSpan(
                  text: need <= 0
                      ? ''
                      : '  Prognose ${RaceEstimate.clock(gap.forecastSeconds)} → Ziel ${RaceEstimate.clock(gap.targetSeconds)} ($minutes min)',
                  style: XcType.small(c),
                ),
              ],
            ),
          ),
          if (gap.reference case (final label, final seconds)) ...[
            const SizedBox(height: 2),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Für $label ${RaceEstimate.clock(seconds)}: ',
                    style: XcType.small(c),
                  ),
                  TextSpan(
                    text: '${pct(gap.percentTo(seconds))} %',
                    style: XcType.number(
                      c,
                      color: gap.percentTo(seconds) <= gap.low
                          ? c.ok
                          : gap.percentTo(seconds) <= gap.high
                          ? c.warn
                          : c.alert,
                    ),
                  ),
                  TextSpan(
                    text: gap.percentTo(seconds) <= gap.low
                        ? ' – mit den Hebeln realistisch'
                        : gap.percentTo(seconds) <= gap.high
                        ? ' – wenn alle Hebel greifen'
                        : ' – mehr als die Hebel hergeben',
                    style: XcType.small(c),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: Gap.s),
          for (final l in gap.levers)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.name, style: XcType.number(c)),
                        Text(
                          l.basis,
                          style: XcType.small(c).copyWith(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Gap.s),
                  Expanded(
                    flex: 4,
                    child: LayoutBuilder(
                      builder: (context, box) => Stack(
                        children: [
                          Container(
                            height: 10,
                            decoration: BoxDecoration(
                              color: c.line,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                          Positioned(
                            left: box.maxWidth * l.lowPercent / scale,
                            width:
                                box.maxWidth *
                                ((l.highPercent - l.lowPercent) / scale).clamp(
                                  .02,
                                  1,
                                ),
                            child: Container(
                              height: 10,
                              decoration: BoxDecoration(
                                color: c.accent.withValues(alpha: .45),
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            width: box.maxWidth * l.lowPercent / scale,
                            child: Container(
                              height: 10,
                              decoration: BoxDecoration(
                                color: c.accent,
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      '${pct(l.lowPercent)}–${pct(l.highPercent)} %',
                      textAlign: TextAlign.right,
                      style: XcType.number(c),
                    ),
                  ),
                ],
              ),
            ),
          Divider(height: Gap.m, color: c.line),
          Row(
            children: [
              Expanded(
                child: Text(verdict, style: XcType.number(c, color: tone)),
              ),
              Text(
                'zusammen ${pct(gap.low)}–${pct(gap.high)} %',
                style: XcType.number(c),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
