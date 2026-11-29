/// Where the athlete stands per ability, where the goal requires them to be,
/// and which part of the current plan trains it.
library;

import 'dart:math' as math;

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
    this.ratio,
  });
  final String name, meaning, now, source, target;
  final AbilityStatus status;

  /// «+6 % in 4 Wochen» etc.
  final String? trend;

  /// Ist ÷ Soll where both are numbers (1 = reached).
  final double? ratio;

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
  const SpeedLever(
    this.name,
    this.basis,
    this.lowPercent,
    this.highPercent, {
    this.why = '',
    this.how = '',
  });
  final String name, basis;
  final double lowPercent, highPercent;

  /// Why it makes you faster, and what the training does for it.
  final String why, how;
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
    // Targets from the weekly budget (XC-UMFANG-1): 28 days = 4 weeks.
    // Polarised: about three quarters easy; in the ski season half of the
    // volume on snow or roller skis; a quarter in sessions of 90 min or more.
    final budget = int.tryParse(
      store.platform.appState('xc.budget.$athlete.weeklyMinutes') ?? '',
    );
    final volume = budget == null ? 16.0 : budget * 4 / 60;
    final baseTarget = (volume * .75).roundToDouble();
    final skiTarget = (volume * .5).roundToDouble();
    final longTarget = (volume * .25).roundToDouble();
    String h0(double v) => '${v.round()} h';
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

    final total28 = sessions.fold(0, (a, s) => a + s.movingTimeSeconds) / 3600;
    final abilities = <Ability>[
      Ability(
        name: 'Umfang',
        meaning: 'gesamte Trainingszeit – die Basis für alles andere',
        now: '${hours(total28)} / 28 Tage',
        source: 'alle Einheiten (Garmin, Ercolina)',
        target: budget == null
            ? 'Wochenbudget festlegen'
            : '≥ ${h0(volume * .9)} / 28 Tage (Budget ${formatMinutes(budget)} pro Woche)',
        ratio: budget == null ? null : total28 / volume,
        status: budget == null
            ? AbilityStatus.unknown
            : total28 >= volume * .9
            ? AbilityStatus.onTrack
            : AbilityStatus.gap,
        trainedBy: () {
          final m = plan.fold(0, (a, d) => a + (d.isRest ? 0 : d.minutes));
          return 'im Plan: ${formatMinutes(m)} in 14 Tagen';
        }(),
      ),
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
        ratio: vo2 == null || vo2Target == null ? null : vo2 / vo2Target,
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
        target:
            '≥ ${h0(baseTarget)} / 28 Tage (¾ von ${h0(volume)}${budget == null ? '' : ' Budget'})',
        ratio: base / baseTarget,
        status: base >= baseTarget ? AbilityStatus.onTrack : AbilityStatus.gap,
        trainedBy: trained(const ['Aerobe Grundlage']),
      ),
      Ability(
        name: 'Skitechnik',
        meaning: 'Bewegungsökonomie auf Ski – wie viel Tempo pro Watt',
        now: '${hours(snowHours)} Schnee/Skiroller / 28 Tage',
        source: snowHours == 0
            ? 'keine Skieinheit; Ercolina trainiert Kraft, nicht die Technik'
            : 'davon Skating ${hours(skatingHours)}',
        target:
            '≥ ${h0(skiTarget)} / 28 Tage ab Schneelage, mehrheitlich Skating',
        ratio: snowHours / skiTarget,
        status: snowHours >= skiTarget
            ? AbilityStatus.onTrack
            : AbilityStatus.gap,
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
        target:
            '≥ ${h0(longTarget)} / 28 Tage; jede Woche ≥ 2 h, ab Jänner ≥ 2:30',
        ratio: longSki / longTarget,
        status: longSki >= longTarget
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
                why:
                    'Mehr Sauerstoff pro Minute – jedes Tempo kostet dich relativ weniger.',
                how: 'VO₂max-Intervalle 1× pro Woche, dazu viel Grundlage.',
              ),
              SpeedLever(
                'Skitechnik und Skikilometer',
                snowHours < skiTarget / 2
                    ? 'Saisonbeginn mit ${hours(snowHours)} auf Ski – viel Luft'
                    : 'schon ${hours(snowHours)} auf Ski – weniger Luft',
                snowHours < skiTarget / 2 ? 3 : 1,
                snowHours < skiTarget / 2 ? 5 : 2,
                why:
                    'Sauberes Skaten braucht weniger Energie pro Kilometer – gleiche Leistung, mehr Tempo.',
                how:
                    'Sobald Schnee liegt: viele Skikilometer, Technik-Schwerpunkte, mehrheitlich Skating.',
              ),
              SpeedLever(
                'Schwelle und Ausdauer im letzten Renndrittel',
                longSki < longTarget / 2
                    ? 'noch keine langen Skieinheiten'
                    : 'lange Skieinheiten vorhanden',
                longSki < longTarget / 2 ? 2 : 1,
                longSki < longTarget / 2 ? 3 : 2,
                why:
                    'Höheres Tempo lange halten und am Schluss nicht einbrechen – bei 50 km zählen die letzten 15.',
                how:
                    'Schwellenintervalle auf Ski und lange Einheiten bis 2:30 h.',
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
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 1250
            ? 4
            : box.maxWidth >= 900
            ? 3
            : (box.maxWidth >= 620 ? 2 : 1);
        final tiles = [for (final a in profile.abilities) _AbilityTile(a)];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (profile.gap case final g?)
              _GapHero(gap: g, narrow: box.maxWidth < 620)
            else
              const DataState(
                'Für den Weg zum Ziel fehlt noch eine Rennprognose (rennähnliche Skieinheit).',
              ),
            const SizedBox(height: Gap.l),
            Wrap(
              spacing: Gap.m,
              runSpacing: Gap.xs,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Fähigkeiten: Ist und Soll',
                        style: XcType.section(c),
                      ),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: const XcInfo(
                          'Der Balken zeigt, wie viel vom Soll du heute erreichst. Lücke = unter dem Soll, '
                          'erreicht = Soll geschafft, offen = ohne Test oder Zielwert nicht beurteilbar. '
                          'Unten in jeder Karte steht, was dein 14-Tage-Plan dafür tut.\n\n'
                          'Sollwerte aus deinem Wochenbudget (28 Tage = 4 Wochen): Grundlage ¾ davon, Ski ab Schneelage die Hälfte, '
                          'Skieinheiten ab 90 min ein Viertel. VO₂max-Soll: Vorjahreswert, mindestens +3 %. '
                          'Ercolina-Werte sind Zyklusleistung (Arbeit ÷ Zeit) aus dem Training, keine Maximaltests.',
                        ),
                      ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: Gap.s,
                  runSpacing: Gap.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final (s, text) in [
                      (AbilityStatus.gap, 'Lücke'),
                      (AbilityStatus.onTrack, 'erreicht'),
                      (AbilityStatus.unknown, 'offen'),
                    ])
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _StatusDot(_tone(c, s)),
                          const SizedBox(width: 4),
                          Text(
                            text,
                            style: XcType.small(c).copyWith(fontSize: 12),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: Gap.s + 4),
            for (var i = 0; i < tiles.length; i += cols) ...[
              if (i > 0) const SizedBox(height: Gap.m),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + cols; j++) ...[
                      if (j > i) const SizedBox(width: Gap.m),
                      Expanded(
                        child: j < tiles.length
                            ? tiles[j]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            if (profile.focus.isNotEmpty || profile.tests.isNotEmpty) ...[
              const SizedBox(height: Gap.l),
              _ChipGroup(
                title: 'Schwerpunkte des Coaches',
                icon: Icons.track_changes,
                items: profile.focus,
                color: c.accent,
              ),
              if (profile.tests.isNotEmpty) ...[
                const SizedBox(height: Gap.m),
                _ChipGroup(
                  title: 'Fehlt für eine sichere Einschätzung',
                  icon: Icons.science_outlined,
                  items: profile.tests,
                  color: c.warn,
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}

Color _tone(XcColors c, AbilityStatus s) => switch (s) {
  AbilityStatus.onTrack => c.ok,
  AbilityStatus.gap => c.warn,
  AbilityStatus.unknown => c.muted,
};

class _StatusDot extends StatelessWidget {
  const _StatusDot(this.color);
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 9,
    height: 9,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

String _hm(int seconds) =>
    '${seconds ~/ 3600}:${(seconds % 3600 ~/ 60).toString().padLeft(2, '0')}';

/// The way from today's forecast to the target: race time as a track, each
/// lever as a segment, the reachable range, the age-group third and the
/// target as markers.
class _GapHero extends StatelessWidget {
  const _GapHero({required this.gap, required this.narrow});
  final RaceGap gap;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final f = gap.forecastSeconds;
    final colors = [c.heartRate, c.accent, c.lactate];
    final saves = [
      for (final l in gap.levers)
        ((f * l.lowPercent / 100).round(), (f * l.highPercent / 100).round()),
    ];
    final best = f - saves.fold<int>(0, (a, s) => a + s.$2);
    final worst = f - saves.fold<int>(0, (a, s) => a + s.$1);
    final need = gap.percent;
    final (verdict, tone) = need <= gap.low
        ? ('Zielzeit mit diesen Hebeln realistisch', c.ok)
        : need <= gap.high
        ? ('Zielzeit erreichbar, wenn alle Hebel greifen', c.warn)
        : ('Zielzeit braucht zusätzlich gute Bedingungen', c.alert);
    final onHero = c.onHero, muted = c.onHeroMuted;
    Widget stat(String label, String value, String note, [Color? color]) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: XcType.label(c).copyWith(color: muted, fontSize: 11),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: XcType.figure(c, color: color ?? onHero, size: 22),
            ),
            Text(note, style: XcType.small(c).copyWith(color: muted)),
          ],
        );
    final ref = gap.reference;
    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ERREICHBAR BIS ZUM RENNEN',
          style: XcType.label(c).copyWith(color: c.action),
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${_hm(best)} – ${_hm(worst)}',
                style: XcType.figure(c, color: onHero, size: 40),
              ),
              TextSpan(
                text: ' h',
                style: XcType.body(c).copyWith(color: muted),
              ),
            ],
          ),
        ),
        Text(
          'aus der Prognose ${RaceEstimate.clock(f)} h, wenn die Hebel greifen',
          style: XcType.small(c).copyWith(color: muted),
        ),
      ],
    );
    final stats = Wrap(
      spacing: Gap.l,
      runSpacing: Gap.s,
      children: [
        if (ref case (final label, final seconds))
          stat(
            label.replaceAll(' (Median 2015–2026)', ''),
            _hm(seconds),
            '−${deNumber(gap.percentTo(seconds))} % · Median 2015–2026',
            seconds >= best ? c.action : null,
          ),
        stat(
          'Dein Ziel',
          _hm(gap.targetSeconds),
          '−${deNumber(need)} % · ${((f - gap.targetSeconds) / 60).round()} min',
        ),
      ],
    );
    return XcHeroSurface(
      padding: EdgeInsets.all(narrow ? Gap.m : Gap.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (narrow) ...[
            headline,
            const SizedBox(height: Gap.m),
            stats,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: headline),
                const SizedBox(width: Gap.l),
                stats,
              ],
            ),
          const SizedBox(height: Gap.l),
          SizedBox(
            height: 96,
            child: CustomPaint(
              size: Size.infinite,
              painter: _TrackPainter(
                forecast: f,
                target: gap.targetSeconds,
                reference: ref,
                saves: saves,
                colors: colors,
                palette: c,
              ),
            ),
          ),
          const SizedBox(height: Gap.s),
          _TrackLegend(
            colors: colors,
            best: best,
            worst: worst,
            hasReference: ref != null,
          ),
          const SizedBox(height: Gap.m),
          Text(
            'DIE DREI HEBEL',
            style: XcType.label(c).copyWith(color: muted, fontSize: 11),
          ),
          const SizedBox(height: Gap.s),
          for (final (i, l) in gap.levers.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.s),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 3),
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: colors[i],
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: Gap.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                l.name,
                                style: XcType.number(c, color: onHero),
                              ),
                            ),
                            XcInfo(
                              [
                                if (l.why.isNotEmpty) l.why,
                                'Stand: ${l.basis}',
                                if (l.how.isNotEmpty) 'Training: ${l.how}',
                              ].join('\n'),
                              color: muted,
                              size: 16,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Gap.s),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '−${(saves[i].$1 / 60).round()} bis ${(saves[i].$2 / 60).round()} min',
                        style: XcType.number(c, color: onHero),
                      ),
                      Text(
                        '${deNumber(l.lowPercent)}–${deNumber(l.highPercent)} %',
                        style: XcType.small(c).copyWith(color: muted),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: Gap.xs),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Gap.m,
              vertical: Gap.s,
            ),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: .18),
              borderRadius: BorderRadius.circular(Radii.chip),
              border: Border.all(color: tone.withValues(alpha: .5)),
            ),
            child: Row(
              children: [
                Icon(
                  need <= gap.high ? Icons.flag_outlined : Icons.ac_unit,
                  size: 18,
                  color: onHero,
                ),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    '$verdict · zusammen ${deNumber(gap.low)}–${deNumber(gap.high)} % '
                    '(${(saves.fold(0, (a, s) => a + s.$1) / 60).round()}–${(saves.fold(0, (a, s) => a + s.$2) / 60).round()} min)',
                    style: XcType.number(c, color: onHero),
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

class _TrackPainter extends CustomPainter {
  _TrackPainter({
    required this.forecast,
    required this.target,
    required this.reference,
    required this.saves,
    required this.colors,
    required this.palette,
  });
  final int forecast, target;
  final (String, int)? reference;
  final List<(int, int)> saves;
  final List<Color> colors;
  final XcColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final c = palette;
    final best = forecast - saves.fold<int>(0, (a, s) => a + s.$2);
    final worst = forecast - saves.fold<int>(0, (a, s) => a + s.$1);
    final fastest = [best, target, ?reference?.$2].reduce(math.min);
    final lo = fastest - 120, hi = forecast + 90;
    double x(num t) => (hi - t) / (hi - lo) * size.width;
    const cy = 48.0, th = 16.0;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    void text(
      String s,
      double at,
      double top, {
      Color? color,
      bool bold = false,
      double sizePt = 12,
    }) {
      tp
        ..text = TextSpan(
          text: s,
          style: TextStyle(
            fontFamily: xcFont,
            fontSize: sizePt,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            color: color ?? c.onHeroMuted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        )
        ..layout();
      final left = (at - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(left, top));
    }

    // Time ticks every 5 minutes.
    final firstTick = (lo / 300).ceil() * 300;
    for (var t = firstTick; t <= hi; t += 300) {
      canvas.drawLine(
        Offset(x(t), cy + th / 2 + 4),
        Offset(x(t), cy + th / 2 + 8),
        Paint()..color = c.onHeroMuted.withValues(alpha: .5),
      );
      if ((t ~/ 300) % 2 == 0) {
        text(_hm(t), x(t), cy + th / 2 + 10, sizePt: 10.5);
      }
    }
    final track = RRect.fromRectAndRadius(
      Rect.fromLTRB(0, cy - th / 2, size.width, cy + th / 2),
      const Radius.circular(th / 2),
    );
    canvas.drawRRect(track, Paint()..color = c.onHero.withValues(alpha: .10));
    canvas.save();
    canvas.clipRRect(track);
    var cum = forecast;
    for (final (i, (low, _)) in saves.indexed) {
      canvas.drawRect(
        Rect.fromLTRB(x(cum), cy - th / 2, x(cum - low), cy + th / 2),
        Paint()..color = colors[i],
      );
      cum -= low;
    }
    // The extra if every lever reaches its upper end: striped.
    final range = Rect.fromLTRB(x(worst), cy - th / 2, x(best), cy + th / 2);
    canvas.drawRect(range, Paint()..color = c.onHero.withValues(alpha: .18));
    final stripe = Paint()
      ..color = c.onHero.withValues(alpha: .35)
      ..strokeWidth = 2;
    canvas.save();
    canvas.clipRect(range);
    for (var sx = range.left - th; sx < range.right + th; sx += 7) {
      canvas.drawLine(
        Offset(sx, cy + th / 2),
        Offset(sx + th, cy - th / 2),
        stripe,
      );
    }
    canvas.restore();
    canvas.restore();

    void marker(
      int t,
      String label,
      Color color, {
      required bool above,
      bool solid = true,
    }) {
      final mx = x(t);
      final pen = Paint()
        ..color = color
        ..strokeWidth = 2;
      final top = above ? 16.0 : cy - th / 2 - 4;
      final bottom = above ? cy + th / 2 + 4 : 82.0;
      if (solid) {
        canvas.drawLine(Offset(mx, top), Offset(mx, bottom), pen);
      } else {
        for (var y = top; y < bottom; y += 6) {
          canvas.drawLine(
            Offset(mx, y),
            Offset(mx, math.min(y + 3, bottom)),
            pen,
          );
        }
      }
      canvas.drawCircle(
        Offset(mx, above ? top : bottom),
        3.5,
        Paint()..color = color,
      );
      text(label, mx, above ? 0 : 84, color: color, bold: true, sizePt: 11.5);
    }

    marker(forecast, 'Prognose ${_hm(forecast)}', c.onHero, above: true);
    marker(target, 'Ziel ${_hm(target)}', c.action, above: true);
    if (reference case (_, final r)) {
      marker(r, 'Platz 3 AK ${_hm(r)}', c.onHero, above: false, solid: false);
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) => true;
}

class _AbilityTile extends StatelessWidget {
  const _AbilityTile(this.a);
  final Ability a;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final tone = _tone(c, a.status);
    final label = switch (a.status) {
      AbilityStatus.onTrack => 'erreicht',
      AbilityStatus.gap => 'Lücke',
      AbilityStatus.unknown => 'offen',
    };
    final inPlan = a.trainedBy.startsWith('im Plan');
    return Container(
      padding: const EdgeInsets.all(Gap.m),
      decoration: xcSurface(c, radius: Radii.card),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: Text(a.name, style: XcType.section(c))),
                    XcInfo(
                      [a.meaning, a.source, ?a.trend].join('\n'),
                      size: 16,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  label,
                  style: XcType.small(c).copyWith(
                    fontSize: 12,
                    color: tone,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),

          const SizedBox(height: Gap.s),
          Text(a.now.isEmpty ? '—' : a.now, style: XcType.figure(c, size: 21)),
          if (a.ratio case final r?) ...[
            const SizedBox(height: Gap.s),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Stack(
                children: [
                  Container(height: 8, color: c.line),
                  FractionallySizedBox(
                    widthFactor: r.clamp(0.0, 1.0),
                    child: Container(height: 8, color: tone),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  '${(r * 100).clamp(0, 999).round()} %',
                  style: XcType.small(c).copyWith(
                    fontSize: 12,
                    color: tone,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Flexible(
                  child: Text(
                    'Soll ${a.target}',
                    textAlign: TextAlign.right,
                    style: XcType.small(c).copyWith(fontSize: 12),
                  ),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 4),
            Text(
              'Soll: ${a.target}',
              style: XcType.small(c).copyWith(color: c.ink, fontSize: 12.5),
            ),
          ],
          const Spacer(),
          const SizedBox(height: Gap.s),
          Divider(height: 1, color: c.line),
          const SizedBox(height: Gap.s),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                inPlan ? Icons.event_available : Icons.event_busy_outlined,
                size: 15,
                color: inPlan ? c.accent : c.muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  a.trainedBy,
                  style: XcType.small(
                    c,
                  ).copyWith(fontSize: 12, color: inPlan ? c.ink : c.muted),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChipGroup extends StatelessWidget {
  const _ChipGroup({
    required this.title,
    required this.icon,
    required this.items,
    required this.color,
  });
  final String title;
  final IconData icon;
  final List<String> items;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Flexible(child: Text(title, style: XcType.label(c))),
          ],
        ),
        const SizedBox(height: Gap.xs),
        Wrap(
          spacing: Gap.s,
          runSpacing: Gap.s,
          children: [
            for (final item in items)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: .35)),
                ),
                child: Text(
                  item,
                  style: XcType.small(c).copyWith(color: c.ink, fontSize: 12.5),
                ),
              ),
          ],
        ),
      ],
    );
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

/// How to read the race-time track, right under it.
class _TrackLegend extends StatelessWidget {
  const _TrackLegend({
    required this.colors,
    required this.best,
    required this.worst,
    required this.hasReference,
  });
  final List<Color> colors;
  final int best, worst;
  final bool hasReference;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final muted = c.onHeroMuted;
    Widget item(Widget swatch, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        swatch,
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: XcType.small(c).copyWith(color: c.onHero, fontSize: 12.5),
          ),
        ),
      ],
    );
    return Padding(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: Gap.m,
            runSpacing: Gap.xs,
            children: [
              item(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final col in colors)
                      Container(width: 9, height: 12, color: col),
                  ],
                ),
                'sicher bis ${_hm(worst)}',
              ),
              item(
                const SizedBox(
                  width: 27,
                  height: 12,
                  child: CustomPaint(painter: _HatchPainter()),
                ),
                'mit allen Hebeln bis ${_hm(best)}',
              ),
              if (hasReference)
                item(
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CustomPaint(
                      painter: _MarkPainter(c.onHero, dashed: true),
                    ),
                  ),
                  'Platz 3 AK',
                ),
              item(
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CustomPaint(painter: _MarkPainter(c.action)),
                ),
                'Ziel',
              ),
              XcInfo(
                'Links steht deine Rennzeit, wenn heute Renntag wäre. Jeder Hebel schiebt sie nach rechts, also schneller. '
                'Farbig: was jeder Hebel mindestens bringt. Schraffiert: was zusätzlich drin ist, wenn alle Hebel voll greifen. '
                'Die Prozente je Hebel sind Faustregeln, keine Messungen; Schnee und Wachs am Renntag sind offen.',
                color: muted,
                size: 16,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HatchPainter extends CustomPainter {
  const _HatchPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final c = activePalette;
    final r = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(r, const Radius.circular(3)),
      Paint()..color = c.onHero.withValues(alpha: .18),
    );
    canvas.save();
    canvas.clipRect(r);
    final pen = Paint()
      ..color = c.onHero.withValues(alpha: .45)
      ..strokeWidth = 2;
    for (var x = -size.height; x < size.width + size.height; x += 7) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HatchPainter old) => false;
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color, {this.dashed = false});
  final Color color;
  final bool dashed;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2;
    final x = size.width / 2;
    if (dashed) {
      for (var y = 0.0; y < size.height; y += 5) {
        canvas.drawLine(Offset(x, y), Offset(x, y + 2.5), pen);
      }
    } else {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    }
    canvas.drawCircle(
      Offset(x, dashed ? size.height : 0),
      3,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}
