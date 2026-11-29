import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'health_trend.dart';
import 'race_estimate.dart';
import 'steiralauf_results.dart';
import 'xc_design.dart';

/// Personal normal range: mean ± one standard deviation of earlier values.
({double mean, double low, double high})? normalRange(Iterable<double?> v) {
  final x = v.nonNulls.toList();
  if (x.length < 14) return null;
  final mean = x.reduce((a, b) => a + b) / x.length;
  final sd = math.sqrt(
    x.map((e) => (e - mean) * (e - mean)).reduce((a, b) => a + b) / x.length,
  );
  return (mean: mean, low: mean - sd, high: mean + sd);
}

String _clock(double hours) {
  final s = (hours * 3600).round();
  return '${s ~/ 3600}:${(s % 3600 ~/ 60).toString().padLeft(2, '0')}';
}

/// The most important figures at a glance, each with its meaning.
class KeyFigures extends StatelessWidget {
  const KeyFigures({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
    required this.today,
    required this.estimate,
    required this.columns,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;
  final CanonicalToday today;
  final RaceEstimate? estimate;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final garmin = GarminArchive(store, athlete);
    // Last value (today or yesterday) against the 60 days before.
    (double?, ({double mean, double low, double high})?) recovery(
      HealthMeasure m,
    ) {
      final v = m.series(garmin, day, days: 62);
      final last = v[61] ?? v[60];
      return (last, normalRange(v.take(60)));
    }

    final (hrv, hrvRange) = recovery(HealthMeasure.hrv);
    final (pulse, pulseRange) = recovery(HealthMeasure.pulse);
    final (sleep, sleepRange) = recovery(HealthMeasure.sleep);

    final load = today.state.trainingLoad.banisterTrimpSeries?.states ?? [];
    final fitness = load.isEmpty ? null : load.last.chronicLoad.toDouble();
    final fitnessBefore = load.length > 28
        ? load[load.length - 29].chronicLoad.toDouble()
        : null;

    final monday = day.weekStart;
    final done =
        trainingSessions(
          store.storage.loadNormalizedSessions(
            athlete,
            fromUtcUs: DateTime(
              monday.year,
              monday.month,
              monday.day,
            ).microsecondsSinceEpoch,
            toUtcUs: DateTime(
              day.year,
              day.month,
              day.day + 1,
            ).microsecondsSinceEpoch,
            limit: null,
          ),
        ).fold(0, (a, s) => a + s.movingTimeSeconds) /
        3600;
    var planned = 0.0;
    for (var i = 0; i < 7; i++) {
      final p = store.plan.validOn(athlete, monday.addDays(i));
      if (p != null && !p.isRest) planned += p.minutes / 60;
    }

    final tiles = <Widget>[
      if (estimate case final e?)
        _Tile(
          label: 'Prognose Rennen',
          value: RaceEstimate.clock(e.seconds).substring(0, 4),
          unit: 'h',
          note: e.gapSeconds == null
              ? 'aus deiner Form'
              : e.gapSeconds! <= 0
              ? 'Ziel ${RaceEstimate.clock(e.targetSeconds!).substring(0, 4)} erreichbar'
              : 'Ziel ${RaceEstimate.clock(e.targetSeconds!).substring(0, 4)} · ${(e.gapSeconds! / 60).round()} min fehlen',
          tone: e.gapSeconds == null
              ? null
              : e.gapSeconds! <= 0
              ? c.ok
              : (e.gapPercent! <= 4 ? c.warn : c.alert),
        ),
      _Tile(
        label: 'Fitness',
        value: fitness == null ? '—' : deNumber(fitness),
        unit: 'TRIMP',
        note: fitness == null || fitnessBefore == null || fitnessBefore == 0
            ? 'chronische Last (42 Tage)'
            : '42-Tage-Last · vor 4 Wochen ${deNumber(fitnessBefore)} '
                  '(${fitness >= fitnessBefore ? '+' : '−'}${deNumber((fitness / fitnessBefore - 1).abs() * 100)} %)',
        tone: fitness == null || fitnessBefore == null
            ? null
            : (fitness >= fitnessBefore * .97 ? c.ok : c.warn),
      ),
      _Tile(
        label: 'HRV letzte Nacht',
        value: hrv == null ? '—' : deNumber(hrv),
        unit: 'ms',
        note: hrvRange == null
            ? 'noch kein Normalbereich'
            : 'normal ${deNumber(hrvRange.low)}–${deNumber(hrvRange.high)} ms',
        tone: hrv == null || hrvRange == null
            ? null
            : (hrv < hrvRange.low ? c.warn : c.ok),
      ),
      _Tile(
        label: 'Ruhepuls',
        value: pulse == null ? '—' : deNumber(pulse),
        unit: 'bpm',
        note: pulseRange == null
            ? 'noch kein Normalbereich'
            : 'normal ${deNumber(pulseRange.low)}–${deNumber(pulseRange.high)} bpm',
        tone: pulse == null || pulseRange == null
            ? null
            : (pulse > pulseRange.high ? c.warn : c.ok),
      ),
      _Tile(
        label: 'Schlaf',
        value: sleep == null ? '—' : deNumber(sleep / 3600, 1),
        unit: 'h',
        note: sleepRange == null
            ? 'letzte Nacht'
            : 'letzte Nacht · Ø ${deNumber(sleepRange.mean / 3600, 1)} h',
        tone: sleep == null || sleepRange == null
            ? null
            : (sleep < sleepRange.low ? c.warn : c.ok),
      ),
      _Tile(
        label: 'Diese Woche',
        value: deNumber(done, 1),
        unit: 'h',
        note: 'von ${deNumber(planned, 1)} h geplant',
        progress: planned > 0 ? (done / planned).clamp(0, 1).toDouble() : null,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        const gap = Gap.s + 2;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        // Rows of equal height, so the tiles line up as one instrument panel.
        return Column(
          children: [
            for (var i = 0; i < tiles.length; i += columns) ...[
              if (i > 0) const SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + columns; j++) ...[
                      if (j > i) const SizedBox(width: gap),
                      SizedBox(
                        width: width,
                        child: j < tiles.length ? tiles[j] : null,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.value,
    required this.unit,
    required this.note,
    this.tone,
    this.progress,
  });
  final String label, value, unit, note;
  final Color? tone;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final accent = tone ?? c.line;
    return Semantics(
      label: '$label: $value $unit, $note',
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: xcSurface(c, radius: Radii.card - 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label.toUpperCase(),
                    style: XcType.label(c),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: value,
                    style: XcType.figure(c, size: 26, color: c.ink),
                  ),
                  TextSpan(text: ' $unit', style: XcType.small(c)),
                ],
              ),
            ),
            const SizedBox(height: 2),
            if (progress != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  color: c.accent,
                  backgroundColor: c.surfaceMuted,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Text(
              note,
              style: XcType.small(c).copyWith(
                fontSize: 12,
                color: tone ?? c.muted,
                fontWeight: tone == null ? null : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The forecast over the last 12 months against the target and the usual
/// 3rd place of the age group.
class GoalPathCard extends StatelessWidget {
  const GoalPathCard({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
    required this.distanceKm,
    required this.targetSeconds,
    required this.steiralauf,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;
  final double distanceKm;
  final int? targetSeconds;
  final bool steiralauf;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final to = DateTime(day.year, day.month, day.day, 23);
    final points = RaceEstimate.timeline(
      store,
      athlete,
      distanceKm: distanceKm,
      from: to.subtract(const Duration(days: 364)),
      to: to,
      targetSeconds: targetSeconds,
    );
    final thirds = [for (final y in steiralaufResults) y.ageGroup3rd]..sort();
    final q1 = thirds[thirds.length ~/ 4] / 3600;
    final q3 = thirds[thirds.length * 3 ~/ 4] / 3600;
    final latest = points.lastOrNull?.$2;
    final first = points.where((p) => p.$2 != null).firstOrNull;
    return XcCard(
      title: 'Weg zum Ziel',
      period: '12 Monate · Prognose ${deNumber(distanceKm)} km, wöchentlich',
      figure: latest == null ? null : _clock(latest.seconds / 3600),
      figureUnit: latest == null ? null : 'h heute',
      icon: Icons.flag_outlined,
      source:
          'Tiefer ist schneller. Prognose = beste rennähnliche Skieinheit, nach Riegel hochgerechnet und mit Garmins VO₂max fortgeschrieben'
          '${first?.$2 == null || latest == null ? '' : '; seit ${first!.$1.day}.${first.$1.month}. ${latest.seconds <= first.$2!.seconds ? 'schneller' : 'langsamer'} um ${((latest.seconds - first.$2!.seconds).abs() / 60).round()} min'}.'
          '${steiralauf ? ' Band: Platz 3 der AK (mittlere Hälfte 2015–2026).' : ''}',
      child: points.every((p) => p.$2 == null)
          ? const DataState(
              'Noch keine rennähnliche Skieinheit für eine Prognose.',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                XcLineChart(
                  height: 170,
                  unit: 'h',
                  format: _clock,
                  tickSteps: const [
                    1 / 60,
                    2 / 60,
                    5 / 60,
                    10 / 60,
                    15 / 60,
                    30 / 60,
                    1,
                  ],
                  area: true,
                  band: steiralauf ? (q1, q3, c.ok, 'Platz 3 AK') : null,
                  series: [
                    (
                      'Prognose',
                      c.accent,
                      [
                        for (final (d, e) in points)
                          (x: d, y: e == null ? null : e.seconds / 3600),
                      ],
                      false,
                    ),
                    if (targetSeconds case final t?)
                      (
                        'Ziel',
                        c.alert,
                        [for (final (d, _) in points) (x: d, y: t / 3600)],
                        true,
                      ),
                  ],
                ),
                const SizedBox(height: Gap.s),
                Legend([
                  (c.accent, 'Prognose', false),
                  if (targetSeconds != null) (c.alert, 'Zielzeit', true),
                  if (steiralauf) (c.ok, 'Platz 3 AK (typisch)', false),
                ]),
              ],
            ),
    );
  }
}

/// Accumulated training per season (1 May – 30 April) since 2019/20.
class SeasonCard extends StatelessWidget {
  const SeasonCard({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
    required this.onDetails,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final current = day.month >= 5 ? day.year : day.year - 1;
    const first = 2019;
    final sessions = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: DateTime(first, 5).microsecondsSinceEpoch,
        toUtcUs: DateTime(
          day.year,
          day.month,
          day.day + 1,
        ).microsecondsSinceEpoch,
        limit: null,
      ),
    );
    final start = DateTime(current, 5);
    final todayWeek =
        DateTime(day.year, day.month, day.day).difference(start).inDays ~/ 7;
    List<double?> cumulative(int season) {
      final s0 = DateTime(season, 5);
      final weekly = List.filled(53, 0.0);
      for (final s in sessions) {
        final w = s.startedAtLocal.difference(s0).inDays ~/ 7;
        if (w >= 0 && w < 53) weekly[w] += s.movingTimeSeconds / 3600;
      }
      var sum = 0.0;
      return [
        for (var i = 0; i < 53; i++)
          if (season == current && i > todayWeek) null else sum += weekly[i],
      ];
    }

    final seasons = [for (var y = first; y <= current; y++) y];
    final values = {for (final y in seasons) y: cumulative(y)};
    final now = values[current]![todayWeek.clamp(0, 52)] ?? 0;
    final lastYear = values[current - 1]?[todayWeek.clamp(0, 52)];
    String name(int y) => '$y/${(y + 1) % 100}';
    Color color(int y) => y == current
        ? c.accent
        : y == current - 1
        ? c.power
        : Color.lerp(
            c.line,
            c.muted,
            (y - first) / math.max(1, current - first),
          )!;
    return XcCard(
      title: 'Saisonvergleich',
      period: 'Stunden kumuliert ab 1. Mai · Garmin und Ercolina',
      figure: deNumber(now),
      figureUnit: 'h bisher',
      icon: Icons.stacked_line_chart,
      onDetails: onDetails,
      detailsLabel: 'Tagebuch',
      source: lastYear == null
          ? 'Jede Linie ist eine Saison; die dicke grüne ist die laufende.'
          : 'Zum gleichen Zeitpunkt der Vorsaison: ${deNumber(lastYear)} h '
                '(${now >= lastYear ? '+' : '−'}${deNumber((now - lastYear).abs())} h). '
                'Jede Linie ist eine Saison; grün die laufende, blau die letzte.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XcLineChart(
            height: 170,
            unit: 'h',
            zeroBased: true,
            monthAxis: true,
            series: [
              (
                name(current),
                color(current),
                [
                  for (final (i, v) in values[current]!.indexed)
                    (x: start.add(Duration(days: 7 * i)), y: v),
                ],
                false,
              ),
              for (final y in seasons.reversed.skip(1))
                (
                  name(y),
                  color(y),
                  [
                    for (final (i, v) in values[y]!.indexed)
                      (x: start.add(Duration(days: 7 * i)), y: v),
                  ],
                  y != current - 1,
                ),
            ],
          ),
          const SizedBox(height: Gap.s),
          Legend([
            for (final y in seasons.reversed)
              (color(y), name(y), y < current - 1),
          ]),
        ],
      ),
    );
  }
}
