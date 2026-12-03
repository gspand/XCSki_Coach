// Belastung im Überblick: Umfang, Intensität, Fitness/Ermüdung/Form,
// akute zu chronische Last, Monotonie und lange Einheiten über einen
// wählbaren Zeitraum – das Gegenstück zur Erholung.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/intelligence/load/ewma_load_tracker.dart';

import 'coach_store.dart';
import 'plan_actual.dart';
import 'today_home.dart';
import 'training_targets.dart';
import 'xc_design.dart';

enum LoadRange {
  weeks4('4 Wochen', 28),
  weeks12('12 Wochen', 84),
  months6('6 Monate', 182),
  year('1 Jahr', 365);

  const LoadRange(this.label, this.days);
  final String label;
  final int days;
}

/// One week of training.
class LoadWeek {
  LoadWeek(this.start);
  final CalendarDay start;

  /// Hours per sport group: ski/Ercolina, bike, run, other.
  final sports = List<double>.filled(4, 0);

  /// Hours easy (Z1–2), moderate (Z3), hard (Z4–5), without heart rate.
  final zones = List<double>.filled(4, 0);
  int sessions = 0;
  int longestMinutes = 0;
  double skiKm = 0;
  double load = 0;
  double planned = 0;

  double get hours => sports.fold(0.0, (a, b) => a + b);
}

class LoadAnalysis {
  LoadAnalysis({
    required this.range,
    required this.end,
    required this.weeks,
    required this.states,
    required this.unit,
    required this.method,
    required this.budgetMinutes,
  });
  final LoadRange range;
  final CalendarDay end;
  final List<LoadWeek> weeks;

  /// Daily load model (fitness 42 d, fatigue 7 d) within the range.
  final List<EwmaDailyState> states;
  final String unit, method;
  final int? budgetMinutes;

  CalendarDay get start => end.addDays(1 - range.days);

  EwmaDailyState? get latest => states.lastOrNull;

  double? formOf(EwmaDailyState s) => s.chronicLoad < 1
      ? null
      : (s.chronicLoad - s.acuteLoad) / s.chronicLoad * 100;

  /// Acute (7 d) to chronic (28 d) ratio of the daily loads.
  double? acwrAt(int i) {
    if (i < 27) return null;
    double mean(int from, int to) {
      var sum = 0.0;
      for (var k = from; k <= to; k++) {
        sum += states[k].dailyLoad;
      }
      return sum / (to - from + 1);
    }

    final chronic = mean(i - 27, i);
    return chronic <= 0 ? null : mean(i - 6, i) / chronic;
  }

  /// Foster: monotony = mean daily load ÷ SD over 7 days; strain = week
  /// load × monotony.
  (double?, double) monotonyOfWeek(int weekIndex) {
    final from = weeks[weekIndex].start;
    final days = [
      for (final s in states)
        if (!CalendarDay.ofLocal(s.date).isBefore(from) &&
            CalendarDay.ofLocal(s.date).isBefore(from.addDays(7)))
          s.dailyLoad,
    ];
    if (days.length < 7) return (null, 0);
    final mean = days.reduce((a, b) => a + b) / days.length;
    final sd = math.sqrt(
      days.map((d) => (d - mean) * (d - mean)).reduce((a, b) => a + b) /
          days.length,
    );
    final total = days.reduce((a, b) => a + b);
    if (sd == 0) return (null, total);
    return (mean / sd, total * mean / sd);
  }

  static LoadAnalysis of(
    CoachStore store,
    String athlete,
    CalendarDay end,
    CanonicalToday today,
    LoadRange range,
  ) {
    final start = end.addDays(1 - range.days);
    final firstWeek = start.weekStart;
    final weeks = <LoadWeek>[
      for (var w = firstWeek; !end.weekStart.isBefore(w); w = w.addDays(7))
        LoadWeek(w),
    ];
    final sessions = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: DateTime(
          firstWeek.year,
          firstWeek.month,
          firstWeek.day,
        ).microsecondsSinceEpoch,
        toUtcUs: DateTime(
          end.year,
          end.month,
          end.day + 1,
        ).microsecondsSinceEpoch,
        limit: null,
      ),
    );
    final maxHr = IntensityReferences.load(store, athlete).maxHr;
    int sportIndex(NormalizedSession s) => switch (s.modality.sportGroup) {
      'skiing' => 0,
      'cycling' => 1,
      'running' => 2,
      _ => 3,
    };
    for (final s in sessions) {
      final d = CalendarDay.ofLocal(s.startedAtLocal);
      final i = firstWeek.daysUntil(d) ~/ 7;
      if (i < 0 || i >= weeks.length) continue;
      final w = weeks[i];
      final h = s.movingTimeSeconds / 3600;
      w.sports[sportIndex(s)] += h;

      if (s.modality.isSkiing && !s.modality.isErcolina) {
        w.skiKm += (s.distanceMetres ?? 0) / 1000;
      }
      final f = s.rawMetadata[normalizedStreamFeaturesKey];
      final histogram = f is Map ? f[heartRateSecondsByBpmKey] : null;
      var counted = false;
      if (maxHr != null && histogram is Map) {
        for (final e in histogram.entries) {
          final bpm = double.tryParse(e.key.toString());
          if (bpm == null || e.value is! num) continue;
          final z = heartRateZoneOf(bpm, maxHr);
          final sec = (e.value as num).toDouble() / 3600;
          w.zones[z <= 1 ? 0 : (z == 2 ? 1 : 2)] += sec;
          counted = true;
        }
      }
      final avg = s.internalMetrics.averageHeartRateBpm;
      if (!counted && maxHr != null && avg != null && avg > 0) {
        final z = heartRateZoneOf(avg, maxHr);
        w.zones[z <= 1 ? 0 : (z == 2 ? 1 : 2)] += h;
        counted = true;
      }
      if (!counted) w.zones[3] += h;
    }
    // Units, not recordings: short Ercolina recordings of one session count
    // once, as in the diary.
    for (final u in trainingUnits(sessions)) {
      final i = firstWeek.daysUntil(CalendarDay.ofLocal(u.start)) ~/ 7;
      if (firstWeek.daysUntil(CalendarDay.ofLocal(u.start)) < 0 ||
          i >= weeks.length) {
        continue;
      }
      weeks[i].sessions++;
      weeks[i].longestMinutes = math.max(
        weeks[i].longestMinutes,
        u.movingMinutes,
      );
    }
    for (final w in weeks) {
      for (var k = 0; k < 7; k++) {
        final p = store.plan.validOn(athlete, w.start.addDays(k));
        if (p != null && !p.isRest) w.planned += p.minutes / 60;
      }
    }
    final load = today.state.trainingLoad;
    final series = [
      ('Banister-TRIMP', load.banisterTrimpSeries),
      ('Session-RPE', load.srpeSeries),
      ('Mechanische Arbeit', load.workKjSeries),
    ].where((e) => e.$2?.states.isNotEmpty == true).firstOrNull;
    final from = DateTime(start.year, start.month, start.day);
    final all = series?.$2?.states ?? const <EwmaDailyState>[];
    // Keep 27 days before the range so the ratio is defined from day one.
    final states = [
      for (final s in all)
        if (!s.date.isBefore(from.subtract(const Duration(days: 27)))) s,
    ];
    for (final s in states) {
      final d = CalendarDay.ofLocal(s.date);
      final i = firstWeek.daysUntil(d) ~/ 7;
      if (firstWeek.daysUntil(d) >= 0 && i < weeks.length) {
        weeks[i].load += s.dailyLoad;
      }
    }
    return LoadAnalysis(
      range: range,
      end: end,
      weeks: weeks,
      states: states,
      unit: switch (series?.$2?.unit) {
        'trimp_points' => 'TRIMP',
        'kj' => 'kJ',
        'srpe_points' => 'AU',
        _ => '',
      },
      method: series?.$1 ?? 'Last',
      budgetMinutes: store.ownWeeklyMinutes(athlete),
    );
  }
}

class LoadAnalysisScreen extends StatefulWidget {
  const LoadAnalysisScreen({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.day,
    required this.today,
  });
  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final CanonicalToday today;

  @override
  State<LoadAnalysisScreen> createState() => _LoadAnalysisScreenState();
}

class _LoadAnalysisScreenState extends State<LoadAnalysisScreen> {
  LoadRange range = LoadRange.weeks12;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Scaffold(
      backgroundColor: c.page,
      appBar: AppBar(
        backgroundColor: c.page,
        title: Text('Belastung · ${widget.name.split(' ').first}'),
      ),
      body: LoadAnalysisView(
        analysis: LoadAnalysis.of(
          widget.store,
          widget.athlete,
          widget.day,
          widget.today,
          range,
        ),
        onRange: (r) => setState(() => range = r),
      ),
    );
  }
}

class LoadAnalysisView extends StatelessWidget {
  const LoadAnalysisView({
    super.key,
    required this.analysis,
    required this.onRange,
  });
  final LoadAnalysis analysis;
  final ValueChanged<LoadRange> onRange;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    return LayoutBuilder(
      builder: (context, box) {
        final pad = box.maxWidth < 600 ? Gap.m : Gap.l;
        final inner = math.min(1320.0, box.maxWidth - 2 * pad);
        Widget grid(List<Widget> cards, int n) => Column(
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
        final two = inner >= 900 ? 2 : 1;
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
                          'Belastung im Überblick',
                          style: XcType.title(c).copyWith(fontSize: 30),
                        ),
                        SegmentedButton<LoadRange>(
                          showSelectedIcon: false,
                          segments: [
                            for (final r in LoadRange.values)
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
                            '${_date(a.start)} – ${_date(a.end)} · ${a.method}',
                            style: XcType.small(c),
                          ),
                        ),
                        const XcInfo(
                          'Fitness = 42-Tage-Mittel der täglichen Last, Ermüdung = 7-Tage-Mittel, '
                          'Form = (Fitness − Ermüdung) ÷ Fitness. Akut : chronisch = 7-Tage- zu 28-Tage-Mittel '
                          '(günstig 0,8–1,3). Monotonie nach Foster = Tagesmittel ÷ Streuung einer Woche; '
                          'über 2 heißt: jeden Tag ähnlich viel, wenig Erholung dazwischen.',
                          size: 16,
                        ),
                      ],
                    ),
                    const SizedBox(height: Gap.m),
                    _LoadHero(analysis: a),
                    const SizedBox(height: Gap.m),
                    _Tiles(
                      analysis: a,
                      columns: inner >= 1000 ? 6 : (inner >= 640 ? 3 : 2),
                    ),
                    const SizedBox(height: Gap.l),
                    Text('Umfang und Intensität', style: XcType.title(c)),
                    const SizedBox(height: Gap.s),
                    grid([
                      _VolumeCard(analysis: a),
                      _IntensityCard(analysis: a),
                    ], two),
                    const SizedBox(height: Gap.l),
                    Text('Fitness, Ermüdung und Form', style: XcType.title(c)),
                    const SizedBox(height: Gap.s),
                    grid([
                      _FitnessCard(analysis: a),
                      _RatioCard(analysis: a),
                    ], two),
                    const SizedBox(height: Gap.m),
                    grid([
                      _LongCard(analysis: a),
                      _MonotonyCard(analysis: a),
                    ], two),
                    const SizedBox(height: Gap.l),
                    _WeekTable(analysis: a),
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
String _h(double v) => '${deNumber(v, v < 10 ? 1 : 0)} h';

/// Form = (Fitness − Ermüdung) ÷ Fitness in Prozent. Bereiche wie die
/// «Form %»-Zonen von intervals.icu (Trainingspraxis, nicht für Langlauf
/// validiert).
(String, Color) loadFormZone(double form, XcColors c) => form > 20
    ? ('Unterlastet · Fitness sinkt', c.muted)
    : form > 5
    ? ('Frisch · bereit für Wettkampf', c.power)
    : form >= -10
    ? ('Neutral · Erhalt', c.muted)
    : form >= -30
    ? ('Aufbau · produktive Belastung', c.ok)
    : ('Überlastungsrisiko', c.alert);

class _LoadHero extends StatelessWidget {
  const _LoadHero({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final s = a.latest;
    final form = s == null ? null : a.formOf(s);
    final zone = form == null ? null : loadFormZone(form, c);
    final ratio = a.states.isEmpty ? null : a.acwrAt(a.states.length - 1);
    final last4 = a.weeks.reversed.take(4).toList();
    final avg4 = last4.isEmpty
        ? 0.0
        : last4.fold(0.0, (x, w) => x + w.hours) / last4.length;
    final budget = a.budgetMinutes == null ? null : a.budgetMinutes! / 60;
    final text = switch (zone?.$1) {
      null => 'Noch keine Lastreihe.',
      final z when z.startsWith('Unterlastet') =>
        'Die letzte Woche war deutlich leichter als die sechs Wochen davor – die Fitness sinkt. Gut nach einem Wettkampf, sonst Zeit für Aufbau.',
      final z when z.startsWith('Frisch') =>
        'Erholt und frisch. Gut vor einem Wettkampf, im Aufbau ein Zeichen, dass mehr ginge.',
      final z when z.startsWith('Neutral') =>
        'Last und Erholung halten sich die Waage – die Fitness bleibt etwa gleich.',
      final z when z.startsWith('Aufbau') =>
        'Produktive Belastung: Die Fitness steigt, die Ermüdung ist tragbar.',
      _ =>
        'Die Ermüdung liegt weit über der Fitness. Entlastung einplanen, Erholung genau beobachten.',
    };
    Widget stat(
      String label,
      String value,
      String note, [
      Color? tone,
    ]) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: XcType.label(c).copyWith(color: c.onHeroMuted, fontSize: 10.5),
        ),
        const SizedBox(height: 2),
        Text(value, style: XcType.figure(c, size: 24, color: tone ?? c.onHero)),
        Text(note, style: XcType.small(c).copyWith(color: c.onHeroMuted)),
      ],
    );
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
                  'BELASTUNG HEUTE',
                  style: XcType.label(c).copyWith(color: c.action),
                ),
                const SizedBox(height: 4),
                Text(
                  zone?.$1.split(' · ').first ?? 'Offen',
                  style: XcType.title(c).copyWith(
                    color: zone == null || zone.$2 == c.muted
                        ? c.onHero
                        : zone.$2 == c.ok
                        ? c.action
                        : zone.$2,
                    fontSize: 30,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  text,
                  style: XcType.small(c).copyWith(color: c.onHeroMuted),
                ),
              ],
            ),
          ),
          if (form != null)
            stat(
              'FORM',
              '${form >= 0 ? '+' : '−'}${deNumber(form.abs())} %',
              'Fitness ${deNumber(s!.chronicLoad)} · Ermüdung ${deNumber(s.acuteLoad)}',
            ),
          if (ratio != null)
            stat(
              'AKUT : CHRONISCH',
              deNumber(ratio, 2),
              ratio < .8
                  ? 'unter 0,8 · Abbau'
                  : ratio <= 1.3
                  ? 'günstig 0,8–1,3'
                  : ratio <= 1.5
                  ? 'erhöht'
                  : 'Sprung · Risiko',
              ratio > 1.5 ? c.alert : (ratio > 1.3 ? c.warn : null),
            ),
          stat(
            'UMFANG',
            _h(avg4),
            budget == null
                ? 'Ø pro Woche, 4 Wochen'
                : 'Ø pro Woche · Budget ${_h(budget)}',
          ),
        ],
      ),
    );
  }
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.analysis, required this.columns});
  final LoadAnalysis analysis;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final w = a.weeks;
    final current = w.isEmpty ? null : w.last;
    final previous = w.length < 2 ? null : w[w.length - 2];
    final total = w.fold(0.0, (x, y) => x + y.hours);
    final zones = List<double>.generate(
      4,
      (i) => w.fold(0.0, (x, y) => x + y.zones[i]),
    );
    final hr = zones[0] + zones[1] + zones[2];
    final ski = w.fold(0.0, (x, y) => x + y.sports[0]);
    final longest = w.fold(0, (x, y) => math.max(x, y.longestMinutes));
    final tiles = <(IconData, Color, String, String, String)>[
      (
        Icons.calendar_view_week,
        c.accent,
        'Diese Woche',
        _h(current?.hours ?? 0),
        previous == null ? '' : 'Vorwoche ${_h(previous.hours)}',
      ),
      (
        Icons.timer_outlined,
        c.power,
        'Zeitraum',
        _h(total),
        '${w.fold(0, (x, y) => x + y.sessions)} Einheiten',
      ),
      (
        Icons.favorite_border,
        c.heartRate,
        'Locker',
        hr == 0 ? '—' : '${deNumber(100 * zones[0] / hr)} %',
        'Ziel rund 80 %',
      ),
      (
        Icons.downhill_skiing,
        c.sports[0],
        'Ski + Ercolina',
        _h(ski),
        total == 0 ? '' : '${deNumber(100 * ski / total)} % vom Umfang',
      ),
      (
        Icons.straighten,
        c.lactate,
        'Längste Einheit',
        formatMinutes(longest),
        'im Zeitraum',
      ),
      (
        Icons.bolt_outlined,
        c.warn,
        'Last',
        deNumber(w.fold(0.0, (x, y) => x + y.load)),
        '${a.unit} im Zeitraum',
      ),
    ];
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += columns) ...[
          if (i > 0) const SizedBox(height: Gap.m),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = i; j < i + columns; j++) ...[
                  if (j > i) const SizedBox(width: Gap.m),
                  Expanded(
                    child: j >= tiles.length
                        ? const SizedBox.shrink()
                        : Container(
                            padding: const EdgeInsets.all(Gap.m),
                            decoration: xcSurface(c),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    XcIconBadge(
                                      tiles[j].$1,
                                      color: tiles[j].$2,
                                      size: 26,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        tiles[j].$3,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: XcType.label(c),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: Gap.s),
                                Text(
                                  tiles[j].$4,
                                  style: XcType.figure(c, size: 22),
                                ),
                                Text(
                                  tiles[j].$5,
                                  style: XcType.small(
                                    c,
                                  ).copyWith(fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

String _wk(LoadWeek w) => '${w.start.day}.${w.start.month}.';

class _VolumeCard extends StatelessWidget {
  const _VolumeCard({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final names = ['Ski/Ercolina', 'Rad', 'Laufen', 'Sonstiges'];
    final budget = a.budgetMinutes == null ? null : a.budgetMinutes! / 60;
    return XcCard(
      title: 'Umfang je Woche',
      icon: Icons.bar_chart,
      period: '${a.range.label} · Stunden nach Sportart, Umriss = geplant',
      source:
          'Alle Aufzeichnungen (Garmin, Ercolina), parallele Aufzeichnungen einer Einheit einmal. '
          '${budget == null ? '' : 'Dein Wochenbudget: ${_h(budget)}.'}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XcBarChart(
            height: 180,
            unit: 'h',
            barNames: const ['Geplant', ''],
            segmentNames: names,
            groups: [
              for (final w in a.weeks)
                (
                  _wk(w),
                  [
                    if (w.planned > 0) [(w.planned, c.planned, true)],
                    [
                      for (final (i, v) in w.sports.indexed)
                        (v, c.sports[i], false),
                    ],
                  ],
                ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Legend([
            for (final (i, n) in names.indexed) (c.sports[i], n, false),
            (c.planned, 'geplant', true),
          ]),
        ],
      ),
    );
  }
}

class _IntensityCard extends StatelessWidget {
  const _IntensityCard({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final colors = [c.zones[1], c.zones[2], c.zones[4], c.line];
    final names = ['locker', 'mittel', 'hart', 'ohne Puls'];
    final total = List<double>.generate(
      4,
      (i) => a.weeks.fold(0.0, (x, y) => x + y.zones[i]),
    );
    final hr = total[0] + total[1] + total[2];
    return XcCard(
      title: 'Intensität je Woche',
      icon: Icons.favorite_border,
      period: '${a.range.label} · locker Z1–2, mittel Z3, hart Z4–5',
      figure: hr == 0 ? null : deNumber(100 * total[0] / hr),
      figureUnit: hr == 0 ? null : '% locker',
      source:
          'Zeit je Zone aus dem Sekundenpuls; ohne Pulsverlauf zählt die ganze Einheit in die Zone ihres Ø-Pulses. '
          'Polarisiert heißt: rund 80 % locker, wenig mittel, gezielt hart.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hr > 0)
            XcShareBar(
              parts: [
                for (var i = 0; i < 3; i++) (names[i], total[i], colors[i]),
              ],
            ),
          const SizedBox(height: Gap.m),
          XcBarChart(
            height: 140,
            unit: 'h',
            segmentNames: names,
            groups: [
              for (final w in a.weeks)
                (
                  _wk(w),
                  [
                    [
                      for (var i = 0; i < 4; i++)
                        (w.zones[i], colors[i], false),
                    ],
                  ],
                ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Legend([for (var i = 0; i < 4; i++) (colors[i], names[i], false)]),
        ],
      ),
    );
  }
}

class _FitnessCard extends StatelessWidget {
  const _FitnessCard({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final from = DateTime(a.start.year, a.start.month, a.start.day);
    final shown = [
      for (final s in a.states)
        if (!s.date.isBefore(from)) s,
    ];
    return XcCard(
      title: 'Fitness und Ermüdung',
      icon: Icons.show_chart,
      period: '${a.range.label} · ${a.method}, Fitness 42 T, Ermüdung 7 T',
      source:
          'Fitness = 42-Tage-Mittel der täglichen Last, Ermüdung = 7-Tage-Mittel. Form in % der Fitness; '
          'Bereiche nach intervals.icu (−30 bis −10 % Aufbau).',
      child: shown.isEmpty
          ? const DataState('Noch keine Lastreihe im Zeitraum.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                XcLineChart(
                  height: 160,
                  unit: a.unit,
                  zeroBased: true,
                  area: true,
                  series: [
                    (
                      'Fitness',
                      c.power,
                      [
                        for (final s in shown)
                          (x: s.date, y: s.chronicLoad.toDouble()),
                      ],
                      false,
                    ),
                    (
                      'Ermüdung',
                      c.heartRate,
                      [
                        for (final s in shown)
                          (x: s.date, y: s.acuteLoad.toDouble()),
                      ],
                      false,
                    ),
                  ],
                ),
                const SizedBox(height: Gap.s),
                Text('Form', style: XcType.label(c)),
                XcLineChart(
                  height: 90,
                  unit: '%',
                  band: (-30, -10, c.ok, 'Aufbau'),
                  markers: [(0, c.muted, '0')],
                  series: [
                    (
                      'Form',
                      c.ink,
                      [for (final s in shown) (x: s.date, y: a.formOf(s))],
                      false,
                    ),
                  ],
                ),
                const SizedBox(height: Gap.xs),
                Legend([
                  (c.power, 'Fitness', false),
                  (c.heartRate, 'Ermüdung', false),
                  (c.ink, 'Form', false),
                ]),
              ],
            ),
    );
  }
}

class _RatioCard extends StatelessWidget {
  const _RatioCard({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final from = DateTime(a.start.year, a.start.month, a.start.day);
    final points = <ChartPoint>[];
    final daily = <ChartPoint>[];
    for (var i = 0; i < a.states.length; i++) {
      final s = a.states[i];
      if (s.date.isBefore(from)) continue;
      points.add((x: s.date, y: a.acwrAt(i)));
      daily.add((x: s.date, y: s.dailyLoad));
    }
    final now = a.states.isEmpty ? null : a.acwrAt(a.states.length - 1);
    return XcCard(
      title: 'Belastungssprünge',
      icon: Icons.trending_up,
      period: '${a.range.label} · Tageslast und akut : chronisch',
      figure: now == null ? null : deNumber(now, 2),
      figureUnit: now == null ? null : 'heute',
      source:
          'Akut : chronisch = Mittel der letzten 7 Tage ÷ Mittel der letzten 28 Tage. 0,8–1,3 gilt als günstiger Bereich; '
          'über 1,5 steigt die Last schneller, als der Körper sich anpasst. Beschreibend, kein Verletzungsurteil.',
      child: points.isEmpty
          ? const DataState('Noch keine Lastreihe im Zeitraum.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                XcLineChart(
                  height: 130,
                  unit: '',
                  digits: 2,
                  zeroBased: true,
                  band: (.8, 1.3, c.ok, 'günstig'),
                  markers: [(1.5, c.alert, '1,5')],
                  series: [('Akut : chronisch', c.accent, points, false)],
                ),
                const SizedBox(height: Gap.s),
                Text('Tageslast', style: XcType.label(c)),
                XcLineChart(
                  height: 90,
                  unit: a.unit,
                  zeroBased: true,
                  area: true,
                  series: [('Tageslast', c.warn, daily, false)],
                ),
              ],
            ),
    );
  }
}

class _LongCard extends StatelessWidget {
  const _LongCard({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final longWeeks = a.weeks.where((w) => w.longestMinutes >= 120).length;
    return XcCard(
      title: 'Lange Einheiten',
      icon: Icons.straighten,
      period: '${a.range.label} · längste Einheit je Woche',
      figure: '$longWeeks/${a.weeks.length}',
      figureUnit: 'Wochen ≥ 2 h',
      source:
          'Für 50 km Skating braucht es jede Woche eine lange Einheit; bis Mitte Jänner mehrere ab 2:30 h, '
          'mehrheitlich auf Ski.',
      child: XcBarChart(
        height: 160,
        unit: 'min',
        digits: 0,
        groups: [
          for (final w in a.weeks)
            (
              _wk(w),
              [
                [
                  (
                    w.longestMinutes.toDouble(),
                    w.longestMinutes >= 150
                        ? c.accent
                        : w.longestMinutes >= 120
                        ? c.accent.withValues(alpha: .6)
                        : c.planned,
                    false,
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _MonotonyCard extends StatelessWidget {
  const _MonotonyCard({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final values = [
      for (var i = 0; i < a.weeks.length; i++)
        (a.weeks[i], a.monotonyOfWeek(i)),
    ];
    final last = values.lastOrNull?.$2.$1;
    return XcCard(
      title: 'Monotonie',
      icon: Icons.waves_outlined,
      period: '${a.range.label} · Abwechslung von hart und leicht je Woche',
      figure: last == null ? null : deNumber(last, 1),
      figureUnit: last == null ? null : 'diese Woche',
      source:
          'Monotonie nach Foster = Tagesmittel der Last ÷ Streuung einer Woche. Unter 1,5 wechseln harte und leichte Tage gut; '
          'über 2 ist jeder Tag ähnlich, und Ermüdung baut sich auf.',
      child: XcLineChart(
        height: 160,
        unit: '',
        digits: 1,
        zeroBased: true,
        markers: [(2, c.warn, '2')],
        series: [
          (
            'Monotonie',
            c.lactate,
            [
              for (final (w, m) in values)
                (
                  x: DateTime(w.start.year, w.start.month, w.start.day),
                  y: m.$1,
                ),
            ],
            false,
          ),
        ],
      ),
    );
  }
}

class _WeekTable extends StatelessWidget {
  const _WeekTable({required this.analysis});
  final LoadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = analysis;
    final head = XcType.label(c).copyWith(fontSize: 10.5);
    final budget = a.budgetMinutes == null ? null : a.budgetMinutes! / 60;
    Widget cell(Widget child, {bool right = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
      child: Align(
        alignment: right ? Alignment.centerRight : Alignment.centerLeft,
        child: child,
      ),
    );
    TextStyle num([Color? color]) =>
        XcType.number(c, color: color).copyWith(fontSize: 13);
    final rows = a.weeks.reversed.take(16).toList();
    return XcCard(
      title: 'Wochenwerte',
      icon: Icons.table_rows_outlined,
      period: 'jüngste oben · Umfang farbig gegen dein Budget',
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
                    for (final (i, t) in [
                      'WOCHE AB',
                      'UMFANG',
                      'GEPLANT',
                      'EINHEITEN',
                      'SKI + ERC.',
                      'LÄNGSTE',
                      'LOCKER',
                      'LAST',
                    ].indexed)
                      cell(XcFitText(t, style: head), right: i > 0),
                  ],
                ),
                for (final w in rows)
                  TableRow(
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: c.line.withValues(alpha: .5)),
                      ),
                    ),
                    children: [
                      cell(
                        Text(
                          '${w.start.day}.${w.start.month}.${w.start.year % 100}',
                          style: num(),
                        ),
                      ),
                      cell(
                        Text(
                          w.hours == 0 ? '—' : _h(w.hours),
                          style: num(
                            budget == null || w.hours == 0
                                ? null
                                : w.hours >= budget * .9
                                ? c.ok
                                : w.hours < budget * .5
                                ? c.warn
                                : null,
                          ),
                        ),
                        right: true,
                      ),
                      cell(
                        Text(
                          w.planned == 0 ? '—' : _h(w.planned),
                          style: num(),
                        ),
                        right: true,
                      ),
                      cell(Text('${w.sessions}', style: num()), right: true),
                      cell(
                        Text(
                          w.sports[0] == 0 ? '—' : _h(w.sports[0]),
                          style: num(),
                        ),
                        right: true,
                      ),
                      cell(
                        Text(
                          w.longestMinutes == 0
                              ? '—'
                              : formatMinutes(w.longestMinutes),
                          style: num(),
                        ),
                        right: true,
                      ),
                      cell(
                        Text(() {
                          final hr = w.zones[0] + w.zones[1] + w.zones[2];
                          return hr == 0
                              ? '—'
                              : '${deNumber(100 * w.zones[0] / hr)} %';
                        }(), style: num()),
                        right: true,
                      ),
                      cell(
                        Text(
                          w.load == 0 ? '—' : deNumber(w.load),
                          style: num(),
                        ),
                        right: true,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
