/// The training week: what was planned, what was done, and what differs.
library;

import 'package:flutter/material.dart';

import 'xc_design.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'plan_evidence.dart';
import 'plan_actual.dart';
import 'targets_view.dart';
import 'today_home.dart';

Color stateColor(DayState s, XcColors c) => switch (s) {
  DayState.done => c.ok,
  DayState.partial => c.warn,
  DayState.skipped => c.alert,
  DayState.noRecord => c.warn,
  DayState.extra || DayState.withoutPlan || DayState.different => c.power,
  _ => c.muted,
};

class WeekPlanActual extends StatefulWidget {
  const WeekPlanActual({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
    this.onOpenSession,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;

  /// Opens the full analysis of one recording.
  final ValueChanged<NormalizedSession>? onOpenSession;

  @override
  State<WeekPlanActual> createState() => _WeekPlanActualState();
}

int _sportIndex(TrainingUnit u) =>
    switch (u.records.first.modality.sportGroup) {
      'skiing' => 0,
      'cycling' => 1,
      'running' => 2,
      _ => 3,
    };

class _WeekPlanActualState extends State<WeekPlanActual> {
  int offset = 0;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final start = widget.day.weekStart.addDays(offset * 7);
    final days = planActual(widget.store, widget.athlete, start);
    final planned = days.fold(0, (a, d) => a + d.plannedMinutes);
    final done = days.fold(0, (a, d) => a + d.doneMinutes);
    final units = days.fold(0, (a, d) => a + d.units.length);
    final bySport = <String, int>{};
    for (final d in days) {
      for (final u in d.units) {
        bySport.update(
          u.sport,
          (v) => v + u.movingMinutes,
          ifAbsent: () => u.movingMinutes,
        );
      }
    }
    final end = start.addDays(6);
    final groups = <(String, List<List<(double, Color, bool)>>)>[
      for (final d in days)
        (
          '${weekdayOf(d.day).substring(0, 2)} ${d.day.day}.',
          [
            if (d.planned != null && !d.planned!.isRest)
              [(d.plannedMinutes / 60, c.planned, true)],
            [
              for (var i = 0; i < 4; i++)
                (
                  d.units
                          .where((u) => _sportIndex(u) == i)
                          .fold(0, (a, u) => a + u.movingMinutes) /
                      60,
                  c.sports[i],
                  false,
                ),
            ],
          ],
        ),
    ];
    Widget stat(String label, String value, String note, [Color? color]) =>
        Container(
          constraints: const BoxConstraints(minWidth: 140),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: c.surfaceMuted,
            borderRadius: BorderRadius.circular(Radii.card - 4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label.toUpperCase(), style: XcType.label(c)),
              Text(
                value,
                style: XcType.figure(c, size: 22, color: color ?? c.ink),
              ),
              Text(note, style: XcType.small(c).copyWith(fontSize: 12)),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, Gap.s),
      decoration: xcSurface(c, radius: Radii.card),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: Gap.s,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Woche ${start.day}.${start.month}. – ${end.day}.${end.month}.',
                      style: XcType.section(c),
                    ),
                    if (offset == 0)
                      Text(
                        'diese Woche',
                        style: XcType.small(c).copyWith(color: c.accent),
                      )
                    else
                      TextButton(
                        onPressed: () => setState(() => offset = 0),
                        child: const Text('zur aktuellen Woche'),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Vorherige Woche',
                onPressed: () => setState(() => offset--),
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Nächste Woche',
                onPressed: () => setState(() => offset++),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: Gap.s),
          Wrap(
            spacing: Gap.s,
            runSpacing: Gap.s,
            children: [
              stat('Geplant', formatMinutes(planned), 'laut gültigem Plan'),
              stat(
                'Durchgeführt',
                formatMinutes(done),
                planned == 0
                    ? '$units Einheiten'
                    : '${(100 * done / planned).round()} % des Plans · $units Einheiten',
                planned > 0 && done >= planned * .9 ? c.ok : null,
              ),
              for (final e in bySport.entries)
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
                  decoration: BoxDecoration(
                    color: c.surfaceMuted,
                    borderRadius: BorderRadius.circular(Radii.card - 4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(sportIcon(e.key), size: 20, color: c.accent),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(e.key, style: XcType.small(c)),
                            Text(
                              formatMinutes(e.value),
                              style: XcType.number(c),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: Gap.m),
          XcBarChart(groups: groups, unit: 'h', height: 120),
          const SizedBox(height: Gap.xs),
          Legend([
            (c.planned, 'Geplant', true),
            (c.sports[0], 'Ski/Ercolina', false),
            (c.sports[1], 'Rad', false),
            (c.sports[2], 'Laufen', false),
            (c.sports[3], 'Sonstiges', false),
          ]),
          const SizedBox(height: Gap.s),
          LayoutBuilder(
            builder: (context, box) => box.maxWidth - 58 - 24 > 700
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(4, Gap.s, 28, 6),
                    child: Row(
                      children: [
                        const SizedBox(width: 58),
                        SizedBox(
                          width: 170,
                          child: Text('STAND', style: XcType.label(c)),
                        ),
                        Expanded(
                          child: Text('GEPLANT', style: XcType.label(c)),
                        ),
                        const SizedBox(width: Gap.m),
                        Expanded(
                          child: Text('DURCHGEFÜHRT', style: XcType.label(c)),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          for (final (i, d) in days.indexed) ...[
            if (i > 0) Divider(height: 1, color: c.line),
            _DayRow(
              entry: d,
              today: widget.day,
              onOpenSession: widget.onOpenSession,
            ),
          ],
        ],
      ),
    );
  }
}

class _DayRow extends StatefulWidget {
  const _DayRow({required this.entry, required this.today, this.onOpenSession});
  final DayPlanActual entry;
  final CalendarDay today;
  final ValueChanged<NormalizedSession>? onOpenSession;

  @override
  State<_DayRow> createState() => _DayRowState();
}

class _DayRowState extends State<_DayRow> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final e = widget.entry;
    final p = e.planned;
    final color = stateColor(e.state, c);
    final date = e.day;
    final isToday = date == widget.today;
    final dateBlock = SizedBox(
      width: 58,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          XcFitText(
            isToday ? 'Heute' : weekdayOf(date).substring(0, 2),
            style: XcType.number(c).copyWith(
              fontWeight: FontWeight.w800,
              color: isToday ? c.accent : c.ink,
            ),
          ),
          Text(
            '${date.day}.${date.month}.',
            style: XcType.small(c).copyWith(fontSize: 12),
          ),
        ],
      ),
    );
    // A day without plan and without training is one quiet line.
    if (e.state == DayState.noPlan) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            dateBlock,
            Expanded(
              child: Text(
                'frei – kein Plan, kein Training',
                style: XcType.small(c),
              ),
            ),
          ],
        ),
      );
    }
    final plannedSide = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          p == null
              ? Icons.remove
              : p.isRest
              ? Icons.bedtime_outlined
              : sportIcon(p.modality),
          size: 18,
          color: c.muted,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            p == null
                ? 'nichts geplant'
                : p.isRest
                ? 'Ruhetag'
                : '${p.title} · ${formatMinutes(p.minutes)}',
            style: XcType.small(c).copyWith(color: c.ink),
          ),
        ),
      ],
    );
    final doneSide = e.units.isEmpty
        ? Text(
            date.isBefore(widget.today) ? 'nichts aufgezeichnet' : '—',
            style: XcType.small(c),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final u in e.units)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        sportIcon(u.sport),
                        size: 18,
                        color: c.sports[_sportIndex(u)],
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text:
                                    '${u.sport} · ${formatMinutes(u.movingMinutes)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(text: _unitFacts(u)),
                            ],
                          ),
                          style: XcType.small(c).copyWith(color: c.ink),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
    return Container(
      color: isToday ? c.accent.withValues(alpha: .07) : null,
      child: InkWell(
        onTap: () => setState(() => open = !open),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, box) {
                  final status = Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      e.state.label,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  );
                  final wide = box.maxWidth > 700;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      dateBlock,
                      Expanded(
                        child: wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(width: 170, child: status),
                                  Expanded(child: plannedSide),
                                  const SizedBox(width: Gap.m),
                                  Expanded(child: doneSide),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  status,
                                  const SizedBox(height: 6),
                                  plannedSide,
                                  const SizedBox(height: 4),
                                  doneSide,
                                ],
                              ),
                      ),
                      Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        color: c.muted,
                      ),
                    ],
                  );
                },
              ),
              if (open)
                Padding(
                  padding: const EdgeInsets.only(left: 58, top: Gap.s),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (e.state == DayState.noRecord)
                        Text(
                          'An diesem Tag liegt weder eine Einheit noch ein Garmin-Tageswert vor. '
                          'Das kann ausgelassenes Training oder eine fehlende Synchronisierung sein.',
                          style: XcType.small(c).copyWith(color: c.warn),
                        ),
                      for (final u in e.units)
                        _UnitDetail(
                          unit: u,
                          entry: e,
                          onOpen: widget.onOpenSession,
                        ),
                      if (e.units.isNotEmpty || e.planned?.targets != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            e.lactate.isEmpty
                                ? 'Laktat: keine Probe erfasst.'
                                : 'Laktat gemessen: ${e.lactate.map((l) => '${l.$1.hour}:${l.$1.minute.toString().padLeft(2, '0')} ${l.$2.toStringAsFixed(1).replaceFirst('.', ',')} mmol/L').join(' · ')}',
                            style: XcType.small(c).copyWith(color: c.ink),
                          ),
                        ),
                      if (e.planned?.targets case final t?) ...[
                        const SizedBox(height: Gap.s),
                        TrainingTargetsView(targets: t, framed: false),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// « · Ø 134 bpm · 12,5 km · 2 Aufzeichnungen»
String _unitFacts(TrainingUnit u) {
  var hrWeighted = 0.0, hrSeconds = 0;
  var metres = 0.0;
  for (final r in u.records) {
    final hr = r.internalMetrics.averageHeartRateBpm;
    if (hr != null) {
      hrWeighted += hr * r.movingTimeSeconds;
      hrSeconds += r.movingTimeSeconds;
    }
    metres += r.distanceMetres ?? 0;
  }
  return [
    '',
    if (hrSeconds > 0) 'Ø ${(hrWeighted / hrSeconds).round()} bpm',
    if (metres >= 500)
      '${(metres / 1000).toStringAsFixed(1).replaceAll('.', ',')} km',
    if (u.records.length > 1) '${u.records.length} Aufzeichnungen',
  ].join(' · ');
}

class _UnitDetail extends StatelessWidget {
  const _UnitDetail({required this.unit, required this.entry, this.onOpen});
  final TrainingUnit unit;
  final DayPlanActual entry;
  final ValueChanged<NormalizedSession>? onOpen;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final main = entry.mainTarget;
    final hr = main?.band.hrLow == null
        ? null
        : unit.heartRateIn(main!.band.hrLow!, main.band.hrHigh!);
    String m(int seconds) => formatMinutes((seconds / 60).round());
    final start = unit.start;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${start.hour}:${start.minute.toString().padLeft(2, '0')} · ${unit.sport} · '
            '${formatMinutes(unit.movingMinutes)} · ${unit.records.length} '
            '${unit.records.length == 1 ? 'Aufzeichnung' : 'Aufzeichnungen zusammengefasst'} '
            '(${unit.sources.join(', ')})',
            style: TextStyle(fontWeight: FontWeight.w700, color: c.ink),
          ),
          if (hr != null)
            Text(
              'Puls im Zielbereich ${main!.band.hrLow}–${main.band.hrHigh} bpm: ${m(hr.inside)}'
              ' · darüber ${m(hr.above)} · darunter ${m(hr.below)}'
              '${hr.missing > 60 ? ' · ohne Puls ${m(hr.missing)}' : ''}. '
              'Einrollen und Ausrollen liegen planmäßig darunter.',
              style: TextStyle(color: c.ink),
            )
          else if (main != null)
            Text(
              'Puls: keine Pulsaufzeichnung zu dieser Einheit.',
              style: TextStyle(color: c.muted),
            ),
          for (final r in unit.records)
            Row(
              children: [
                Flexible(
                  child: Text(
                    '  ${r.title} · ${formatMinutes(r.movingTimeSeconds ~/ 60)}'
                    '${r.externalMetrics.averagePowerWatt == null ? '' : ' · ${r.externalMetrics.averagePowerWatt!.round()} W über die ganze Aufzeichnung'}'
                    '${r.internalMetrics.averageHeartRateBpm == null ? '' : ' · Ø ${r.internalMetrics.averageHeartRateBpm!.round()} bpm'}',
                    style: TextStyle(color: c.muted, fontSize: 12.5),
                  ),
                ),
                if (onOpen != null)
                  TextButton.icon(
                    onPressed: () => onOpen!(r),
                    icon: const Icon(Icons.analytics_outlined, size: 16),
                    label: const Text('Auswertung'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
