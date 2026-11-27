/// The training week: what was planned, what was done, and what differs.
library;

import 'package:flutter/material.dart';

import 'xc_design.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'plan_actual.dart';
import 'targets_view.dart';
import 'today_home.dart';

Color stateColor(DayState s, XcColors c) => switch (s) {
  DayState.done => c.ok,
  DayState.partial => c.warn,
  DayState.skipped => c.alert,
  DayState.noRecord => c.warn,
  DayState.extra || DayState.withoutPlan => c.power,
  _ => c.muted,
};

class WeekPlanActual extends StatefulWidget {
  const WeekPlanActual({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;

  @override
  State<WeekPlanActual> createState() => _WeekPlanActualState();
}

class _WeekPlanActualState extends State<WeekPlanActual> {
  int offset = 0;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final start = widget.day.weekStart.addDays(offset * 7);
    final days = planActual(widget.store, widget.athlete, start);
    final planned = days.fold(0, (a, d) => a + d.plannedMinutes);
    final done = days.fold(0, (a, d) => a + d.doneMinutes);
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
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Woche ${start.day}.${start.month}. – ${end.day}.${end.month}.: Plan und Durchführung',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Vorherige Woche',
                onPressed: () => setState(() => offset--),
                icon: Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Nächste Woche',
                onPressed: () => setState(() => offset++),
                icon: Icon(Icons.chevron_right),
              ),
            ],
          ),
          Text(
            'Geplant ${formatMinutes(planned)} · durchgeführt ${formatMinutes(done)}'
            '${bySport.isEmpty ? '' : ' (${bySport.entries.map((e) => '${e.key} ${formatMinutes(e.value)}').join(', ')})'}',
            style: TextStyle(color: c.muted),
          ),
          const SizedBox(height: 8),
          for (final d in days) _DayRow(entry: d, today: widget.day),
        ],
      ),
    );
  }
}

class _DayRow extends StatefulWidget {
  const _DayRow({required this.entry, required this.today});
  final DayPlanActual entry;
  final CalendarDay today;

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
    return Container(
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: date == widget.today ? c.accent.withValues(alpha: .1) : null,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => open = !open),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(
                      '${weekdayOf(date).substring(0, 2)} ${date.day}.${date.month}.',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      e.state.label,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  Text(
                    'Plan: ${p == null
                        ? '—'
                        : p.isRest
                        ? 'Ruhetag'
                        : '${p.title} · ${formatMinutes(p.minutes)}'}',
                    style: TextStyle(color: c.ink),
                  ),
                  Text(
                    'Ist: ${e.units.isEmpty ? '—' : e.units.map((u) => '${u.sport} ${formatMinutes(u.movingMinutes)}').join(' + ')}',
                    style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              if (open) ...[
                Divider(height: 18),
                if (e.state == DayState.noRecord)
                  Text(
                    'An diesem Tag liegt weder eine Einheit noch ein Garmin-Tageswert vor. '
                    'Das kann ausgelassenes Training oder eine fehlende Synchronisierung sein.',
                    style: TextStyle(color: c.warn),
                  ),
                for (final u in e.units) _UnitDetail(unit: u, entry: e),
                if (e.units.isNotEmpty || e.planned?.targets != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      e.lactate.isEmpty
                          ? 'Laktat: keine Probe erfasst.'
                          : 'Laktat gemessen: ${e.lactate.map((l) => '${l.$1.hour}:${l.$1.minute.toString().padLeft(2, '0')} ${l.$2.toStringAsFixed(1).replaceFirst('.', ',')} mmol/L').join(' · ')}',
                      style: TextStyle(color: c.ink),
                    ),
                  ),
                if (e.planned?.targets case final t?) ...[
                  Divider(height: 18),
                  TrainingTargetsView(targets: t, framed: false),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UnitDetail extends StatelessWidget {
  const _UnitDetail({required this.unit, required this.entry});
  final TrainingUnit unit;
  final DayPlanActual entry;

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
            Text(
              '  ${r.title} · ${formatMinutes(r.movingTimeSeconds ~/ 60)}'
              '${r.externalMetrics.averagePowerWatt == null ? '' : ' · ${r.externalMetrics.averagePowerWatt!.round()} W über die ganze Aufzeichnung'}'
              '${r.internalMetrics.averageHeartRateBpm == null ? '' : ' · Ø ${r.internalMetrics.averageHeartRateBpm!.round()} bpm'}',
              style: TextStyle(color: c.muted, fontSize: 12.5),
            ),
        ],
      ),
    );
  }
}
