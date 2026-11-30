/// The evaluation cards of the workout analysis: the coach's verdict,
/// intensity against the athlete's own thresholds, and the week with the
/// next unit (XC-AUSWERTUNG-1).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'plan_actual.dart';
import 'session_analysis.dart';
import 'session_review.dart';
import 'plan_evidence.dart' show sportIcon;
import 'today_home.dart' show formatMinutes, weekdayOf;
import 'unit_kind.dart';
import 'xc_design.dart';

Color reviewColor(ReviewTone t, XcColors c) => switch (t) {
  ReviewTone.good => c.ok,
  ReviewTone.note => c.warn,
  ReviewTone.off => c.alert,
  ReviewTone.info => c.accent,
};

IconData _toneIcon(ReviewTone t) => switch (t) {
  ReviewTone.good => Icons.check_circle_outline,
  ReviewTone.note => Icons.info_outline,
  ReviewTone.off => Icons.error_outline,
  ReviewTone.info => Icons.auto_awesome_outlined,
};

String _hours(int minutes) =>
    minutes >= 60 ? '${deNumber(minutes / 60, 1)} h' : '$minutes min';

/// The coach's statement first: verdict, one sentence, then each finding
/// with its reason.
class SessionVerdictCard extends StatelessWidget {
  const SessionVerdictCard({super.key, required this.review});
  final SessionReview review;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final r = review;
    final tone = reviewColor(r.tone, c);
    return Semantics(
      container: true,
      label: 'Auswertung des Coachs: ${r.verdict}. ${r.headline}',
      child: Container(
        decoration: xcSurface(c),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 5, color: tone),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Gap.m + 4,
                    Gap.m + 2,
                    Gap.m + 4,
                    Gap.m,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          XcIconBadge(_toneIcon(r.tone), color: tone),
                          const SizedBox(width: Gap.s + 2),
                          Expanded(
                            child: Text(
                              'AUSWERTUNG DES COACHS',
                              style: XcType.label(c),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (r.sources.isNotEmpty)
                            XcInfo(
                              'Regeln der Auswertung (XC-AUSWERTUNG-1): '
                              'Intensität in drei Bereichen um deine Schwellen '
                              'LT1 und LT2, Dauer gegen den Plan, Pulsdrift, '
                              'Laktat gegen den Zielbereich. Quellen: '
                              '${r.sources.join(' · ')}',
                            ),
                        ],
                      ),
                      const SizedBox(height: Gap.s + 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: tone.withValues(alpha: c.isDark ? .2 : .12),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            r.verdict,
                            style: XcType.small(c).copyWith(
                              color: readableOn(tone, context),
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: Gap.s),
                      Text(
                        r.headline,
                        style: XcType.section(
                          c,
                        ).copyWith(fontSize: 19, height: 1.3),
                      ),
                      if (r.findings.isNotEmpty) ...[
                        const SizedBox(height: Gap.m),
                        for (final (i, f) in r.findings.indexed) ...[
                          if (i > 0) Divider(height: Gap.m + 2, color: c.line),
                          _Finding(finding: f),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Finding extends StatelessWidget {
  const _Finding({required this.finding});
  final ReviewFinding finding;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final f = finding;
    final tone = reviewColor(f.tone, c);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        XcIconBadge(f.icon, color: tone, size: 28),
        const SizedBox(width: Gap.s + 4),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(f.title, style: XcType.number(c)),
              const SizedBox(height: 2),
              Text(f.text, style: XcType.small(c)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Time below, between and above the athlete's thresholds, and the five
/// HFmax zones underneath.
class SessionIntensityCard extends StatelessWidget {
  const SessionIntensityCard({
    super.key,
    required this.detail,
    required this.review,
  });
  final SessionDetail detail;
  final SessionReview review;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final s = review.split;
    final z = detail.zoneSeconds();
    final zoneSum = z.fold(0.0, (a, b) => a + b);
    final mx = detail.maxHr;
    final ranges = s == null
        ? const <(String, String, double, Color)>[]
        : [
            ('Locker', 'unter ${s.lt1} bpm (LT1)', s.below, c.zones[1]),
            ('Schwelle', '${s.lt1}–${s.lt2} bpm', s.between, c.zones[2]),
            ('Hart', 'über ${s.lt2} bpm (LT2)', s.above, c.zones[4]),
          ];
    return XcCard(
      title: 'Intensität',
      icon: Icons.stacked_bar_chart,
      period: s == null
          ? null
          : s.personal
          ? 'an deinen eigenen Schwellen'
          : 'an deiner HFmax (noch keine eigenen Schwellen)',
      figure: s == null ? null : '${(100 * s.below / s.total).round()} %',
      figureUnit: s == null ? null : 'locker',
      source: s == null
          ? 'Ohne Puls keine Intensität.'
          : '${s.basis} Drei Zonen nach Seiler (2010): Zone 1 unter LT1 baut '
                'Grundlage, Zone 2 zwischen den Schwellen ist Schwellentraining, '
                'Zone 3 über LT2 hochintensiv. Spitzen-Langläufer trainieren '
                'rund 90 % der Einheiten in Zone 1 (Seiler & Kjerland 2006). Pulswerte über '
                '220 bpm gelten als Sensorfehler und fallen weg.',
      child: s == null
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.s),
              child: Text(
                detail.hasHr ||
                        detail.session.internalMetrics.averageHeartRateBpm !=
                            null
                    ? 'Für Zonen fehlen HFmax oder eigene Schwellen. '
                          'Ein Stufentest oder Laktatproben im Training legen sie fest.'
                    : 'Kein Puls aufgezeichnet.',
                style: XcType.small(c),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 28,
                    child: Row(
                      children: [
                        for (final (_, _, v, color) in ranges)
                          if (v > 0)
                            Expanded(
                              flex: math.max(1, (1000 * v / s.total).round()),
                              child: Container(color: color),
                            ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: Gap.s + 4),
                // No LayoutBuilder: cards sit inside IntrinsicHeight rows.
                for (final (name, range, v, color) in ranges)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _RangeTile(
                      name: name,
                      range: range,
                      value:
                          '${formatMinutes((v / 60).round())} · ${(100 * v / s.total).round()} %',
                      color: color,
                    ),
                  ),
                if (mx != null && zoneSum > 0) ...[
                  const SizedBox(height: Gap.m),
                  Text('FÜNF ZONEN · % HFMAX $mx BPM', style: XcType.label(c)),
                  const SizedBox(height: 6),
                  for (var i = 4; i >= 0; i--)
                    _ZoneRow(
                      index: i,
                      seconds: z[i],
                      top: z.reduce(math.max),
                      sum: zoneSum,
                      maxHr: mx,
                    ),
                ],
              ],
            ),
    );
  }
}

class _RangeTile extends StatelessWidget {
  const _RangeTile({
    required this.name,
    required this.range,
    required this.value,
    required this.color,
  });
  final String name, range, value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: c.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.toUpperCase(),
                  style: XcType.label(
                    c,
                  ).copyWith(color: readableOn(color, context), fontSize: 10.5),
                ),
                Text(range, style: XcType.small(c).copyWith(fontSize: 12)),
              ],
            ),
          ),
          Text(value, style: XcType.number(c)),
        ],
      ),
    );
  }
}

class _ZoneRow extends StatelessWidget {
  const _ZoneRow({
    required this.index,
    required this.seconds,
    required this.top,
    required this.sum,
    required this.maxHr,
  });
  final int index, maxHr;
  final double seconds, top, sum;

  static const _meaning = [
    'Regeneration',
    'Grundlage',
    'Schwelle',
    'VO₂max',
    'Spitze',
  ];

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final i = index;
    final bounds = [0, ...heartRateZoneUpperPercent];
    final range = i == 4
        ? '≥ ${(maxHr * bounds[4] / 100).round()}'
        : i == 0
        ? '< ${(maxHr * bounds[1] / 100).round()}'
        : '${(maxHr * bounds[i] / 100).round()}–${(maxHr * bounds[i + 1] / 100).round() - 1}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text(
              'Z${i + 1}',
              style: XcType.number(c, color: c.zones[i]),
            ),
          ),
          SizedBox(
            width: 62,
            child: Text(range, style: XcType.small(c).copyWith(fontSize: 11)),
          ),
          Expanded(
            child: Tooltip(
              message: _meaning[i],
              child: Stack(
                children: [
                  Container(
                    height: 12,
                    decoration: BoxDecoration(
                      color: c.surfaceMuted,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  FractionallySizedBox(
                    widthFactor: top == 0 ? 0 : seconds / top,
                    child: Container(
                      height: 12,
                      decoration: BoxDecoration(
                        color: c.zones[i],
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 92,
            child: Text(
              '${formatMinutes((seconds / 60).round())} · ${(100 * seconds / sum).round()} %',
              textAlign: TextAlign.right,
              style: XcType.small(c).copyWith(color: c.ink, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// The week of the workout as seven columns (planned outline, done fill,
/// this workout highlighted), hard units, and the next unit.
class SessionWeekCard extends StatelessWidget {
  const SessionWeekCard({
    super.key,
    required this.detail,
    required this.review,
  });
  final SessionDetail detail;
  final SessionReview review;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final w = review.week;
    final day = detail.plan?.day;
    final next = review.next;
    return XcCard(
      title: 'Woche und nächste Einheit',
      icon: Icons.calendar_view_week_outlined,
      figure: w == null
          ? null
          : w.plannedMinutes > 0
          ? '${_hours(w.doneMinutes)} / ${_hours(w.plannedMinutes)}'
          : _hours(w.doneMinutes),
      figureUnit: w == null ? null : 'Woche',
      source:
          'Geplant ist die Version des Plans, die am jeweiligen Tag galt; '
          'gemacht die Bewegungszeit aller Aufzeichnungen. Hart: Tage, an '
          'denen der Plan einen Schwellen-, VO₂max- oder Rennreiz vorsah. '
          'Nach einem harten Reiz folgen mindestens zwei lockere Tage, bevor der '
          'nächste kommt (XC-WOCHE-1; Walther et al. 2025).',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (w != null) ...[
            SizedBox(
              height: 112,
              child: _WeekBars(week: w, day: day),
            ),
            const SizedBox(height: Gap.s),
            Wrap(
              spacing: Gap.m,
              runSpacing: 4,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: 'Diese Einheit ', style: XcType.small(c)),
                      TextSpan(
                        text: w.doneMinutes == 0
                            ? '–'
                            : '${(100 * w.thisMinutes / w.doneMinutes).round()} % der Woche',
                        style: XcType.number(c),
                      ),
                    ],
                  ),
                ),
                if (w.hardPlanned > 0)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'Harte Einheiten ',
                          style: XcType.small(c),
                        ),
                        TextSpan(
                          text: '${w.hardDone} von ${w.hardPlanned}',
                          style: XcType.number(c),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if (review.nextText != null) ...[
            const SizedBox(height: Gap.m),
            Container(
              padding: const EdgeInsets.all(Gap.s + 4),
              decoration: BoxDecoration(
                color: c.surfaceMuted,
                borderRadius: BorderRadius.circular(Radii.card - 4),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  XcIconBadge(
                    next == null || next.isRest
                        ? Icons.bedtime_outlined
                        : sportIcon(next.modality ?? ''),
                    color: next?.unit == null
                        ? c.accent
                        : unitColor(next!.unit!, c),
                    size: 34,
                  ),
                  const SizedBox(width: Gap.s + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ALS NÄCHSTES', style: XcType.label(c)),
                        const SizedBox(height: 2),
                        Text(
                          review.nextText!,
                          style: XcType.body(c).copyWith(height: 1.35),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (w == null && review.nextText == null)
            Text('Keine Plandaten für diese Woche.', style: XcType.small(c)),
        ],
      ),
    );
  }
}

class _WeekBars extends StatelessWidget {
  const _WeekBars({required this.week, required this.day});
  final ReviewWeek week;
  final CalendarDay? day;

  @override
  Widget build(BuildContext context) {
    final days = week.days;
    final top = days
        .map((d) => math.max(d.plannedMinutes, d.doneMinutes))
        .fold(30, math.max);
    return Row(
      children: [
        for (final (i, d) in days.indexed) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: _DayBar(d: d, top: top, mine: d.day == day),
          ),
        ],
      ],
    );
  }
}

const _barHeight = 88.0;

class _DayBar extends StatelessWidget {
  const _DayBar({required this.d, required this.top, required this.mine});
  final DayPlanActual d;
  final int top;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final kind = d.planned?.unit;
    final color = mine
        ? c.action
        : kind == null || kind == UnitKind.rest
        ? c.muted
        : unitColor(kind, c);
    double height(int m) => m <= 0 ? 0 : math.max(4, _barHeight * m / top);
    return Semantics(
      label:
          '${weekdayOf(d.day)}: geplant ${formatMinutes(d.plannedMinutes)}, '
          'gemacht ${formatMinutes(d.doneMinutes)}',
      child: Column(
        children: [
          SizedBox(
            height: _barHeight,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                if (d.plannedMinutes > 0)
                  Container(
                    height: height(d.plannedMinutes),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: color.withValues(alpha: .55),
                        width: 1.4,
                      ),
                    ),
                  ),
                if (d.doneMinutes > 0)
                  FractionallySizedBox(
                    widthFactor: .62,
                    child: Container(
                      height: height(d.doneMinutes),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: mine ? 1 : .75),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                if (d.plannedMinutes == 0 && d.doneMinutes == 0)
                  Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: c.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            weekdayOf(d.day).substring(0, 2),
            style: XcType.small(c).copyWith(
              fontSize: 11.5,
              fontWeight: mine ? FontWeight.w800 : FontWeight.w500,
              color: mine ? c.ink : c.muted,
            ),
          ),
        ],
      ),
    );
  }
}
