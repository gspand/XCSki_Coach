/// Die **eine** heutige Trainingsentscheidung.
///
/// ## Warum es diese Stelle gibt
///
/// Bis zum 05.10.2026 entstand die Antwort auf «was trainiere ich heute»
/// zweimal, in zwei getrennten Motoren:
///
/// * `planning/` — StimulusLedger → eigener Need → `WorkoutSelector` über den
///   Katalog → `TodayPlanning`. Sichtbar in HEUTE und in der Ercolina-Karte.
/// * `workout_selection/` — `XCAthleteState` → [TrainingNeedEngine] →
///   [DailyDecisionEngine] → [DailyCoachingDecision]. Sichtbar in PLAN.
///
/// Im Replay gegen den echten Datenstand sagte der erste «Rad drinnen
/// 180 min, lange Grundlage», der zweite am selben Tag für denselben
/// Athleten «Ercolina-Doppelstock 60 min, aerobe Basis». Zwei Oberflächen,
/// zwei Wahrheiten, kein Hinweis darauf, welche gilt.
///
/// Seitdem ist dieser Pfad kanonisch, und er ist der einzige:
///
///     NormalizedSession → XCAthleteState → TrainingNeedEngine
///                       → DailyDecisionEngine → DailyCoachingDecision
///
/// ## Was diese Klasse *nicht* ist
///
/// Kein dritter Planer. Sie entscheidet nichts: Sie sammelt die Eingaben,
/// ruft **einmal** [DailyDecisionEngine.decide] und gibt allen Oberflächen
/// dasselbe Ergebnis — dieselbe Instanz. Jede Zeile Auswahl- oder
/// Dosislogik gehört in die Engine, nicht hierher.
library;

import 'package:clock/clock.dart';
import 'dart:math' as math;

import '../database/coach_storage_repository.dart';
import 'control_test.dart';
import 'alternative_option.dart';
import 'day_swap.dart';
import 'planned_zones.dart';
import 'threshold_field_test.dart';
import 'intensity_model.dart';
import 'untracked_training.dart';
import '../database/personal_training_rule_repository.dart';
import '../database/training_goal_repository.dart';
import '../database/training_plan_repository.dart';
import '../domain/normalized_session.dart';
import '../domain/plan_span.dart';
import '../domain/side_balance.dart';
import '../domain/training_plan.dart';
import '../domain/xc_modality.dart';
import '../intelligence/female_athlete/female_athlete_models.dart';
import '../intelligence/personal_rules/personal_training_rules.dart';
import '../intelligence/personal_rules/weekly_volume_plan.dart';
import '../intelligence/personal_rules/early_deload.dart';
// Nur das Modalitaets-Enum des Plans, nicht dessen DayAvailability: Es gibt
// zwei Typen dieses Namens, und kanonisch ist der aus
// `workout_selection/availability_context.dart`.
import '../intelligence/planning/planning_models.dart'
    show
        GoalKind,
        GoalPriority,
        SessionTime,
        TrainingGoal,
        TrainingModality,
        WeeklyAvailability;
import '../intelligence/planning/week_composer.dart';
import '../intelligence/planning/week_quality.dart';
import '../intelligence/training_need/training_need_engine.dart';
import '../intelligence/training_need/training_need_result.dart';
import '../intelligence/workout_selection/ercolina_focus.dart';
import '../intelligence/workout_selection/easy_sprints.dart';
import '../intelligence/workout_selection/long_tempo.dart';
import '../intelligence/workout_selection/availability_context.dart';
import '../intelligence/workout_selection/modality_dose.dart';
import '../intelligence/workout_selection/daily_coaching_decision.dart';
import '../intelligence/workout_selection/daily_decision_engine.dart';
import '../intelligence/workout_selection/hard_day_readiness.dart';
import '../intelligence/workout_selection/rest_need.dart';
import '../intelligence/workout_selection/illness_return.dart';
import '../intelligence/workout_selection/load_heart_rate.dart';
import '../intelligence/workout_selection/objective_recovery.dart';
import '../intelligence/workout_selection/user_override_context.dart';
import '../domain/training_sessions.dart';
import '../intelligence/workout_selection/workout_prescription.dart';
import '../intelligence/training_need/need_types.dart';
import '../intelligence/workout_selection/intensity_prescription.dart';
import '../intelligence/load/stimulus_models.dart';
import '../intelligence/response/aerobic_adaptation.dart';
import '../intelligence/response/training_response.dart';
import '../intelligence/xc_athlete_state/xc_athlete_state.dart';
import '../training/active_recovery.dart';
import 'athlete_state_service.dart';
import 'season_arc.dart';
import 'week_review.dart';
import 'week_volume.dart';

export 'alternative_option.dart';
export 'day_swap.dart';
export 'untracked_training.dart';
export 'week_volume.dart';

/// Die heutige Entscheidung samt der Eingaben, aus denen sie entstand.
///
/// Die Eingaben gehören dazu, weil eine Entscheidung ohne sie nicht erklärbar
/// ist — und weil HEUTE sie braucht, um nach einer Änderung der Verfügbarkeit
/// mit **derselben** Engine neu zu rechnen.
class CanonicalToday {
  const CanonicalToday({
    required this.state,
    required this.needs,
    required this.availability,
    required this.decision,
    this.femaleContext,
    this.plannedWorkout,
    this.objectiveRecovery,
  });

  final XCAthleteState state;

  /// Garmin-Erholungswerte der letzten Nacht gegen die persönliche Basis.
  final ObjectiveRecoveryContext? objectiveRecovery;
  final TrainingNeedResult needs;
  final DayAvailability availability;

  /// Die Absicht des Plans für heute. Sie geht als `plannedWorkout` in die
  /// Engine ein: Der Plan sagt, was vorgesehen war; die Engine entscheidet,
  /// was heute daraus wird.
  final PlannedWorkout? plannedWorkout;
  final FemaleAthleteContext? femaleContext;

  /// Die eine Entscheidung. Alle Oberflächen zeigen dieses Objekt.
  final DailyCoachingDecision decision;

  /// Ob die Entscheidung von der Planabsicht abweicht — der Fall, der
  /// erklärbar sein muss: «Plan wollte A, heute entscheidet GIULIA B.»
  /// Abweichung heisst **Modalitaet oder Dosis**. Nur die Sportart zu
  /// vergleichen uebersieht den haeufigsten Fall: Der Plan sah drei Stunden
  /// Laufen vor, die Engine verschreibt fuenfundvierzig Minuten Laufen —
  /// dieselbe Form, eine andere Dosis, und genau das ist die Entscheidung,
  /// die begruendet werden muss.
  String? get dayNote {
    final notes = [
      if (planDivergence case final v?) v,
      if (availability.assumption case final v?) v,
    ];
    return notes.isEmpty ? null : notes.join(' ');
  }

  bool get divergesFromPlan => planDivergence != null;

  /// Was genau abweicht, oder null bei Uebereinstimmung.
  String? get planDivergence {
    final planned = plannedWorkout;
    if (planned == null) return null;
    final prescribed = decision.prescribedWorkout;
    if (prescribed == null) {
      return 'Geplant war ${planned.goal}; heute steht Erholung an.';
    }
    final plannedMinutes = (planned.durationSeconds / 60).round();
    final sameModality = _sameModality(planned.sport, prescribed.modality);
    final sameDose = plannedMinutes == prescribed.totalDurationMinutes;
    if (sameModality && sameDose) return null;
    if (sameModality) {
      return 'Geplant waren $plannedMinutes min, verschrieben sind '
          '${prescribed.totalDurationMinutes} min.';
    }
    return 'Geplant war ${planned.sport}, verschrieben ist '
        '${prescribed.modality.label} '
        '(${prescribed.totalDurationMinutes} min).';
  }

  /// Ob die Planabsicht und die verschriebene Modalität dieselbe Trainingsform
  /// meinen.
  ///
  /// Der Plan speichert den Sportschlüssel von [TrainingModality]
  /// (`ercolina`, `langlauf`, `running`, `cycling`), die Entscheidung eine
  /// [XcModality] (`ercolina_double_poling`, `ski_skating`, …). Ein
  /// Zeichenvergleich meldete deshalb «geplant ercolina, verschrieben
  /// ercolinaDoublePoling» als Abweichung — dieselbe Einheit, zwei
  /// Schreibweisen. Eine Abweichung, die es nicht gibt, ist schlimmer als
  /// keine Erklärung.
  static bool _sameModality(String plannedSport, XcModality prescribed) =>
      switch (plannedSport.toLowerCase()) {
        'ercolina' => prescribed == XcModality.ercolinaDoublePoling,
        'running' => prescribed == XcModality.running,
        'cycling' => prescribed == XcModality.cycling,
        'langlauf' => prescribed.isSkiing && !prescribed.isErcolina,
        // Unbekannter Schlüssel: nicht behaupten, es passe.
        _ => plannedSport.toLowerCase() == prescribed.key,
      };
}

/// Rechnet die heutige Entscheidung genau einmal je Athlet, Tag und
/// Datenstand — und persistiert sie einmal.
class CanonicalTodayService {
  CanonicalTodayService({
    required this.stateService,
    required this.goalRepository,
    required this.planRepository,
    this.storage,
    this.ruleRepository,
    this.persistDecisions = true,
    this.engine = const DailyDecisionEngine(),
    this.needEngine = const TrainingNeedEngine(),
    this.recoveryOf,
    this.recoveryHistoryOf,
    this.weeklyBudgetOf,
    this.weeklyBudgetLabelOf,
    this.ownVolumeOf,
    this.minuteCapsOf,
    this.modalityChoiceOf,
    this.swapsOf,
    this.classicPreferredOf,
    this.cycleOf,
    this.profileModalitiesOf,
    this.dayOverrideOf,
    this.equipmentOf,
    this.ercolinaMinutesOf,
    this.diagonalMinutesOf,
    this.weakSideOf,
    this.snowMinutesOf,
    this.untrackedOf,
    this.controlTestOf,
    this.measuredZonesOf,
    this.lactateDeviceOf,
    this.fieldTestsOf,
    this.intensityChoiceOf,
    this.intensitySplitOf,
    this.hardOnFootOf,
    this.illnessOf,
  });

  /// XC-KRANK-1: the athlete's illness episodes, oldest first; an open one
  /// (no end) means: still ill.
  final List<IllnessEpisode> Function(String athleteId)? illnessOf;

  /// XC-LAUFHART-1: false – no hard sessions on foot (athlete's choice);
  /// null or true – decided from the running of the weeks before.
  final bool Function(String athleteId)? hardOnFootOf;

  /// XC-MODELL-1: the intensity model the athlete chose; null or
  /// [IntensityChoice.coach]: the coach's recommendation.
  final IntensityChoice Function(String athleteId)? intensityChoiceOf;

  /// XC-MODELL-2: the athlete's own split (middle, top in %); null: the
  /// model's ramp.
  final ({int mid, int high})? Function(String athleteId)? intensitySplitOf;

  /// XC-KONTROLLE-1: device, steps and the last entered control test; null
  /// or switched off: no control test in the plan.
  final ControlTestPlan? Function(String athleteId)? controlTestOf;

  /// XC-SCHWELLE-1: whether the athlete can measure lactate; false: the
  /// threshold test is the 30-minute field test without lactate. Null:
  /// as if a device were there (the store infers it from the history).
  final bool Function(String athleteId)? lactateDeviceOf;

  /// XC-SCHWELLE-1: the threshold field tests the athlete took over,
  /// oldest first.
  final List<ThresholdFieldResult> Function(String athleteId)? fieldTestsOf;

  /// XC-ZONEN-2 · Gemessene Zeit unter, zwischen und über den Schwellen in
  /// den [days] Tagen bis [to] (Anteile 0–1); null ohne Daten.
  final ({double low, double mid, double high, int minutes, bool rough})?
  Function(String athleteId, CalendarDay to, int days)?
  measuredZonesOf;

  /// XC-OHNEUHR-1: a period trained without a watch, with its estimated
  /// minutes per week; it counts like training for tolerance and re-entry.
  final UntrackedTraining? Function(String athleteId)? untrackedOf;

  /// XC-ERCOLINA-4: the Ercolina duration the athlete set himself
  /// (Trainingsgeräte › Ercolina-Dauer). The coach recommends, the athlete
  /// decides: it replaces the dose from the history.
  final int? Function(String athleteId)? ercolinaMinutesOf;

  /// XC-SEITE-1: the length of a diagonal block the athlete set himself;
  /// null: the coach's step.
  final int? Function(String athleteId)? diagonalMinutesOf;

  /// XC-SEITE-1: false – no weekly diagonal session because of a weaker side
  /// (athlete's choice).
  final bool Function(String athleteId)? weakSideOf;

  /// XC-SKI-MIN: the shortest session on snow the athlete set himself
  /// (Sportarten & Geräte › Schnee); null: the coach's recommendation
  /// ([snowMinimumRecommendation]).
  final int? Function(String athleteId)? snowMinutesOf;

  /// XC-GERAET-1: the athlete's training equipment – sports added to
  /// ([on]) or removed from ([off]) every training day of the week.
  final ({Set<XcModality> on, Set<XcModality> off}) Function(String athleteId)?
  equipmentOf;

  /// XC-URLAUB-1: the period that covers a date (holiday, training camp,
  /// trip, ski day during the week) with its kind, time and sports instead
  /// of the weekly availability. The planner plans the period as one block.
  final PlanSpan? Function(String athleteId, CalendarDay day)? dayOverrideOf;

  /// Sportarten aus dem Athletenprofil. Gilt, solange keine
  /// Wochenverfügbarkeit gepflegt ist – statt einer Loipen-Annahme.
  final Set<XcModality> Function(String athleteId)? profileModalitiesOf;

  /// Liefert die objektiven Erholungswerte eines Athleten für einen Tag.
  final ObjectiveRecoveryContext? Function(String athleteId, CalendarDay day)?
  recoveryOf;

  /// Nächtliche HRV (ms) und Ruhepuls (bpm) der [days] Tage bis [end],
  /// ältester zuerst, null = keine Messung. Grundlage von XC-REAKTION-1.
  final ({List<double?> hrvMs, List<double?> restingHr}) Function(
    String athleteId,
    CalendarDay end,
    int days,
  )?
  recoveryHistoryOf;

  /// Wochenbudget in Minuten: Obergrenze der geplanten Summe in jedem
  /// Sieben-Tage-Fenster, unabhängig von den Tagesfenstern.
  final int? Function(String athleteId)? weeklyBudgetOf;

  /// XC-SOLL-1: how the athlete-facing text names the weekly volume
  /// («Das Soll für deine Zielzeit»); null: «Das Wochenbudget».
  final String? Function(String athleteId)? weeklyBudgetLabelOf;

  /// XC-UMFANG-4: whether the athlete set the weekly volume himself
  /// (Einstellungen › Trainingswoche › Eigener Umfang).
  final bool Function(String athleteId)? ownVolumeOf;

  /// Personal duration limits per modality (e.g. cycling ≤ 90 min).
  final Map<XcModality, int> Function(String athleteId)? minuteCapsOf;

  /// The sport the athlete chose for a day (e.g. an alternative to skiing);
  /// the coach then plans that day in this sport only.
  final XcModality? Function(String athleteId, CalendarDay day)?
  modalityChoiceOf;

  /// XC-TAUSCH-1: the day swaps the athlete made (two days of one week
  /// trade their sessions and their availability).
  final List<DaySwap> Function(String athleteId)? swapsOf;

  /// XC-WOCHE-8: the athlete wants to ski much classic on snow days.
  final bool Function(String athleteId)? classicPreferredOf;

  /// Predicted cycle day of [day] for athletes with cycle-aware planning
  /// (natural cycle, tracking on, adaptation not switched off); else null.
  final int? Function(String athleteId, CalendarDay day)? cycleOf;

  /// XC-ZYKLUS-1: no hard session on the first two days of menstruation.
  String? _cycleBlock(String athleteId, CalendarDay day) {
    final n = cycleOf?.call(athleteId, day);
    if (n == null || n > 2) return null;
    return 'Zyklus: Tag $n der Menstruation – die harte Einheit kommt an einem anderen Tag. '
        'Wenn du dich gut fühlst, kannst du sie trotzdem machen.';
  }

  final AthleteStateService stateService;
  final SqliteTrainingGoalRepository goalRepository;
  final SqliteTrainingPlanRepository planRepository;
  final SqliteCoachStorageRepository? storage;

  /// Persönliche Regeln und Umfangsschalter des Athleten. Ohne Repository
  /// oder ohne Regeln gilt die Vorgabe unverändert.
  final PersonalTrainingRuleRepository? ruleRepository;

  /// Die aktiven Regeln, wie sie in jede Entscheidung eingehen.
  PersonalRuleSet personalRulesOf(String athleteId) =>
      ruleRepository?.rulesOf(athleteId) ?? PersonalRuleSet.empty;

  /// Die Wochenverfügbarkeit; ohne Eintrag die Vorgabe, die auch die
  /// Trainingswoche zeigt ([WeeklyAvailability.standard]).
  WeeklyAvailability? _weeklyOf(String athleteId) =>
      goalRepository.availabilityOf(athleteId) ?? WeeklyAvailability.standard;

  /// Ob [day] laut Verfügbarkeit Rad draußen erlaubt.
  bool _outdoorRide(String athleteId, CalendarDay day) =>
      _weeklyOf(
        athleteId,
      )?.on(day).modalities.contains(TrainingModality.bikeOutdoor) ??
      false;

  /// Die Regeln für [day]: Regeln für die Rolle gelten nicht an Tagen mit
  /// Rad draußen.
  PersonalRuleSet _rulesOn(String athleteId, CalendarDay day) {
    final rules = personalRulesOf(athleteId);
    return _outdoorRide(athleteId, day) ? rules.withoutIndoorCycling() : rules;
  }

  /// XC-UMFANG-3: Entlastungswoche für [day], wenn eingeschaltet und drei
  /// volle Wochen davor das eigene Budget zu mindestens 80 % erreicht haben.
  DeloadWeek? _deloadFor(
    String athleteId,
    CalendarDay day,
    int? userBudget,
    Map<CalendarDay, int> minutesByDay,
  ) {
    return _deloadWeek(athleteId, day.weekStart, userBudget, minutesByDay);
  }

  /// XC-UMFANG-3/5 · The deload of the week from [monday]: after three
  /// build weeks, or earlier when the athlete's own measurements show
  /// accumulated fatigue ([EarlyDeloadSignal]). Both switchable.
  DeloadWeek? _deloadWeek(
    String athleteId,
    CalendarDay monday,
    int? userBudget,
    Map<CalendarDay, int> minutesByDay,
  ) {
    final volume = personalRulesOf(athleteId).volume;
    if (!volume.deloadWeeks) return null;
    final due = DeloadWeek.of(
      day: monday,
      weeklyBudgetMinutes: userBudget,
      minutesByDay: minutesByDay,
    );
    if (due != null || !volume.earlyDeload) return due;
    final signal = earlyDeloadSignal(athleteId, monday);
    if (signal == null) return null;
    return DeloadWeek.brought(
      monday: monday,
      signal: signal,
      weeklyBudgetMinutes: userBudget,
      minutesByDay: minutesByDay,
    );
  }

  final Map<String, MeasuredIntensity?> _measuredMemo = {};

  /// XC-ZONEN-2 · Die gemessene Verteilung der letzten vier Wochen gegen
  /// den Richtwert der laufenden Woche, und was der Planer daraus macht.
  /// Null ohne genug Aufzeichnungen ([MeasuredIntensity.minMinutes]).
  MeasuredIntensity? measuredIntensity(String athleteId, CalendarDay today) {
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    if (_measuredMemo.containsKey(key)) return _measuredMemo[key];
    _measuredMemo.removeWhere((k, _) => k.startsWith('$athleteId|'));
    final z = measuredZonesOf?.call(
      athleteId,
      today.addDays(-1),
      MeasuredIntensity.days,
    );
    MeasuredIntensity? result;
    if (z != null && z.minutes >= MeasuredIntensity.minMinutes) {
      final model = intensityModel(
        athleteId,
        now: DateTime(today.year, today.month, today.day, 12),
      );
      final target = model.targetOn(today.weekStart);
      final highMax = IntensityModel.bounds(model.weeklyMinutes).highMax;
      result = MeasuredIntensity(
        low: z.low,
        mid: z.mid,
        high: z.high,
        minutes: z.minutes,
        rough: z.rough,
        targetMid: target.mid,
        targetHigh: target.high,
        highMax: highMax,
      );
    }
    return _measuredMemo[key] = result;
  }

  final Map<String, String?> _earlySignalMemo = {};

  /// XC-UMFANG-5 · Why the week from [monday] should deload early, from
  /// the nights up to the latest measured one in that week (the Sunday
  /// before counts) and the control test series; null: no sign. Weeks
  /// without a measured night in them have no signal – the plan ahead
  /// does not guess fatigue.
  String? earlyDeloadSignal(String athleteId, CalendarDay monday) {
    final key = '$athleteId|${monday.key}|${generation(athleteId)}';
    if (_earlySignalMemo.containsKey(key)) return _earlySignalMemo[key];
    _earlySignalMemo.removeWhere(
      (k, _) => k.startsWith('$athleteId|${monday.key}|'),
    );
    final end = monday.addDays(6);
    final history = recoveryHistoryOf?.call(athleteId, end, 70);
    String? signal;
    if (history != null) {
      final hrv = [...history.hrvMs];
      var last = end;
      while (hrv.isNotEmpty && hrv.last == null) {
        hrv.removeLast();
        last = last.addDays(-1);
      }
      final inWeek = !last.isBefore(monday.addDays(-1));
      final results = controlTestOf?.call(athleteId)?.results ?? const [];
      final recent = [
        for (final r in results)
          if (!last.isBefore(r.day)) r,
      ];
      final trend =
          inWeek &&
              recent.isNotEmpty &&
              recent.last.day.daysUntil(last) <= ControlTest.intervalDays
          ? ControlTestTrend.of(
              recent,
              recoveryOn: (d) => recoveryOf?.call(athleteId, d)?.status,
              trainingBefore: (d) => controlTestBlock(athleteId, d).minutes,
            )
          : null;
      if (inWeek) {
        signal = EarlyDeloadSignal.of(hrvMs: hrv, controlTrend: trend?.title);
      }
    }
    return _earlySignalMemo[key] = signal;
  }

  final bool persistDecisions;
  final DailyDecisionEngine engine;
  final TrainingNeedEngine needEngine;

  final Map<String, CanonicalToday> _memo = {};

  /// An explicit [now] is the moment of the whole answer: every reader of
  /// the clock below – the snow of the last 14 days, the equipment from the
  /// history, the Soll from the goal, the diagonal findings, the cycle –
  /// sees it, not the wall clock. Otherwise a plan «as of» a day read part
  /// of its knowledge from today (release gate, 11.12.2026: no snow from the
  /// last 14 days, the build weeks fell to 120 min). Without [now] the clock
  /// stays as it is.
  T _asOf<T>(DateTime? now, T Function() body) =>
      now == null ? body() : withClock(Clock.fixed(now), body);

  /// Die heutige Entscheidung für [athleteId].
  ///
  /// Mehrfache Aufrufe am selben Tag mit demselben Datenstand liefern
  /// dieselbe Instanz — darauf beruht, dass HEUTE und PLAN dasselbe zeigen.
  CanonicalToday of(String athleteId, {DateTime? now}) => _asOf(now, () {
    final moment = now ?? clock.now();
    final day = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${day.key}';
    final cached = _memo[key];
    if (cached != null) return cached;
    final built = _build(athleteId, moment, day);
    _persist(athleteId, built, moment);
    _memo[key] = built;
    return built;
  });

  void invalidate(String athleteId) {
    _responseMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _adaptationMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _memo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _weekMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _slotMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _seasonMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _controlMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _tempoMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _sprintMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _prescriptionMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _modelMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _qualityMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _arcMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _hardTraceMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _earlySignalMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _measuredMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _diagonalMemo.remove('$athleteId|');
    _weekHardMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _generation[athleteId] = generation(athleteId) + 1;
  }

  final Map<String, int> _generation = {};

  /// The memos that depend on the plan (not the learned profiles).
  List<Map<String, Object?>> get _planMemos => [
    _memo,
    _weekMemo,
    _slotMemo,
    _seasonMemo,
    _controlMemo,
    _tempoMemo,
    _sprintMemo,
    _prescriptionMemo,
    _modelMemo,
    _qualityMemo,
    _arcMemo,
    _hardTraceMemo,
    _earlySignalMemo,
    _measuredMemo,
    _weekHardMemo,
  ];

  /// Takes the plan memos of [athleteId] out; the returned function puts
  /// them back.
  void Function() _stashMemos(String athleteId) {
    final saved = [
      for (final m in _planMemos)
        {
          for (final e in m.entries)
            if (e.key.startsWith('$athleteId|')) e.key: e.value,
        },
    ];
    for (final m in _planMemos) {
      m.removeWhere((key, _) => key.startsWith('$athleteId|'));
    }
    return () {
      for (final (i, m) in _planMemos.indexed) {
        for (final e in saved[i].entries) {
          m[e.key] = e.value;
        }
      }
    };
  }

  /// XC-ALTERNATIVE-1: a sport tried for one day while the alternatives
  /// are computed – the plan as it would be if the athlete chose it.
  ({String athleteId, CalendarDay day, XcModality? modality})? _trial;

  /// XC-TAUSCH-1: a swap tried while its preview is computed.
  ({String athleteId, DaySwap swap})? _trialSwap;

  /// The swap [day] belongs to (or the one [swapPreview] tries).
  DaySwap? swapOf(String athleteId, CalendarDay day) {
    final t = _trialSwap;
    if (t != null && t.athleteId == athleteId) {
      // The tried swap replaces any stored swap of its two days.
      if (t.swap.involves(day)) return t.swap;
    }
    for (final s in swapsOf?.call(athleteId) ?? const <DaySwap>[]) {
      if (t != null &&
          t.athleteId == athleteId &&
          (s.involves(t.swap.a) || s.involves(t.swap.b))) {
        continue;
      }
      if (s.involves(day)) return s;
    }
    return null;
  }

  /// XC-TAUSCH-1: the weekday whose availability [day] uses – the partner
  /// day of a swap, else the day itself.
  CalendarDay _availabilityDay(String athleteId, CalendarDay day) =>
      swapOf(athleteId, day)?.partnerOf(day) ?? day;

  /// The sport chosen for [day] (or tried by [alternatives]).
  XcModality? _choiceOf(String athleteId, CalendarDay day) {
    final t = _trial;
    if (t != null && t.athleteId == athleteId && t.day == day) {
      return t.modality;
    }
    return modalityChoiceOf?.call(athleteId, day);
  }

  /// Zeitraum, aus dem die individuelle Reaktion gelernt wird.
  static const responseLookbackDays = 1095;

  final Map<String, TrainingResponseProfile> _responseMemo = {};
  final Map<String, AdaptationProfile> _adaptationMemo = {};

  /// XC-REAKTION-2: Fitnessmarker (Rad-Leistung beim Referenzpuls), sein
  /// Trend und der Zusammenhang mit Umfang und Intensität des Blocks davor.
  AdaptationProfile adaptationProfile(
    String athleteId, {
    DateTime? now,
  }) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}';
    if (_adaptationMemo[key] case final cached?) return cached;
    final from = today.addDays(1 - responseLookbackDays);
    final end = DateTime(today.year, today.month, today.day).toUtc();
    return _adaptationMemo[key] = AdaptationModel.analyse(
      rides: [
        for (final r in stateService.powerRides(
          athleteId,
          from: from,
          toUtc: end,
        ))
          EfficiencyRide(day: r.day, watts: r.watts, heartRate: r.heartRate),
      ],
      training: stateService.trainingDays(athleteId, from: from, toUtc: end),
      today: today,
      from: from,
    );
  });

  /// XC-REAKTION-1: die aus eigenen Nächten gelernte Reaktion auf ruhige,
  /// lockere, lange und intensive Tage. Ohne Erholungsdaten leer.
  TrainingResponseProfile responseProfile(String athleteId, {DateTime? now}) =>
      _asOf(now, () {
        final moment = now ?? clock.now();
        final today = CalendarDay.ofLocal(moment.toLocal());
        final key = '$athleteId|${today.key}';
        if (_responseMemo[key] case final cached?) return cached;
        final history = recoveryHistoryOf?.call(
          athleteId,
          today,
          responseLookbackDays,
        );
        if (history == null)
          return _responseMemo[key] = TrainingResponseProfile.empty;
        final from = today.addDays(1 - responseLookbackDays);
        final training = stateService.trainingDays(
          athleteId,
          from: from,
          toUtc: DateTime(today.year, today.month, today.day).toUtc(),
        );
        final days = [
          for (var i = 0; i < responseLookbackDays; i++)
            () {
              final day = from.addDays(i);
              final t = training[day];
              return ResponseDay(
                day: day,
                minutes: t?.minutes ?? 0,
                intense: t?.intense ?? false,
                known: t != null,
                hrvMs: i < history.hrvMs.length ? history.hrvMs[i] : null,
                restingHr: i < history.restingHr.length
                    ? history.restingHr[i]
                    : null,
              );
            }(),
        ];
        return _responseMemo[key] = TrainingResponseModel.analyse(days);
      });

  /// Zählt neue Daten seit dem Start; ein gespeicherter Plan wird neu
  /// gerechnet, sobald sich der Wert ändert.
  int generation(String athleteId) => _generation[athleteId] ?? 0;

  final Map<String, List<CoachDay>> _weekMemo = {};

  /// Der Plan der nächsten [days] Tage ab heute.
  ///
  /// Jeder Tag wird mit derselben Engine entschieden wie heute. Die zuvor
  /// geplanten Tage gehen als erwartete Einheiten in den Zustand des
  /// Folgetags ein. Selbst eingetragene Einheiten bleiben unverändert. Der
  /// Plan entsteht bei jeder neuen Daten- oder Tageslage neu: Training,
  /// Check-in und Erholungswerte von heute verändern die ganze Woche.
  List<CoachDay> week(
    String athleteId, {
    DateTime? now,
    int days = 7,
  }) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|$days';
    final cached = _weekMemo[key];
    if (cached != null) return cached;
    final first = of(athleteId, now: moment);
    final raceDate = first.state.goal?.raceDate;
    final raceDay = raceDate == null
        ? null
        : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
    final projected = <NormalizedSession>[];
    final result = <CoachDay>[];
    // 13 weeks: the deload rule looks at the block, the four weeks before
    // it and whether one of the three weeks before was a deload itself.
    final realBefore = _realMinutesBefore(athleteId, today, days: 91);
    // Training already recorded today replaces today's plan in the outlook:
    // it is in the load history, and its real minutes count for the budget.
    final doneToday = _doneToday(athleteId, today, moment);
    final realIntense = realIntenseDays(athleteId, first.state, today, moment);
    final response = responseProfile(athleteId, now: moment);
    final slots = slotsOf(athleteId, moment, first.state);
    // The plan reaches as far as the week plan (whole calendar weeks); a
    // longer request ended in a RangeError (real-data audit, 01.12.2026).
    if (days > slots.length) days = slots.length;
    final controlDays = controlTestDays(
      athleteId,
      moment,
      first.state,
      needs: first.needs,
    );
    final tempoDays = longTempoMinutes(athleteId, moment, first.state);
    final sprintDays = this.sprintDays(athleteId, moment, first.state);
    // A test prescribed for today counts: no second one in the horizon.
    var assessmentPlanned =
        first.decision.actionType == CoachingActionType.diagnosticSession;
    final sides = sideRaces(athleteId, raceDay);
    final rehearsalWeek = rehearsalWeekOf(athleteId, raceDay);
    for (var i = 0; i < days; i++) {
      final day = today.addDays(i);
      final phase = CoachPhase.on(day, raceDay);
      final goal = first.state.goal;
      final side = sides[day];
      if (side != null &&
          side.role != SideRaceRole.recovery &&
          phase != CoachPhase.race &&
          !(i == 0 && doneToday >= trainedTodayMinutes)) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: side.title,
            specialMinutes: side.minutes,
            note: side.note,
            race: side.role == SideRaceRole.race,
          ),
        );
        continue;
      }
      if (phase == CoachPhase.race) {
        final seconds = goal?.targetDurationSeconds;
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: 'Wettkampf: ${goal?.name ?? 'Saisonziel'}',
            specialMinutes: seconds == null ? null : (seconds / 60).round(),
            note: seconds == null
                ? null
                : 'Zielzeit ${_clock(seconds)}. Gleichmäßig anlaufen, erste 20 Minuten bewusst kontrolliert.',
          ),
        );
        continue;
      }
      if (raceDay != null && day.daysUntil(raceDay) == 1) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: 'Aktivierung vor dem Wettkampf',
            specialMinutes: 25,
            note:
                '25 min locker mit 3 × 1 min im Wettkampftempo, dazwischen 2 min locker. Material und Wachs prüfen.',
          ),
        );
        continue;
      }
      final fixed = planRepository
          .planOf(athleteId, from: day, to: day)
          .workouts
          .where((w) => w.isOpen)
          .firstOrNull;
      // XC-GENERALPROBE-1: the long session of the rehearsal week.
      final rehearsalGoal = rehearsalWeek == day.weekStart
          ? _mainRaceGoal(athleteId, raceDay)
          : null;
      if (rehearsalGoal != null &&
          fixed == null &&
          slots[i].kind == SlotKind.long &&
          !(i == 0 && doneToday >= trainedTodayMinutes)) {
        final probe = SideRaceDay(
          rehearsalGoal,
          SideRaceRole.rehearsal,
          planned: slots[i].minutes,
        );
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: probe.title,
            specialMinutes: probe.minutes,
            note: probe.note,
            slot: slots[i],
          ),
        );
        continue;
      }
      if (i == 0 && doneToday >= trainedTodayMinutes) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            doneMinutes: doneToday,
            doneIntense: realIntense.containsKey(day),
            doneIntensitySources: realIntense[day] ?? const {},
            objectiveRecovery: first.objectiveRecovery,
            note:
                'Heute bereits $doneToday min aufgezeichnet'
                '${realIntense.containsKey(day) ? ', intensiv (${intensityBasis(realIntense[day]!)})' : ''}. '
                'Die Planung ab morgen rechnet mit diesem Training.',
          ),
        );
        continue;
      }
      if (i == 0) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            decision: first.decision,
            fixed: fixed,
            objectiveRecovery: first.objectiveRecovery,
            slot: slots.first,
            second: fixed == null
                ? _second(
                    athleteId: athleteId,
                    day: day,
                    slot: slots.first,
                    state: first.state,
                    needs: first.needs,
                    main: first.decision,
                    before: result,
                    recovery: first.objectiveRecovery,
                  )
                : null,
          ),
        );
        if (doneToday == 0) {
          if (first.decision.prescribedWorkout case final p?) {
            projected.add(_projectedSession(athleteId, day, p));
          }
        }
        if (result.last.second?.prescription case final p?) {
          projected.add(_projectedSession(athleteId, day, p, second: true));
        }
        continue;
      }
      if (fixed != null && i > 0) {
        result.add(CoachDay(day: day, phase: phase, fixed: fixed));
        projected.add(_fixedSession(fixed));
        continue;
      }
      // XC-PLAN-2: the place of the day in the week plan.
      final slot = slots[i];
      if (slot.kind == SlotKind.rest) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: 'Ruhetag',
            specialMinutes: 0,
            note: _restNote(slot),
            slot: slot,
          ),
        );
        continue;
      }
      final dayStart = DateTime(day.year, day.month, day.day, 7);
      final state = stateService.buildCurrentState(
        athleteId: athleteId,
        asOf: dayStart.toUtc(),
        projected: projected,
      );
      final needs = needEngine.evaluate(state: state);
      final availability = _availabilityOf(athleteId, day, dayStart.toUtc());
      // Diagnostik einplanen: Solange die Schwelle der Zieldisziplin
      // unbekannt ist, ein Feldstufentest am ersten harten Schneetag.
      if (!assessmentPlanned && slot.kind.isHard) {
        final test = _assessmentFor(
          athleteId,
          day,
          first.state,
          first.needs,
          availability,
          phase,
        );
        if (test != null && _choiceOf(athleteId, day) == null) {
          assessmentPlanned = true;
          final decision = DailyCoachingDecision(
            decisionDate: dayStart.toUtc(),
            athleteId: athleteId,
            actionType: CoachingActionType.diagnosticSession,
            prescribedWorkout: test,
            coachingReason: [
              _assessmentReason(test),
              ?availability.skiAutoNote,
            ].join(' '),
            confidence: NeedConfidence.high,
          );
          result.add(
            CoachDay(day: day, phase: phase, decision: decision, slot: slot),
          );
          projected.add(_projectedSession(athleteId, day, test));
          continue;
        }
      }
      final dayReadiness = i == 0
          ? readinessOn(athleteId, day, first.state)
          : HardDayReadiness.unknown;
      final block =
          _spacingBlock(
            result,
            phase,
            day: day,
            realIntense: realIntense,
            response: response,
            realMinutes: realBefore,
            readiness: dayReadiness,
          ) ??
          _cycleBlock(athleteId, day);
      final decision = _releaseNote(
        _decideSlot(
          athleteId: athleteId,
          day: day,
          slot: slot,
          state: state,
          needs: needs,
          availability: availability,
          controlTest: controlDays.contains(day),
          longTempo: tempoDays[day] ?? 0,
          sprints: sprintDays.contains(day),
          // On an easy day the spacing rule, when it holds, names the reason.
          intensityBlock: block,
          before: result,
        ),
        slot,
        block,
        dayReadiness,
      );
      final second = _second(
        athleteId: athleteId,
        day: day,
        slot: slot,
        state: state,
        needs: needs,
        main: decision,
        before: result,
      );
      result.add(
        CoachDay(
          day: day,
          phase: phase,
          decision: decision,
          slot: slot,
          second: second,
        ),
      );
      if (decision.prescribedWorkout case final p?) {
        projected.add(_projectedSession(athleteId, day, p));
      }
      if (second?.prescription case final p?) {
        projected.add(_projectedSession(athleteId, day, p, second: true));
      }
    }
    final week = List<CoachDay>.unmodifiable(result);
    _weekMemo[key] = week;
    return week;
  });

  /// XC-RENNEN-2 · Weitere Rennen (alle Rennziele außer dem Hauptziel
  /// [mainRace]) mit ihren Tagen davor und danach.
  Map<CalendarDay, SideRaceDay> sideRaces(
    String athleteId,
    CalendarDay? mainRace,
  ) {
    final races = [
      for (final g in goalRepository.goalsOf(athleteId))
        if (g.kind == GoalKind.race && g.day != null && g.day != mainRace) g,
    ];
    final out = <CalendarDay, SideRaceDay>{
      for (final g in races) g.day!: SideRaceDay(g, SideRaceRole.race),
    };
    bool free(CalendarDay d) =>
        !out.containsKey(d) &&
        (mainRace == null || d.daysUntil(mainRace).abs() > 1 && d != mainRace);
    for (final g in races) {
      if (g.priority == GoalPriority.c) continue;
      final before = g.day!.addDays(-1), after = g.day!.addDays(1);
      if (free(before)) out[before] = SideRaceDay(g, SideRaceRole.activation);
      if (free(after)) out[after] = SideRaceDay(g, SideRaceRole.recovery);
    }
    return out;
  }

  /// XC-GENERALPROBE-1 · Die Generalprobe liegt drei Wochen vor dem
  /// Hauptrennen: die lange Einheit der Kalenderwoche, in der der Tag
  /// 21 Tage vor dem Rennen liegt, mit Blöcken im Renntempo in der
  /// Renntechnik, Material und Verpflegung wie im Rennen. Danach bleiben
  /// elf Tage Rennvorbereitung, die letzten zehn der Taper (Bosquet et al.
  /// 2007). Ein weiteres Rennen 14–28 Tage vor dem Hauptrennen ist selbst
  /// die Generalprobe. Lage und Inhalt sind Trainingspraxis.
  static const rehearsalDaysBefore = 21;

  /// Die wettkampfspezifischen acht Wochen vor dem Rennen.
  static const racePaceDays = 56;

  /// Montag der Generalprobe-Woche, oder `null`.
  CalendarDay? rehearsalWeekOf(String athleteId, CalendarDay? mainRace) {
    if (mainRace == null) return null;
    final races = [
      for (final g in goalRepository.goalsOf(athleteId))
        if (g.kind == GoalKind.race && g.day != null && g.day != mainRace)
          g.day!,
    ];
    return rehearsalWeek(mainRace, races);
  }

  static CalendarDay? rehearsalWeek(
    CalendarDay mainRace,
    Iterable<CalendarDay> otherRaces,
  ) {
    for (final r in otherRaces) {
      final before = r.daysUntil(mainRace);
      if (before >= 14 && before <= 28) return null;
    }
    return mainRace.addDays(-rehearsalDaysBefore).weekStart;
  }

  /// Das Hauptziel als Rennziel (für Texte der Generalprobe).
  TrainingGoal? _mainRaceGoal(String athleteId, CalendarDay? mainRace) =>
      mainRace == null
      ? null
      : goalRepository
            .goalsOf(athleteId)
            .where((g) => g.kind == GoalKind.race && g.day == mainRace)
            .firstOrNull;

  final Map<String, List<DaySlot>> _slotMemo = {};
  final Map<String, IntensityModel> _modelMemo = {};

  /// XC-MODELL-1 · Das Intensitätsmodell des Athleten: der Vorschlag des
  /// Coaches aus Renndauer, Wochenumfang, Trainingstagen und Erholung nach
  /// harten Tagen, oder die eigene Wahl.
  IntensityModel intensityModel(
    String athleteId, {
    DateTime? now,
  }) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    if (_modelMemo[key] case final cached?) return cached;
    final raceDay = goalRepository
        .goalsOf(athleteId)
        .where(
          (g) =>
              g.kind == GoalKind.race &&
              g.day != null &&
              !g.day!.isBefore(today),
        )
        .map((g) => g.day!)
        .fold<CalendarDay?>(null, (a, d) => a == null || d.isBefore(a) ? d : a);
    final mainGoal = TrainingGoal.primary(
      goalRepository
          .goalsOf(athleteId)
          .where((g) => g.day == null || !g.day!.isBefore(today)),
      today,
    );
    final race = mainGoal?.day ?? raceDay;
    final goal = mainGoal ?? _mainRaceGoal(athleteId, race);
    final raceMinutes = goal == null || goal.kind != GoalKind.race
        ? null
        : SideRaceDay(goal, SideRaceRole.race).raceMinutes;
    final real = _realMinutesBefore(athleteId, today, days: 28);
    final chronic = real.values.fold(0, (a, b) => a + b) / 4;
    final weekly = weeklyBudgetOf?.call(athleteId) ?? chronic.round();
    final week = _weeklyOf(athleteId);
    final days = week == null
        ? 6
        : [
            for (var wd = 1; wd <= 7; wd++)
              if (!week.weekday(wd).restDay && week.weekday(wd).minutes > 0) wd,
          ].length;
    return _modelMemo[key] = IntensityModel.build(
      choice: intensityChoiceOf?.call(athleteId) ?? IntensityChoice.coach,
      custom: intensitySplitOf?.call(athleteId),
      today: today,
      raceDay: goal?.kind == GoalKind.race ? race : null,
      raceMinutes: raceMinutes,
      weeklyMinutes: weekly,
      trainingDays: days,
      slowRecovery: responseProfile(
        athleteId,
        now: moment,
      ).intenseNeedsThirdEasyDay,
    );
  });

  /// Shortest session a chosen day is planned with (XC-WAHL-1).
  static const chosenMinimumMinutes = 30;

  /// A rest day of the weekly availability has no time; a sport chosen for
  /// it gets the 60 minutes a day without a definition has.
  static int _minutesForChoice(int minutes) =>
      minutes < chosenMinimumMinutes ? 60 : minutes;

  /// Wie weit der Wochenplan vorausplant (der gespeicherte Plan, XC-PLAN-1).
  static const planHorizonDays = 14;

  /// XC-GATE-2: the planner composes whole calendar weeks – the horizon
  /// runs to the Sunday after [planHorizonDays] days. Before, the 14-day
  /// plan from a Tuesday cut its last week after Monday, the composer saw
  /// three training days instead of five, and the week had no Ercolina
  /// (Release-Gate on Jan's real history, 30.11.2026).
  static int horizonDaysFrom(CalendarDay today) {
    final last = today.addDays(planHorizonDays - 1);
    return planHorizonDays +
        (7 - DateTime(last.year, last.month, last.day).weekday);
  }

  /// XC-PLAN-2 · Die Plätze der nächsten [planHorizonDays] Tage ab heute:
  /// Wochenvorgabe aus dem Saisonmodell (Umfang, harte Reize, lange
  /// Einheit), verteilt von oben nach unten durch den [WeekComposer].
  /// Heute und der Ausblick lesen dieselben Plätze. Sie sind der Anfang
  /// des einen Saisonplans ([_season]), aus dem auch der Saisonbogen liest.
  List<DaySlot> slotsOf(
    String athleteId,
    DateTime moment,
    XCAthleteState state,
  ) {
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    final cached = _slotMemo[key];
    if (cached != null) return cached;
    final season = _season(athleteId, moment, state);
    final end = today.addDays(horizonDaysFrom(today));
    final slots = [
      for (final s in season.slots)
        if (s.day.isBefore(end)) s,
    ];
    _slotMemo[key] = slots;
    _prescriptionMemo[key] = season.prescriptions;
    _qualityMemo[key] = [
      for (final e in season.quality.entries)
        if (e.key.isBefore(end)) (monday: e.key, quality: e.value),
    ];
    if (season.hard[today.weekStart] case final t?) _hardTraceMemo[key] = t;
    _weekHardMemo[key] = season.hard;
    return slots;
  }

  final Map<String, _Season> _seasonMemo = {};

  /// XC-PLAN-3 · Ein Plan für die ganze Saison: alle Tage von heute bis
  /// zum Ende der Rennwoche (ohne Rennen acht Wochen, mindestens der
  /// Planhorizont) in einem Durchgang durch denselben [WeekComposer], mit
  /// denselben festen Tagen. Der 14-Tage-Plan und der Saisonbogen sind
  /// Ausschnitte davon; vorher rechneten sie getrennt und widersprachen
  /// sich (Release-Gate auf echten Daten, 30.11.2026).
  ///
  /// Für den Abstand harter Tage zählen nur echte harte Einheiten und der
  /// Plan selbst. Ein früher vorgeschlagener, nicht trainierter harter Tag
  /// zählt nicht: Er ist nicht passiert.
  _Season _season(String athleteId, DateTime moment, XCAthleteState state) {
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    if (_seasonMemo[key] case final cached?) return cached;
    final raceDate = state.goal?.raceDate;
    final raceDay = raceDate == null
        ? null
        : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
    final realBefore = _realMinutesBefore(athleteId, today, days: 91);
    final realIntense = realIntenseDays(athleteId, state, today, moment);
    final doneToday = _doneToday(athleteId, today, moment);
    final response = responseProfile(athleteId, now: moment);
    final availability = _weeklyOf(athleteId);
    final lastMonday = raceDay == null || raceDay.isBefore(today)
        ? today.weekStart.addDays(7 * 7)
        : raceDay.weekStart;
    final span = math.max(
      horizonDaysFrom(today),
      today.daysUntil(lastMonday.addDays(7)),
    );
    // XC-HRV-1: this morning's readiness steers today's hard session.
    final today0 = readinessOn(athleteId, today, state);
    // XC-RUHE-2: the rest days of the week are the minimum; this morning
    // may ask for one more.
    final restToday = restNeedOn(athleteId, today, state, today0, realBefore);
    final lockedSpecial = <CalendarDay, int>{};
    final sides = sideRaces(athleteId, raceDay);
    // XC-ALTERNATIVE-1: a sport chosen for a day replaces the sport, not
    // the stimulus. The first pass plans without the choices; a chosen day
    // then keeps the place it had there (threshold stays threshold, easy
    // stays easy, same minutes) in the chosen sport. Before, every choice
    // became an easy day of up to 120 min, and a planned threshold session
    // moved to another day or fell out of the week (6.12.2026).
    var anyChoice = false;
    List<ComposerDay> composerDays(Map<CalendarDay, DaySlot>? basis) {
      final days = <ComposerDay>[];
      for (var i = 0; i < span; i++) {
        final day = today.addDays(i);
        final phase = CoachPhase.on(day, raceDay);
        final dayStart = DateTime(day.year, day.month, day.day, 7).toUtc();
        final choice = basis == null ? null : _choiceOf(athleteId, day);
        // XC-TAUSCH-1: the composer plans the week as if unswapped, the two
        // places are exchanged afterwards ([_applySwaps]) – the other days
        // stay as they were. Only when the partner day is over or already
        // trained does this day keep what the partner showed at the swap.
        final swap = swapOf(athleteId, day);
        final partner = swap?.partnerOf(day);
        final frozen =
            partner != null &&
            (partner.isBefore(today) ||
                (partner == today && doneToday >= trainedTodayMinutes));
        final swapDay = frozen ? partner : day;
        if (basis == null && _choiceOf(athleteId, day) != null)
          anyChoice = true;
        final a = _availabilityOf(
          athleteId,
          day,
          dayStart,
          ignoreChoice: choice == null,
          ownWeekday: !frozen,
        );
        final fixed = planRepository
            .planOf(athleteId, from: day, to: day)
            .workouts
            .where((w) => w.isOpen && !w.isActiveRecovery)
            .firstOrNull;
        LockedDay? locked;
        if (phase == CoachPhase.race) {
          final seconds = state.goal?.targetDurationSeconds;
          locked = LockedDay(
            minutes: seconds == null ? 120 : (seconds / 60).round(),
            intense: true,
            reason: 'Wettkampf',
          );
          lockedSpecial[day] = locked.minutes;
        } else if (raceDay != null && day.daysUntil(raceDay) == 1) {
          locked = const LockedDay(
            minutes: 25,
            reason: 'Aktivierung vor dem Wettkampf',
          );
          lockedSpecial[day] = locked.minutes;
        } else if (i == 0 && doneToday >= trainedTodayMinutes) {
          locked = LockedDay(
            minutes: doneToday,
            intense: realIntense.containsKey(today),
            reason: 'Heute bereits trainiert',
          );
        } else if (sides[day] case final side?) {
          // XC-RENNEN-2: weitere Rennen stehen fest wie das Hauptziel.
          locked = LockedDay(
            minutes: side.role == SideRaceRole.recovery
                ? math.min(side.minutes, a.availableMinutes)
                : side.minutes,
            intense: side.role == SideRaceRole.race,
            reason: side.reason,
          );
          lockedSpecial[day] = locked.minutes;
        } else if (fixed != null) {
          locked = LockedDay(
            minutes: fixed.durationSeconds ~/ 60,
            intense: _intenseIntensity(fixed.intensity),
            reason: 'Deine eigene Einheit',
          );
        } else if (phase == CoachPhase.recovery) {
          locked = LockedDay(
            minutes: math.min(recoveryMinutes, a.availableMinutes),
            reason:
                'Regeneration nach dem Wettkampf: höchstens $recoveryMinutes min locker.',
          );
          lockedSpecial[day] = locked.minutes;
        } else if (choice != null) {
          // XC-WAHL-1: a sport chosen for this day is trained that day.
          final place = basis![day];
          final sport = _slotSports(a).firstOrNull;
          locked =
              place != null && place.minutes > 0 && place.kind != SlotKind.rest
              ? LockedDay(
                  // The sport's own tolerance holds: an easy or long day
                  // keeps its minutes only as far as the athlete is used to
                  // that sport (dose, own limits). Real data 6.12.2026: a
                  // 240 min long day became 240 min on the Ercolina.
                  minutes: place.kind.isHard
                      ? place.minutes
                      : math.max(
                          chosenMinimumMinutes,
                          math.min(
                            place.minutes,
                            _chosenCap(athleteId, state, a, choice),
                          ),
                        ),
                  intense: place.kind.isHard,
                  kind: place.kind,
                  sport: sport,
                  reason:
                      'Deine Wahl: ${choice.label} statt '
                      '${place.sport?.label ?? 'Plan'}, '
                      'derselbe Reiz wie geplant',
                )
              : LockedDay(
                  minutes: math.max(
                    chosenMinimumMinutes,
                    math.min(
                      a.availableMinutes.clamp(chosenMinimumMinutes, 120),
                      _chosenCap(athleteId, state, a, choice),
                    ),
                  ),
                  sport: sport,
                  reason: 'Deine Wahl: ${choice.label}',
                );
        } else if (_illnessDay(
              athleteId,
              day,
              today,
              realBefore,
              a.availableMinutes,
            )
            case final ill?
            when !(availability
                    ?.weekday(
                      DateTime(
                        swapDay.year,
                        swapDay.month,
                        swapDay.day,
                      ).weekday,
                    )
                    .restDay ??
                false)) {
          // XC-KRANK-1: ill or on the way back. The day takes its share of
          // the week: the other days do not make up the minutes.
          locked = LockedDay(
            minutes: ill.maxMinutes,
            kind: ill.rest ? SlotKind.rest : SlotKind.easy,
            reason: ill.reason,
            chargeShare: true,
          );
        }
        // XC-TAUSCH-1: a swapped day trains what the other day showed when
        // the athlete swapped – the whole session, its stimulus and its
        // minutes. Everything fixed above (race, own session, trained,
        // period, illness, a chosen sport) wins. This morning's readiness
        // still counts: an HRV hold makes a moved hard session easy, and a
        // rest need from the morning leaves the day to the coach.
        if (locked == null &&
            frozen &&
            !day.isBefore(today) &&
            dayOverrideOf?.call(athleteId, day) == null) {
          final place = swap!.placeFor(day)!;
          final from = partner;
          final sports = _slotSports(a);
          final what =
              'Getauscht mit ${_weekdayName(from)} ${from.day}.${from.month}.';
          if (place.isRest) {
            locked = LockedDay(
              minutes: 0,
              kind: SlotKind.rest,
              reason: '$what Dort war ein Ruhetag geplant.',
            );
          } else if (!(i == 0 && restToday != null)) {
            final hold = i == 0 && today0.hold && place.kind.isHard;
            locked = LockedDay(
              minutes: place.minutes,
              intense: place.kind.isHard && !hold,
              kind: hold ? SlotKind.easy : place.kind,
              sport: sports.contains(place.sport)
                  ? place.sport
                  : sports.firstOrNull,
              reason: hold
                  ? '$what Die ${place.kind.label}-Einheit von dort ist '
                        'heute locker: Deine Erholungswerte halten die harte '
                        'Einheit zurück.'
                  : '$what Die Einheit von dort: ${place.label}.',
            );
          }
        }
        final weekdayDef = availability?.weekday(
          DateTime(swapDay.year, swapDay.month, swapDay.day).weekday,
        );
        final fixedRest =
            (weekdayDef?.restDay ?? false) &&
            dayOverrideOf?.call(athleteId, day) == null &&
            choice == null;
        days.add(
          ComposerDay(
            day: day,
            availableMinutes: _trainable(a, locked != null),
            noSportMinutes: a.availableMinutes - _trainable(a, locked != null),
            sports: _slotSports(a),
            // XC-DOSIS-PLAN: within the plan horizon the days show the dose,
            // so the plan holds it; later weeks keep their minutes (the dose
            // grows with what the athlete trains until then).
            doseCaps: i < horizonDaysFrom(today)
                ? _doseCaps(state, a)
                : const {},
            fixedRest: fixedRest,
            locked: locked,
            exception: dayOverrideOf?.call(athleteId, day) != null,
            // XC-URLAUB-1: a fixed day (race, own session, trained) wins.
            span: locked == null ? dayOverrideOf?.call(athleteId, day) : null,
            secondMinutes: weekdayDef != null && weekdayDef.hasSecond
                ? weekdayDef.secondMinutes
                : 0,
            // XC-ERHOLUNG-3: only this morning's night can release today.
            recovered: i == 0 && today0.ready,
            hrvHold: i == 0 && today0.hold,
            readyReason: i == 0 && today0.ready ? today0.releaseSentence : null,
            // The coach recommends, the athlete decides: a sport chosen for
            // today trains today.
            restNeed: i == 0 && choice == null && locked == null
                ? restToday?.reason
                : null,
          ),
        );
      }
      return days;
    }

    final realRunning = _realMinutesBefore(
      athleteId,
      today,
      days: 91,
      only: const {XcModality.running},
    );
    // XC-HART-1: a hard session the plan showed on a day that passed.
    // Trained that day (20 min or more): it counts as a hard day, also when
    // the watch data cannot show it (no heart-rate reference). Not trained:
    // it counts toward this calendar week's hard sessions (dropped, not
    // stacked onto the next mornings), never for the spacing – no hard work
    // happened. Proposals before this week and the last three days do not
    // act on the plan.
    final lookBack = today.weekStart.isBefore(today.addDays(-3))
        ? today.weekStart
        : today.addDays(-3);
    final shownHard =
        storage?.proposedDays(
          athleteId,
          fromUtcUs: DateTime(
            lookBack.year,
            lookBack.month,
            lookBack.day,
          ).toUtc().microsecondsSinceEpoch,
          toUtcUs: DateTime(
            today.year,
            today.month,
            today.day,
          ).toUtc().microsecondsSinceEpoch,
          hard: _isHardPrescription,
        ) ??
        const <CalendarDay>{};
    final trainedHard = {
      for (final d in shownHard)
        if ((realBefore[d] ?? 0) >= 20) d,
    };
    final missed = {
      for (final d in shownHard)
        if (!trainedHard.contains(d) &&
            !realIntense.containsKey(d) &&
            !d.isBefore(today.weekStart))
          d,
    };
    // XC-FOLGE-1: Ercolina and running per day, so the first planned day
    // does not repeat yesterday's load. Without a recorded session
    // yesterday the sport the plan showed counts: the watch or the device
    // often syncs later (Jan, 1.12.2026: yesterday's Ercolina was not on
    // the Mac yet, and the plan said Ercolina again).
    final realErcolina = _realMinutesBefore(
      athleteId,
      today,
      days: 7,
      only: const {XcModality.ercolinaDoublePoling},
    );
    final yesterday = today.addDays(-1);
    Set<SlotSport> shownYesterday() {
      if ((realBefore[yesterday] ?? 0) >= 10) return const {};
      final out = <SlotSport>{};
      for (final (m, sport) in const [
        (XcModality.ercolinaDoublePoling, SlotSport.ercolina),
        (XcModality.running, SlotSport.running),
      ]) {
        final shown =
            storage?.proposedDays(
              athleteId,
              fromUtcUs: DateTime(
                yesterday.year,
                yesterday.month,
                yesterday.day,
              ).toUtc().microsecondsSinceEpoch,
              toUtcUs: DateTime(
                today.year,
                today.month,
                today.day,
              ).toUtc().microsecondsSinceEpoch,
              hard: (p) => p.modality == m,
            ) ??
            const <CalendarDay>{};
        if (shown.contains(yesterday)) out.add(sport);
      }
      return out;
    }

    Set<SlotSport> sportsOf(CalendarDay d) => {
      if ((realErcolina[d] ?? 0) >= 10) SlotSport.ercolina,
      if ((realRunning[d] ?? 0) >= 10) SlotSport.running,
      if (d == yesterday) ...shownYesterday(),
    };
    final past = [
      for (final e in realBefore.entries)
        PastDay(
          e.key,
          e.value,
          intense:
              realIntense.containsKey(e.key) || trainedHard.contains(e.key),
          runningMinutes: realRunning[e.key] ?? 0,
          missedHard: missed.contains(e.key),
          sports: sportsOf(e.key),
        ),
      for (final d in missed)
        if (!realBefore.containsKey(d)) PastDay(d, 0, missedHard: true),
      if (!realBefore.containsKey(yesterday) && !missed.contains(yesterday))
        PastDay(yesterday, 0, sports: shownYesterday()),
    ];
    final composer = _composerFor(athleteId, state, response);
    final prescriptions = <CalendarDay, WeekPrescription>{};
    final hard = <CalendarDay, HardTrace>{};
    // The threshold focus is chosen per block: at its start, kept to its
    // deload, closed after three weeks with two threshold sessions.
    var thresholdWeeks = 0;
    bool? blockThreshold;
    List<DaySlot> compose(List<ComposerDay> days) {
      prescriptions.clear();
      hard.clear();
      thresholdWeeks = 0;
      blockThreshold = null;
      return composer.compose(
        days: days,
        past: past,
        prescriptionOf: (monday, minutes) {
          blockThreshold ??=
              (thresholdGap(state) ||
                  (measuredIntensity(athleteId, today)?.midGap ?? false)) &&
              thresholdWeeks < 3;
          final p = weekPrescription(
            athleteId,
            monday: monday,
            minutesSoFar: minutes,
            raceDay: raceDay,
            state: state,
            lockedSpecial: lockedSpecial,
            realKnownBefore: today,
            thresholdFocus: blockThreshold,
          );
          if (p.hard.where((h) => h == SlotKind.threshold).length >= 2) {
            thresholdWeeks++;
          }
          if (p.label != 'Aufbauwoche') blockThreshold = null;
          return prescriptions[monday] = p;
        },
        onHard: (t) => hard[t.monday] ??= t,
      );
    }

    var days = composerDays(null);
    var unswapped = compose(days);
    var slots = _applySwaps(
      athleteId,
      unswapped,
      today,
      today0,
      restToday: restToday != null,
    );
    if (anyChoice) {
      days = composerDays({for (final s in slots) s.day: s});
      unswapped = compose(days);
      slots = _applySwaps(
        athleteId,
        unswapped,
        today,
        today0,
        restToday: restToday != null,
      );
    }
    // Real and planned days on one time line, as the composer saw them.
    final minutesAll = <CalendarDay, int>{
      for (final p in past) p.day: p.minutes,
      for (final s in slots) s.day: s.totalMinutes,
    };
    final intenseAll = <CalendarDay>{
      for (final p in past)
        if (p.intense) p.day,
      for (final s in slots)
        if (s.kind.isHard ||
            (s.kind == SlotKind.long &&
                (prescriptions[s.day.weekStart]?.rehearsal ?? false)) ||
            (s.locked &&
                (days.firstWhere((d) => d.day == s.day).locked?.intense ??
                    false)))
          s.day,
    };
    // XC-WOCHE-12: each calendar week checked against the construction
    // rules; what the availability forces is told to the athlete.
    WeekQuality qualityOf(
      MapEntry<CalendarDay, WeekPrescription> e,
      List<DaySlot> slots,
    ) => WeekQuality.of(
      slots: [
        for (final s in slots)
          if (s.day.weekStart == e.key) s,
      ],
      days: [
        for (final d in days)
          if (d.day.weekStart == e.key) d,
      ],
      // The days before the week's first planned day: the weeks before
      // and, in the current week, the days already trained. Before,
      // only the weeks before counted, so the current week's total
      // missed Monday to yesterday and a rest pair the spent budget
      // forced read as a planner fault (gate, 03.12.2026).
      before: {
        for (final m in minutesAll.entries)
          if (m.key.isBefore(today) || m.key.isBefore(e.key)) m.key: m.value,
      },
      intenseBefore: {
        for (final d in intenseAll)
          if (d.isBefore(today) || d.isBefore(e.key)) d,
      },
      budget: e.value.minutes,
      taper: e.value.taper,
      longMax: e.value.longMax,
      fill: composer.fillWeek,
      minHardGapDays: composer.minHardGapDays,
      ercolinaMaxMinutes: composer.ercolinaMaxMinutes,
    );
    final swappedWeeks = {
      for (var i = 0; i < slots.length; i++)
        if (!identical(slots[i], unswapped[i])) slots[i].day.weekStart,
    };
    // XC-TAUSCH-1: a week with a swap is measured against itself unswapped;
    // what only the swap brings is the athlete's decision, not a fault.
    final quality = <CalendarDay, WeekQuality>{
      for (final e in prescriptions.entries)
        e.key: swappedWeeks.contains(e.key)
            ? qualityOf(e, slots).markSwap(qualityOf(e, unswapped))
            : qualityOf(e, slots),
    };
    return _seasonMemo[key] = (
      slots: slots,
      prescriptions: prescriptions,
      quality: quality,
      hard: hard,
      minutes: minutesAll,
      lastMonday: lastMonday,
      raceDay: raceDay,
    );
  }

  /// XC-TAUSCH-1: the two days of each swap exchange their places – the
  /// whole session (kind, minutes, sport, second session). The composer
  /// planned the week unswapped, so every other day stays as it was and the
  /// week keeps its volume and its hard sessions. A place the composer
  /// fixed (race, own session, trained, chosen sport, period, illness)
  /// stays on its date. This morning's readiness still counts: a hard
  /// session swapped onto today becomes easy under an HRV hold, and an
  /// extra rest day from the morning keeps today as planned.
  List<DaySlot> _applySwaps(
    String athleteId,
    List<DaySlot> slots,
    CalendarDay today,
    HardDayReadiness today0, {
    bool restToday = false,
  }) {
    if (swapsOf == null && _trialSwap == null) return slots;
    final index = {for (final (i, s) in slots.indexed) s.day: i};
    final out = [...slots];
    final done = <CalendarDay>{};
    for (final s in slots) {
      final swap = swapOf(athleteId, s.day);
      if (swap == null || done.contains(s.day)) continue;
      final ia = index[swap.a], ib = index[swap.b];
      if (ia == null || ib == null) continue;
      done.addAll([swap.a, swap.b]);
      final x = slots[ia], y = slots[ib];
      if (x.locked || y.locked) continue;
      // This morning asks for an extra rest day: today stays as the coach
      // planned it, the swap waits.
      if (restToday && swap.involves(today)) continue;
      if (dayOverrideOf?.call(athleteId, swap.a) != null ||
          dayOverrideOf?.call(athleteId, swap.b) != null) {
        continue;
      }
      DaySlot moved(DaySlot from, CalendarDay to) {
        final what =
            'Getauscht mit ${_weekdayName(from.day)} '
            '${from.day.day}.${from.day.month}.';
        final hold = to == today && today0.hold && from.kind.isHard;
        return DaySlot(
          day: to,
          kind: hold ? SlotKind.easy : from.kind,
          minutes: from.minutes,
          sport: from.sport,
          reason: hold
              ? '$what Die ${from.kind.label}-Einheit von dort ist heute '
                    'locker: Deine Erholungswerte halten die harte Einheit '
                    'zurück.'
              : from.reason.isEmpty
              ? what
              : '$what ${from.reason}',
          secondMinutes: from.secondMinutes,
          secondSport: from.secondSport,
          secondNote: from.secondNote,
          guarded: from.guarded,
        );
      }

      out[ia] = moved(y, swap.a);
      out[ib] = moved(x, swap.b);
    }
    return out;
  }

  /// The week composer with the athlete's settings: one place for the
  /// plan (slotsOf) and the season arc (seasonArc).
  WeekComposer _composerFor(
    String athleteId,
    XCAthleteState state,
    TrainingResponseProfile response,
  ) => WeekComposer(
    // XC-REAKTION-1: if intense days still weigh two mornings later, three
    // easy days follow instead of two.
    minHardGapDays: response.intenseNeedsThirdEasyDay ? 4 : 3,
    runningFactor: personalRulesOf(athleteId).volume.autoRampUp
        ? progressionFactor
        : null,
    runningFloorMinutes: runningFloorMinutes,
    fillWeek:
        (ownVolumeOf?.call(athleteId) ?? false) &&
        !personalRulesOf(athleteId).volume.autoRampUp,
    ercolinaMaxMinutes: _ercolinaDoseOf(athleteId, state).ceilingMinutes,
    snowMinimumMinutes: snowMinimumOf(athleteId),
    ercolinaDoseReason: _ercolinaDoseOf(athleteId, state).reason,
    ercolinaPerWeek: ercolinaPerWeekOf(state),
    hardOnFoot: hardOnFootOf?.call(athleteId) ?? true,
  );

  /// The Ercolina dose the planner uses: its length and the reason for it.
  PlausibleDose _ercolinaDoseOf(String athleteId, XCAthleteState state) {
    final dose = ercolinaRecommendation(state);
    final own = ercolinaMinutesOf?.call(athleteId);
    if (own == null) return dose;
    return PlausibleDose(
      modality: XcModality.ercolinaDoublePoling,
      ceilingMinutes: own,
      evidence: ExposureEvidence.established,
      confidence: dose.confidence,
      reason:
          'Deine Angabe: Einheiten bis $own min. Aus deiner Historie '
          'empfiehlt der Coach ${dose.ceilingMinutes} min.',
      signals: [...dose.signals, 'eigen=$own'],
    );
  }

  /// The Ercolina dose from the history alone, without the own setting.
  PlausibleDose ercolinaRecommendation(XCAthleteState state) =>
      engine.doseModel.doseFor(
        modality: XcModality.ercolinaDoublePoling,
        exposure: state.skiExposure.exposureOf(XcModality.ercolinaDoublePoling),
        coverage: state.dataCoverage,
      );

  /// [ercolinaRecommendation] for [athleteId] today.
  PlausibleDose ercolinaRecommendationFor(String athleteId, {DateTime? now}) =>
      _asOf(now, () => ercolinaRecommendation(of(athleteId, now: now).state));

  /// XC-ERCOLINA-3: the athlete's own Ercolina frequency – training blocks
  /// in 28 days over four weeks, one or two a week. Two technique
  /// programmes fit the variety rule (the same kind at most twice in seven
  /// days); the plan follows what the athlete does.
  ///
  /// XC-ERCOLINA-4: no Ercolina block in 28 days on this device (a new
  /// iPhone sees only Garmin; the Ercolina recordings live on the Mac)
  /// – the device is there, so two a week, the entry rhythm for a
  /// specific device (Trainingspraxis). Jan, 30.11.2026: «jeden Montag
  /// 1 h Rad + 30 min Ercolina» on the old phone.
  static int ercolinaPerWeekOf(XCAthleteState state) {
    final n = state.skiExposure
        .exposureOf(XcModality.ercolinaDoublePoling)
        .sessionCount28d;
    if (n == 0) return 2;
    return (n / 4).round().clamp(1, WeekComposer.maxErcolinaPerWeek);
  }

  /// [ercolinaPerWeekOf] for [athleteId] today.
  int ercolinaPerWeek(String athleteId, {DateTime? now}) =>
      _asOf(now, () => ercolinaPerWeekOf(of(athleteId, now: now).state));

  final Map<String, HardTrace> _hardTraceMemo = {};
  final Map<String, Map<CalendarDay, HardTrace>> _weekHardMemo = {};

  /// XC-HART-2 · Die harten Einheiten der laufenden Kalenderwoche aus Sicht
  /// des heutigen Plans: vorgesehen, vorbei, noch gelegt, und warum weniger.
  HardTrace? hardTrace(String athleteId, {DateTime? now}) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    slotsOf(athleteId, moment, of(athleteId, now: moment).state);
    return _hardTraceMemo['$athleteId|${today.key}|${generation(athleteId)}'];
  });

  final Map<String, SeasonArc> _arcMemo = {};

  /// XC-SAISON-1 · Der Saisonbogen bis zum Rennen (ohne Rennziel: acht
  /// Wochen). Die Wochen im 14-Tage-Plan sind die geplanten; danach schreibt
  /// er die Wochenvorgabe mit denselben Regeln fort und baut jede Woche mit
  /// demselben Planer, als würde plangemäß trainiert.
  SeasonArc seasonArc(String athleteId, {DateTime? now}) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    if (_arcMemo[key] case final arc?) return arc;
    final first = of(athleteId, now: moment);
    final state = first.state;
    final raceDate = state.goal?.raceDate;
    final raceDay = raceDate == null
        ? null
        : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
    final season = _season(athleteId, moment, state);
    // The days the plan shows (Plan, 14 Tage ab heute). Before, this was
    // the composer horizon to the end of the calendar week (20 days from a
    // Tuesday): the week of 14.12. counted as planned, kept no slots, and
    // its days after the 14th showed nowhere (gate «14.easy50E», hart 0
    // von 2, 01.12.2026).
    final horizonEnd = today.addDays(planHorizonDays);
    // XC-BOGEN-1: inside the plan the arc counts what the days show. A
    // day can be shorter than its slot: a test has its fixed protocol
    // (Feldstufentest 90 min in a 120-min hard slot, Jan's week of
    // 30.11.), a technique session on a day with two ski techniques the
    // dose of the one chosen.
    final shown = <CalendarDay, int>{
      for (final d in week(athleteId, now: moment, days: planHorizonDays))
        if (d.doneMinutes == null) d.day: d.minutes,
    };
    final weeks = <SeasonWeek>[];
    for (
      var monday = today.weekStart;
      !season.lastMonday.isBefore(monday) && weeks.length < 52;
      monday = monday.addDays(7)
    ) {
      final p = season.prescriptions[monday];
      if (p == null) continue;
      // A week counts as planned when the 14-day plan holds all of it.
      final planned = monday.addDays(6).isBefore(horizonEnd);
      var plannedMinutes = 0;
      for (var k = 0; k < 7; k++) {
        final d = monday.addDays(k);
        plannedMinutes += shown[d] ?? season.minutes[d] ?? 0;
      }
      final mid = CoachPhase.on(monday.addDays(3), raceDay);
      weeks.add(
        SeasonWeek(
          monday: monday,
          prescription: p,
          phase: mid.label,
          quality: season.quality[monday] ?? const WeekQuality([]),
          planned: planned,
          plannedMinutes: plannedMinutes,
          slots: [
            for (final s in season.slots)
              if (s.day.weekStart == monday) s,
          ],
          hard: season.hard[monday],
          focus: switch (p.label) {
            'Entlastungswoche' => BlockFocus.deload,
            'Taper' || 'Regenerationswoche' => BlockFocus.taper,
            'Einstiegswoche' => BlockFocus.entry,
            'Wettkampfspezifische Woche' ||
            'Generalprobe-Woche' => BlockFocus.specific,
            _ when p.hard.where((h) => h == SlotKind.threshold).length >= 2 =>
              BlockFocus.threshold,
            _ => BlockFocus.base,
          },
        ),
      );
    }
    final arc = SeasonArc(
      weeks: weeks,
      blocks: SeasonArc.blocksOf(weeks),
      goalName: state.goal?.name,
      raceDay: raceDay,
    );
    _arcMemo[key] = arc;
    return arc;
  });

  final Map<String, List<({CalendarDay monday, WeekQuality quality})>>
  _qualityMemo = {};

  /// XC-WOCHE-12 · Die Bauregel-Prüfung der Kalenderwochen im Planhorizont:
  /// Qualitätszahl, Verstöße und – wenn die Verfügbarkeit die Woche formt –
  /// was der Athlet ändern kann.
  List<({CalendarDay monday, WeekQuality quality})> planQuality(
    String athleteId, {
    DateTime? now,
  }) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    if (!_qualityMemo.containsKey(key)) {
      slotsOf(athleteId, moment, of(athleteId, now: moment).state);
    }
    return _qualityMemo[key] ?? const [];
  });

  /// XC-KRANK-1: ist eine feste Einheit mit dieser Intensität hart?
  static bool intenseIntensity(String? intensity) =>
      _intenseIntensity(intensity);

  static bool _intenseIntensity(String? intensity) => switch (intensity) {
    'threshold' || 'vo2max' || 'race' || 'interval' || 'hard' => true,
    _ => false,
  };

  /// Die Sportarten eines Tages als Plätze des Wochenplans.
  /// XC-GATE-1: a day no sport can fill is no training day for the week
  /// plan – ski only and 60 min (snow needs 90, XC-SKI-90). Before, the
  /// planner gave the day 60 min and the day showed a rest day, so a fresh
  /// install with the onboarding week (ski only) lost every weekday.
  static int _trainable(DayAvailability a, bool locked) =>
      locked || _slotSports(a).isNotEmpty ? a.availableMinutes : 0;

  /// XC-DOSIS-PLAN: per sport of [a], the longest session the day unit
  /// may have – the dose of the sport from the history (the longest of its
  /// modalities), and the day's own limit for it. Empty when the dose
  /// follows the athlete's own weekly volume (the unit then fills the
  /// planned minutes) – and for the Ercolina, whose dose the composer
  /// already knows.
  Map<SlotSport, int> _doseCaps(XCAthleteState state, DayAvailability a) {
    if (a.doseFollowsTarget) return const {};
    final caps = <SlotSport, int>{};
    for (final m in a.allowedModalities) {
      final sport = ModalityDoseModel.isSnow(m)
          ? SlotSport.snow
          : m.isRollerSkiing
          ? SlotSport.rollerSki
          : m == XcModality.running
          ? SlotSport.running
          : m == XcModality.cycling
          ? SlotSport.cycling
          : null;
      if (sport == null) continue;
      var cap = engine.doseModel
          .doseFor(
            modality: m,
            exposure: state.skiExposure.exposureOf(m),
            coverage: state.dataCoverage,
          )
          .ceilingMinutes;
      if (a.minuteCaps[m] case final own? when own < cap) cap = own;
      if (cap <= 0) continue;
      caps[sport] = math.max(caps[sport] ?? 0, cap);
    }
    return caps;
  }

  /// XC-ALTERNATIVE-1: the longest session in [m] the athlete tolerates
  /// now: the dose ceiling from the own history (Ercolina: its own dose),
  /// lowered by an own limit (e.g. Rolle ≤ 90 min). Also with an own weekly
  /// volume: that sets the week, not a four-hour run for someone who runs
  /// an hour (real data 6.12.2026). An own Ercolina length is the dose.
  int _chosenCap(
    String athleteId,
    XCAthleteState state,
    DayAvailability a,
    XcModality m,
  ) {
    var cap = 1 << 20;
    {
      final dose = m.isErcolina
          ? _ercolinaDoseOf(athleteId, state).ceilingMinutes
          : engine.doseModel
                .doseFor(
                  modality: m,
                  exposure: state.skiExposure.exposureOf(m),
                  coverage: state.dataCoverage,
                )
                .ceilingMinutes;
      if (dose > 0) cap = dose;
    }
    if (a.minuteCaps[m] case final own? when own < cap) cap = own;
    return cap;
  }

  static Set<SlotSport> _slotSports(DayAvailability a) => {
    for (final m in a.allowedModalities)
      if (ModalityDoseModel.isSnow(m) &&
          a.availableMinutes >= a.snowMinimumMinutes)
        SlotSport.snow
      else if (m.isRollerSkiing)
        SlotSport.rollerSki
      else if (m.isErcolina)
        SlotSport.ercolina
      else if (m == XcModality.running)
        SlotSport.running
      else if (m == XcModality.cycling)
        SlotSport.cycling,
  };

  /// Die Wochenvorgabe des Saisonmodells (Konzept 3.4) für die Woche ab
  /// [monday]: Umfang aus Soll bzw. Budget, Steigerungsgrenze
  /// (XC-UMFANG-2), Entlastungswoche (XC-UMFANG-3) und Taper (XC-PHASE-1);
  /// harte Reize nach Phase und Intensitätsfokus (Konzept 3.3); die lange
  /// Einheit wächst mit dem Umfang.
  WeekPrescription weekPrescription(
    String athleteId, {
    required CalendarDay monday,
    required Map<CalendarDay, int> minutesSoFar,
    required CalendarDay? raceDay,
    required XCAthleteState state,
    Map<CalendarDay, int> lockedSpecial = const {},
    CalendarDay? realKnownBefore,
    bool? thresholdFocus,
  }) {
    final (:userBudget, :chronic, :cap, deload: due) = _volumeLimits(
      athleteId,
      monday,
      minutesSoFar,
    );
    // XC-SAISON-1: no deload in the week before the taper – the taper is
    // the recovery; a deload before it made three light weeks in a row
    // and the build before the race one week shorter (Bosquet et al. 2007;
    // Mujika & Padilla 2003: the taper follows the last overload).
    final taperNext =
        raceDay != null &&
        [for (var k = 7; k < 14; k++) CoachPhase.on(monday.addDays(k), raceDay)]
            .any((p) => p == CoachPhase.taper || p == CoachPhase.race);
    final deload = taperNext ? null : due;
    double meanBefore(CalendarDay start) =>
        _meanWeekBefore(start, minutesSoFar);
    final limits = [?userBudget, ?cap, ?deload?.minutes];
    // Without budget, Soll and progression limit (switched off) the own
    // availability is the frame.
    var minutes = limits.isEmpty
        ? [
            for (var k = 0; k < 7; k++)
              () {
                final d = monday.addDays(k);
                return _availabilityOf(
                  athleteId,
                  d,
                  DateTime(d.year, d.month, d.day, 7).toUtc(),
                ).availableMinutes;
              }(),
          ].fold(0, (a, b) => a + b)
        : limits.reduce(math.min);
    final factorText = progressionFactor.toString().replaceAll('.', ',');
    var limit = limits.isEmpty
        ? 'deine Verfügbarkeit'
        : deload != null && minutes == deload.minutes
        ? deload.early
              ? 'Entlastung vorgezogen, ${(DeloadWeek.factor * 100).round()} %: '
                    'deine Erholungswerte zeigen Ermüdung'
              : 'Entlastungswoche, ${(DeloadWeek.factor * 100).round()} % nach '
                    'drei Aufbauwochen'
        : cap != null && minutes == cap && cap != userBudget
        ? 'Steigerungsgrenze: höchstens $factorText × dein Wochenschnitt der '
              'letzten vier Wochen'
        : weeklyBudgetLabelOf?.call(athleteId) ?? 'dein Wochenbudget';
    // XC-KRANK-1: the week after a longer illness makes nothing up – at
    // most the weekly mean of the four weeks before the illness, also with
    // a set volume (Trainingspraxis).
    int? illnessCap;
    final episodes = illnessOf?.call(athleteId) ?? const <IllnessEpisode>[];
    if (episodes.isNotEmpty) {
      final known = realKnownBefore ?? CalendarDay.ofLocal(clock.now());
      final sick = IllnessReturn.longerBefore(monday, episodes, today: known);
      if (sick != null) {
        final before = meanBefore(sick.from).round();
        if (before > 0 && before < minutes) {
          minutes = illnessCap = before;
          limit =
              'nach der Krankheit höchstens dein Wochenschnitt davor, '
              'nichts wird nachgeholt';
        }
      }
    }
    final phases = [
      for (var k = 0; k < 7; k++) CoachPhase.on(monday.addDays(k), raceDay),
    ];
    final taperDayCount = phases.where((p) => p == CoachPhase.taper).length;
    if (raceDay != null &&
        phases.any((p) => p != CoachPhase.base && p != CoachPhase.specific)) {
      // Day by day: normal days their share of the week, taper days their
      // share of the taper volume, set days (race, activation, recovery)
      // exactly their minutes – before, the set days came on top of a full
      // share and the taper week held 77 % instead of 55 %.
      final taperWeekly = taperFactor * meanBefore(raceDay.addDays(-taperDays));
      // The normal days before the taper carry the usual week – what the
      // last four weeks planned, at most the budget. With the budget alone a
      // 900-min Soll that the availability held to 570 made the taper week
      // 77 % of the usual week once the taper filled its target.
      final usual = meanBefore(monday);
      final normalWeekly = usual > 0
          ? math.min(minutes.toDouble(), usual)
          : minutes.toDouble();
      var sum = 0.0;
      for (var k = 0; k < 7; k++) {
        final d = monday.addDays(k);
        final set = lockedSpecial[d];
        if (set != null) {
          sum += set;
        } else if (phases[k] == CoachPhase.taper) {
          sum += taperWeekly / 7;
        } else if (phases[k] != CoachPhase.race &&
            phases[k] != CoachPhase.recovery) {
          sum += normalWeekly / 7;
        }
      }
      minutes = sum.round();
      // XC-KRANK-1: the taper does not lift the week after an illness.
      if (illnessCap != null) minutes = math.min(minutes, illnessCap);
    }
    final mid = phases[3];
    final hasRace = phases.contains(CoachPhase.race);
    final known = realKnownBefore ?? monday;
    final modelMoment = DateTime(known.year, known.month, known.day, 12);
    final rehearsal =
        raceDay != null &&
        rehearsalWeekOf(athleteId, raceDay) == monday &&
        phases.every((p) => p == CoachPhase.specific);
    final onlyRecovery =
        phases.every((p) => p == CoachPhase.recovery || p == CoachPhase.open) &&
        phases.contains(CoachPhase.recovery);
    final List<SlotKind> hard;
    // XC-TEMPO-4: pyramidal outside the last three weeks before the race.
    var midFirst = false;
    final String label;
    var longShare = .3;
    if (onlyRecovery) {
      hard = const [];
      label = 'Regenerationswoche';
      longShare = 0;
    } else if (_entryWeek(monday, minutesSoFar) &&
        !phases.contains(CoachPhase.race)) {
      // Ohne Trainingsdaten ist die Belastbarkeit unbekannt: erst
      // Grundlage, harte Reize, sobald eigene Einheiten sie belegen
      // (Trainingspraxis).
      hard = const [];
      label = 'Einstiegswoche';
    } else if (taperDayCount > 0 || hasRace) {
      // Intensity stays in the taper (Bosquet et al. 2007): one short hard
      // session, the race is the second.
      hard = hasRace ? const [] : const [SlotKind.vo2max];
      label = 'Taper';
      longShare = 0;
    } else if (rehearsal) {
      // XC-GENERALPROBE-1: the long session carries race-pace blocks; it
      // replaces the threshold session, one VO₂max session stays (none in
      // a deload week: the rehearsal is its intensity).
      // With one quality session a week (XC-MODELL-1) the rehearsal is it.
      hard =
          (deload != null && minutes <= deload.minutes) ||
              intensityModel(athleteId, now: modelMoment).maxQuality < 2
          ? const []
          : const [SlotKind.vo2max];
      label = deload != null && minutes <= deload.minutes
          ? 'Entlastungswoche'
          : 'Generalprobe-Woche';
      longShare = .35;
    } else if (deload != null && minutes <= deload.minutes) {
      hard = const [SlotKind.threshold];
      label = 'Entlastungswoche';
      longShare = .25;
    } else if (mid == CoachPhase.specific) {
      // XC-MODELL-1: the quality sessions follow the athlete's model.
      final model = intensityModel(athleteId, now: modelMoment);
      hard = model.hardKinds(monday, minutes);
      midFirst = model.kind == IntensityKind.pyramidal;
      label = 'Wettkampfspezifische Woche';
      longShare = .35;
    } else {
      final model = intensityModel(athleteId, now: modelMoment);
      final kind = model.kind;
      // XC-HART-1: a threshold gap from the history opens with a threshold
      // block – unless the athlete chose to train polarised.
      final focus =
          kind != IntensityKind.polarised &&
          (thresholdFocus ?? thresholdGap(state));
      hard = focus
          ? (kind == IntensityKind.sessions
                ? const [SlotKind.threshold]
                : const [SlotKind.threshold, SlotKind.threshold])
          : model.hardKinds(monday, minutes);
      midFirst = kind == IntensityKind.pyramidal;
      label = 'Aufbauwoche';
    }
    // XC-ZONEN-2: measured time above LT2 over the ceiling – this week and
    // the next carry no interval day; the quality sessions stay at the
    // threshold until the four-week share is back (Seiler 2010).
    var hardKinds = hard;
    final measured = realKnownBefore == null
        ? null
        : measuredIntensity(athleteId, realKnownBefore);
    if ((measured?.highOver ?? false) &&
        realKnownBefore != null &&
        realKnownBefore.weekStart.daysUntil(monday) <= 7 &&
        hard.contains(SlotKind.vo2max)) {
      hardKinds = [
        for (final k in hard) k == SlotKind.vo2max ? SlotKind.threshold : k,
      ];
    }
    var longMinutes = longShare == 0
        ? 0
        : (((minutes * longShare) / 15).round() * 15).clamp(90, 210);
    // XC-TAPER-2: the last long session before the taper (its week ends
    // within two weeks of the race) is at most as long as the race: the
    // endurance is built, what is left is freshness (Mujika & Padilla 2003;
    // Bosquet et al. 2007: taper of 8–14 days). The race-length cap is
    // Trainingspraxis.
    final raceSeconds = state.goal?.targetDurationSeconds;
    int? longMax;
    if (longMinutes > 0 &&
        raceDay != null &&
        raceSeconds != null &&
        monday.addDays(6).daysUntil(raceDay) <= 14) {
      longMax = math.max(90, ((raceSeconds / 60) / 15).round() * 15);
      longMinutes = math.min(longMinutes, longMax);
    }
    return WeekPrescription(
      minutes: minutes,
      hard: hardKinds,
      longMinutes: longMinutes,
      label: label,
      taper: label == 'Taper',
      deload: label == 'Entlastungswoche',
      rehearsal: rehearsal,
      longMax: longMax,
      limit: label == 'Taper' ? 'Taper, Umfang −45 %' : limit,
      midFirst: midFirst && (raceDay == null || monday.daysUntil(raceDay) > 21),
    );
  }

  static double _meanWeekBefore(
    CalendarDay start,
    Map<CalendarDay, int> minutesSoFar,
  ) {
    var sum = 0;
    for (var k = 1; k <= 28; k++) {
      sum += minutesSoFar[start.addDays(-k)] ?? 0;
    }
    return sum / 4;
  }

  /// Die Grenzen des Wochenumfangs (Konzept 3.4): eigenes Budget bzw. Soll,
  /// Steigerungsgrenze (XC-UMFANG-2) und Entlastungswoche (XC-UMFANG-3).
  ({int? userBudget, double chronic, int? cap, DeloadWeek? deload})
  _volumeLimits(
    String athleteId,
    CalendarDay monday,
    Map<CalendarDay, int> minutesSoFar,
  ) {
    final rules = personalRulesOf(athleteId);
    final userBudget = weeklyBudgetOf?.call(athleteId);
    final chronic = _meanWeekBefore(monday, minutesSoFar);
    final cap = rules.volume.autoRampUp ? rampCapOf(chronic) : null;
    final deload = _deloadWeek(athleteId, monday, userBudget, minutesSoFar);
    return (userBudget: userBudget, chronic: chronic, cap: cap, deload: deload);
  }

  /// Höchstens [progressionFactor] × [chronic], nie unter
  /// [progressionFloorMinutes] (XC-UMFANG-2).
  static int rampCapOf(double chronic) =>
      math.max(progressionFloorMinutes, (progressionFactor * chronic).round());

  /// XC-UMFANG-4 · Wie der Wochenumfang der Woche ab [monday] entsteht, mit
  /// denselben Zahlen wie der Planer: eingestellter Umfang bzw. Soll,
  /// Zeit laut Verfügbarkeit, Steigerungsgrenze, Entlastungswoche, Taper.
  /// Für die Einstellungen, damit «10 h eingestellt, 7,8 h im Plan» eine
  /// sichtbare Ursache hat.
  WeekVolumeExplanation weekVolume(
    String athleteId,
    CalendarDay monday, {
    DateTime? now,
  }) => _asOf(now, () {
    final state = of(athleteId, now: now).state;
    final real = _realMinutesBefore(athleteId, monday, days: 91);
    final (:userBudget, :chronic, :cap, :deload) = _volumeLimits(
      athleteId,
      monday,
      real,
    );
    final raceDate = state.goal?.raceDate;
    final prescription = weekPrescription(
      athleteId,
      monday: monday,
      minutesSoFar: real,
      raceDay: raceDate == null
          ? null
          : CalendarDay(raceDate.year, raceDate.month, raceDate.day),
      state: state,
    );
    final weekly = _weeklyOf(athleteId);
    int? available;
    if (weekly != null) {
      available = 0;
      for (var k = 0; k < 7; k++) {
        final d = monday.addDays(k);
        available =
            available! +
            (dayOverrideOf?.call(athleteId, d)?.dayMinutes ??
                weekly.on(d).minutes);
      }
    }
    final rules = personalRulesOf(athleteId);
    // XC-FOLGE-1: what the plan really holds this week – done days plus the
    // planned ones. Before, «diese Woche im Plan» was the prescription, also
    // when the days could not carry it (only running, the running limit).
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    int? composed;
    String? shortRule;
    if (!monday.addDays(6).isBefore(today)) {
      final season = _season(athleteId, moment, state);
      if (season.slots.any((x) => x.day.weekStart == monday)) {
        composed = 0;
        for (var k = 0; k < 7; k++) {
          composed = composed! + (season.minutes[monday.addDays(k)] ?? 0);
        }
        // The check needs a whole week; for the running week the next
        // one tells, it has the same days and rules.
        String? ruleOf(CalendarDay m) => season.quality[m]?.violations
            .where(
              (v) =>
                  v.rule == 'unter-eigenem-umfang' ||
                  v.rule == 'lange-vor-dem-rennen' ||
                  v.rule == 'dosis',
            )
            .firstOrNull
            ?.rule;
        shortRule =
            ruleOf(monday) ??
            (monday.isBefore(today) ? ruleOf(monday.addDays(7)) : null);
      }
    }
    return WeekVolumeExplanation(
      composedMinutes: composed,
      shortRule: shortRule,
      monday: monday,
      budgetMinutes: userBudget,
      budgetLabel: weeklyBudgetLabelOf?.call(athleteId),
      availableMinutes: available,
      chronicMinutes: chronic.round(),
      rampOn: rules.volume.autoRampUp,
      rampCapMinutes: cap,
      deloadOn: rules.volume.deloadWeeks,
      deloadMinutes: deload?.minutes,
      prescribedMinutes: prescription.minutes,
      label: prescription.label,
      limit: prescription.limit,
      taper: prescription.taper,
      hardSessions: prescription.minutes < const WeekComposer().lowVolumeMinutes
          ? math.min(1, prescription.hard.length)
          : prescription.hard.length,
    );
  });

  /// Unter so vielen bekannten Trainingstagen in 91 Tagen ist die
  /// Belastbarkeit unbelegt ([EntryReason.noData]).
  static const entryTrainingDays = 6;

  /// Nach so vielen Tagen ohne Training beginnt die Woche mit Grundlage.
  static const entryBreakDays = 14;

  /// Ab so langer Pause folgt dem Wiedereinstieg eine weitere Woche
  /// Grundlage, ab der doppelten Länge zwei ([EntryReason.reentry]).
  static const entryLongBreakDays = 28;

  /// XC-EINSTIEG-2 · Warum eine Woche Einstiegswoche ist (keine harten
  /// Reize), aus den Tagen vor [monday] – stabil über die ganze Woche, auch
  /// für die Prognose; `null`: keine.
  /// - [EntryReason.noData]: unter [entryTrainingDays] Trainingstagen in
  ///   91 Tagen, die Belastbarkeit ist unbelegt (neues Konto).
  /// - [EntryReason.pause]: [entryBreakDays] Tage ohne Training.
  /// - [EntryReason.reentry]: nach einer Pause ab [entryLongBreakDays]
  ///   Tagen noch eine Woche Grundlage nach dem ersten Trainingstag, ab
  ///   56 Tagen zwei. Kurze Pausen unter vier Wochen kosten wenig VO₂max,
  ///   längere deutlich mehr (Coyle et al. 1984; Mujika & Padilla 2000);
  ///   die Dauer des Wiedereinstiegs ist Trainingspraxis.
  /// XC-EINSTIEG-1 hielt dazu jede Phase unter sechs Trainingstagen in
  /// 28 und unter zwölf in 91 Tagen für Einstieg: nach jeder längeren
  /// Pause blieb es sechs Wochen und länger dabei, bis zwölf Tage
  /// zusammenkamen – bei Jan 27 % aller Wochen ohne harten Reiz. Gerade bei
  /// wenigen Trainingstagen erhält die Intensität die Leistung
  /// (Hickson et al. 1985); wie viele harte Einheiten die Häufigkeit trägt,
  /// entscheidet der Wochenplan (XC-WOCHE-9).
  static EntryReason? entryReason(
    CalendarDay monday,
    Map<CalendarDay, int> minutes,
  ) {
    bool trained(CalendarDay d) => (minutes[d] ?? 0) >= 20;
    int trainedIn(int days) {
      var n = 0;
      for (var k = 1; k <= days; k++) {
        if (trained(monday.addDays(-k))) n++;
      }
      return n;
    }

    if (trainedIn(entryBreakDays) == 0) return EntryReason.pause;
    if (trainedIn(91) < entryTrainingDays) return EntryReason.noData;
    // The latest first training day after a break, within two weeks.
    for (var k = 1; k <= 14; k++) {
      final d = monday.addDays(-k);
      if (!trained(d)) continue;
      var gap = 0;
      while (gap < 120 && !trained(d.addDays(-gap - 1))) {
        gap++;
      }
      if (gap < entryBreakDays) continue;
      final weeks = gap >= 2 * entryLongBreakDays
          ? 2
          : gap >= entryLongBreakDays
          ? 1
          : 0;
      return k <= 7 * weeks ? EntryReason.reentry : null;
    }
    return null;
  }

  static bool _entryWeek(CalendarDay monday, Map<CalendarDay, int> minutes) =>
      entryReason(monday, minutes) != null;

  /// Konzept 3.3 · Schwellenlücke: kein Schwellenreiz in den letzten 21
  /// Tagen oder weniger als zwei in 28 Tagen. Dann trägt die
  /// Grundlagenphase zwei Schwelleneinheiten pro Woche statt Schwelle und
  /// VO₂max (Seiler 2010; Casado et al. 2022; Jan 2026: rund 95 % Zone 1).
  static bool thresholdGap(XCAthleteState state) {
    final entry = state.stimulusHistory.entries[StimulusType.threshold];
    final last = entry?.lastObservedAt;
    if (last == null) return true;
    if (state.asOf.difference(last).inDays > 21) return true;
    return entry!.frequency28d < 2;
  }

  /// Familien der Tagesengine je Platz des Wochenplans.
  static Set<WorkoutFamilyType> slotFamilies(SlotKind kind) => switch (kind) {
    SlotKind.easy || SlotKind.recovery => const {
      WorkoutFamilyType.easyBase,
      WorkoutFamilyType.techniqueFocus,
      WorkoutFamilyType.doublePolingSpecific,
      WorkoutFamilyType.activeRecovery,
    },
    SlotKind.long => const {
      WorkoutFamilyType.longEndurance,
      WorkoutFamilyType.easyBase,
    },
    SlotKind.threshold => const {
      WorkoutFamilyType.thresholdIntervals,
      WorkoutFamilyType.doublePolingSpecific,
    },
    SlotKind.vo2max => const {
      WorkoutFamilyType.vo2maxIntervals,
      WorkoutFamilyType.doublePolingSpecific,
      WorkoutFamilyType.thresholdIntervals,
    },
    SlotKind.rest => const {},
  };

  /// Die Sportart eines Platzes als Modalität der Engine.
  XcModality? _slotModality(
    String athleteId,
    XCAthleteState state,
    DayAvailability a,
    SlotSport? sport,
    List<CoachDay> before, {
    bool raceTechnique = false,
  }) {
    final goal = state.goal?.modality;
    // XC-RENNTECHNIK-1: hard days of the last eight weeks before the race
    // are skied in the race technique of the goal (specificity, Sandbakk &
    // Holmberg 2017); the wish for classic alternates the other days.
    final want = DailyDecisionEngine.isClassicTechnique(goal);
    if (raceTechnique && want != null) {
      final match = switch (sport) {
        SlotSport.snow => want ? XcModality.skiClassic : XcModality.skiSkating,
        SlotSport.rollerSki =>
          want ? XcModality.rollerSkiClassic : XcModality.rollerSkiSkating,
        _ => null,
      };
      if (match != null && a.isModalityFeasible(match)) return match;
    }
    switch (sport) {
      case null:
        return null;
      case SlotSport.snow:
        // XC-WOCHE-8: with a wish for classic, snow days alternate.
        final classic = classicPreferredOf?.call(athleteId) ?? false;
        if (classic && a.isModalityFeasible(XcModality.skiClassic)) {
          final last = before.reversed
              .map((d) => d.prescription?.modality)
              .where(
                (m) => m == XcModality.skiClassic || m == XcModality.skiSkating,
              )
              .firstOrNull;
          if (last != XcModality.skiClassic) return XcModality.skiClassic;
        }
        if (goal != null && goal.isSnowSkiing && a.isModalityFeasible(goal)) {
          return goal;
        }
        return a.allowedModalities.where(ModalityDoseModel.isSnow).firstOrNull;
      case SlotSport.rollerSki:
        return a.allowedModalities.where((m) => m.isRollerSkiing).firstOrNull;
      case SlotSport.ercolina:
        return XcModality.ercolinaDoublePoling;
      case SlotSport.running:
        return XcModality.running;
      case SlotSport.cycling:
        return XcModality.cycling;
    }
  }

  /// Entscheidet einen Tag innerhalb seines Platzes. Die Verfügbarkeit
  /// wird auf die Minuten des Platzes begrenzt (harte Tage behalten die
  /// Zeit, die ihre Struktur braucht); die Sportart des Platzes wird
  /// bevorzugt, ohne die anderen auszuschließen.
  DailyCoachingDecision _decideSlot({
    required String athleteId,
    required CalendarDay day,
    required DaySlot slot,
    required XCAthleteState state,
    required TrainingNeedResult needs,
    required DayAvailability availability,
    required List<CoachDay> before,
    String? intensityBlock,
    UserOverrideContext? override,
    FemaleAthleteContext? femaleContext,
    PlannedWorkout? planned,
    ObjectiveRecoveryContext? recovery,
    bool controlTest = false,
    int longTempo = 0,
    bool sprints = false,
  }) {
    // XC-KRANK-1: a day of illness or return stays easy and short – no
    // tempo part, no sprints, no control test – and says why first.
    if (IllnessReturn.isIllnessReason(slot.reason)) {
      final d = _decideSlotInner(
        athleteId: athleteId,
        day: day,
        slot: slot,
        state: state,
        needs: needs,
        availability: availability,
        before: before,
        intensityBlock: intensityBlock ?? slot.reason,
        override: override,
        femaleContext: femaleContext,
        planned: planned,
        recovery: recovery,
      );
      if (planned != null || override != null) return d;
      return DailyCoachingDecision(
        decisionDate: d.decisionDate,
        athleteId: athleteId,
        actionType: d.actionType,
        prescribedWorkout: d.prescribedWorkout,
        coachingReason: '${slot.reason} ${d.coachingReason}',
        confidence: d.confidence,
        backwardTrace: d.backwardTrace,
        primaryNeed: d.primaryNeed,
        secondaryNeeds: d.secondaryNeeds,
        safetyConstraintsApplied: d.safetyConstraintsApplied,
        rejectedAlternatives: d.rejectedAlternatives,
        dataLimitations: d.dataLimitations,
        femaleContext: d.femaleContext,
      );
    }
    final decision = _decideSlotInner(
      athleteId: athleteId,
      day: day,
      slot: slot,
      state: state,
      needs: needs,
      availability: availability,
      before: before,
      intensityBlock: intensityBlock,
      override: override,
      femaleContext: femaleContext,
      planned: planned,
      recovery: recovery,
    );
    // XC-KONTROLLE-1: the control test replaces the easy session of its
    // day – not against the athlete's own plan or wish, and not on a
    // morning with strained recovery values (the measurement would show
    // the night, not the training).
    final p = decision.prescribedWorkout;
    // XC-TEMPO-1: the long session of a build week with its tempo part.
    if (longTempo > 0 &&
        p != null &&
        slot.kind == SlotKind.long &&
        planned == null &&
        override == null &&
        !(intensityBlock?.startsWith('Zyklus') ?? false)) {
      if (recovery == null ||
          recovery.status == ObjectiveRecoveryStatus.normal ||
          recovery.status == ObjectiveRecoveryStatus.unknown) {
        final raceDate = state.goal?.raceDate;
        final style = LongTempoStyle.forDaysToRace(
          raceDate == null
              ? null
              : day.daysUntil(
                  CalendarDay(raceDate.year, raceDate.month, raceDate.day),
                ),
        );
        final tempo = p.withLongTempo(style: style, midMinutes: longTempo);
        if (!identical(tempo, p)) {
          return DailyCoachingDecision(
            decisionDate: decision.decisionDate,
            athleteId: athleteId,
            actionType: decision.actionType,
            prescribedWorkout: tempo,
            coachingReason:
                '${decision.coachingReason} ${switch (style) {
                  LongTempoStyle.blocks => 'Aufbauwoche: die lange Einheit trägt zwei Tempoblöcke in Zone 2 – Renntempo auf müden Beinen (Maunder et al. 2021; Blocklänge Trainingspraxis).',
                  LongTempoStyle.finish => 'Sechs Wochen vor dem Rennen: die lange Einheit wird progressiv und schließt mit Tempo in Zone 2 (Torvik et al. 2021; Maunder et al. 2021).',
                  LongTempoStyle.hardFinish => 'Drei Wochen vor dem Rennen: die lange Einheit schließt mit Tempo und einem kurzen Endspurt über der zweiten Schwelle, wie das Ende des Rennens (Torvik et al. 2021).',
                }}',
            confidence: decision.confidence,
            backwardTrace: decision.backwardTrace,
            primaryNeed: decision.primaryNeed,
            secondaryNeeds: decision.secondaryNeeds,
            safetyConstraintsApplied: decision.safetyConstraintsApplied,
            rejectedAlternatives: decision.rejectedAlternatives,
            dataLimitations: decision.dataLimitations,
            femaleContext: decision.femaleContext,
          );
        }
      }
      return decision;
    }
    final setup = controlTestOf?.call(athleteId)?.setup;
    // XC-SPRINT-1: once a week short sprints in an easy session.
    if (sprints &&
        !controlTest &&
        p != null &&
        slot.kind == SlotKind.easy &&
        planned == null &&
        override == null &&
        decision.actionType == CoachingActionType.prescribedWorkout &&
        !_isHardPrescription(p) &&
        (recovery == null ||
            recovery.status == ObjectiveRecoveryStatus.normal ||
            recovery.status == ObjectiveRecoveryStatus.unknown)) {
      final raceDate = state.goal?.raceDate;
      final withSprints = p.withSprints(
        daysToRace: raceDate == null
            ? null
            : day.daysUntil(
                CalendarDay(raceDate.year, raceDate.month, raceDate.day),
              ),
      );
      if (!identical(withSprints, p)) {
        return DailyCoachingDecision(
          decisionDate: decision.decisionDate,
          athleteId: athleteId,
          actionType: decision.actionType,
          prescribedWorkout: withSprints,
          coachingReason:
              '${decision.coachingReason} Einmal pro Woche kurze Sprints in '
              'einer lockeren Einheit: Schnelligkeit für Antritte, ohne die '
              'Erholung eines harten Tages (Torvik et al. 2021).',
          confidence: decision.confidence,
          backwardTrace: decision.backwardTrace,
          primaryNeed: decision.primaryNeed,
          secondaryNeeds: decision.secondaryNeeds,
          safetyConstraintsApplied: decision.safetyConstraintsApplied,
          rejectedAlternatives: decision.rejectedAlternatives,
          dataLimitations: decision.dataLimitations,
          femaleContext: decision.femaleContext,
        );
      }
      return decision;
    }
    if (!controlTest ||
        setup == null ||
        planned != null ||
        override != null ||
        p == null ||
        decision.actionType != CoachingActionType.prescribedWorkout ||
        _isHardPrescription(p) ||
        !(recovery == null ||
            recovery.status == ObjectiveRecoveryStatus.normal ||
            recovery.status == ObjectiveRecoveryStatus.unknown)) {
      return decision;
    }
    // A measuring day, not a volume day: at most an hour, and never longer
    // than the session it replaces (rules and dose already shortened it).
    final test = ControlTest.prescription(
      setup,
      minutes: math.min(ControlTest.maxMinutes, p.totalDurationMinutes),
    );
    return DailyCoachingDecision(
      decisionDate: decision.decisionDate,
      athleteId: athleteId,
      actionType: CoachingActionType.prescribedWorkout,
      prescribedWorkout: test,
      coachingReason:
          'Kontrolltest: alle zwei Wochen dieselbe lockere Messung auf der '
          '${setup.device.label}. Sinkt die Herzfrequenz bei gleicher '
          'Leistung, ist die Ausdauer bei dieser Last besser geworden '
          '(Lamberts et al. 2011; Buchheit 2014). Er ersetzt die lockere '
          'Einheit des Tages. ${slot.reason}',
      confidence: NeedConfidence.high,
      backwardTrace: decision.backwardTrace,
      primaryNeed: decision.primaryNeed,
      secondaryNeeds: decision.secondaryNeeds,
      safetyConstraintsApplied: decision.safetyConstraintsApplied,
      dataLimitations: decision.dataLimitations,
      femaleContext: decision.femaleContext,
    );
  }

  final Map<String, Set<CalendarDay>> _controlMemo = {};
  final Map<String, Map<CalendarDay, int>> _tempoMemo = {};
  final Map<String, Set<CalendarDay>> _sprintMemo = {};
  final Map<String, Map<CalendarDay, WeekPrescription>> _prescriptionMemo = {};

  /// XC-TEMPO-1/2 · Die Tage, deren lange Einheit einen Tempoteil trägt:
  /// der lange Platz jeder Woche mit harten Reizen (keine Entlastung, kein
  /// Taper, keine Generalprobe), wenn der Tag davor und der Tag danach
  /// nicht hart sind. Die letzte lange Einheit vor dem Taper (höchstens
  /// Renndauer, XC-TAPER-2) trägt den harten Schluss.
  Set<CalendarDay> longTempoDays(
    String athleteId,
    DateTime moment,
    XCAthleteState state,
  ) => longTempoMinutes(athleteId, moment, state).keys.toSet();

  /// XC-TEMPO-5: shortest tempo part of a long session.
  static const minTempoMinutes = 20;

  /// XC-MODELL-2 · Wie viele Minuten zwischen den Schwellen die lange
  /// Einheit trägt: was der Richtwert der Woche verlangt, abzüglich der
  /// Schwellen-Einheiten der Woche (je [IntensityModel.thresholdMinutes]
  /// Arbeit, 85 % davon zwischen den Schwellen, wie [ZoneMinutes] sie
  /// zählt). Unter 15 min trägt sie [minTempoMinutes], solange die Woche
  /// in ihrer Toleranz bleibt (XC-TEMPO-5).
  Map<CalendarDay, int> longTempoMinutes(
    String athleteId,
    DateTime moment,
    XCAthleteState state,
  ) {
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    final cached = _tempoMemo[key];
    if (cached != null) return cached;
    final slots = slotsOf(athleteId, moment, state);
    final weeks = _prescriptionMemo[key] ?? const {};
    final model = intensityModel(athleteId, now: moment);
    // A pending step test takes a hard slot and carries less time between
    // the thresholds (two stages, [ZoneMinutes]): the long session makes
    // up for it.
    final raceDate = state.goal?.raceDate;
    final step = predictedStepDay(
      athleteId,
      state,
      needEngine.evaluate(state: state),
      slots,
      raceDate == null
          ? null
          : CalendarDay(raceDate.year, raceDate.month, raceDate.day),
    );
    final midIn = <CalendarDay, double>{};
    for (final s in slots) {
      final m = s.day == step
          ? 8.0
          : s.kind == SlotKind.threshold
          ? IntensityModel.thresholdMinutes * .85
          : 0.0;
      if (m > 0) {
        midIn.update(s.day.weekStart, (n) => n + m, ifAbsent: () => m);
      }
    }
    final out = <CalendarDay, int>{};
    for (var i = 0; i < slots.length; i++) {
      final s = slots[i];
      if (s.kind != SlotKind.long || s.locked) continue;
      if (LongTempoPrescription.blockFor(s.minutes) < 15 &&
          LongTempoPrescription.finishFor(s.minutes) < 20) {
        continue;
      }
      final monday = s.day.weekStart;
      final w = weeks[monday];
      if (w == null || w.deload || w.taper || w.rehearsal || w.hard.isEmpty) {
        continue;
      }
      final prev = i == 0 ? null : slots[i - 1];
      final next = i + 1 < slots.length ? slots[i + 1] : null;
      if ((prev?.kind.isHard ?? false) || (next?.kind.isHard ?? false)) {
        continue;
      }
      final target = model.targetOn(monday).mid;
      final have = midIn[monday] ?? 0;
      final gap = (w.minutes * target / 100 - have).round();
      if (gap >= 15) {
        out[s.day] = gap;
        continue;
      }
      // XC-TEMPO-5: the long session keeps a short tempo part (20 min)
      // when the threshold sessions already fill the week's middle zone,
      // as long as the week stays within its tolerance (target + 4 points):
      // the progressive long session is the race-specific session of a
      // 2-hour race (Torvik et al. 2021), not only a filler. Before, a
      // week with two threshold sessions had a long session without tempo
      // (Jan's phone, Sunday 6.12.2026: 10 + 160 + 10 min).
      if (have + minTempoMinutes <= w.minutes * (target + 4) / 100) {
        out[s.day] = minTempoMinutes;
      }
    }
    return _tempoMemo[key] = out;
  }

  /// The day the plan sets for a pending field step test: the first hard
  /// slot where the test is possible (snow, phase), as the plan loop places
  /// it; null: no test pending or no such day in the horizon.
  CalendarDay? predictedStepDay(
    String athleteId,
    XCAthleteState state,
    TrainingNeedResult needs,
    List<DaySlot> slots,
    CalendarDay? raceDay,
  ) {
    if (!stepTestPending(state, needs)) return null;
    for (final s in slots) {
      if (!s.kind.isHard || _choiceOf(athleteId, s.day) != null) {
        continue;
      }
      final a = _availabilityOf(
        athleteId,
        s.day,
        DateTime(s.day.year, s.day.month, s.day.day, 7).toUtc(),
      );
      if (_assessmentFor(
            athleteId,
            s.day,
            state,
            needs,
            a,
            CoachPhase.on(s.day, raceDay),
          ) !=
          null) {
        return s.day;
      }
    }
    return null;
  }

  /// XC-SPRINT-1 · Je Kalenderwoche ein lockerer Platz mit kurzen Sprints:
  /// mindestens [EasySprintsPrescription.minMinutes], auf Schnee, Rollski
  /// oder Rad (nicht zu Fuß, nicht Ercolina), der Tag danach nicht hart und
  /// nicht in den drei Tagen vor dem Rennen. Schnee vor Rollski vor Rad,
  /// sonst der früheste.
  Set<CalendarDay> sprintDays(
    String athleteId,
    DateTime moment,
    XCAthleteState state,
  ) {
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}|${generation(athleteId)}';
    final cached = _sprintMemo[key];
    if (cached != null) return cached;
    final slots = slotsOf(athleteId, moment, state);
    final raceDate = state.goal?.raceDate;
    final raceDay = raceDate == null
        ? null
        : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
    int rank(SlotSport? s) => switch (s) {
      SlotSport.snow => 0,
      SlotSport.rollerSki => 1,
      SlotSport.cycling => 2,
      _ => 9,
    };
    final best = <CalendarDay, DaySlot>{};
    for (var i = 0; i < slots.length; i++) {
      final s = slots[i];
      if (s.kind != SlotKind.easy ||
          s.locked ||
          s.minutes < EasySprintsPrescription.minMinutes ||
          rank(s.sport) > 2) {
        continue;
      }
      if (raceDay != null && s.day.daysUntil(raceDay) < 3) continue;
      final next = i + 1 < slots.length ? slots[i + 1] : null;
      if (next?.kind.isHard ?? false) continue;
      final w = s.day.weekStart;
      final b = best[w];
      if (b == null || rank(s.sport) < rank(b.sport)) best[w] = s;
    }
    return _sprintMemo[key] = {for (final s in best.values) s.day};
  }

  /// XC-KONTROLLE-1 · Die Tage des Kontrolltests im Plan ab heute: alle
  /// [ControlTest.intervalDays] Tage ein lockerer Platz, an dem das Gerät
  /// des Tests erlaubt ist, nach einem Tag ohne harte oder lange Einheit
  /// und nicht in den zwei Tagen vor dem Rennen. Gezählt wird ab dem
  /// letzten eingetragenen oder zuletzt gezeigten Test.
  Set<CalendarDay> controlTestDays(
    String athleteId,
    DateTime moment,
    XCAthleteState state, {
    TrainingNeedResult? needs,
  }) {
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key =
        '$athleteId|${today.key}|${needs != null}|${generation(athleteId)}';
    final cached = _controlMemo[key];
    if (cached != null) return cached;
    final plan = controlTestOf?.call(athleteId);
    final out = <CalendarDay>{};
    if (plan == null || !plan.setup.enabled) {
      return _controlMemo[key] = out;
    }
    final slots = slotsOf(athleteId, moment, state);
    // The last test the plan showed (stored day decisions) counts like an
    // entered one: an unentered test does not come back every day.
    final from = today.addDays(-ControlTest.intervalDays + 1);
    final shown =
        storage?.proposedDays(
          athleteId,
          fromUtcUs: DateTime(
            from.year,
            from.month,
            from.day,
          ).toUtc().microsecondsSinceEpoch,
          toUtcUs: DateTime(
            today.year,
            today.month,
            today.day,
          ).toUtc().microsecondsSinceEpoch,
          hard: ControlTest.isControlTest,
        ) ??
        const <CalendarDay>{};
    CalendarDay? last = plan.lastDone;
    for (final d in shown) {
      if (last == null || last.isBefore(d)) last = d;
    }
    var due = last?.addDays(ControlTest.intervalDays) ?? today;
    final raceDate = state.goal?.raceDate;
    final raceDay = raceDate == null
        ? null
        : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
    // While the field step test is due it measures: the control test comes
    // a week after the day the plan sets for it, never in the same week
    // (coordinator, 30.11.2026). Without a day for the step test in the
    // horizon the series runs on.
    final step = needs == null
        ? null
        : predictedStepDay(athleteId, state, needs, slots, raceDay);
    if (step != null) {
      final after = step.addDays(7);
      if (due.isBefore(after)) due = after;
    }
    final realIntense = realIntenseDays(athleteId, state, today, moment);
    final device = plan.setup.device;
    for (var i = 0; i < slots.length; i++) {
      final s = slots[i];
      if (s.day.isBefore(due)) continue;
      if (s.kind != SlotKind.easy ||
          s.locked ||
          s.minutes < ControlTest.minMinutes ||
          s.sport == SlotSport.snow ||
          s.sport == SlotSport.rollerSki ||
          // The week's Ercolina session stays (XC-ERCOLINA-3); an Ercolina
          // test is that session.
          (s.sport == SlotSport.ercolina) !=
              (device == ControlTestDevice.ercolina)) {
        continue;
      }
      if (raceDay != null && s.day.daysUntil(raceDay) < 3) continue;
      final prev = i == 0 ? null : slots[i - 1];
      final prevHeavy = prev == null
          ? realIntense.containsKey(s.day.addDays(-1))
          : prev.kind.isHard || prev.kind == SlotKind.long;
      if (prevHeavy) continue;
      final a = _availabilityOf(
        athleteId,
        s.day,
        DateTime(s.day.year, s.day.month, s.day.day, 7).toUtc(),
      );
      final allowed = switch (device) {
        ControlTestDevice.rolle => a.indoorRide,
        ControlTestDevice.ercolina => a.allowedModalities.contains(
          XcModality.ercolinaDoublePoling,
        ),
      };
      if (!allowed) continue;
      out.add(s.day);
      due = s.day.addDays(ControlTest.intervalDays);
    }
    return _controlMemo[key] = out;
  }

  /// XC-KONTROLLE-1: the training of the [days] days before [day], for the
  /// series view: minutes, sessions, ski-specific minutes and the days
  /// with an intense stimulus (as the state classifies them on [day]).
  ({int minutes, int sessions, int skiMinutes, int intenseDays})
  controlTestBlock(String athleteId, CalendarDay day, {int days = 14}) {
    final from = day.addDays(-days);
    final sessions = trainingSessions(
      stateService.storage.loadNormalizedSessions(
        athleteId,
        fromUtcUs: DateTime(
          from.year,
          from.month,
          from.day,
        ).microsecondsSinceEpoch,
        toUtcUs:
            DateTime(day.year, day.month, day.day).microsecondsSinceEpoch - 1,
        limit: null,
      ),
    );
    var minutes = 0, ski = 0;
    for (final s in sessions) {
      final m = s.movingTimeSeconds ~/ 60;
      minutes += m;
      if (s.modality.isSkiing) ski += m;
    }
    final state = stateService.buildCurrentState(
      athleteId: athleteId,
      asOf: DateTime(day.year, day.month, day.day).toUtc(),
    );
    final intenseIds = <String>{
      for (final type in const [
        StimulusType.vo2max,
        StimulusType.threshold,
        StimulusType.speedNeuromuscular,
        StimulusType.doublePolingPower,
        StimulusType.raceSpecific,
      ])
        ...?state.stimulusHistory.entries[type]?.recentSessionIds,
    };
    final intense = <CalendarDay>{
      for (final s in sessions)
        if (intenseIds.contains(s.id)) CalendarDay.ofLocal(s.startedAtLocal),
    };
    return (
      minutes: minutes,
      sessions: sessions.length,
      skiMinutes: ski,
      intenseDays: intense.length,
    );
  }

  DailyCoachingDecision _decideSlotInner({
    required String athleteId,
    required CalendarDay day,
    required DaySlot slot,
    required XCAthleteState state,
    required TrainingNeedResult needs,
    required DayAvailability availability,
    required List<CoachDay> before,
    String? intensityBlock,
    UserOverrideContext? override,
    FemaleAthleteContext? femaleContext,
    PlannedWorkout? planned,
    ObjectiveRecoveryContext? recovery,
  }) {
    final hard = slot.kind.isHard;
    final minutes = hard
        ? math.min(
            availability.availableMinutes,
            math.max(
              slot.minutes,
              math.max(
                ModalityDoseModel.snowMinimumMinutes,
                availability.snowMinimumMinutes,
              ),
            ),
          )
        : math.min(availability.availableMinutes, slot.minutes);
    // XC-UMFANG-LAUF: the week plan placed running where the running
    // limit allows it; on other days another sport carries the session.
    final others = availability.allowedModalities.where(
      (m) => m != XcModality.running,
    );
    final limited = availability.copyWith(
      ercolinaFocus: _ercolinaFocusOf(
        day,
        before,
        diagonalFirst: diagonalWeekly(athleteId, day: day),
      ),
      diagonal: diagonalProgression(athleteId, day: day),
      // A Rollski slot on a day that also has snow is a road session: the
      // snow environment made Rollski infeasible, and the slot became an
      // Ercolina or snow session (gate, January with Rollski and snow).
      environment: slot.sport == SlotSport.rollerSki
          ? TrainingEnvironment.outdoorTrailOrRoad
          : null,
      availableMinutes: minutes,
      targetMinutes: slot.minutes,
      allowedModalities:
          slot.sport != null &&
              slot.sport != SlotSport.running &&
              override == null &&
              others.isNotEmpty
          ? others.toSet()
          : null,
    );
    final toRace = state.goal?.daysUntilGoal(
      asOf: DateTime(day.year, day.month, day.day),
    );
    final modality = _slotModality(
      athleteId,
      state,
      limited,
      slot.sport,
      before,
      raceTechnique:
          hard && toRace != null && toRace > 0 && toRace <= racePaceDays,
    );
    final focus = switch (slot.kind) {
      SlotKind.threshold => TrainingNeedType.threshold,
      SlotKind.vo2max => TrainingNeedType.vo2max,
      _ => null,
    };
    final rules = _rulesOn(athleteId, day);
    DailyCoachingDecision decide(
      DayAvailability a, {
      bool slotted = true,
    }) => engine.decide(
      state: state,
      needResult: needs,
      availability: a,
      personalRules: rules,
      userOverride:
          override ??
          UserOverrideContext(preferredModality: modality, focusNeed: focus),
      femaleContext: femaleContext,
      plannedWorkout: planned,
      objectiveRecovery: recovery,
      intensityBlockReason:
          intensityBlock ??
          (hard ? null : 'Wochenplanung: lockerer Tag im Wochenplan.'),
      longBlockReason: slot.kind == SlotKind.long
          ? null
          : 'Wochenplanung: Die lange Einheit liegt an einem anderen Tag der Woche.',
      repeatBlockedKinds: _repeatBlocked(before),
      repeatBlockReason:
          'Wochenplanung: Dieselbe Einheitsart höchstens zweimal in sieben Tagen und nie an zwei Tagen hintereinander.',
      slotFamilies: slotted && planned == null && override == null
          ? slotFamilies(slot.kind)
          : null,
      slotWantsHard: hard && intensityBlock == null,
      slotReason: _restNote(slot),
    );
    // A snow day is skied in the chosen technique whenever that fits dose
    // and recovery (XC-WOCHE-4/8); a roller-ski day on roller skis.
    if (modality != null &&
        (slot.sport == SlotSport.snow ||
            slot.sport == SlotSport.rollerSki ||
            slot.sport == SlotSport.ercolina) &&
        planned == null) {
      final only = decide(limited.copyWith(allowedModalities: {modality}));
      // A hard slot needs a hard session: an easy result on the slot's
      // modality (dose too long, variant blocked) yields to another sport.
      if (only.prescribedWorkout != null &&
          (!slot.kind.isHard ||
              intensityBlock != null ||
              _isHardPrescription(only.prescribedWorkout!))) {
        return only;
      }
    }
    final decision = decide(limited);
    if (decision.prescribedWorkout != null || planned != null) return decision;
    // Nothing fits the slot (dose, time): free choice within the day.
    final free = decide(limited, slotted: false);
    if (free.prescribedWorkout != null) return free;
    return decide(
      limited.copyWith(allowedModalities: availability.allowedModalities),
      slotted: false,
    );
  }

  /// XC-DOPPEL-1 · Die Zweiteinheit eines Doppeltags: im zweiten
  /// Zeitfenster der Trainingswoche, immer locker (Zone 1), entschieden von
  /// derselben Engine wie die Haupteinheit. Sie entfällt, wenn die
  /// Erholungswerte des Morgens belastet sind (HRV, Ruhepuls, Schlaf) oder
  /// die Haupteinheit nicht locker ist – zusätzlicher Umfang kommt nur auf
  /// einen Körper, der ihn verträgt (Kiviniemi et al. 2007,
  /// doi:10.1007/s00421-007-0552-2). Nüchtern nur früh, nur locker und
  /// höchstens [nuechternMaxMinutes] min: Bei niedriger Intensität leidet
  /// die Leistung nüchtern nicht, bei hoher schon (Aird et al. 2018,
  /// Metaanalyse, doi:10.1111/sms.13054); ob es die Anpassung verbessert,
  /// ist nicht belegt (Trainingspraxis).
  SecondSession? _second({
    required String athleteId,
    required CalendarDay day,
    required DaySlot? slot,
    required XCAthleteState state,
    required TrainingNeedResult needs,
    required DailyCoachingDecision main,
    required List<CoachDay> before,
    ObjectiveRecoveryContext? recovery,
  }) {
    if (slot == null || slot.secondMinutes == 0) return null;
    final mainWorkout = main.prescribedWorkout;
    if (mainWorkout == null || _isHardPrescription(mainWorkout)) return null;
    if (!SecondSession.recoveryAllows(recovery?.status)) {
      return SecondSession.dropped(
        'Zweiteinheit heute gestrichen: Deine Erholungswerte von heute früh '
        'sind belastet. Die Haupteinheit reicht.',
      );
    }
    final def = _weeklyOf(
      athleteId,
    )?.weekday(DateTime(day.year, day.month, day.day).weekday);
    final time = def?.secondTime ?? SessionTime.midday;
    final attached = !(def?.hasSecond ?? false);
    final fasted =
        (def?.secondFasted ?? false) &&
        time == SessionTime.morning &&
        slot.secondMinutes <= nuechternMaxMinutes;
    final dayStart = DateTime(day.year, day.month, day.day, 7).toUtc();
    final availability = _availabilityOf(athleteId, day, dayStart).copyWith(
      availableMinutes: slot.secondMinutes,
      targetMinutes: slot.secondMinutes,
    );
    final secondSlot = DaySlot(
      day: day,
      kind: SlotKind.easy,
      minutes: slot.secondMinutes,
      sport: slot.secondSport,
      reason: [
        attached
            ? 'Direkt nach der Haupteinheit: ein kurzes, lockeres Programm, '
                  'das den Reiz der Woche setzt, ohne die Haupteinheit zu '
                  'stören.'
            : 'Zweiteinheit (${time.label}): locker, sie trägt Umfang, ohne '
                  'die Haupteinheit zu stören.',
        // XC-ERCOLINA-3: why the Ercolina part has its length.
        if (slot.secondSport == SlotSport.ercolina)
          'Ercolina-Dauer: ${_ercolinaDoseOf(athleteId, state).reason}',
      ].join(' '),
    );
    final decision = _decideSlot(
      athleteId: athleteId,
      day: day,
      slot: secondSlot,
      state: state,
      needs: needs,
      availability: availability,
      before: before,
      intensityBlock: 'Doppeltag: Die Zweiteinheit ist immer locker.',
    );
    final p = decision.prescribedWorkout;
    if (p == null || _isHardPrescription(p)) return null;
    return SecondSession(
      decision: decision,
      time: time,
      fasted:
          !attached && fasted && p.totalDurationMinutes <= nuechternMaxMinutes,
      attached: attached,
    );
  }

  /// XC-DOPPEL-1: longest fasted session.
  static const nuechternMaxMinutes = 60;

  static bool _isHardPrescription(WorkoutPrescription p) {
    final stimuli = p.intendedStimuli;
    return stimuli.contains(StimulusType.vo2max) ||
        stimuli.contains(StimulusType.threshold) ||
        stimuli.contains(StimulusType.speedNeuromuscular) ||
        stimuli.contains(StimulusType.doublePolingPower) ||
        stimuli.contains(StimulusType.raceSpecific);
  }

  /// Taper: die letzten [taperDays] Tage vor dem Wettkampf mit
  /// [taperFactor] des Wochenschnitts der vier Wochen davor – Umfang −45 %,
  /// Intensität und Häufigkeit bleiben (Bosquet et al. 2007,
  /// doi:10.1249/mss.0b013e318060f9bb: 8–14 Tage, −41 bis −60 %).
  static const taperDays = 10;
  static const taperShortSessionMinutes = 45;
  static const taperHardMinutes = 55;

  /// At most this long on each of the three days after the race.
  static const recoveryMinutes = 45;

  /// Three days in a row take at most this multiple of their share of the
  /// weekly budget.
  static const spreadFactor = 1.5;

  /// XC-WOCHE-10: the short easy session that breaks a third rest day.
  static const restBreakMinutes = 45;

  /// A deload day with too small a share still gets one short session.
  static const deloadSessionMinutes = 30;
  static const taperFactor = 0.55;

  /// Wochenschnitt der Minuten in [from, to): echte vor heute, ab heute
  /// geplante.
  static double _weeklyMean(
    Map<CalendarDay, int> realBefore,
    List<CoachDay> planned,
    int Function(CoachDay) counted,
    CalendarDay today,
    CalendarDay from,
    CalendarDay to,
  ) {
    var sum = 0;
    for (final e in realBefore.entries) {
      if (!e.key.isBefore(from) &&
          e.key.isBefore(to) &&
          e.key.isBefore(today)) {
        sum += e.value;
      }
    }
    for (final d in planned) {
      if (!d.day.isBefore(from) && d.day.isBefore(to)) sum += counted(d);
    }
    return sum / (from.daysUntil(to) / 7);
  }

  /// Minuten echten Trainings heute bis [moment] (parallele Aufzeichnungen
  /// einer Einheit einmal).
  /// Ab dieser Trainingszeit gilt der heutige Tag als absolviert.
  static const trainedTodayMinutes = 20;

  /// Minuten bereits aufgezeichneten Trainings heute bis [now].
  int doneMinutesToday(String athleteId, {DateTime? now}) => _asOf(now, () {
    final moment = now ?? clock.now();
    return _doneToday(athleteId, CalendarDay.ofLocal(moment.toLocal()), moment);
  });

  int _doneToday(String athleteId, CalendarDay today, DateTime moment) {
    final sessions = trainingSessions(
      stateService.storage.loadNormalizedSessions(
        athleteId,
        fromUtcUs: DateTime(
          today.year,
          today.month,
          today.day,
        ).microsecondsSinceEpoch,
        toUtcUs: moment.microsecondsSinceEpoch,
        limit: null,
      ),
    );
    return sessions.fold(0, (a, s) => a + s.movingTimeSeconds) ~/ 60;
  }

  /// XC-ALTERNATIVE-1 · Alternatives Training: up to [count] sessions for
  /// [day] in another sport than skiing on snow or roller skis, each with
  /// the stimulus of the planned day.
  ///
  /// Each option is the plan as it would be if the athlete chose that sport
  /// (the same path as a real choice), so the card shows exactly what the
  /// plan then holds: the day keeps its place in the week (threshold stays
  /// threshold, easy stays easy, same minutes) with the morning's
  /// readiness, the personal limits and the equipment of the day. Options
  /// that keep the stimulus and the planned load come first; a sport the
  /// sequence rules would not put on that day (XC-FOLGE-1: Ercolina the day
  /// after Ercolina, running after running without running practice) comes
  /// last. The athlete may still pick it: the coach recommends.
  List<AlternativeOption> alternatives(
    String athleteId,
    CalendarDay day, {
    DateTime? now,
    int count = 2,
  }) => _asOf(now, () {
    var moment = now ?? clock.now();
    // A day that has passed: as seen on its morning.
    if (day.isBefore(CalendarDay.ofLocal(moment.toLocal()))) {
      moment = DateTime(day.year, day.month, day.day, 7);
    }
    final today = CalendarDay.ofLocal(moment.toLocal());
    final index = today.daysUntil(day);
    final asOf = today == day
        ? moment.toUtc()
        : DateTime(day.year, day.month, day.day, 7).toUtc();
    CoachDay? planDay(List<CoachDay> plan) =>
        index < plan.length ? plan[index] : null;

    // The plan without a choice for this day: what the alternative stands
    // in for.
    final chosen = modalityChoiceOf?.call(athleteId, day);
    final plan = chosen == null
        ? week(athleteId, now: moment, days: index + 1)
        : _trialWeek(athleteId, day, null, moment, index + 1);
    final planned = planDay(plan);
    if (planned == null) return const [];
    final plannedWorkout = planned.mainMinutes > 0
        ? planned.prescription
        : null;
    final plannedLoad = plannedWorkout == null
        ? null
        : PlannedLoad.of(plannedWorkout);

    final base = _availabilityOf(athleteId, day, asOf, ignoreChoice: true);
    final options = <XcModality>{
      ...base.allowedModalities.where(
        (m) => !(m.isSkiing && !m.isErcolina) && !m.isRollerSkiing,
      ),
    };
    if (options.length < count + 1) {
      final rules = personalRulesOf(athleteId);
      options.addAll(
        const {
          XcModality.cycling,
          XcModality.running,
        }.where((m) => rules.exclusionsOf(m, day).isEmpty),
      );
    }
    if (plannedWorkout != null) options.remove(plannedWorkout.modality);

    // XC-FOLGE-1: what the day before holds (trained, else planned).
    final before = <XcModality>{};
    if (index == 0) {
      final real = _realMinutesBefore(athleteId, today, days: 1);
      if ((real[today.addDays(-1)] ?? 0) >= 10) {
        for (final m in const [
          XcModality.ercolinaDoublePoling,
          XcModality.running,
        ]) {
          final r = _realMinutesBefore(athleteId, today, days: 1, only: {m});
          if ((r[today.addDays(-1)] ?? 0) >= 10) before.add(m);
        }
      }
    } else {
      final prev = plan[index - 1];
      for (final p in [
        if (prev.mainMinutes > 0) prev.prescription,
        if (prev.secondMinutes > 0) prev.second?.prescription,
      ]) {
        if (p != null) before.add(p.modality);
      }
    }
    final regularRunner = WeekComposer.hardRunningOk(
      _realMinutesBefore(
        athleteId,
        today,
        days: 28,
        only: const {XcModality.running},
      ),
      day.weekStart,
    );

    final result = <AlternativeOption>[];
    for (final m in options) {
      final trial = planDay(_trialWeek(athleteId, day, m, moment, index + 1));
      final decision = trial?.decision;
      final p = trial == null || trial.mainMinutes == 0
          ? null
          : trial.prescription;
      if (decision == null || p == null || p.modality != m) continue;
      final sequence = (m.isErcolina && before.any((b) => b.isErcolina))
          ? 'Am Vortag ist schon Ercolina: zwei Tage am Stück belasten dieselben Arm- und Rumpfmuskeln.'
          : (m == XcModality.running &&
                before.contains(XcModality.running) &&
                !regularRunner)
          ? 'Am Vortag ist schon Laufen: ohne regelmäßige Laufpraxis kein zweiter Lauftag am Stück.'
          : null;
      result.add(
        AlternativeOption(
          decision: decision,
          planned: plannedLoad,
          load: PlannedLoad.of(p),
          plannedHard:
              plannedWorkout != null && _isHardPrescription(plannedWorkout),
          hard: _isHardPrescription(p),
          sequenceNote: sequence,
        ),
      );
    }
    // Ski-specific sports first among equals (Ercolina before running before
    // cycling), as in the week plan (Sandbakk & Holmberg 2017).
    int specific(XcModality m) => m.isErcolina
        ? 0
        : m == XcModality.running
        ? 1
        : 2;
    result.sort((a, b) {
      final s =
          (a.sequenceNote == null ? 0 : 1) - (b.sequenceNote == null ? 0 : 1);
      if (s != 0) return s;
      final k = (a.keepsStimulus ? 0 : 1) - (b.keepsStimulus ? 0 : 1);
      if (k != 0) return k;
      final d = a.loadGap.abs().compareTo(b.loadGap.abs());
      if (d != 0) return d;
      return specific(a.modality).compareTo(specific(b.modality));
    });
    return result.take(count).toList();
  });

  /// The plan of the first [days] days as it would be with [modality]
  /// chosen for [day] (null: no choice). The memos of the real plan are
  /// kept and restored.
  /// XC-TAUSCH-1 · Tage tauschen: was der Tausch von [a] und [b] ergäbe.
  ///
  /// Beide Tage bekommen die Einheit des anderen, wie sie jetzt im Plan
  /// steht, und dessen Verfügbarkeit; der Coach plant die übrigen Tage der
  /// Woche darum herum. [SwapPreview.warnings] nennt die Schutzregeln, die
  /// der Tausch berührt (Abstand harter Tage, Ercolina oder Laufen zwei
  /// Tage am Stück, zwei sehr lange Tage hintereinander) – sie warnen, der
  /// Athlet darf trotzdem tauschen. [SwapPreview.blocked] sagt, warum zwei
  /// Tage gar nicht getauscht werden können.
  SwapPreview swapPreview(
    String athleteId,
    CalendarDay a,
    CalendarDay b, {
    DateTime? now,
  }) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    if (a == b) {
      return const SwapPreview(swap: null, blocked: 'Derselbe Tag.');
    }
    if (a.isBefore(today) || b.isBefore(today)) {
      return const SwapPreview(
        swap: null,
        blocked: 'Vergangene Tage lassen sich nicht mehr tauschen.',
      );
    }
    if (a.weekStart != b.weekStart) {
      return const SwapPreview(
        swap: null,
        blocked:
            'Getauscht wird innerhalb einer Woche (Montag bis Sonntag), '
            'damit der Wochenumfang und die harten Einheiten der Woche '
            'gleich bleiben.',
      );
    }
    final state = of(athleteId, now: moment).state;
    final slots = slotsOf(athleteId, moment, state);
    DaySlot? slotOn(CalendarDay d) =>
        slots.where((s) => s.day == d).firstOrNull;
    for (final d in [a, b]) {
      final why = swapBlocker(athleteId, d, now: moment, slot: slotOn(d));
      if (why != null) return SwapPreview(swap: null, blocked: why);
    }
    final sa = slotOn(a), sb = slotOn(b);
    if (sa == null || sb == null) {
      return const SwapPreview(
        swap: null,
        blocked: 'Der Tag liegt außerhalb des Plans.',
      );
    }
    final swap = DaySwap(
      a: a,
      b: b,
      placeA: SwapPlace.of(sa),
      placeB: SwapPlace.of(sb),
    );
    final saved = _trialSwap;
    final stash = _stashMemos(athleteId);
    _trialSwap = (athleteId: athleteId, swap: swap);
    try {
      return SwapPreview(
        swap: swap,
        warnings: _swapWarnings(athleteId, swap, moment, state, today),
      );
    } finally {
      _trialSwap = saved;
      _stashMemos(athleteId);
      stash();
    }
  });

  /// Why [day] cannot be swapped; null: it can.
  String? swapBlocker(
    String athleteId,
    CalendarDay day, {
    DateTime? now,
    DaySlot? slot,
  }) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final name = '${_weekdayName(day)} ${day.day}.${day.month}.';
    if (day.isBefore(today)) return '$name ist vorbei.';
    if (swapOf(athleteId, day) case final s?) {
      final p = s.partnerOf(day)!;
      return '$name ist schon mit ${_weekdayName(p)} ${p.day}.${p.month}. '
          'getauscht. Heb den Tausch zuerst auf.';
    }
    if (dayOverrideOf?.call(athleteId, day) case final span?) {
      return '$name gehört zu «${span.kind.label}». Ein eingetragener '
          'Zeitraum bleibt, wo er ist.';
    }
    if (modalityChoiceOf?.call(athleteId, day) case final m?) {
      return 'Für $name hast du ${m.label} gewählt. Setz die Wahl zuerst '
          'zurück.';
    }
    final s =
        slot ??
        slotsOf(
          athleteId,
          moment,
          of(athleteId, now: moment).state,
        ).where((x) => x.day == day).firstOrNull;
    if (s == null) return '$name liegt außerhalb des Plans.';
    if (s.locked) {
      return '$name steht fest (${s.reason.isEmpty ? 'fester Tag' : s.reason}) '
          'und bleibt, wo er ist.';
    }
    return null;
  });

  List<String> _swapWarnings(
    String athleteId,
    DaySwap swap,
    DateTime moment,
    XCAthleteState state,
    CalendarDay today,
  ) {
    final slots = slotsOf(athleteId, moment, state);
    final byDay = {for (final s in slots) s.day: s};
    final gap = _composerFor(
      athleteId,
      state,
      responseProfile(athleteId, now: moment),
    ).minHardGapDays;
    final realIntense = realIntenseDays(athleteId, state, today, moment);
    final realErcolina = _realMinutesBefore(
      athleteId,
      today,
      days: 7,
      only: const {XcModality.ercolinaDoublePoling},
    );
    final realRunning = _realMinutesBefore(
      athleteId,
      today,
      days: 28,
      only: const {XcModality.running},
    );
    final realAll = _realMinutesBefore(athleteId, today, days: 7);
    bool hard(CalendarDay d) => d.isBefore(today)
        ? realIntense.containsKey(d)
        : (byDay[d]?.kind.isHard ?? false);
    bool sport(CalendarDay d, SlotSport x, Map<CalendarDay, int> real) =>
        d.isBefore(today)
        ? (real[d] ?? 0) >= 10
        : byDay[d]?.sport == x || byDay[d]?.secondSport == x;
    int minutes(CalendarDay d) =>
        d.isBefore(today) ? realAll[d] ?? 0 : byDay[d]?.totalMinutes ?? 0;
    String name(CalendarDay d) =>
        '${_weekdayName(d).substring(0, 2)} ${d.day}.${d.month}.';
    final regularRunner = WeekComposer.hardRunningOk(
      realRunning,
      swap.a.weekStart,
    );
    final out = <String>{};
    for (final d in [swap.a, swap.b]) {
      final s = byDay[d];
      if (s == null) continue;
      if (s.kind.isHard) {
        for (var k = -(gap - 1); k <= gap - 1; k++) {
          final o = d.addDays(k);
          if (k == 0 || !hard(o)) continue;
          final (x, y) = o.isBefore(d) ? (o, d) : (d, o);
          out.add(
            'Harte Einheiten am ${name(x)} und ${name(y)}: nur '
            '${x.daysUntil(y)} ${x.daysUntil(y) == 1 ? 'Tag' : 'Tage'} '
            'Abstand, empfohlen sind mindestens $gap (Erholung zwischen '
            'intensiven Tagen).',
          );
        }
      }
      for (final o in [d.addDays(-1), d.addDays(1)]) {
        final (x, y) = o.isBefore(d) ? (o, d) : (d, o);
        if (hard(x) && byDay[y]?.kind == SlotKind.long) {
          out.add(
            'Die lange Einheit am ${name(y)} folgt direkt auf die harte '
            'Einheit am ${name(x)}: Die lange Einheit gelingt auf frischen '
            'Beinen besser.',
          );
        }
        if (sport(x, SlotSport.ercolina, realErcolina) &&
            sport(y, SlotSport.ercolina, realErcolina)) {
          out.add(
            'Ercolina am ${name(x)} und ${name(y)}: zwei Tage am Stück '
            'belasten dieselben Arm- und Rumpfmuskeln.',
          );
        }
        if (!regularRunner &&
            sport(x, SlotSport.running, realRunning) &&
            sport(y, SlotSport.running, realRunning)) {
          out.add(
            'Laufen am ${name(x)} und ${name(y)}: ohne regelmäßige '
            'Laufpraxis kein zweiter Lauftag am Stück.',
          );
        }
        if (minutes(x) >= WeekQuality.veryLongMinutes &&
            minutes(y) >= WeekQuality.veryLongMinutes) {
          out.add('Zwei sehr lange Tage am Stück (${name(x)} und ${name(y)}).');
        }
      }
    }
    return out.toList();
  }

  List<CoachDay> _trialWeek(
    String athleteId,
    CalendarDay day,
    XcModality? modality,
    DateTime moment,
    int days,
  ) {
    final saved = _trial;
    final stash = _stashMemos(athleteId);
    _trial = (athleteId: athleteId, day: day, modality: modality);
    try {
      return week(athleteId, now: moment, days: days);
    } finally {
      _trial = saved;
      _stashMemos(athleteId);
      stash();
    }
  }

  /// XC-WOCHE-2: dieselbe Einheitsart (außer Grundlage, lang, Regeneration)
  /// höchstens zweimal in sieben Tagen und nie an zwei Tagen hintereinander.
  /// XC-ERCOLINA-5: the place of [day] in the rotation of the easy
  /// Ercolina session – two places per calendar week, counted on from the
  /// week before, plus the easy Ercolina sessions earlier in this week. A
  /// date keeps its focus when the plan is computed again.
  ///
  /// XC-SEITE-1: with [diagonalFirst] the first easy Ercolina session of the
  /// week is the diagonal pull; the others rotate behind it.
  static int _ercolinaFocusOf(
    CalendarDay day,
    List<CoachDay> before, {
    bool diagonalFirst = false,
  }) {
    final monday = day.weekStart;
    final week =
        DateTime.utc(
          monday.year,
          monday.month,
          monday.day,
        ).difference(DateTime.utc(2026, 1, 5)).inDays ~/
        7;
    var n = 0;
    for (final d in before) {
      if (d.day.isBefore(monday) || !d.day.isBefore(day)) continue;
      for (final p in [d.prescription, d.second?.prescription]) {
        if (p != null && p.isFreeErcolinaEasy) n++;
      }
    }
    if (diagonalFirst) {
      if (n == 0) return ErcolinaFocus.diagonal.index;
      final others = [
        for (final f in ErcolinaFocus.values)
          if (f != ErcolinaFocus.diagonal) f.index,
      ];
      return others[(week * 2 + n) % others.length];
    }
    return week * 2 + n;
  }

  final Map<String, List<DiagonalSession>> _diagonalMemo = {};

  /// The Ercolina sessions of [athleteId] with enough single-arm strokes.
  List<DiagonalSession> _diagonalSessions(String athleteId) =>
      _diagonalMemo.putIfAbsent(
        '$athleteId|',
        () => [
          for (final s in stateService.storage.loadNormalizedSessions(
            athleteId,
            fromUtcUs: clock
                .now()
                .subtract(const Duration(days: 365))
                .microsecondsSinceEpoch,
            limit: null,
          ))
            ?DiagonalSession.of(s),
        ],
      );

  /// What is known on [day]: never later than now, so that a plan weeks ahead
  /// does not read the days between as a break.
  DateTime _knownAt(CalendarDay? day) {
    final now = clock.now().toLocal();
    if (day == null) return now;
    final at = DateTime(day.year, day.month, day.day);
    return at.isBefore(now) ? at : now;
  }

  /// XC-SEITE-1: what the diagonal sessions say about the two sides.
  SideFinding sideFinding(String athleteId, {CalendarDay? day}) =>
      SideFinding.of(_diagonalSessions(athleteId), now: _knownAt(day));

  /// XC-SEITE-1: the next step of the diagonal pull.
  DiagonalProgression diagonalProgression(
    String athleteId, {
    CalendarDay? day,
  }) => DiagonalProgression.of(_diagonalSessions(athleteId), now: _knownAt(day))
      .withOwn(diagonalMinutesOf?.call(athleteId))
      .because(
        diagonalWeekly(athleteId, day: day)
            ? sideFinding(athleteId, day: day).text
            : null,
      );

  /// Whether each week gets a diagonal session: a recurring side difference,
  /// unless the athlete switched it off.
  bool diagonalWeekly(String athleteId, {CalendarDay? day}) =>
      (weakSideOf?.call(athleteId) ?? true) &&
      sideFinding(athleteId, day: day).kind == SideFindingKind.recurring;

  static Set<String> _repeatBlocked(List<CoachDay> before) {
    String? kind(CoachDay d) => switch (d.prescription) {
      final p? => DailyDecisionEngine.kindOf(p),
      null => null,
    };
    final window = before.reversed.take(6).map(kind).nonNulls.toList();
    return {
      if (before.isNotEmpty) ?kind(before.last),
      for (final k in window.toSet())
        if (window.where((w) => w == k).length >= 2) k,
    };
  }

  /// XC-HRV-1 · Die Bereitschaft für eine harte Einheit an [day]: HRV,
  /// sonst Ruhepuls, sonst der Check-in von diesem Tag, sonst (XC-HRV-2)
  /// der Puls bei gleicher Leistung in der lockeren Einheit von gestern.
  HardDayReadiness readinessOn(
    String athleteId,
    CalendarDay day,
    XCAthleteState state,
  ) {
    final c = state.subjectiveReadiness;
    final at = c.recordedAt;
    final checkedToday = at != null && CalendarDay.ofLocal(at.toLocal()) == day;
    final recovery = recoveryOf?.call(athleteId, day);
    final readiness = HardDayReadiness.of(
      recovery: recovery,
      checkIn: checkedToday ? c : null,
    );
    if (readiness.source != ReadinessSource.none) return readiness;
    return HardDayReadiness.of(
      load: loadHeartRateOn(
        athleteId,
        day,
        hardDays: realIntenseDays(
          athleteId,
          state,
          day,
          DateTime(day.year, day.month, day.day),
        ).keys.toSet(),
      ),
    );
  }

  /// Der Satz eines Ruhetags: ein zusätzlicher Ruhetag und ein Tag der
  /// Krankheit sprechen für sich.
  static String _restNote(DaySlot slot) =>
      slot.reason.startsWith(RestNeed.prefix) ||
          IllnessReturn.isIllnessReason(slot.reason)
      ? slot.reason
      : 'Wochenplanung: ${slot.reason}';

  /// XC-KRANK-1 · Was Krankheit und Wiedereinstieg an [day] erlauben;
  /// null: nichts. [realMinutes]: die echten Minuten vor [today];
  /// [dayMinutes]: die Zeit des Tages laut Trainingswoche. Ein fester
  /// Ruhetag der Woche und «Heute frei» (eine Pause) bleiben, was sie sind.
  IllnessDay? _illnessDay(
    String athleteId,
    CalendarDay day,
    CalendarDay today,
    Map<CalendarDay, int> realMinutes,
    int dayMinutes,
  ) {
    final episodes = illnessOf?.call(athleteId) ?? const <IllnessEpisode>[];
    if (episodes.isEmpty) return null;
    if (dayOverrideOf?.call(athleteId, day)?.kind == SpanKind.pause) {
      return null;
    }
    final e = IllnessReturn.episodeFor(day, episodes);
    if (e == null) return null;
    // The usual training day before the illness: mean of the days with
    // 20 min or more in the four weeks before it.
    var sum = 0, n = 0;
    for (var k = 1; k <= 28; k++) {
      final m = realMinutes[e.from.addDays(-k)] ?? 0;
      if (m >= 20) {
        sum += m;
        n++;
      }
    }
    return IllnessReturn.on(
      day,
      episodes,
      today: today,
      dayMinutes: dayMinutes,
      usualMinutes: n == 0 ? null : (sum / n).round(),
    );
  }

  /// XC-KRANK-1 · Was Krankheit und Wiedereinstieg an [day] erlauben, wie
  /// der Plan von heute ([now]) es sieht; null: nichts.
  IllnessDay? illnessOn(String athleteId, CalendarDay day, {DateTime? now}) =>
      _asOf(now, () {
        final moment = now ?? clock.now();
        final today = CalendarDay.ofLocal(moment.toLocal());
        return _illnessDay(
          athleteId,
          day,
          today,
          _realMinutesBefore(athleteId, today, days: 91),
          _availabilityOf(
            athleteId,
            day,
            DateTime(day.year, day.month, day.day, 7).toUtc(),
          ).availableMinutes,
        );
      });

  /// XC-RUHE-2 · Der zusätzliche Ruhetag von heute ([now]), wie der Plan
  /// ihn sieht; null: kein Bedarf.
  RestNeed? restNeedToday(String athleteId, {DateTime? now}) => _asOf(now, () {
    final moment = now ?? clock.now();
    final day = CalendarDay.ofLocal(moment);
    final state = of(athleteId, now: moment).state;
    return restNeedOn(
      athleteId,
      day,
      state,
      readinessOn(athleteId, day, state),
      _realMinutesBefore(athleteId, day, days: 91),
    );
  });

  /// XC-RUHE-2 · Verlangt der Morgen von [day] einen zusätzlichen
  /// Ruhetag? Nachtwerte von heute und den zwei Morgen davor, der
  /// Check-in von heute und die Bereitschaft [readiness]; [realMinutes]
  /// sind die echten Minuten der Tage davor.
  RestNeed? restNeedOn(
    String athleteId,
    CalendarDay day,
    XCAthleteState state,
    HardDayReadiness readiness,
    Map<CalendarDay, int> realMinutes,
  ) {
    final c = state.subjectiveReadiness;
    final at = c.recordedAt;
    final checkedToday = at != null && CalendarDay.ofLocal(at.toLocal()) == day;
    return RestNeed.of(
      recovery: recoveryOf?.call(athleteId, day),
      before: [
        for (var k = 1; k < RestNeed.persistentMornings; k++)
          recoveryOf?.call(athleteId, day.addDays(-k)),
      ],
      restedRecently: [
        for (var k = 1; k < RestNeed.persistentMornings; k++)
          (realMinutes[day.addDays(-k)] ?? 0) < 20,
      ].any((r) => r),
      checkIn: checkedToday ? c : null,
      readiness: readiness,
    );
  }

  /// XC-HRV-2 · Die lockere Einheit von gestern gegen die eigene Beziehung
  /// Puls ↔ Leistung der acht Wochen davor.
  LoadHeartRateCheck? loadHeartRateOn(
    String athleteId,
    CalendarDay day, {
    Set<CalendarDay> hardDays = const {},
  }) {
    final from = day.addDays(-LoadHeartRateCheck.baselineDays);
    return LoadHeartRateCheck.of(
      trainingSessions(
        stateService.storage.loadNormalizedSessions(
          athleteId,
          fromUtcUs: DateTime(
            from.year,
            from.month,
            from.day,
          ).microsecondsSinceEpoch,
          toUtcUs: DateTime(
            day.year,
            day.month,
            day.day,
          ).microsecondsSinceEpoch,
          limit: null,
        ),
      ),
      day,
      hardDays: hardDays,
    );
  }

  /// XC-ERHOLUNG-3 · Warum der dritte lockere Tag heute bleibt, in einem
  /// Satz.
  static String heldBackReason(HardDayReadiness readiness) {
    if (readiness.hold) return readiness.holdSentence;
    if (readiness.source == ReadinessSource.none) {
      return 'Ohne HRV, Ruhepuls, Check-in von heute oder eine lockere '
          'Einheit mit Leistung von gestern gilt dein geplanter dritter '
          'lockerer Tag; sagen diese Werte «erholt», wäre die harte Einheit '
          'heute freigegeben.';
    }
    return 'Heute nicht freigegeben: Deine Morgenwerte '
        '(${readiness.sourceLabel}: ${readiness.basis}) sind nicht alle im '
        'Normalbereich, darum bleibt es beim geplanten lockeren Tag.';
  }

  /// XC-ERHOLUNG-3 · Der Grund in einem Satz vorn: warum die harte Einheit
  /// heute schon kommt oder noch wartet.
  static DailyCoachingDecision _releaseNote(
    DailyCoachingDecision decision,
    DaySlot slot,
    String? block,
    HardDayReadiness readiness,
  ) {
    if (decision.actionType != CoachingActionType.prescribedWorkout) {
      return decision;
    }
    if (block == null &&
        slot.kind.isHard &&
        slot.reason.startsWith(WeekComposer.releasedPrefix)) {
      return decision.withLeadingReason(
        slot.reason.substring(0, slot.reason.indexOf(').') + 2),
      );
    }
    final held = heldBackReason(readiness);
    if (block != null && block.endsWith(held)) {
      return decision.withLeadingReason(held);
    }
    // XC-HRV-1: a morning that holds the hard session says so, with the
    // signal that steered it.
    if (readiness.hold && !slot.kind.isHard) {
      return decision.withLeadingReason(readiness.holdSentence);
    }
    return decision;
  }

  /// Polarisierte Woche: höchstens zwei intensive Tage in sieben, nie zwei
  /// intensive Tage hintereinander, keine Intensität nach dem Wettkampf.
  static String? _spacingBlock(
    List<CoachDay> before,
    CoachPhase phase, {
    required CalendarDay day,
    Map<CalendarDay, Set<StimulusEvidenceSource>> realIntense = const {},
    TrainingResponseProfile response = TrainingResponseProfile.empty,
    Map<CalendarDay, int> realMinutes = const {},
    HardDayReadiness readiness = HardDayReadiness.unknown,
  }) {
    if (phase == CoachPhase.recovery) {
      return 'Wochenplanung: Regeneration nach dem Wettkampf, kein intensiver Reiz.';
    }
    return _intenseSpacing(
          {
            for (final d in before)
              if (d.isIntense) d.day,
            ...realIntense.keys,
          },
          day,
          real: realIntense,
          response: response,
          readiness: readiness,
        ) ??
        _learnedLongBlock(response, day, {
          for (final d in before)
            if (d.minutes >= TrainingResponseModel.longMinutes) d.day,
          for (final e in realMinutes.entries)
            if (e.value >= TrainingResponseModel.longMinutes) e.key,
        });
  }

  /// XC-REAKTION-1: Belasten lange Tage den Athleten nachweislich bis zum
  /// nächsten Morgen, folgt auf einen langen Tag kein intensiver Reiz.
  static String? _learnedLongBlock(
    TrainingResponseProfile response,
    CalendarDay day,
    Set<CalendarDay> longDays,
  ) {
    if (!response.longNeedsEasyNextDay) return null;
    if (!longDays.contains(day.addDays(-1))) return null;
    return 'Wochenplanung: ${response.longReason}';
  }

  /// Walther et al. 2025 (C-XC05): skiers kept on average 3.6 days
  /// (preparation) and 3.0 days (competition period) between intense
  /// sessions – at least two easy days in between, at most two intense
  /// sessions in seven days. Counts planned and measured intense days.
  static String? _intenseSpacing(
    Set<CalendarDay> intense,
    CalendarDay day, {
    Map<CalendarDay, Set<StimulusEvidenceSource>> real = const {},
    TrainingResponseProfile response = TrainingResponseProfile.empty,
    HardDayReadiness readiness = HardDayReadiness.unknown,
  }) {
    bool within(CalendarDay d, int days) {
      final gap = d.daysUntil(day);
      return gap >= 1 && gap <= days;
    }

    // XC-REAKTION-1: Ist die eigene HRV zwei Tage nach intensiven Einheiten
    // noch bedeutsam gesenkt, folgt ein dritter lockerer Tag – als
    // Planungsannahme. XC-ERHOLUNG-3: Zeigt die Nacht vor dem Tag Erholung
    // im Normalbereich, entfällt er.
    if (response.intenseNeedsThirdEasyDay &&
        !readiness.ready &&
        !intense.any((d) => within(d, 2))) {
      final third = intense.where((d) => d.daysUntil(day) == 3).firstOrNull;
      if (third != null) {
        return 'Wochenplanung: Am ${_dayLabel(third)} war ein intensiver Tag'
            '${real.containsKey(third) ? ' (${intensityBasis(real[third]!)})' : ' (geplant)'}. '
            '${response.intenseReason} ${heldBackReason(readiness)}';
      }
    }

    // Jüngster Tag zuerst. XC-HRV-1: a morning that says ready needs one
    // easy day since the last hard one (Trainingspraxis), not two.
    final near =
        intense.where((d) => within(d, readiness.ready ? 1 : 2)).toList()
          ..sort((a, b) => a.daysUntil(b));
    if (near.isNotEmpty) {
      final actual = near.where(real.containsKey).toList();
      if (actual.isEmpty) {
        return 'Wochenplanung: Zwischen zwei intensiven Einheiten liegen mindestens zwei lockere Tage '
            '(Langläufer im Mittel 3,6 Tage in der Vorbereitung, Walther et al. 2025).';
      }
      final d = actual.first;
      return 'Wochenplanung: Am ${_dayLabel(d)} wurde tatsächlich intensiv trainiert '
          '(${intensityBasis(real[d]!)}). Zwischen zwei intensiven Einheiten liegen '
          'mindestens zwei lockere Tage (Walther et al. 2025).';
    }
    final week = intense.where((d) => within(d, 6)).toList();
    if (week.length >= 2) {
      final actual = week.where(real.containsKey).toList();
      return 'Wochenplanung: Zwei intensive Einheiten in den letzten sieben Tagen sind erreicht'
          '${actual.isEmpty ? '' : ' (inklusive tatsächlich absolvierter: ${[for (final d in actual) '${_dayLabel(d)} ${intensityBasis(real[d]!)}'].join('; ')})'}.';
    }
    return null;
  }

  static String _dayLabel(CalendarDay d) => '${d.day}.${d.month}.';

  /// Benennt, woraus die Intensität eines echten Tages abgeleitet ist.
  /// Sensorgemessen heißt nur: Herzfrequenz oder Leistung relativ zur
  /// Schwelle. RPE, Titel, Plan oder bloße Intervallstruktur sind es nicht.
  static String intensityBasis(Set<StimulusEvidenceSource> sources) {
    final sensor = [
      for (final s in sources)
        if (s.sensorIntensity) s.label,
    ];
    final other = [
      for (final s in sources)
        if (!s.sensorIntensity) s.label,
    ];
    if (sensor.isNotEmpty) {
      return 'sensorgemessen: ${sensor.join(', ')}'
          '${other.isEmpty ? '' : '; zusätzlich ${other.join(', ')}'}';
    }
    if (other.isEmpty) return 'Herkunft unbekannt, nicht sensorgemessen';
    return 'laut ${other.join(', ')}; nicht sensorgemessen, '
        'die Abstandsregel gilt vorsorglich';
  }

  /// Tage der letzten sechs Tage und heute (bis [moment]), an denen eine
  /// echte Einheit einen intensiven Reiz zeigte, mit der Herkunft der
  /// Intensitätsaussage (Herzfrequenz, Leistung, Selbstauskunft, Plan).
  /// Einheiten ohne jede Intensitätsevidenz werden nicht als intensiv
  /// angenommen. Dubletten desselben Tages werden zusammengeführt.
  Map<CalendarDay, Set<StimulusEvidenceSource>> realIntenseDays(
    String athleteId,
    XCAthleteState state,
    CalendarDay today,
    DateTime moment,
  ) {
    const intenseTypes = {
      StimulusType.vo2max,
      StimulusType.threshold,
      StimulusType.speedNeuromuscular,
      StimulusType.doublePolingPower,
      StimulusType.raceSpecific,
    };
    final sourcesById = <String, Set<StimulusEvidenceSource>>{};
    for (final type in intenseTypes) {
      final entry = state.stimulusHistory.entries[type];
      if (entry == null) continue;
      for (final id in entry.recentSessionIds) {
        sourcesById
            .putIfAbsent(id, () => <StimulusEvidenceSource>{})
            .addAll(entry.recentSessionSources[id] ?? const {});
      }
    }
    if (sourcesById.isEmpty) return const {};
    final from = today.addDays(-6);
    final sessions = stateService.storage.loadNormalizedSessions(
      athleteId,
      fromUtcUs: DateTime(
        from.year,
        from.month,
        from.day,
      ).microsecondsSinceEpoch,
      toUtcUs: moment.microsecondsSinceEpoch,
      limit: null,
    );
    final days = <CalendarDay, Set<StimulusEvidenceSource>>{};
    for (final s in sessions) {
      final sources = sourcesById[s.id];
      if (sources == null) continue;
      days
          .putIfAbsent(
            CalendarDay.ofLocal(s.startedAtLocal),
            () => <StimulusEvidenceSource>{},
          )
          .addAll(sources);
    }
    return days;
  }

  /// Kein zweiter Stufentest innerhalb dieser Tage, auch wenn die Werte
  /// noch nicht eingetragen sind.
  static const assessmentRepeatDays = 21;

  static String _assessmentReason(WorkoutPrescription test) =>
      ThresholdFieldTest.isFieldTest(test)
      ? 'Diagnostik: Die Schwelle in ${test.modality.label} ist nicht '
            'gemessen, und ohne Laktatmessgerät geht kein Stufentest. Der '
            '30-Minuten-Test schätzt deine zweite Schwelle aus dem Puls '
            '(Friel 2009; McGehee et al. 2005). Bis dahin beruhen '
            'Ski-Intensitäten auf der HFmax-Schätzung und RPE.'
      : 'Diagnostik: Die Schwelle in ${test.modality.label} ist nicht '
            'gemessen. Bis dahin beruhen Ski-Intensitäten auf der '
            'HFmax-Schätzung und RPE, und die Rennprognose bleibt '
            'eingeschränkt. Der Stufentest liefert persönliche HF-, '
            'Laktat- und Tempobereiche.';

  /// Feldstufentest in der Zieldisziplin, wenn deren Schwelle unbekannt
  /// ist und der Tag Schnee, Zeit und Phase dafür bietet. Protokoll nach
  /// der LaLa-Planungsregel (mindestens 6 Stufen à mindestens 120 s);
  /// individuelle Schwellen, keine festen 4 mmol/L (Faude et al. 2009,
  /// C-LA01).
  /// A field step test is due: the ski threshold of the race technique is
  /// unknown and there is training to test from.
  static bool stepTestPending(XCAthleteState state, TrainingNeedResult needs) =>
      state.dataCoverage.observedTrainingDays28d > 0 &&
      needs.informationNeeds.any(
        (n) => n.id == 'info_skating_lt2' || n.id == 'info_classic_lt2',
      );

  /// XC-SCHWELLE-1: a current ski field test replaces the step test until
  /// it is [ThresholdFieldTest.validDays] old; without a lactate device
  /// the field test is the test.
  WorkoutPrescription? _assessmentFor(
    String athleteId,
    CalendarDay day,
    XCAthleteState state,
    TrainingNeedResult needs,
    DayAvailability availability,
    CoachPhase phase,
  ) {
    if (phase != CoachPhase.base &&
        phase != CoachPhase.specific &&
        phase != CoachPhase.open) {
      return null;
    }
    final ids = needs.informationNeeds.map((n) => n.id).toSet();
    final modality = ids.contains('info_skating_lt2')
        ? XcModality.skiSkating
        : ids.contains('info_classic_lt2')
        ? XcModality.skiClassic
        : null;
    if (modality == null) return null;
    // Nur auf tatsächlich gepflegter Verfügbarkeit (kein angenommener
    // Schneetag) und nur bei erfasstem Training: ein Maximaltest ohne
    // bekannte Trainingsbasis wird nicht geplant.
    if (availability.assumption != null ||
        state.dataCoverage.observedTrainingDays28d == 0) {
      return null;
    }
    if (!availability.hasSnow ||
        !availability.isModalityFeasible(modality) ||
        availability.availableMinutes < ModalityDoseModel.snowMinimumMinutes) {
      return null;
    }
    if (ThresholdFieldTest.current(
      fieldTestsOf?.call(athleteId) ?? const [],
      'ski',
      day,
    )) {
      return null;
    }
    return lactateDeviceOf?.call(athleteId) ?? true
        ? fieldStepTest(modality)
        : ThresholdFieldTest.prescription(modality);
  }

  /// XC-UMFANG-2 · Steigerungsgrenze: Ein Sieben-Tage-Fenster enthält
  /// höchstens das 1,3-Fache des Wochenschnitts der 28 Tage davor (echte
  /// Minuten, ab heute die geplanten). So wächst der Umfang von Woche zu
  /// Woche, aber nicht sprunghaft. Vorsichtsheuristik: Gabbett 2016
  /// (https://doi.org/10.1136/bjsports-2015-095788) beschreibt erhöhtes
  /// Risiko oberhalb ~1,3–1,5; das Konsens-Statement M03 (Bourdon et al.
  /// 2017, https://doi.org/10.1123/IJSPP.2017-0208) und Impellizzeri et al.
  /// 2020 (https://doi.org/10.1123/ijspp.2019-0864) betonen, dass es keinen
  /// validierten universellen Grenzwert gibt. Untergrenze 150 min/Woche
  /// (WHO 2020, https://doi.org/10.1136/bjsports-2020-102955).
  ///
  /// Uncoupled (audit 29.11.2026): the four weeks *before* the seven-day
  /// window, not the 28 days up to the day. Coupled, the window is part of
  /// its own reference and a «1.3» allowed about 1.4 against the weeks
  /// before (Lolli et al. 2019, doi:10.1136/bjsports-2017-098110; Windt &
  /// Gabbett 2018, doi:10.1136/bjsports-2017-098925).
  static const progressionFactor = 1.3;
  static const progressionFloorMinutes = 150;

  /// XC-UMFANG-LAUF: running in seven days at most 1.3 × its own four-week
  /// mean, at least 90 min (three easy 30-minute runs).
  static const runningFloorMinutes = 90;

  /// Die Grenze braucht eine belastbare Historie: mindestens 21 der letzten
  /// 28 Tage bekannt (Training, bestätigte oder laut Uhr trainingsfreie
  /// Tage). Unbekannt ist nicht null – ohne Historie gilt nur das Budget.
  static bool _historyKnown(XCAthleteState state) =>
      state.dataCoverage.observedTrainingDays28d > 0 &&
      state.dataCoverage.unknownDays28d <= 7;

  static int _progressionCap(
    Map<CalendarDay, int> realBefore,
    List<CoachDay> planned,
    int Function(CoachDay) counted,
    CalendarDay today,
    CalendarDay day,
  ) => math.max(
    progressionFloorMinutes,
    (progressionFactor *
            _weeklyMean(
              realBefore,
              planned,
              counted,
              today,
              day.addDays(-34),
              day.addDays(-6),
            ))
        .round(),
  );

  /// Echte Trainingsminuten je Tag der [days] Tage vor [today] (parallele
  /// Aufzeichnungen einmal). 56 Tage: die Entlastungswoche vergleicht drei
  /// Wochen mit den vier Wochen vor jeder.
  Map<CalendarDay, int> _realMinutesBefore(
    String athleteId,
    CalendarDay today, {
    int days = 56,
    Set<XcModality>? only,
  }) {
    final from = today.addDays(-days);
    final sessions = trainingSessions(
      stateService.storage.loadNormalizedSessions(
        athleteId,
        fromUtcUs: DateTime(
          from.year,
          from.month,
          from.day,
        ).microsecondsSinceEpoch,
        toUtcUs:
            DateTime(
              today.year,
              today.month,
              today.day,
            ).microsecondsSinceEpoch -
            1,
        limit: null,
      ),
    );
    final minutes = <CalendarDay, int>{};
    for (final s in sessions) {
      if (only != null && !only.contains(s.modality)) continue;
      final d = CalendarDay.ofLocal(s.startedAtLocal);
      minutes[d] = (minutes[d] ?? 0) + s.movingTimeSeconds ~/ 60;
    }
    // XC-OHNEUHR-1: training without a watch counts for the total, not for
    // one sport (it is unknown which).
    final untracked = only == null ? untrackedOf?.call(athleteId) : null;
    if (untracked != null) {
      for (var k = 1; k <= days; k++) {
        final d = today.addDays(-k);
        final extra = untracked.minutesOn(d);
        if (extra > 0) minutes[d] = (minutes[d] ?? 0) + extra;
      }
    }
    return minutes;
  }

  /// Umfangsstand für die Anzeige: Wochenschnitt der letzten 28 Tage und die
  /// daraus folgende Grenze für die nächsten sieben Tage.
  ({
    int chronicWeeklyMinutes,
    int? capMinutes,
    int? budgetMinutes,
    bool historyKnown,
  })
  volumeStatus(String athleteId, {DateTime? now}) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final real = _realMinutesBefore(athleteId, today, days: 91);
    final chronic = _weeklyMean(
      real,
      const [],
      (d) => d.minutes,
      today,
      today.addDays(-28),
      today,
    );
    final known = _historyKnown(of(athleteId, now: moment).state);
    final volume = personalRulesOf(athleteId).volume;
    final cap = volume.autoRampUp
        // The window of the next seven days (today to today + 6); its
        // reference are the four weeks before today.
        ? _progressionCap(
            real,
            const [],
            (d) => d.minutes,
            today,
            today.addDays(6),
          )
        : null;
    final userBudget = weeklyBudgetOf?.call(athleteId);
    final deload = _deloadFor(athleteId, today, userBudget, real);
    final budget = deload?.minutes ?? userBudget;
    return (
      chronicWeeklyMinutes: chronic.round(),
      capMinutes: cap == null
          ? budget
          : (budget == null ? cap : math.min(cap, budget)),
      budgetMinutes: budget,
      historyKnown: known,
    );
  });

  static NormalizedSession _projectedSession(
    String athleteId,
    CalendarDay day,
    WorkoutPrescription p, {
    bool second = false,
  }) {
    final seconds = p.totalDurationMinutes * 60;
    final z5 = p.intendedStimuli.contains(StimulusType.vo2max)
        ? math.min(seconds ~/ 4, 900)
        : 0;
    final z4 = p.intendedStimuli.contains(StimulusType.threshold)
        ? seconds ~/ 3
        : 0;
    final start = DateTime(day.year, day.month, day.day, second ? 17 : 10);
    final id = 'projected-${day.key}${second ? '-2' : ''}';
    return NormalizedSession(
      id: id,
      athleteId: athleteId,
      source: NormalizedSessionSource.manual,
      sourceId: id,
      startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
      durationSeconds: seconds,
      movingTimeSeconds: seconds,
      modality: p.modality,
      isIndoor: p.modality.isErcolina,
      title: p.title,
      internalMetrics: SessionInternalMetrics(
        timeInHrZonesSeconds: {
          'z2': seconds - z4 - z5,
          if (z4 > 0) 'z4': z4,
          if (z5 > 0) 'z5': z5,
        },
      ),
      rawMetadata: const {'projected': true},
    );
  }

  static NormalizedSession _fixedSession(PlannedWorkout w) {
    final start = DateTime(w.day.year, w.day.month, w.day.day, 10);
    final modality = switch (w.sport.toLowerCase()) {
      'ercolina' => XcModality.ercolinaDoublePoling,
      'running' => XcModality.running,
      'cycling' => XcModality.cycling,
      _ => XcModality.skiNordicUnknown,
    };
    return NormalizedSession(
      id: 'projected-${w.id}',
      athleteId: w.athleteId,
      source: NormalizedSessionSource.manual,
      sourceId: 'projected-${w.id}',
      startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
      durationSeconds: w.durationSeconds,
      movingTimeSeconds: w.durationSeconds,
      modality: modality,
      isIndoor: modality.isErcolina,
      title: w.goal,
      internalMetrics: SessionInternalMetrics(
        timeInHrZonesSeconds: {'z2': w.durationSeconds},
      ),
      rawMetadata: const {'projected': true},
    );
  }

  static String _clock(int seconds) =>
      '${seconds ~/ 3600}:${((seconds % 3600) ~/ 60).toString().padLeft(2, '0')} h';

  CanonicalToday _build(String athleteId, DateTime moment, CalendarDay day) {
    final nowUtc = moment.toUtc();
    final state = stateService.buildCurrentState(
      athleteId: athleteId,
      asOf: nowUtc,
    );
    final needs = needEngine.evaluate(state: state);
    final realBefore = _realMinutesBefore(athleteId, day, days: 91);
    final raceDate = state.goal?.raceDate;
    final raceDay = raceDate == null
        ? null
        : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
    final phase = CoachPhase.on(day, raceDay);
    // XC-PLAN-2: derselbe Platz wie im Wochenplan.
    final slot = slotsOf(athleteId, moment, state).first;
    final availability = _availabilityOf(athleteId, day, nowUtc);
    final planned = planRepository
        .planOf(athleteId, from: day, to: day)
        .workouts
        // Aktive Regeneration steht neben der Einheit des Tages, nie an
        // ihrer Stelle.
        .where((w) => w.isOpen && !w.isActiveRecovery)
        .firstOrNull;
    final femaleContext = stateService.buildFemaleAthleteContext(
      athleteId: athleteId,
      asOf: nowUtc,
    );
    final recovery = recoveryOf?.call(athleteId, day);
    final readiness = readinessOn(athleteId, day, state);
    // Echte intensive Tage vor heute, mit Herkunft der Intensitätsaussage.
    final realIntense = {
      for (final e in realIntenseDays(athleteId, state, day, moment).entries)
        if (e.key != day) e.key: e.value,
    };
    final response = responseProfile(athleteId, now: moment);
    final intensityBlock =
        _spacingBlock(
          const [],
          phase,
          day: day,
          realIntense: realIntense,
          response: response,
          realMinutes: realBefore,
          readiness: readiness,
        ) ??
        _cycleBlock(athleteId, day);
    final override = storage?.latestUserOverride(athleteId, onDay: moment);
    final restNote =
        planned == null && override == null && slot.kind == SlotKind.rest
        ? _restNote(slot)
        : null;
    // A rest slot the athlete overrides (own wish) is planned as easy.
    final effective = slot.kind == SlotKind.rest
        ? DaySlot(
            day: day,
            kind: SlotKind.easy,
            minutes: math.min(60, availability.availableMinutes),
            reason: 'Deine Vorgabe für heute.',
          )
        : slot;
    var decision = restNote != null
        ? DailyCoachingDecision(
            decisionDate: nowUtc,
            athleteId: athleteId,
            actionType: CoachingActionType.restDay,
            coachingReason: restNote,
            confidence: NeedConfidence.high,
          )
        : _releaseNote(
            _decideSlot(
              athleteId: athleteId,
              day: day,
              slot: effective,
              state: state,
              needs: needs,
              availability: availability,
              before: const [],
              intensityBlock: intensityBlock,
              override: override,
              femaleContext: femaleContext,
              planned: planned,
              recovery: recovery,
              controlTest: controlTestDays(
                athleteId,
                moment,
                state,
                needs: needs,
              ).contains(day),
              longTempo: longTempoMinutes(athleteId, moment, state)[day] ?? 0,
              sprints: sprintDays(athleteId, moment, state).contains(day),
            ),
            effective,
            intensityBlock,
            readiness,
          );
    // Der Stufentest, den der Ausblick ankündigt, kommt auch heute: vorher
    // stand er jeden Tag für morgen im Plan und wurde nie «heute».
    // Der Test ist eine harte Einheit: nur auf einem harten Platz.
    if (planned == null &&
        override == null &&
        intensityBlock == null &&
        effective.kind.isHard &&
        decision.actionType == CoachingActionType.prescribedWorkout &&
        decision.prescribedWorkout != null &&
        needs.safetyConstraints.isEmpty &&
        (recovery == null ||
            recovery.status == ObjectiveRecoveryStatus.normal ||
            recovery.status == ObjectiveRecoveryStatus.unknown) &&
        _choiceOf(athleteId, day) == null &&
        !(storage?.hadDiagnosticDecision(
              athleteId,
              fromUtcUs: DateTime(
                day.year,
                day.month,
                day.day - assessmentRepeatDays,
              ).toUtc().microsecondsSinceEpoch,
              toUtcUs: DateTime(
                day.year,
                day.month,
                day.day,
              ).toUtc().microsecondsSinceEpoch,
            ) ??
            false)) {
      final test = _assessmentFor(
        athleteId,
        day,
        state,
        needs,
        availability,
        phase,
      );
      if (test != null) {
        decision = DailyCoachingDecision(
          decisionDate: nowUtc,
          athleteId: athleteId,
          actionType: CoachingActionType.diagnosticSession,
          prescribedWorkout: test,
          coachingReason: [
            _assessmentReason(test),
            ?availability.skiAutoNote,
          ].join(' '),
          confidence: NeedConfidence.high,
        );
      }
    }
    return CanonicalToday(
      state: state,
      needs: needs,
      availability: availability,
      plannedWorkout: planned,
      femaleContext: femaleContext,
      decision: decision,
      objectiveRecovery: recovery,
    );
  }

  /// Verfügbarkeit heisst: wie viel Zeit **höchstens** da ist und welche
  /// Modalitäten praktisch in Frage kommen. Nicht: diese Zeit ausfüllen.
  static const skiAutoMinutes = 120;
  static const skiAutoDays = 14;
  final Map<String, Set<XcModality>> _recentSkiMemo = {};

  /// Ski sports recorded in the [skiAutoDays] days before [day] (real
  /// sessions only).
  /// XC-SKI-MIN · Die kürzeste Einheit auf Schnee: der eigene Wert, sonst
  /// die Empfehlung aus der Historie.
  int snowMinimumOf(String athleteId) =>
      snowMinutesOf?.call(athleteId) ??
      snowMinimumRecommendation(athleteId).minutes;

  final Map<String, ({int minutes, String reason})> _snowMinimumMemo = {};

  /// XC-SKI-MIN · Wie weit die Loipe weg ist, liest der Coach aus den
  /// Skitagen der letzten 365 Tage (je Tag die Zeit auf Schnee, Garmin und
  /// Strava nur einmal): Waren mindestens fünf davon und mindestens die
  /// Hälfte 85 min oder länger, lohnt sich Ski erst ab 90 min (lange
  /// Anfahrt oder gewohnte lange Einheiten). Sonst plant er Ski ab 60 min,
  /// einer vollwertigen lockeren oder Intervalleinheit mit Ein- und
  /// Auslaufen. Trainingspraxis; der Athlet stellt es selbst ein.
  ({int minutes, String reason}) snowMinimumRecommendation(String athleteId) {
    final key = '$athleteId|${generation(athleteId)}';
    return _snowMinimumMemo.putIfAbsent(key, () {
      final today = CalendarDay.ofLocal(clock.now());
      final from = today.addDays(-365);
      // Per day and source the time on snow, then the larger source: Garmin
      // and Strava record the same day twice.
      final perDay = <CalendarDay, Map<NormalizedSessionSource, int>>{};
      for (final x in stateService.storage.loadNormalizedSessions(
        athleteId,
        fromUtcUs: DateTime(
          from.year,
          from.month,
          from.day,
        ).microsecondsSinceEpoch,
        toUtcUs: clock.now().microsecondsSinceEpoch,
        limit: null,
      )) {
        // Only sessions with recorded moving time: «Langlauf» without it
        // is mostly something else (treadmill, ergometer, roller ski) that
        // the watch filed as skiing (real data 01.12.2026).
        if (!ModalityDoseModel.isSnow(x.modality) ||
            x.movingTimeSeconds < 20 * 60) {
          continue;
        }
        final day = CalendarDay.ofLocal(
          DateTime.fromMicrosecondsSinceEpoch(
            x.startedAtUtcUs,
            isUtc: true,
          ).toLocal(),
        );
        final bySource = perDay.putIfAbsent(day, () => {});
        bySource[x.source] =
            (bySource[x.source] ?? 0) +
            math.max(x.durationSeconds, x.movingTimeSeconds) ~/ 60;
      }
      final ski = [for (final m in perDay.values) m.values.fold(0, math.max)];
      final long = ski.where((m) => m >= 85).length;
      if (ski.length >= snowHistoryDays && long * 2 >= ski.length) {
        return (
          minutes: ModalityDoseModel.snowMinimumMinutes,
          reason:
              '$long von ${ski.length} Skitagen im letzten Jahr waren '
              'mindestens 1:25 h lang: Ski plant der Coach darum ab 90 min, '
              'damit sich die Fahrt zur Loipe lohnt.',
        );
      }
      return (
        minutes: snowDefaultMinutes,
        reason: ski.isEmpty
            ? 'Ohne aufgezeichnete Skitage plant der Coach Ski ab '
                  '$snowDefaultMinutes min. Ist die Loipe weit weg, stell '
                  'mehr ein.'
            : 'Nur $long von ${ski.length} Skitagen im letzten Jahr waren '
                  'mindestens 1:25 h lang: Ski plant der Coach ab '
                  '$snowDefaultMinutes min. Ist die Loipe weit weg, stell '
                  'mehr ein.',
      );
    });
  }

  /// XC-SKI-MIN: ohne Historie und eigene Einstellung (60 min: 15 min
  /// Einlaufen, Hauptteil, 15 min Auslaufen).
  static const snowDefaultMinutes = 60;

  /// XC-SKI-MIN: so viele Skitage braucht die Empfehlung «ab 90 min».
  static const snowHistoryDays = 5;

  Set<XcModality> _recentSki(String athleteId, CalendarDay day) {
    final key = '$athleteId|${day.key}|${generation(athleteId)}';
    return _recentSkiMemo.putIfAbsent(key, () {
      final today = CalendarDay.ofLocal(clock.now());
      final end = today.isBefore(day) ? today : day;
      final from = end.addDays(-skiAutoDays);
      return {
        for (final s in stateService.storage.loadNormalizedSessions(
          athleteId,
          fromUtcUs: DateTime(
            from.year,
            from.month,
            from.day,
          ).microsecondsSinceEpoch,
          toUtcUs:
              DateTime(end.year, end.month, end.day).microsecondsSinceEpoch - 1,
          limit: null,
        ))
          if ((s.modality == XcModality.skiSkating ||
                  s.modality == XcModality.skiClassic) &&
              s.movingTimeSeconds >= 1800)
            s.modality,
      };
    });
  }

  /// XC-GATE-2 · Release-Gate: the Ercolina dose the planner uses, with its
  /// reason and signals (counts and minutes, no raw data).
  /// XC-ERCOLINA-3: the Ercolina dose ceiling the planner uses, in minutes.
  int ercolinaDoseMinutes(String athleteId, {DateTime? now}) => _asOf(
    now,
    () => _ercolinaDoseOf(
      athleteId,
      of(athleteId, now: now).state,
    ).ceilingMinutes,
  );

  String ercolinaDoseReport(String athleteId, {DateTime? now}) => _asOf(
    now,
    () {
      final state = of(athleteId, now: now).state;
      final dose = engine.doseModel.doseFor(
        modality: XcModality.ercolinaDoublePoling,
        exposure: state.skiExposure.exposureOf(XcModality.ercolinaDoublePoling),
        coverage: state.dataCoverage,
      );
      return '$dose – ${dose.reason} [${dose.signals.join(', ')}]';
    },
  );

  /// XC-GATE-2 · Release-Gate: what the planner sees for [day] – allowed
  /// sports, a date choice or exception, and the personal rules that remove
  /// Ercolina. One line for the gate report; no raw data.
  /// Die Sportarten, die der Wochenplan an [day] legen kann.
  Set<SlotSport> slotSportsOn(
    String athleteId,
    CalendarDay day, {
    DateTime? now,
  }) => _asOf(
    now,
    () => _slotSports(
      _availabilityOf(
        athleteId,
        day,
        DateTime(day.year, day.month, day.day, 7).toUtc(),
      ),
    ),
  );

  String dayDiagnostics(String athleteId, CalendarDay day, {DateTime? now}) =>
      _asOf(now, () => _dayDiagnostics(athleteId, day));

  String _dayDiagnostics(String athleteId, CalendarDay day) {
    final a = _availabilityOf(
      athleteId,
      day,
      DateTime(day.year, day.month, day.day, 7).toUtc(),
    );
    final rules = personalRulesOf(
      athleteId,
    ).exclusionsOf(XcModality.ercolinaDoublePoling, day).map((r) => r.summary);
    final choice = _choiceOf(athleteId, day);
    final exception = dayOverrideOf?.call(athleteId, day);
    return [
      'erlaubt ${a.allowedModalities.map((m) => m.name).join(',')}',
      'Plätze ${_slotSports(a).map((x) => x.name).join(',')}',
      if (choice != null) 'Wahl ${choice.name}',
      if (exception != null)
        '${exception.kind.label} ${exception.dayMinutes} min',
      if (rules.isNotEmpty) 'Ercolina-Ausschluss: ${rules.join('; ')}',
    ].join(' · ');
  }

  DayAvailability _availabilityOf(
    String athleteId,
    CalendarDay day,
    DateTime nowUtc, {
    bool ignoreChoice = false,
    int? weeklyBudget,
    bool ownWeekday = false,
  }) {
    final weekly = _weeklyOf(athleteId);
    final stored = goalRepository.availabilityOf(athleteId) != null;
    // XC-TAUSCH-1: a swapped day trains with the other day's time window,
    // sports and weekday rules.
    final own = day;
    if (!ownWeekday) day = _availabilityDay(athleteId, day);
    final dayDef = weekly?.on(day);
    final allowed = <XcModality>{
      for (final tm in dayDef?.modalities ?? const <TrainingModality>{})
        ...switch (tm) {
          TrainingModality.skiSkating => {XcModality.skiSkating},
          TrainingModality.skiClassic => {XcModality.skiClassic},
          TrainingModality.ercolina => {XcModality.ercolinaDoublePoling},
          TrainingModality.running => {XcModality.running},
          TrainingModality.bikeIndoor ||
          TrainingModality.bikeOutdoor => {XcModality.cycling},
          TrainingModality.rollerSkiSkating => {XcModality.rollerSkiSkating},
          TrainingModality.rollerSkiClassic => {
            XcModality.rollerSkiClassic,
            XcModality.rollerSkiDoublePoling,
          },
        },
    };
    final fromProfile = !stored
        ? (profileModalitiesOf?.call(athleteId) ?? const <XcModality>{})
        : const <XcModality>{};
    if (allowed.isEmpty) {
      allowed.addAll(
        fromProfile.isNotEmpty
            ? fromProfile
            : const {
                XcModality.skiSkating,
                XcModality.skiClassic,
                XcModality.running,
              },
      );
    }
    // XC-GERAET-1: equipment holds for every training day of the week –
    // a rest day of the availability stays a rest day.
    if (equipmentOf?.call(athleteId) case final eq?
        when (dayDef?.minutes ?? 60) >= 30) {
      allowed
        ..addAll(eq.on)
        ..removeAll(eq.off);
    }
    // XC-ROLLE-2: a weekday that names a Rollski technique decides it –
    // it wins over the Rollski switch, which only says «any technique on
    // every training day» (Jan, 30.11.2026: Rollski Skating und klassisch
    // tageweise wählbar). Coach recommends, athlete decides.
    final dayRoller = {
      for (final tm in dayDef?.modalities ?? const <TrainingModality>{})
        ...switch (tm) {
          TrainingModality.rollerSkiSkating => {XcModality.rollerSkiSkating},
          TrainingModality.rollerSkiClassic => {
            XcModality.rollerSkiClassic,
            XcModality.rollerSkiDoublePoling,
          },
          _ => const <XcModality>{},
        },
    };
    if (dayRoller.isNotEmpty) {
      allowed
        ..removeAll(_rollerSki)
        ..addAll(dayRoller);
    }
    // XC-SKI-AUTO: skied in the last 14 days (snow is there) and a long
    // window today (≥ 120 min): the ski sports of those sessions are
    // allowed even when the weekday does not list them – the goal is
    // cross-country skiing, and settings live per device (the phone planned
    // bike rides on a snow weekend the Mac planned as ski days, 29.11.2026).
    // Specificity: the race sport carries the most transfer (Sandbakk &
    // Holmberg 2017). Personal exclusions below still apply.
    String? skiAutoNote;
    if ((dayDef?.minutes ?? 0) >= skiAutoMinutes &&
        !allowed.any(ModalityDoseModel.isSnow)) {
      final recent = _recentSki(athleteId, own);
      allowed.addAll(recent);
      if (recent.isNotEmpty) {
        skiAutoNote =
            'Auf Schnee, obwohl dein ${_weekdayName(day)} in der '
            'Trainingswoche keinen Ski nennt: Du bist in den letzten '
            '$skiAutoDays Tagen Ski gelaufen und hast heute mindestens '
            '${skiAutoMinutes ~/ 60} h. Geht es an diesem Tag nicht auf '
            'Schnee, wähle die Sportart für den Tag oder schließ Ski an '
            'diesem Wochentag in den Regeln aus.';
      }
    }
    final exception = dayOverrideOf?.call(athleteId, own);
    // XC-REGEL-2: personal exclusions (e.g. «Mo–Fr no outdoor skiing»)
    // remove sports from the weekday. An exception or a choice for this
    // date is explicit and wins. If nothing is left, the coach falls back
    // to the profile sports, then running and cycling – never to an
    // excluded sport.
    String? exclusionNote;
    if (exception == null || exception.modalities.isEmpty) {
      final rules = personalRulesOf(athleteId);
      final removed = {
        for (final m in allowed)
          if (rules.exclusionsOf(m, day).isNotEmpty) m,
      };
      if (removed.isNotEmpty) {
        final applied = {
          for (final m in removed) ...rules.exclusionsOf(m, day),
        };
        allowed.removeAll(removed);
        if (allowed.isEmpty) {
          for (final pool in [
            profileModalitiesOf?.call(athleteId) ?? const <XcModality>{},
            const {XcModality.running, XcModality.cycling},
          ]) {
            allowed.addAll(
              pool.where((m) => rules.exclusionsOf(m, day).isEmpty),
            );
            if (allowed.isNotEmpty) break;
          }
        }
        exclusionNote =
            'Persönliche Regel: ${applied.map((r) => r.summary).join('; ')}. '
            'Heute stattdessen ${allowed.map((m) => m.label).join(', ')}.';
      }
    }
    if (exception != null && exception.modalities.isNotEmpty) {
      allowed
        ..clear()
        ..addAll(exception.modalities);
    }
    var chosen = false;
    if (!ignoreChoice) {
      if (_choiceOf(athleteId, own) case final choice?) {
        allowed
          ..clear()
          ..add(choice);
        chosen = true;
      }
    }
    final hasSnow =
        allowed.contains(XcModality.skiSkating) ||
        allowed.contains(XcModality.skiClassic);
    final hasErcolina = allowed.contains(XcModality.ercolinaDoublePoling);
    // Budget share of the day: the weekly budget spread over the training
    // days in proportion to their available time (XC-UMFANG-1).
    final budget = weeklyBudget ?? weeklyBudgetOf?.call(athleteId);
    int? target;
    if (budget != null && weekly != null && dayDef != null) {
      // Rest days of the availability count with 0 minutes.
      final total = [
        for (var i = 0; i < 7; i++) weekly.on(day.addDays(i)).minutes,
      ].fold(0, (a, b) => a + b);
      if (total > 0) {
        // A budget close to the available time means: use the time. Long
        // ski days are still limited by the dose, so short days fill up.
        target = budget >= total * .75
            ? dayDef.minutes
            : math.min(
                dayDef.minutes,
                (budget * dayDef.minutes / total).round(),
              );
      }
    }
    // Without a definition: 60 minutes, on snow alone the 90 minutes a
    // trip to the trail needs (XC-SKI-90).
    final snowMinimum = snowMinimumOf(athleteId);
    final assumed = allowed.every(ModalityDoseModel.isSnow)
        ? math.max(snowMinimum, 60)
        : 60;
    // An exception for this date: the athlete has exactly this time.
    if (exception != null) target = exception.dayMinutes;
    final assumption = [
      if (dayDef == null && exception == null)
        fromProfile.isNotEmpty
            ? 'Vorschlag mit den Sportarten aus deinem Profil und bis zu $assumed Minuten Zeit. Deine Verfügbarkeit ist noch offen.'
            : 'Vorschlag für einen Tag mit Loipe und bis zu $assumed Minuten Zeit. Deine Verfügbarkeit ist noch offen.',
      ?exclusionNote,
    ];
    return DayAvailability(
      date: nowUtc,
      targetMinutes: chosen && target != null && target < chosenMinimumMinutes
          ? null
          : target,
      availableMinutes: chosen
          ? _minutesForChoice(
              exception?.dayMinutes ?? dayDef?.minutes ?? assumed,
            )
          : exception?.dayMinutes ?? dayDef?.minutes ?? assumed,
      assumption: assumption.isEmpty ? null : assumption.join(' '),
      allowedModalities: allowed,
      minuteCaps: _minuteCaps(athleteId, dayDef?.modalities, day),
      // XC-ROLLE-2: a day with the Ercolina and Rollski is still a road
      // day – «indoor» made Rollski infeasible wherever the Ercolina was
      // allowed, and the Rollski slot became a bike ride (30.11.2026).
      environment: hasSnow
          ? TrainingEnvironment.outdoorSnow
          : (hasErcolina && !allowed.any((m) => m.isRollerSkiing)
                ? TrainingEnvironment.indoorErcolina
                : TrainingEnvironment.outdoorTrailOrRoad),
      hasSnow: hasSnow,
      hasErcolina: hasErcolina,
      hasRollerSki: allowed.any((m) => m.isRollerSkiing),
      doseFollowsTarget:
          (ownVolumeOf?.call(athleteId) ?? false) &&
          !personalRulesOf(athleteId).volume.autoRampUp,
      ercolinaMinutes: ercolinaMinutesOf?.call(athleteId),
      snowMinimumMinutes: snowMinimum,
      skiAutoNote: skiAutoNote,
      indoorRide:
          allowed.contains(XcModality.cycling) &&
          ridesIndoors(day, dayDef?.modalities ?? const {}),
    );
  }

  /// XC-ROLLE-3: where a ride of [day] happens. Only the Rolle listed: on
  /// the Rolle. Both listed: on the Rolle from November to March – a
  /// December ride outside in the Alps is not a sensible default (Mac-Gate
  /// Build 70: «Rad GA» on a December Wednesday) – and outside from April
  /// to October. Trainingspraxis.
  static bool ridesIndoors(CalendarDay day, Set<TrainingModality> sports) {
    if (!sports.contains(TrainingModality.bikeIndoor)) return false;
    if (!sports.contains(TrainingModality.bikeOutdoor)) return true;
    return day.month >= 11 || day.month <= 3;
  }

  /// XC-LIMIT-1: indoor cycling (trainer) at most 90 min by default. The
  /// limit used to exist only as a stored value per device and was lost with
  /// a fresh install. It does not apply to a day that allows riding outside.
  static const indoorCyclingMinutes = 90;

  /// Personal limits per modality. A stored limit wins. Otherwise the
  /// indoor cycling default applies; a personal maximum for cycling replaces
  /// it, a personal minimum above it raises it.
  ///
  /// XC-GATE-3: a personal «höchstens» rule is a cap of its own. It used to
  /// shorten only the library unit; the stretch to the week's share of the
  /// day came after it and made the ride 120 min again (Jan's new iPhone,
  /// Build 67: «Radfahren max 1,5 h wird nicht genommen»).
  Map<XcModality, int> _minuteCaps(
    String athleteId,
    Set<TrainingModality>? dayModalities,
    CalendarDay day,
  ) {
    final caps = _defaultCaps(athleteId, dayModalities, day);
    for (final r in _rulesOn(athleteId, day).rules) {
      if (!r.enabled ||
          r.kind != PersonalRuleKind.maxDuration ||
          r.intensity != RuleIntensityScope.all ||
          r.minutes == null ||
          (r.weekdays.isNotEmpty &&
              !r.weekdays.contains(
                DateTime(day.year, day.month, day.day).weekday,
              ))) {
        continue;
      }
      for (final m in XcModality.values) {
        if (!r.sport.matches(m)) continue;
        final c = caps[m];
        if (c == null || r.minutes! < c) caps[m] = r.minutes!;
      }
    }
    return caps;
  }

  Map<XcModality, int> _defaultCaps(
    String athleteId,
    Set<TrainingModality>? dayModalities,
    CalendarDay day,
  ) {
    final caps = {...?minuteCapsOf?.call(athleteId)};
    // XC-ROLLE-3: the Rolle default holds where the ride is on the Rolle.
    if (caps.containsKey(XcModality.cycling) ||
        ((dayModalities?.contains(TrainingModality.bikeOutdoor) ?? false) &&
            !ridesIndoors(day, dayModalities!))) {
      return caps;
    }
    final cycling = [
      for (final r in personalRulesOf(athleteId).rules)
        if (r.enabled &&
            (r.sport == RuleSportScope.cycling ||
                r.sport == RuleSportScope.indoorCycling))
          r,
    ];
    if (cycling.any((r) => r.kind == PersonalRuleKind.maxDuration)) {
      return caps;
    }
    var cap = indoorCyclingMinutes;
    for (final r in cycling) {
      if (r.kind == PersonalRuleKind.minDuration && (r.minutes ?? 0) > cap) {
        cap = r.minutes!;
      }
    }
    caps[XcModality.cycling] = cap;
    return caps;
  }

  /// Konzept 3.7: die vergangene Kalenderwoche gegen den Plan, den der
  /// Coach an ihrem Montagmorgen gerechnet hat, und die Vorgabe dieser
  /// Woche. Der nachgerechnete Montagsplan wird nicht als Entscheidung
  /// gespeichert.
  WeekReview weekReview(String athleteId, {DateTime? now}) => _asOf(now, () {
    final moment = now ?? clock.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final thisMonday = today.weekStart;
    final lastMonday = thisMonday.addDays(-7);
    final List<CoachDay> planned;
    _replaying = true;
    try {
      planned = week(
        athleteId,
        now: DateTime(lastMonday.year, lastMonday.month, lastMonday.day, 7),
      );
    } finally {
      _replaying = false;
    }
    final done = _realMinutesBefore(athleteId, thisMonday, days: 7);
    final ski = _realMinutesBefore(
      athleteId,
      thisMonday,
      days: 7,
      only: {
        for (final m in XcModality.values)
          if (m.isSkiing || m.isRollerSkiing || m.isErcolina) m,
      },
    );
    final state = of(athleteId, now: moment).state;
    final hardDays = realIntenseDays(
      athleteId,
      state,
      lastMonday.addDays(6),
      DateTime(thisMonday.year, thisMonday.month, thisMonday.day),
    );
    final raceDate = state.goal?.raceDate;
    final thisWeek = weekPrescription(
      athleteId,
      monday: thisMonday,
      minutesSoFar: _realMinutesBefore(athleteId, thisMonday, days: 91),
      raceDay: raceDate == null
          ? null
          : CalendarDay(raceDate.year, raceDate.month, raceDate.day),
      state: state,
    );
    int sum(Iterable<int> v) => v.fold(0, (a, b) => a + b);
    int max(Iterable<int> v) => v.fold(0, math.max);
    return WeekReview(
      weekStart: lastMonday,
      plannedMinutes: sum(planned.map((d) => d.minutes)),
      doneMinutes: sum(done.values),
      plannedHard: planned.where((d) => d.isIntense).length,
      doneHard: hardDays.keys
          .where((d) => !d.isBefore(lastMonday) && d.isBefore(thisMonday))
          .length,
      plannedLongMinutes: max(planned.map((d) => d.minutes)),
      doneLongMinutes: max(done.values),
      plannedTrainingDays: planned.where((d) => d.minutes > 0).length,
      doneTrainingDays: done.values.where((m) => m > 0).length,
      doneSkiSpecificMinutes: sum(ski.values),
      thisWeek: thisWeek,
    );
  });

  /// Während [weekReview] einen vergangenen Plan nachrechnet.
  bool _replaying = false;

  void _persist(String athleteId, CanonicalToday today, DateTime moment) {
    final store = storage;
    if (store == null || !persistDecisions || _replaying || _trial != null) {
      return;
    }
    store.saveDailyDecision(
      athleteId: athleteId,
      decision: today.decision,
      decidedAtUtcUs: moment.toUtc().microsecondsSinceEpoch,
    );
  }
}

/// Trainingsphase eines Tages relativ zum Saisonziel. Taper nach der
/// Metaanalyse von Bosquet et al. 2007: 8–14 Tage, Umfang um 41–60 %
/// reduziert, Intensität und Häufigkeit beibehalten.
enum CoachPhase {
  open('Kein Wettkampfziel', 1),
  base('Grundlage und Aufbau', 1),
  specific('Wettkampfspezifische Phase', 1),
  taper('Tapering', .55),
  race('Wettkampf', 1),
  recovery('Regeneration nach dem Wettkampf', .6);

  const CoachPhase(this.label, this.minuteFactor);
  final String label;
  final double minuteFactor;

  static CoachPhase on(CalendarDay day, CalendarDay? raceDay) {
    if (raceDay == null) return open;
    final until = day.daysUntil(raceDay);
    if (until == 0) return race;
    if (until < 0) return until >= -3 ? recovery : open;
    if (until <= 10) return taper;
    if (until <= specificDays) return specific;
    return base;
  }

  /// XC-SAISON-2 · Die wettkampfspezifische Phase beginnt sechs Wochen vor
  /// dem Rennen, wo die Rampe des Intensitätsmodells ihren Abschnitt «Zum
  /// Rennen hin» beginnt (IntensityModel.build: Rennen − 42 Tage). Vorher
  /// galten acht Wochen; der Saisonbogen zeigte dann einen anderen
  /// Phasenwechsel als das Intensitätsmodell, und ein Schwellenblock
  /// (XC-HART-1) endete nach einer Woche, weil die Phase ihn abschnitt
  /// (Jan, 01.12.2026: «nur eine Woche Schwelle entwickeln, dann 2 × 3
  /// Wochen wettkampfspezifisch»). Ein Phasenwechsel, eine Quelle. Die
  /// Länge der Phase ist Trainingspraxis; Renntempo-Einheiten bleiben in
  /// den letzten acht Wochen möglich (racePaceDays).
  static const specificDays = IntensityModel.raceApproachDays;
}

/// Ein Tag im Wochenplan des Coaches.
/// XC-RENNEN-2 · Was ein weiteres Rennen (B, C) an einem Tag bedeutet.
enum SideRaceRole { race, activation, recovery, rehearsal }

/// Ein Tag rund um ein weiteres Rennen.
///
/// B-Rennen (und spätere A-Rennen): Mini-Taper – am Vortag nur Aktivierung,
/// am Tag danach höchstens 45 min locker; der Wochenumfang bleibt. Umfang
/// kurz senken, Intensität halten wie im Taper (Bosquet et al. 2007);
/// die Kürze von zwei Tagen ist Trainingspraxis. C-Rennen: aus dem
/// Training heraus, ohne Taper (Trainingspraxis). Jedes Rennen ist die
/// harte Einheit seines Tages und zählt zu den harten Reizen der Woche;
/// der Wochenplaner hält den Abstand zu weiteren harten Tagen.
class SideRaceDay {
  const SideRaceDay(this.goal, this.role, {this.planned});

  final TrainingGoal goal;
  final SideRaceRole role;

  /// XC-GENERALPROBE-1: die Minuten der langen Einheit, die die
  /// Generalprobe trägt.
  final int? planned;

  /// Blöcke im Renntempo der Generalprobe: drei Blöcke (unter 90 min zwei)
  /// zu höchstens 20 min, 5 min locker dazwischen, 15 min Auslaufen. Die
  /// Zeit davor ist ruhiges Einlaufen: Die Blöcke liegen in der zweiten
  /// Hälfte, mit Vorermüdung wie im Rennen.
  static ({int n, int block, int warm, int cool}) rehearsalBlocks(int total) {
    const pause = 5, cool = 15, minWarm = 20;
    final n = total >= 90 ? 3 : 2;
    final block = math.max(
      5,
      math.min(
        20,
        ((total - minWarm - cool - (n - 1) * pause) / n / 5).floor() * 5,
      ),
    );
    return (
      n: n,
      block: block,
      warm: total - cool - n * block - (n - 1) * pause,
      cool: cool,
    );
  }

  bool get _minor => goal.priority == GoalPriority.c;
  String get _letter => goal.priority.name.toUpperCase();

  /// Renndauer: Zielzeit, sonst aus der Strecke (≈ 3,5 min/km), sonst 90 min.
  int get raceMinutes {
    final seconds = goal.targetSeconds;
    if (seconds != null) return (seconds / 60).round();
    final km = goal.distanceKm;
    if (km != null) return (km * 3.5).round().clamp(20, 300);
    return 90;
  }

  int get minutes => switch (role) {
    SideRaceRole.race => raceMinutes,
    SideRaceRole.activation => 25,
    SideRaceRole.recovery => CanonicalTodayService.recoveryMinutes,
    SideRaceRole.rehearsal => planned ?? 90,
  };

  /// Die Renntechnik des Ziels, wie sie im Ziel eingestellt ist.
  String get _technique => switch (goal.modality) {
    TrainingModality.skiClassic => 'klassisch',
    TrainingModality.skiSkating => 'Skating',
    final m => m.label,
  };

  String get title => switch (role) {
    SideRaceRole.race => 'Rennen ($_letter): ${goal.name}',
    SideRaceRole.activation => 'Aktivierung vor dem Rennen',
    SideRaceRole.recovery => 'Regeneration nach dem Rennen',
    SideRaceRole.rehearsal => 'Generalprobe ${goal.name} ($_technique)',
  };

  /// Kurzer Grund für den Wochenplan.
  String get reason => switch (role) {
    SideRaceRole.race => '$_letter-Rennen ${goal.name}',
    SideRaceRole.activation => 'Aktivierung vor dem $_letter-Rennen',
    SideRaceRole.recovery =>
      'Regeneration nach dem $_letter-Rennen: höchstens '
          '${CanonicalTodayService.recoveryMinutes} min locker.',
    SideRaceRole.rehearsal =>
      'Generalprobe drei Wochen vor ${goal.name}: Renntempo, Material und '
          'Verpflegung wie im Rennen.',
  };

  String get note => switch (role) {
    SideRaceRole.race when _minor =>
      'C-Rennen: aus dem Training heraus, ohne Taper. Es ist die harte '
          'Einheit dieser Tage; davor und danach bleibt es locker. '
          'Gleichmäßig anlaufen, die ersten 15 Minuten bewusst kontrolliert '
          '(Trainingspraxis).',
    SideRaceRole.race =>
      '$_letter-Rennen: voll laufen, es zählt als harte Einheit der Woche. '
          'Davor ein Aktivierungstag, danach ein lockerer Tag – Umfang kurz '
          'senken, Intensität halten wie im Taper (Bosquet et al. 2007; die '
          'Länge ist Trainingspraxis). Das Hauptziel bleibt der Rahmen der '
          'Saison.',
    SideRaceRole.activation =>
      '25 min locker mit 3 × 1 min im Renntempo, dazwischen 2 min locker. '
          'Material und Wachs prüfen.',
    SideRaceRole.recovery =>
      'Locker bewegen, höchstens '
          '${CanonicalTodayService.recoveryMinutes} min, kein intensiver Reiz.',
    SideRaceRole.rehearsal => _rehearsalNote,
  };

  String get _rehearsalNote {
    final b = rehearsalBlocks(minutes);
    return 'Generalprobe für ${goal.name}: die lange Einheit der Woche, '
        '$_technique wie im Rennen – auf Schnee, ohne Schnee auf Rollski in '
        'derselben Technik. Ziel: Renntempo, Technik, Material und '
        'Verpflegung einmal unter Rennbedingungen zusammen prüfen. Alles wie '
        'am Renntag: Frühstück und Startzeit, Rennski und Wachs, Kleidung, '
        'Getränk und Gels. ${b.warm} min ruhig in Zone 1–2 wie die erste '
        'Rennhälfte, darin drei Steigerungen über 20 s. Dann ${b.n} × '
        '${b.block} min im geplanten Renntempo (zwischen erster und zweiter '
        'Schwelle: zügig, aber stundenlang haltbar, sprechen in kurzen '
        'Sätzen), dazwischen je 5 min locker. Alle 20 min trinken oder ein '
        'Gel wie im Rennen. ${b.cool} min locker auslaufen. Danach notieren: '
        'Tempo und Puls je Block, wie Ski und Wachs liefen, was der Magen '
        'vertrug. Drei Wochen vor dem Rennen bleibt Zeit, Material oder '
        'Verpflegung zu ändern; danach beginnt die Rennvorbereitung, ab zehn '
        'Tagen vorher der Taper (Bosquet et al. 2007). Lage und Inhalt der '
        'Generalprobe sind Trainingspraxis.';
  }
}

class CoachDay {
  const CoachDay({
    required this.day,
    required this.phase,
    this.decision,
    this.fixed,
    this.special,
    this.specialMinutes,
    this.note,
    this.objectiveRecovery,
    this.doneMinutes,
    this.doneIntense = false,
    this.doneIntensitySources = const {},
    this.slot,
    this.race = false,
    this.second,
  });

  /// XC-DOPPEL-1: die lockere Zweiteinheit eines Doppeltags.
  final SecondSession? second;

  /// XC-RENNEN-2: ein weiteres Rennen (B, C) an diesem Tag.
  final bool race;

  /// Renntag: Hauptziel oder weiteres Rennen.
  bool get isRace => race || phase == CoachPhase.race && special != null;

  /// XC-PLAN-2: der Platz des Tages im Wochenplan (Ruhe, locker, lang,
  /// Schwelle, VO₂max), aus dem die Einheit gewählt wurde.
  final DaySlot? slot;

  /// Heute absolviertes Training war intensiv (Herkunft in
  /// [doneIntensitySources]; nicht zwingend sensorgemessen).
  final bool doneIntense;
  final Set<StimulusEvidenceSource> doneIntensitySources;

  final CalendarDay day;
  final CoachPhase phase;

  /// Heute bereits aufgezeichnetes Training. Der Tag wird nicht neu
  /// verplant; die Folgetage rechnen mit diesen echten Minuten.
  final int? doneMinutes;
  final DailyCoachingDecision? decision;

  /// Eine selbst eingetragene Einheit. Sie gilt unverändert.
  final PlannedWorkout? fixed;

  /// Wettkampf oder Vorbelastung.
  final String? special;
  final int? specialMinutes;
  final String? note;
  final ObjectiveRecoveryContext? objectiveRecovery;

  WorkoutPrescription? get prescription => decision?.prescribedWorkout;

  String get title =>
      (doneMinutes != null ? 'Heute trainiert' : null) ??
      special ??
      fixed?.goal ??
      prescription?.title.replaceFirst(_durationSuffix, '') ??
      (decision?.actionType == CoachingActionType.restDay
          ? 'Ruhetag'
          : 'Erholung');

  /// «(45 min)» oder «(2.0 h)» am Titelende; die Dauer steht separat.
  static final _durationSuffix = RegExp(r' \((\d+ ?min|\d+[.,]?\d* ?h)\)$');

  /// Minuten des Tages: Haupt- und Zweiteinheit.
  int get minutes =>
      doneMinutes ??
      specialMinutes ??
      (fixed == null
          ? (prescription?.totalDurationMinutes ?? 0) + secondMinutes
          : (fixed!.durationSeconds / 60).round());

  /// Minuten der Haupteinheit allein.
  int get mainMinutes => minutes - secondMinutes;

  int get secondMinutes => second?.minutes ?? 0;

  bool get isIntense {
    // Die Intensität echten Trainings steht im Zustand (Reizhistorie).
    if (doneMinutes != null) return doneIntense;
    if (special != null && specialMinutes != null && specialMinutes! > 30) {
      return true;
    }
    final stimuli = prescription?.intendedStimuli ?? const [];
    return stimuli.contains(StimulusType.vo2max) ||
        stimuli.contains(StimulusType.threshold) ||
        stimuli.contains(StimulusType.speedNeuromuscular) ||
        stimuli.contains(StimulusType.doublePolingPower) ||
        stimuli.contains(StimulusType.raceSpecific);
  }

  String get reason => note ?? decision?.coachingReason ?? '';
}

/// Feldstufentest in [modality]: 6 × 4 min steigend mit Laktat nach jeder
/// Stufe. Protokoll nach der LaLa-Planungsregel (mindestens 6 Stufen à
/// mindestens 120 s), individuelle Schwellen statt fixer 4 mmol/L (Faude et
/// al. 2009, C-LA01).
WorkoutPrescription fieldStepTest(XcModality modality) {
  final steps = IntensityPrescription(
    modality: modality,
    targetType: IntensityTargetType.rpe,
    zoneLabel: 'Von Stufe zu Stufe steigend',
    rationale:
        'Mindestens 6 Stufen à mindestens 120 s (LaLa-Protokollregel); '
        'Auswertung mit individuellen Schwellen statt fixer 4 mmol/L '
        '(Faude et al. 2009).',
    rpeTarget:
        'Stufe 1 RPE 2 (sehr locker) bis Stufe 6 RPE 9–10 (maximal); '
        'jede Stufe in sich gleichmäßig',
  );
  return WorkoutPrescription(
    testProtocol:
        'Wie: auf einer flachen bis leicht ansteigenden Runde von 4 min, die '
        'du jede Stufe gleich läufst. 6 Stufen × 4 min, jede Stufe etwas '
        'schneller: Stufe 1 sehr locker (RPE 2), Stufe 6 maximal (RPE 9–10). '
        'Nach jeder Stufe sofort stehen bleiben (30–60 s). '
        'Gemessen: Laktat aus dem Ohrläppchen oder der Fingerbeere mit dem '
        'Lactate Scout innerhalb von 60 s nach Stufenende, mittlere HF der '
        'letzten 30 s, Rundenzeit und RPE. Danach die Werte in LaLa als '
        'Stufentest ${modality.label} eintragen; daraus folgen deine '
        'persönlichen Schwellen (LT1, LT2) und HF-Bereiche.',
    id: 'assessment-step-${modality.key}',
    title: '${modality.label} Feldstufentest (6 × 4 min)',
    modality: modality,
    family: WorkoutFamilyType.assessmentWorkout,
    // XC-SKI-90: the trip to the trail is worth 90 minutes; the rest is
    // easy volume after the last step.
    totalDurationMinutes: 90,
    warmupMinutes: 15,
    workMinutes: 30,
    cooldownMinutes: 45,
    structureDescription:
        '15 min locker einlaufen. 6 Stufen × 4 min auf derselben flachen '
        'bis leicht ansteigenden Runde, von sehr locker (RPE 2) '
        'gleichmäßig steigend bis maximal (RPE 9–10). Nach jeder Stufe '
        '30–60 s Pause: Laktat (Lactate Scout), HF der letzten 30 s und '
        'Rundenzeit notieren. Danach 45 min ruhig in Zone 1/2 ausfahren. '
        'Werte in LaLa als '
        'Stufentest ${modality.label} eintragen.',
    workIntensity: steps,
    recoveryIntensity: IntensityPrescription(
      modality: modality,
      targetType: IntensityTargetType.rpe,
      zoneLabel: 'Pause für die Laktatprobe',
      rationale: 'Kurze Pause; Probe innerhalb von 60 s nach Stufenende.',
      rpeTarget: 'Stehen oder langsam rollen',
    ),
    intendedStimuli: const [StimulusType.threshold],
    primaryNeedAddressed: TrainingNeedType.threshold,
    recoveryCost: RecoveryCost.high,
    isAssessmentWorkout: true,
    notes: const [
      'Diagnostik: schließt die Datenlücke «Skispezifische Schwelle».',
    ],
  );
}

/// XC-DOPPEL-1 · Die Zweiteinheit eines Doppeltags.
class SecondSession {
  const SecondSession({
    required DailyCoachingDecision this.decision,
    required this.time,
    this.fasted = false,
    this.attached = false,
  }) : droppedReason = null;

  /// Ein zweites Fenster, das heute nicht genutzt wird, mit Grund.
  const SecondSession.dropped(String this.droppedReason)
    : decision = null,
      time = SessionTime.midday,
      fasted = false,
      attached = false;

  /// XC-GATE-2: no second time window that day – the session follows the
  /// main session directly (the week's Ercolina programme after a ski or
  /// run session), not at a time of its own.
  final bool attached;

  final DailyCoachingDecision? decision;
  final SessionTime time;

  /// Nüchtern: früh vor dem Frühstück, nur locker.
  final bool fasted;
  final String? droppedReason;

  WorkoutPrescription? get prescription => decision?.prescribedWorkout;
  int get minutes => prescription?.totalDurationMinutes ?? 0;

  /// The second session needs a body that tolerates extra volume: not with
  /// strained or severe morning recovery values.
  static bool recoveryAllows(ObjectiveRecoveryStatus? status) =>
      status != ObjectiveRecoveryStatus.strained &&
      status != ObjectiveRecoveryStatus.severe;

  /// So wird eine nüchterne Einheit durchgeführt.
  static const fastedGuidance =
      'Nüchtern: vor dem Frühstück, nur Wasser oder ungesüßter Tee. '
      'Durchgehend Zone 1, auch bergauf. Bei Schwindel, Zittern oder '
      'Heißhunger sofort langsamer und etwas essen. Danach ein Frühstück mit '
      'Kohlenhydraten und Eiweiß. Nie vor einem harten Tag oder nach einer '
      'schlechten Nacht.';
}

/// Warum eine Woche Einstiegswoche ist (XC-EINSTIEG-2).
enum EntryReason {
  /// Zwei Wochen ohne Training.
  pause('Pause'),

  /// Die Wochen nach einer Pause ab vier Wochen.
  reentry('Wiedereinstieg'),

  /// Zu wenige bekannte Trainingstage für eine belegte Belastbarkeit.
  noData('wenig Training in 13 Wochen');

  const EntryReason(this.label);
  final String label;
}

const _rollerSki = {
  XcModality.rollerSkiSkating,
  XcModality.rollerSkiClassic,
  XcModality.rollerSkiDoublePoling,
};

/// XC-PLAN-3: der eine Saisonplan, aus dem 14-Tage-Plan und Saisonbogen
/// lesen.
typedef _Season = ({
  List<DaySlot> slots,
  Map<CalendarDay, WeekPrescription> prescriptions,
  Map<CalendarDay, WeekQuality> quality,
  Map<CalendarDay, HardTrace> hard,
  Map<CalendarDay, int> minutes,
  CalendarDay lastMonday,
  CalendarDay? raceDay,
});

/// XC-ZONEN-2 · Gemessen gegen Richtwert, vier Wochen.
class MeasuredIntensity {
  const MeasuredIntensity({
    required this.low,
    required this.mid,
    required this.high,
    required this.minutes,
    required this.rough,
    required this.targetMid,
    required this.targetHigh,
    required this.highMax,
  });

  static const days = 28;

  /// Unter zehn Stunden in vier Wochen sagt ein Anteil wenig
  /// (Trainingspraxis).
  static const minMinutes = 600;

  /// Anteile 0–1.
  final double low, mid, high;
  final int minutes;

  /// Mehr als die Hälfte nur aus dem Durchschnittspuls der Einheiten.
  final bool rough;

  /// Richtwert der laufenden Woche in Prozent und die Obergrenze oben.
  final int targetMid, targetHigh, highMax;

  int get lowPercent => (100 * low).round();
  int get midPercent => (100 * mid).round();
  int get highPercent => (100 * high).round();

  /// Zone 2 unter der Hälfte des Richtwerts: Die Schwellenarbeit fehlt, der
  /// Block wird «Schwelle entwickeln». Nur mit Pulsverlauf: Der
  /// Durchschnittspuls unterschätzt Zone 2.
  bool get midGap => !rough && 100 * mid < targetMid / 2;

  /// Zone 3 mehr als zwei Punkte über der Obergrenze: zwei Wochen ohne
  /// Intervalltag. Auch grob gemessen, weil der Durchschnittspuls Zone 3
  /// eher unterschätzt.
  bool get highOver => 100 * high > highMax + 2;

  /// Was der Planer tut, in einem Satz; null: nichts.
  String? get action => midGap
      ? 'Zone 2 liegt bei $midPercent % statt $targetMid %: Der nächste Block '
            'setzt zwei Schwelleneinheiten pro Woche.'
      : highOver
      ? 'Zone 3 liegt bei $highPercent %, über der Grenze von $highMax %: '
            'Diese und nächste Woche sind beide harten Einheiten Schwelle, '
            'keine kurzen Intervalle.'
      : null;
}

String _weekdayName(CalendarDay d) => const [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
][DateTime(d.year, d.month, d.day).weekday - 1];
