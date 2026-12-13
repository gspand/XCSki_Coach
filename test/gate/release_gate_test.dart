// XC-GATE-1 · Release-Gate: Jans Zusagen am sichtbaren Plan, für jede
// Einstellungslage, die eine Installation haben kann. tool/release_gate.sh
// führt es vor jedem Build aus; mit XC_GATE_DB zusätzlich gegen die echte
// Historie (test/gate/real_gate_test.dart).
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/app/training_equipment.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/control_test_page.dart';
import 'package:xc_ski_coach/equipment_page.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/plan_days_view.dart';
import 'package:xc_ski_coach/settings_kit.dart';
import 'package:xc_ski_coach/settings_page.dart';
import 'package:xc_ski_coach/training_week_page.dart';

import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/app/intensity_model.dart';
import 'package:xc_coach/intelligence/workout_selection/easy_sprints.dart';
import 'package:xc_coach/intelligence/workout_selection/long_tempo.dart';
import 'package:xc_ski_coach/intensity_model_page.dart';

import '../layout/phone_fit.dart' show loadAppFonts;
import 'package:xc_coach/intelligence/workout_selection/hard_day_readiness.dart';
import 'package:xc_coach/intelligence/workout_selection/illness_return.dart';
import 'package:xc_coach/domain/plan_span.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';
import 'package:xc_ski_coach/illness_appointment.dart';
import 'promises.dart';

const _a = 'own-athlete';

/// Jans Woche: Mo 60, Di 60, Mi 45, Do frei, Fr 120, Sa/So 240.
const _jan = [60, 60, 45, 0, 120, 240, 240];

/// Die Vorgabe des Onboardings: Di und Fr frei, Wochenende 2 h.
const _onboarding = [60, 0, 60, 60, 0, 120, 120];

void main() {
  final now = DateTime(2026, 11, 29, 20);
  final today = CalendarDay.ofLocal(now);

  /// Jans Lage: zwölf Wochen Historie mit Ski, Laufen und Ercolina, fast
  /// alles locker; Ziel Steiralauf.
  CoachStore withHistory({
    bool ercolina = true,
    int ercolinaMinutes = 60,
    CalendarDay? until,
    TrainingModality technique = TrainingModality.skiSkating,
  }) {
    final today = until ?? CalendarDay.ofLocal(now);
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: const CalendarDay(2027, 1, 30),
        modality: technique,
        distanceKm: 50,
        targetSeconds: 8520,
      ),
      id: 'g',
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    var n = 0;
    for (var d = 1; d <= 84; d += 2) {
      n++;
      final start = DateTime(
        today.year,
        today.month,
        today.day,
        9,
      ).subtract(Duration(days: d));
      final m = switch (d % 3) {
        0 => XcModality.skiSkating,
        1 => XcModality.running,
        _ when ercolina => XcModality.ercolinaDoublePoling,
        _ => XcModality.skiClassic,
      };
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 's$n',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 's$n',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: m == XcModality.ercolinaDoublePoling
              ? ercolinaMinutes * 60
              : 3600,
          movingTimeSeconds: m == XcModality.ercolinaDoublePoling
              ? ercolinaMinutes * 60
              : 3600,
          modality: m,
          isIndoor: m == XcModality.ercolinaDoublePoling,
          title: 'E$n',
          distanceMetres: 10000,
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: 1,
      );
    }
    s.today.invalidate(_a);
    return s;
  }

  void week(
    CoachStore s,
    List<int> minutes, {
    Set<TrainingModality> sports = const {
      TrainingModality.skiSkating,
      TrainingModality.skiClassic,
    },
    int second = 0,
    int lastSecondDay = 5,
  }) {
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var wd = 1; wd <= 7; wd++)
          WeekdayAvailability(
            weekday: wd,
            minutes: minutes[wd - 1],
            restDay: minutes[wd - 1] == 0,
            modalities: minutes[wd - 1] == 0 ? const {} : sports,
            secondMinutes: minutes[wd - 1] > 0 && wd <= lastSecondDay
                ? second
                : 0,
            longDay: wd == 7,
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    s
      ..clearEquipmentCache(_a)
      ..today.invalidate(_a);
  }

  const janSports = {
    TrainingModality.skiSkating,
    TrainingModality.running,
    TrainingModality.bikeIndoor,
    TrainingModality.ercolina,
  };

  // Die Sportarten, die das Onboarding vorschlägt.
  const onboardingSports = {
    TrainingModality.skiSkating,
    TrainingModality.skiClassic,
    TrainingModality.running,
  };

  final skiOnly = <String, void Function(CoachStore)>{
    'ohne Geräte, frische Installation, keine Verfügbarkeit': (_) {},
    'ohne Geräte, Onboarding-Vorgabe': (s) =>
        week(s, _onboarding, sports: onboardingSports),
    'ohne Geräte, nur Ski eingetragen': (s) => week(s, _onboarding),
  };
  for (final e in skiOnly.entries) {
    test('Zusagen halten: ${e.key}', () {
      final s = withHistory(ercolina: false);
      addTearDown(s.db.dispose);
      e.value(s);
      final log = StringBuffer();
      gateTrace = true;
      final broken = checkPromises(s, _a, now: now, log: log);
      // ignore: avoid_print
      if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    });
  }

  final scenarios = <String, void Function(CoachStore)>{
    'frische Installation, keine Verfügbarkeit': (_) {},
    'frische Installation, Onboarding-Vorgabe': (s) =>
        week(s, _onboarding, sports: onboardingSports),
    'Jans Woche, Coach entscheidet': (s) => week(s, _jan, sports: janSports),
    'Jans Woche, 10 h eigener Umfang, Steigerung aus': (s) {
      week(s, _jan, sports: janSports);
      s.setOwnWeeklyMinutes(_a, 600);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.today.invalidate(_a);
    },
    'Jans Woche mit 30 min Mittagsfenster': (s) =>
        week(s, _jan, sports: janSports, second: 30),
    'Jans Woche, 12 h eigener Umfang, 30 min Mittagsfenster': (s) {
      week(s, _jan, sports: janSports, second: 30);
      s.setOwnWeeklyMinutes(_a, 720);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.today.invalidate(_a);
    },
    // XC-URLAUB-1: ein Zeitraum ist ein Block, auch über die Wochengrenze.
    'Jans Woche, Skiurlaub als Trainingsblock über das Wochenende': (s) {
      week(s, _jan, sports: janSports);
      s.saveSpan(
        _a,
        PlanSpan(
          id: 'ski',
          from: today.addDays(5),
          to: today.addDays(11),
          kind: SpanKind.block,
          minutes: 180,
          modalities: const {
            XcModality.skiSkating,
            XcModality.skiClassic,
            XcModality.running,
          },
          note: 'Urlaub',
        ),
      );
    },
    'Jans Woche, Pause im Urlaub': (s) {
      week(s, _jan, sports: janSports);
      s.saveSpan(
        _a,
        PlanSpan(
          id: 'pause',
          from: today.addDays(3),
          to: today.addDays(7),
          kind: SpanKind.pause,
        ),
      );
    },
    'Jans Woche, Form halten auf Reise': (s) {
      week(s, _jan, sports: janSports);
      s.saveSpan(
        _a,
        PlanSpan(
          id: 'reise',
          from: today.addDays(1),
          to: today.addDays(7),
          kind: SpanKind.maintain,
          minutes: 60,
          modalities: const {XcModality.running, XcModality.cycling},
          note: 'Reise',
        ),
      );
    },
    'Jans Einstellungen, dann frisch installiert': (s) {
      week(s, _jan, sports: janSports);
      s.setOwnWeeklyMinutes(_a, 600);
      resetToFreshInstall(s, _a);
    },
  };

  for (final e in scenarios.entries) {
    test('Zusagen halten: ${e.key}', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      e.value(s);
      final log = StringBuffer();
      gateTrace = true;
      final broken = checkPromises(s, _a, now: now, log: log);
      // ignore: avoid_print
      if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    });
  }

  // XC-GATE-2: Jans echte Historie hat viele kurze Ercolina-Einheiten. Die
  // Dosis lag unter einer lockeren Einheit, die 60-min-Wochentage ließen
  // sich nicht teilen, und sieben Wochen hatten keine Ercolina (Gate auf
  // Jans Mac, 30.11.2026).
  final shortDose = <String, void Function(CoachStore)>{
    'kurze Ercolina-Dosis, frisch installiert': (_) {},
    'kurze Ercolina-Dosis, Onboarding-Vorgabe': (s) =>
        week(s, _onboarding, sports: onboardingSports),
    'kurze Ercolina-Dosis, Jans Woche, 13 h eigener Umfang': (s) {
      week(s, _jan, sports: janSports, second: 30);
      s.setOwnWeeklyMinutes(_a, 780);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.today.invalidate(_a);
    },
    // Zwei sehr lange Tage hintereinander lehnt Jan ab (29.11.2026); mit
    // Zweitfenster auch am Wochenende stand der Samstag über 2:30 h neben
    // der langen Einheit am Sonntag.
    'kurze Ercolina-Dosis, 13 h, Zweitfenster jeden Tag': (s) {
      week(s, _jan, sports: janSports, second: 60, lastSecondDay: 7);
      s.setOwnWeeklyMinutes(_a, 780);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.today.invalidate(_a);
    },
  };
  // XC-GATE-2: Jans gespeicherte Woche vom Mac (30.11.2026): Ercolina, Rad
  // und Laufen an jedem Tag, Ski nur Sa/So, Do frei, kein langer Tag und
  // kein Zweitfenster gesetzt; 13 h eigener Umfang, Steigerung aus,
  // Klassisch bevorzugt, Rad drinnen höchstens 90 min.
  void janReal(CoachStore s) {
    const base = {
      TrainingModality.ercolina,
      TrainingModality.bikeIndoor,
      TrainingModality.bikeOutdoor,
      TrainingModality.running,
    };
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var wd = 1; wd <= 7; wd++)
          WeekdayAvailability(
            weekday: wd,
            minutes: const [60, 60, 45, 60, 120, 240, 240][wd - 1],
            restDay: wd == 4,
            modalities: wd >= 6
                ? {
                    ...base,
                    TrainingModality.skiSkating,
                    TrainingModality.skiClassic,
                  }
                : base,
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    s
      ..setOwnWeeklyMinutes(_a, 780)
      ..setClassicPreferred(_a, true);
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    s.platform.setAppState(
      key: 'xc.limit.$_a.cyclingMinutes',
      value: '90',
      nowUtcUs: 3,
    );
    s
      ..clearEquipmentCache(_a)
      ..today.invalidate(_a);
  }

  shortDose['Jans echte Woche vom Mac'] = janReal;
  // XC-ERCOLINA-3: Jan sitzt fast täglich kurz auf der Ercolina (Mac,
  // 30.11.2026: 206 Aufzeichnungen in 90 Tagen, Median 16 min, 30 min
  // wiederholt). Der Plan folgt seiner Häufigkeit: zwei Ercolina-Programme
  // pro Woche, das zweite direkt nach einer Haupteinheit.
  /// Fast täglich kurz auf der Ercolina (Jan auf dem Mac: drei Blöcke à
  /// 6 min am Abend); [longest] > 0 legt einen längeren Block dazu.
  void frequentErcolina(CoachStore s, {int longest = 0}) {
    final evening = DateTime(today.year, today.month, today.day, 18);
    for (var d = 1; d <= 27; d++) {
      for (var k = 0; k < 3; k++) {
        final start = evening
            .subtract(Duration(days: d))
            .add(Duration(minutes: k * 9));
        s.storage.saveNormalizedSession(
          NormalizedSession(
            id: 'f$d-$k',
            athleteId: _a,
            source: NormalizedSessionSource.manual,
            sourceId: 'f$d-$k',
            startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
            durationSeconds: 360,
            movingTimeSeconds: 360,
            modality: XcModality.ercolinaDoublePoling,
            isIndoor: true,
            title: 'Intervall',
            distanceMetres: 0,
          ),
          nowUtcUs: 1,
        );
      }
    }
    if (longest > 0) {
      final start = DateTime(
        today.year,
        today.month,
        today.day,
        7,
      ).subtract(const Duration(days: 4));
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'long-erc',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'long-erc',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: longest * 60,
          movingTimeSeconds: longest * 60,
          modality: XcModality.ercolinaDoublePoling,
          isIndoor: true,
          title: 'Doppelstock',
          distanceMetres: 0,
        ),
        nowUtcUs: 1,
      );
    }
  }

  shortDose['Jans echte Woche, Ercolina fast täglich'] = (s) {
    frequentErcolina(s);
    janReal(s);
  };
  // XC-ERCOLINA-4 (Jan, 30.11.2026: «wir haben eines der besten
  // Trainingsgeräte für Langlauf, dann sollen wir das auch nutzen»): fast
  // täglich, einmal 47 min. Der längste Block trägt die Dosis (50 min); mit
  // Schnee am Wochenende eine Ercolina weniger als ohne.
  shortDose['Jans echte Woche, Ercolina fast täglich, einmal 47 min'] = (s) {
    frequentErcolina(s, longest: 47);
    janReal(s);
  };
  // Mac-Gate Build 70 (30.11.2026): Jan frisch installiert, Dosis 50 aus
  // dem längsten Block. In der Entlastungswoche lagen vier Ruhetage, je
  // zwei am Stück, 37 min unter dem Budget.
  shortDose['Ercolina fast täglich, einmal 47 min, frisch installiert'] = (s) {
    frequentErcolina(s, longest: 47);
    s.clearEquipmentCache(_a);
    s.today.invalidate(_a);
  };
  shortDose['Ercolina fast täglich, einmal 47 min, Jans Einstellungen, '
      'dann frisch installiert'] = (s) {
    frequentErcolina(s, longest: 47);
    janReal(s);
    resetToFreshInstall(s, _a);
  };
  // Die eigene Ercolina-Dauer (Trainingsgeräte) ersetzt die Dosis.
  shortDose['Jans echte Woche, eigene Ercolina-Dauer 60 min'] = (s) {
    frequentErcolina(s);
    janReal(s);
    s.setErcolinaMinutes(_a, 60);
  };
  // XC-ERCOLINA-3 (Mac, Build 66): Jans Dosis ist 35 min – eine einzelne
  // 47-min-Einheit, wiederholt 30 min. Der Mittwoch (45 min) bekam trotzdem
  // 45 min lockeren Doppelstock als Haupteinheit.
  shortDose['Jans echte Woche, Ercolina-Dosis 35'] = (s) {
    final evening = DateTime(today.year, today.month, today.day, 18);
    for (final (d, minutes) in [(3, 47), (5, 30), (8, 30), (12, 30)]) {
      final start = evening.subtract(Duration(days: d));
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'd35-$d',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'd35-$d',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: minutes * 60,
          movingTimeSeconds: minutes * 60,
          modality: XcModality.ercolinaDoublePoling,
          isIndoor: true,
          title: 'Ercolina',
          distanceMetres: 0,
        ),
        nowUtcUs: 1,
      );
    }
    janReal(s);
  };
  for (final e in shortDose.entries) {
    test('Zusagen halten: ${e.key}', () {
      final s = withHistory(ercolinaMinutes: 25);
      addTearDown(s.db.dispose);
      e.value(s);
      final log = StringBuffer();
      gateTrace = true;
      final broken = checkPromises(s, _a, now: now, log: log);
      // ignore: avoid_print
      if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    });
  }

  // Gate 11.12.2026: die Zusagen gelten «ab now», nicht ab der Wanduhr. Der
  // Planer las Schnee der letzten 14 Tage, Geräte und Soll aus clock.now();
  // zwölf Tage nach now fiel der Schnee weg und die Aufbauwochen auf
  // 120 min. Dieselbe Lage mit der Uhr zwölf Tage nach now hält alles.
  test('Zusagen halten: frisch installiert, Wanduhr zwölf Tage nach now', () {
    final s = withHistory(ercolinaMinutes: 25);
    addTearDown(s.db.dispose);
    final log = StringBuffer();
    gateTrace = true;
    final broken = withClock(
      Clock.fixed(DateTime(2026, 12, 11, 12)),
      () => checkPromises(s, _a, now: now, log: log),
    );
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
  });

  // XC-ERCOLINA-4: eine Woche ohne Schnee und Rollski. Die Ercolina ist dann
  // das skispezifischste Gerät: bis zu drei Einheiten, die zweite harte
  // Einheit darf Doppelstock-Intervalle sein.
  test('Zusagen halten: ohne Schnee, Ercolina fast täglich, einmal 47 min', () {
    final s = withHistory(ercolina: false);
    addTearDown(s.db.dispose);
    frequentErcolina(s, longest: 47);
    week(
      s,
      const [60, 60, 45, 0, 105, 105, 105],
      sports: {
        TrainingModality.ercolina,
        TrainingModality.running,
        TrainingModality.bikeIndoor,
      },
    );
    final log = StringBuffer();
    gateTrace = true;
    final broken = checkPromises(s, _a, now: now, log: log);
    // ignore: avoid_print
    if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    expect(s.today.ercolinaDoseMinutes(_a, now: now), 50);
  });

  // XC-GATE-4 (Build 102, 01.12.2026): frisch installiert, zwei fast leere
  // Monate vor vier Wochen mit rund 5 h, ein rennähnlicher Lauf als
  // Formbasis und eine Zielzeit außer Reichweite. Der Plan fiel auf 150 min
  // je Woche (Soll = Ist, die Standardwoche zählte 0 min).
  test('Zusagen halten: frisch installiert, Ziel außer Reichweite, Pause davor', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    s.platform.recordAttribute(
      id: 'hf',
      athleteId: _a,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 190,
      unit: 'bpm',
      effectiveFromUtcUs: 0,
      recordedAtUtcUs: 1,
    );
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Rennen',
        day: const CalendarDay(2027, 1, 30),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 7200,
      ),
      id: 'g',
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    var n = 0;
    void add(int daysAgo, int minutes, XcModality m, {double? km, double? hr}) {
      n++;
      final start = DateTime(
        today.year,
        today.month,
        today.day,
        9,
      ).subtract(Duration(days: daysAgo));
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'p$n',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'p$n',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: minutes * 60,
          movingTimeSeconds: minutes * 60,
          modality: m,
          isIndoor: m == XcModality.ercolinaDoublePoling,
          title: 'P$n',
          distanceMetres: km == null ? 10000 : km * 1000,
          internalMetrics: SessionInternalMetrics(
            averageHeartRateBpm: hr ?? 135,
          ),
        ),
        nowUtcUs: 1,
      );
    }

    // Letzte vier Wochen: fünf Einheiten je Woche, rund 5 h.
    for (var d = 1; d <= 28; d++) {
      if (d % 7 == 3 || d % 7 == 6) continue;
      add(d, 60, d.isEven ? XcModality.skiSkating : XcModality.running);
    }
    // Davor acht Wochen fast nichts: alle zwei Wochen eine Stunde.
    for (var d = 35; d <= 84; d += 14) {
      add(d, 60, XcModality.running);
    }
    // Rennähnlich auf Ski: 32,4 km in 1:37 bei hohem Puls.
    add(12, 97, XcModality.skiSkating, km: 32.4, hr: 172);
    s.today.invalidate(_a);
    final log = StringBuffer();
    gateTrace = true;
    final broken = checkPromises(s, _a, now: now, log: log);
    // ignore: avoid_print
    if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
    final soll = s.goalWeeklyMinutes(_a, now: now);
    expect(soll, isNotNull, reason: '$log');
    // Dieses Szenario prüft den Umfang; der Schwellentest heute und zwei
    // Schwellentage in der Woche danach sind ein eigener, offener Punkt.
    final volume = [
      for (final b in broken)
        if (b.promise == Promise.freshVolume ||
            b.promise == Promise.rules ||
            b.promise == Promise.ownVolume)
          b,
    ];
    expect(volume, isEmpty, reason: '${volume.join('\n')}\n\nSoll $soll\n$log');
    expect(soll!.minutes, greaterThan(s.today.volumeStatus(_a, now: now).chronicWeeklyMinutes));
  });

  // XC-SCHWELLE-2 (Audit 01.12.2026): nur die Ercolina, Dosis 35 min, also
  // unter dem kürzesten Schwellenprogramm (E2, 40 min). Mit 25 min gab es
  // als lockere Einheit nur E1, und die Abwechslungsregel strich sie am
  // dritten lockeren Tag: Ruhetag statt Training (XC-ERCOLINA-5). Der Block «Schwelle
  // entwickeln» bekam Woche für Woche VO₂max; jetzt die skalierte Schwelle.
  for (final dose in const [25, 30, 35]) {
    test('Zusagen halten: nur Ercolina, Dosis $dose min', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      week(
        s,
        const [45, 0, 45, 0, 45, 60, 0],
        sports: {TrainingModality.ercolina},
      );
      s.setErcolinaMinutes(_a, dose);
      final log = StringBuffer();
      gateTrace = true;
      // Nur die Ercolina mit 35 min trägt keine lange Einheit; das ist eine
      // Grenze der Woche, nicht Gegenstand dieser Prüfung.
      final broken = [
        for (final b in checkPromises(s, _a, now: now, log: log))
          if (b.promise != Promise.long) b,
      ];
      // ignore: avoid_print
      if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      final thresholdDays = [
        for (final d in s.today.week(_a, now: now, days: 14))
          if (d.slot?.kind == SlotKind.threshold && d.prescription != null) d,
      ];
      expect(thresholdDays, isNotEmpty, reason: '$log');
      for (final d in thresholdDays) {
        expect(d.prescription!.modality, XcModality.ercolinaDoublePoling);
        expect(d.prescription!.totalDurationMinutes, lessThanOrEqualTo(dose));
        expect(d.title, contains('Schwelle'));
      }
    });
  }

  // XC-ROLLE-1, Karinas Lage auf dem Mac (30.11.2026): drei Trainingstage,
  // Ercolina oft genutzt. Eine Woche mit drei Tagen verlangt eine Ercolina,
  // nicht zwei; sonst blieben Schwelle und Ercolina allein.
  test('Zusagen halten: drei Trainingstage, Ercolina oft', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    for (var d = 2; d <= 26; d += 3) {
      final start = DateTime(
        today.year,
        today.month,
        today.day,
        18,
      ).subtract(Duration(days: d));
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'k$d',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'k$d',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 1800,
          movingTimeSeconds: 1800,
          modality: XcModality.ercolinaDoublePoling,
          isIndoor: true,
          title: 'Doppelstock',
          distanceMetres: 0,
        ),
        nowUtcUs: 1,
      );
    }
    week(
      s,
      const [0, 60, 0, 60, 0, 0, 180],
      sports: {...onboardingSports, TrainingModality.ercolina},
    );
    final log = StringBuffer();
    gateTrace = true;
    final broken = checkPromises(s, _a, now: now, log: log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
  });

  // XC-GATE-3: Jans neues iPhone (Build 67, 30.11.2026): «immer noch keine
  // Ercolina-Einheiten, Radfahren max 1,5 h wird nicht genommen». Jedes
  // Gerät hat seine eigene Datenbank: keine Historie, nur was auf dem Gerät
  // eingestellt ist.
  CoachStore newPhone() {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: const CalendarDay(2027, 1, 30),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8520,
      ),
      id: 'g',
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    s.today.invalidate(_a);
    return s;
  }

  void bikeRule(CoachStore s, RuleSportScope scope) {
    s.rules.save(
      _a,
      PersonalRuleSet([
        PersonalTrainingRule(
          id: 'rad-max',
          kind: PersonalRuleKind.maxDuration,
          sport: scope,
          minutes: 90,
        ),
      ], s.rules.rulesOf(_a).volume),
      nowUtcUs: 4,
    );
    s.today.invalidate(_a);
  }

  /// Jans Woche vom Mac auf dem Telefon: ohne den alten Rad-Schlüssel, den
  /// die App nicht mehr schreibt.
  void janPhone(CoachStore s) {
    janReal(s);
    s.platform.setAppState(
      key: 'xc.limit.$_a.cyclingMinutes',
      value: '',
      nowUtcUs: 5,
    );
    s
      ..clearEquipmentCache(_a)
      ..today.invalidate(_a);
  }

  /// Trainingswoche › Rad › Rolle: an jedem Trainingstag die Rolle statt
  /// Rad draußen ([days]: nur diese Wochentage, XC-ROLLE-2).
  void rolle(CoachStore s, {Set<int>? days}) {
    final a = s.goals.availabilityOf(_a)!;
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (final d in a.days)
          d.restDay || !(days?.contains(d.weekday) ?? true)
              ? d
              : d.copyWith(
                  modalities: {...d.modalities}
                    ..remove(TrainingModality.bikeOutdoor)
                    ..add(TrainingModality.bikeIndoor),
                ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 6,
    );
    s.today.invalidate(_a);
  }

  final phone = <String, void Function(CoachStore)>{
    'neues iPhone, Onboarding-Vorgabe, Ercolina-Schalter an': (s) {
      week(s, _onboarding, sports: onboardingSports);
      s.setEquipment(_a, Equipment.ercolina, true);
    },
    'neues iPhone, keine Verfügbarkeit, Ercolina-Schalter an': (s) =>
        s.setEquipment(_a, Equipment.ercolina, true),
    'neues iPhone, Onboarding mit Ercolina': (s) => week(
      s,
      _onboarding,
      sports: {...onboardingSports, TrainingModality.ercolina},
    ),
    'neues iPhone, Jans Woche': janPhone,
    'neues iPhone, Jans Woche, Regel «Radfahren höchstens 1,5 h»': (s) {
      janPhone(s);
      bikeRule(s, RuleSportScope.cycling);
    },
    'neues iPhone, Jans Woche, Regel «Rolle höchstens 1,5 h»': (s) {
      janPhone(s);
      bikeRule(s, RuleSportScope.indoorCycling);
    },
    // XC-ROLLE-1 (Build 68): «immer Rad im Trainingsplan, aber das ist ja
    // eigentlich Rad-Rolle». Trainingswoche › Rad › Rolle.
    'neues iPhone, Jans Woche, Rad: Rolle, Regel «Rolle höchstens 1,5 h»': (s) {
      janPhone(s);
      rolle(s);
      bikeRule(s, RuleSportScope.indoorCycling);
    },
    // XC-ROLLE-2: «Sportarten, die ich tageweise auswähle, sollen auch
    // Radfahren innen sein» – Rolle unter der Woche, Rad draußen am
    // Wochenende.
    'neues iPhone, Jans Woche, Rolle Mo–Fr, Rad draußen Sa/So': (s) {
      janPhone(s);
      rolle(s, days: {1, 2, 3, 4, 5});
      final a = s.goals.availabilityOf(_a)!;
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (final d in a.days)
            d.weekday >= 6
                ? d.copyWith(
                    modalities: {...d.modalities}
                      ..remove(TrainingModality.bikeIndoor)
                      ..add(TrainingModality.bikeOutdoor),
                  )
                : d,
        ]),
        organizationId: organization,
        athleteId: _a,
        nowUtcUs: 7,
      );
      bikeRule(s, RuleSportScope.indoorCycling);
    },
    // XC-ROLLE-2: «auch Rollski Skating und Rollski klassisch soll zur
    // Auswahl stehen» – Technik je Tag, Rollski-Schalter an.
    'neues iPhone, Jans Woche, Rollski klassisch Di/Do, Skating Sa': (s) {
      janPhone(s);
      s.setEquipment(_a, Equipment.rollerSki, true);
      final a = s.goals.availabilityOf(_a)!;
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (final d in a.days)
            d.restDay
                ? d
                : d.copyWith(
                    modalities: {
                      ...d.modalities,
                      if (d.weekday == 2 || d.weekday == 4)
                        TrainingModality.rollerSkiClassic,
                      if (d.weekday == 6) TrainingModality.rollerSkiSkating,
                    },
                  ),
        ]),
        organizationId: organization,
        athleteId: _a,
        nowUtcUs: 7,
      );
    },
    'neues iPhone, Onboarding-Vorgabe, Rad: Rolle, Ercolina an': (s) {
      week(s, _onboarding, sports: onboardingSports);
      rolle(s);
      s.setEquipment(_a, Equipment.ercolina, true);
    },
  };
  for (final e in phone.entries) {
    test('Zusagen halten: ${e.key}', () {
      final s = newPhone();
      addTearDown(s.db.dispose);
      e.value(s);
      final log = StringBuffer();
      gateTrace = true;
      final broken = checkPromises(s, _a, now: now, log: log);
      // ignore: avoid_print
      if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    });
  }

  // XC-ROLLE-1: ein Telefon ohne Historie kennt keine Geräte. Der Plan fragt
  // danach, und der Schalter bringt die Ercolina in den nächsten Plan –
  // auch wenn der 14-Tage-Plan davor schon gespeichert war.
  testWidgets(
    'neues iPhone: Plan fragt nach Geräten, Ercolina sofort im Plan',
    (tester) async {
      final s = newPhone();
      addTearDown(s.db.dispose);
      week(s, _onboarding, sports: onboardingSports);
      bool ercolinaInPlan() => s.plan
          .days(_a)
          .any(
            (d) =>
                d.modality == XcModality.ercolinaDoublePoling.label ||
                d.second?.modality == XcModality.ercolinaDoublePoling.label,
          );
      expect(ercolinaInPlan(), isFalse);
      Widget plan(Key key) => MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: CoachPlanView(
              key: key,
              store: s,
              athlete: _a,
              name: 'Jan',
              day: CalendarDay.ofLocal(DateTime.now()),
              onSchedule: (_) {},
              onCalendar: () {},
              onEquipment: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => EquipmentPage(store: s, athlete: _a),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(plan(const ValueKey(1)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plan-equipment-hint')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plan-equipment-hint')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('equipment-ercolina')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Diese Woche im Plan:'), findsOneWidget);
      expect(ercolinaInPlan(), isTrue);
      await tester.pumpWidget(plan(const ValueKey(2)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plan-equipment-hint')), findsNothing);
    },
  );

  // XC-RENNTECHNIK-1, XC-GENERALPROBE-1, XC-SCHAERFE-1: drei Wochen und
  // vier Tage vor dem Steiralauf (30.01.2027), Jans Woche mit Schnee.
  final january = DateTime(2027, 1, 5, 20);
  final januaryDay = CalendarDay.ofLocal(january);
  final raceWeeks = <String, (TrainingModality, Set<TrainingModality>)>{
    'Januar, klassisches Rennen, Jans Woche mit Klassisch': (
      TrainingModality.skiClassic,
      {...janSports, TrainingModality.skiClassic},
    ),
    'Januar, Skating-Rennen, Jans Woche mit Klassisch': (
      TrainingModality.skiSkating,
      {...janSports, TrainingModality.skiClassic},
    ),
    'Januar, klassisches Rennen, Rollski und Ski': (
      TrainingModality.skiClassic,
      {
        ...janSports,
        TrainingModality.skiClassic,
        TrainingModality.rollerSkiSkating,
        TrainingModality.rollerSkiClassic,
      },
    ),
  };
  // Coordinator, 30.11.2026: with Jan's own volume (ramp off) the week
  // line said «lang=135» and the day 17.01. «long240»; the own volume
  // grew the long session past the XC-TAPER-2 cap.
  for (final e in raceWeeks.entries)
    for (final own in [null, 825]) {
      test('Zusagen halten: ${e.key}'
          '${own == null ? '' : ', ${own ~/ 60} h eigener Umfang'}', () {
        final s = withHistory(until: januaryDay, technique: e.value.$1);
        addTearDown(s.db.dispose);
        week(s, _jan, sports: e.value.$2);
        if (own != null) {
          s.setOwnWeeklyMinutes(_a, own);
          s.rules.save(
            _a,
            s.rules
                .rulesOf(_a)
                .withVolume(const VolumeSettings(autoRampUp: false)),
            nowUtcUs: 2,
          );
          s.today.invalidate(_a);
        }
        final log = StringBuffer();
        gateTrace = true;
        final broken = checkPromises(s, _a, now: january, log: log);
        // ignore: avoid_print
        if (const bool.fromEnvironment('XC_GATE_PRINT')) print(log);
        expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
        final plan = s.today.week(_a, now: january, days: 14);
        // Die Generalprobe ist die lange Einheit der Woche drei Wochen vor dem
        // Rennen (Jans langer Tag: Sonntag, 10.01.).
        final probe = plan.singleWhere(
          (d) => d.special?.startsWith('Generalprobe') ?? false,
        );
        expect(probe.day, const CalendarDay(2027, 1, 10));
        expect(probe.specialMinutes, greaterThanOrEqualTo(90));
        expect(
          probe.special,
          contains(
            e.value.$1 == TrainingModality.skiClassic ? 'klassisch' : 'Skating',
          ),
        );
        expect(probe.note, contains('Renntempo'));
        // Nach der Generalprobe zwei lockere Tage vor dem nächsten harten.
        for (final d in plan) {
          final gap = probe.day.daysUntil(d.day);
          if (gap < 1 || gap > 2) continue;
          expect(d.slot?.kind.isHard ?? false, isFalse, reason: d.day.key);
        }
        // XC-TAPER-2: die letzte lange Einheit vor dem Taper höchstens so
        // lang wie das Rennen (Zielzeit 2:22 → 135 min).
        final arc = s.today.seasonArc(_a, now: january);
        for (final w in arc.weeks) {
          if (w.monday != const CalendarDay(2027, 1, 11)) continue;
          expect(w.prescription.longMinutes, lessThanOrEqualTo(135));
        }
        for (final d in plan) {
          if (d.slot?.kind != SlotKind.long ||
              d.day.daysUntil(const CalendarDay(2027, 1, 30)) > 14) {
            continue;
          }
          expect(d.slot!.minutes, lessThanOrEqualTo(135), reason: d.day.key);
        }
        // Fünf Wochen vor dem Rennen: VO₂max als kurze Intervalle.
        for (final d in plan) {
          final p = d.prescription;
          if (p == null || p.family != WorkoutFamilyType.vo2maxIntervals) {
            continue;
          }
          if (!p.modality.isSkiing || p.modality.isErcolina) continue;
          expect(
            DailyDecisionEngine.isSharpening(p.id),
            isTrue,
            reason: '${d.day.key}: ${p.title}\n$log',
          );
        }
      });
    }

  // XC-OHNEUHR-1: Jan trainierte Aug–Okt 2026 ohne Uhr. Ohne Eintrag sieht
  // die Lücke wie eine Pause aus (Einstiegswoche ohne harte Reize); mit
  // Eintrag gilt sie als Training.
  // XC-HRV-1 (Jan, 01.12.2026: «wirklich an die HRV angepasst … es muss
  // auch funktionieren ohne HRV, Karina hat keine Messung»): the morning
  // steers today's hard session – HRV, else resting pulse, else the
  // check-in, else the planned spacing – and the promises hold each way.
  // XC-HRV-2 (Jan, 02.12.2026: «Puls bei gleicher Leistung als
  // Erholungssignal … käme bei ihr automatisch aus jeder lockeren
  // Einheit»): without morning values yesterday's easy run at the usual
  // pace steers; the synthetic history runs 10 km in 60 min at 135 bpm.
  for (final morning in [
    'HRV normal',
    'HRV tief',
    'nur Check-in gut',
    'nur Check-in müde',
    'nur Puls bei Leistung normal',
    'nur Puls bei Leistung hoch',
    'nichts',
  ]) {
    test('Zusagen halten: Morgenwerte, $morning', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      week(s, _jan, sports: janSports);
      final us = now.microsecondsSinceEpoch;
      if (morning.startsWith('HRV')) {
        for (var i = 0; i <= 62; i++) {
          final d = today.addDays(-i);
          final f = i == 0 && morning == 'HRV tief' ? 0.7 : 1.0;
          s.platform.setAppState(
            key: 'xc.personal.$_a.day.${d.key}.hrv',
            value: jsonEncode({
              'hrvSummary': {
                'lastNightAvg': (60 * math.exp(0.06 * math.sin(i * 1.7)) * f)
                    .roundToDouble(),
              },
            }),
            nowUtcUs: us,
          );
        }
      }
      if (morning.startsWith('nur Check-in')) {
        final good = morning.endsWith('gut');
        s.storage.saveCheckIn(
          athleteId: _a,
          readiness: SubjectiveReadinessState(
            perceivedRecovery: good ? 8 : 3,
            legSoreness: good ? 2 : 8,
            recordedAt: now.toUtc(),
          ),
          recordedAtUtcUs: us,
        );
      }
      if (morning == 'nichts' || morning.endsWith('hoch')) {
        // Yesterday's run (s1) without heart rate, or 12 bpm above usual.
        final start = DateTime(
          today.year,
          today.month,
          today.day,
          9,
        ).subtract(const Duration(days: 1));
        s.storage.saveNormalizedSession(
          NormalizedSession(
            id: 's1',
            athleteId: _a,
            source: NormalizedSessionSource.manual,
            sourceId: 's1',
            startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
            durationSeconds: 3600,
            movingTimeSeconds: 3600,
            modality: XcModality.running,
            isIndoor: false,
            title: 'E1',
            distanceMetres: 10000,
            internalMetrics: SessionInternalMetrics(
              averageHeartRateBpm: morning == 'nichts' ? null : 147,
            ),
          ),
          nowUtcUs: 1,
        );
      }
      s.today.invalidate(_a);
      final r = s.today.readinessOn(_a, today, s.today.of(_a, now: now).state);
      expect(r.source, switch (morning) {
        'HRV normal' || 'HRV tief' => ReadinessSource.hrv,
        'nichts' => ReadinessSource.none,
        _ when morning.startsWith('nur Puls') => ReadinessSource.loadHeartRate,
        _ => ReadinessSource.checkIn,
      });
      expect(
        r.hold,
        morning == 'HRV tief' ||
            morning.endsWith('müde') ||
            morning.endsWith('hoch'),
      );
      if (morning.endsWith('Leistung normal')) expect(r.ready, isTrue);
      final log = StringBuffer();
      final broken = checkPromises(s, _a, now: now, log: log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      if (r.hold) {
        final first = s.today.week(_a, now: now, days: 14).first;
        expect(first.isIntense, isFalse);
      }
    });
  }

  // XC-RUHE-2 (Jan, 07.12.2026: «das ist ja nur der Pflicht-Pausentag, aber
  // wenn ich mehr brauche, musst du mehr einplanen»): the morning can ask
  // for one more rest day – with HRV, without (resting pulse, sleep) and
  // without a watch (check-in) – and a chosen sport still trains.
  for (final morning in [
    'Ruhepuls und Schlaf deutlich unter der Basis',
    'Ruhepuls dritter Morgen erhöht',
    'Check-in erschöpft',
    'Check-in erschöpft, Sportart gewählt',
  ]) {
    test('Zusagen halten: zusätzlicher Ruhetag, $morning', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      week(s, _jan, sports: janSports);
      final us = now.microsecondsSinceEpoch;
      // Trained the day before yesterday too (the history trains every
      // other day): the third elevated morning follows two training days.
      final start = DateTime(
        today.year,
        today.month,
        today.day,
        9,
      ).subtract(const Duration(days: 2));
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'r2',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'r2',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 3600,
          movingTimeSeconds: 3600,
          modality: XcModality.running,
          isIndoor: false,
          title: 'R2',
          distanceMetres: 10000,
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: 1,
      );
      if (morning.startsWith('Ruhepuls')) {
        final severe = morning.contains('Schlaf');
        for (var i = 0; i <= 28; i++) {
          final d = today.addDays(-i);
          final high = severe ? i == 0 : i <= 2;
          s.platform.setAppState(
            key: 'xc.personal.$_a.day.${d.key}.summary',
            value: jsonEncode({
              'restingHeartRate': high
                  ? (severe ? 58.0 : 55.0)
                  : 48.0 + (i % 3) - 1,
            }),
            nowUtcUs: us,
          );
        }
        if (severe) {
          s.platform.setAppState(
            key: 'xc.personal.$_a.day.${today.key}.sleep',
            value: jsonEncode({'sleepTimeSeconds': 4 * 3600}),
            nowUtcUs: us,
          );
        }
      } else {
        s.storage.saveCheckIn(
          athleteId: _a,
          readiness: SubjectiveReadinessState(
            perceivedRecovery: 2,
            recordedAt: now.toUtc(),
          ),
          recordedAtUtcUs: us,
        );
      }
      final chosen = morning.endsWith('gewählt');
      if (chosen) s.chooseModality(_a, today, XcModality.running);
      s.today.invalidate(_a);
      expect(s.today.restNeedToday(_a, now: now), isNotNull);
      final log = StringBuffer();
      final broken = checkPromises(s, _a, now: now, log: log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      final first = s.today.week(_a, now: now, days: 14).first;
      expect(
        first.reason.startsWith('Zusätzlicher Ruhetag'),
        !chosen,
        reason: first.reason,
      );
    });
  }

  // XC-KRANK-1 (Jan, 11.12.2026: «das muss einfacher gehen! und wenn ich
  // krank auswähle dann muss mein training danach ja auch angepasst
  // werden»): krank – kein Training während, keine harte Einheit in den
  // ersten Tagen danach; «Heute frei» – heute 0 min.
  for (final lage in [
    'krank mit Fieber',
    'verkühlt, nur oberhalb des Halses',
    'fünf Tage krank, seit gestern gesund',
    'krank mit Fieber, Sportart gewählt',
    'krank mit eingetragenem Rennen',
    'Heute frei',
  ]) {
    test('Zusagen halten: $lage', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      week(s, _jan, sports: janSports);
      switch (lage) {
        case 'Heute frei':
          s.saveSpan(
            _a,
            PlanSpan(
              id: 'frei-${today.key}',
              from: today,
              to: today,
              kind: SpanKind.pause,
              note: 'Heute frei',
            ),
          );
        case 'fünf Tage krank, seit gestern gesund':
          s.restoreIllnesses(_a, [
            IllnessEpisode(
              id: 'k',
              from: today.addDays(-5),
              to: today.addDays(-1),
              systemic: true,
            ),
          ]);
        case 'krank mit eingetragenem Rennen':
          // Ein C-Rennen übermorgen, aus dem Training heraus.
          s.goals.saveGoal(
            TrainingGoal(
              name: 'Volkslauf',
              day: today.addDays(2),
              modality: TrainingModality.skiSkating,
              distanceKm: 15,
              priority: GoalPriority.c,
            ),
            id: 'volkslauf',
            organizationId: organization,
            athleteId: _a,
            nowUtcUs: 2,
          );
          s.startIllness(_a, today, systemic: true);
        default:
          s.startIllness(_a, today, systemic: !lage.startsWith('verkühlt'));
      }
      final chosen = lage.endsWith('gewählt');
      if (chosen) s.chooseModality(_a, today, XcModality.running);
      s.today.invalidate(_a);
      final log = StringBuffer();
      final broken = checkPromises(s, _a, now: now, log: log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      final plan = s.today.week(_a, now: now, days: 14);
      final first = plan.first;
      switch (lage) {
        case 'Heute frei':
          expect(first.minutes, 0, reason: first.reason);
        case 'krank mit Fieber':
          expect(first.minutes, 0, reason: first.reason);
          expect(first.prescription, isNull);
          // Ein Tag krank: Tag 1–2 danach locker.
          expect(plan.skip(1).take(2).any((d) => d.isIntense), isFalse);
        case 'verkühlt, nur oberhalb des Halses':
          expect(first.isIntense, isFalse);
          expect(first.minutes, lessThanOrEqualTo(45));
        case 'fünf Tage krank, seit gestern gesund':
          // Tag 1 heute; die erste harte Einheit frühestens an Tag 6.
          expect(plan.take(5).any((d) => d.isIntense), isFalse);
        case 'krank mit eingetragenem Rennen':
          // Das Rennen bleibt (der Athlet entscheidet) und ist markiert.
          final race = plan[2];
          expect(race.isRace, isTrue, reason: race.title);
          final marked = illnessAppointments(s, _a, race.day, now: now);
          expect(marked.map((m) => m.id), ['volkslauf']);
          expect(first.minutes, 0, reason: first.reason);
        default:
          expect(first.minutes, greaterThan(0), reason: first.reason);
      }
    });
  }

  // XC-TAUSCH-1 (Jan, 13.12.2026: «Ich will Tage tauschen können! Also
  // Samstags Training mach ich Sonntag und umgekehrt»): Samstag und Sonntag
  // der nächsten Woche tauschen ihre ganzen Einheiten, die anderen Tage
  // bleiben, alle Zusagen halten.
  test('Zusagen halten: Samstag und Sonntag getauscht', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    week(s, _jan, sports: janSports);
    final sat = today.weekStart.addDays(12), sun = sat.addDays(1);
    final before = s.today.week(_a, now: now, days: 14);
    final preview = s.today.swapPreview(_a, sat, sun, now: now);
    expect(preview.blocked, isNull);
    s.saveSwap(_a, preview.swap!);
    s.today.invalidate(_a);
    final log = StringBuffer();
    final broken = checkPromises(s, _a, now: now, log: log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    final after = s.today.week(_a, now: now, days: 14);
    DaySlot slot(List<CoachDay> p, CalendarDay d) =>
        p.firstWhere((x) => x.day == d).slot!;
    for (final (x, y) in [(sat, sun), (sun, sat)]) {
      expect(
        (slot(after, x).kind, slot(after, x).minutes),
        (slot(before, y).kind, slot(before, y).minutes),
        reason: log.toString(),
      );
    }
    for (final d in before) {
      if (d.day == sat || d.day == sun) continue;
      expect(
        slot(after, d.day).kind,
        d.slot!.kind,
        reason: '${d.day.key}\n$log',
      );
    }
  });

  test('Ohne Uhr trainiert: die Lücke zählt als Training', () {
    final s = withHistory(until: today.addDays(-35));
    addTearDown(s.db.dispose);
    week(s, _jan, sports: janSports);
    bool hardThisWeek() => s.today
        .week(_a, now: now, days: 7)
        .any((d) => d.slot?.kind.isHard ?? false);
    expect(hardThisWeek(), isFalse, reason: 'Lücke ohne Eintrag: Einstieg');
    s.setUntracked(
      _a,
      UntrackedTraining(
        from: today.addDays(-35),
        to: today.addDays(-1),
        minutesPerWeek: 600,
      ),
    );
    expect(hardThisWeek(), isTrue, reason: 'Lücke eingetragen');
    final log = StringBuffer();
    final broken = checkPromises(s, _a, now: now, log: log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
  });

  // XC-KONTROLLE-1 (Koordinator, 30.11.2026: Messschleife): the control
  // test every two weeks on an easy day on the Rolle.
  test('Kontrolltest in Jans Woche', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    week(s, _jan, sports: janSports);
    // XC-SKI-MIN: Jans Loipe ist 50 min weg – Ski erst ab 90 min, die
    // kurzen Wochentage bleiben Rolle (und tragen den Kontrolltest).
    s.setSnowMinutes(_a, 90);
    s.setOwnWeeklyMinutes(_a, 600);
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    s.today.invalidate(_a);
    final log = StringBuffer();
    final broken = checkPromises(s, _a, now: now, log: log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    // The field step test is due (4.12.): the control test comes a week
    // after it at the earliest, never in the same week (two tests).
    final plan = s.today.week(_a, now: now, days: 14);
    final days = plan.map((d) => '${d.day.key} ${d.title}').join('\n');
    final step = plan.firstWhere(
      (d) =>
          (d.prescription?.isAssessmentWorkout ?? false) &&
          !ControlTest.isControlTest(d.prescription),
    );
    for (final d in plan) {
      if (!ControlTest.isControlTest(d.prescription)) continue;
      expect(step.day.daysUntil(d.day), greaterThanOrEqualTo(7), reason: days);
    }
    // Without the step test the series would start earlier: those days
    // stay free of a second test.
    final series = s.today.controlTestDays(
      _a,
      now,
      s.today.of(_a, now: now).state,
    );
    expect(series, isNotEmpty, reason: days);
    final early = series.where((d) => d.isBefore(step.day.addDays(7)));
    expect(early, isNotEmpty, reason: days);
    for (final d in plan) {
      if (early.contains(d.day)) {
        expect(ControlTest.isControlTest(d.prescription), isFalse);
      }
    }
    expect(log.toString(), contains('Zonen geplant'));
    // Entered two days ago: the next one comes twelve days later at the
    // earliest.
    s.saveControlTest(
      _a,
      ControlTestResult(
        day: today.addDays(-2),
        device: ControlTestDevice.rolle,
        watts: ControlTestSetup.defaultWatts,
        heartRates: const [112, 124, 137],
      ),
    );
    for (final d in s.today.week(_a, now: now, days: 14)) {
      if (!ControlTest.isControlTest(d.prescription)) continue;
      expect(
        today.addDays(-2).daysUntil(d.day),
        greaterThanOrEqualTo(ControlTest.intervalDays),
      );
    }
    // Switched off: no control test.
    s.setControlTestSetup(_a, const ControlTestSetup(enabled: false));
    expect(
      s.today
          .week(_a, now: now, days: 14)
          .where((d) => ControlTest.isControlTest(d.prescription)),
      isEmpty,
    );
    final block = s.today.controlTestBlock(_a, today);
    expect(block.minutes, greaterThan(0));
    expect(block.sessions, greaterThan(0));
  });

  test('Kontrolltest: Reihe speichern, vergleichen, deuten', () {
    final a = ControlTestResult(
      day: const CalendarDay(2026, 12, 1),
      device: ControlTestDevice.rolle,
      watts: const [120, 150, 180],
      heartRates: const [110, 122, 136],
      lactate: 1.4,
    );
    final b = ControlTestResult(
      day: const CalendarDay(2026, 12, 15),
      device: ControlTestDevice.rolle,
      watts: const [120, 150, 180],
      heartRates: const [108, 120, 131],
    );
    final back = ControlTestResult.decodeAll(
      ControlTestResult.encodeAll([b, a]),
    );
    expect(back.map((r) => r.day), [a.day, b.day]);
    expect(back.first.lactate, 1.4);
    expect(b.comparableTo(a), isTrue);
    expect(
      b.comparableTo(
        ControlTestResult(
          day: a.day,
          device: ControlTestDevice.ercolina,
          watts: a.watts,
          heartRates: a.heartRates,
        ),
      ),
      isFalse,
    );
    expect(controlTestReading(-2), contains('Messrauschen'));
    expect(controlTestReading(-5), contains('Niedriger'));
    expect(controlTestReading(4), contains('Höher'));
    final setup = ControlTestSetup.decode(
      const ControlTestSetup(
        device: ControlTestDevice.ercolina,
        watts: [90, 110, 130],
      ).encode(),
    );
    expect(setup.device, ControlTestDevice.ercolina);
    expect(setup.watts, [90, 110, 130]);
  });

  testWidgets('Kontrolltest: Werte eintragen, Reihe mit Training davor', (
    tester,
  ) async {
    final s = withHistory();
    addTearDown(s.db.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ControlTestPage(store: s, athlete: _a, today: today),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('control-protocol')), findsOneWidget);
    for (final (i, hr) in [(0, '112'), (1, '124'), (2, '137')]) {
      await tester.enterText(find.byKey(ValueKey('control-hr-$i')), hr);
    }
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('control-save')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('control-save')));
    await tester.pumpAndSettle();
    expect(s.controlTests(_a), hasLength(1));
    expect(s.controlTests(_a).single.heartRates, [112, 124, 137]);
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('control-block-${today.key}')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(ValueKey('control-block-${today.key}')), findsOneWidget);
  });

  // XC-MODELL-1/2: the coach proposes a model from the athlete's data, the
  // athlete may choose another and shift the split inside guard rails; the
  // plan's quality sessions follow it.
  group('Intensitätsmodell je Athlet', () {
    List<List<CoachDay>> weeksOf(List<CoachDay> plan) {
      final out = <CalendarDay, List<CoachDay>>{};
      for (final d in plan) {
        out.putIfAbsent(d.day.weekStart, () => []).add(d);
      }
      return out.values.where((w) => w.length == 7).toList();
    }

    test('Ausdauer-Profil, 5 Tage: pyramidal, Rampe, Promises', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      week(s, _jan, sports: janSports);
      s.setOwnWeeklyMinutes(_a, 600);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.today.invalidate(_a);
      final m = s.today.intensityModel(_a, now: now);
      final log = StringBuffer();
      final broken = checkPromises(s, _a, now: now, log: log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      expect(m.kind, IntensityKind.pyramidal, reason: m.reason);
      expect(m.recommended, IntensityKind.pyramidal);
      expect(m.reason, startsWith('Wir trainieren pyramidal'));
      expect(m.cost, isNull);
      expect(m.steps.map((x) => x.title), [
        'Aufbau',
        'Zum Rennen hin',
        'Wettkampfnah',
        'Taper',
      ]);
      for (final st in m.steps) {
        expect(st.low, greaterThanOrEqualTo(75), reason: st.split);
      }
      // The share above LT2 rises towards the race, the taper keeps it short.
      expect(m.steps[2].high, greaterThan(m.steps[0].high));
      expect(m.stopRule, contains('HRV'));
      // Two quality sessions in a normal week.
      expect(m.hardKinds(const CalendarDay(2026, 12, 14), 600), hasLength(2));
      log.writeln(
        'Modell: ${m.reason}\n'
        '${m.steps.map((x) => '${x.title} ${x.split}').join('\n')}',
      );
      printOnFailure('$log');
      if (const bool.fromEnvironment('SHOW')) {
        // ignore: avoid_print
        print('$log\nKOSTEN ${m.cost}\nSTOPP ${m.stopRule}');
      }
    });

    test('3 Tage: nach Einheiten, eine Qualitätseinheit pro Woche', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      week(
        s,
        const [0, 75, 0, 75, 0, 0, 150],
        sports: {...onboardingSports, TrainingModality.bikeIndoor},
      );
      s.today.invalidate(_a);
      final m = s.today.intensityModel(_a, now: now);
      expect(m.kind, IntensityKind.sessions, reason: m.reason);
      expect(m.reason, contains('an 3 Tagen'));
      expect(m.maxQuality, 1);
      if (const bool.fromEnvironment('SHOW')) {
        // ignore: avoid_print
        print(
          'DREI ${m.reason}\n${m.steps.map((x) => '${x.title} ${x.split} ${x.week}').join('\n')}',
        );
      }
      final log = StringBuffer();
      final broken = checkPromises(s, _a, now: now, log: log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      for (final w in weeksOf(s.today.week(_a, now: now, days: 14))) {
        final hard = w
            .where(
              (d) =>
                  d.isIntense &&
                  !(d.prescription?.isAssessmentWorkout ?? false),
            )
            .length;
        expect(
          hard,
          lessThanOrEqualTo(1),
          reason: w.map((d) => '${d.day.key} ${d.title}').join('\n'),
        );
      }
    });

    test('Eigene Wahl: polarisiert mit Kosten, Verteilung in Leitplanken', () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      week(s, _jan, sports: janSports);
      s.setOwnWeeklyMinutes(_a, 600);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.setIntensityChoice(_a, IntensityChoice.polarised);
      s.today.invalidate(_a);
      var m = s.today.intensityModel(_a, now: now);
      expect(m.kind, IntensityKind.polarised);
      expect(m.recommended, IntensityKind.pyramidal);
      expect(m.cost, isNotNull);
      final monday = const CalendarDay(2026, 12, 14);
      expect(
        m.hardKinds(monday, 600).where((k) => k == SlotKind.vo2max),
        hasLength(2),
      );
      final log = StringBuffer();
      final broken = checkPromises(s, _a, now: now, log: log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      // Asking for far more hard work: the app keeps the guard rails.
      s.setIntensityChoice(_a, IntensityChoice.coach);
      s.setIntensitySplit(_a, (mid: 40, high: 20));
      s.today.invalidate(_a);
      m = s.today.intensityModel(_a, now: now);
      final b = IntensityModel.bounds(m.weeklyMinutes);
      final t = m.targetOn(monday);
      expect(t.high, b.highMax);
      expect(100 - t.mid - t.high, greaterThanOrEqualTo(75));
      // The taper stays as it is.
      final taper = m.steps.last;
      expect(m.targetOn(taper.from.weekStart.addDays(7)), (
        mid: taper.mid,
        high: taper.high,
      ));
      // Off again: the ramp.
      s.setIntensitySplit(_a, null);
      s.today.invalidate(_a);
      expect(s.today.intensityModel(_a, now: now).custom, isNull);
    });
  });

  // XC-LAUFHART-1 (Jan, 30.11.2026): hard sessions on foot only once running
  // is regular again; the athlete can switch them off altogether.
  test('Lauftoleranz: harte Einheiten erst bei regelmäßigem Laufen', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    week(s, _jan, sports: janSports);
    s.setOwnWeeklyMinutes(_a, 600);
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    s.today.invalidate(_a);
    List<String> hardOnFoot() => [
      for (final d in s.today.week(_a, now: now, days: 14))
        if (d.isIntense &&
            !(d.prescription?.isAssessmentWorkout ?? false) &&
            (d.prescription?.modality == XcModality.running ||
                d.second?.prescription?.modality == XcModality.running))
          '${d.day.key} ${d.title}',
    ];
    final log = StringBuffer();
    var broken = checkPromises(s, _a, now: now, log: log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    // About one run a week in the history: hard work on ski, Ercolina, bike.
    expect(hardOnFoot(), isEmpty);
    // Two runs of 40 min in each of the three weeks before.
    var n = 0;
    for (final k in [2, 4, 9, 11, 16, 18]) {
      n++;
      final start = DateTime(
        today.year,
        today.month,
        today.day,
        17,
      ).subtract(Duration(days: k));
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'run$n',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'run$n',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 2400,
          movingTimeSeconds: 2400,
          modality: XcModality.running,
          isIndoor: false,
          title: 'L$n',
          distanceMetres: 7000,
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: 1,
      );
    }
    s.today.invalidate(_a);
    broken = checkPromises(s, _a, now: now, log: log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
    // The athlete's switch: never on foot.
    s.setHardOnFoot(_a, false);
    expect(hardOnFoot(), isEmpty);
    broken = checkPromises(s, _a, now: now, log: log);
    expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
  });

  // XC-TEMPO-2 / XC-SPRINT-1 (Torvik et al. 2021): the long session turns
  // progressive towards the race; once a week short sprints in an easy
  // session, never on foot or on the Ercolina, never as a hard day.
  for (final (label, at, until) in [
    ('Dezember', now, null),
    ('Januar', january, januaryDay),
  ]) {
    test('Sprints und lange Einheit mit Schluss: $label', () {
      final s = withHistory(until: until);
      addTearDown(s.db.dispose);
      week(s, _jan, sports: janSports);
      s.setOwnWeeklyMinutes(_a, 600);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.today.invalidate(_a);
      final log = StringBuffer();
      final broken = checkPromises(s, _a, now: at, log: log);
      expect(broken, isEmpty, reason: '${broken.join('\n')}\n\n$log');
      final plan = s.today.week(_a, now: at, days: 14);
      final days = plan.map((d) => '${d.day.key} ${d.title}').join('\n');
      final sprints = [
        for (final d in plan)
          if (d.prescription?.hasSprints ?? false) d,
      ];
      expect(sprints, isNotEmpty, reason: days);
      final perWeek = <CalendarDay, int>{};
      for (final d in sprints) {
        perWeek.update(d.day.weekStart, (n) => n + 1, ifAbsent: () => 1);
        expect(d.isIntense, isFalse, reason: days);
        expect(d.prescription!.modality, isNot(XcModality.running));
        expect(d.prescription!.modality.isErcolina, isFalse);
        expect(d.prescription!.structureDescription, contains('Sprints'));
      }
      expect(perWeek.values.every((n) => n == 1), isTrue, reason: days);
      // The long session's form follows the distance to the race
      // (30.1.2027): blocks in December, a hard finish three weeks out.
      final styles = {
        for (final d in plan)
          if (d.prescription?.longTempoStyle case final st?) st,
      };
      if (const bool.fromEnvironment('SHOW')) {
        // ignore: avoid_print
        print(days);
      }
      if (until != null) {
        expect(styles, contains(LongTempoStyle.hardFinish), reason: days);
        expect(styles, isNot(contains(LongTempoStyle.blocks)), reason: days);
      } else {
        expect(
          styles.difference({LongTempoStyle.blocks}),
          isEmpty,
          reason: days,
        );
      }
    });
  }

  testWidgets('Einstellungen: Intensitätsmodell wählen und verschieben', (
    tester,
  ) async {
    final s = withHistory();
    addTearDown(s.db.dispose);
    week(s, _jan, sports: janSports);
    await tester.pumpWidget(
      MaterialApp(
        home: IntensityModelPage(store: s, athlete: _a, today: today),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('model-reason')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('model-polarised')));
    await tester.pumpAndSettle();
    expect(s.intensityChoice(_a), IntensityChoice.polarised);
    await tester.ensureVisible(find.byKey(const ValueKey('model-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('model-custom')));
    await tester.pumpAndSettle();
    expect(s.intensitySplit(_a), isNotNull);
  });

  testWidgets('Einstellungen: Geräte, Woche, Diagnostik und Regeln sichtbar', (
    tester,
  ) async {
    final s = withHistory();
    addTearDown(s.db.dispose);
    await tester.pumpWidget(MaterialApp(home: CoachHome(store: s)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-settings')));
    await tester.pumpAndSettle();
    for (final key in [
      'settings-diagnostics',
      'settings-control-test',
      'settings-week',
      'settings-equipment',
      'settings-rules',
    ]) {
      await tester.scrollUntilVisible(
        find.byKey(ValueKey(key)),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    // Die Ercolina aus der Historie steht in der Übersicht.
    expect(find.textContaining('Ercolina'), findsWidgets);
  });

  // XC-EINST-1 (Jan, 30.11.2026: «schau die ganzen Einstellungen durch, das
  // ist ja noch Katastrophe»; vorher fand er die Steigerungsgrenze nicht,
  // und sein iPhone hatte eine andere Woche als der Mac): jede Einstellung
  // steht an genau einem Ort, jede Zeile nennt ihren Stand, der Umfang auch
  // das, was diese Woche wirklich im Plan steht – und 10 h sind 10 h.
  testWidgets('Einstellungen: ein Ort je Einstellung, Stand sichtbar, 10 h', (
    tester,
  ) async {
    // Mit den echten Schriften, sonst misst «ohne Scrollen» Platzhalter.
    await loadAppFonts();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 3000);
    addTearDown(tester.view.reset);
    final s = withHistory();
    addTearDown(s.db.dispose);
    week(s, _jan, sports: janSports);
    Future<void> none() async {}
    Widget overview() => MaterialApp(
      theme: xcTheme(),
      home: SettingsPage(
        key: UniqueKey(),
        store: s,
        athlete: _a,
        today: today,
        themeMode: ThemeMode.light,
        onThemeMode: (_) {},
        actions: SettingsActions(
          goals: none,
          trainingWeek: none,
          equipment: none,
          strength: none,
          rules: none,
          diagnostics: none,
          garmin: none,
          sources: none,
          status: none,
          insight: none,
          academy: none,
          editProfile: none,
          cycle: none,
          backup: none,
          addProfile: none,
        ),
      ),
    );
    String row(String key) =>
        tester.widget<XcSettingTile>(find.byKey(ValueKey(key))).value ?? '';
    await tester.pumpWidget(overview());
    await tester.pumpAndSettle();
    final tiles = tester.widgetList<XcSettingTile>(find.byType(XcSettingTile));
    final titles = [for (final t in tiles) t.title];
    expect(titles.toSet().length, titles.length, reason: '$titles');
    for (final t in tiles) {
      expect(t.value?.trim(), isNotEmpty, reason: t.title);
    }
    for (final key in [
      'settings-goals',
      'settings-week',
      'settings-equipment',
      'settings-strength',
      'settings-cycle',
      'settings-cycle-adapt',
      'settings-rules',
      'settings-intensity',
      'settings-control-test',
      'settings-diagnostics',
      'settings-garmin',
      'settings-sources',
      'settings-untracked',
      'settings-backup',
      'settings-add-profile',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    // Was gilt, steht in der Zeile: Ziel mit Zielzeit, Geräte, Modell.
    expect(row('settings-goals'), contains('Steiralauf'));
    expect(row('settings-goals'), contains('2:22'));
    expect(row('settings-equipment'), contains('Ercolina'));
    expect(row('settings-equipment'), contains('Rolle'));
    expect(row('settings-intensity'), contains('Zone 1/2/3'));

    // Trainingswoche auf dem Telefon: Stunden und beide Grenzen ohne Scrollen.
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(
      MaterialApp(
        theme: xcTheme(),
        home: TrainingWeekPage(store: s, athlete: _a, today: today),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in ['weekly-hours-plus', 'volume-ramp']) {
      final r = tester.getRect(find.byKey(ValueKey(key)));
      expect(r.bottom, lessThanOrEqualTo(844 - 34), reason: '$key: $r');
    }
    // Jan stellt 10 h ein.
    for (var i = 0; i < 60 && s.ownWeeklyMinutes(_a) != 600; i++) {
      final at =
          s.ownWeeklyMinutes(_a) ??
          coachWeeklyMinutes(s, _a, s.today.weekVolume(_a, today.weekStart));
      await tester.tap(
        find.byKey(ValueKey('weekly-hours-${at < 600 ? 'plus' : 'minus'}')),
      );
      await tester.pumpAndSettle();
      // XC-FOLGE-1: über der Steigerungsgrenze fragt die Seite; Jan bleibt
      // bei «Schrittweise».
      if (find.byKey(const ValueKey('volume-step')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('volume-step')));
        await tester.pumpAndSettle();
      }
    }
    expect(s.ownWeeklyMinutes(_a), 600);
    var w = s.today.weekVolume(_a, today.weekStart);
    if (w.binding == VolumeLimit.ramp) {
      // Die Grenze kürzt: Die Übersicht sagt es, die Seite auch.
      await tester.pumpWidget(overview());
      await tester.pumpAndSettle();
      expect(row('settings-week'), contains('10 h eingestellt'));
      expect(row('settings-week'), contains('Steigerungsgrenze'));
      await tester.pumpWidget(
        MaterialApp(
          theme: xcTheme(),
          home: TrainingWeekPage(
            key: UniqueKey(),
            store: s,
            athlete: _a,
            today: today,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('volume-ramp')));
      await tester.pumpAndSettle();
      w = s.today.weekVolume(_a, today.weekStart);
    }
    // Der Athlet entscheidet: ohne Grenze stehen die 10 h im Plan, und
    // der Kopf der Seite sagt es.
    expect(w.plannedMinutes, 600, reason: '${w.binding}');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('week-volume-this'))).data,
      '10 h',
    );
    await tester.pumpWidget(overview());
    await tester.pumpAndSettle();
    expect(
      row('settings-week'),
      startsWith('10 h eingestellt · 6 Trainingstage'),
    );
  });
}
