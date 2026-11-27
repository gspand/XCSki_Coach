/// The Plan tab: the stored coach plan for today and the next 13 days.
library;

import 'package:flutter/material.dart';

import 'xc_design.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'targets_view.dart';
import 'today_home.dart';

class CoachPlanView extends StatelessWidget {
  const CoachPlanView({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.day,
    required this.onSchedule,
    required this.onCalendar,
    this.onWeekDetail,
  });

  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final ValueChanged<CalendarDay> onSchedule;
  final VoidCallback onCalendar;
  final VoidCallback? onWeekDetail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final plan = store.plan.days(athlete);
    final weeks = <String, List<PlanDay>>{};
    for (final d in plan) {
      final label = d.day.weekStart == day.weekStart
          ? 'Diese Woche'
          : d.day.weekStart == day.weekStart.addDays(7)
          ? 'Nächste Woche'
          : 'Übernächste Woche';
      weeks.putIfAbsent(label, () => []).add(d);
    }
    final rest = plan.where((d) => d.isRest).length;
    final open = plan.where((d) => d.isUnplanned).length;
    final minutes = plan.fold(0, (a, d) => a + (d.isRest ? 0 : d.minutes));
    final computed = plan.first.computedFor;
    final budget = int.tryParse(
      store.platform.appState('xc.budget.$athlete.weeklyMinutes') ?? '',
    );
    return ColoredBox(
      color: c.page,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '$name · 14 Tage ab heute',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: c.muted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Trainingsplan',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1.2,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${budget == null ? '' : 'Wochenbudget ${formatMinutes(budget)}, geplant im Mittel ${formatMinutes(minutes ~/ 2)} pro Woche. '}'
                    '${formatMinutes(minutes)} Training · $rest Ruhetage'
                    '${open > 0 ? ' · $open Tage noch nicht geplant' : ''}. '
                    'Berechnet am ${computed.day}.${computed.month}. aus Ziel, Zeitbudget, bisherigem Training und Erholung; '
                    'neue Daten passen die kommenden Tage an, jede Änderung bleibt sichtbar.',
                    style: TextStyle(color: c.muted, height: 1.35),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        onPressed: onCalendar,
                        icon: Icon(Icons.calendar_month, size: 17),
                        label: Text('Monatskalender'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => onSchedule(day),
                        icon: Icon(Icons.add, size: 17),
                        label: Text('Eigene Einheit eintragen'),
                      ),
                      if (onWeekDetail != null)
                        OutlinedButton.icon(
                          onPressed: onWeekDetail,
                          icon: Icon(Icons.analytics_outlined, size: 17),
                          label: Text('Wochenauswertung'),
                        ),
                    ],
                  ),
                  for (final MapEntry(key: label, value: days)
                      in weeks.entries) ...[
                    const SizedBox(height: 20),
                    Text(
                      label.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: c.muted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final d in days)
                      _PlanDayCard(
                        key: ValueKey('plan-${d.day.key}'),
                        day: d,
                        isToday: d.day == day,
                        history: () => store.plan.history(athlete, d.day),
                        onSchedule: () => onSchedule(d.day),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanDayCard extends StatefulWidget {
  const _PlanDayCard({
    super.key,
    required this.day,
    required this.isToday,
    required this.history,
    required this.onSchedule,
  });
  final PlanDay day;
  final bool isToday;
  final List<PlanDay> Function() history;
  final VoidCallback onSchedule;

  @override
  State<_PlanDayCard> createState() => _PlanDayCardState();
}

class _PlanDayCardState extends State<_PlanDayCard> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = widget.day;
    final color = planColor(d);
    final date = d.day;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: widget.isToday ? c.accent.withValues(alpha: .1) : c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: widget.isToday ? c.accent : c.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => open = !open),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 4,
                    height: 44,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 74,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isToday
                              ? 'Heute'
                              : weekdayOf(date).substring(0, 2),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        Text(
                          '${date.day}.${date.month}.',
                          style: TextStyle(color: c.muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          d.title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: d.isUnplanned ? c.warn : c.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            planSummary(d),
                            if (d.modality != null) d.modality!,
                            if (d.fixed) 'selbst eingetragen',
                          ].join(' · '),
                          style: TextStyle(color: color, fontSize: 13.5),
                        ),
                        if (mainTargetSummary(d.targets) case final t?
                            when t.isNotEmpty)
                          Text(
                            t,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (d.purpose != null)
                          Text(
                            'Zweck: ${d.purpose}',
                            style: TextStyle(color: c.muted, fontSize: 13),
                          ),
                        if (d.revision > 1 && d.changeNote != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              d.changeNote!,
                              style: TextStyle(color: c.warn, fontSize: 12.5),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    color: c.muted,
                  ),
                ],
              ),
              if (open) ...[
                Divider(height: 20),
                if (d.targets case final t?) ...[
                  TrainingTargetsView(targets: t, framed: false),
                  Divider(height: 20),
                ],
                if ((d.reason ?? '').isNotEmpty)
                  Text(
                    'Warum: ${d.reason}',
                    style: TextStyle(color: c.ink, height: 1.35),
                  ),
                if (d.phase != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Phase: ${d.phase}',
                      style: TextStyle(color: c.muted),
                    ),
                  ),
                for (final old in widget.history().skip(1))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Version ${old.revision} vom ${old.computedFor.day}.${old.computedFor.month}.: '
                      '${old.title}${old.minutes > 0 ? ' · ${formatMinutes(old.minutes)}' : ''}',
                      style: TextStyle(color: c.muted, fontSize: 12.5),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: widget.onSchedule,
                    icon: Icon(Icons.edit_calendar_outlined, size: 17),
                    label: Text('Diesen Tag selbst planen'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
