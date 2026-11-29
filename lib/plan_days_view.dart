/// The Plan tab: the stored coach plan for today and the next 13 days.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/ui/plan/plan_view_model.dart' show RecoveryUnitView;
import 'package:xc_coach/ui/recovery/recovery_unit_tile.dart';

import 'alternatives_sheet.dart';
import 'coach_plan.dart';
import 'coach_store.dart';
import 'day_exception_sheet.dart';
import 'plan_evidence.dart';
import 'targets_view.dart';
import 'today_home.dart';
import 'workout_description_view.dart';
import 'xc_design.dart';

/// Theme-aware color of a plan day (light and dark).
Color planTone(PlanDay d, XcColors c) => switch (d.kind) {
  PlanDayKind.rest => c.planned,
  PlanDayKind.unplanned => c.warn,
  PlanDayKind.race => c.alert,
  PlanDayKind.training =>
    d.intense
        ? c.alert
        : d.minutes >= 90
        ? c.power
        : c.accent,
};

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
    this.recovery = const {},
    this.onPlanRecovery,
    this.onCompleteRecovery,
  });

  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final ValueChanged<CalendarDay> onSchedule;
  final VoidCallback onCalendar;
  final VoidCallback? onWeekDetail;

  /// Stabi und Mobilisation je Tag, geplant oder vorgeschlagen. Sie stehen
  /// als eigene Einheiten unter dem Training des Tages.
  final Map<CalendarDay, List<RecoveryUnitView>> recovery;
  final void Function(CalendarDay, RecoveryUnitView)? onPlanRecovery;
  final ValueChanged<String>? onCompleteRecovery;

  @override
  Widget build(BuildContext context) {
    return StatefulBuilder(builder: _build);
  }

  Widget _build(BuildContext context, StateSetter refresh) {
    final c = XcColors.of(context);
    final plan = store.plan.days(athlete);
    final weeks = <CalendarDay, List<PlanDay>>{};
    for (final d in plan) {
      weeks.putIfAbsent(d.day.weekStart, () => []).add(d);
    }
    final rest = plan.where((d) => d.isRest).length;
    final intense = plan.where((d) => d.intense).length;
    final open = plan.where((d) => d.isUnplanned).length;
    final minutes = plan.fold(0, (a, d) => a + (d.isRest ? 0 : d.minutes));
    final computed = plan.first.computedFor;
    final budget = int.tryParse(
      store.platform.appState('xc.budget.$athlete.weeklyMinutes') ?? '',
    );
    return ColoredBox(
      color: c.page,
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 640;
          final pad = narrow ? Gap.m : Gap.l;
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, Gap.l, pad, Gap.xl),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '$name · 14 Tage ab heute',
                        style: XcType.small(
                          c,
                        ).copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Trainingsplan',
                        style: XcType.title(
                          c,
                        ).copyWith(fontSize: narrow ? 30 : 36),
                      ),
                      const SizedBox(height: Gap.xs),
                      Text(
                        'Berechnet am ${computed.day}.${computed.month}. aus Ziel, Zeitbudget, '
                        'Training und Erholung. Jede neue Einheit passt die kommenden Tage an.',
                        style: XcType.small(c),
                      ),
                      const SizedBox(height: Gap.m),
                      Wrap(
                        spacing: Gap.s,
                        runSpacing: Gap.s,
                        children: [
                          _Stat('Training', formatMinutes(minutes), '14 Tage'),
                          _Stat(
                            'Pro Woche',
                            formatMinutes(minutes ~/ 2),
                            budget == null
                                ? 'im Mittel'
                                : 'Budget ${formatMinutes(budget)}',
                          ),
                          _Stat(
                            'Intensiv',
                            '$intense',
                            'mind. 2 lockere Tage dazwischen',
                            color: c.alert,
                          ),
                          _Stat('Ruhetage', '$rest', 'bewusst frei'),
                          if (open > 0)
                            _Stat(
                              'Offen',
                              '$open',
                              'noch nicht geplant',
                              color: c.warn,
                            ),
                        ],
                      ),
                      const SizedBox(height: Gap.m),
                      Wrap(
                        spacing: Gap.s,
                        runSpacing: Gap.xs,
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
                              icon: const Icon(
                                Icons.analytics_outlined,
                                size: 17,
                              ),
                              label: const Text('Wochenauswertung'),
                            ),
                          FilterChip(
                            avatar: const Icon(Icons.downhill_skiing, size: 17),
                            label: const Text('Viel klassisch laufen'),
                            tooltip:
                                'Auf Schnee plant der Coach in der Grundlagenphase 2 von 3 Skitagen klassisch, '
                                'in der Wettkampfvorbereitung abwechselnd.',
                            selected: store.classicPreferred(athlete),
                            selectedColor: c.accent.withValues(alpha: .18),
                            side: BorderSide(
                              color: store.classicPreferred(athlete)
                                  ? c.accent
                                  : c.line,
                            ),
                            onSelected: (v) {
                              store.setClassicPreferred(athlete, v);
                              refresh(() {});
                            },
                          ),
                          if (store.cycleOn(athlete, day) != null ||
                              !store.cycleAdapt(athlete))
                            FilterChip(
                              avatar: const Icon(
                                Icons.water_drop_outlined,
                                size: 17,
                              ),
                              label: const Text('Zyklusangepasst planen'),
                              tooltip:
                                  'An den ersten beiden Tagen der Menstruation plant der Coach keine harte Einheit. '
                                  'Zyklusdaten aus Garmin oder deinen Einträgen.',
                              selected: store.cycleAdapt(athlete),
                              selectedColor: c.lactate.withValues(alpha: .16),
                              side: BorderSide(
                                color: store.cycleAdapt(athlete)
                                    ? c.lactate
                                    : c.line,
                              ),
                              onSelected: (v) {
                                store.setCycleAdapt(athlete, v);
                                refresh(() {});
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: Gap.s),
                      DayExceptionBar(
                        store: store,
                        athlete: athlete,
                        today: day,
                        onChanged: () => refresh(() {}),
                      ),
                      for (final MapEntry(key: monday, value: days)
                          in weeks.entries) ...[
                        const SizedBox(height: Gap.l),
                        _WeekCard(
                          label: monday == day.weekStart
                              ? 'Diese Woche'
                              : monday == day.weekStart.addDays(7)
                              ? 'Nächste Woche'
                              : 'Übernächste Woche',
                          monday: monday,
                          days: days,
                          today: day,
                          narrow: narrow,
                          history: (d) => store.plan.history(athlete, d),
                          cycle: (d) => store.cycleOn(athlete, d),
                          exception: (d) => switch (store.dayException(
                            athlete,
                            d,
                          )) {
                            final e? => e.note.isEmpty ? 'Ausnahme' : e.note,
                            null => null,
                          },
                          onSchedule: onSchedule,
                          recovery: (d) => recovery[d] ?? const [],
                          onPlanRecovery: onPlanRecovery,
                          onCompleteRecovery: onCompleteRecovery,
                          onAlternative: (d) async {
                            if (await showAlternatives(
                              context,
                              store: store,
                              athlete: athlete,
                              day: d,
                            )) {
                              refresh(() {});
                            }
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.note, {this.color});
  final String label, value, note;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 150),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: xcSurface(c, radius: Radii.card - 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label.toUpperCase(), style: XcType.label(c)),
          const SizedBox(height: 2),
          Text(value, style: XcType.figure(c, size: 22, color: color ?? c.ink)),
          Text(note, style: XcType.small(c).copyWith(fontSize: 12)),
        ],
      ),
    );
  }
}

class _WeekCard extends StatelessWidget {
  const _WeekCard({
    required this.label,
    required this.monday,
    required this.days,
    required this.today,
    required this.narrow,
    required this.history,
    required this.onSchedule,
    required this.onAlternative,
    this.cycle,
    this.exception,
    this.recovery,
    this.onPlanRecovery,
    this.onCompleteRecovery,
  });

  final List<RecoveryUnitView> Function(CalendarDay)? recovery;
  final void Function(CalendarDay, RecoveryUnitView)? onPlanRecovery;
  final ValueChanged<String>? onCompleteRecovery;

  /// XC-TAG-1: the exception of a day, if any («Urlaub · Loipe 2 h 30»).
  final String? Function(CalendarDay)? exception;

  /// Cycle day and phase of a day, for cycle-aware planning.
  final ({int day, String phase, bool predicted})? Function(CalendarDay)? cycle;
  final String label;
  final CalendarDay monday;
  final List<PlanDay> days;
  final CalendarDay today;
  final bool narrow;
  final List<PlanDay> Function(CalendarDay) history;
  final ValueChanged<CalendarDay> onSchedule;
  final ValueChanged<PlanDay> onAlternative;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final sunday = monday.addDays(6);
    final minutes = days.fold(0, (a, d) => a + (d.isRest ? 0 : d.minutes));
    final hard = days.where((d) => d.intense).length;
    final rest = days.where((d) => d.isRest).length;
    final longest = days.fold(0, (a, d) => d.minutes > a ? d.minutes : a);
    // Changes are summed up here; the details sit in each expanded day.
    final changedOn = <CalendarDay, int>{};
    for (final d in days) {
      if (d.revision > 1 && d.changeNote != null && !d.day.isBefore(today)) {
        changedOn.update(d.computedFor, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    return Container(
      decoration: xcSurface(c, radius: Radii.card),
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, Gap.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: Gap.m,
            runSpacing: Gap.xs,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text(label, style: XcType.section(c)),
              Text(
                '${monday.day}.${monday.month}. – ${sunday.day}.${sunday.month}.',
                style: XcType.small(c),
              ),
              Text(
                '${formatMinutes(minutes)} · $hard intensiv · $rest Ruhetag${rest == 1 ? '' : 'e'}',
                style: XcType.number(c),
              ),
              for (final e in changedOn.entries)
                Text(
                  '${e.value} ${e.value == 1 ? 'Tag' : 'Tage'} am ${e.key.day}.${e.key.month}. angepasst',
                  style: XcType.small(c).copyWith(color: c.warn),
                ),
            ],
          ),
          const SizedBox(height: Gap.s),
          // Mini timeline: one bar per day, height = planned minutes.
          SizedBox(
            height: 64,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: () {
                        final d = days
                            .where((x) => x.day == monday.addDays(i))
                            .firstOrNull;
                        final tone = d == null ? c.line : planTone(d, c);
                        final h = d == null || d.isRest || longest == 0
                            ? 4.0
                            : 8 + 30 * d.minutes / longest;
                        return Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              height: h,
                              decoration: BoxDecoration(
                                color: d == null
                                    ? c.surfaceMuted
                                    : tone.withValues(
                                        alpha: d.day.isBefore(today) ? .35 : .9,
                                      ),
                                borderRadius: BorderRadius.circular(4),
                                border: d?.day == today
                                    ? Border.all(color: c.ink, width: 1.5)
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              weekdayOf(monday.addDays(i)).substring(0, 2),
                              style: XcType.small(c).copyWith(
                                fontSize: 11,
                                fontWeight: d?.day == today
                                    ? FontWeight.w800
                                    : null,
                              ),
                            ),
                          ],
                        );
                      }(),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Gap.s),
          for (final (i, d) in days.indexed) ...[
            if (i > 0) Divider(height: 1, color: c.line),
            _PlanDayRow(
              key: ValueKey('plan-${d.day.key}'),
              day: d,
              isToday: d.day == today,
              narrow: narrow,
              history: () => history(d.day),
              onSchedule: () => onSchedule(d.day),
              onAlternative: d.day.isBefore(today)
                  ? null
                  : () => onAlternative(d),
              cycle: cycle?.call(d.day),
              exception: exception?.call(d.day),
            ),
            for (final unit
                in recovery?.call(d.day) ?? const <RecoveryUnitView>[])
              Padding(
                padding: const EdgeInsets.only(left: 56, right: 4),
                child: RecoveryUnitTile(
                  key: ValueKey(
                    'plan-recovery-${d.day.key}-${unit.session.id}',
                  ),
                  unit: unit,
                  onPlan: onPlanRecovery == null || d.day.isBefore(today)
                      ? null
                      : () => onPlanRecovery!(d.day, unit),
                  onComplete: onCompleteRecovery == null
                      ? null
                      : () => onCompleteRecovery!(unit.plannedWorkoutId!),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, this.color, {this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class _PlanDayRow extends StatefulWidget {
  const _PlanDayRow({
    super.key,
    required this.day,
    required this.isToday,
    required this.narrow,
    required this.history,
    required this.onSchedule,
    this.onAlternative,
    this.cycle,
    this.exception,
  });
  final ({int day, String phase, bool predicted})? cycle;
  final String? exception;
  final PlanDay day;
  final bool isToday, narrow;
  final List<PlanDay> Function() history;
  final VoidCallback onSchedule;
  final VoidCallback? onAlternative;

  @override
  State<_PlanDayRow> createState() => _PlanDayRowState();
}

class _PlanDayRowState extends State<_PlanDayRow> {
  bool open = false, more = false;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = widget.day;
    final tone = planTone(d, c);
    final date = d.day;
    final targets = mainTargetSummary(d.targets);
    final changed = d.revision > 1 && d.changeNote != null;
    final studies = studiesFor(d);
    final intensityLabel = d.isRest
        ? 'Ruhetag'
        : d.isUnplanned
        ? 'Offen'
        : (d.intensity ?? '');
    return Container(
      color: widget.isToday ? c.accent.withValues(alpha: .07) : null,
      child: InkWell(
        onTap: () => setState(() => open = !open),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    // "Heute" in large system text still fits on one line.
                    width: MediaQuery.textScalerOf(
                      context,
                    ).scale(52).clamp(52.0, 70.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        XcFitText(
                          widget.isToday
                              ? 'Heute'
                              : weekdayOf(date).substring(0, 2),
                          style: XcType.number(c).copyWith(
                            color: widget.isToday ? c.accent : c.ink,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${date.day}.${date.month}.',
                          style: XcType.small(c).copyWith(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: .14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      d.isRest ? Icons.bedtime_outlined : sportIcon(d.modality),
                      size: 19,
                      color: tone,
                    ),
                  ),
                  const SizedBox(width: Gap.s + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        XcFitText(
                          d.title,
                          style: XcType.number(c).copyWith(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: d.isRest ? c.muted : c.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (!d.isRest && !d.isUnplanned)
                              _Chip(
                                formatMinutes(d.minutes),
                                tone,
                                icon: Icons.schedule,
                              ),
                            if (intensityLabel.isNotEmpty && !d.isRest)
                              _Chip(intensityLabel, tone),
                            if (d.modality != null && !d.isRest)
                              _Chip(d.modality!, c.muted),
                            if (d.fixed) _Chip('selbst eingetragen', c.power),
                            if (widget.exception case final e?)
                              _Chip(e, c.accent, icon: Icons.beach_access),
                            if (widget.cycle case final z?)
                              _Chip(
                                'Zyklustag ${z.day} · ${z.phase}',
                                c.lactate,
                                icon: Icons.water_drop_outlined,
                              ),
                          ],
                        ),
                        if (d.description case final w?) ...[
                          const SizedBox(height: 4),
                          Text(
                            w.main,
                            maxLines: open ? null : 2,
                            overflow: open ? null : TextOverflow.ellipsis,
                            style: XcType.small(c).copyWith(color: c.ink),
                          ),
                        ],
                        if (targets != null && targets.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            targets,
                            style: XcType.small(c).copyWith(
                              color: c.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    color: c.muted,
                  ),
                ],
              ),
              if (open)
                Padding(
                  padding: EdgeInsets.only(
                    left: widget.narrow ? 0 : 100,
                    top: Gap.s,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (d.description case final w?) ...[
                        WorkoutDescriptionView(description: w, framed: false),
                        const SizedBox(height: 14),
                      ],
                      if (d.purpose != null || (d.reason ?? '').isNotEmpty) ...[
                        SectionLabel(
                          'Warum genau diese Einheit',
                          Icons.lightbulb_outline,
                          c,
                        ),
                        if (d.purpose != null)
                          Text(
                            d.purpose!,
                            style: XcType.number(c).copyWith(fontSize: 14.5),
                          ),
                        for (final r in _sentences(d.reason ?? ''))
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '• $r',
                              style: XcType.small(c).copyWith(color: c.ink),
                            ),
                          ),
                        const SizedBox(height: 14),
                      ],
                      SectionLabel(
                        'Auf welcher Basis',
                        Icons.dataset_outlined,
                        c,
                      ),
                      if (d.phase != null) _Line('Phase', d.phase!, c),
                      if (d.targets case final t?) ...[
                        for (final s in t.sources)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Text(
                              s,
                              style: XcType.small(
                                c,
                              ).copyWith(fontSize: 12.5, height: 1.35),
                            ),
                          ),
                        if (t.calibration != null)
                          Text(
                            'Nächster Schritt: ${t.calibration}',
                            style: XcType.small(
                              c,
                            ).copyWith(fontSize: 12.5, color: c.warn),
                          ),
                        const SizedBox(height: 14),
                        SectionLabel(
                          'So gehst du vor',
                          Icons.directions_run,
                          c,
                        ),
                        TrainingTargetsView(
                          targets: t,
                          framed: false,
                          showBasis: false,
                        ),
                      ],
                      if (studies.isNotEmpty || changed) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => setState(() => more = !more),
                            icon: Icon(
                              more ? Icons.expand_less : Icons.expand_more,
                              size: 18,
                            ),
                            label: Text(
                              [
                                if (studies.isNotEmpty) 'Studien',
                                if (changed) 'Änderungen',
                              ].join(' und '),
                            ),
                          ),
                        ),
                        if (more) ...[
                          if (studies.isNotEmpty) ...[
                            const SizedBox(height: Gap.s),
                            Text(
                              'GRUNDLAGE AUS STUDIEN',
                              style: XcType.label(c),
                            ),
                            for (final s in studies)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: '${s.cite}: ',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      TextSpan(text: '${s.finding} '),
                                      TextSpan(
                                        text: s.consequence,
                                        style: TextStyle(color: c.accent),
                                      ),
                                    ],
                                  ),
                                  style: XcType.small(c).copyWith(color: c.ink),
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Aus den Abstracts der Quellen in der Evidenzbasis; noch ohne fachliche Prüfung der Volltexte.',
                                style: XcType.small(c).copyWith(fontSize: 11.5),
                              ),
                            ),
                          ],
                          if (changed) ...[
                            const SizedBox(height: Gap.s),
                            Text('ÄNDERUNGEN', style: XcType.label(c)),
                            const SizedBox(height: 4),
                            Text(
                              d.changeNote!,
                              style: XcType.small(c).copyWith(color: c.warn),
                            ),
                            for (final old in widget.history().skip(1))
                              Text(
                                'Version ${old.revision} vom ${old.computedFor.day}.${old.computedFor.month}.: '
                                '${old.title}${old.minutes > 0 ? ' · ${formatMinutes(old.minutes)}' : ''}',
                                style: XcType.small(c).copyWith(fontSize: 12),
                              ),
                          ],
                        ],
                      ],
                      Wrap(
                        spacing: Gap.s,
                        children: [
                          if (widget.onAlternative != null)
                            TextButton.icon(
                              onPressed: widget.onAlternative,
                              icon: const Icon(Icons.swap_horiz, size: 17),
                              label: const Text('Alternative wählen'),
                            ),
                          TextButton.icon(
                            onPressed: widget.onSchedule,
                            icon: const Icon(
                              Icons.edit_calendar_outlined,
                              size: 17,
                            ),
                            label: const Text('Diesen Tag selbst planen'),
                          ),
                        ],
                      ),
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

/// «A. B. C.» → [A, B, C]; the coach's reasons as single points.
List<String> _sentences(String text) => [
  for (final p in text.split(RegExp(r'(?<=[.!?])\s+')))
    if (p.trim().isNotEmpty) p.trim(),
];

class _Line extends StatelessWidget {
  const _Line(this.label, this.text, this.c);
  final String label, text;
  final XcColors c;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          TextSpan(text: text),
        ],
      ),
      style: XcType.small(c).copyWith(color: c.ink),
    ),
  );
}
