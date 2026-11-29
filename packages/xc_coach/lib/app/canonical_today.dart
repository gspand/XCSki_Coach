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

import 'dart:math' as math;

import '../database/coach_storage_repository.dart';
import '../database/personal_training_rule_repository.dart';
import '../database/training_goal_repository.dart';
import '../database/training_plan_repository.dart';
import '../domain/normalized_session.dart';
import '../domain/training_plan.dart';
import '../domain/xc_modality.dart';
import '../intelligence/female_athlete/female_athlete_models.dart';
import '../intelligence/personal_rules/personal_training_rules.dart';
import '../intelligence/personal_rules/weekly_volume_plan.dart';
// Nur das Modalitaets-Enum des Plans, nicht dessen DayAvailability: Es gibt
// zwei Typen dieses Namens, und kanonisch ist der aus
// `workout_selection/availability_context.dart`.
import '../intelligence/planning/planning_models.dart' show TrainingModality;
import '../intelligence/training_need/training_need_engine.dart';
import '../intelligence/training_need/training_need_result.dart';
import '../intelligence/workout_selection/availability_context.dart';
import '../intelligence/workout_selection/modality_dose.dart';
import '../intelligence/workout_selection/daily_coaching_decision.dart';
import '../intelligence/workout_selection/daily_decision_engine.dart';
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
    this.minuteCapsOf,
    this.modalityChoiceOf,
    this.classicPreferredOf,
    this.cycleOf,
    this.profileModalitiesOf,
    this.dayOverrideOf,
  });

  /// XC-TAG-1: time and sports of one date that differ from the weekly
  /// availability (holiday, training camp, ski trip during the week).
  final ({int minutes, Set<XcModality> modalities})? Function(
    String athleteId,
    CalendarDay day,
  )?
  dayOverrideOf;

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
  String _budgetLabel(String athleteId) =>
      weeklyBudgetLabelOf?.call(athleteId) ?? 'Das Wochenbudget';

  /// Personal duration limits per modality (e.g. cycling ≤ 90 min).
  final Map<XcModality, int> Function(String athleteId)? minuteCapsOf;

  /// The sport the athlete chose for a day (e.g. an alternative to skiing);
  /// the coach then plans that day in this sport only.
  final XcModality? Function(String athleteId, CalendarDay day)?
  modalityChoiceOf;

  /// XC-WOCHE-8: the athlete wants to ski much classic on snow days.
  final bool Function(String athleteId)? classicPreferredOf;

  /// Predicted cycle day of [day] for athletes with cycle-aware planning
  /// (natural cycle, tracking on, adaptation not switched off); else null.
  final int? Function(String athleteId, CalendarDay day)? cycleOf;

  bool _skiException(String athleteId, CalendarDay day) =>
      dayOverrideOf
          ?.call(athleteId, day)
          ?.modalities
          .any(ModalityDoseModel.isSnow) ??
      false;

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

  /// Ob [day] laut Verfügbarkeit Rad draußen erlaubt.
  bool _outdoorRide(String athleteId, CalendarDay day) =>
      goalRepository
          .availabilityOf(athleteId)
          ?.on(day)
          .modalities
          .contains(TrainingModality.bikeOutdoor) ??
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
    if (!personalRulesOf(athleteId).volume.deloadWeeks) return null;
    return DeloadWeek.of(
      day: day,
      weeklyBudgetMinutes: userBudget,
      minutesByDay: minutesByDay,
    );
  }

  final bool persistDecisions;
  final DailyDecisionEngine engine;
  final TrainingNeedEngine needEngine;

  final Map<String, CanonicalToday> _memo = {};

  /// Die heutige Entscheidung für [athleteId].
  ///
  /// Mehrfache Aufrufe am selben Tag mit demselben Datenstand liefern
  /// dieselbe Instanz — darauf beruht, dass HEUTE und PLAN dasselbe zeigen.
  CanonicalToday of(String athleteId, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    final day = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${day.key}';
    final cached = _memo[key];
    if (cached != null) return cached;
    final built = _build(athleteId, moment, day);
    _persist(athleteId, built, moment);
    _memo[key] = built;
    return built;
  }

  void invalidate(String athleteId) {
    _responseMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _adaptationMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _memo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _weekMemo.removeWhere((key, _) => key.startsWith('$athleteId|'));
    _generation[athleteId] = generation(athleteId) + 1;
  }

  final Map<String, int> _generation = {};

  /// Zeitraum, aus dem die individuelle Reaktion gelernt wird.
  static const responseLookbackDays = 1095;

  final Map<String, TrainingResponseProfile> _responseMemo = {};
  final Map<String, AdaptationProfile> _adaptationMemo = {};

  /// XC-REAKTION-2: Fitnessmarker (Rad-Leistung beim Referenzpuls), sein
  /// Trend und der Zusammenhang mit Umfang und Intensität des Blocks davor.
  AdaptationProfile adaptationProfile(String athleteId, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}';
    if (_adaptationMemo[key] case final cached?) return cached;
    final from = today.addDays(1 - responseLookbackDays);
    final end = DateTime(today.year, today.month, today.day).toUtc();
    return _adaptationMemo[key] = AdaptationModel.analyse(
      rides: [
        for (final r in stateService.powerRides(athleteId, from: from, toUtc: end))
          EfficiencyRide(day: r.day, watts: r.watts, heartRate: r.heartRate),
      ],
      training: stateService.trainingDays(athleteId, from: from, toUtc: end),
      today: today,
      from: from,
    );
  }

  /// XC-REAKTION-1: die aus eigenen Nächten gelernte Reaktion auf ruhige,
  /// lockere, lange und intensive Tage. Ohne Erholungsdaten leer.
  TrainingResponseProfile responseProfile(String athleteId, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    final today = CalendarDay.ofLocal(moment.toLocal());
    final key = '$athleteId|${today.key}';
    if (_responseMemo[key] case final cached?) return cached;
    final history = recoveryHistoryOf?.call(
      athleteId,
      today,
      responseLookbackDays,
    );
    if (history == null) return _responseMemo[key] = TrainingResponseProfile.empty;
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
            restingHr: i < history.restingHr.length ? history.restingHr[i] : null,
          );
        }(),
    ];
    return _responseMemo[key] = TrainingResponseModel.analyse(days);
  }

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
  List<CoachDay> week(String athleteId, {DateTime? now, int days = 7}) {
    final moment = now ?? DateTime.now();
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
    final recent = _recentTraining(athleteId, today);
    // 13 weeks: the deload rule looks at the block, the four weeks before
    // it and whether one of the three weeks before was a deload itself.
    final realBefore = _realMinutesBefore(athleteId, today, days: 91);
    // Training already recorded today replaces today's plan in the outlook:
    // it is in the load history, and its real minutes count for the budget.
    final doneToday = _doneToday(athleteId, today, moment);
    final realIntense = realIntenseDays(athleteId, first.state, today, moment);
    final response = responseProfile(athleteId, now: moment);
    // A test prescribed for today counts: no second one in the horizon.
    var assessmentPlanned =
        first.decision.actionType == CoachingActionType.diagnosticSession;
    int counted(CoachDay d) =>
        d.day == today && doneToday > 0 ? doneToday : d.minutes;
    for (var i = 0; i < days; i++) {
      final day = today.addDays(i);
      final phase = CoachPhase.on(day, raceDay);
      final goal = first.state.goal;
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
          ),
        );
        if (doneToday == 0) {
          if (first.decision.prescribedWorkout case final p?) {
            projected.add(_projectedSession(athleteId, day, p));
          }
        }
        continue;
      }
      if (fixed != null && i > 0) {
        result.add(CoachDay(day: day, phase: phase, fixed: fixed));
        projected.add(_fixedSession(fixed));
        continue;
      }
      // XC-WOCHE-7: a rest day of the weekly availability is planned as one.
      final weekdayDef = goalRepository
          .availabilityOf(athleteId)
          ?.weekday(DateTime(day.year, day.month, day.day).weekday);
      if ((weekdayDef?.restDay ?? false) &&
          dayOverrideOf?.call(athleteId, day) == null &&
          modalityChoiceOf?.call(athleteId, day) == null) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: 'Ruhetag',
            specialMinutes: 0,
            note:
                'Wochenplanung: In deiner Verfügbarkeit ist dieser Wochentag als Ruhetag festgelegt.',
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
      final limits = _limitDay(
        athleteId: athleteId,
        day: day,
        today: today,
        dayStartUtc: dayStart.toUtc(),
        phase: phase,
        raceDay: raceDay,
        index: i,
        horizon: days,
        planned: result,
        counted: counted,
        recent: recent,
        realBefore: realBefore,
      );
      if (limits.restNote case final note?) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: 'Ruhetag',
            specialMinutes: 0,
            note: note,
          ),
        );
        continue;
      }
      final availability = limits.availability;
      final progressionNote = limits.limitNote ??
          (limits.info == null
              ? null
              : 'Wochenplanung: ${limits.info} Der Anteil dieses Tages ist zu '
                    'kurz für eine sinnvolle Einheit.');
      // Diagnostik einplanen: Solange die Schwelle der Zieldisziplin
      // unbekannt ist, ein Feldstufentest am ersten geeigneten Schneetag.
      if (!assessmentPlanned) {
        final test = _assessmentFor(first.state, first.needs, availability, phase);
        if (test != null &&
            modalityChoiceOf?.call(athleteId, day) == null &&
            _spacingBlock(
                  result,
                  phase,
                  day: day,
                  realIntense: realIntense,
                  response: response,
                  realMinutes: realBefore,
                ) ==
                null) {
          assessmentPlanned = true;
          final decision = DailyCoachingDecision(
            decisionDate: dayStart.toUtc(),
            athleteId: athleteId,
            actionType: CoachingActionType.diagnosticSession,
            prescribedWorkout: test,
            coachingReason: _assessmentReason(test),
            confidence: NeedConfidence.high,
          );
          result.add(CoachDay(day: day, phase: phase, decision: decision));
          projected.add(_projectedSession(athleteId, day, test));
          continue;
        }
      }
      final specific =
          modalityChoiceOf?.call(athleteId, day) ??
          _specificModality(
            state,
            availability,
            result,
            recent,
            phase: phase,
            classic: classicPreferredOf?.call(athleteId) ?? false,
          );
      DailyCoachingDecision decide(DayAvailability a) => engine.decide(
        state: state,
        needResult: needs,
        availability: a,
        personalRules: _rulesOn(athleteId, day),
        userOverride: specific == null
            ? null
            : UserOverrideContext(preferredModality: specific),
        intensityBlockReason:
            _spacingBlock(
              result,
              phase,
              day: day,
              realIntense: realIntense,
              response: response,
              realMinutes: realBefore,
            ) ??
            _cycleBlock(athleteId, day),
        longBlockReason:
            _longBlock(result, recent) ??
            _snowLongAhead(athleteId, state, day, dayStart.toUtc()),
        repeatBlockedKinds: _repeatBlocked(result),
        repeatBlockReason:
            'Wochenplanung: Dieselbe Einheitsart höchstens zweimal in sieben Tagen und nie an zwei Tagen hintereinander.',
      );
      // XC-WOCHE-4/8: a snow day is skied in the chosen technique whenever
      // that fits dose and recovery; otherwise the coach chooses freely.
      DailyCoachingDecision? onSnow;
      if (specific != null &&
          specific.isSkiing &&
          !specific.isErcolina &&
          availability.hasSnow) {
        final only = decide(
          availability.copyWith(allowedModalities: {specific}),
        );
        if (only.prescribedWorkout != null) onSnow = only;
      }
      final decision = onSnow ?? decide(availability);
      if (decision.prescribedWorkout == null && progressionNote != null) {
        result.add(
          CoachDay(
            day: day,
            phase: phase,
            special: 'Ruhetag',
            specialMinutes: 0,
            note: progressionNote,
          ),
        );
        continue;
      }
      result.add(
        CoachDay(
          day: day,
          phase: phase,
          decision: decision,
          note: limits.info == null || decision.prescribedWorkout == null
              ? null
              : '${decision.coachingReason} ${limits.info}',
        ),
      );
      if (decision.prescribedWorkout case final p?) {
        projected.add(_projectedSession(athleteId, day, p));
      }
    }
    final week = List<CoachDay>.unmodifiable(result);
    _weekMemo[key] = week;
    return week;
  }

  /// Die Wochenregeln für einen Tag – für heute und jeden geplanten Tag
  /// dieselben: Wochenbudget, Steigerungsgrenze (XC-UMFANG-2),
  /// Entlastungswoche (XC-UMFANG-3), Taper (XC-PHASE-1), Anteil des Tages
  /// (XC-UMFANG-1) und der Ruhetag nach sechs Trainingstagen (XC-WOCHE-1).
  ///
  /// Vorher galten sie nur für die Folgetage. Heute – der einzige Tag, der
  /// tatsächlich trainiert wird – entschied ohne sie; jeder Folgetag wurde am
  /// nächsten Morgen wieder «heute» und verlor sie. Im geschlossenen
  /// Kreislauf (Audit 29.11.2026) überschritt ein 4-h-Budget jede Woche um
  /// ein Drittel, es gab 84 Tage ohne Ruhetag, und der Taper fand nicht
  /// statt.
  ///
  /// [planned]: die Tage des Plans vor [day] ab heute; [recent]: echte Tage
  /// vor heute, jüngster zuerst.
  ({
    DayAvailability availability,
    String? restNote,
    String? limitNote,
    String? info,
  })
  _limitDay({
    required String athleteId,
    required CalendarDay day,
    required CalendarDay today,
    required DateTime dayStartUtc,
    required CoachPhase phase,
    required CalendarDay? raceDay,
    required int index,
    required int horizon,
    required List<CoachDay> planned,
    required int Function(CoachDay) counted,
    required List<({int minutes, bool specific, bool long})> recent,
    required Map<CalendarDay, int> realBefore,
  }) {
    final limits = _weekLimits(
      athleteId: athleteId,
      day: day,
      today: today,
      dayStartUtc: dayStartUtc,
      phase: phase,
      raceDay: raceDay,
      index: index,
      horizon: horizon,
      planned: planned,
      counted: counted,
      recent: recent,
      realBefore: realBefore,
    );
    // XC-WAHL-1: the athlete chose a sport for a day the week limits made a
    // rest day («Alternatives Training» on «Ruhetag»). The choice is
    // explicit and wins for this day: it is planned with the same
    // availability the sheet showed its suggestions with, the following
    // days count it against the budget. Before, the choice was saved but
    // the day stayed «Ruhetag» (Jan, 29.11.2026).
    final choice = modalityChoiceOf?.call(athleteId, day);
    final restByLimits =
        limits.restNote != null ||
        limits.availability.availableMinutes < chosenMinimumMinutes;
    if (choice == null || !restByLimits) return limits;
    return (
      availability: _availabilityOf(athleteId, day, dayStartUtc),
      restNote: null,
      limitNote: null,
      info:
          'Deine Wahl: ${choice.label} statt Ruhetag. Die folgenden Tage '
          'rechnen mit dieser Einheit.',
    );
  }

  /// Shortest session a chosen day is planned with (XC-WAHL-1).
  static const chosenMinimumMinutes = 30;

  /// A rest day of the weekly availability has no time; a sport chosen for
  /// it gets the 60 minutes a day without a definition has.
  static int _minutesForChoice(int minutes) =>
      minutes < chosenMinimumMinutes ? 60 : minutes;

  ({
    DayAvailability availability,
    String? restNote,
    String? limitNote,
    String? info,
  })
  _weekLimits({
    required String athleteId,
    required CalendarDay day,
    required CalendarDay today,
    required DateTime dayStartUtc,
    required CoachPhase phase,
    required CalendarDay? raceDay,
    required int index,
    required int horizon,
    required List<CoachDay> planned,
    required int Function(CoachDay) counted,
    required List<({int minutes, bool specific, bool long})> recent,
    required Map<CalendarDay, int> realBefore,
  }) {
    final rules = personalRulesOf(athleteId);
    final userBudget = weeklyBudgetOf?.call(athleteId);
    // Unbekannte Tage zählen nicht als Training: Ohne belastbare Historie
    // gilt die Grenze aus dem erfassten Training (mindestens 150 min) statt
    // gar keiner. Vorher war unbekannte Historie großzügiger als bekannte
    // geringe – Einsteiger, alte Daten oder Wochen ohne Uhr bekamen sofort
    // das volle Budget.
    final progression = rules.volume.autoRampUp
        ? _progressionCap(realBefore, planned, counted, today, day)
        : null;
    final deload = _deloadFor(athleteId, day, userBudget, {
      ...realBefore,
      for (final d in planned) d.day: counted(d),
    });
    final deloadBudget = deload?.minutes;
    final progressionBinds =
        progression != null &&
        (userBudget == null || progression < userBudget) &&
        (deloadBudget == null || progression < deloadBudget);
    final budget = progressionBinds ? progression : deloadBudget ?? userBudget;
    // XC-PHASE-1: Taper relativ zum eigenen Umfang vor dem Taper, nicht zur
    // verfügbaren Zeit. 55 % der verfügbaren Zeit reduzierte nichts, wenn
    // das Training ohnehin darunter lag.
    int? taperWeekly;
    if (phase == CoachPhase.taper && raceDay != null) {
      final start = raceDay.addDays(-taperDays);
      final before = _weeklyMean(
        realBefore,
        planned,
        counted,
        today,
        start.addDays(-28),
        start,
      );
      if (before > 0) taperWeekly = (taperFactor * before).round();
    }
    var availability = _availabilityOf(
      athleteId,
      day,
      dayStartUtc,
      weeklyBudget: taperWeekly == null
          ? budget
          : math.min(taperWeekly, budget ?? taperWeekly),
    );
    final offeredMinutes = availability.availableMinutes;
    int? taperCap;
    if (taperWeekly != null) {
      final share = availability.targetMinutes ?? (taperWeekly / 7).round();
      // Frequency stays (Bosquet et al. 2007): a short day keeps one short
      // session (45 min), the reduction comes from the long days.
      // XC-SKI-90: a snow day keeps its 90 minutes – the race technique is
      // trained in the taper too.
      final floor =
          availability.hasSnow &&
              offeredMinutes >= ModalityDoseModel.snowMinimumMinutes
          ? ModalityDoseModel.snowMinimumMinutes
          : taperShortSessionMinutes;
      taperCap = math.max(floor, share);
    }
    // Three days of recovery after the race: easy and short, not 60 % of
    // the available time (a 144-minute ski day after a 50 km race).
    if (phase == CoachPhase.recovery) {
      taperCap = math.min(taperCap ?? recoveryMinutes, recoveryMinutes);
    }
    final factor =
        phase == CoachPhase.taper || phase == CoachPhase.recovery
        ? 1.0
        : phase.minuteFactor;
    // XC-TAG-1: a ski day of a holiday in the next six days shares the
    // window with this day; its 90 minutes are kept free, so the earlier
    // days do not use up the limit.
    final reserved = budget == null || _skiException(athleteId, day)
        ? 0
        : [
            for (var k = 1; k <= 6 && index + k < math.max(horizon, 7); k++)
              if (_skiException(athleteId, day.addDays(k)))
                ModalityDoseModel.snowMinimumMinutes,
          ].fold(0, (a, b) => a + b);
    // Minutes from [from] up to the day before [day]: planned days from
    // today on, real days before today.
    int spentSince(CalendarDay from) {
      var sum = 0;
      for (final d in planned) {
        if (!d.day.isBefore(from) && d.day.isBefore(day)) sum += counted(d);
      }
      for (var k = 0; k < recent.length; k++) {
        final d = today.addDays(-(k + 1));
        if (!d.isBefore(from) && d.isBefore(day)) sum += recent[k].minutes;
      }
      return sum;
    }

    // The deload week is a calendar week (Monday to Sunday): its budget
    // counts from Monday. In the rolling window the full week before used
    // it up, and the deload began with four rest days (audit 29.11.2026).
    final deloadBinds =
        deload != null && !progressionBinds && budget == deloadBudget;
    var left = budget == null
        ? null
        : budget -
              reserved -
              spentSince(
                deloadBinds ? DeloadWeek.mondayOf(day) : day.addDays(-6),
              );
    // The weekly limit is a heuristic, not a measured threshold: a session
    // may exceed what is left by up to 15 min, so a 44-minute remainder
    // does not turn into a rest day only because the shortest session takes
    // 45.
    final tolerance = budget == null ? 0 : 15;
    // Spread over the week: three days in a row take at most 1.5 × their
    // share of the window (shares by available time). The rolling window
    // alone let the first days of a tight week use it up – 45 45 45 and
    // then four rest days (audit 29.11.2026).
    // A ski day of a holiday (XC-TAG-1) has its time kept free and is not
    // paced.
    int? paced;
    int? deloadDay;
    if (budget != null && !_skiException(athleteId, day)) {
      final weekly = goalRepository.availabilityOf(athleteId);
      double weight(CalendarDay d) =>
          dayOverrideOf?.call(athleteId, d)?.minutes.toDouble() ??
          (weekly == null ? 1.0 : weekly.on(d).minutes.toDouble());
      final total = [
        for (var k = 0; k < 7; k++) weight(day.addDays(k)),
      ].fold(0.0, (a, b) => a + b);
      final three = weight(day) + weight(day.addDays(-1)) + weight(day.addDays(-2));
      if (total > 0) {
        paced =
            (spreadFactor * budget * three / total).round() -
            spentSince(day.addDays(-2));
      }
      // The deload week is a calendar week: what is left of it is shared
      // by the days up to Sunday. Before, its first days took the budget
      // and the week ended with three or four rest days in a row (audit
      // 29.11.2026). Frequency is kept and only the volume drops, as in
      // the taper (Bosquet et al. 2007).
      if (deloadBinds && left != null) {
        final monday = DeloadWeek.mondayOf(day);
        final ahead = [
          for (var d = day; monday.daysUntil(d) < 7; d = d.addDays(1))
            weight(d),
        ].fold(0.0, (a, b) => a + b);
        if (ahead > 0) {
          final share = (left * weight(day) / ahead).round();
          // A share under one short session still trains when the week
          // has room for it; the rest of the week follows the same rule.
          deloadDay = math.max(share, math.min(left, deloadSessionMinutes));
          // XC-SKI-90 in the deload too: a snow day keeps one ski session
          // of 90 minutes when the week has room for it; the volume drops
          // on the other days. Before, a 240-minute snow weekend became 35
          // min Ercolina and 45 min bike (replay with real data,
          // 29.11.2026). Specific work is kept in reduced-load phases
          // (Mujika & Padilla 2003, taper; Bosquet et al. 2007).
          if (availability.hasSnow &&
              offeredMinutes >= ModalityDoseModel.snowMinimumMinutes &&
              left >= ModalityDoseModel.snowMinimumMinutes) {
            deloadDay = math.max(
              deloadDay,
              ModalityDoseModel.snowMinimumMinutes,
            );
          }
        }
      }
    }
    // The taper week as a whole: since the taper began, at most its share
    // of the taper volume, pro rata by day. Without this a tight budget
    // still allowed a full week (audit 29.11.2026).
    int? taperLeft;
    if (taperWeekly != null && raceDay != null) {
      final start = raceDay.addDays(-taperDays);
      final daysIn = start.daysUntil(day) + 1;
      taperLeft =
          (taperWeekly * daysIn / 7).round() - spentSince(start) + 15;
    }
    var minutes = (offeredMinutes * factor).round();
    if (taperCap != null) minutes = math.min(minutes, taperCap);
    if (taperLeft != null) minutes = math.min(minutes, math.max(0, taperLeft));
    if (left != null) minutes = math.min(minutes, left + tolerance);
    if (paced != null && paced >= 20) {
      minutes = math.min(minutes, paced + tolerance);
    }
    if (deloadDay != null && deloadDay >= 20) {
      minutes = math.min(minutes, deloadDay);
    }
    // Intensity stays in the taper (Bosquet et al. 2007): a hard session
    // keeps the time its structure needs; calm sessions follow the smaller
    // target of the day.
    if (taperLeft != null && taperLeft >= 20 && (left == null || left >= 20)) {
      minutes = math.max(minutes, math.min(offeredMinutes, taperHardMinutes));
    }
    // XC-WOCHE-10: no third rest day in a row forced only by the weekly
    // limits. Rolling windows with uneven days (short weekdays, long
    // weekend) otherwise ended in three or four rest days midweek (audit
    // 29.11.2026). One short easy session keeps the frequency; it may
    // exceed the limit by its 45 minutes (the shortest easy run or ride). Not in the taper or after the
    // race, where the reduction is the point. Trainingspraxis: three days
    // off cost little fitness (Mujika & Padilla 2000), but split the week.
    int minutesOn(CalendarDay d) {
      if (!d.isBefore(today)) {
        return planned.where((p) => p.day == d).fold(0, (a, p) => a + counted(p));
      }
      final k = d.daysUntil(today) - 1;
      return k < recent.length ? recent[k].minutes : (realBefore[d] ?? 0);
    }

    // Fixed rest days of the availability ahead count too: rest on Tuesday
    // and Wednesday before a fixed rest Thursday was three in a row (Jan's
    // real week, 29.11.2026).
    bool fixedRest(CalendarDay d) =>
        dayOverrideOf?.call(athleteId, d) == null &&
        modalityChoiceOf?.call(athleteId, d) == null &&
        (goalRepository
                .availabilityOf(athleteId)
                ?.weekday(DateTime(d.year, d.month, d.day).weekday)
                ?.restDay ??
            false);
    bool off(int k) => k > 0 ? fixedRest(day.addDays(k)) : minutesOn(day.addDays(k)) < 20;
    final restRun = (off(-1) && off(-2)) || (off(-1) && off(1)) || (off(1) && off(2));
    final limitedOnly =
        phase != CoachPhase.taper &&
        phase != CoachPhase.recovery &&
        offeredMinutes >= restBreakMinutes &&
        restRun &&
        ((left != null && left < 20) ||
            (paced != null && paced < 20) ||
            minutes < 20);
    if (limitedOnly) {
      minutes = math.max(minutes, restBreakMinutes);
      left = left == null ? null : math.max(left, restBreakMinutes);
      paced = paced == null ? null : math.max(paced, restBreakMinutes);
    }
    if (minutes < offeredMinutes) {
      minutes = math.max(20, minutes);
      availability = DayAvailability(
        date: availability.date,
        availableMinutes: minutes,
        targetMinutes: availability.targetMinutes == null
            ? null
            : math.min(availability.targetMinutes!, minutes),
        assumption: availability.assumption,
        allowedModalities: availability.allowedModalities,
        environment: availability.environment,
        hasSnow: availability.hasSnow,
        hasErcolina: availability.hasErcolina,
        minuteCaps: availability.minuteCaps,
      );
    }
    // XC-UMFANG-LAUF: running grows like a running programme, not with the
    // total. Bone and tendon adapt slower than the heart; novice runners
    // who raised their running by more than 30 % got injured more often
    // (Nielsen et al. 2014, doi:10.2519/jospt.2014.5164). Without this the
    // whole progression went into running and cycling was never chosen
    // (audit 29.11.2026). The rest of the day stays for bike, Ercolina or
    // ski. Only when the day offers another sport: for someone who only
    // runs, running is the total and XC-UMFANG-2 already limits it.
    final runningAlternative = availability.allowedModalities.any(
      (m) => m != XcModality.running && m != XcModality.strength &&
          m != XcModality.other && m != XcModality.unknown,
    );
    if (rules.volume.autoRampUp && runningAlternative) {
      final running = _realMinutesBefore(
        athleteId,
        today,
        only: const {XcModality.running},
      );
      int runOf(CoachDay d) =>
          d.prescription?.modality == XcModality.running ? counted(d) : 0;
      final runCap = math.max(
        runningFloorMinutes,
        (progressionFactor *
                _weeklyMean(
                  running,
                  planned,
                  runOf,
                  today,
                  day.addDays(-34),
                  day.addDays(-6),
                ))
            .round(),
      );
      var runSpent = 0;
      for (final d in planned) {
        if (!d.day.isBefore(day.addDays(-6)) && d.day.isBefore(day)) {
          runSpent += runOf(d);
        }
      }
      for (final e in running.entries) {
        if (!e.key.isBefore(day.addDays(-6)) && e.key.isBefore(today)) {
          runSpent += e.value;
        }
      }
      final runLeft = math.max(0, runCap - runSpent + 15);
      final existing = availability.minuteCaps[XcModality.running];
      if (existing == null || runLeft < existing) {
        availability = availability.copyWith(
          minuteCaps: {...availability.minuteCaps, XcModality.running: runLeft},
        );
      }
    }
    final factorText = progressionFactor.toString().replaceAll('.', ',');
    if (left != null && left < 20) {
      return (
        availability: availability,
        info: null,
        limitNote: null,
        restNote: progressionBinds
            ? 'Wochenplanung: Das Wochenbudget ist durch die Steigerungsgrenze '
                  'auf $budget min begrenzt und in den letzten sieben Tagen '
                  'ausgeschöpft (höchstens $factorText × dein '
                  'Wochenschnitt der letzten vier Wochen'
                  '${userBudget == null ? '' : '; eigenes Budget $userBudget min'}).'
            : deloadBudget != null
            ? 'Wochenplanung: ${deload!.reason} Die $budget min sind in den letzten sieben Tagen ausgeschöpft.'
            : 'Wochenplanung: ${_budgetLabel(athleteId)} von $budget min ist in den letzten sieben Tagen ausgeschöpft.',
      );
    }
    if (taperLeft != null && taperLeft < 20) {
      return (
        availability: availability,
        info: null,
        limitNote: null,
        restNote:
            'Tapering: In den letzten $taperDays Tagen vor dem Wettkampf '
            'sinkt der Umfang auf ${(taperFactor * 100).round()} % '
            '($taperWeekly min pro Woche), die Intensität bleibt. Heute '
            'Pause – die Form kommt aus der Erholung (Bosquet et al. 2007).',
      );
    }
    if (paced != null && paced < 20) {
      return (
        availability: availability,
        info: null,
        limitNote: null,
        restNote:
            'Wochenplanung: ${progressionBinds ? 'Die Steigerungsgrenze von $budget min (höchstens $factorText × dein Wochenschnitt der letzten vier Wochen)' : deloadBinds ? 'Die Entlastungswoche mit $budget min' : '${_budgetLabel(athleteId)} von $budget min'} '
            'verteilt sich über die Woche; die letzten zwei Tage haben den '
            'Anteil dieser drei Tage schon genutzt. Heute Pause, morgen geht '
            'es weiter.',
      );
    }
    final limitNote = left == null || left >= offeredMinutes
        ? null
        : progressionBinds
        ? 'Wochenplanung: Die Steigerungsgrenze lässt in diesen sieben Tagen '
              'nur noch $left min zu (höchstens $factorText × dein '
              'Wochenschnitt der letzten vier Wochen = $budget min'
              '${userBudget == null ? '' : '; eigenes Budget $userBudget min'}).'
        : deloadBudget != null
        ? 'Wochenplanung: ${deload!.reason} In diesen sieben Tagen bleiben '
              'noch $left min.'
        : 'Wochenplanung: ${_budgetLabel(athleteId)} von $budget min lässt in diesen '
              'sieben Tagen nur noch $left min zu – zu wenig für eine '
              'sinnvolle Einheit.';
    // The streak rest moves onto a fixed rest day of the availability
    // when that is tomorrow – two rest days in a row cost a training day.
    final tomorrowRest =
        goalRepository
            .availabilityOf(athleteId)
            ?.weekday(
              DateTime(
                day.year,
                day.month,
                day.day,
              ).add(const Duration(days: 1)).weekday,
            )
            .restDay ??
        false;
    final tomorrowFree =
        tomorrowRest && dayOverrideOf?.call(athleteId, day.addDays(1)) == null;
    if (_trainingStreak(planned, recent) >= 6 && !tomorrowFree) {
      return (
        availability: availability,
        info: null,
        limitNote: limitNote,
        restNote:
            'Wochenplanung: Nach sechs Trainingstagen am Stück folgt ein '
            'Ruhetag. Anpassung entsteht in der Erholung.',
      );
    }
    // A shortened deload day says why (Issurin 2010: the reduction is
    // planned, not a missing session).
    final info = deloadBinds && minutes < offeredMinutes
        ? deload.reason
        : null;
    return (
      availability: availability,
      limitNote: limitNote,
      restNote: null,
      info: info,
    );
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
      if (!e.key.isBefore(from) && e.key.isBefore(to) && e.key.isBefore(today)) {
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
  int doneMinutesToday(String athleteId, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    return _doneToday(athleteId, CalendarDay.ofLocal(moment.toLocal()), moment);
  }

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

  /// Trainingstage der sechs Tage vor heute, jüngster zuerst.
  List<({int minutes, bool specific, bool long})> _recentTraining(
    String athleteId,
    CalendarDay today,
  ) {
    final from = today.addDays(-6);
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
    return [
      for (var i = 1; i <= 6; i++)
        () {
          final day = today.addDays(-i);
          final onDay = sessions.where(
            (s) => CalendarDay.ofUtcUs(s.startedAtUtcUs) == day,
          );
          final minutes =
              onDay.fold(0, (a, s) => a + s.movingTimeSeconds) ~/ 60;
          return (
            minutes: minutes,
            specific: onDay.any(
              (s) => s.modality.isSkiing && s.movingTimeSeconds >= 600,
            ),
            long: onDay.any((s) => s.movingTimeSeconds >= 120 * 60),
          );
        }(),
    ];
  }

  /// Tage mit Training in Folge bis gestern, aus Plan und echtem Training.
  static int _trainingStreak(
    List<CoachDay> planned,
    List<({int minutes, bool specific, bool long})> recent,
  ) {
    var streak = 0;
    for (final d in planned.reversed) {
      if (d.minutes < 10) return streak;
      streak++;
    }
    for (final d in recent) {
      if (d.minutes < 10) return streak;
      streak++;
    }
    return streak;
  }

  /// XC-WOCHE-3: Die lange Einheit gehört auf den nächsten Schneetag mit
  /// genug Zeit, wenn er in den kommenden sechs Tagen liegt.
  String? _snowLongAhead(
    String athleteId,
    XCAthleteState state,
    CalendarDay day,
    DateTime nowUtc,
  ) {
    final goal = state.goal?.modality;
    if (goal == null || !goal.isSkiing) return null;
    // Nur reservieren, wenn eine lange Einheit auf Schnee schon dosierbar
    // ist. Sonst blockierte die Reservierung die lange Einheit an allen
    // anderen Tagen, und am Schneetag begrenzte die Exposition sie wieder.
    final skiCeiling = const ModalityDoseModel()
        .doseFor(
          modality: goal,
          exposure: state.skiExposure.exposureOf(goal),
          coverage: state.dataCoverage,
        )
        .ceilingMinutes;
    if (skiCeiling < 90) return null;
    bool snowDay(CalendarDay d) {
      final a = _availabilityOf(athleteId, d, nowUtc);
      return a.hasSnow &&
          a.isModalityFeasible(goal) &&
          a.availableMinutes >= 120;
    }

    if (snowDay(day)) return null;
    for (var i = 1; i <= 6; i++) {
      final d = day.addDays(i);
      if (snowDay(d)) {
        const names = [
          'Montag',
          'Dienstag',
          'Mittwoch',
          'Donnerstag',
          'Freitag',
          'Samstag',
          'Sonntag',
        ];
        final name = names[DateTime(d.year, d.month, d.day).weekday - 1];
        return 'Wochenplanung: Die lange Einheit kommt am $name auf Schnee – dort ist sie skispezifisch für das Ziel.';
      }
    }
    return null;
  }

  /// Höchstens eine lange Einheit in sieben Tagen.
  static String? _longBlock(
    List<CoachDay> planned,
    List<({int minutes, bool specific, bool long})> recent,
  ) {
    // Long = two hours or more; a 90-minute base session is not one. Up to
    // two per seven days – the long ski weekend (XC-WOCHE-2).
    final count =
        planned.reversed.take(6).where((d) => d.minutes >= 120).length +
        recent.take(6 - planned.length.clamp(0, 6)).where((d) => d.long).length;
    return count >= 2
        ? 'Wochenplanung: Höchstens zwei lange Einheiten in sieben Tagen.'
        : null;
  }

  /// Two suggestions for [day] that are not skiing on snow or roller skis –
  /// for when skiing is not possible. Each fits the current needs; the second
  /// uses another sport than the first. [minutes] keeps them comparable to
  /// the planned session.
  List<DailyCoachingDecision> alternatives(
    String athleteId,
    CalendarDay day, {
    int? minutes,
    DateTime? now,
    int count = 2,
  }) {
    final moment = now ?? DateTime.now();
    final asOf = CalendarDay.ofLocal(moment) == day
        ? moment.toUtc()
        : DateTime(day.year, day.month, day.day, 7).toUtc();
    final state = stateService.buildCurrentState(
      athleteId: athleteId,
      asOf: asOf,
    );
    final needs = needEngine.evaluate(state: state);
    final base = _availabilityOf(athleteId, day, asOf, ignoreChoice: true);
    final baseMinutes = _minutesForChoice(base.availableMinutes);
    final options = <XcModality>{
      ...base.allowedModalities.where(
        (m) => !(m.isSkiing && !m.isErcolina) && !m.isRollerSkiing,
      ),
    };
    if (options.length < count) {
      final rules = personalRulesOf(athleteId);
      options.addAll(
        const {
          XcModality.cycling,
          XcModality.running,
        }.where((m) => rules.exclusionsOf(m, day).isEmpty),
      );
    }
    final result = <DailyCoachingDecision>[];
    while (result.length < count && options.isNotEmpty) {
      final availability = DayAvailability(
        date: asOf,
        availableMinutes: minutes != null && minutes >= 30
            ? math.min(minutes, baseMinutes)
            : baseMinutes,
        allowedModalities: {...options},
        environment: TrainingEnvironment.outdoorTrailOrRoad,
        hasErcolina: options.contains(XcModality.ercolinaDoublePoling),
        minuteCaps: base.minuteCaps,
      );
      final decision = engine.decide(
        state: state,
        needResult: needs,
        availability: availability,
        objectiveRecovery: recoveryOf?.call(athleteId, day),
        personalRules: _rulesOn(athleteId, day),
      );
      final p = decision.prescribedWorkout;
      if (p == null) break;
      result.add(decision);
      options.remove(p.modality);
    }
    return result;
  }

  /// Bei einem Langlaufziel spätestens jeden dritten Tag skispezifisch.
  static XcModality? _specificModality(
    XCAthleteState state,
    DayAvailability availability,
    List<CoachDay> planned,
    List<({int minutes, bool specific, bool long})> recent, {
    CoachPhase phase = CoachPhase.base,
    bool classic = false,
  }) {
    final goal = state.goal?.modality;
    if (goal == null || !goal.isSkiing) return null;
    // XC-WOCHE-8: with a wish for classic, snow days alternate: in the base
    // phase two of three classic, from the specific phase on every other –
    // the race technique stays trained.
    if (classic &&
        availability.hasSnow &&
        availability.isModalityFeasible(XcModality.skiClassic)) {
      final snowDays = [
        for (final d in planned.reversed)
          if (d.prescription?.modality case final m?
              when m == XcModality.skiClassic || m == XcModality.skiSkating)
            m,
      ];
      final classicRun = snowDays
          .takeWhile((m) => m == XcModality.skiClassic)
          .length;
      final limit = phase == CoachPhase.base || phase == CoachPhase.open
          ? 2
          : 1;
      if (classicRun < limit) return XcModality.skiClassic;
      if (availability.isModalityFeasible(goal)) return goal;
    }
    // XC-WOCHE-4: Schneetage sind selten; dort zählt die Zieltechnik.
    if (availability.hasSnow && availability.isModalityFeasible(goal)) {
      return goal;
    }
    final lastTwo = [
      for (final d in planned.reversed.take(2))
        d.prescription?.modality.isSkiing ?? false,
      for (final d in recent.take(2 - planned.length.clamp(0, 2))) d.specific,
    ];
    if (lastTwo.any((v) => v)) return null;
    if (availability.isModalityFeasible(goal)) return goal;
    if (availability.isModalityFeasible(XcModality.ercolinaDoublePoling)) {
      return XcModality.ercolinaDoublePoling;
    }
    return null;
  }

  /// XC-WOCHE-2: dieselbe Einheitsart (außer Grundlage, lang, Regeneration)
  /// höchstens zweimal in sieben Tagen und nie an zwei Tagen hintereinander.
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

  /// Polarisierte Woche: höchstens zwei intensive Tage in sieben, nie zwei
  /// intensive Tage hintereinander, keine Intensität nach dem Wettkampf.
  static String? _spacingBlock(
    List<CoachDay> before,
    CoachPhase phase, {
    required CalendarDay day,
    Map<CalendarDay, Set<StimulusEvidenceSource>> realIntense = const {},
    TrainingResponseProfile response = TrainingResponseProfile.empty,
    Map<CalendarDay, int> realMinutes = const {},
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
        ) ??
        _lowFrequencyBlock(before, day, realIntense.keys, realMinutes) ??
        _learnedLongBlock(
          response,
          day,
          {
            for (final d in before)
              if (d.minutes >= TrainingResponseModel.longMinutes) d.day,
            for (final e in realMinutes.entries)
              if (e.value >= TrainingResponseModel.longMinutes) e.key,
          },
        );
  }

  /// XC-WOCHE-9: With few training days the second hard session of the
  /// week goes. Polarised programmes put about 20 % of the sessions (Seiler
  /// & Kjerland 2006, doi:10.1111/j.1600-0838.2004.00418.x; Seiler 2010,
  /// doi:10.1123/ijspp.5.3.276) – up to two of six in the best-performing
  /// group of Stöggl & Sperlich 2014 (doi:10.3389/fphys.2014.00033). Two
  /// of four or five sessions is 40–50 %: the easy base that carries the
  /// volume shrinks to two or three sessions. At most [lowFrequencyDays]
  /// training days in the window (the six days before and this one) keep
  /// one hard session in seven days.
  static String? _lowFrequencyBlock(
    List<CoachDay> before,
    CalendarDay day,
    Iterable<CalendarDay> realIntense,
    Map<CalendarDay, int> realMinutes,
  ) {
    bool inWindow(CalendarDay d) {
      final gap = d.daysUntil(day);
      return gap >= 1 && gap <= 6;
    }

    final trainingDays = <CalendarDay>{
      for (final d in before)
        if (inWindow(d.day) && d.minutes >= 20) d.day,
      for (final e in realMinutes.entries)
        if (inWindow(e.key) && e.value >= 20) e.key,
    };
    if (trainingDays.length + 1 > lowFrequencyDays) return null;
    final hard = {
      for (final d in before)
        if (d.isIntense && inWindow(d.day)) d.day,
      for (final d in realIntense)
        if (inWindow(d)) d,
    };
    if (hard.isEmpty) return null;
    return 'Wochenplanung: Bei ${trainingDays.length + 1} Trainingstagen in '
        'sieben ist eine intensive Einheit genug – die lockeren Einheiten '
        'tragen den Umfang (polarisiert etwa 20 % harte Einheiten, Seiler '
        '2010).';
  }

  /// Up to this many training days in seven: one hard session.
  static const lowFrequencyDays = 5;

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
  }) {
    bool within(CalendarDay d, int days) {
      final gap = d.daysUntil(day);
      return gap >= 1 && gap <= days;
    }

    // XC-REAKTION-1: Ist die eigene HRV zwei Tage nach intensiven Einheiten
    // noch bedeutsam gesenkt, folgt ein dritter lockerer Tag.
    if (response.intenseNeedsThirdEasyDay &&
        !intense.any((d) => within(d, 2))) {
      final third = intense.where((d) => d.daysUntil(day) == 3).firstOrNull;
      if (third != null) {
        return 'Wochenplanung: Am ${_dayLabel(third)} war ein intensiver Tag'
            '${real.containsKey(third) ? ' (${intensityBasis(real[third]!)})' : ' (geplant)'}. '
            '${response.intenseReason}';
      }
    }

    // Jüngster Tag zuerst.
    final near = intense.where((d) => within(d, 2)).toList()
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
      'Diagnostik: Die Schwelle in ${test.modality.label} ist nicht '
      'gemessen. Bis dahin beruhen Ski-Intensitäten auf der '
      'HFmax-Schätzung und RPE, und die Rennprognose bleibt '
      'eingeschränkt. Der Stufentest liefert persönliche HF-, '
      'Laktat- und Tempobereiche.';

  /// Feldstufentest in der Zieldisziplin, wenn deren Schwelle unbekannt
  /// ist und der Tag Schnee, Zeit und Phase dafür bietet. Protokoll nach
  /// der LaLa-Planungsregel (mindestens 6 Stufen à mindestens 120 s);
  /// individuelle Schwellen, keine festen 4 mmol/L (Faude et al. 2009,
  /// C-LA01).
  static WorkoutPrescription? _assessmentFor(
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
        availability.availableMinutes <
            ModalityDoseModel.snowMinimumMinutes) {
      return null;
    }
    return fieldStepTest(modality);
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
            DateTime(today.year, today.month, today.day).microsecondsSinceEpoch -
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
    return minutes;
  }

  /// Umfangsstand für die Anzeige: Wochenschnitt der letzten 28 Tage und die
  /// daraus folgende Grenze für die nächsten sieben Tage.
  ({int chronicWeeklyMinutes, int? capMinutes, int? budgetMinutes, bool historyKnown})
  volumeStatus(String athleteId, {DateTime? now}) {
    final moment = now ?? DateTime.now();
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
  }

  static NormalizedSession _projectedSession(
    String athleteId,
    CalendarDay day,
    WorkoutPrescription p,
  ) {
    final seconds = p.totalDurationMinutes * 60;
    final z5 = p.intendedStimuli.contains(StimulusType.vo2max)
        ? math.min(seconds ~/ 4, 900)
        : 0;
    final z4 = p.intendedStimuli.contains(StimulusType.threshold)
        ? seconds ~/ 3
        : 0;
    final start = DateTime(day.year, day.month, day.day, 10);
    return NormalizedSession(
      id: 'projected-${day.key}',
      athleteId: athleteId,
      source: NormalizedSessionSource.manual,
      sourceId: 'projected-${day.key}',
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
    final recent = _recentTraining(athleteId, day);
    final raceDate = state.goal?.raceDate;
    final raceDay = raceDate == null
        ? null
        : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
    final phase = CoachPhase.on(day, raceDay);
    // Dieselben Wochenregeln wie für jeden geplanten Tag.
    final limits = _limitDay(
      athleteId: athleteId,
      day: day,
      today: day,
      dayStartUtc: nowUtc,
      phase: phase,
      raceDay: raceDay,
      index: 0,
      horizon: 7,
      planned: const [],
      counted: (d) => d.minutes,
      recent: recent,
      realBefore: realBefore,
    );
    final availability = limits.availability;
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
        ) ??
        _cycleBlock(athleteId, day);
    final override = storage?.latestUserOverride(athleteId, onDay: moment);
    final restNote = planned == null ? limits.restNote : null;
    // XC-WOCHE-1/4/8 also today: on a snow day the target technique,
    // otherwise at least every third day ski-specific. Before, only the
    // outlook knew this rule – on the day itself the coach chose running
    // while the plan had shown skating (audit 29.11.2026).
    final specific = override != null || planned != null
        ? null
        : modalityChoiceOf?.call(athleteId, day) ??
              _specificModality(
                state,
                availability,
                const [],
                recent,
                phase: phase,
                classic: classicPreferredOf?.call(athleteId) ?? false,
              );
    DailyCoachingDecision decide(DayAvailability a) => engine.decide(
      state: state,
      needResult: needs,
      availability: a,
      userOverride:
          override ??
          (specific == null
              ? null
              : UserOverrideContext(preferredModality: specific)),
      femaleContext: femaleContext,
      plannedWorkout: planned,
      objectiveRecovery: recovery,
      personalRules: _rulesOn(athleteId, day),
      longBlockReason:
          _longBlock(const [], recent) ??
          (planned == null
              ? _snowLongAhead(athleteId, state, day, nowUtc)
              : null),
      intensityBlockReason: intensityBlock,
    );
    DailyCoachingDecision? onSnow;
    if (restNote == null &&
        specific != null &&
        specific.isSkiing &&
        !specific.isErcolina &&
        availability.hasSnow) {
      final only = decide(availability.copyWith(allowedModalities: {specific}));
      if (only.prescribedWorkout != null) onSnow = only;
    }
    var decision = restNote != null
        ? DailyCoachingDecision(
            decisionDate: nowUtc,
            athleteId: athleteId,
            actionType: CoachingActionType.restDay,
            coachingReason: restNote,
            confidence: NeedConfidence.high,
          )
        : onSnow ?? decide(availability);
    if (decision.prescribedWorkout == null &&
        decision.actionType == CoachingActionType.restDay &&
        restNote == null &&
        limits.limitNote != null) {
      decision = DailyCoachingDecision(
        decisionDate: nowUtc,
        athleteId: athleteId,
        actionType: CoachingActionType.restDay,
        coachingReason: limits.limitNote!,
        confidence: NeedConfidence.high,
      );
    }
    // Der Stufentest, den der Ausblick ankündigt, kommt auch heute: vorher
    // stand er jeden Tag für morgen im Plan und wurde nie «heute».
    if (planned == null &&
        override == null &&
        intensityBlock == null &&
        decision.actionType == CoachingActionType.prescribedWorkout &&
        decision.prescribedWorkout != null &&
        needs.safetyConstraints.isEmpty &&
        (recovery == null ||
            recovery.status == ObjectiveRecoveryStatus.normal ||
            recovery.status == ObjectiveRecoveryStatus.unknown) &&
        modalityChoiceOf?.call(athleteId, day) == null &&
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
      final test = _assessmentFor(state, needs, availability, phase);
      if (test != null) {
        decision = DailyCoachingDecision(
          decisionDate: nowUtc,
          athleteId: athleteId,
          actionType: CoachingActionType.diagnosticSession,
          prescribedWorkout: test,
          coachingReason: _assessmentReason(test),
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
  Set<XcModality> _recentSki(String athleteId, CalendarDay day) {
    final key = '$athleteId|${day.key}|${generation(athleteId)}';
    return _recentSkiMemo.putIfAbsent(key, () {
      final today = CalendarDay.ofLocal(DateTime.now());
      final end = today.isBefore(day) ? today : day;
      final from = end.addDays(-skiAutoDays);
      return {
        for (final s in stateService.storage.loadNormalizedSessions(
          athleteId,
          fromUtcUs: DateTime(from.year, from.month, from.day).microsecondsSinceEpoch,
          toUtcUs: DateTime(end.year, end.month, end.day).microsecondsSinceEpoch - 1,
          limit: null,
        ))
          if ((s.modality == XcModality.skiSkating ||
                  s.modality == XcModality.skiClassic) &&
              s.movingTimeSeconds >= 1800)
            s.modality,
      };
    });
  }

  DayAvailability _availabilityOf(
    String athleteId,
    CalendarDay day,
    DateTime nowUtc, {
    bool ignoreChoice = false,
    int? weeklyBudget,
  }) {
    final weekly = goalRepository.availabilityOf(athleteId);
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
        },
    };
    final fromProfile = dayDef == null
        ? (profileModalitiesOf?.call(athleteId) ?? const <XcModality>{})
        : const <XcModality>{};
    if (allowed.isEmpty) {
      allowed.addAll(
        fromProfile.isNotEmpty
            ? fromProfile
            : const {XcModality.skiSkating, XcModality.skiClassic},
      );
    }
    // XC-SKI-AUTO: skied in the last 14 days (snow is there) and a long
    // window today (≥ 120 min): the ski sports of those sessions are
    // allowed even when the weekday does not list them – the goal is
    // cross-country skiing, and settings live per device (the phone planned
    // bike rides on a snow weekend the Mac planned as ski days, 29.11.2026).
    // Specificity: the race sport carries the most transfer (Sandbakk &
    // Holmberg 2017). Personal exclusions below still apply.
    if ((dayDef?.minutes ?? 0) >= skiAutoMinutes &&
        !allowed.any(ModalityDoseModel.isSnow)) {
      allowed.addAll(_recentSki(athleteId, day));
    }
    final exception = dayOverrideOf?.call(athleteId, day);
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
      if (modalityChoiceOf?.call(athleteId, day) case final choice?) {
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
    final assumed = allowed.every(ModalityDoseModel.isSnow)
        ? ModalityDoseModel.snowMinimumMinutes
        : 60;
    // An exception for this date: the athlete has exactly this time.
    if (exception != null) target = exception.minutes;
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
          ? _minutesForChoice(exception?.minutes ?? dayDef?.minutes ?? assumed)
          : exception?.minutes ?? dayDef?.minutes ?? assumed,
      assumption: assumption.isEmpty ? null : assumption.join(' '),
      allowedModalities: allowed,
      minuteCaps: _minuteCaps(athleteId, dayDef?.modalities),
      environment: hasSnow
          ? TrainingEnvironment.outdoorSnow
          : (hasErcolina
                ? TrainingEnvironment.indoorErcolina
                : TrainingEnvironment.outdoorTrailOrRoad),
      hasSnow: hasSnow,
      hasErcolina: hasErcolina,
    );
  }

  /// XC-LIMIT-1: indoor cycling (trainer) at most 90 min by default. The
  /// limit used to exist only as a stored value per device and was lost with
  /// a fresh install. It does not apply to a day that allows riding outside.
  static const indoorCyclingMinutes = 90;

  /// Personal limits per modality. A stored limit wins. Otherwise the
  /// indoor cycling default applies; a personal maximum for cycling replaces
  /// it, a personal minimum above it raises it.
  Map<XcModality, int> _minuteCaps(
    String athleteId,
    Set<TrainingModality>? dayModalities,
  ) {
    final caps = {...?minuteCapsOf?.call(athleteId)};
    if (caps.containsKey(XcModality.cycling) ||
        (dayModalities?.contains(TrainingModality.bikeOutdoor) ?? false)) {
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

  void _persist(String athleteId, CanonicalToday today, DateTime moment) {
    final store = storage;
    if (store == null || !persistDecisions) return;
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
    if (until <= 56) return specific;
    return base;
  }
}

/// Ein Tag im Wochenplan des Coaches.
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
  });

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

  int get minutes =>
      doneMinutes ??
      specialMinutes ??
      (fixed == null
          ? prescription?.totalDurationMinutes ?? 0
          : (fixed!.durationSeconds / 60).round());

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
