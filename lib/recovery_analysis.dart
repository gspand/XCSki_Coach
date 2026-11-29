// Erholung im Überblick: alle Garmin-Erholungswerte über einen wählbaren
// Zeitraum, gegen den persönlichen Normalbereich, mit Trend, Wochenwerten
// und dem Zusammenhang zwischen Training und Erholung.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'health_trend.dart';
import 'overview_insights.dart';
import 'xc_design.dart';

enum RecoveryRange {
  weeks4('4 Wochen', 28),
  weeks12('12 Wochen', 84),
  months6('6 Monate', 182),
  year('1 Jahr', 365);

  const RecoveryRange(this.label, this.days);
  final String label;
  final int days;
}

/// One measure over the range: daily values, its own 60-day normal range
/// before the range, and summary numbers.
class RecoveryMeasureStats {
  RecoveryMeasureStats(this.measure, this.values, this.baseline, this.scale);
  final HealthMeasure measure;

  /// Oldest first, null = no measurement.
  final List<double?> values;

  /// The 60 days up to yesterday – the personal reference, as on Heute.
  final List<double?> baseline;

  /// Divides stored values for display (seconds → hours).
  final double scale;

  Iterable<double> get _x => values.nonNulls;
  int get measured => _x.length;
  double? get mean =>
      measured == 0 ? null : _x.reduce((a, b) => a + b) / measured;

  /// Mean of the last 7 days with a value.
  double? get recent {
    final last = values.reversed.take(7).nonNulls.toList();
    return last.isEmpty ? null : last.reduce((a, b) => a + b) / last.length;
  }

  double? get latest => values.lastWhere((v) => v != null, orElse: () => null);

  ({double mean, double low, double high})? get normal => normalRange(baseline);

  /// Change of the last 7 days against the reference mean, in percent.
  double? get change {
    final r = recent, n = normal;
    if (r == null || n == null || n.mean == 0) return null;
    return (r / n.mean - 1) * 100;
  }

  /// Linear trend over the range, per 4 weeks, in display units.
  double? get trendPer4Weeks {
    final pts = [
      for (final (i, v) in values.indexed)
        if (v != null) (i.toDouble(), v / scale),
    ];
    if (pts.length < 10) return null;
    final mx = pts.fold(0.0, (a, p) => a + p.$1) / pts.length;
    final my = pts.fold(0.0, (a, p) => a + p.$2) / pts.length;
    var num = 0.0, den = 0.0;
    for (final (x, y) in pts) {
      num += (x - mx) * (y - my);
      den += (x - mx) * (x - mx);
    }
    return den == 0 ? null : num / den * 28;
  }

  /// Rolling 7-day mean (at least 3 values in the window).
  List<double?> get rolling => [
    for (var i = 0; i < values.length; i++)
      () {
        final w = values.sublist(math.max(0, i - 6), i + 1).nonNulls.toList();
        return w.length < 3 ? null : w.reduce((a, b) => a + b) / w.length;
      }(),
  ];
}

/// Recovery after training: next-morning values after easy, normal and
/// hard days.
class LoadResponse {
  LoadResponse(this.label, this.mornings, this.hrv, this.pulse);
  final String label;
  final int mornings;
  final double? hrv, pulse;
}

class RecoveryAnalysis {
  RecoveryAnalysis({
    required this.range,
    required this.end,
    required this.measures,
    required this.trainingMinutes,
    required this.responses,
    required this.status,
  });
  final RecoveryRange range;
  final CalendarDay end;
  final Map<HealthMeasure, RecoveryMeasureStats> measures;

  /// Training minutes per day, oldest first.
  final List<int> trainingMinutes;
  final List<LoadResponse> responses;
  final ObjectiveRecoveryContext? status;

  CalendarDay get start => end.addDays(1 - range.days);
  DateTime dateAt(int i) {
    final d = start.addDays(i);
    return DateTime(d.year, d.month, d.day);
  }

  static const shown = [
    HealthMeasure.hrv,
    HealthMeasure.pulse,
    HealthMeasure.sleep,
    HealthMeasure.sleepScore,
    HealthMeasure.deepSleep,
    HealthMeasure.remSleep,
    HealthMeasure.battery,
    HealthMeasure.stress,
    HealthMeasure.respiration,
  ];

  static double scaleOf(HealthMeasure m) =>
      m.format == HealthFormat.duration ? 3600 : 1;

  static RecoveryAnalysis of(
    CoachStore store,
    String athlete,
    CalendarDay end,
    RecoveryRange range,
  ) {
    final garmin = GarminArchive(store, athlete);
    final start = end.addDays(1 - range.days);
    final measures = {
      for (final m in shown)
        m: RecoveryMeasureStats(
          m,
          m.series(garmin, end, days: range.days),
          // Same reference as on Heute: the 60 days up to yesterday.
          m.series(garmin, end.addDays(-1), days: 60),
          scaleOf(m),
        ),
    };
    final sessions = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: DateTime(
          start.year,
          start.month,
          start.day,
        ).subtract(const Duration(days: 1)).microsecondsSinceEpoch,
        toUtcUs: DateTime(
          end.year,
          end.month,
          end.day + 1,
        ).microsecondsSinceEpoch,
        limit: null,
      ),
    );
    final minutes = List<int>.filled(range.days + 1, 0);
    for (final s in sessions) {
      final i = start
          .addDays(-1)
          .daysUntil(CalendarDay.ofLocal(s.startedAtLocal));
      if (i >= 0 && i < minutes.length) minutes[i] += s.movingTimeSeconds ~/ 60;
    }
    // Morning i follows training day i-1 (index shifted by the extra day).
    final groups = <String, List<int>>{
      'nach Ruhetag': [],
      'nach lockerem Tag (< 75 min)': [],
      'nach langem Tag (≥ 75 min)': [],
    };
    for (var i = 0; i < range.days; i++) {
      final before = minutes[i];
      final key = before == 0
          ? 'nach Ruhetag'
          : before < 75
          ? 'nach lockerem Tag (< 75 min)'
          : 'nach langem Tag (≥ 75 min)';
      groups[key]!.add(i);
    }
    double? avg(HealthMeasure m, List<int> days) {
      final v = [for (final i in days) measures[m]!.values[i]].nonNulls;
      return v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;
    }

    return RecoveryAnalysis(
      range: range,
      end: end,
      measures: measures,
      trainingMinutes: minutes.sublist(1),
      responses: [
        for (final MapEntry(key: label, value: days) in groups.entries)
          LoadResponse(
            label,
            days
                .where((i) => measures[HealthMeasure.hrv]!.values[i] != null)
                .length,
            avg(HealthMeasure.hrv, days),
            avg(HealthMeasure.pulse, days),
          ),
      ],
      status: store.today.of(athlete).objectiveRecovery,
    );
  }
}

class RecoveryAnalysisScreen extends StatefulWidget {
  const RecoveryAnalysisScreen({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.day,
    this.onConnect,
  });
  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final VoidCallback? onConnect;

  @override
  State<RecoveryAnalysisScreen> createState() => _RecoveryAnalysisScreenState();
}

class _RecoveryAnalysisScreenState extends State<RecoveryAnalysisScreen> {
  RecoveryRange range = RecoveryRange.weeks12;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = RecoveryAnalysis.of(
      widget.store,
      widget.athlete,
      widget.day,
      range,
    );
    return Scaffold(
      backgroundColor: c.page,
      appBar: AppBar(
        backgroundColor: c.page,
        title: Text('Erholung · ${widget.name.split(' ').first}'),
        actions: [
          if (widget.onConnect != null)
            TextButton.icon(
              onPressed: widget.onConnect,
              icon: const Icon(Icons.watch_outlined, size: 18),
              label: const Text('Garmin-Verbindung'),
            ),
          const SizedBox(width: Gap.s),
        ],
      ),
      body: RecoveryAnalysisView(
        analysis: a,
        onRange: (r) => setState(() => range = r),
      ),
    );
  }
}

class RecoveryAnalysisView extends StatelessWidget {
  const RecoveryAnalysisView({
    super.key,
    required this.analysis,
    required this.onRange,
  });
  final RecoveryAnalysis analysis;
  final ValueChanged<RecoveryRange> onRange;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    return LayoutBuilder(
      builder: (context, box) {
        final pad = box.maxWidth < 600 ? Gap.m : Gap.l;
        final inner = math.min(1320.0, box.maxWidth - 2 * pad);
        final cols = inner >= 1000 ? 3 : (inner >= 640 ? 2 : 1);
        Widget grid(List<Widget> cards, {int? columns}) {
          final n = columns ?? cols;
          return Column(
            children: [
              for (var i = 0; i < cards.length; i += n) ...[
                if (i > 0) const SizedBox(height: Gap.m),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var j = i; j < i + n; j++) ...[
                        if (j > i) const SizedBox(width: Gap.m),
                        Expanded(
                          child: j < cards.length
                              ? cards[j]
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
        }

        final m = a.measures;
        return ListView(
          padding: EdgeInsets.fromLTRB(pad, Gap.m, pad, Gap.xl),
          children: [
            Center(
              child: SizedBox(
                width: inner,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: Gap.m,
                      runSpacing: Gap.s,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Erholung im Überblick',
                          style: XcType.title(c).copyWith(fontSize: 30),
                        ),
                        SegmentedButton<RecoveryRange>(
                          showSelectedIcon: false,
                          segments: [
                            for (final r in RecoveryRange.values)
                              ButtonSegment(
                                value: r,
                                label: Text(
                                  inner < 520
                                      ? r.label
                                            .replaceAll(' Wochen', ' W')
                                            .replaceAll(' Monate', ' M')
                                            .replaceAll(' Jahr', ' J')
                                      : r.label,
                                ),
                              ),
                          ],
                          selected: {a.range},
                          onSelectionChanged: (v) => onRange(v.single),
                        ),
                      ],
                    ),
                    const SizedBox(height: Gap.xs),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '${_date(a.start)} – ${_date(a.end)} · Garmin',
                            style: XcType.small(c),
                          ),
                        ),
                        const XcInfo(
                          'Normalbereich = Mittel ± 1 Standardabweichung der 60 Tage bis gestern (wie auf Heute), '
                          'ab 14 Messungen. Fehlende Nächte bleiben Lücken.',
                          size: 16,
                        ),
                      ],
                    ),
                    const SizedBox(height: Gap.m),
                    _StatusHero(analysis: a),
                    const SizedBox(height: Gap.m),
                    grid([
                      for (final k in [
                        HealthMeasure.hrv,
                        HealthMeasure.pulse,
                        HealthMeasure.sleep,
                        HealthMeasure.sleepScore,
                        HealthMeasure.battery,
                        HealthMeasure.stress,
                      ])
                        _MeasureTile(stats: m[k]!),
                    ], columns: inner >= 1000 ? 6 : (inner >= 640 ? 3 : 2)),
                    const SizedBox(height: Gap.l),
                    Text('Verlauf', style: XcType.title(c)),
                    const SizedBox(height: Gap.s),
                    grid([
                      _TrendCard(analysis: a, measure: HealthMeasure.hrv),
                      _TrendCard(analysis: a, measure: HealthMeasure.pulse),
                    ], columns: inner >= 900 ? 2 : 1),
                    const SizedBox(height: Gap.m),
                    grid([
                      _SleepCard(analysis: a),
                      _TrendCard(analysis: a, measure: HealthMeasure.battery),
                    ], columns: inner >= 900 ? 2 : 1),
                    const SizedBox(height: Gap.m),
                    grid([
                      _TrendCard(analysis: a, measure: HealthMeasure.stress),
                      _TrendCard(
                        analysis: a,
                        measure: HealthMeasure.respiration,
                      ),
                    ], columns: inner >= 900 ? 2 : 1),
                    const SizedBox(height: Gap.l),
                    Text('Training und Erholung', style: XcType.title(c)),
                    const SizedBox(height: Gap.s),
                    grid([
                      _LoadRecoveryCard(analysis: a),
                      _ResponseCard(analysis: a),
                    ], columns: inner >= 900 ? 2 : 1),
                    const SizedBox(height: Gap.l),
                    _WeeksCard(analysis: a),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

String _date(CalendarDay d) => '${d.day}.${d.month}.${d.year}';

String _signed(double v, [int digits = 0]) =>
    '${v >= 0 ? '+' : '−'}${deNumber(v.abs(), digits)}';

/// Whether a higher value is the better direction (HRV) or the worse (pulse).
bool? _higherIsBetter(HealthMeasure m) => switch (m) {
  HealthMeasure.hrv ||
  HealthMeasure.sleep ||
  HealthMeasure.sleepScore ||
  HealthMeasure.deepSleep ||
  HealthMeasure.remSleep ||
  HealthMeasure.battery => true,
  HealthMeasure.pulse || HealthMeasure.stress => false,
  _ => null,
};

Color _toneOf(XcColors c, HealthMeasure m, double? change) {
  final good = _higherIsBetter(m);
  if (change == null || good == null || change.abs() < 3) return c.muted;
  return (change > 0) == good ? c.ok : c.warn;
}

class _StatusHero extends StatelessWidget {
  const _StatusHero({required this.analysis});
  final RecoveryAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final s = analysis.status;
    final status = s?.status ?? ObjectiveRecoveryStatus.unknown;
    final (title, tone) = switch (status) {
      ObjectiveRecoveryStatus.normal => ('Im Normalbereich', c.action),
      ObjectiveRecoveryStatus.strained => ('Erhöht belastet', c.warn),
      ObjectiveRecoveryStatus.severe => ('Deutlich belastet', c.alert),
      ObjectiveRecoveryStatus.unknown => ('Noch keine Basis', c.onHeroMuted),
    };
    final hrv = analysis.measures[HealthMeasure.hrv]!;
    final nights = hrv.measured;
    final text = switch (status) {
      ObjectiveRecoveryStatus.normal =>
        'HRV, Ruhepuls und Schlaf der letzten Nacht liegen in deinem persönlichen Bereich. Training wie geplant.',
      ObjectiveRecoveryStatus.strained =>
        'Ein Wert weicht deutlich ab. Der Coach nimmt heute Intensität heraus.',
      ObjectiveRecoveryStatus.severe =>
        'Mehrere Werte weichen deutlich ab. Der Coach plant aktive Erholung oder Ruhe.',
      ObjectiveRecoveryStatus.unknown =>
        'Für eine Einschätzung braucht der Coach mindestens 7 Nächte mit Werten.',
    };
    return XcHeroSurface(
      child: Wrap(
        spacing: Gap.xl,
        runSpacing: Gap.m,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ERHOLUNG HEUTE',
                  style: XcType.label(c).copyWith(color: c.action),
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  style: XcType.title(c).copyWith(color: tone, fontSize: 30),
                ),
                const SizedBox(height: 4),
                Text(
                  text,
                  style: XcType.small(c).copyWith(color: c.onHeroMuted),
                ),
              ],
            ),
          ),
          for (final sig in s?.signals ?? const <ObjectiveRecoverySignal>[])
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sig.label.toUpperCase(),
                  style: XcType.label(
                    c,
                  ).copyWith(color: c.onHeroMuted, fontSize: 10.5),
                ),
                const SizedBox(height: 2),
                Text(
                  sig.value,
                  style: XcType.figure(
                    c,
                    size: 24,
                    color: switch (sig.level) {
                      RecoverySignalLevel.normal => c.onHero,
                      RecoverySignalLevel.low => c.warn,
                      RecoverySignalLevel.veryLow => c.alert,
                    },
                  ),
                ),
                Text(
                  'Basis ${sig.baseline}',
                  style: XcType.small(c).copyWith(color: c.onHeroMuted),
                ),
              ],
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'DATENLAGE',
                style: XcType.label(
                  c,
                ).copyWith(color: c.onHeroMuted, fontSize: 10.5),
              ),
              const SizedBox(height: 2),
              Text(
                '$nights / ${analysis.range.days}',
                style: XcType.figure(c, size: 24, color: c.onHero),
              ),
              Text(
                'Nächte mit HRV',
                style: XcType.small(c).copyWith(color: c.onHeroMuted),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MeasureTile extends StatelessWidget {
  const _MeasureTile({required this.stats});
  final RecoveryMeasureStats stats;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final m = stats.measure;
    final change = stats.change;
    final tone = _toneOf(c, m, change);
    final n = stats.normal;
    return Container(
      padding: const EdgeInsets.all(Gap.m),
      decoration: xcSurface(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              XcIconBadge(m.icon, color: m.color, size: 26),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  m.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: XcType.label(c),
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.s),
          Text(m.show(stats.recent), style: XcType.figure(c, size: 22)),
          Text(
            'Ø letzte 7 Tage',
            style: XcType.small(c).copyWith(fontSize: 11.5),
          ),
          const Spacer(),
          const SizedBox(height: Gap.s),
          if (change != null)
            Text(
              '${_signed(change)} % zu normal',
              style: XcType.number(c, color: tone).copyWith(fontSize: 13),
            ),
          Text(
            n == null
                ? 'noch kein Normalbereich'
                : 'normal ${m.show(n.low)} – ${m.show(n.high)}',
            style: XcType.small(c).copyWith(fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.analysis, required this.measure});
  final RecoveryAnalysis analysis;
  final HealthMeasure measure;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final s = analysis.measures[measure]!;
    final scale = s.scale;
    final n = s.normal;
    final trend = s.trendPer4Weeks;
    final unit = scale == 3600 ? 'h' : measure.unit.trim();
    List<ChartPoint> pts(List<double?> v) => [
      for (final (i, y) in v.indexed)
        (x: analysis.dateAt(i), y: y == null ? null : y / scale),
    ];
    final good = _higherIsBetter(measure);
    final tone = trend == null || good == null || trend.abs() < 1e-9
        ? c.muted
        : (trend > 0) == good
        ? c.ok
        : c.warn;
    return XcCard(
      title: measure.label,
      icon: measure.icon,
      period:
          '${analysis.range.label} · Tageswerte und 7-Tage-Mittel · ${s.measured} von ${analysis.range.days} Tagen gemessen',
      figure: s.recent == null ? null : measure.show(s.recent),
      figureUnit: s.recent == null ? null : 'Ø 7 T',
      source: [
        if (trend != null)
          'Trend ${_signed(trend, scale == 3600 || measure.format == HealthFormat.decimal ? 1 : 0)} $unit je 4 Wochen',
        if (n != null)
          'Band = dein Normalbereich ${measure.show(n.low)} – ${measure.show(n.high)}',
      ].join(' · '),
      child: s.measured == 0
          ? const DataState('Keine Werte im Zeitraum.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (trend != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Gap.xs),
                    child: Text(
                      good == null
                          ? 'Trend ${_signed(trend, 1)} $unit / 4 Wochen'
                          : (trend > 0) == good
                          ? 'Entwickelt sich günstig'
                          : 'Entwickelt sich ungünstig',
                      style: XcType.number(c, color: tone),
                    ),
                  ),
                XcLineChart(
                  height: 150,
                  unit: unit,
                  digits:
                      scale == 3600 || measure.format == HealthFormat.decimal
                      ? 1
                      : 0,
                  band: n == null
                      ? null
                      : (n.low / scale, n.high / scale, c.ok, 'normal'),
                  series: [
                    (
                      'Tag',
                      measure.color.withValues(alpha: .45),
                      pts(s.values),
                      false,
                    ),
                    ('7-Tage-Mittel', measure.color, pts(s.rolling), false),
                  ],
                ),
                const SizedBox(height: Gap.xs),
                Legend([
                  (measure.color.withValues(alpha: .45), 'Tageswert', false),
                  (measure.color, '7-Tage-Mittel', false),
                  if (n != null)
                    (c.ok.withValues(alpha: .3), 'Normalbereich', false),
                ]),
              ],
            ),
    );
  }
}

class _SleepCard extends StatelessWidget {
  const _SleepCard({required this.analysis});
  final RecoveryAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final m = analysis.measures;
    final total = m[HealthMeasure.sleep]!;
    final deep = m[HealthMeasure.deepSleep]!;
    final rem = m[HealthMeasure.remSleep]!;
    final days = analysis.range.days;
    // Weekly bars: deep, REM, rest of sleep; Ø per night in hours.
    final groups = <(String, List<List<(double, Color, bool)>>)>[];
    for (var w = days % 7; w < days; w += 7) {
      double avg(RecoveryMeasureStats s) {
        final v = s.values.sublist(w, math.min(days, w + 7)).nonNulls;
        return v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length / 3600;
      }

      final t = avg(total), d = avg(deep), r = avg(rem);
      final date = analysis.dateAt(w);
      groups.add((
        '${date.day}.${date.month}.',
        [
          [
            (d, const Color(0xff2f3a7a), false),
            (r, const Color(0xff7b83cf), false),
            (math.max(0, t - d - r), const Color(0xffb8bde6), false),
          ],
        ],
      ));
    }
    final share = total.mean == null || deep.mean == null || total.mean == 0
        ? null
        : deep.mean! / total.mean! * 100;
    return XcCard(
      title: 'Schlaf und Schlafphasen',
      icon: Icons.bedtime_outlined,
      period: '${analysis.range.label} · Ø je Nacht und Woche',
      figure: total.mean == null ? null : HealthMeasure.sleep.show(total.mean),
      figureUnit: total.mean == null ? null : 'Ø',
      source:
          'Tiefschlaf ${share == null ? '—' : '${deNumber(share)} %'} der Schlafzeit'
          ' · REM ${HealthMeasure.remSleep.show(rem.mean)} · Schlafwert Ø ${HealthMeasure.sleepScore.show(m[HealthMeasure.sleepScore]!.mean)}',
      child: total.measured == 0
          ? const DataState('Keine Schlafwerte im Zeitraum.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                XcBarChart(
                  height: 170,
                  unit: 'h',
                  groups: groups,
                  segmentNames: const ['Tiefschlaf', 'REM', 'Leicht/übrig'],
                ),
                const SizedBox(height: Gap.xs),
                Legend([
                  (const Color(0xff2f3a7a), 'Tiefschlaf', false),
                  (const Color(0xff7b83cf), 'REM', false),
                  (const Color(0xffb8bde6), 'leicht', false),
                ]),
              ],
            ),
    );
  }
}

class _LoadRecoveryCard extends StatelessWidget {
  const _LoadRecoveryCard({required this.analysis});
  final RecoveryAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final hrv = analysis.measures[HealthMeasure.hrv]!;
    final days = analysis.range.days;
    final groups = <(String, List<List<(double, Color, bool)>>)>[];
    final hrvWeekly = <ChartPoint>[];
    for (var w = days % 7; w < days; w += 7) {
      final end = math.min(days, w + 7);
      final h =
          analysis.trainingMinutes.sublist(w, end).fold(0, (a, b) => a + b) /
          60;
      final date = analysis.dateAt(w);
      groups.add((
        '${date.day}.${date.month}.',
        [
          [(h, c.accent, false)],
        ],
      ));
      final v = hrv.values.sublist(w, end).nonNulls;
      hrvWeekly.add((
        x: date,
        y: v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length,
      ));
    }
    final n = hrv.normal;
    return XcCard(
      title: 'Trainingsumfang und HRV je Woche',
      icon: Icons.compare_arrows,
      period:
          '${analysis.range.label} · Stunden je Woche, darunter HRV-Wochenmittel',
      source:
          'Steigt der Umfang und die HRV bleibt im Normalbereich, verträgst du die Last. '
          'Fällt die HRV über mehrere Wochen unter das Band, braucht es Entlastung.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XcBarChart(
            height: 120,
            unit: 'h',
            groups: groups,
            barNames: const ['Training'],
          ),
          const SizedBox(height: Gap.s),
          XcLineChart(
            height: 100,
            unit: 'ms',
            band: n == null ? null : (n.low, n.high, c.ok, 'normal'),
            series: [('HRV Woche', HealthMeasure.hrv.color, hrvWeekly, false)],
          ),
        ],
      ),
    );
  }
}

class _ResponseCard extends StatelessWidget {
  const _ResponseCard({required this.analysis});
  final RecoveryAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final rows = analysis.responses;
    final base = rows.first;
    final maxHrv = rows.map((r) => r.hrv ?? 0).fold(0.0, math.max);
    return XcCard(
      title: 'Wie du Training verkraftest',
      icon: Icons.insights_outlined,
      period: '${analysis.range.label} · HRV und Ruhepuls am Morgen danach',
      source:
          'Gruppiert nach der Trainingszeit des Vortags. Ein deutlich tieferer HRV-Wert nach langen Tagen zeigt, '
          'wie stark dich Umfang belastet; ein Unterschied unter 3 % ist im Rahmen der normalen Schwankung.',
      child: Column(
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          r.label,
                          style: XcType.number(c).copyWith(fontSize: 14),
                        ),
                      ),
                      Text(
                        '${r.mornings} Morgen',
                        style: XcType.small(c).copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: Stack(
                            children: [
                              Container(height: 10, color: c.line),
                              FractionallySizedBox(
                                widthFactor: maxHrv == 0
                                    ? 0
                                    : ((r.hrv ?? 0) / maxHrv).clamp(0.0, 1.0),
                                child: Container(
                                  height: 10,
                                  color: HealthMeasure.hrv.color,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: Gap.s),
                      SizedBox(
                        width: 230,
                        child: Text(
                          [
                            'HRV ${HealthMeasure.hrv.show(r.hrv)}',
                            if (r != base && r.hrv != null && base.hrv != null)
                              '(${_signed((r.hrv! / base.hrv! - 1) * 100)} %)',
                            '· Ruhepuls ${HealthMeasure.pulse.show(r.pulse)}',
                          ].join(' '),
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: XcType.number(c).copyWith(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _WeeksCard extends StatelessWidget {
  const _WeeksCard({required this.analysis});
  final RecoveryAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final days = a.range.days;
    final cols = [
      HealthMeasure.hrv,
      HealthMeasure.pulse,
      HealthMeasure.sleep,
      HealthMeasure.sleepScore,
      HealthMeasure.battery,
      HealthMeasure.stress,
    ];
    final weeks = <(DateTime, int, List<double?>)>[];
    for (var w = days % 7; w < days; w += 7) {
      final end = math.min(days, w + 7);
      weeks.add((
        a.dateAt(w),
        a.trainingMinutes.sublist(w, end).fold(0, (x, y) => x + y),
        [
          for (final m in cols)
            () {
              final v = a.measures[m]!.values.sublist(w, end).nonNulls;
              return v.isEmpty ? null : v.reduce((x, y) => x + y) / v.length;
            }(),
        ],
      ));
    }
    final shown = weeks.reversed.take(16).toList();
    TextStyle head = XcType.label(c).copyWith(fontSize: 10.5);
    return XcCard(
      title: 'Wochenwerte',
      icon: Icons.table_rows_outlined,
      period:
          'Ø je Woche · jüngste oben · farbig = außerhalb deines Normalbereichs',
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(760, box.maxWidth),
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {0: FlexColumnWidth(1.2)},
              children: [
                TableRow(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.line)),
                  ),
                  children: [
                    _cell(Text('WOCHE AB', style: head)),
                    _cell(XcFitText('TRAINING', style: head), right: true),
                    for (final m in cols)
                      _cell(
                        XcFitText(switch (m) {
                          HealthMeasure.hrv => 'HRV',
                          HealthMeasure.sleepScore => 'SCHLAFWERT',
                          HealthMeasure.battery => 'BATTERY',
                          _ => m.label.toUpperCase(),
                        }, style: head),
                        right: true,
                      ),
                  ],
                ),
                for (final (date, minutes, values) in shown)
                  TableRow(
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: c.line.withValues(alpha: .5)),
                      ),
                    ),
                    children: [
                      _cell(
                        Text(
                          '${date.day}.${date.month}.${date.year % 100}',
                          style: XcType.number(c).copyWith(fontSize: 13),
                        ),
                      ),
                      _cell(
                        Text(
                          minutes == 0 ? '—' : '${deNumber(minutes / 60, 1)} h',
                          style: XcType.number(c).copyWith(fontSize: 13),
                        ),
                        right: true,
                      ),
                      for (final (i, m) in cols.indexed)
                        () {
                          final v = values[i];
                          final n = a.measures[m]!.normal;
                          final good = _higherIsBetter(m);
                          final out =
                              v != null &&
                              n != null &&
                              good != null &&
                              (good ? v < n.low : v > n.high);
                          final better =
                              v != null &&
                              n != null &&
                              good != null &&
                              (good ? v > n.high : v < n.low);
                          return _cell(
                            Text(
                              m.show(v),
                              style: XcType.number(
                                c,
                                color: out
                                    ? c.warn
                                    : better
                                    ? c.ok
                                    : c.ink,
                              ).copyWith(fontSize: 13),
                            ),
                            right: true,
                          );
                        }(),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Widget _cell(Widget child, {bool right = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
    child: Align(
      alignment: right ? Alignment.centerRight : Alignment.centerLeft,
      child: child,
    ),
  );
}
