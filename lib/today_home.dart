/// Home page with exactly three areas: today, the next days and the goal.
///
/// Profile, date and a compact data status sit on top. Load models, health
/// series and other analyses live in the Analyse tab.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/goal_feasibility.dart';
import 'package:xc_coach/ui/today/today_view_model.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'data_status.dart';
import 'targets_view.dart';
import 'workout_description_view.dart';
import 'workout_header.dart';

const _ink = Color(0xff172d29),
    _muted = Color(0xff526760),
    _lime = Color(0xffd8f170),
    _border = Color(0xffd7dfd9),
    _green = Color(0xff15745e),
    _blue = Color(0xff3c6e9a),
    _alert = Color(0xffa3402e),
    _warn = Color(0xff9a5b13),
    _paper = Color(0xfff3f5f0);

const weekdayNames = [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
];
const monthNames = [
  'Januar',
  'Februar',
  'März',
  'April',
  'Mai',
  'Juni',
  'Juli',
  'August',
  'September',
  'Oktober',
  'November',
  'Dezember',
];

String weekdayOf(CalendarDay d) =>
    weekdayNames[DateTime(d.year, d.month, d.day).weekday - 1];

/// «1 h 30 min», «45 min»; the one duration format of the app.
String formatMinutes(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

/// Color of a plan day, shared by preview, plan and calendar.
Color planColor(PlanDay d) => switch (d.kind) {
  PlanDayKind.rest => const Color(0xff8fa39a),
  PlanDayKind.unplanned => _warn,
  PlanDayKind.race => _alert,
  PlanDayKind.training =>
    d.intense
        ? _alert
        : d.minutes >= 90
        ? _blue
        : _green,
};

/// «1 h 30 min · Locker · kontrolliert», «Ruhetag», «Noch nicht geplant».
String planSummary(PlanDay d) => switch (d.kind) {
  PlanDayKind.rest => 'Ruhetag · bewusst ohne Training',
  PlanDayKind.unplanned => 'Noch nicht geplant',
  _ => [formatMinutes(d.minutes), ?d.intensity].join(' · '),
};

class TodayHome extends StatelessWidget {
  const TodayHome({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.day,
    required this.today,
    required this.onWorkout,
    required this.onPlan,
    required this.onGoals,
    required this.onStatus,
  });

  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final CanonicalToday today;
  final VoidCallback onWorkout, onPlan, onGoals, onStatus;

  @override
  Widget build(BuildContext context) {
    final plan = store.plan.days(athlete);
    final vm = TodayViewModel.fromDecision(
      decision: today.decision,
      state: today.state,
      availability: today.availability,
      athleteName: name,
    );
    final status = DataStatus.of(store, athlete, day);
    final reason = _firstSentence(today.decision.coachingReason);
    return ColoredBox(
      color: _paper,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 1000;
          final pad = box.maxWidth < 550 ? 16.0 : 28.0;
          final hero = WorkoutHeader(
            workout: vm,
            planNote: today.dayNote ?? reason,
            label: vm.isRestDay ? 'Ruhetag ansehen' : 'Training ansehen',
            onPressed: onWorkout,
          );
          final goal = _GoalCard(
            store: store,
            athlete: athlete,
            day: day,
            today: today,
            phase: plan.first.phase,
            onGoals: onGoals,
          );
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 20, pad, 30),
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1400),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '$name · ${weekdayOf(day)}, ${day.day}. ${monthNames[day.month - 1]} ${day.year}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _muted,
                              letterSpacing: .3,
                            ),
                          ),
                          _StatusChip(status: status, onTap: onStatus),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Heute',
                        style: TextStyle(
                          fontSize: box.maxWidth < 540 ? 32 : 40,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.5,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (wide)
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 2, child: hero),
                              const SizedBox(width: 14),
                              Expanded(child: goal),
                            ],
                          ),
                        )
                      else
                        hero,
                      if (plan.first.description case final w?) ...[
                        const SizedBox(height: 14),
                        WorkoutDescriptionView(
                          key: const ValueKey('today-description'),
                          description: w,
                        ),
                      ],
                      if (plan.first.targets case final t?) ...[
                        const SizedBox(height: 14),
                        TrainingTargetsView(
                          key: const ValueKey('today-targets'),
                          targets: t,
                        ),
                      ],
                      const SizedBox(height: 14),
                      _NextDays(
                        days: plan.skip(1).take(7).toList(),
                        compact: box.maxWidth < 760,
                        onPlan: onPlan,
                      ),
                      if (!wide) ...[const SizedBox(height: 14), goal],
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

  static String? _firstSentence(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    final end = RegExp(r'[.!?](\s|$)').firstMatch(t);
    final s = end == null ? t : t.substring(0, end.start + 1);
    return s.length > 180 ? '${s.substring(0, 177)} …' : s;
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status, required this.onTap});
  final DataStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = status.gaps.isEmpty ? _green : _warn;
    return Semantics(
      button: true,
      label: 'Datenstatus: ${status.headline}. Details öffnen',
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: .35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                status.gaps.isEmpty
                    ? Icons.check_circle_outline
                    : Icons.info_outline,
                size: 15,
                color: color,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  status.headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 15, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

class _NextDays extends StatelessWidget {
  const _NextDays({
    required this.days,
    required this.compact,
    required this.onPlan,
  });
  final List<PlanDay> days;
  final bool compact;
  final VoidCallback onPlan;

  @override
  Widget build(BuildContext context) {
    final total = days.fold(0, (a, d) => a + (d.isRest ? 0 : d.minutes));
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.view_week_outlined, size: 18, color: _green),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Die nächsten Tage',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                    letterSpacing: -.4,
                  ),
                ),
              ),
              Text(
                '${formatMinutes(total)} in 7 Tagen',
                style: const TextStyle(fontSize: 12.5, color: _muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (compact)
            for (final d in days) _DayRow(day: d)
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, d) in days.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: _DayTile(day: d)),
                ],
              ],
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onPlan,
              icon: const Icon(Icons.calendar_view_month, size: 17),
              label: const Text('14-Tage-Plan öffnen'),
            ),
          ),
        ],
      ),
    );
  }
}

class _DayTile extends StatelessWidget {
  const _DayTile({required this.day});
  final PlanDay day;

  @override
  Widget build(BuildContext context) {
    final color = planColor(day);
    final d = day.day;
    return Semantics(
      label:
          '${weekdayOf(d)} ${d.day}.${d.month}.: ${day.title}, ${planSummary(day)}',
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minHeight: 118),
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
          decoration: BoxDecoration(
            color: day.isUnplanned
                ? _warn.withValues(alpha: .05)
                : const Color(0xfff6f8f5),
            borderRadius: BorderRadius.circular(12),
            border: Border(top: BorderSide(color: color, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${weekdayOf(d).substring(0, 2)} ${d.day}.${d.month}.',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: _ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                day.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  color: day.isUnplanned ? _warn : _ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                day.kind == PlanDayKind.training || day.kind == PlanDayKind.race
                    ? formatMinutes(day.minutes)
                    : day.kind.label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.day});
  final PlanDay day;

  @override
  Widget build(BuildContext context) {
    final d = day.day;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(width: 3, height: 34, color: planColor(day)),
          const SizedBox(width: 10),
          SizedBox(
            width: 78,
            child: Text(
              '${weekdayOf(d).substring(0, 2)} ${d.day}.${d.month}.',
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
            ),
          ),
          Expanded(
            child: Text(
              day.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: day.isUnplanned ? _warn : _ink),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            day.kind == PlanDayKind.training || day.kind == PlanDayKind.race
                ? formatMinutes(day.minutes)
                : day.kind.label,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: planColor(day),
            ),
          ),
        ],
      ),
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.store,
    required this.athlete,
    required this.day,
    required this.today,
    required this.phase,
    required this.onGoals,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;
  final CanonicalToday today;
  final String? phase;
  final VoidCallback onGoals;

  @override
  Widget build(BuildContext context) {
    final goal = TrainingGoal.primary(
      store.goals
          .goalsOf(athlete)
          .where((g) => g.day == null || !g.day!.isBefore(day)),
      day,
    );
    final goalDay = goal?.day;
    final verdict = goal == null
        ? null
        : const GoalFeasibilityEngine().evaluateGoal(
            goal: goal,
            diagnostics: today.state.diagnostics,
          );
    const soft = Color(0xffc2d5ce);
    return Container(
      constraints: const BoxConstraints(minHeight: 218),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: const Color(0xff123b3c),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.flag_outlined, color: _lime, size: 19),
              SizedBox(width: 8),
              Text(
                'MEIN ZIEL',
                style: TextStyle(
                  color: _lime,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            goal?.name ?? 'Noch kein Wettkampfziel',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w700,
              letterSpacing: -.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            goal == null
                ? 'Lege Rennen, Datum, Distanz, Technik und Zielzeit fest. Der Coach plant danach.'
                : [
                    if (goalDay != null)
                      '${goalDay.day}. ${monthNames[goalDay.month - 1]} ${goalDay.year}',
                    goal.modality.label,
                    if (goal.distanceKm != null)
                      '${goal.distanceKm!.toStringAsFixed(goal.distanceKm! % 1 == 0 ? 0 : 1)} km',
                    if (goal.targetSeconds case final t?)
                      'Zielzeit ${t ~/ 3600}:${((t % 3600) ~/ 60).toString().padLeft(2, '0')} h',
                  ].join(' · '),
            style: const TextStyle(color: soft, fontSize: 14, height: 1.3),
          ),
          if (goalDay != null) ...[
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${day.daysUntil(goalDay)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -2,
                    height: 1,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Tage bis zum Rennen${phase == null ? '' : ' · Phase: $phase'}',
                    style: const TextStyle(color: soft, fontSize: 13),
                  ),
                ),
              ],
            ),
          ],
          if (verdict != null) ...[
            const SizedBox(height: 12),
            Text(
              'Einordnung: ${verdict.headline}',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              verdict.reasoning,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: soft, fontSize: 12.5, height: 1.3),
            ),
          ],
          if (goal?.id case final id?)
            if (store.platform.appState('xc.goal.$id.source') case final src?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Quelle: $src',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: soft,
                    fontSize: 11.5,
                    height: 1.3,
                  ),
                ),
              ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: onGoals,
            style: TextButton.styleFrom(foregroundColor: _lime),
            icon: const Icon(Icons.arrow_outward, size: 15),
            label: Text(goal == null ? 'Ziel anlegen' : 'Ziel ansehen'),
          ),
        ],
      ),
    );
  }
}
