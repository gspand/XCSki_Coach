/// Heute: five answers only. What do I train today (fully described), how
/// is my recovery, how high is my load, am I on course for my goal, and
/// what time would I race today. Everything else sits on [DevelopmentPage].
/// Every chart follows the card contract of [XcCard]; missing data is a
/// designed state, never a zero. See docs/DASHBOARD_DATA_MAP.md.
library;

import 'package:clock/clock.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/intelligence/load/ewma_load_tracker.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/goal_feasibility.dart';

import 'alternatives_sheet.dart';
import 'swap_sheet.dart';
import 'coach_plan.dart';
import 'coach_store.dart';
import 'data_status.dart';
import 'form_compare.dart';
import 'garmin_personal.dart';
import 'health_trend.dart';
import 'overview_insights.dart';
import 'performance_profile.dart';
import 'plan_actual.dart';
import 'today_done_card.dart';
import 'today_feeling.dart';
import 'illness_appointment.dart';
import 'plan_evidence.dart';
import 'race_estimate.dart';
import 'race_forecast_card.dart';
import 'steiralauf_results.dart';
import 'targets_view.dart';
import 'today_home.dart';
import 'training_targets.dart';
import 'week_review_card.dart';
import 'xc_design.dart';
import 'lactate_training.dart';
import 'goal_forecast.dart';
import 'load_analysis.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_coach/ui/ercolina/goal_outlook_widgets.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart'
    show formatWeeklyHours;

class OverviewPage extends StatefulWidget {
  const OverviewPage({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.day,
    required this.today,
    required this.onWorkout,
    required this.onPlan,
    required this.onDiary,
    required this.onAnalysis,
    required this.onGoals,
    required this.onStatus,
    required this.onDiagnostics,
    required this.onGarmin,
    this.onRecovery,
    this.onLoad,
    this.onOpenSession,
    this.onChanged,
  });

  /// XC-KRANK-1: an entry on Heute (mood, ill, day off) changed the plan;
  /// null: the page recalculates itself.
  final VoidCallback? onChanged;

  /// Opens the full analysis of a recording (Heute after the training).
  final ValueChanged<NormalizedSession>? onOpenSession;

  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final CanonicalToday today;
  final VoidCallback onWorkout,
      onPlan,
      onDiary,
      onAnalysis,
      onGoals,
      onStatus,
      onDiagnostics,
      onGarmin;

  /// Opens the full recovery analysis; falls back to Garmin.
  final VoidCallback? onRecovery;

  /// Opens the full load analysis; falls back to Analyse.
  final VoidCallback? onLoad;

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  bool targetsOpen = false;

  /// Everything below the five answers, on its own page. Tab switches
  /// close it first, so the athlete never lands under a pushed page.
  void _development() {
    final w = widget;
    final nav = Navigator.of(context);
    VoidCallback back(VoidCallback f) => () {
      nav.pop();
      f();
    };
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => DevelopmentPage(
          config: OverviewPage(
            store: w.store,
            athlete: w.athlete,
            name: w.name,
            day: w.day,
            today: w.today,
            onWorkout: back(w.onWorkout),
            onPlan: back(w.onPlan),
            onDiary: back(w.onDiary),
            onAnalysis: back(w.onAnalysis),
            onGoals: w.onGoals,
            onStatus: w.onStatus,
            onDiagnostics: w.onDiagnostics,
            onGarmin: w.onGarmin,
            onRecovery: w.onRecovery,
            onLoad: w.onLoad,
            onOpenSession: w.onOpenSession,
            onChanged: w.onChanged,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final plan = widget.store.plan.days(widget.athlete);
    final status = DataStatus.of(widget.store, widget.athlete, widget.day);
    final answers = FiveAnswers.of(
      widget.store,
      widget.athlete,
      widget.day,
      widget.today,
      c,
    );
    return ColoredBox(
      color: c.page,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final pad = w < 600 ? Gap.m : Gap.l;
          final inner = math.min(1200.0, w - 2 * pad);
          final cols = inner >= 1000 ? 4 : (inner >= 600 ? 2 : 1);
          DayPlanActual? actual;
          try {
            actual = planActual(
              widget.store,
              widget.athlete,
              widget.day,
              days: 1,
            ).first;
          } on Object {
            actual = null;
          }
          final open = widget.onOpenSession;
          final Widget today =
              actual != null && actual.units.isNotEmpty && open != null
              ? TodayDoneCard(
                  store: widget.store,
                  athlete: widget.athlete,
                  actual: actual,
                  onOpen: open,
                )
              : _TodayCard(
                  day: plan.first,
                  store: widget.store,
                  athlete: widget.athlete,
                  today: widget.today,
                  open: targetsOpen,
                  onToggle: () => setState(() => targetsOpen = !targetsOpen),
                  onWorkout: widget.onWorkout,
                  onAlternative: () async {
                    if (await showAlternatives(
                          context,
                          store: widget.store,
                          athlete: widget.athlete,
                          day: plan.first,
                        ) &&
                        mounted) {
                      setState(() {});
                    }
                  },
                  // XC-TAUSCH-1: today's session on another day of the week.
                  onSwap: () async {
                    if (await showSwapDays(
                          context,
                          store: widget.store,
                          athlete: widget.athlete,
                          day: plan.first.day,
                        ) &&
                        mounted) {
                      setState(() {});
                    }
                  },
                  width: inner,
                );
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, Gap.l, pad, Gap.xl),
            children: [
              Center(
                child: SizedBox(
                  width: inner,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${widget.name} · ${weekdayOf(widget.day)}, ${widget.day.day}. ${monthNames[widget.day.month - 1]} ${widget.day.year}',
                        style: XcType.small(
                          c,
                        ).copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: Gap.xs),
                      Text(
                        'Heute',
                        style: XcType.title(
                          c,
                        ).copyWith(fontSize: w < 540 ? 30 : 36),
                      ),
                      // Only a gap is worth the athlete's attention; the
                      // full data status lives in the menu.
                      if (status.gaps.isNotEmpty) ...[
                        const SizedBox(height: Gap.s),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _StatusChip(
                            status: status,
                            onTap: widget.onStatus,
                          ),
                        ),
                      ],
                      const SizedBox(height: Gap.m),
                      // XC-KRANK-1: one tap for how the day feels, above
                      // the session it changes.
                      TodayFeeling(
                        store: widget.store,
                        athlete: widget.athlete,
                        day: widget.day,
                        onChanged:
                            widget.onChanged ??
                            () {
                              widget.store.today.invalidate(widget.athlete);
                              if (mounted) setState(() {});
                            },
                      ),
                      const SizedBox(height: Gap.s),
                      // XC-KRANK-1: an entered race or own session the
                      // illness hits – the coach advises, the athlete decides.
                      IllnessAppointmentNotice(
                        store: widget.store,
                        athlete: widget.athlete,
                        day: widget.day,
                        onChanged:
                            widget.onChanged ??
                            () {
                              widget.store.today.invalidate(widget.athlete);
                              if (mounted) setState(() {});
                            },
                      ),
                      today,
                      const SizedBox(height: Gap.m),
                      _Grid(
                        cols: cols,
                        children: [
                          _AnswerCard(
                            answer: answers.recovery,
                            onTap: widget.onRecovery ?? widget.onGarmin,
                          ),
                          _AnswerCard(
                            answer: answers.load,
                            onTap: widget.onLoad ?? widget.onAnalysis,
                          ),
                          _AnswerCard(
                            answer: answers.course,
                            onTap: answers.hasGoal
                                ? _development
                                : widget.onGoals,
                          ),
                          _AnswerCard(
                            answer: answers.time,
                            onTap: answers.hasGoal
                                ? _development
                                : widget.onGoals,
                          ),
                        ],
                      ),
                      const SizedBox(height: Gap.l),
                      Material(
                        type: MaterialType.transparency,
                        child: Ink(
                          decoration: xcSurface(c),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Radii.card),
                            ),
                            leading: Icon(
                              Icons.insights_outlined,
                              color: c.accent,
                            ),
                            title: const Text('Ziel & Entwicklung'),
                            subtitle: const Text(
                              'Prognose, Leistungsprofil, Verläufe, Laktat und Messungen',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: _development,
                          ),
                        ),
                      ),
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

/// The detail page behind «Bin ich auf Kurs?» and «Zeit heute»: goal,
/// key figures, profile, forecast and every development chart.
class DevelopmentPage extends StatefulWidget {
  const DevelopmentPage({super.key, required this.config});
  final OverviewPage config;

  @override
  State<DevelopmentPage> createState() => _DevelopmentPageState();
}

/// One answer on the home screen: the question, a short verdict in its
/// colour and one line with the numbers behind it.
class Answer {
  const Answer(this.question, this.verdict, this.detail, this.tone, this.icon);
  final String question, verdict, detail;
  final Color tone;
  final IconData icon;
}

/// The four answers next to today's unit: recovery, load, course and the
/// race time today. Each comes from the same model as its detail page.
class FiveAnswers {
  const FiveAnswers(
    this.recovery,
    this.load,
    this.course,
    this.time,
    this.hasGoal,
  );
  final Answer recovery, load, course, time;
  final bool hasGoal;

  static FiveAnswers of(
    CoachStore store,
    String athlete,
    CalendarDay day,
    CanonicalToday today,
    XcColors c,
  ) {
    // Erholung: objective status from HRV, resting pulse and sleep.
    final garmin = GarminArchive(store, athlete);
    double? last(HealthMeasure m) {
      final v = m.series(garmin, day, days: 2);
      return v[1] ?? v[0];
    }

    final hrv = last(HealthMeasure.hrv);
    final pulse = last(HealthMeasure.pulse);
    final sleep = last(HealthMeasure.sleep);
    final (rLabel, rTone) = switch (today.objectiveRecovery?.status ??
        ObjectiveRecoveryStatus.unknown) {
      ObjectiveRecoveryStatus.normal => ('Gut erholt', c.ok),
      ObjectiveRecoveryStatus.strained => ('Erhöht belastet', c.warn),
      ObjectiveRecoveryStatus.severe => ('Deutlich belastet', c.alert),
      ObjectiveRecoveryStatus.unknown => ('Noch keine Basis', c.muted),
    };
    final rDetail = [
      if (hrv != null) 'HRV ${deNumber(hrv)} ms',
      if (pulse != null) 'Ruhepuls ${deNumber(pulse)}',
      if (sleep != null) 'Schlaf ${deNumber(sleep / 3600, 1)} h',
    ];
    final recovery = Answer(
      'ERHOLUNG',
      rLabel,
      rDetail.isEmpty
          ? 'Keine Garmin-Werte der letzten Nacht.'
          : rDetail.join(' · '),
      rTone,
      Icons.bedtime_outlined,
    );

    // Belastung: form (fitness − fatigue) and the acute:chronic ratio.
    final la = LoadAnalysis.of(store, athlete, day, today, LoadRange.weeks4);
    final s = la.latest;
    final form = s == null ? null : la.formOf(s);
    final zone = form == null ? null : loadFormZone(form, c);
    final ratio = la.states.isEmpty ? null : la.acwrAt(la.states.length - 1);
    final week = la.weeks.isEmpty ? null : la.weeks.last;
    final load = Answer(
      'BELASTUNG',
      zone?.$1.split(' · ').first ?? 'Noch offen',
      [
        if (form != null)
          'Form ${form >= 0 ? '+' : '−'}${deNumber(form.abs())} %',
        if (ratio != null) 'akut:chronisch ${deNumber(ratio, 2)}',
        if (week != null) 'Woche ${deNumber(week.hours, 1)} h',
      ].join(' · ').ifEmpty('Noch keine Lastreihe.'),
      zone == null || zone.$2 == c.muted ? c.ink : zone.$2,
      Icons.speed_outlined,
    );

    // Kurs und Zeit: the main race goal ahead.
    final goal = TrainingGoal.primary(
      store.goals
          .goalsOf(athlete)
          .where((g) => g.day == null || !g.day!.isBefore(day)),
      day,
    );
    if (goal == null) {
      return FiveAnswers(
        recovery,
        load,
        Answer(
          'AUF KURS?',
          'Noch kein Ziel',
          'Rennen, Datum, Distanz und Zielzeit festlegen.',
          c.muted,
          Icons.flag_outlined,
        ),
        Answer(
          'ZEIT HEUTE',
          '—',
          'Mit einem Langlaufziel schätzt der Coach deine Zeit.',
          c.muted,
          Icons.timer_outlined,
        ),
        false,
      );
    }
    final km = goal.distanceKm;
    final days = goal.day == null ? null : day.daysUntil(goal.day!);
    final until = days == null ? goal.name : '${goal.name} · in $days Tagen';
    final outlook = goalOutlookSource(store, athlete)(
      goal,
      store.goals.availabilityOf(athlete) ?? WeeklyAvailability.standard,
      goal.targetSeconds,
    );
    final course = switch (outlook) {
      null => Answer(
        'AUF KURS?',
        'Noch keine Prognose',
        '$until · es fehlt ein Rennen oder schnelles Skitraining (ab 15 km).',
        c.muted,
        Icons.flag_outlined,
      ),
      final o when o.targetSeconds == null => Answer(
        'AUF KURS?',
        'Renntag ${hoursMinutes(o.raceDay.seconds)} h',
        '$until · ohne Zielzeit',
        c.ink,
        Icons.flag_outlined,
      ),
      final o => Answer(
        'AUF KURS?',
        o.targetOutOfReach
            ? 'Zielzeit außer Reichweite'
            : o.needsMoreHours
            ? 'Knapp: mehr Stunden nötig'
            : 'Auf Kurs',
        '$until · Renntag ${hoursMinutes(o.raceDay.seconds)} h, Ziel ${hoursMinutes(o.targetSeconds!)} h'
            '${o.needsMoreHours ? ' · braucht ca. ${formatWeeklyHours(o.requiredWeeklyHours!)}/Wo' : ''}',
        o.targetOutOfReach ? c.alert : (o.needsMoreHours ? c.warn : c.ok),
        Icons.flag_outlined,
      ),
    };
    final estimate = km == null || goal.modality.sportKey != 'langlauf'
        ? null
        : RaceEstimate.of(
            store,
            athlete,
            distanceKm: km,
            targetSeconds: goal.targetSeconds,
          );
    final time = estimate == null
        ? Answer(
            'ZEIT HEUTE',
            '—',
            km == null
                ? 'Für eine Zeit braucht das Ziel eine Distanz.'
                : 'Noch kein Rennen oder schnelles Skitraining auf Schnee aus 18 Monaten.',
            c.muted,
            Icons.timer_outlined,
          )
        : Answer(
            'ZEIT HEUTE · ${deNumber(km!)} KM',
            '${RaceEstimate.clock(estimate.seconds)} h',
            estimate.gapSeconds == null
                ? 'aus deiner Form · Basis ${estimate.basisLabel.split(':').first}'
                : estimate.gapSeconds! <= 0
                ? 'Zielzeit ${RaceEstimate.clock(estimate.targetSeconds!)} h heute schon drin'
                : '${(estimate.gapSeconds! / 60).round()} min langsamer als die Zielzeit ${RaceEstimate.clock(estimate.targetSeconds!)} h',
            estimate.gapSeconds == null
                ? c.ink
                : estimate.gapSeconds! <= 0
                ? c.ok
                : (estimate.gapPercent! <= 4 ? c.warn : c.alert),
            Icons.timer_outlined,
          );
    return FiveAnswers(recovery, load, course, time, true);
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

class _AnswerCard extends StatelessWidget {
  const _AnswerCard({required this.answer, required this.onTap});
  final Answer answer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = answer;
    return Semantics(
      button: true,
      label: '${a.question}: ${a.verdict}. ${a.detail}',
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.card),
            onTap: onTap,
            child: Ink(
              decoration: xcSurface(c),
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.s, Gap.m),
              child: Row(
                children: [
                  XcIconBadge(
                    a.icon,
                    color: a.tone == c.ink ? c.accent : a.tone,
                    size: 40,
                  ),
                  const SizedBox(width: Gap.m - 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(a.question, style: XcType.label(c)),
                        const SizedBox(height: 2),
                        Text(
                          a.verdict,
                          style: XcType.title(c).copyWith(
                            fontSize: 21,
                            color: a.tone,
                            letterSpacing: -.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(a.detail, style: XcType.small(c)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: c.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DevelopmentPageState extends State<DevelopmentPage> {
  OverviewPage get cfg => widget.config;

  Period period = Period.weeks12;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final plan = cfg.store.plan.days(cfg.athlete);
    final mainGoal = TrainingGoal.primary(
      cfg.store.goals
          .goalsOf(cfg.athlete)
          .where((g) => g.day == null || !g.day!.isBefore(cfg.day)),
      cfg.day,
    );
    final goalKm = mainGoal?.distanceKm;
    final skiGoal = goalKm != null && mainGoal!.modality.sportKey == 'langlauf';
    final estimate = skiGoal
        ? RaceEstimate.of(
            cfg.store,
            cfg.athlete,
            distanceKm: goalKm,
            targetSeconds: mainGoal.targetSeconds,
          )
        : null;
    final steiralaufGoal =
        skiGoal &&
        mainGoal.name.toLowerCase().contains('steiralauf') &&
        goalKm == 50;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ziel & Entwicklung'),
        actions: [
          TextButton(onPressed: cfg.onGoals, child: const Text('Ziele')),
        ],
      ),
      body: ColoredBox(
        color: c.page,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final pad = w < 600 ? Gap.m : Gap.l;
            final inner = math.min(1440.0, w - 2 * pad);
            final cols = inner >= 1100 ? 3 : (inner >= 700 ? 2 : 1);
            Widget grid(List<Widget> cards) =>
                _Grid(cols: cols, children: cards);
            final goal = _GoalCard(
              store: cfg.store,
              athlete: cfg.athlete,
              day: cfg.day,
              today: cfg.today,
              phase: plan.first.phase,
              onGoals: cfg.onGoals,
            );
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, Gap.l, pad, Gap.xl),
              children: [
                Center(
                  child: SizedBox(
                    width: inner,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        goal,
                        const SizedBox(height: Gap.m),
                        KeyFigures(
                          store: cfg.store,
                          athlete: cfg.athlete,
                          day: cfg.day,
                          today: cfg.today,
                          estimate: estimate,
                          columns: inner < 480 ? 2 : (inner < 1000 ? 3 : 6),
                        ),
                        const SizedBox(height: Gap.l),
                        WeekReviewCard(
                          review: cfg.store.today.weekReview(
                            cfg.athlete,
                            now: cfg.day == CalendarDay.ofLocal(clock.now())
                                ? null
                                : DateTime(
                                    cfg.day.year,
                                    cfg.day.month,
                                    cfg.day.day,
                                    12,
                                  ),
                          ),
                        ),
                        const SizedBox(height: Gap.l),
                        Text(
                          'Wo du stehst und wo du hinmusst',
                          style: XcType.title(c),
                        ),
                        const SizedBox(height: Gap.m - 4),
                        PerformanceProfileCard(
                          profile: PerformanceProfile.of(
                            cfg.store,
                            cfg.athlete,
                            cfg.day,
                            cfg.today,
                            plan,
                            estimate,
                            mainGoal?.targetSeconds,
                          ),
                          narrow: inner < 760,
                        ),
                        const SizedBox(height: Gap.l),
                        Wrap(
                          spacing: Gap.m,
                          runSpacing: Gap.s,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('Deine Entwicklung', style: XcType.title(c)),
                            SegmentedButton<Period>(
                              showSelectedIcon: false,
                              segments: [
                                for (final p in Period.values)
                                  ButtonSegment(value: p, label: Text(p.label)),
                              ],
                              selected: {period},
                              onSelectionChanged: (v) =>
                                  setState(() => period = v.single),
                            ),
                          ],
                        ),
                        const SizedBox(height: Gap.m - 4),
                        ..._development(context, grid),
                        const SizedBox(height: Gap.l),
                        Text('Stand im Vergleich', style: XcType.title(c)),
                        const SizedBox(height: Gap.m - 4),
                        _CompareCard(
                          comparison: FormComparison.of(
                            cfg.store,
                            cfg.athlete,
                            cfg.day,
                          ),
                        ),
                        const SizedBox(height: Gap.l),
                        Text('Langfristig', style: XcType.title(c)),
                        const SizedBox(height: Gap.m - 4),
                        _Grid(
                          cols: math.min(cols, 2),
                          children: [
                            if (skiGoal)
                              GoalPathCard(
                                store: cfg.store,
                                athlete: cfg.athlete,
                                day: cfg.day,
                                distanceKm: goalKm,
                                targetSeconds: mainGoal.targetSeconds,
                                steiralauf: steiralaufGoal,
                              ),
                            SeasonCard(
                              store: cfg.store,
                              athlete: cfg.athlete,
                              day: cfg.day,
                              onDetails: cfg.onDiary,
                            ),
                          ],
                        ),
                        const SizedBox(height: Gap.l),
                        if (skiGoal && mainGoal.targetSeconds != null) ...[
                          Text('Prognose', style: XcType.title(c)),
                          const SizedBox(height: Gap.m - 4),
                          RaceForecastCard(
                            store: cfg.store,
                            athlete: cfg.athlete,
                            distanceKm: goalKm,
                            targetSeconds: mainGoal.targetSeconds!,
                          ),
                          const SizedBox(height: Gap.l),
                        ],
                        Text('Messungen und Erholung', style: XcType.title(c)),
                        const SizedBox(height: Gap.m - 4),
                        ..._measurements(context, grid),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _development(
    BuildContext context,
    Widget Function(List<Widget>) grid,
  ) {
    final c = XcColors.of(context);
    final now = DateTime(cfg.day.year, cfg.day.month, cfg.day.day);
    final from = period.start(now);
    final fromDay = CalendarDay(from.year, from.month, from.day);
    final sessions = trainingSessions(
      cfg.store.storage.loadNormalizedSessions(
        cfg.athlete,
        fromUtcUs: from.microsecondsSinceEpoch,
        toUtcUs: now.add(const Duration(days: 1)).microsecondsSinceEpoch,
        limit: null,
      ),
    );
    // Weeks of the period, Monday-based.
    final firstWeek = fromDay.weekStart;
    final weeks = <CalendarDay>[
      for (var w = firstWeek; !cfg.day.weekStart.isBefore(w); w = w.addDays(7))
        w,
    ];
    int sportIndex(NormalizedSession s) => switch (s.modality.sportGroup) {
      'skiing' => 0,
      'cycling' => 1,
      'running' => 2,
      _ => 3,
    };
    final groups = <(String, List<List<(double, Color, bool)>>)>[];
    var plannedAny = false;
    for (final w in weeks) {
      final perSport = List.filled(4, 0.0);
      for (final s in sessions) {
        final d = CalendarDay.ofLocal(s.startedAtLocal);
        if (d.isBefore(w) || !d.isBefore(w.addDays(7))) continue;
        perSport[sportIndex(s)] += s.movingTimeSeconds / 3600;
      }
      var planned = 0.0;
      var hasPlan = false;
      for (var i = 0; i < 7; i++) {
        final p = cfg.store.plan.validOn(cfg.athlete, w.addDays(i));
        if (p != null) {
          hasPlan = true;
          if (!p.isRest) planned += p.minutes / 60;
        }
      }
      plannedAny = plannedAny || hasPlan;
      groups.add((
        '${w.day}.${w.month}.',
        [
          if (hasPlan) [(planned, c.planned, true)],
          [for (final (i, v) in perSport.indexed) (v, c.sports[i], false)],
        ],
      ));
    }
    final doneHours = sessions.fold(
      0.0,
      (a, s) => a + s.movingTimeSeconds / 3600,
    );
    // Zones from the per-second heart-rate histograms; a session without one
    // counts in full in the zone of its average heart rate (session method).
    final maxHr = IntensityReferences.load(cfg.store, cfg.athlete).maxHr;
    final zones = List.filled(5, 0.0);
    var hrSeconds = 0.0, avgSeconds = 0.0, noHrSeconds = 0.0;
    final polar = <(String, List<List<(double, Color, bool)>>)>[];
    final weekZones = {for (final w in weeks) w: List.filled(4, 0.0)};
    for (final s in sessions) {
      final week = weeks.where((w) {
        final d = CalendarDay.ofLocal(s.startedAtLocal);
        return !d.isBefore(w) && d.isBefore(w.addDays(7));
      }).firstOrNull;
      final f = s.rawMetadata[normalizedStreamFeaturesKey];
      final h = f is Map ? f[heartRateSecondsByBpmKey] : null;
      final into = List.filled(5, 0.0);
      var counted = false;
      if (maxHr != null && h is Map) {
        for (final e in h.entries) {
          final bpm = double.tryParse(e.key.toString());
          if (bpm == null || e.value is! num) continue;
          into[heartRateZoneOf(bpm, maxHr)] += (e.value as num).toDouble();
          hrSeconds += (e.value as num).toDouble();
          counted = true;
        }
      }
      final avg = s.internalMetrics.averageHeartRateBpm;
      if (!counted && maxHr != null && avg != null && avg > 0) {
        into[heartRateZoneOf(avg, maxHr)] += s.movingTimeSeconds.toDouble();
        avgSeconds += s.movingTimeSeconds;
        counted = true;
      }
      if (!counted) noHrSeconds += s.movingTimeSeconds;
      for (var z = 0; z < 5; z++) {
        zones[z] += into[z];
      }
      final wz = week == null ? null : weekZones[week]!;
      if (wz != null) {
        wz[0] += into[0] + into[1];
        wz[1] += into[2];
        wz[2] += into[3] + into[4];
        if (!counted) wz[3] += s.movingTimeSeconds;
      }
    }
    for (final w in weeks) {
      final z = weekZones[w]!;
      polar.add((
        '${w.day}.${w.month}.',
        [
          [
            (z[0] / 3600, c.zones[1], false),
            (z[1] / 3600, c.zones[2], false),
            (z[2] / 3600, c.zones[4], false),
            (z[3] / 3600, c.line, false),
          ],
        ],
      ));
    }
    final load = cfg.today.state.trainingLoad;
    final series = [
      ('Banister-TRIMP', load.banisterTrimpSeries),
      ('Session-RPE', load.srpeSeries),
      ('Mechanische Arbeit', load.workKjSeries),
    ].where((e) => e.$2?.states.isNotEmpty == true).firstOrNull;
    final states = series == null
        ? const <EwmaDailyState>[]
        : series.$2!.states.where((s) => !s.date.isBefore(from)).toList();
    final unit = switch (series?.$2?.unit) {
      'trimp_points' => 'TRIMP',
      'kj' => 'kJ',
      'srpe_points' => 'AU',
      _ => '',
    };
    return [
      grid([
        XcCard(
          title: 'Umfang je Woche',
          period: '${period.label} · Stunden, Plan und Durchführung',
          figure: deNumber(doneHours, 1),
          figureUnit: 'h',
          icon: Icons.bar_chart,
          onDetails: cfg.onDiary,
          detailsLabel: 'Tagebuch',
          source: plannedAny
              ? 'Plan seit 27.11.2026 gespeichert; parallele Aufzeichnungen einer Einheit zählen einmal.'
              : 'Für diesen Zeitraum ist kein gespeicherter Plan vorhanden; parallele Aufzeichnungen zählen einmal.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              XcBarChart(
                groups: groups,
                unit: 'h',
                barNames: plannedAny ? const ['Geplant', ''] : const [],
                segmentNames: const [
                  'Ski/Ercolina',
                  'Rad',
                  'Laufen',
                  'Sonstiges',
                ],
              ),
              const SizedBox(height: Gap.s),
              Legend([
                (c.planned, 'Geplant', true),
                (c.sports[0], 'Ski/Ercolina', false),
                (c.sports[1], 'Rad', false),
                (c.sports[2], 'Laufen', false),
                (c.sports[3], 'Sonstiges', false),
              ]),
            ],
          ),
        ),
        XcCard(
          title: 'Intensität nach Puls',
          period:
              '${period.label} · Zeit je Zone (Olympiatoppen, ${maxHr == null ? 'HFmax unbekannt' : 'HFmax $maxHr bpm'})',
          figure: () {
            final total = zones.fold(0.0, (a, v) => a + v);
            return total <= 0
                ? null
                : deNumber(100 * (zones[0] + zones[1]) / total);
          }(),
          figureUnit: '% locker',
          icon: Icons.favorite_border,
          onDetails: cfg.onLoad ?? cfg.onAnalysis,
          detailsLabel: cfg.onLoad == null ? 'Details' : 'Belastung',
          source:
              '${deNumber(hrSeconds / 3600, 1)} h aus Sekundenpuls, ${deNumber(avgSeconds / 3600, 1)} h ganz nach Ø-Puls der Einheit (Session-Methode), '
              '${deNumber(noHrSeconds / 3600, 1)} h ohne Puls (grau). Locker = Z1–Z2, mittel = Z3, hart = Z4–Z5. '
              'Polarisiert heißt: rund 80 % locker, wenig mittel.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              XcShareBar(
                parts: [
                  for (var z = 0; z < 5; z++)
                    ('Z${z + 1}', zones[z], c.zones[z]),
                ],
              ),
              const SizedBox(height: Gap.m),
              Text('Je Woche', style: XcType.label(c)),
              const SizedBox(height: Gap.xs),
              XcBarChart(
                groups: polar,
                unit: 'h',
                height: 110,
                segmentNames: const ['locker', 'mittel', 'hart', 'ohne Puls'],
              ),
              const SizedBox(height: Gap.xs),
              Legend([
                (c.zones[1], 'locker', false),
                (c.zones[2], 'mittel', false),
                (c.zones[4], 'hart', false),
                (c.line, 'ohne Puls', false),
              ]),
            ],
          ),
        ),
        _FormCard(
          states: states,
          unit: unit,
          method: series?.$1,
          confidence: series?.$2?.confidence,
          period: period.label,
          onDetails: cfg.onLoad ?? cfg.onAnalysis,
        ),
      ]),
      const SizedBox(height: Gap.m),
      _ProfileCard(
        store: cfg.store,
        athlete: cfg.athlete,
        onDiagnostics: cfg.onDiagnostics,
      ),
    ];
  }

  List<Widget> _measurements(
    BuildContext context,
    Widget Function(List<Widget>) grid,
  ) {
    final c = XcColors.of(context);
    final now = DateTime(cfg.day.year, cfg.day.month, cfg.day.day);
    final from = period.start(now);
    final erc = cfg.store.db.raw.select(
      r'''SELECT started_at_utc_us AS t,
                 json_extract(COALESCE(analysis_json, data_json), '$.externalMetrics.sessionAveragePowerWatt') AS stroke,
                 json_extract(COALESCE(analysis_json, data_json), '$.externalMetrics.strokeOrCadenceRate') AS rate
            FROM xc_normalized_session
           WHERE athlete_id = ? AND source = 'ercolina' AND moving_time_seconds >= 300
             AND started_at_utc_us >= ? AND started_at_utc_us >= 1790784000000000
           ORDER BY started_at_utc_us''',
      [cfg.athlete, from.microsecondsSinceEpoch],
    );
    final ercPoints = [
      for (final r in erc)
        if (r['stroke'] is num && (r['stroke'] as num) > 0)
          (
            x: DateTime.fromMicrosecondsSinceEpoch(r['t'] as int),
            y: (r['stroke'] as num).toDouble(),
          ),
    ];
    final ercTrend = [
      for (var i = 0; i < ercPoints.length; i++)
        (
          x: ercPoints[i].x,
          y: i < 4
              ? null
              : ercPoints.sublist(i - 4, i + 1).fold(0.0, (a, p) => a + p.y) /
                    5,
        ),
    ];
    final garmin = GarminArchive(cfg.store, cfg.athlete);
    final firstNight = garmin
        .dates()
        .map(DateTime.parse)
        .fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    final recoveryDays = math.max(
      14,
      math.min(
        now.difference(from).inDays + 1,
        firstNight == null ? 14 : now.difference(firstNight).inDays + 1,
      ),
    );
    List<ChartPoint> health(HealthMeasure m, double scale) {
      final values = m.series(garmin, cfg.day, days: recoveryDays);
      return [
        for (final (i, v) in values.indexed)
          (
            x: now.subtract(Duration(days: values.length - 1 - i)),
            y: v == null ? null : v / scale,
          ),
      ];
    }

    // Personal normal range of the 60 days before today.
    (double, double, Color, String)? normal(
      HealthMeasure m,
      double scale,
      Color color,
    ) {
      final r = normalRange(m.series(garmin, cfg.day.addDays(-1), days: 60));
      return r == null
          ? null
          : (r.low / scale, r.high / scale, color, 'normal');
    }

    final sleep = health(HealthMeasure.sleep, 3600);
    final hrv = health(HealthMeasure.hrv, 1);
    final rest = health(HealthMeasure.pulse, 1);
    final nights = sleep.where((p) => p.y != null).length;
    final tests = _lactateTests(cfg.store, cfg.athlete, c);
    return [
      grid([
        XcCard(
          title: 'Ercolina',
          period:
              '${period.label} · Dauerleistung je Einheit ab 5 min (W), ab 30.09.2026',
          figure: ercPoints.isEmpty ? null : deNumber(ercPoints.last.y),
          figureUnit: ercPoints.isEmpty ? null : 'W zuletzt',
          icon: Icons.fitness_center,
          onDetails: cfg.onDiary,
          detailsLabel: 'Einheiten',
          source:
              'Dauerleistung = Arbeit ÷ gesamte Zeit inklusive Pausen; Trend = Mittel der letzten 5 Einheiten. '
              'Lockere und harte Einheiten liegen nebeneinander – nur der Trend zeigt Entwicklung.',
          child: ercPoints.isEmpty
              ? const DataState('Keine Ercolina-Einheit ab 5 min im Zeitraum.')
              : XcLineChart(
                  unit: 'W',
                  zeroBased: true,
                  series: [
                    (
                      'Einheit',
                      c.power.withValues(alpha: .55),
                      ercPoints,
                      false,
                    ),
                    ('Trend', c.power, ercTrend, false),
                  ],
                ),
        ),
        XcCard(
          title: 'Laktat',
          period: 'Stufentests und Proben im Training',
          icon: Icons.water_drop_outlined,
          onDetails: cfg.onDiagnostics,
          detailsLabel: 'Diagnostik',
          source: tests.$3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (tests.$1.isNotEmpty) ...[
                Text('Rad (W)', style: XcType.small(c)),
                XcLactateChart(tests: tests.$1, unit: 'W', height: 160),
                const SizedBox(height: Gap.xs),
                Legend([for (final t in tests.$1) (t.$2, t.$1, false)]),
              ],
              if (tests.$2.isNotEmpty) ...[
                const SizedBox(height: Gap.s),
                Text('Laufen (km/h)', style: XcType.small(c)),
                XcLactateChart(tests: tests.$2, unit: 'km/h', height: 160),
                const SizedBox(height: Gap.xs),
                Legend([for (final t in tests.$2) (t.$2, t.$1, false)]),
              ],
              if (tests.$1.isEmpty && tests.$2.isEmpty)
                const DataState('Kein Stufentest gespeichert.'),
              TrainingLactateCharts(store: cfg.store, athlete: cfg.athlete),
            ],
          ),
        ),
        XcCard(
          title: 'Erholung',
          period:
              'Letzte $recoveryDays Tage · Garmin · Band = dein Normalbereich (60 Tage)',
          figure: '$nights',
          figureUnit: 'Nächte mit Schlaf',
          icon: Icons.bedtime_outlined,
          onDetails: cfg.onRecovery ?? cfg.onGarmin,
          detailsLabel: cfg.onRecovery == null ? 'Garmin' : 'Gesamtauswertung',
          source: garmin.setting('historyComplete') == '1'
              ? 'Garmin-Historie seit 2019 geladen; Nächte ohne Messung bleiben leer.'
              : 'Lücken bleiben leer. Ältere Werte lädt die Garmin-Verbindung im Hintergrund.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (name, color, points, unit, digits, band) in [
                (
                  'Schlaf',
                  c.accent,
                  sleep,
                  'h',
                  1,
                  normal(HealthMeasure.sleep, 3600, c.accent),
                ),
                (
                  'HRV nachts',
                  c.lactate,
                  hrv,
                  'ms',
                  0,
                  normal(HealthMeasure.hrv, 1, c.lactate),
                ),
                (
                  'Ruhepuls',
                  c.heartRate,
                  rest,
                  'bpm',
                  0,
                  normal(HealthMeasure.pulse, 1, c.heartRate),
                ),
              ]) ...[
                Text(name, style: XcType.small(c)),
                XcLineChart(
                  height: 76,
                  unit: unit,
                  digits: digits,
                  band: band,
                  series: [(name, color, points, false)],
                ),
                const SizedBox(height: Gap.xs),
              ],
            ],
          ),
        ),
      ]),
      const SizedBox(height: Gap.m),
      grid([
        ErcolinaPowerCard(store: cfg.store, athlete: cfg.athlete, day: cfg.day),
      ]),
    ];
  }
}

(
  List<(String, Color, List<(double, double)>, List<(String, double)>)>,
  List<(String, Color, List<(double, double)>, List<(String, double)>)>,
  String,
)
_lactateTests(CoachStore store, String athlete, XcColors c) {
  final rows = store.db.raw.select(
    '''SELECT p.id, p.sport, p.started_at_utc_us AS t, s.ordinal, s.load_value AS load,
              l.lactate_mmol_l AS la
         FROM xc_performance_test p
         JOIN test_stage s ON s.test_id = p.id
         JOIN lactate_sample l ON l.stage_id = s.id
        WHERE p.athlete_id = ? AND s.load_value IS NOT NULL
        ORDER BY p.started_at_utc_us, s.ordinal''',
    [athlete],
  );
  final byTest = <String, List<Map<String, Object?>>>{};
  for (final r in rows) {
    byTest.putIfAbsent(r['id'] as String, () => []).add(r);
  }
  final bike =
      <(String, Color, List<(double, double)>, List<(String, double)>)>[];
  final run =
      <(String, Color, List<(double, double)>, List<(String, double)>)>[];
  final palette = [c.lactate, c.power, c.heartRate];
  final dates = <String>[];
  for (final MapEntry(key: id, value: stages) in byTest.entries) {
    final t = DateTime.fromMicrosecondsSinceEpoch(stages.first['t'] as int);
    final label = '${t.day}.${t.month}.${t.year}';
    dates.add('$label ${stages.first['sport'] == 'cycling' ? 'Rad' : 'Lauf'}');
    final thresholds = store.db.raw
        .select(
          '''SELECT threshold_type, load_value FROM xc_current_threshold
              WHERE test_id = ?
              ORDER BY threshold_type, method''',
          [id],
        )
        .fold<Map<String, double>>({}, (m, r) {
          m.putIfAbsent(
            (r['threshold_type'] as String).toUpperCase(),
            () => (r['load_value'] as num).toDouble(),
          );
          return m;
        });
    final points = [
      for (final s in stages)
        ((s['load'] as num).toDouble(), (s['la'] as num).toDouble()),
    ];
    final entry = (
      label,
      stages.first['sport'] == 'cycling'
          ? c.lactate
          : palette[run.length % palette.length],
      points,
      [for (final e in thresholds.entries) (e.key, e.value)],
    );
    (stages.first['sport'] == 'cycling' ? bike : run).add(entry);
  }
  // Threshold lines only for the latest test of a sport; older tests keep
  // their measured points.
  for (final list in [bike, run]) {
    for (var i = 0; i < list.length - 1; i++) {
      final t = list[i];
      list[i] = (t.$1, t.$2, t.$3, const []);
    }
  }
  return (
    bike,
    run,
    dates.isEmpty
        ? 'Keine Tests.'
        : 'Echte Proben (Punkte); Linien verbinden nur die Proben; senkrechte Linien LTP1/LTP2 des jüngsten Tests. Tests: ${dates.join(', ')}.',
  );
}

class _Grid extends StatelessWidget {
  const _Grid({required this.cols, required this.children});
  final int cols;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (cols == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, w) in children.indexed) ...[
            if (i > 0) const SizedBox(height: Gap.m),
            w,
          ],
        ],
      );
    }
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += cols) {
      final chunk = children.skip(i).take(cols).toList();
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < cols; j++) ...[
                if (j > 0) const SizedBox(width: Gap.m),
                Expanded(
                  child: j < chunk.length ? chunk[j] : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, r) in rows.indexed) ...[
          if (i > 0) const SizedBox(height: Gap.m),
          r,
        ],
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status, required this.onTap});
  final DataStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final color = status.gaps.isEmpty ? c.ok : c.warn;
    return Semantics(
      button: true,
      label: 'Datenstatus: ${status.headline}. Details öffnen',
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                status.gaps.isEmpty
                    ? Icons.check_circle_outline
                    : Icons.info_outline,
                size: 16,
                color: color,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  status.headline,
                  style: XcType.small(c).copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TodayCard extends StatelessWidget {
  const _TodayCard({
    required this.day,
    required this.store,
    required this.athlete,
    required this.today,
    required this.open,
    required this.onToggle,
    required this.onWorkout,
    required this.onAlternative,
    required this.onSwap,
    required this.width,
  });
  final PlanDay day;
  final double width;

  final CoachStore store;
  final String athlete;
  final CanonicalToday today;
  final bool open;
  final VoidCallback onToggle, onWorkout, onAlternative, onSwap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final t = day.targets;
    final main = t?.mainPhase;
    final reason = (day.reason ?? '').split(RegExp(r'(?<=[.!?])\s')).first;
    Widget metric(String label, String value, Color color) => Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: c.isDark ? .14 : .07),
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: XcType.label(c).copyWith(fontSize: 10.5, color: color),
          ),
          const SizedBox(height: 3),
          Text(value, style: XcType.figure(c, size: 21, color: c.ink)),
        ],
      ),
    );
    final hard = day.intense;
    final tone = day.isRest ? c.muted : (hard ? c.alert : c.accent);
    return Container(
      padding: const EdgeInsets.all(Gap.l - 2),
      decoration: xcSurface(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Gap.s,
            runSpacing: Gap.xs,
            children: [
              Text('HEUTIGE EINHEIT', style: XcType.label(c)),
              if (store.cycleOn(athlete, day.day) case final z?)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.lactate.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Zyklustag ${z.day} · ${z.phase}',
                    style: XcType.small(c).copyWith(
                      color: c.lactate,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (!day.isRest && day.intensity != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    day.intensity!,
                    style: XcType.small(c).copyWith(
                      color: tone,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Gap.s + 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              XcIconBadge(
                day.isRest
                    ? Icons.bedtime_outlined
                    : sportIcon(day.modality ?? ''),
                color: tone,
                size: 48,
              ),
              const SizedBox(width: Gap.m - 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    XcFitText(
                      day.isRest ? 'Ruhetag' : day.title,
                      style: XcType.title(c).copyWith(
                        // Small phones: long German words must fit a line.
                        fontSize: switch (MediaQuery.sizeOf(context).width) {
                          < 340 => 18,
                          < 380 => 21,
                          _ => 27,
                        },
                        letterSpacing: -.9,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      day.isRest
                          ? 'Bewusst ohne Training: Anpassung entsteht in der Erholung.'
                          : [
                              formatMinutes(day.minutes),
                              ?day.modality,
                              if (day.purpose != null) 'Zweck: ${day.purpose}',
                            ].join('  ·  '),
                      style: XcType.body(
                        c,
                      ).copyWith(fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (reason.isNotEmpty) ...[
            const SizedBox(height: Gap.s + 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.auto_awesome_outlined, size: 15, color: c.accent),
                const SizedBox(width: 6),
                Expanded(child: Text(reason, style: XcType.small(c))),
              ],
            ),
          ],
          if (t != null) ...[
            const SizedBox(height: Gap.m + 2),
            Builder(
              builder: (context) {
                String value(TargetPhase p) => p.band.wattLow != null
                    ? '${p.band.wattLow}–${p.band.wattHigh} W'
                    : p.band.hrLow != null
                    ? '${p.band.hrLow}–${p.band.hrHigh} bpm'
                    : '';
                return PhaseBar(
                  blocks: [
                    for (final p in targetTimeline(t.phases))
                      (
                        p.secondsEach,
                        identical(p.band, main?.band)
                            ? 1.0
                            : p.name == 'Pause'
                            ? .1
                            : .3,
                      ),
                  ],
                  labels: [
                    for (final b in targetBlocks(t.phases))
                      (
                        b.rest == null
                            ? '${b.phase.name} ${b.repeats > 1 ? '${b.repeats} × ' : ''}${b.phase.durationLabel}'
                            : '${b.repeats} × ${b.phase.name} ${b.phase.durationLabel} · Pause ${b.rest!.durationLabel}',
                        value(b.phase),
                      ),
                  ],
                );
              },
            ),
          ],
          if (main != null) ...[
            const SizedBox(height: Gap.m),
            Text(
              '${main.name.toUpperCase()} · ${main.repeats > 1 ? '${main.repeats} × ' : ''}${main.durationLabel.toUpperCase()}',
              style: XcType.label(c),
            ),
            const SizedBox(height: Gap.xs),
            Builder(
              builder: (context) {
                final metrics = [
                  if (main.band.wattLow != null)
                    metric('Leistung', bandPower(main.band), c.power),
                  if (main.band.hrLow != null)
                    metric('Puls', bandHeart(main.band), c.heartRate),
                  // Without a lactate reference no value (before: «nicht
                  // kalibriert», which read as the Ercolina's calibration).
                  if (main.band.lactateHigh != null)
                    metric('Laktat', bandLactate(main.band), c.lactate),
                ];
                // Side by side only when every value fits on one line.
                final scale = MediaQuery.textScalerOf(context).scale(1);
                if ((width - 2 * (Gap.l - 2)) / metrics.length < 160 * scale) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final m in metrics)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Gap.s),
                          child: m,
                        ),
                    ],
                  );
                }
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, m) in metrics.indexed) ...[
                        if (i > 0) const SizedBox(width: Gap.s),
                        Expanded(child: m),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
          const SizedBox(height: Gap.m + 4),
          Divider(height: 1, color: c.line),
          const SizedBox(height: Gap.m),
          Wrap(
            spacing: Gap.s,
            runSpacing: Gap.s,
            children: [
              FilledButton.icon(
                onPressed: onWorkout,
                icon: const Icon(Icons.arrow_forward, size: 18),
                label: Text(day.isRest ? 'Ruhetag ansehen' : 'Training öffnen'),
              ),
              if (t != null)
                OutlinedButton(
                  onPressed: onToggle,
                  child: Text(
                    open ? 'Vorgaben schließen' : 'Alle Vorgaben und Steuerung',
                  ),
                ),
              OutlinedButton.icon(
                onPressed: onAlternative,
                icon: const Icon(Icons.swap_horiz, size: 18),
                label: const Text('Alternatives Training'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('today-swap'),
                onPressed: onSwap,
                icon: const Icon(Icons.swap_vert, size: 18),
                label: Text(switch (store
                    .swapOn(athlete, day.day)
                    ?.partnerOf(day.day)) {
                  final p? =>
                    'Getauscht mit ${weekdayOf(p).substring(0, 2)} '
                        '${p.day}.${p.month}.',
                  null => 'Tag tauschen',
                }),
              ),
            ],
          ),
          if (open && t != null) ...[
            const SizedBox(height: Gap.m),
            TrainingTargetsView(targets: t, framed: false),
          ],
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
    final c = XcColors.of(context);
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
    final source = goal?.id == null
        ? null
        : store.platform.appState('xc.goal.${goal!.id}.source');
    final soft = TextStyle(color: c.onHeroMuted, fontSize: 13.5, height: 1.35);
    final km = goal?.distanceKm;
    final ambition = goal?.id == null
        ? null
        : store.platform.appState('xc.goal.${goal!.id}.ambition');
    final steiralauf =
        (goal?.name.toLowerCase().contains('steiralauf') ?? false) && km == 50;
    final estimate = km == null || goal!.modality.sportKey != 'langlauf'
        ? null
        : RaceEstimate.of(
            store,
            athlete,
            distanceKm: km,
            targetSeconds: goal.targetSeconds,
          );
    return XcHeroSurface(
      padding: const EdgeInsets.all(Gap.l - 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('MEIN ZIEL', style: XcType.label(c).copyWith(color: c.action)),
          const SizedBox(height: Gap.xs),
          Text(
            goal?.name ?? 'Noch kein Wettkampfziel',
            style: TextStyle(
              color: c.onHero,
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -.5,
            ),
          ),
          if (ambition != null && ambition.isNotEmpty)
            Text(
              'Ziel: $ambition',
              style: TextStyle(
                color: c.action,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          Text(
            goal == null
                ? 'Rennen, Datum, Distanz, Technik und Zielzeit festlegen.'
                : [
                    goal.modality.label,
                    if (goal.distanceKm != null)
                      '${deNumber(goal.distanceKm!)} km',
                    if (goal.targetSeconds case final t?)
                      'Zielzeit ${t ~/ 3600}:${((t % 3600) ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}',
                  ].join(' · '),
            style: soft,
          ),
          if (goalDay != null) ...[
            const SizedBox(height: Gap.m),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${day.daysUntil(goalDay)}',
                  style: XcType.figure(c, color: c.onHero, size: 40),
                ),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    'Tage bis ${goalDay.day}. ${monthNames[goalDay.month - 1]} ${goalDay.year}'
                    '${phase == null ? '' : '\nPhase: $phase'}',
                    style: soft,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: Gap.m),
          if (estimate != null) ...[
            Container(
              padding: const EdgeInsets.all(Gap.s + 4),
              decoration: BoxDecoration(
                color: c.onHero.withValues(alpha: .07),
                borderRadius: BorderRadius.circular(Radii.chip),
                border: Border.all(color: c.onHero.withValues(alpha: .10)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'RENNPROGNOSE HEUTE',
                    style: XcType.label(
                      c,
                    ).copyWith(color: c.onHeroMuted, fontSize: 10.5),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: RaceEstimate.clock(estimate.seconds),
                          style: XcType.figure(c, color: c.onHero, size: 26),
                        ),
                        TextSpan(text: ' h', style: soft),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(estimate.verdict, style: soft),
                  if (steiralauf)
                    Text(
                      'Top 3 der AK in ${top3Years(estimate.seconds)} von ${steiralaufResults.length} Steiraläufen.',
                      style: soft,
                    ),
                ],
              ),
            ),
            const SizedBox(height: Gap.s),
            Tooltip(
              message:
                  'Basis ${estimate.basisLabel}; auf ${deNumber(km!, 0)} km hochgerechnet (Riegel-Formel)'
                  '${estimate.formNote == null ? '' : ', Form seither ${estimate.formChange} (${estimate.formNote})'}. '
                  'Ändert sich mit jeder Einheit, die Garmins VO₂max bewegt. Schnee und Wachs des Renntags sind offen.',
              child: Row(
                children: [
                  Icon(Icons.info_outline, size: 14, color: c.onHeroMuted),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Basis Rennen am ${estimate.basisLabel.split(':').first}, hochgerechnet',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: soft.copyWith(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (goal != null) ...[
            Text(
              'Prognose: noch keine persönliche Rennzeitschätzung.',
              style: TextStyle(color: c.onHero, fontSize: 13.5),
            ),
            Text(
              'Dafür fehlt ein Rennen oder schnelles Skitraining auf Schnee aus den letzten 18 Monaten '
              '(mind. 15 km, Ø-Puls ab 85 % HFmax).',
              style: soft,
            ),
            if (verdict != null)
              Text(
                'Allgemeine Plausibilität (ohne persönliche Daten): ${verdict.headline}',
                style: soft,
              ),
          ],
          if (source != null) ...[
            const SizedBox(height: Gap.xs),
            Tooltip(
              message: 'Quelle: $source',
              child: Row(
                children: [
                  Icon(Icons.public, size: 14, color: c.onHeroMuted),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Termin und Strecke laut Veranstalter',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: soft.copyWith(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: Gap.s),
          TextButton(
            onPressed: onGoals,
            style: TextButton.styleFrom(foregroundColor: c.action),
            child: Text(goal == null ? 'Ziel anlegen ›' : 'Ziel ansehen ›'),
          ),
        ],
      ),
    );
  }
}

class _CompareCard extends StatelessWidget {
  const _CompareCard({required this.comparison});
  final FormComparison comparison;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final cmp = comparison;
    String date(CalendarDay d) => '${d.day}.${d.month}.';
    String span(FormWindow w) =>
        '${date(w.start)}–${date(w.end)}${w.end.year == cmp.now.end.year ? '' : w.end.year}';
    String h(double v) => '${deNumber(v, 1)} h';
    String opt(double? v, String unit, [int digits = 0]) =>
        v == null ? '—' : '${deNumber(v, digits)}$unit';
    // (label, value per window, higher is better)
    final rows =
        <
          (
            String,
            String Function(FormWindow),
            double? Function(FormWindow),
            bool,
          )
        >[
          ('Training', (w) => h(w.trainingHours), (w) => w.trainingHours, true),
          ('davon Ski (Schnee)', (w) => h(w.skiHours), (w) => w.skiHours, true),
          (
            'Einheiten',
            (w) => '${w.sessions}',
            (w) => w.sessions.toDouble(),
            true,
          ),
          (
            'Ruhepuls Ø',
            (w) => opt(w.restingHr, ' bpm'),
            (w) => w.restingHr,
            false,
          ),
          ('HRV nachts Ø', (w) => opt(w.hrv, ' ms'), (w) => w.hrv, true),
          (
            'Schlaf Ø',
            (w) => opt(w.sleepHours, ' h', 1),
            (w) => w.sleepHours,
            true,
          ),
          ('VO₂max (Garmin)', (w) => opt(w.vo2, '', 1), (w) => w.vo2, true),
        ];
    Widget cell(
      String text, {
      bool head = false,
      Color? color,
      TextAlign? align,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
      child: XcFitText(
        text,
        textAlign: align ?? TextAlign.right,
        style: head
            ? XcType.label(c)
            : XcType.number(c).copyWith(color: color ?? c.ink),
      ),
    );
    final narrow = MediaQuery.sizeOf(context).width < 600;
    Widget versus(String shown, double? now, double? then, bool up) {
      String? delta;
      Color? color;
      if (now != null && then != null && then != 0) {
        final change = (now - then) / then * 100;
        delta =
            '${narrow ? '' : 'jetzt '}${change >= 0 ? '+' : '−'}${deNumber(change.abs(), 0)} %';
        if (change.abs() >= 3) color = (change > 0) == up ? c.ok : c.warn;
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(shown, style: XcType.number(c).copyWith(color: c.muted)),
            if (delta != null)
              Text(
                delta,
                style: XcType.small(c).copyWith(
                  fontSize: 12,
                  color: color ?? c.muted,
                  fontWeight: color == null ? null : FontWeight.w700,
                ),
              ),
          ],
        ),
      );
    }

    return XcCard(
      title: 'Jetzt, Vormonat und Vorjahr',
      period: 'Je 28 Tage · Garmin',
      icon: Icons.compare_arrows,
      source:
          '${narrow ? 'Jetzt ${span(cmp.now)}, Vormonat ${span(cmp.previousMonth)}, Vorjahr ${span(cmp.previousYear)}. ' : ''}'
          'Vorjahr = dieselben 28 Tage vor 52 Wochen. Prozent: Veränderung von jetzt gegenüber der Spalte; grün/ocker ab 3 % besser/schlechter. '
          'Fehlende Garmin-Werte bleiben „—“ (Uhr nicht getragen oder noch nicht geladen).',
      child: Table(
        columnWidths: {0: FlexColumnWidth(narrow ? 1.3 : 1.5)},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          TableRow(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.line)),
            ),
            children: [
              cell('', head: true),
              cell(narrow ? 'JETZT' : 'JETZT\n${span(cmp.now)}', head: true),
              cell(
                narrow ? 'VORMON.' : 'VORMONAT\n${span(cmp.previousMonth)}',
                head: true,
              ),
              cell(
                narrow ? 'VORJAHR' : 'VORJAHR\n${span(cmp.previousYear)}',
                head: true,
              ),
            ],
          ),
          for (final (label, text, value, up) in rows)
            TableRow(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.line)),
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Text(
                    label,
                    style: XcType.small(c).copyWith(color: c.ink),
                  ),
                ),
                cell(text(cmp.now)),
                versus(
                  text(cmp.previousMonth),
                  value(cmp.now),
                  value(cmp.previousMonth),
                  up,
                ),
                versus(
                  text(cmp.previousYear),
                  value(cmp.now),
                  value(cmp.previousYear),
                  up,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.store,
    required this.athlete,
    required this.onDiagnostics,
  });
  final CoachStore store;
  final String athlete;
  final VoidCallback onDiagnostics;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final refs = IntensityReferences.load(store, athlete);
    final bike = refs.tests['cycling'];
    final run = refs.tests['running'];
    final la2 = (bike ?? run)?.lt2Lactate ?? 4.0;
    String date(DateTime d) => '${d.day}.${d.month}.${d.year}';
    final ski = store.db.raw
        .select(
          r'''SELECT COUNT(*) AS n, SUM(json_extract(COALESCE(analysis_json, data_json), '$.distanceMetres')) AS m,
                 MAX(moving_time_seconds) AS longest
            FROM xc_normalized_session
           WHERE athlete_id = ? AND modality LIKE 'ski%'
             AND started_at_utc_us >= ? AND started_at_utc_us < ?''',
          [
            athlete,
            DateTime(2025, 11, 1).microsecondsSinceEpoch,
            DateTime(2026, 5, 1).microsecondsSinceEpoch,
          ],
        )
        .single;
    final power = bikePowerOf(refs);
    final rows = <(String, String, String)>[
      (
        'Grundlage Rad (LTP1)',
        bike == null
            ? 'kein Test'
            : '${bike.lt1Hr} bpm · ${deNumber(bike.lt1Lactate, 1)} mmol/L'
                  '${power == null ? '' : ' · ${power.fromTest ? '' : 'heute ≈ '}${power.watts(bike.lt1Hr)} W'}',
        bike == null
            ? '—'
            : 'Test ${date(bike.date)}${bike.confirmed ? ' (eigener Test)' : ''}${power == null
                  ? ''
                  : power.fromTest
                  ? '; Watt aus dem Test'
                  : power.fromLactate
                  ? '; Watt aus Laktatproben'
                  : '; Watt aus gleichmäßigen Fahrten'}',
      ),
      (
        'Schwelle Rad (LTP2)',
        bike == null
            ? 'kein Test'
            : '${bike.lt2Hr} bpm · ${deNumber(bike.lt2Lactate, 1)} mmol/L · ${deNumber(bike.lt2Load)} W im Test',
        bike == null ? '—' : 'Test ${date(bike.date)}',
      ),
      (
        'Schwelle Laufen (LTP2)',
        run == null
            ? 'kein Test'
            : '${run.lt2Hr} bpm · ${deNumber(run.lt2Load, 1)} km/h',
        run == null ? '—' : 'Test ${date(run.date)}',
      ),
      if (refs.lactatePower['ercolina']?.loadAt(la2) case final w?)
        (
          'Ercolina-Schwelle',
          '${w.round()} W bei ${deNumber(la2, 1)} mmol/L',
          '${refs.lactatePower['ercolina']!.n} Laktatproben im Training',
        )
      else
        (
          'Ercolina-Schwelle',
          refs.ercolinaThreshold == null
              ? 'nicht bestimmt'
              : '${refs.ercolinaThreshold!.round()} W (Zyklusleistung)',
          refs.ercolinaDate == null
              ? '—'
              : 'beste Dauerleistung ${date(refs.ercolinaDate!)}',
        ),
      if (refs.lactate['ski']?.hrAt(la2) case final hr?)
        (
          'Ski-Schwelle',
          '$hr bpm bei ${deNumber(la2, 1)} mmol/L',
          '${refs.lactate['ski']!.n} Laktatproben im Training',
        )
      else
        (
          'Skating-Schwelle',
          'nicht gemessen',
          'Stufentest auf Ski oder Skiroller mit Lactate Scout fehlt',
        ),
      (
        'HFmax',
        refs.maxHr == null ? 'unbekannt' : '${refs.maxHr} bpm',
        refs.maxHrEstimated ? 'aus 508 Einheiten geschätzt' : 'eingetragen',
      ),
      (
        'Ski-Saison 2025/26',
        (ski['n'] as int) == 0
            ? 'keine Skieinheit'
            : '${deNumber(((ski['m'] as num?) ?? 0) / 1000)} km · ${ski['n']} Einheiten · längste ${formatMinutes(((ski['longest'] as int?) ?? 0) ~/ 60)}',
        'aufgezeichnet (Garmin und Ercolina)',
      ),
    ];
    return XcCard(
      title: 'Leistungsprofil',
      period: 'Messwerte mit Datum; ohne Gesamtscore',
      icon: Icons.insights_outlined,
      onDetails: onDiagnostics,
      detailsLabel: 'Diagnostik',
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 620;
          return Column(
            children: [
              for (final (i, r) in rows.indexed)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: Gap.s),
                  decoration: BoxDecoration(
                    border: i == 0
                        ? null
                        : Border(top: BorderSide(color: c.line)),
                  ),
                  child: narrow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(r.$1, style: XcType.small(c)),
                            Text(r.$2, style: XcType.number(c)),
                            Text(
                              r.$3,
                              style: XcType.small(c).copyWith(fontSize: 12),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Text(r.$1, style: XcType.small(c)),
                            ),
                            Expanded(
                              flex: 5,
                              child: Text(r.$2, style: XcType.number(c)),
                            ),
                            Expanded(
                              flex: 4,
                              child: Text(
                                r.$3,
                                style: XcType.small(c).copyWith(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Fitness (chronic 42 d), fatigue (acute 7 d) and form – the performance
/// management view. Form is shown relative to fitness so its zones do not
/// depend on the load unit.
class _FormCard extends StatelessWidget {
  const _FormCard({
    required this.states,
    required this.unit,
    required this.method,
    required this.confidence,
    required this.period,
    required this.onDetails,
  });
  final List<EwmaDailyState> states;
  final String unit, period;
  final String? method;
  final double? confidence;
  final VoidCallback? onDetails;

  static (String, Color) zoneOf(double form, XcColors c) =>
      loadFormZone(form, c);

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    double? formOf(EwmaDailyState s) {
      final chronic = s.chronicLoad.toDouble();
      if (chronic < 1) return null;
      return (chronic - s.acuteLoad.toDouble()) / chronic * 100;
    }

    final today = states.isEmpty ? null : formOf(states.last);
    final zone = today == null ? null : zoneOf(today, c);
    return XcCard(
      title: 'Fitness, Ermüdung und Form',
      period: '$period · ${method ?? 'Last'}: Fitness 42 T, Ermüdung 7 T',
      figure: today == null
          ? null
          : '${today >= 0 ? '+' : '−'}${deNumber(today.abs())}',
      figureUnit: today == null ? null : '% Form',
      icon: Icons.show_chart,
      onDetails: onDetails,
      source:
          'Form = (Fitness − Ermüdung) ÷ Fitness. Bereiche nach intervals.icu: unter −30 % Risiko, −30 bis −10 % Aufbau, '
          '−10 bis +5 % neutral, +5 bis +20 % frisch. Beschreibend, kein Urteil über Müdigkeit'
          '${confidence == null ? '' : '; Konfidenz der Lastreihe ${deNumber(100 * confidence!)} %'}.',
      child: states.isEmpty
          ? const DataState('Noch keine Lastreihe im Zeitraum.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (zone != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Gap.s),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: zone.$2,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            zone.$1,
                            style: XcType.number(c, color: zone.$2),
                          ),
                        ),
                      ],
                    ),
                  ),
                XcLineChart(
                  unit: unit,
                  height: 120,
                  zeroBased: true,
                  area: true,
                  series: [
                    (
                      'Fitness',
                      c.power,
                      [
                        for (final s in states)
                          (x: s.date, y: s.chronicLoad.toDouble()),
                      ],
                      false,
                    ),
                    (
                      'Ermüdung',
                      c.heartRate,
                      [
                        for (final s in states)
                          (x: s.date, y: s.acuteLoad.toDouble()),
                      ],
                      false,
                    ),
                  ],
                ),
                const SizedBox(height: Gap.xs),
                Text('Form', style: XcType.label(c)),
                XcLineChart(
                  unit: '%',
                  height: 80,
                  band: (-30, -10, c.ok, 'Aufbau'),
                  markers: [(0, c.muted, '0')],
                  series: [
                    (
                      'Form',
                      c.ink,
                      [for (final s in states) (x: s.date, y: formOf(s))],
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
