/// XC-GATE-1 · Jans Zusagen als Release-Gate.
///
/// Jan, 30.11.2026: «sowas darf nicht passieren, wir bauen den besten
/// Langlauftrainer der Welt!» – die Ercolina war als erledigt gemeldet, kam
/// aber auf seinem Gerät nicht, weil die Prüfung mit Einstellungen lief, die
/// er nicht hat. Dieses Gate prüft jede Zusage am sichtbaren Plan (14-Tage-
/// Plan und Saisonbogen), für jede Einstellungslage, die eine Installation
/// haben kann. Eine gebrochene Zusage lässt den Build scheitern.
library;

import 'dart:math' as math;

import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/app/planned_zones.dart';
import 'package:xc_coach/app/day_description.dart';
import 'package:xc_coach/app/season_arc.dart';
import 'package:xc_coach/app/training_equipment.dart';
import 'package:xc_coach/database/personal_training_rule_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/ercolina_focus.dart';
import 'package:xc_coach/intelligence/workout_selection/long_tempo.dart';
import 'package:xc_coach/intelligence/workout_selection/modality_dose.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_coach/intelligence/workout_selection/rest_need.dart';
import 'package:xc_coach/intelligence/workout_selection/illness_return.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_description.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/coach_plan.dart';
import 'package:xc_ski_coach/illness_appointment.dart';
import 'package:xc_ski_coach/session_sheet.dart';
import 'package:xc_ski_coach/training_targets.dart';

/// Die Zusagen, mit dem Satz, den Jan dafür bekommen hat.
enum Promise {
  rules(
    'Keine Bauregel verletzt (Ruhetage, harte Tage, lange Einheit, Budget)',
  ),
  restRun('Nie drei Ruhetage am Stück, auch über den Wochenwechsel'),
  ownVolume('Eigener Wochenumfang wird ganz geplant'),
  ercolina('Ercolina in jeder normalen Woche, wenn er eine hat'),
  long('Eine lange Einheit pro Woche'),
  hard('Zwei harte Einheiten in Aufbauwochen'),
  threshold('Schwellenarbeit im ersten Block'),
  freshVolume(
    'Ohne eigene Einstellungen hält der Plan mindestens den bisherigen Umfang',
  ),
  thresholdBlock(
    'Jede Aufbauwoche eines Schwellenblocks enthält Schwellenarbeit, auch '
    'wenn die Ercolina-Dosis unter dem kürzesten Programm liegt',
  ),
  doubleDays(
    'Doppeltage, wenn die Hauptzeiten den Wochenumfang nicht tragen und ein '
    'zweites Zeitfenster eingetragen ist',
  ),
  described(
    'Jede Einheit vollständig beschrieben (Ziel, Aufwärmen, Hauptteil, Ausklang)',
  ),
  skiSpecific('Keine Woche nur aus kurzen Läufen'),
  dayAsPlanned(
    'Der Tag zeigt, was der Wochenplan vorsieht (Dauer und Art), außer '
    'Erholungswerte sprechen dagegen',
  ),
  ride('Rad heißt, was es ist: «Rolle» an Tagen ohne Rad draußen'),
  hardSpecific(
    'Harte Einheit ohne Schnee so spezifisch wie möglich: Rollski, Skigang '
    'bergauf, Ercolina, erst dann Laufen',
  ),
  raceTechnique(
    'Rennvorbereitung in der Renntechnik des Ziels: harte Ski-Tage der '
    'letzten acht Wochen, Renntempo und Generalprobe',
  ),
  weekMatchesDays(
    'Die Wochenzeile und die Tage sagen dasselbe: die lange Einheit nicht '
    'über ihrer Obergrenze, weniger harte Einheiten nur mit genanntem Grund',
  ),
  controlTest(
    'Kontrolltest höchstens alle zwei Wochen, auf einem lockeren Tag nach '
    'einem Tag ohne harte oder lange Einheit, auf dem eingestellten Gerät',
  ),
  sessionSheet(
    'Aufgeklappte Einheit: jede Aussage einmal, ein Pulsbereich, ein '
    'Zonensystem, kein Gelände und kein Einlaufen auf Geräten drinnen',
  ),
  zones(
    'Eine normale Woche (keine Test-, Entlastungs-, Taper- oder Rennwoche) '
    'erreicht die Verteilung des Intensitätsmodells: Mitte −3 bis +5 '
    'Punkte, oben −2 bis +3 Punkte',
  ),
  onePlan(
    'Ein Plan: 14-Tage-Plan und Saisonbogen bilden eine Folge, harte Tage '
    'liegen über die Grenze hinweg mindestens drei Tage auseinander',
  ),
  hrvRelease(
    'Der eigene Abstand zwischen harten Tagen ist die Planung; früher nur '
    'heute, wenn die Morgenwerte freigeben (HRV, sonst Ruhepuls, sonst '
    'Check-in), mindestens ein lockerer Tag dazwischen; halten sie zurück, '
    'ist heute locker. Der Tag nennt das Signal',
  ),
  sequence(
    'Nie Ercolina an zwei Tagen hintereinander, solange der Tag eine andere '
    'Sportart hat',
  ),
  alternative(
    'Alternatives Training ersetzt die Sportart, nicht den Reiz: am harten '
    'Tag zuerst eine harte Alternative, am lockeren Tag nur lockere, und '
    'was man wählt, steht genau so im Plan',
  ),
  extraRest(
    'Die Ruhetage der Woche sind das Minimum: Verlangt der Morgen mehr '
    '(Erholungswerte deutlich unter der Basis, der dritte zurückhaltende '
    'Morgen in Folge oder ein erschöpfter Check-in), ist heute Ruhetag und '
    'sagt warum; seine Minuten wandern nicht auf die anderen Tage, und eine '
    'gewählte Sportart gilt',
  ),
  illness(
    'Krank: mit Fieber, Gliederschmerzen oder Beschwerden unterhalb des '
    'Halses kein Training, nur oberhalb des Halses höchstens kurz und '
    'locker; danach Tag 1–2 kurz und locker und keine harte Einheit, bevor '
    'so viele Tage ohne Beschwerden vergangen sind, wie die Krankheit '
    'dauerte; jeder dieser Tage sagt warum, und eine gewählte Sportart '
    'gilt. Ein eingetragenes Rennen oder eine eigene Einheit bleibt und '
    'trägt «Krank – Empfehlung: absagen oder verschieben». «Heute frei» '
    'heißt heute 0 min',
  ),
  period(
    'Ein eingetragener Zeitraum (Urlaub) ist ein Block: jeder Tag sagt, '
    'welcher Tag des Zeitraums er ist; Pause ohne Training; im '
    'Trainingsblock nach drei Belastungstagen ein Erholungstag und harte '
    'Tage mit mindestens zwei lockeren dazwischen; beim Form halten nicht '
    'mehr als die eingetragene Zeit',
  );

  const Promise(this.text);
  final String text;
}

class Broken {
  const Broken(this.promise, this.where, this.detail);
  final Promise promise;
  final String where;
  final String detail;
  @override
  String toString() => '${promise.name} · $where: $detail';
}

/// Ein Tag, wie der Plan ihn zeigt: aus dem 14-Tage-Plan (verschriebene
/// Einheit) oder aus dem Bogen (Composer-Platz).
class _Day {
  const _Day({
    required this.day,
    required this.minutes,
    required this.kind,
    required this.ercolina,
    required this.second,
    required this.running,
    this.snow = false,
    this.slotMinutes = 0,
    this.locked = false,
  });

  /// A locked day (race, side race, fixed workout): it is not one of the
  /// week's prescribed hard sessions.
  final bool locked;
  final CalendarDay day;
  final int minutes;
  final SlotKind? kind;
  final bool ercolina;
  final int second;
  final bool running;
  final bool snow;

  /// Minuten des Platzes (Haupteinheit), wie der Wochenplan ihn legt.
  final int slotMinutes;
}

/// Set to see the engine's trace per day in the log.
bool _trace = false;
set gateTrace(bool on) => _trace = on;

bool _isErc(XcModality? m) => m == XcModality.ercolinaDoublePoling;

/// Prüft alle Zusagen für [athlete] ab [now]; leer heißt: alles gehalten.
List<Broken> checkPromises(
  CoachStore s,
  String athlete, {
  DateTime? now,
  StringBuffer? log,
}) {
  final at = now ?? DateTime.now();
  final today = CalendarDay.ofLocal(at);
  final broken = <Broken>[];
  final arc = s.today.seasonArc(athlete, now: at);
  final plan = s.today.week(athlete, now: at, days: 14);
  final has = s.equipment(athlete, now: at);
  final refs = IntensityReferences.load(s, athlete, now: at);
  log?.writeln(
    'Ercolina-Dosis: ${s.today.ercolinaDoseReport(athlete, now: at)}',
  );
  // Where the equipment comes from: the own switch or the history.
  final explicit = s.equipmentSettings(athlete).explicit;
  final sessions = s.equipmentSessions(athlete, now: at);
  for (final e in Equipment.values) {
    log?.writeln(
      'Gerät ${e.label}: ${has.contains(e) ? 'da' : 'nicht da'} – '
      '${explicit[e] == null ? 'aus der Historie' : 'eigene Einstellung ${explicit[e]! ? 'an' : 'aus'}'}, '
      'an ${sessions[e] ?? 0} von ${Equipment.evidenceDays} Tagen genutzt',
    );
  }
  final own = s.ownWeeklyMinutes(athlete);
  final availability = s.goals.availabilityOf(athlete);
  final secondWindow =
      availability?.days.any((d) => !d.restDay && d.secondMinutes > 0) ?? false;

  final ercolinaDose = s.today.ercolinaDoseMinutes(athlete, now: at);
  final bikeMaxes = [
    for (final r in s.rules.rulesOf(athlete).rules)
      if (r.enabled &&
          r.kind == PersonalRuleKind.maxDuration &&
          (r.sport == RuleSportScope.cycling || r.sport == RuleSportScope.all))
        ?r.minutes,
  ];
  final int? bikeMax = bikeMaxes.isEmpty
      ? null
      : bikeMaxes.reduce((a, b) => a < b ? a : b);
  // XC-RENNTECHNIK-1: the race technique of the goal.
  final goal = s.today.of(athlete, now: at).state.goal;
  final raceClassic = DailyDecisionEngine.isClassicTechnique(goal?.modality);
  final raceDate = goal?.raceDate;
  final raceDay = raceDate == null
      ? null
      : CalendarDay(raceDate.year, raceDate.month, raceDate.day);
  // XC-GENERALPROBE-1: the long session of the rehearsal week.
  final rehearsalWeek = s.today.rehearsalWeekOf(athlete, raceDay);
  final probes = [
    for (final d in plan)
      if (d.special?.startsWith('Generalprobe') ?? false) d.day,
  ];
  if (probes.length > 1 || probes.any((d) => d.weekStart != rehearsalWeek)) {
    broken.add(
      Broken(
        Promise.raceTechnique,
        'Generalprobe',
        '${probes.join(', ')}, Woche ${rehearsalWeek?.key}',
      ),
    );
  }
  // Der sichtbare 14-Tage-Plan, Tag für Tag.
  final planned = <CalendarDay, _Day>{};
  final ercolinaFocusSeen = <String>{};
  // XC-SPEZ-1: ski-specific minutes per week (snow, Rollski, Ercolina,
  // Skigang imitation) over all planned minutes.
  final specific = <CalendarDay, (int, int)>{};
  for (final d in plan) {
    if (d.day.isBefore(today)) continue;
    final p = d.prescription;
    log?.writeln(
      'Plan ${d.day.key}: Platz ${d.slot?.kind.name} ${d.slot?.minutes} '
      '${d.slot?.sport?.name} → ${p?.modality.name} ${d.mainMinutes} min '
      '«${d.title}»'
      '${d.second?.prescription == null ? '' : ' + Zweiteinheit ${d.second!.prescription!.modality.name} ${d.secondMinutes} min «${d.second!.prescription!.title}»'}'
      '${d.slot?.locked ?? false ? ' [fest]' : ''} '
      '[${s.today.dayDiagnostics(athlete, d.day, now: at)}] '
      '${d.decision?.coachingReason ?? ''} '
      '${const bool.fromEnvironment('XC_GATE_TRACE') || _trace ? d.decision?.backwardTrace : ''}',
    );
    planned[d.day] = _Day(
      day: d.day,
      minutes: d.doneMinutes ?? d.minutes,
      kind: d.slot?.kind,
      ercolina: _isErc(p?.modality) || _isErc(d.second?.prescription?.modality),
      second: d.secondMinutes,
      running: p?.modality == XcModality.running,
      snow: p != null && ModalityDoseModel.isSnow(p.modality),
      slotMinutes: d.slot?.minutes ?? 0,
      locked: d.slot?.locked ?? false,
    );
    // XC-GATE-3: the day fits its time window; a programme directly after
    // the main session shares it when the day has no second window.
    if (d.doneMinutes == null &&
        !(d.slot?.locked ?? false) &&
        s.spanOn(athlete, d.day) == null) {
      final def = availability?.weekday(
        DateTime(d.day.year, d.day.month, d.day.day).weekday,
      );
      final window = def == null || def.restDay
          ? null
          : def.minutes + (def.hasSecond ? def.secondMinutes : 0);
      if (window != null && window > 0 && d.minutes > window) {
        broken.add(
          Broken(
            Promise.rules,
            'Tag ${d.day.key}',
            '${d.minutes} min geplant, das Zeitfenster hat $window min',
          ),
        );
      }
    }
    // XC-GATE-3: a personal «höchstens» rule for cycling holds on every
    // planned ride (Jan, Build 67: «Radfahren max 1,5 h wird nicht
    // genommen»).
    if (d.doneMinutes == null && !(d.slot?.locked ?? false)) {
      for (final (m, minutes) in [
        (p?.modality, d.mainMinutes),
        (d.second?.prescription?.modality, d.secondMinutes),
      ]) {
        if (m == XcModality.cycling && bikeMax != null && minutes > bikeMax) {
          broken.add(
            Broken(
              Promise.rules,
              'Tag ${d.day.key}',
              'Rad $minutes min über deiner Regel «höchstens $bikeMax min»',
            ),
          );
        }
      }
    }
    // XC-ROLLE-1 (Jan, 30.11.2026: «immer Rad im Trainingsplan, aber das
    // ist ja eigentlich Rad-Rolle»): a day without Rad draußen rides on the
    // trainer and says so; a day with Rad draußen says «Rad».
    if (d.doneMinutes == null && d.fixed == null) {
      final def = availability?.weekday(
        DateTime(d.day.year, d.day.month, d.day.day).weekday,
      );
      for (final w in [d.prescription, d.second?.prescription]) {
        if (w?.modality != XcModality.cycling) continue;
        final rolle = w!.title.startsWith('Rolle ');
        final indoors = CanonicalTodayService.ridesIndoors(
          d.day,
          def?.modalities ?? const {},
        );
        if (indoors != rolle) {
          broken.add(
            Broken(
              Promise.ride,
              'Tag ${d.day.key}',
              '«${w.title}», ${indoors ? 'Rolle (Winter oder nur Rolle)' : 'Rad draußen'}',
            ),
          );
        }
      }
    }
    // XC-ROLLE-2: the week planned Rollski there – the day is skied on
    // roller skis, not turned into a ride (Ercolina made the day «indoor»).
    // A field test runs where it measures (snow in the race technique).
    if (d.doneMinutes == null &&
        d.slot?.sport == SlotSport.rollerSki &&
        d.decision?.actionType != CoachingActionType.diagnosticSession &&
        !(d.prescription?.modality.isRollerSkiing ?? true)) {
      broken.add(
        Broken(
          Promise.ride,
          'Tag ${d.day.key}',
          'Rollski-Platz wird «${d.prescription!.title}»',
        ),
      );
    }
    // XC-ROLLE-2: a weekday that names a Rollski technique gets only that
    // one (unless the date has its own exception).
    if (d.doneMinutes == null && s.spanOn(athlete, d.day) == null) {
      final def = availability?.weekday(
        DateTime(d.day.year, d.day.month, d.day.day).weekday,
      );
      final skate =
          def?.modalities.contains(TrainingModality.rollerSkiSkating) ?? false;
      final classic =
          def?.modalities.contains(TrainingModality.rollerSkiClassic) ?? false;
      if (skate != classic) {
        for (final w in [d.prescription, d.second?.prescription]) {
          final m = w?.modality;
          final wrong = skate
              ? m == XcModality.rollerSkiClassic ||
                    m == XcModality.rollerSkiDoublePoling
              : m == XcModality.rollerSkiSkating;
          if (wrong) {
            broken.add(
              Broken(
                Promise.ride,
                'Tag ${d.day.key}',
                '«${w!.title}», der Tag nennt nur '
                    '${skate ? 'Rollski Skating' : 'Rollski klassisch'}',
              ),
            );
          }
        }
      }
    }
    if (d.doneMinutes == null) {
      final week = d.day.weekStart;
      var (spec, total) = specific[week] ?? (0, 0);
      for (final (w, m) in [
        (p, d.mainMinutes),
        (d.second?.prescription, d.secondMinutes),
      ]) {
        if (w == null) continue;
        total += m;
        if (ModalityDoseModel.isSnow(w.modality) ||
            w.modality.isRollerSkiing ||
            _isErc(w.modality) ||
            DailyDecisionEngine.isImitation(w)) {
          spec += m;
        }
      }
      specific[week] = (spec, total);
    }
    // XC-RENNTECHNIK-1: race pace always, and every hard ski day of the
    // last eight weeks, in the race technique – where the day allows it.
    if (raceClassic != null &&
        raceDay != null &&
        p != null &&
        d.doneMinutes == null &&
        d.fixed == null &&
        s.spanOn(athlete, d.day) == null) {
      final technique = DailyDecisionEngine.isClassicTechnique(p.modality);
      final toRace = d.day.daysUntil(raceDay);
      final racePace = p.id.startsWith('fam_racepace_');
      final hardInWindow =
          (d.slot?.kind.isHard ?? false) &&
          toRace > 0 &&
          toRace <= CanonicalTodayService.racePaceDays;
      final def = availability?.weekday(
        DateTime(d.day.year, d.day.month, d.day.day).weekday,
      );
      final match = ModalityDoseModel.isSnow(p.modality)
          ? (raceClassic
                ? TrainingModality.skiClassic
                : TrainingModality.skiSkating)
          : (raceClassic
                ? TrainingModality.rollerSkiClassic
                : TrainingModality.rollerSkiSkating);
      final possible = def == null || def.modalities.contains(match);
      if (technique != null &&
          technique != raceClassic &&
          (racePace || (hardInWindow && possible))) {
        broken.add(
          Broken(
            Promise.raceTechnique,
            'Tag ${d.day.key}',
            '«${p.title}», das Rennen ist '
                '${raceClassic ? 'klassisch' : 'Skating'}',
          ),
        );
      }
    }
    if (d.day.weekStart == rehearsalWeek &&
        d.slot?.kind == SlotKind.long &&
        d.doneMinutes == null &&
        d.fixed == null &&
        !(d.special?.startsWith('Generalprobe') ?? false)) {
      broken.add(
        Broken(
          Promise.raceTechnique,
          'Tag ${d.day.key}',
          'lange Einheit der Generalprobe-Woche ohne Generalprobe '
              '(«${d.title}»)',
        ),
      );
    }
    // XC-SPEZ-1: a hard session on foot is imitation (Skigang with poles
    // uphill), not a plain run – unless the athlete set the day himself.
    if (d.doneMinutes == null &&
        d.fixed == null &&
        !(d.slot?.locked ?? false) &&
        s.spanOn(athlete, d.day) == null &&
        (d.slot?.kind.isHard ?? false) &&
        p != null &&
        p.modality == XcModality.running &&
        !DailyDecisionEngine.isImitation(p)) {
      broken.add(
        Broken(
          Promise.hardSpecific,
          'Tag ${d.day.key}',
          '«${p.title}» statt Skigang bergauf',
        ),
      );
    }
    // XC-ERCOLINA-5: the easy Ercolina session rotates its focus – within
    // a calendar week no focus twice (Mac-Gate Build 70: every Ercolina
    // session was «Doppelstock locker»).
    for (final w in [p, d.second?.prescription]) {
      if (w == null || !w.isFreeErcolinaEasy) continue;
      final key = '${d.day.weekStart.key} ${w.id.split('_').last}';
      if (!ercolinaFocusSeen.add(key)) {
        broken.add(
          Broken(
            Promise.ercolina,
            'Tag ${d.day.key}',
            '«${w.title}» schon einmal in dieser Woche',
          ),
        );
      }
    }
    // XC-ERCOLINA-4: one Ercolina session a day – the second session of a
    // day is never the same device as its main session.
    if (_isErc(p?.modality) && _isErc(d.second?.prescription?.modality)) {
      broken.add(
        Broken(
          Promise.ercolina,
          'Tag ${d.day.key}',
          'zweimal Ercolina an einem Tag (${d.mainMinutes} + '
              '${d.secondMinutes} min)',
        ),
      );
    }
    // XC-ERCOLINA-3: no Ercolina session over the dose the plan shows.
    if (d.doneMinutes == null && !(d.slot?.locked ?? false)) {
      for (final (m, minutes) in [
        (p?.modality, d.mainMinutes),
        (d.second?.prescription?.modality, d.secondMinutes),
      ]) {
        // XC-FOLGE-1: the dose is the whole session, intervals included.
        if (_isErc(m) && minutes > ercolinaDose) {
          broken.add(
            Broken(
              Promise.ercolina,
              'Tag ${d.day.key}',
              'Ercolina $minutes min über der Dosis von $ercolinaDose min',
            ),
          );
        }
      }
    }
    // Der Tag zeigt, was die Woche plant: nicht 15 min kürzer, keine harte
    // Einheit als Technik, kein Trainingstag als Ruhetag. Erlaubt ist das
    // nur mit Erholungswerten (Readiness), die der Tag nennt.
    final slot = d.slot;
    if (slot != null &&
        !slot.locked &&
        slot.minutes > 0 &&
        d.doneMinutes == null &&
        !(d.objectiveRecovery?.signals.any(
              (x) => x.level != RecoverySignalLevel.normal,
            ) ??
            false) &&
        // Tests have a fixed protocol (Feldstufentest 90 min).
        !(d.prescription?.isAssessmentWorkout ?? false) &&
        !d.isRace) {
      final shown = d.mainMinutes;
      final hardShown = d.isIntense;
      // The dose of the sport (history) limits the unit: a protective rule
      // the day names, switchable via the Steigerungsgrenze.
      final doseText = p == null
          ? null
          : d.decision?.backwardTrace['dose_${p.modality.key}'];
      final dose = int.tryParse(doseText?.split(' ').first ?? '');
      final byDose = dose != null && shown >= dose - 15;
      if (shown < slot.minutes - 15 && !byDose) {
        broken.add(
          Broken(
            Promise.dayAsPlanned,
            d.day.key,
            '${slot.kind.name} ${slot.minutes} min geplant, '
            '${shown == 0 ? 'Ruhetag' : '«${d.title}» $shown min'} gezeigt',
          ),
        );
      } else if (slot.kind.isHard && !hardShown) {
        broken.add(
          Broken(
            Promise.dayAsPlanned,
            d.day.key,
            '${slot.kind.name} geplant, «${d.title}» gezeigt',
          ),
        );
      } else if (slot.kind == SlotKind.threshold &&
          p != null &&
          !p.intendedStimuli.any(
            (x) =>
                x == StimulusType.threshold ||
                // E2 Kraftausdauer (EB, 108 % FTP) is the composer's shortest
                // threshold programme on the Ercolina.
                x == StimulusType.doublePolingPower,
          )) {
        // XC-SCHWELLE-2: a threshold day shows threshold work, also when
        // the dose is shorter than every device programme.
        broken.add(
          Broken(
            Promise.thresholdBlock,
            d.day.key,
            'Schwelle geplant, «${d.title}» '
            '(${p.intendedStimuli.map((x) => x.name).join('+')}) gezeigt',
          ),
        );
      }
    }
    // XC-EINHEIT-1 (Jan, Build 76: «das ist ja 90 % Müll»): die
    // aufgeklappte Einheit, wie sie auf dem Bildschirm steht.
    if (d.doneMinutes == null && d.mainMinutes > 0) {
      final pd = PlanDay.fromCoachDay(d, today, refs);
      final sheet = SessionSheet.ofDay(pd);
      for (final problem in sessionSheetProblems(sheet, pd)) {
        broken.add(
          Broken(Promise.sessionSheet, d.day.key, '${d.title}: $problem'),
        );
      }
      if (const bool.fromEnvironment('XC_SHEET_PRINT')) {
        log?.writeln('--- ${d.day.key} ${pd.title} [${pd.modality}]');
        for (final p in sheet.paragraphs) {
          log?.writeln('  $p');
        }
      }
    }
    // Jede Einheit vollständig beschrieben.
    if (d.doneMinutes == null && d.mainMinutes > 0) {
      final w = describeCoachDay(d);
      final gap = _gap(w);
      if (gap != null) {
        broken.add(Broken(Promise.described, d.day.key, '${d.title}: $gap'));
      }
    }
    if (d.second?.prescription case final p2? when d.doneMinutes == null) {
      final gap = _gap(describePrescription(p2));
      if (gap != null) {
        broken.add(
          Broken(
            Promise.described,
            d.day.key,
            'Zweiteinheit ${p2.title}: $gap',
          ),
        );
      }
    }
  }

  // XC-KONTROLLE-1: the measuring day with its neighbours in the visible
  // plan.
  final controlSetup = s.controlTestSetup(athlete);
  CalendarDay? lastControl;
  final visible = [
    for (final d in plan)
      if (!d.day.isBefore(today)) d,
  ];
  for (var i = 0; i < visible.length; i++) {
    final d = visible[i];
    final p = d.prescription;
    final prev = i == 0 ? null : visible[i - 1];
    bool heavy(CoachDay? x) =>
        x != null &&
        (x.isIntense ||
            x.slot?.kind == SlotKind.long ||
            x.slot?.kind.isHard == true);
    if (ControlTest.isControlTest(p)) {
      final where = 'Tag ${d.day.key}';
      if (!controlSetup.enabled ||
          p!.modality != controlSetup.device.modality) {
        broken.add(
          Broken(Promise.controlTest, where, 'Gerät oder Schalter missachtet'),
        );
      }
      if (heavy(prev) || d.slot?.kind != SlotKind.easy) {
        broken.add(
          Broken(
            Promise.controlTest,
            where,
            'Vortag ${prev?.title} oder Platz ${d.slot?.kind.name}',
          ),
        );
      }
      if (lastControl != null &&
          lastControl.daysUntil(d.day) < ControlTest.intervalDays) {
        broken.add(
          Broken(Promise.controlTest, where, 'zweiter Test nach $lastControl'),
        );
      }
      lastControl = d.day;
    }
  }
  // XC-FOLGE-1: no Ercolina day right after an Ercolina day (main or second
  // session), unless it is the week's only Ercolina on a day with nothing
  // else (Jan, 1.12.2026).
  for (final d in plan) {
    if (d.day.isBefore(today) || d.doneMinutes != null) continue;
    if (d.slot?.locked ?? false) continue;
    final prev = plan.where((x) => x.day == d.day.addDays(-1)).firstOrNull;
    bool erc(CoachDay x) =>
        (_isErc(x.prescription?.modality) && x.mainMinutes > 0) ||
        (_isErc(x.second?.prescription?.modality) && x.secondMinutes > 0);
    if (prev == null || !erc(prev) || !erc(d)) continue;
    // Allowed where the day can hold nothing else (only the Ercolina, or
    // snow without the time for a ski session).
    final other = s.today.slotSportsOn(athlete, d.day, now: at)
      ..remove(SlotSport.ercolina);
    if (other.isEmpty ||
        (other.length == 1 &&
            other.contains(SlotSport.snow) &&
            d.mainMinutes < s.today.snowMinimumOf(athlete))) {
      continue;
    }
    broken.add(
      Broken(
        Promise.sequence,
        'Tag ${d.day.key}',
        'Ercolina am Vortag und heute (${prev.title} → ${d.title})',
      ),
    );
  }
  // XC-ZONEN-1: the planned intensity distribution per calendar week.
  final zoneWeeks = <CalendarDay, List<CoachDay>>{};
  for (final d in visible) {
    zoneWeeks.putIfAbsent(d.day.weekStart, () => []).add(d);
  }
  final model = s.today.intensityModel(athlete, now: at);
  for (final e in zoneWeeks.entries) {
    final z = ZoneMinutes.ofDays(e.value);
    final t = model.targetOn(e.key);
    log?.writeln(
      // Days of the visible plan only: the week at its end shows fewer.
      'Zonen geplant Woche ${e.key.key} (${e.value.length} '
      '${e.value.length == 1 ? 'Tag' : 'Tage'} im Plan): '
      '${z.label} (unter LT1 ${z.low} · zwischen ${z.mid} · über LT2 '
      '${z.high} min), Richtwert ${100 - t.mid - t.high}/${t.mid}/${t.high} %',
    );
    // XC-MODELL-2 (coordinator, 30.11.2026): a normal full week reaches the
    // model's target – otherwise the proposal is a promise the plan does
    // not keep. Deload, taper, rehearsal and race weeks have their own mix.
    final w = arc.weeks.where((x) => x.monday == e.key).firstOrNull;
    final normal =
        w != null &&
        e.value.length == 7 &&
        !e.key.isBefore(today) &&
        !w.prescription.deload &&
        !w.prescription.taper &&
        !w.prescription.rehearsal &&
        w.prescription.hard.isNotEmpty &&
        // A week with a field step test (6 × 4 min to the end) measures the
        // thresholds: the test takes a hard day, and the long session after
        // it stays easy. Its mix follows the test, not the model (gate on
        // real data, 6.12.2026: the test moved from 4.12. to 12.12.).
        !e.value.any((d) => d.prescription?.isAssessmentWorkout ?? false) &&
        // Fewer hard sessions with a named reason (Abstand, Zeit …): the
        // week line explains the mix.
        w.hard?.reason == null &&
        e.value.every(
          (d) =>
              d.doneMinutes == null &&
              (d.special == null || (d.specialMinutes ?? 0) == 0),
        );
    // XC-URLAUB-1: a week with an entered period has the mix the athlete
    // chose for that time.
    final hasPeriod = e.value.any((d) => s.spanOn(athlete, d.day) != null);
    if (normal && !hasPeriod && z.total > 0) {
      final (_, mid, high) = z.percent;
      // The share above LT2 comes as a VO₂max day in some weeks only
      // (XC-MODELL-2, alternating): the floor holds in weeks that have one.
      // A week whose VO₂max day turned into a threshold before the long
      // session (XC-TEMPO-4, pyramidal) has none: it carries its share in
      // the middle (real gate 14.12.2026, 83/17/0).
      final vo2 =
          w.prescription.hard.contains(SlotKind.vo2max) &&
          e.value.any((d) => d.slot?.kind == SlotKind.vo2max);
      if (mid < t.mid - 3 ||
          mid > t.mid + 5 ||
          (vo2 && high < t.high - 2) ||
          high > t.high + 3) {
        broken.add(
          Broken(
            Promise.zones,
            'Woche ${e.key.key}',
            'geplant ${z.label}, Richtwert '
                '${100 - t.mid - t.high}/${t.mid}/${t.high} %',
          ),
        );
      }
    }
  }

  // Nie drei Ruhetage am Stück im sichtbaren Plan.
  // Rest days the availability forces (no time, no sport) are named in
  // the week's quality with a lever; those count as told, not broken.
  final toldRest = {
    for (final w in arc.weeks)
      if (w.quality.violations.any(
            (v) => v.byAvailability && v.rule == 'ruhetage-am-stueck',
          ) &&
          w.quality.lever != null)
        w.monday,
  };
  var run = 0;
  for (final d
      in planned.values.toList()..sort((a, b) => a.day.compareTo(b.day))) {
    // XC-URLAUB-1: a pause the athlete entered is no rest run of the plan.
    if (s.spanOn(athlete, d.day)?.kind == SpanKind.pause) {
      run = 0;
      continue;
    }
    // XC-RUHE-2: a rest day the morning asked for is not planned rest;
    // XC-KRANK-1: neither is a day of illness.
    if (plan
        .where((x) => x.day == d.day)
        .any(
          (x) =>
              x.reason.startsWith(RestNeed.prefix) ||
              IllnessReturn.isIllnessReason(x.reason),
        )) {
      continue;
    }
    run = d.minutes == 0 ? run + 1 : 0;
    if (run >= 3 && !toldRest.contains(d.day.weekStart)) {
      broken.add(
        Broken(Promise.restRun, d.day.key, 'dritter Ruhetag am Stück'),
      );
    }
  }

  for (final e in specific.entries) {
    final (spec, total) = e.value;
    if (total == 0) continue;
    log?.writeln(
      'Skispezifisch Woche ${e.key.key}: $spec von $total min '
      '(${(100 * spec / total).round()} %)',
    );
  }

  var firstBlockThreshold = false;
  // XC-PLAN-3 (Jan, 30.11.2026: «was soll das????» zu zwei Planwegen): die
  // Tage des Plans und die Wochen des Bogens danach sind eine Folge; ihre
  // harten Tage halten den Abstand auch über die Grenze.
  final hardDays = <CalendarDay>[
    for (final d in planned.values)
      if ((d.kind?.isHard ?? false) && !d.locked && d.minutes > 0) d.day,
    for (final w in arc.weeks)
      for (final x in w.slots)
        if (!planned.containsKey(x.day) && x.kind.isHard && !x.locked) x.day,
  ]..sort();
  final readiness = s.today.readinessOn(
    athlete,
    today,
    s.today.of(athlete, now: at).state,
  );
  bool releasedOn(CalendarDay d) =>
      d == today &&
      readiness.ready &&
      (plan
              .where((x) => x.day == today)
              .firstOrNull
              ?.reason
              .startsWith(WeekComposer.releasedPrefix) ??
          false);
  for (var k = 1; k < hardDays.length; k++) {
    final gap = hardDays[k - 1].daysUntil(hardDays[k]);
    // XC-HRV-1: today, released by the morning, one easy day is enough.
    if (gap < 3 && !(gap == 2 && releasedOn(hardDays[k]))) {
      broken.add(
        Broken(
          Promise.onePlan,
          hardDays[k].key,
          'harter Tag $gap Tage nach ${hardDays[k - 1].key}',
        ),
      );
    }
  }
  // XC-ERHOLUNG-3 (Jan, 30.11.2026: «ist eine fixe Tage Regel gut? sollten
  // wir nicht auf die Erholungsdaten schauen?»): the athlete's own longer
  // spacing holds in the plan; only today, released by last night's data,
  // may come earlier, and the day says so.
  final spacing =
      s.today.responseProfile(athlete, now: at).intenseNeedsThirdEasyDay
      ? 4
      : 3;
  final releasedToday = readiness.ready;
  final state = s.today.of(athlete, now: at).state;
  final withReal = <CalendarDay>{
    for (final d in s.today.realIntenseDays(athlete, state, today, at).keys)
      if (d.isBefore(today)) d,
    ...hardDays,
  }.toList()..sort();
  final todayPlan = plan.where((d) => d.day == today).firstOrNull;
  for (var k = 1; k < withReal.length; k++) {
    final gap = withReal[k - 1].daysUntil(withReal[k]);
    if (gap >= spacing) continue;
    final ok = gap >= 2 && releasedOn(withReal[k]);
    if (!ok) {
      broken.add(
        Broken(
          Promise.hrvRelease,
          withReal[k].key,
          'harter Tag $gap Tage nach ${withReal[k - 1].key}, eigener Abstand '
          '$spacing${withReal[k] == today ? ', Freigabe ${releasedToday ? 'ja, aber ohne Satz' : 'nein'}' : ''}',
        ),
      );
    }
  }
  // XC-HRV-1: a morning that holds keeps today easy and says why.
  if (readiness.hold &&
      todayPlan != null &&
      todayPlan.doneMinutes == null &&
      todayPlan.minutes > 0 &&
      todayPlan.decision?.actionType ==
          CoachingActionType.prescribedWorkout &&
      !(todayPlan.slot?.locked ?? false)) {
    if (todayPlan.isIntense) {
      broken.add(
        Broken(
          Promise.hrvRelease,
          today.key,
          'hart, obwohl ${readiness.sourceLabel} zurückhält',
        ),
      );
    } else if (!todayPlan.reason.startsWith('Heute locker')) {
      broken.add(
        Broken(
          Promise.hrvRelease,
          today.key,
          'zurückgehalten ohne Satz (${readiness.sourceLabel})',
        ),
      );
    }
  }
  log?.writeln(
    'Morgen $athlete ${today.key}: Signal ${readiness.sourceLabel}, '
    '${readiness.ready ? 'frei' : readiness.hold ? 'zurückgehalten' : 'geplanter Abstand'}',
  );
  // XC-RUHE-2 (Jan, 7.12.2026: «das ist ja nur der Pflicht-Pausentag, aber
  // wenn ich mehr brauche, musst du mehr einplanen»).
  final need = s.today.restNeedToday(athlete, now: at);
  final chosen = s.chosenModality(athlete, today) != null;
  for (final d in plan) {
    if (!d.reason.startsWith(RestNeed.prefix)) continue;
    if (d.day != today || need == null || chosen) {
      broken.add(
        Broken(
          Promise.extraRest,
          d.day.key,
          'zusätzlicher Ruhetag ohne Bedarf am Morgen'
          '${chosen ? ' (Sportart gewählt)' : ''}',
        ),
      );
    } else if (d.minutes > 0 || d.prescription != null) {
      broken.add(
        Broken(Promise.extraRest, d.day.key, 'zusätzlicher Ruhetag trainiert'),
      );
    }
  }
  if (need != null &&
      !chosen &&
      todayPlan != null &&
      todayPlan.doneMinutes == null &&
      !(todayPlan.slot?.locked ?? false) &&
      todayPlan.special != 'Wettkampf' &&
      !todayPlan.reason.startsWith(RestNeed.prefix)) {
    broken.add(
      Broken(
        Promise.extraRest,
        today.key,
        'Morgen verlangt Ruhe (${need.cause.name}), Plan zeigt '
        '${todayPlan.minutes} min «${todayPlan.reason}»',
      ),
    );
  }
  if (need != null) {
    // The week without the extra rest day: its minutes are not moved.
    final week = arc.weeks
        .where((w) => w.monday == today.weekStart)
        .firstOrNull;
    if (week != null) {
      final shown = plan
          .where((d) => d.day.weekStart == today.weekStart && d.day != today)
          .fold<int>(0, (a, d) => a + (d.doneMinutes ?? d.minutes));
      log?.writeln(
        'Zusätzlicher Ruhetag ${today.key}: ${need.cause.name}; übrige '
        'Woche $shown min, Wochenziel ${week.prescription.minutes} min',
      );
    }
  }
  log?.writeln(
    'Ruhebedarf $athlete ${today.key}: ${need == null ? 'keiner' : need.cause.name}',
  );
  // XC-KRANK-1 (Jan, 11.12.2026: «wenn ich krank auswähle dann muss mein
  // training danach ja auch angepasst werden»).
  for (final d in plan) {
    if (d.day.isBefore(today) || d.doneMinutes != null) continue;
    if (s.chosenModality(athlete, d.day) != null) continue;
    final ill = s.today.illnessOn(athlete, d.day, now: at);
    if (ill == null) continue;
    // XC-KRANK-1: an entered race or own session stays (the athlete
    // decides) and carries the advice when the illness hits it.
    final entered =
        s.goals
            .goalsOf(athlete)
            .any((g) => g.kind == GoalKind.race && g.day == d.day) ||
        d.fixed != null;
    if (entered) {
      final hit =
          d.isRace ||
          d.isIntense ||
          ill.stage == IllnessStage.sickSystemic ||
          (ill.stage == IllnessStage.sickAboveNeck &&
              d.minutes > IllnessReturn.aboveNeckMaxMinutes);
      final marked = illnessAppointments(s, athlete, d.day, now: at);
      log?.writeln(
        'Krankheit ${d.day.key}: Termin ${d.title}, ${ill.stage.name}, '
        '${marked.isEmpty ? 'nicht markiert' : 'markiert'}',
      );
      if (hit && marked.isEmpty) {
        broken.add(
          Broken(
            Promise.illness,
            d.day.key,
            'Termin «${d.title}» ohne «${IllnessReturn.appointmentTitle}»',
          ),
        );
      }
      continue;
    }
    log?.writeln(
      'Krankheit ${d.day.key}: ${ill.stage.name}, höchstens '
      '${ill.maxMinutes} min, Plan ${d.minutes} min '
      '${d.isIntense ? 'hart' : 'locker'}',
    );
    if (d.isIntense) {
      broken.add(
        Broken(Promise.illness, d.day.key, 'harte Einheit (${ill.stage.name})'),
      );
    }
    if (ill.rest && (d.minutes > 0 || d.prescription != null)) {
      broken.add(
        Broken(
          Promise.illness,
          d.day.key,
          '${d.minutes} min, obwohl kein Training (${ill.stage.name})',
        ),
      );
    } else if (d.minutes > ill.maxMinutes) {
      broken.add(
        Broken(
          Promise.illness,
          d.day.key,
          '${d.minutes} min über ${ill.maxMinutes} min (${ill.stage.name})',
        ),
      );
    }
    // A rest day (also a fixed one of the week) needs no illness sentence.
    if ((d.minutes > 0 || d.prescription != null) &&
        !IllnessReturn.isIllnessReason(d.reason)) {
      broken.add(
        Broken(Promise.illness, d.day.key, 'ohne Satz: «${d.reason}»'),
      );
    }
  }
  if (s.spans(athlete).any((x) => x.id == 'frei-${today.key}') &&
      todayPlan != null &&
      todayPlan.doneMinutes == null &&
      s.chosenModality(athlete, today) == null &&
      (todayPlan.minutes > 0 || todayPlan.prescription != null)) {
    broken.add(
      Broken(
        Promise.illness,
        today.key,
        'Heute frei, Plan zeigt ${todayPlan.minutes} min',
      ),
    );
  }
  // XC-TEMPO-5 (Jan, 30.11.2026: «am 6.12. 10 min einlaufen 160 min
  // hauptteil 10 min auslaufen»): in einer normalen Woche trägt die lange
  // Einheit ihren Tempoteil, wenn kein harter Tag daneben liegt.
  final weekOf = {for (final w in arc.weeks) w.monday: w.prescription};
  for (var i = 0; i < plan.length; i++) {
    final d = plan[i];
    final p = d.prescription;
    final slot = d.slot;
    final w = weekOf[d.day.weekStart];
    if (d.day.isBefore(today) ||
        d.doneMinutes != null ||
        p == null ||
        slot == null ||
        slot.kind != SlotKind.long ||
        slot.locked ||
        w == null ||
        w.deload ||
        w.taper ||
        w.rehearsal ||
        w.hard.isEmpty ||
        !p.modality.isSkiing ||
        p.modality.isErcolina ||
        p.totalDurationMinutes < 90 ||
        s.spanOn(athlete, d.day) != null) {
      continue;
    }
    bool hardOn(int k) =>
        k >= 0 && k < plan.length && (plan[k].slot?.kind.isHard ?? false);
    if (hardOn(i - 1) || hardOn(i + 1)) continue;
    if (!p.hasLongTempo) {
      broken.add(
        Broken(
          Promise.zones,
          d.day.key,
          'lange Einheit «${d.title}» ohne Tempoteil',
        ),
      );
    }
  }
  final firstBlock = arc.blocks.firstOrNull;
  // XC-GATE-4 (Build 102, 01.12.2026): on a fresh install (no saved week,
  // no own volume) the Soll fell to the Ist of 2,7 h and every week shrank
  // from 345–435 to 150 min; the gate stayed green. Without own settings
  // the build weeks hold at least nine tenths of the last four weeks.
  if (own == null && availability == null) {
    final chronic = s.today.volumeStatus(athlete, now: at).chronicWeeklyMinutes;
    final builds = [
      for (final w in arc.weeks)
        if (!w.monday.isBefore(today) &&
            !w.prescription.deload &&
            !w.prescription.taper &&
            !w.prescription.rehearsal &&
            !List.generate(
              7,
              (i) => w.monday.addDays(i),
            ).any((d) => s.spanOn(athlete, d) != null))
          w,
    ].take(4);
    for (final w in builds) {
      if (w.plannedMinutes < chronic * .9) {
        broken.add(
          Broken(
            Promise.freshVolume,
            'Woche ${w.monday.key} (${w.prescription.label})',
            '${w.plannedMinutes} min geplant, Schnitt der letzten vier '
                'Wochen $chronic min',
          ),
        );
      }
    }
  }
  for (final w in arc.weeks) {
    if (w.monday.isBefore(today.weekStart)) continue;
    final where = 'Woche ${w.monday.key} (${w.prescription.label})';
    final full = !w.monday.isBefore(today);
    final days = [
      for (var i = 0; i < 7; i++)
        if (planned[w.monday.addDays(i)] case final d?)
          d
        else if (w.slots.where((x) => x.day == w.monday.addDays(i)).firstOrNull
            case final x?)
          _Day(
            day: x.day,
            minutes: x.minutes + x.secondMinutes,
            kind: x.kind,
            ercolina:
                x.sport == SlotSport.ercolina ||
                x.secondSport == SlotSport.ercolina,
            second: x.secondMinutes,
            running: x.sport == SlotSport.running,
            snow: x.sport == SlotSport.snow,
            slotMinutes: x.minutes,
            locked: x.locked,
          ),
    ];
    log?.writeln(
      '$where ${w.minutes}→${w.plannedMinutes} min ${w.focus.name} '
      'hart ${days.where((d) => (d.kind?.isHard ?? false) && !d.locked).length} von '
      '${w.hardCount}${w.hard?.reason == null ? '' : ' (${w.hard!.reason})'} '
      'lang=${w.prescription.longMinutes}'
      '${w.prescription.longMax == null ? '' : ' (höchstens ${w.prescription.longMax})'}: '
      '${days.map((d) => '${d.day.day}.${d.kind?.name ?? 'ohnePlatz'}${d.minutes}${d.ercolina ? 'E' : ''}${d.second > 0 ? '+${d.second}' : ''}').join(' ')}',
    );
    if (firstBlock != null &&
        firstBlock.weeks.contains(w) &&
        days.any((d) => d.kind == SlotKind.threshold)) {
      firstBlockThreshold = true;
    }
    // XC-SCHWELLE-2: every build week of a block «Schwelle entwickeln»
    // holds threshold work, for every athlete and every equipment.
    if (full &&
        // A vacation or training block of the athlete plans its own days.
        !List.generate(
          7,
          (i) => w.monday.addDays(i),
        ).any((d) => s.spanOn(athlete, d) != null) &&
        // XC-KRANK-1: neither does a week of illness or return (no hard
        // day until the body is ready; an entered race is the athlete's).
        !days.any((d) => s.today.illnessOn(athlete, d.day, now: at) != null) &&
        w.focus == BlockFocus.threshold &&
        !w.prescription.deload &&
        !w.prescription.taper &&
        w.hardCount > 0 &&
        !days.any((d) => d.kind == SlotKind.threshold)) {
      broken.add(
        Broken(
          Promise.thresholdBlock,
          where,
          'Schwerpunkt Schwelle, harte Tage: '
          '${days.where((d) => d.kind?.isHard ?? false).map((d) => d.kind!.name).join('+')}',
        ),
      );
    }
    for (final v in w.quality.violations.where((v) => v.byAvailability)) {
      log?.writeln('  Verfügbarkeit: ${v.rule}: ${v.text}');
    }
    log?.writeln('  Hebel: ${w.quality.lever}');
    for (final v in w.quality.plannerFaults) {
      broken.add(Broken(Promise.rules, where, '${v.rule}: ${v.text}'));
    }
    // XC-GATE-2: two very long days in a row – Jan rejected that, the
    // availability does not excuse it (the planner shortens the day beside).
    for (final v in w.quality.violations.where(
      (v) => v.byAvailability && v.rule == 'zwei-lange-am-stueck',
    )) {
      broken.add(Broken(Promise.rules, where, '${v.rule}: ${v.text}'));
    }
    // XC-TAPER-2 (Koordinator, 30.11.2026: Kopf «lang=135», Tag
    // «17.long240»): no later pass may lift the long session above the
    // week's cap.
    final longMax = w.prescription.longMax;
    for (final d in days) {
      if (longMax == null || d.kind != SlotKind.long) continue;
      if (d.slotMinutes > longMax) {
        broken.add(
          Broken(
            Promise.weekMatchesDays,
            '$where, ${d.day.key}',
            'lange Einheit ${d.slotMinutes} min, Woche höchstens $longMax',
          ),
        );
      }
    }
    // XC-URLAUB-1: a week with an entered period follows the period (its
    // own promise below); the week-level counts do not apply.
    // XC-KRANK-1: so is a week with days of illness or return, and the
    // week after a longer illness (it makes nothing up).
    final periodWeek = days.any((d) => s.spanOn(athlete, d.day) != null);
    final illnessWeek =
        days.any((d) => s.today.illnessOn(athlete, d.day, now: at) != null) ||
        IllnessReturn.longerBefore(
              w.monday,
              s.illnesses(athlete),
              today: today,
            ) !=
            null;
    // Fewer hard sessions than the week prescribes only with the planner's
    // reason (Abstand, Zeit, Häufigkeit …), which the week line names.
    if (full && days.length == 7 && !periodWeek && !illnessWeek) {
      final placed = days
          .where((d) => (d.kind?.isHard ?? false) && !d.locked)
          .length;
      // … and never more than it prescribes (coordinator, 30.11.2026:
      // «hart 1 von 0» in the taper week).
      if (placed > w.hardCount) {
        broken.add(
          Broken(
            Promise.weekMatchesDays,
            where,
            '$placed von ${w.hardCount} harten Einheiten',
          ),
        );
      }
      if (placed < w.hardCount && w.hard?.reason == null) {
        broken.add(
          Broken(
            Promise.weekMatchesDays,
            where,
            '$placed von ${w.hardCount} harten Einheiten ohne Grund',
          ),
        );
      }
    }
    if (!full || days.length < 7 || periodWeek) continue;
    final taper = w.focus == BlockFocus.taper;
    final training = days.where((d) => d.minutes > 0).length;
    final minutes = days.fold(0, (a, d) => a + d.minutes);
    // XC-BOGEN-1: a week the plan shows whole counts what its days show
    // (Jan's real week of 30.11.: the arc counted the 120-min threshold
    // slot of a 90-min field test).
    if (w.planned &&
        days.every((d) => planned.containsKey(d.day)) &&
        (w.plannedMinutes - minutes).abs() > 15) {
      broken.add(
        Broken(
          Promise.weekMatchesDays,
          where,
          'Bogen ${w.plannedMinutes} min, Tage $minutes min',
        ),
      );
    }
    // XC-KRANK-1: the counts of a normal week do not apply to an illness
    // week (its days make nothing up).
    if (illnessWeek) continue;
    final byAvailability = w.quality.violations.any((v) => v.byAvailability);
    // Eigener Umfang: die Vorgabe ist er (außer Taper und eingeschalteter
    // Entlastungswoche), und der Plan legt sie (außer die Verfügbarkeit
    // begrenzt, und die Woche sagt es).
    final deload = w.focus == BlockFocus.deload;
    if (own != null && !taper && !deload && w.minutes < own - 15) {
      broken.add(
        Broken(Promise.ownVolume, where, 'Vorgabe ${w.minutes} statt $own min'),
      );
    }
    if (own != null &&
        !taper &&
        !byAvailability &&
        minutes < w.minutes * .85 - 15) {
      broken.add(
        Broken(
          Promise.ownVolume,
          where,
          '$minutes von ${w.minutes} min geplant',
        ),
      );
    }
    // XC-ERCOLINA-3: as often as the athlete uses it (one or two a week;
    // the deload week keeps one).
    // The rehearsal day carries no second session (XC-GENERALPROBE-1).
    final wantedOf = WeekComposer.ercolinaWantedOf(
      s.today.ercolinaPerWeek(athlete, now: at),
      training,
      snowDays: days.where((d) => d.snow && d.minutes > 0).length,
    );
    final ercolinaWanted = wantedOf == 0
        ? 0
        : w.focus == BlockFocus.deload
        ? 1
        : math.max(1, wantedOf - (w.prescription.rehearsal ? 1 : 0));
    // XC-FOLGE-1: never Ercolina on two days in a row, and the hard days
    // keep their sport – as many as non-adjacent easy days allow. The long
    // day counts only when it is an Ercolina day: it carries no second
    // session (WeekQuality «zweiteinheit»), and with other sports in the
    // week (XC-FRISCH-1) it is a ride, a run or snow.
    bool ercolinaAllowed(CalendarDay day) => RegExp(
      r'Plätze [^·]*ercolina',
    ).hasMatch(s.today.dayDiagnostics(athlete, day, now: at));
    var spaced = 0;
    CalendarDay? lastErcolina;
    for (final d in [...days]..sort((a, b) => a.day.compareTo(b.day))) {
      if (d.minutes > 0 &&
          (d.ercolina ||
              !((d.kind?.isHard ?? false) || d.kind == SlotKind.long)) &&
          lastErcolina?.addDays(1) != d.day &&
          ercolinaAllowed(d.day)) {
        spaced++;
        lastErcolina = d.day;
      }
    }
    if (has.contains(Equipment.ercolina) &&
        !taper &&
        training >= WeekComposer.ercolinaMinTrainingDays &&
        days.where((d) => d.ercolina).length <
            math.min(ercolinaWanted, math.max(1, spaced))) {
      final allowed = [
        for (final d in days)
          if (RegExp(
            r'Plätze [^·]*ercolina',
          ).hasMatch(s.today.dayDiagnostics(athlete, d.day)))
            '${d.day.day}.${d.day.month}. (${d.kind?.name})',
      ];
      broken.add(
        Broken(
          Promise.ercolina,
          where,
          '${days.where((d) => d.ercolina).length} von $ercolinaWanted '
          'Ercolina-Einheiten; Ercolina möglich an: '
          '${allowed.isEmpty ? 'keinem Tag' : allowed.join(', ')}',
        ),
      );
    }
    // Die lange Einheit; unter 4 h pro Woche keine eigene (XC-WOCHE-9).
    if (!taper &&
        training >= 3 &&
        w.minutes >= 240 &&
        !days.any((d) => d.kind == SlotKind.long)) {
      broken.add(Broken(Promise.long, where, 'keine lange Einheit'));
    }
    if (const {
          BlockFocus.threshold,
          BlockFocus.base,
          BlockFocus.specific,
        }.contains(w.focus) &&
        training >= 4) {
      // Weniger nur mit einem genannten Grund des Planers (XC-HART-2:
      // Abstand, Häufigkeit, Zeit, Budget).
      // XC-GENERALPROBE-1: the rehearsal is the second stimulus.
      final hard =
          days.where((d) => d.kind?.isHard ?? false).length +
          (w.prescription.rehearsal ? 1 : 0);
      if (hard < 2 && w.hard?.reason == null) {
        broken.add(Broken(Promise.hard, where, '$hard harte Einheit(en)'));
      }
    }
    if (secondWindow &&
        !taper &&
        w.plannedMinutes < w.minutes - 30 &&
        !days.any((d) => d.second > 0)) {
      broken.add(Broken(Promise.doubleDays, where, 'keine Zweiteinheit'));
    }
    final units = days.where((d) => d.minutes > 0).toList();
    if (units.isNotEmpty && units.every((d) => d.running && d.minutes <= 30)) {
      broken.add(Broken(Promise.skiSpecific, where, 'nur kurze Läufe'));
    }
  }
  // XC-URLAUB-1: an entered period is planned as one block.
  final periodHard = <CalendarDay>[];
  for (final d in plan) {
    final sp = s.spanOn(athlete, d.day);
    if (sp == null || d.day.isBefore(today) || d.doneMinutes != null) {
      continue;
    }
    final slot = d.slot;
    final where = '${d.day.key} (${sp.kind.label})';
    if (slot == null ||
        !slot.reason.contains('Tag ${sp.dayIndex(d.day) + 1} von ${sp.days}')) {
      broken.add(
        Broken(Promise.period, where, 'Tag im Zeitraum nicht genannt'),
      );
      continue;
    }
    if (!slot.locked) continue; // a race or own session wins
    switch (sp.kind) {
      case SpanKind.pause:
        if (d.minutes > 0) {
          broken.add(
            Broken(Promise.period, where, '${d.minutes} min in der Pause'),
          );
        }
      case SpanKind.maintain:
        final cap = slot.kind.isHard
            ? math.max(sp.minutes, WeekComposer.spanHardMinutes)
            : sp.minutes;
        if (d.mainMinutes > cap) {
          broken.add(
            Broken(
              Promise.period,
              where,
              '${d.mainMinutes} min, eingetragen ${sp.minutes}',
            ),
          );
        }
      case SpanKind.block:
        final k = sp.dayIndex(d.day);
        if (sp.days > WeekComposer.spanLoadDays &&
            (k + 1) % (WeekComposer.spanLoadDays + 1) == 0 &&
            (slot.kind.isHard ||
                slot.minutes >= sp.minutes && sp.minutes > 45)) {
          broken.add(Broken(Promise.period, where, 'kein Erholungstag'));
        }
    }
    if (slot.kind.isHard) periodHard.add(d.day);
  }
  for (var k = 1; k < periodHard.length; k++) {
    if (periodHard[k - 1].daysUntil(periodHard[k]) < 3) {
      broken.add(
        Broken(
          Promise.period,
          periodHard[k].key,
          'harter Tag ${periodHard[k - 1].daysUntil(periodHard[k])} Tage nach dem letzten',
        ),
      );
    }
  }
  if (firstBlock != null &&
      firstBlock.focus == BlockFocus.threshold &&
      !firstBlockThreshold) {
    broken.add(
      Broken(
        Promise.threshold,
        'Block 1',
        'Schwerpunkt Schwelle, aber keine Schwelleneinheit',
      ),
    );
  }
  // XC-ALTERNATIVE-1: the first hard and the first easy day ahead.
  for (final d in [
    plan.where((d) => !d.day.isBefore(today) && d.isIntense).firstOrNull,
    plan
        .where(
          (d) =>
              !d.day.isBefore(today) &&
              !d.isIntense &&
              d.mainMinutes > 0 &&
              d.prescription != null,
        )
        .firstOrNull,
  ]) {
    if (d == null ||
        d.doneMinutes != null ||
        s.chosenModality(athlete, d.day) != null) {
      continue;
    }
    final sw = Stopwatch()..start();
    final options = s.today.alternatives(athlete, d.day, now: at);
    log?.writeln(
      'Alternativen ${d.day.key} (${d.isIntense ? 'hart' : 'locker'}, '
      '${sw.elapsedMilliseconds} ms): '
      '${[for (final o in options) '${o.modality.name} «${o.workout.title}» ${o.comparison}'].join(' | ')}',
    );
    if (options.isEmpty) continue;
    if (d.isIntense && !options.first.hard && options.any((o) => o.hard)) {
      broken.add(
        Broken(Promise.alternative, d.day.key, 'harte Alternative nicht vorn'),
      );
    }
    if (!d.isIntense && options.any((o) => o.hard)) {
      broken.add(
        Broken(
          Promise.alternative,
          d.day.key,
          'harte Alternative an lockerem Tag',
        ),
      );
    }
    final best = options.first;
    s.chooseModality(athlete, d.day, best.modality);
    final after = s.today
        .week(athlete, now: at, days: 14)
        .where((x) => x.day == d.day)
        .firstOrNull;
    s.chooseModality(athlete, d.day, null);
    if (after?.prescription?.title != best.workout.title ||
        after?.isIntense != best.hard) {
      broken.add(
        Broken(
          Promise.alternative,
          d.day.key,
          'gezeigt «${best.workout.title}», danach im Plan '
          '«${after?.prescription?.title}»',
        ),
      );
    }
  }
  return broken;
}

String? _gap(WorkoutDescription? w) {
  if (w == null) return 'keine Beschreibung';
  final missing = [
    if (w.goal.trim().isEmpty) 'Ziel',
    if (w.warmup.trim().isEmpty) 'Aufwärmen',
    if (w.main.trim().isEmpty) 'Hauptteil',
    if (w.cooldown.trim().isEmpty) 'Ausklang',
  ];
  return missing.isEmpty ? null : 'fehlt: ${missing.join(', ')}';
}

/// Setzt [athlete] auf den Stand einer frischen Installation zurück: keine
/// Wochenverfügbarkeit, kein eigener Umfang, keine Regeln, Geräte oder
/// Vorlieben. Historie und Garmin-Tageswerte bleiben – sie kommen nach dem
/// Verbinden wieder.
void resetToFreshInstall(CoachStore s, String athlete) {
  s.db.raw.execute('DELETE FROM training_availability WHERE athlete_id = ?', [
    athlete,
  ]);
  for (final like in [
    personalRulesStateKey(athlete),
    EquipmentSettings.keyOf(athlete),
    'xc.pref.$athlete.%',
    'xc.limit.$athlete.%',
    'xc.choice.$athlete.%',
    'xc.day.$athlete.%',
  ]) {
    s.db.raw.execute('DELETE FROM app_state WHERE key LIKE ?', [like]);
  }
  s.setOwnWeeklyMinutes(athlete, null);
  s.clearEquipmentCache(athlete);
  s.today.invalidate(athlete);
}

/// XC-EINHEIT-1: was auf der aufgeklappten Einheit nicht stehen darf.
List<String> sessionSheetProblems(SessionSheet sheet, PlanDay d) {
  final out = <String>[];
  final paragraphs = sheet.texts;
  // Kein Absatz doppelt, und kein Satz in zwei Absätzen.
  final seen = <String>{};
  for (final p in paragraphs) {
    for (final sentence in p.split(RegExp(r'(?<=[.!?])\s+'))) {
      final key = sentence.trim().toLowerCase();
      if (key.length < 25) continue;
      if (!seen.add(key)) out.add('Satz doppelt: «$sentence»');
    }
  }
  final text = [displayTitle(d.title), ...sheet.paragraphs].join(' ');
  final m = XcModality.values.where((x) => x.label == d.modality).firstOrNull;
  if (isIndoorSession(m, d.title)) {
    for (final w in indoorWrongWords.allMatches(text)) {
      out.add('«${w[0]}» auf ${d.modality}');
    }
  }
  // Ein Zonensystem: keine Olympiatoppen-Stufen, RPE, % HFmax oder Z1/Z2.
  for (final z in RegExp(
    r'\b(I[1-5]\b|RPE|% ?HFmax|% ?HRmax|Z[1-5]\b|Olympiatoppen)',
  ).allMatches(text)) {
    out.add('fremdes Zonensystem «${z[0]}»');
  }
  // Zonen nennt nur der Ablauf (Drei-Zonen-Modell); im Text wäre «Zone 2»
  // aus der Bibliothek eine zweite Skala (Build 78: «Zone 2 für maximale
  // Ermüdungsresistenz» neben LT1/LT2).
  for (final z in RegExp(r'\bZone \d\b').allMatches(paragraphs.join(' '))) {
    out.add('Zone im Text «${z[0]}»');
  }
  // Dasselbe Thema nicht zweimal mit anderen Worten (Build 78: «trinken und
  // essen wie im Rennen» und «Verpflegung alle 20–30 min»).
  if (sheet.how case final how?) {
    final sentences = how.split(RegExp(r'(?<=[.!?])\s+'));
    for (final t in sheetTopics) {
      // Zweimal dasselbe Wort («Anstieg … Kein Anstieg in der Nähe») ist
      // Fortsetzung; verschiedene Wörter für dasselbe sind Wiederholung.
      final hits = sentences.where(t.hasMatch).toList();
      final words = {for (final h in hits) t.firstMatch(h)![0]!.toLowerCase()};
      if (hits.length > 1 && words.length > 1) {
        out.add('Thema doppelt: ${hits.join(' / ')}');
      }
    }
  }
  // Die HFmax-Schätzung steht unter Studien, nicht in der Einheit.
  if (RegExp(r'HFmax \d').hasMatch(paragraphs.join(' '))) {
    out.add('HFmax-Schätzung in der Einheit');
  }
  // Coach-Sprache.
  for (final j in RegExp(
    r'(Athleten-Präferenz|Cross-Training|Verwandtschaft|Exposition)',
  ).allMatches(text)) {
    out.add('Coach-Sprache «${j[0]}»');
  }
  // Ein Hauptteil mit Minuten; höchstens ein Pulsbereich pro Zeile.
  if (sheet.steps.where((s) => s.main).length != 1) {
    out.add('kein eindeutiger Hauptteil');
  }
  for (final s in sheet.steps) {
    if (RegExp(r'bpm').allMatches(s.target).length > 1) {
      out.add('zwei Pulsbereiche in «${s.label}»');
    }
  }
  // Auf- und Abwärmen überlappen den Hauptteil nicht.
  final main = sheet.steps.where((s) => s.main).firstOrNull;
  final lo = RegExp(r'(\d+)–\d+ bpm').firstMatch(main?.target ?? '');
  if (lo != null && d.unit != null && !d.unit!.isHard) {
    for (final s in sheet.steps.where((s) => !s.main)) {
      final top = RegExp(r'unter (\d+) bpm').firstMatch(s.target);
      if (top != null && int.parse(top[1]!) > int.parse(lo[1]!)) {
        out.add('«${s.label}» reicht in den Hauptteil');
      }
    }
  }
  // XC-INTERVALL-FOLGE-1: Intervall und Pause im Wechsel, so wie man sie
  // macht – nie alle Intervalle und danach alle Pausen.
  final paired = d.targets == null
      ? 0
      : targetBlocks(d.targets!.phases).where((b) => b.rest != null).length;
  if (sheet.steps.where((s) => s.rest != null).length != paired ||
      sheet.steps.any((s) => s.label == 'Pause')) {
    out.add('Pausen nicht im Wechsel mit den Intervallen');
  }
  if (sheet.paragraphs.any((p) => p.contains(RegExp(r'(^|\s)0 min')))) {
    out.add('Abschnitt mit 0 min');
  }
  if (sheet.how == null && sheet.test == null) out.add('kein «So geht’s»');
  return out;
}
