/// The Plan tab: the stored coach plan for today and the next 13 days.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/planned_zones.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/ui/plan/plan_view_model.dart' show RecoveryUnitView;
import 'package:xc_coach/ui/recovery/recovery_unit_tile.dart';

import 'alternatives_sheet.dart';
import 'swap_sheet.dart';
import 'coach_plan.dart';
import 'coach_store.dart';
import 'day_exception_sheet.dart';
import 'plan_evidence.dart';
import 'season_arc_view.dart';
import 'targets_view.dart';
import 'today_home.dart';
import 'session_sheet.dart';
import 'unit_kind.dart';
import 'xc_design.dart';
import 'illness_appointment.dart';
import 'training_week_page.dart' show limitSentence;

/// Theme-aware color of a plan day (light and dark).
Color planTone(PlanDay d, XcColors c) => d.unit != null
    ? unitColor(d.unit!, c)
    : switch (d.kind) {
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
    this.onTrainingWeek,
    this.onEquipment,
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

  /// Einstellungen › Trainingswoche: Umfang, Zeiten, Steigerungsgrenze.
  final VoidCallback? onTrainingWeek;

  /// Einstellungen › Trainingsgeräte (XC-ROLLE-1).
  final VoidCallback? onEquipment;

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
    final budget = store.ownWeeklyMinutes(athlete);
    // XC-SAISON-1: the arc from this week to the goal.
    final arc = store.today.seasonArc(athlete);
    // XC-ZONEN-1: the planned intensity distribution per week.
    final coachDays = store.today.week(athlete, days: 14);
    String? zonesOf(CalendarDay monday) {
      final z = ZoneMinutes.ofDays(
        coachDays.where((d) => d.day.weekStart == monday),
      );
      return z.total == 0 ? null : z.label;
    }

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
                        [
                          '${formatMinutes(minutes)} in 14 Tagen',
                          '$intense intensiv',
                          '$rest Ruhetage',
                          if (open > 0) '$open offen',
                        ].join(' · '),
                        style: XcType.small(c),
                      ),
                      const SizedBox(height: Gap.s),
                      // XC-UMFANG-4: why this week holds what it holds,
                      // one tap from changing it.
                      _VolumeLine(
                        text: limitSentence(
                          store.today.weekVolume(athlete, day.weekStart),
                          budget,
                        ),
                        onTap: onTrainingWeek,
                      ),
                      // XC-ROLLE-1: a phone without history knows no
                      // device. Without this line the Ercolina stayed
                      // silently out of the plan (Jan, 30.11.2026).
                      if (onEquipment != null &&
                          store.equipmentUnknown(athlete)) ...[
                        const SizedBox(height: Gap.xs),
                        _VolumeLine(
                          valueKey: 'plan-equipment-hint',
                          icon: Icons.fitness_center,
                          text:
                              'Hast du eine Ercolina oder Rollski? Der Coach '
                              'plant nur ein, was du hast. Tippe hier und gib '
                              'deine Geräte an.',
                          onTap: onEquipment,
                        ),
                      ],
                      Text(
                        'Berechnet am ${computed.day}.${computed.month}.; jede neue Einheit passt die kommenden Tage an.',
                        style: XcType.small(c),
                      ),
                      const SizedBox(height: Gap.m),
                      Wrap(
                        spacing: Gap.s,
                        runSpacing: Gap.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () => onSchedule(day),
                            icon: const Icon(Icons.add, size: 17),
                            label: const Text('Eigene Einheit'),
                          ),
                          MenuAnchor(
                            menuChildren: [
                              MenuItemButton(
                                leadingIcon: const Icon(Icons.calendar_month),
                                onPressed: onCalendar,
                                child: const Text('Monatskalender'),
                              ),
                              if (onWeekDetail != null)
                                MenuItemButton(
                                  leadingIcon: const Icon(
                                    Icons.analytics_outlined,
                                  ),
                                  onPressed: onWeekDetail,
                                  child: const Text('Wochenauswertung'),
                                ),
                              if (onTrainingWeek != null)
                                MenuItemButton(
                                  leadingIcon: const Icon(
                                    Icons.date_range_outlined,
                                  ),
                                  onPressed: onTrainingWeek,
                                  child: const Text('Trainingswoche & Umfang'),
                                ),
                            ],
                            builder: (context, menu, _) => OutlinedButton.icon(
                              onPressed: () =>
                                  menu.isOpen ? menu.close() : menu.open(),
                              icon: const Icon(Icons.tune, size: 17),
                              label: const Text('Plan anpassen'),
                            ),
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
                      const SizedBox(height: Gap.l),
                      SeasonArcStrip(arc: arc, today: day),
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
                          purpose: arc.purposeOf(monday, short: true),
                          zones: zonesOf(monday),
                          days: days,
                          today: day,
                          narrow: narrow,
                          history: (d) => store.plan.history(athlete, d),
                          cycle: (d) => store.cycleOn(athlete, d),
                          notice: (d) => IllnessAppointmentNotice(
                            store: store,
                            athlete: athlete,
                            day: d,
                            onChanged: () => refresh(() {}),
                          ),
                          exception: (d) => switch (store.spanOn(athlete, d)) {
                            final s? => spanDayLabel(s, d),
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
                          // XC-TAUSCH-1: two days of the week swap.
                          onSwap: (d) async {
                            if (await showSwapDays(
                              context,
                              store: store,
                              athlete: athlete,
                              day: d.day,
                            )) {
                              refresh(() {});
                            }
                          },
                          swapped: (d) => switch (store.swapOn(athlete, d)) {
                            final s? => s.partnerOf(d),
                            null => null,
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

class _VolumeLine extends StatelessWidget {
  const _VolumeLine({
    required this.text,
    this.onTap,
    this.valueKey = 'plan-volume-line',
    this.icon = Icons.date_range_outlined,
  });
  final String text;
  final VoidCallback? onTap;
  final String valueKey;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return InkWell(
      key: ValueKey(valueKey),
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.chip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 10),
        decoration: BoxDecoration(
          color: c.accent.withValues(alpha: c.isDark ? .14 : .07),
          borderRadius: BorderRadius.circular(Radii.chip),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: c.accent),
            const SizedBox(width: Gap.s),
            Expanded(
              child: Text(text, style: XcType.small(c).copyWith(color: c.ink)),
            ),
            if (onTap != null) Icon(Icons.chevron_right, color: c.muted),
          ],
        ),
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
    this.onSwap,
    this.swapped,
    this.purpose,
    this.zones,
    this.cycle,
    this.exception,
    this.notice,
    this.recovery,
    this.onPlanRecovery,
    this.onCompleteRecovery,
  });

  final List<RecoveryUnitView> Function(CalendarDay)? recovery;
  final void Function(CalendarDay, RecoveryUnitView)? onPlanRecovery;
  final ValueChanged<String>? onCompleteRecovery;

  /// XC-TAG-1: the exception of a day, if any («Urlaub · Loipe 2 h 30»).
  final String? Function(CalendarDay)? exception;

  /// XC-KRANK-1: the advice on an entered race or own session the illness
  /// hits (empty without one).
  final Widget Function(CalendarDay)? notice;

  /// Cycle day and phase of a day, for cycle-aware planning.
  final ({int day, String phase, bool predicted})? Function(CalendarDay)? cycle;
  final String label;
  final CalendarDay monday;

  /// XC-SAISON-1: wozu die Woche im Bogen dient.
  final String? purpose;

  /// XC-ZONEN-1: geplante Verteilung unter LT1 / zwischen / über LT2.
  final String? zones;
  final List<PlanDay> days;
  final CalendarDay today;
  final bool narrow;
  final List<PlanDay> Function(CalendarDay) history;
  final ValueChanged<CalendarDay> onSchedule;
  final ValueChanged<PlanDay> onAlternative;
  final ValueChanged<PlanDay>? onSwap;

  /// XC-TAUSCH-1: the day a date is swapped with, if any.
  final CalendarDay? Function(CalendarDay)? swapped;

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
          if (zones != null)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text(
                'Intensität geplant: $zones (Zone 1 / 2 / 3, Zeit)',
                key: Key('week-zones-${monday.key}'),
                style: XcType.small(c),
              ),
            ),
          if (purpose != null)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text(
                purpose!,
                key: Key('week-purpose-${monday.key}'),
                style: XcType.small(c),
              ),
            ),
          const SizedBox(height: Gap.s),
          // Die Woche als Bild (Konzept 6.2): eine Säule je Tag, Höhe =
          // Minuten, Farbe = Platz, darüber die Minuten.
          SizedBox(
            height: 84,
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
                            : 8 + 34 * d.minutes / longest;
                        return Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (d != null && !d.isRest && d.minutes > 0)
                              XcFitText(
                                '${d.minutes}',
                                style: XcType.small(c).copyWith(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: d.day.isBefore(today)
                                      ? c.muted
                                      : c.ink,
                                ),
                              ),
                            const SizedBox(height: 2),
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
          if (<UnitKind>{
                for (final d in days)
                  if (d.unit case final u? when u != UnitKind.rest) u,
              }
              case final kinds when kinds.isNotEmpty) ...[
            const SizedBox(height: Gap.xs),
            Wrap(
              spacing: Gap.s,
              runSpacing: 2,
              children: [
                for (final k in UnitKind.values.where(kinds.contains))
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: unitColor(k, c),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        k.label,
                        style: XcType.small(c).copyWith(fontSize: 11),
                      ),
                    ],
                  ),
              ],
            ),
          ],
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
              onSwap: d.day.isBefore(today) || onSwap == null
                  ? null
                  : () => onSwap!(d),
              swappedWith: swapped?.call(d.day),
              cycle: cycle?.call(d.day),
              exception: exception?.call(d.day),
            ),
            if (notice != null && !d.day.isBefore(today))
              Padding(
                padding: const EdgeInsets.only(left: 56, right: 4),
                child: notice!(d.day),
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
          Icon(icon, size: 13, color: readableOn(color, context)),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              color: readableOn(color, context),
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
    this.onSwap,
    this.swappedWith,
    this.cycle,
    this.exception,
  });
  final VoidCallback? onSwap;

  /// XC-TAUSCH-1: the day this one is swapped with.
  final CalendarDay? swappedWith;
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
    final sheet = SessionSheet.ofDay(d);
    final targets = sheet.summary;
    final firstHow = sheet.how?.split(RegExp(r'(?<=[.!?])\s+')).first;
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
                          displayTitle(d.title),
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
                            // Locker steht schon in der Intensität.
                            if (d.unit case final u?
                                when u != UnitKind.rest &&
                                    u != UnitKind.easy &&
                                    !d.isUnplanned)
                              UnitChip(u),
                            if (!d.isRest && !d.isUnplanned)
                              _Chip(
                                d.second == null
                                    ? formatMinutes(d.minutes)
                                    : '${formatMinutes(d.mainMinutes)} + '
                                          '${formatMinutes(d.second!.minutes)}',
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
                        // Zugeklappt: ein Satz und die Hauptzeile. Aufgeklappt
                        // steht beides unten, also hier nicht noch einmal.
                        if (!open && firstHow != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            firstHow,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: XcType.small(c).copyWith(color: c.ink),
                          ),
                        ],
                        if (d.second case final s?) ...[
                          const SizedBox(height: 4),
                          Text(
                            key: ValueKey('plan-second-${d.day.key}'),
                            'Zweiteinheit ${s.time.toLowerCase()}'
                            '${s.fasted ? ', nüchtern' : ''}: ${s.title} · '
                            '${formatMinutes(s.minutes)} locker',
                            style: XcType.small(c).copyWith(
                              color: c.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        if (!open && targets != null && targets.isNotEmpty) ...[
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
                      if (!d.isRest && !d.isUnplanned)
                        SessionSheetView(sheet: sheet)
                      else if ((d.reason ?? '').isNotEmpty)
                        Text(
                          d.reason!,
                          style: XcType.small(c).copyWith(color: c.ink),
                        ),
                      if (d.second case final s?) ...[
                        const SizedBox(height: 18),
                        SectionLabel(
                          'Zweiteinheit · ${s.time}'
                          '${s.fasted ? ' · nüchtern' : ''}',
                          Icons.wb_twilight,
                          c,
                        ),
                        Text(
                          '${s.title} · ${formatMinutes(s.minutes)}, immer '
                          'locker.',
                          style: XcType.small(
                            c,
                          ).copyWith(color: c.ink, fontWeight: FontWeight.w700),
                        ),
                        if (s.description != null) ...[
                          const SizedBox(height: 6),
                          SessionSheetView(
                            sheet: SessionSheet.of(
                              description: s.description,
                              targets: null,
                              unit: UnitKind.easy,
                              modality: s.modality,
                              title: s.title,
                              minutes: s.minutes,
                            ),
                          ),
                        ],
                      ],
                      const SizedBox(height: 8),
                      if (studies.isNotEmpty ||
                          changed ||
                          (d.targets?.sources.isNotEmpty ?? false)) ...[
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
                                if (d.targets?.sources.isNotEmpty ?? false)
                                  'Werte',
                                if (changed) 'Änderungen',
                              ].join(' · '),
                            ),
                          ),
                        ),
                        if (more) ...[
                          if (d.targets case final t?
                              when t.sources.isNotEmpty) ...[
                            const SizedBox(height: Gap.s),
                            Text(
                              'WORAUF DIE WERTE BERUHEN',
                              style: XcType.label(c),
                            ),
                            for (final src in t.sources)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  src,
                                  style: XcType.small(
                                    c,
                                  ).copyWith(fontSize: 12, height: 1.35),
                                ),
                              ),
                            if (t.calibration case final cal?)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'Genauer wird es so: $cal',
                                  style: XcType.small(
                                    c,
                                  ).copyWith(fontSize: 12, height: 1.35),
                                ),
                              ),
                          ],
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
                          if (widget.onSwap != null)
                            TextButton.icon(
                              key: ValueKey('swap-${date.key}'),
                              onPressed: widget.onSwap,
                              icon: const Icon(Icons.swap_vert, size: 17),
                              label: Text(
                                widget.swappedWith == null
                                    ? 'Tag tauschen'
                                    : 'Getauscht mit '
                                          '${weekdayOf(widget.swappedWith!).substring(0, 2)} '
                                          '${widget.swappedWith!.day}.${widget.swappedWith!.month}.',
                              ),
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
