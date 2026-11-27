/// The Plan tab: the stored coach plan for today and the next 13 days.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'targets_view.dart';
import 'today_home.dart';
import 'week_plan_actual.dart';

const _ink = Color(0xff172d29),
    _muted = Color(0xff526760),
    _border = Color(0xffd7dfd9),
    _warn = Color(0xff9a5b13),
    _paper = Color(0xfff3f5f0);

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
      color: _paper,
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
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _muted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Trainingsplan',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1.2,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${budget == null ? '' : 'Wochenbudget ${formatMinutes(budget)}, geplant im Mittel ${formatMinutes(minutes ~/ 2)} pro Woche. '}'
                    '${formatMinutes(minutes)} Training · $rest Ruhetage'
                    '${open > 0 ? ' · $open Tage noch nicht geplant' : ''}. '
                    'Berechnet am ${computed.day}.${computed.month}. aus Ziel, Zeitbudget, bisherigem Training und Erholung; '
                    'neue Daten passen die kommenden Tage an, jede Änderung bleibt sichtbar.',
                    style: const TextStyle(color: _muted, height: 1.35),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        onPressed: onCalendar,
                        icon: const Icon(Icons.calendar_month, size: 17),
                        label: const Text('Monatskalender'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => onSchedule(day),
                        icon: const Icon(Icons.add, size: 17),
                        label: const Text('Eigene Einheit eintragen'),
                      ),
                      if (onWeekDetail != null)
                        OutlinedButton.icon(
                          onPressed: onWeekDetail,
                          icon: const Icon(Icons.analytics_outlined, size: 17),
                          label: const Text('Wochenauswertung'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  WeekPlanActual(
                    key: ValueKey('week-$athlete-${day.key}'),
                    store: store,
                    athlete: athlete,
                    day: day,
                  ),
                  for (final MapEntry(key: label, value: days)
                      in weeks.entries) ...[
                    const SizedBox(height: 20),
                    Text(
                      label.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: _muted,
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
    final d = widget.day;
    final color = planColor(d);
    final date = d.day;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: widget.isToday ? const Color(0xfff2f8e4) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: widget.isToday ? const Color(0xffb9d87a) : _border,
        ),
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
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                        Text(
                          '${date.day}.${date.month}.',
                          style: const TextStyle(color: _muted, fontSize: 13),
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
                            color: d.isUnplanned ? _warn : _ink,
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
                            style: const TextStyle(
                              color: _ink,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (d.purpose != null)
                          Text(
                            'Zweck: ${d.purpose}',
                            style: const TextStyle(color: _muted, fontSize: 13),
                          ),
                        if (d.revision > 1 && d.changeNote != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              d.changeNote!,
                              style: const TextStyle(
                                color: _warn,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    color: _muted,
                  ),
                ],
              ),
              if (open) ...[
                const Divider(height: 20),
                if (d.targets case final t?) ...[
                  TrainingTargetsView(targets: t, framed: false),
                  const Divider(height: 20),
                ],
                if ((d.reason ?? '').isNotEmpty)
                  Text(
                    'Warum: ${d.reason}',
                    style: const TextStyle(color: _ink, height: 1.35),
                  ),
                if (d.phase != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Phase: ${d.phase}',
                      style: const TextStyle(color: _muted),
                    ),
                  ),
                for (final old in widget.history().skip(1))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Version ${old.revision} vom ${old.computedFor.day}.${old.computedFor.month}.: '
                      '${old.title}${old.minutes > 0 ? ' · ${formatMinutes(old.minutes)}' : ''}',
                      style: const TextStyle(color: _muted, fontSize: 12.5),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: widget.onSchedule,
                    icon: const Icon(Icons.edit_calendar_outlined, size: 17),
                    label: const Text('Diesen Tag selbst planen'),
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
