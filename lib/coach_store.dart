import 'package:clock/clock.dart';
import 'dart:io';
import 'package:xc_coach/app/athlete_model_service.dart';
import 'package:xc_coach/app/athlete_onboarding.dart';
import 'package:xc_coach/app/athlete_state_service.dart';
import 'package:xc_coach/intelligence/athlete_profile/athlete_profile.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/app/intensity_model.dart';
import 'package:xc_coach/app/threshold_field_test.dart';
import 'package:xc_coach/app/training_equipment.dart';
import 'package:xc_coach/database/coach_storage_repository.dart';
import 'package:xc_coach/domain/plan_span.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/standalone_archive.dart';
import 'package:xc_coach/database/personal_training_rule_repository.dart';
import 'package:xc_coach/database/platform_repository.dart';
import 'package:xc_coach/database/training_goal_repository.dart';
import 'package:xc_coach/database/training_plan_repository.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/normalized_session_adapters.dart';
import 'package:xc_coach/external_data/activity_import.dart';
import 'package:xc_coach/external_data/activity_import_repository.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/intelligence/workout_selection/illness_return.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_coach/intelligence/female_athlete/female_athlete_models.dart';

export 'package:xc_coach/domain/plan_span.dart';

import 'coach_plan.dart';
import 'garmin_personal.dart';
import 'measured_zones.dart';
import 'goal_forecast.dart';
import 'health_trend.dart';
import 'scout_samples.dart';

const organization = 'local-organization';
const owner = 'local-user';
// Nur Bootstrap für das historische Archiv. Weitere Athleten werden über das
// Flag `xc.profile.<id>.enabled` aktiviert und benötigen hier keinen Eintrag.
const privateProfiles = {'own-athlete': 'Jan', 'karina-puercher': 'Karina'};

class CoachStore {
  CoachStore(this.db) {
    try {
      loadHistoryRelease();
    } catch (_) {
      // A database without app_state yet simply has nothing released.
    }
  }
  final GiuliaDatabase db;

  static String stravaHistoryKey(String athlete) =>
      'xc.history.strava.$athlete';

  bool stravaHistory(String athlete) =>
      platform.appState(stravaHistoryKey(athlete)) == '1';

  void loadHistoryRelease() {
    PrivateHistoryRelease.strava
      ..clear()
      ..addAll(
        db.raw
            .select(
              "SELECT key FROM app_state WHERE key LIKE 'xc.history.strava.%' AND value='1'",
            )
            .map(
              (r) =>
                  (r['key'] as String).substring('xc.history.strava.'.length),
            ),
      );
  }

  /// Releases (or withdraws) the athlete's own archived Strava history for
  /// their private training book, dashboard and coach.
  void setStravaHistory(String athlete, bool on) {
    if (on) {
      platform.setAppState(
        key: stravaHistoryKey(athlete),
        value: '1',
        nowUtcUs: clock.now().microsecondsSinceEpoch,
      );
    } else {
      platform.clearAppState(stravaHistoryKey(athlete));
    }
    loadHistoryRelease();
    today.invalidate(athlete);
  }

  late final platform = PlatformRepository(db);
  late final storage = SqliteCoachStorageRepository(db);
  late final goals = SqliteTrainingGoalRepository(db);
  late final plans = SqliteTrainingPlanRepository(db);
  late final rules = PersonalTrainingRuleRepository(db);
  late final state = AthleteStateService(
    database: db,
    storage: storage,
    goalRepository: goals,
  );
  late final plan = CoachPlan(this);

  /// Plan [day] in [modality] only (an alternative to skiing); null restores
  /// the coach's choice. The plan is recalculated.
  void chooseModality(String athlete, CalendarDay day, XcModality? modality) {
    platform.setAppState(
      key: 'xc.choice.$athlete.${day.key}',
      value: modality?.key ?? '',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-GERAET-1: training days on each piece of equipment in the last
  /// [Equipment.evidenceDays] days.
  Map<Equipment, int> equipmentSessions(String athlete, {DateTime? now}) {
    final since = (now ?? clock.now())
        .subtract(const Duration(days: Equipment.evidenceDays))
        .toUtc()
        .microsecondsSinceEpoch;
    final counts = <String, int>{
      for (final r in db.raw.select(
        // Training days, not recordings: one Ercolina sitting is often many
        // recordings (Jan: 117 in 28 days, XC-GATE-2).
        'SELECT modality, COUNT(DISTINCT date(started_at_utc_us / 1000000, '
        "'unixepoch', 'localtime')) AS n FROM normalized_session_record "
        'WHERE athlete_id = ? AND started_at_utc_us >= ? GROUP BY modality',
        [athlete, since],
      ))
        r['modality'] as String: r['n'] as int,
    };
    return {
      for (final e in Equipment.values)
        e: [
          for (final m in XcModality.values)
            if (e.provenBy(m)) counts[m.key] ?? 0,
        ].fold(0, (a, b) => a + b),
    };
  }

  /// XC-FRISCH-1 · Läufe und Radfahrten, die der Athlet regelmäßig macht:
  /// mindestens [historySportDays] Trainingstage in den letzten
  /// [historySportWindowDays] Tagen. Ohne gespeicherte Trainingswoche (frische
  /// Installation, neues Gerät) plant der Coach mit ihnen und mit den Geräten;
  /// vorher nur mit den Geräten. Fiel der Schnee aus dem 14-Tage-Fenster,
  /// blieb Jan frisch installiert nur die Ercolina – auch für die lange
  /// Einheit (50 min) und die Schwelle (Release-Gate 14.12.2026). Ski kommt
  /// weiter nur über XC-SKI-AUTO (Schnee in den letzten 14 Tagen).
  Set<XcModality> historySports(String athlete, {DateTime? now}) {
    final at = now ?? clock.now();
    final hit = _historySports[athlete];
    if (hit != null && at.difference(hit.at).inSeconds.abs() < 60) {
      return hit.has;
    }
    final since = at
        .subtract(const Duration(days: historySportWindowDays))
        .toUtc()
        .microsecondsSinceEpoch;
    final counts = <String, int>{
      for (final r in db.raw.select(
        'SELECT modality, COUNT(DISTINCT date(started_at_utc_us / 1000000, '
        "'unixepoch', 'localtime')) AS n FROM normalized_session_record "
        'WHERE athlete_id = ? AND started_at_utc_us >= ? GROUP BY modality',
        [athlete, since],
      ))
        r['modality'] as String: r['n'] as int,
    };
    final has = {
      for (final m in const [XcModality.running, XcModality.cycling])
        if ((counts[m.key] ?? 0) >= historySportDays) m,
    };
    _historySports[athlete] = (at: at, has: has);
    return has;
  }

  static const historySportWindowDays = 56;
  static const historySportDays = 4;
  final _historySports = <String, ({DateTime at, Set<XcModality> has})>{};

  EquipmentSettings equipmentSettings(String athlete) =>
      EquipmentSettings.decode(
        platform.appState(EquipmentSettings.keyOf(athlete)),
      );

  /// The equipment the plan uses: the own setting, else the history. The
  /// planner asks once per day of the horizon; the answer holds a minute.
  /// [now]: as of that moment (release gate), else the clock.
  Set<Equipment> equipment(String athlete, {DateTime? now}) {
    final hit = _equipment[athlete];
    now ??= clock.now();
    // abs: a plan «as of» another moment (CanonicalTodayService with an
    // explicit now) must not reuse an answer from a different day.
    if (hit != null && now.difference(hit.at).inSeconds.abs() < 60) {
      return hit.has;
    }
    final settings = equipmentSettings(athlete);
    final sessions = equipmentSessions(athlete, now: now);
    // A weekday that lists the device counts as having it, too.
    final listed = <TrainingModality>{
      for (final d in goals.availabilityOf(athlete)?.days ?? const [])
        if (!d.restDay) ...d.modalities,
    };
    final has = {
      for (final e in Equipment.values)
        if (settings.has(
          e,
          (sessions[e] ?? 0) +
              (listed.any(e.trainingModalities.contains) ? 1 : 0),
        ))
          e,
    };
    _equipment[athlete] = (at: now, has: has);
    return has;
  }

  final _equipment = <String, ({DateTime at, Set<Equipment> has})>{};

  /// XC-ROLLE-1: nobody said which devices there are, and neither history
  /// nor the training week shows one. The plan then asks.
  bool equipmentUnknown(String athlete) =>
      equipmentSettings(athlete).explicit.isEmpty && equipment(athlete).isEmpty;

  /// Forget the cached equipment, e.g. after the availability changed.
  void clearEquipmentCache(String athlete) {
    _equipment.remove(athlete);
    _historySports.remove(athlete);
  }

  void setEquipment(String athlete, Equipment e, bool on) {
    platform.setAppState(
      key: EquipmentSettings.keyOf(athlete),
      value: equipmentSettings(athlete).withValue(e, on).encode(),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    _equipment.remove(athlete);
    today.invalidate(athlete);
  }

  /// XC-ERCOLINA-4: the Ercolina duration the athlete set himself, or null
  /// when the coach decides from the history.
  int? ercolinaMinutes(String athlete) =>
      int.tryParse(platform.appState(_ercolinaKey(athlete)) ?? '');

  void setErcolinaMinutes(String athlete, int? minutes) {
    platform.setAppState(
      key: _ercolinaKey(athlete),
      value: minutes?.toString() ?? '',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  static String _ercolinaKey(String athlete) =>
      'xc.personal.$athlete.ercolinaMinutes';

  /// XC-SEITE-1: the length of a diagonal block the athlete set himself, or
  /// null when the coach decides from the strokes.
  int? diagonalMinutes(String athlete) => int.tryParse(
    platform.appState('xc.personal.$athlete.diagonalMinutes') ?? '',
  );

  void setDiagonalMinutes(String athlete, int? minutes) {
    platform.setAppState(
      key: 'xc.personal.$athlete.diagonalMinutes',
      value: minutes?.toString() ?? '',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-SEITE-1: whether a recurring side difference brings a weekly diagonal
  /// session. On without an entry.
  bool weakSide(String athlete) =>
      platform.appState('xc.personal.$athlete.weakSide') != 'off';

  void setWeakSide(String athlete, bool on) {
    platform.setAppState(
      key: 'xc.personal.$athlete.weakSide',
      value: on ? 'on' : 'off',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-SKI-MIN: the shortest session on snow the athlete set himself, or
  /// null when the coach recommends from the ski history.
  int? snowMinutes(String athlete) =>
      int.tryParse(platform.appState(_snowKey(athlete)) ?? '');

  void setSnowMinutes(String athlete, int? minutes) {
    platform.setAppState(
      key: _snowKey(athlete),
      value: minutes?.toString() ?? '',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  static String _snowKey(String athlete) => 'xc.personal.$athlete.snowMinutes';

  /// XC-URLAUB-1: periods that differ from the weekly availability
  /// (holiday, training camp, trip, ski day during the week), one entry
  /// each with start and end. One key per profile, so they sync with it.
  List<PlanSpan> spans(String athlete) {
    final raw = platform.appState(_spansKey(athlete));
    final cached = _spanCache[athlete];
    if (cached != null && cached.$1 == raw) return cached.$2;
    final list = PlanSpan.decodeAll(raw);
    _spanCache[athlete] = (raw, list);
    return list;
  }

  final _spanCache = <String, (String?, List<PlanSpan>)>{};

  static String _spansKey(String athlete) => 'xc.spans.$athlete';

  /// The period that covers [day], if any.
  PlanSpan? spanOn(String athlete, CalendarDay day) =>
      spans(athlete).where((s) => s.covers(day)).firstOrNull;

  /// Periods that end on or after [from].
  List<PlanSpan> upcomingSpans(String athlete, CalendarDay from) => [
    for (final s in spans(athlete))
      if (!s.to.isBefore(from)) s,
  ];

  /// Saves [span] (same id: replaced). Days it covers leave other periods,
  /// which are cut or split – one period per day.
  void saveSpan(String athlete, PlanSpan span) {
    final out = <PlanSpan>[];
    for (final o in spans(athlete)) {
      if (o.id == span.id) continue;
      if (o.to.isBefore(span.from) || span.to.isBefore(o.from)) {
        out.add(o);
        continue;
      }
      if (o.from.isBefore(span.from)) {
        out.add(o.copyWith(to: span.from.addDays(-1)));
      }
      if (span.to.isBefore(o.to)) {
        out.add(
          PlanSpan(
            id: '${o.id}+',
            from: span.to.addDays(1),
            to: o.to,
            kind: o.kind,
            minutes: o.minutes,
            modalities: o.modalities,
            note: o.note,
            full: o.full,
          ),
        );
      }
    }
    _writeSpans(athlete, [...out, span]);
    // XC-TAUSCH-1: a period decides its days; a swap with one of them ends.
    for (var d = span.from; !span.to.isBefore(d); d = d.addDays(1)) {
      if (swapOn(athlete, d) != null) unswap(athlete, d);
    }
    // An earlier single-sport choice would hide the period's sports.
    for (var d = span.from; !span.to.isBefore(d); d = d.addDays(1)) {
      if (chosenModality(athlete, d) case final m?
          when span.modalities.isNotEmpty && !span.modalities.contains(m)) {
        chooseModality(athlete, d, null);
      }
    }
  }

  /// XC-TAUSCH-1: swapped days (Samstag ↔ Sonntag), one key per profile.
  List<DaySwap> swaps(String athlete) =>
      DaySwap.decodeAll(platform.appState(_swapsKey(athlete)));

  static String _swapsKey(String athlete) => 'xc.swaps.$athlete';

  /// The swap [day] belongs to, if any.
  DaySwap? swapOn(String athlete, CalendarDay day) =>
      swaps(athlete).where((s) => s.involves(day)).firstOrNull;

  /// Saves [swap]; an earlier swap of one of its days ends. Only the last
  /// [keptSwaps] swaps are kept (older weeks are over).
  void saveSwap(String athlete, DaySwap swap) => _writeSwaps(athlete, [
    for (final s in swaps(athlete))
      if (!s.involves(swap.a) && !s.involves(swap.b)) s,
    swap,
  ]);

  /// Ends the swap of [day]: both days get their own plan back.
  void unswap(String athlete, CalendarDay day) => _writeSwaps(athlete, [
    for (final s in swaps(athlete))
      if (!s.involves(day)) s,
  ]);

  static const keptSwaps = 30;

  void _writeSwaps(String athlete, List<DaySwap> list) {
    platform.setAppState(
      key: _swapsKey(athlete),
      value: DaySwap.encodeAll(
        list.length > keptSwaps ? list.sublist(list.length - keptSwaps) : list,
      ),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// Puts the periods back as they were (undo of [saveSpan]).
  void restoreSpans(String athlete, List<PlanSpan> list) =>
      _writeSpans(athlete, [...list]);

  /// XC-KRANK-1: illness episodes, oldest first; one key per profile, so
  /// they sync with it.
  List<IllnessEpisode> illnesses(String athlete) =>
      IllnessEpisode.decodeAll(platform.appState(_illnessKey(athlete)));

  static String _illnessKey(String athlete) => 'xc.illness.$athlete';

  /// The episode still open (ill now), if any.
  IllnessEpisode? openIllness(String athlete) =>
      illnesses(athlete).where((e) => e.open).lastOrNull;

  /// Ill from [day] on; [systemic]: fever, aching limbs or complaints below
  /// the neck. An open episode is replaced (the answer may change).
  void startIllness(String athlete, CalendarDay day, {required bool systemic}) {
    final open = openIllness(athlete);
    restoreIllnesses(athlete, [
      for (final e in illnesses(athlete))
        if (e.id != open?.id) e,
      IllnessEpisode(
        id: open?.id ?? 'krank-${day.key}',
        from: open?.from ?? day,
        systemic: systemic,
      ),
    ]);
  }

  /// «Wieder gesund» on [today]: the open episode ends yesterday; free of
  /// symptoms from today. Ill since today: the episode goes.
  void endIllness(String athlete, CalendarDay today) {
    final out = <IllnessEpisode>[];
    for (final e in illnesses(athlete)) {
      if (!e.open) {
        out.add(e);
      } else if (e.from.isBefore(today)) {
        out.add(e.copyWith(to: today.addDays(-1)));
      }
    }
    restoreIllnesses(athlete, out);
  }

  void removeIllness(String athlete, String id) => restoreIllnesses(athlete, [
    for (final e in illnesses(athlete))
      if (e.id != id) e,
  ]);

  void restoreIllnesses(String athlete, List<IllnessEpisode> list) {
    platform.setAppState(
      key: _illnessKey(athlete),
      value: IllnessEpisode.encodeAll(
        [...list]..sort((a, b) => a.from.compareTo(b.from)),
      ),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  void removeSpan(String athlete, String id) => _writeSpans(athlete, [
    for (final s in spans(athlete))
      if (s.id != id) s,
  ]);

  void _writeSpans(String athlete, List<PlanSpan> list) {
    platform.setAppState(
      key: _spansKey(athlete),
      value: PlanSpan.encodeAll(list..sort((a, b) => a.from.compareTo(b.from))),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// The weekly volume the athlete set (Einstellungen › Trainingswoche),
  /// null: not set. One place: the athlete profile.
  int? ownWeeklyMinutes(String athlete) =>
      switch (AthleteProfileRepository(db).load(athlete).weeklyHoursMax) {
        final h? when h > 0 => (h * 60).round(),
        _ => null,
      };

  void setOwnWeeklyMinutes(String athlete, int? minutes) {
    final repo = AthleteProfileRepository(db);
    final p = repo.load(athlete);
    repo.save(
      AthleteProfile(
        athleteId: athlete,
        weeklyHoursMax: minutes == null || minutes <= 0 ? null : minutes / 60,
        trainingYears: p.trainingYears,
        sports: p.sports,
        devices: p.devices,
        limitations: p.limitations,
        preferences: p.preferences,
      ),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    _sollMemo.remove(athlete);
    today.invalidate(athlete);
  }

  /// Wish for a lot of classic skiing this season; replans the days ahead.
  bool classicPreferred(String athlete) =>
      platform.appState('xc.pref.$athlete.classic') == '1';

  void setClassicPreferred(String athlete, bool value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.classic',
      value: value ? '1' : '0',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-OHNEUHR-1: a period trained without a watch (Trainingswoche ›
  /// Ohne Uhr trainiert); null: none.
  UntrackedTraining? untracked(String athlete) =>
      UntrackedTraining.decode(platform.appState('xc.pref.$athlete.untracked'));

  void setUntracked(String athlete, UntrackedTraining? value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.untracked',
      value: value?.encode() ?? '',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    _sollMemo.remove(athlete);
    today.invalidate(athlete);
  }

  /// XC-MODELL-1: the intensity model the athlete chose.
  IntensityChoice intensityChoice(String athlete) => IntensityChoice.parse(
    platform.appState('xc.pref.$athlete.intensityModel'),
  );

  void setIntensityChoice(String athlete, IntensityChoice value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.intensityModel',
      value: value.name,
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-LAUFHART-1: false – no hard sessions on foot; default true (the
  /// coach decides from the running of the weeks before).
  bool hardOnFoot(String athlete) =>
      platform.appState('xc.pref.$athlete.hardOnFoot') != 'off';

  void setHardOnFoot(String athlete, bool value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.hardOnFoot',
      value: value ? '' : 'off',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-MODELL-2: the athlete's own split (middle, top in %); null: ramp.
  ({int mid, int high})? intensitySplit(String athlete) {
    final v = platform.appState('xc.pref.$athlete.intensitySplit')?.split('/');
    if (v == null || v.length != 2) return null;
    final mid = int.tryParse(v[0]), high = int.tryParse(v[1]);
    if (mid == null || high == null) return null;
    return (mid: mid, high: high);
  }

  void setIntensitySplit(String athlete, ({int mid, int high})? value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.intensitySplit',
      value: value == null ? '' : '${value.mid}/${value.high}',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-KONTROLLE-1: device and steps of the control test.
  ControlTestSetup controlTestSetup(String athlete) => ControlTestSetup.decode(
    platform.appState('xc.pref.$athlete.controlTest'),
  );

  void setControlTestSetup(String athlete, ControlTestSetup value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.controlTest',
      value: value.encode(),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// The entered control tests, oldest first.
  List<ControlTestResult> controlTests(String athlete) =>
      ControlTestResult.decodeAll(
        platform.appState('xc.pref.$athlete.controlTests'),
      );

  /// Adds [result]; one per day (a second entry replaces the first).
  void saveControlTest(String athlete, ControlTestResult result) {
    final all = [
      for (final r in controlTests(athlete))
        if (r.day != result.day) r,
      result,
    ];
    _writeControlTests(athlete, all);
  }

  void deleteControlTest(String athlete, CalendarDay day) =>
      _writeControlTests(athlete, [
        for (final r in controlTests(athlete))
          if (r.day != day) r,
      ]);

  void _writeControlTests(String athlete, List<ControlTestResult> all) {
    platform.setAppState(
      key: 'xc.pref.$athlete.controlTests',
      value: ControlTestResult.encodeAll(all),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-SCHWELLE-1: the threshold field tests taken over, oldest first.
  List<ThresholdFieldResult> fieldTests(String athlete) =>
      ThresholdFieldResult.decodeAll(
        platform.appState('xc.pref.$athlete.fieldTests'),
      );

  /// Takes [result] over; one per day and sport (a second replaces it).
  void saveFieldTest(String athlete, ThresholdFieldResult result) =>
      _writeFieldTests(athlete, [
        for (final r in fieldTests(athlete))
          if (r.day != result.day || r.sport != result.sport) r,
        result,
      ]);

  void deleteFieldTest(String athlete, ThresholdFieldResult result) =>
      _writeFieldTests(athlete, [
        for (final r in fieldTests(athlete))
          if (r.day != result.day || r.sport != result.sport) r,
      ]);

  void _writeFieldTests(String athlete, List<ThresholdFieldResult> all) {
    platform.setAppState(
      key: 'xc.pref.$athlete.fieldTests',
      value: ThresholdFieldResult.encodeAll(all),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// XC-SCHWELLE-1: the athlete's own answer to «Laktatmessgerät
  /// vorhanden»; null: not set.
  bool? lactateDeviceSetting(String athlete) =>
      switch (platform.appState('xc.pref.$athlete.lactateDevice')) {
        'yes' => true,
        'no' => false,
        _ => null,
      };

  /// Whether the athlete can measure lactate: the own setting, else a
  /// lactate sample in the last [Equipment.evidenceDays] days.
  bool lactateDevice(String athlete, {DateTime? now}) {
    final own = lactateDeviceSetting(athlete);
    if (own != null) return own;
    final since = (now ?? clock.now())
        .subtract(const Duration(days: Equipment.evidenceDays))
        .toUtc()
        .microsecondsSinceEpoch;
    // A step test with lactate, or a lactate sample taken in training.
    return db.raw.select(
          'SELECT 1 FROM lactate_sample s JOIN performance_test p '
          'ON p.id = s.test_id WHERE p.athlete_id = ? '
          'AND s.sampled_at_utc_us >= ? LIMIT 1',
          [athlete, since],
        ).isNotEmpty ||
        currentScoutSamples(
          this,
          athlete,
        ).any((d) => ((d['sampledAtUs'] as int?) ?? 0) >= since);
  }

  void setLactateDevice(String athlete, bool? value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.lactateDevice',
      value: switch (value) {
        true => 'yes',
        false => 'no',
        null => '',
      },
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  final _cycleCache = <String, (DateTime, CycleContext)>{};

  /// Forget the cached cycle context after new cycle data.
  void cycleChanged(String athlete) {
    _cycleCache.remove(athlete);
    today.invalidate(athlete);
  }

  /// Cycle-aware planning (XC-ZYKLUS-1); on by default, the athlete can
  /// switch it off.
  bool cycleAdapt(String athlete) =>
      platform.appState('xc.pref.$athlete.cycleAdapt') != '0';

  void setCycleAdapt(String athlete, bool value) {
    platform.setAppState(
      key: 'xc.pref.$athlete.cycleAdapt',
      value: value ? '1' : '0',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    today.invalidate(athlete);
  }

  /// Predicted cycle day and phase of [day] for a natural cycle with
  /// tracking on; null otherwise. Projects the last period forward with the
  /// typical cycle length.
  ({int day, String phase, bool predicted})? cycleOn(
    String athlete,
    CalendarDay day,
  ) {
    final cached = _cycleCache[athlete];
    final ctx =
        cached != null &&
            clock.now().difference(cached.$1).abs() <
                const Duration(seconds: 30)
        ? cached.$2
        : (_cycleCache[athlete] = (
            clock.now(),
            state.buildFemaleAthleteContext(athleteId: athlete).cycleContext,
          )).$2;
    if (!ctx.isTrackingActive ||
        ctx.hormonalStatus != HormonalStatus.naturalCycle) {
      return null;
    }
    final start = ctx.lastBleedingStart;
    if (start == null) return null;
    final length = (ctx.averageCycleLengthDays ?? 28).round().clamp(21, 40);
    final since = CalendarDay(
      start.year,
      start.month,
      start.day,
    ).daysUntil(day);
    if (since < 0) return null;
    final n = since % length + 1;
    final phase = n <= 5
        ? 'Menstruation'
        : n <= length - 15
        ? 'Follikelphase'
        : n <= length - 12
        ? 'um den Eisprung'
        : n <= length - 4
        ? 'Lutealphase'
        : 'vor der Menstruation';
    return (day: n, phase: phase, predicted: since >= length);
  }

  XcModality? chosenModality(String athlete, CalendarDay day) {
    final key = platform.appState('xc.choice.$athlete.${day.key}');
    return XcModality.values.where((m) => m.key == key).firstOrNull;
  }

  /// Ein Rechenweg je Athlet: Zustand, Limiter, Prognosestatus, Plan.
  late final model = AthleteModelService(database: db, today: today);
  late final onboarding = AthleteOnboarding(db);

  /// Weekly volume for the planner. XC-UMFANG-4: the athlete decides – a
  /// volume set in Einstellungen › Trainingswoche is the volume, also above
  /// the Soll of the target time (Jan, 29.11.2026: «das was du machst ist
  /// eine Empfehlung, aber wenn ich das will, kann ich auch mehr»). Without
  /// an own volume the Soll from the goal (XC-SOLL-1) applies.
  ({int? minutes, String? label}) weeklyVolume(String athlete) {
    final own = ownWeeklyMinutes(athlete);
    if (own != null) return (minutes: own, label: null);
    final g = goalWeeklyMinutes(athlete);
    if (g == null) return (minutes: null, label: null);
    String h(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
    if (g.outOfReach) {
      return (
        minutes: g.minutes,
        label:
            'Das Beste, was deine Woche hergibt (Zielzeit außer Reichweite, '
            'realistisch ${raceTimeText(g.forecastSeconds)}; Ist '
            '${h(g.currentHours)} h)',
      );
    }
    return (
      minutes: g.minutes,
      label:
          'Das Soll für deine Zielzeit (${h(g.requiredHours)} h/Woche nötig, '
          'Ist ${h(g.currentHours)} h)',
    );
  }

  final _sollMemo = <String, GoalSoll?>{};

  /// «2:34 h» for a race time.
  static String raceTimeText(int seconds) {
    final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60;
    return '$h:${m.toString().padLeft(2, '0')} h';
  }

  /// Per athlete: the last [goalWeeklyMinutes] found the target time out of
  /// reach even with 20 h.
  final _outOfReach = <String, bool>{};

  /// XC-SOLL-1 · Soll aus dem Ziel: the weekly minutes with which the race
  /// forecast ([goalOutlookSource], Tanda 2011 volume–performance relation
  /// with Banister adaptation) reaches the target time, never below the
  /// current weekly volume (holding it costs nothing, and less volume would
  /// only lower the forecast). Null without a goal with target time, without
  /// a race-like effort as form basis.
  ///
  /// XC-SOLL-2: out of reach even with 20 h, the goal still steers: the
  /// Soll is the time the week offers (the forecast trains with it, Tanda
  /// 2011: more volume, faster, with diminishing returns), never below the
  /// current volume; the ramp and the deload weeks still apply. The
  /// forecast with it is the realistic time, shown instead of the target.
  GoalSoll? goalWeeklyMinutes(String athlete, {DateTime? now}) {
    final moment = now ?? clock.now();
    final day = CalendarDay.ofLocal(moment);
    final key = '$athlete|${day.key}|${today.generation(athlete)}';
    if (_sollMemo.containsKey(key)) return _sollMemo[key];
    _sollMemo.removeWhere((k, _) => k.startsWith('$athlete|'));
    final goal = TrainingGoal.primary(
      goals
          .goalsOf(athlete)
          .where((g) => g.day == null || !g.day!.isBefore(day)),
      day,
    );
    GoalSoll? result;
    _outOfReach[athlete] = false;
    if (goal?.targetSeconds != null) {
      final o = goalOutlookSource(this, athlete, now: moment)(
        goal!,
        goals.availabilityOf(athlete) ?? WeeklyAvailability.standard,
        goal.targetSeconds,
      );
      _outOfReach[athlete] = o?.targetOutOfReach ?? false;
      final required = o?.requiredWeeklyHours;
      if (o != null && required != null) {
        final current = o.currentWeeklyHours;
        final hours = required > current ? required : current;
        result = (
          minutes: (hours * 60).round(),
          requiredHours: required,
          currentHours: current,
          outOfReach: false,
          forecastSeconds: o.raceDay.seconds,
        );
      } else if (o != null &&
          o.targetOutOfReach &&
          // Nothing to steer when the week offers no more than the Ist: the
          // planner's own ramp from the last four weeks applies (XC-GATE-4).
          o.plannedWeeklyHours > o.currentWeeklyHours) {
        final current = o.currentWeeklyHours;
        final hours = o.plannedWeeklyHours > current
            ? o.plannedWeeklyHours
            : current;
        result = (
          minutes: (hours * 60).round(),
          requiredHours: hours,
          currentHours: current,
          outOfReach: true,
          forecastSeconds: o.raceDay.seconds,
        );
      }
    }
    return _sollMemo[key] = result;
  }

  late final today = CanonicalTodayService(
    stateService: state,
    goalRepository: goals,
    planRepository: plans,
    storage: storage,
    ruleRepository: rules,
    // Eigenes Wochenbudget hat Vorrang; sonst die Obergrenze aus dem Profil.
    // XC-SOLL-1: with a target time the goal sets the volume (Soll), the
    // budget stays the ceiling.
    weeklyBudgetOf: (athlete) => weeklyVolume(athlete).minutes,
    weeklyBudgetLabelOf: (athlete) => weeklyVolume(athlete).label,
    ownVolumeOf: (athlete) => ownWeeklyMinutes(athlete) != null,
    dayOverrideOf: spanOn,
    illnessOf: illnesses,
    swapsOf: swaps,
    modalityChoiceOf: (athlete, day) {
      final key = platform.appState('xc.choice.$athlete.${day.key}');
      return XcModality.values.where((m) => m.key == key).firstOrNull;
    },
    classicPreferredOf: classicPreferred,
    untrackedOf: untracked,
    intensityChoiceOf: intensityChoice,
    intensitySplitOf: intensitySplit,
    hardOnFootOf: hardOnFoot,
    measuredZonesOf: (athlete, to, days) {
      final z = MeasuredZones.of(this, athlete, to: to, days: days);
      return z.total <= 0 ? null : z.shares;
    },
    lactateDeviceOf: lactateDevice,
    fieldTestsOf: fieldTests,
    controlTestOf: (athlete) {
      final results = controlTests(athlete);
      return ControlTestPlan(
        setup: controlTestSetup(athlete),
        lastDone: results.lastOrNull?.day,
        results: results,
      );
    },
    cycleOf: (athlete, day) =>
        cycleAdapt(athlete) ? cycleOn(athlete, day)?.day : null,
    ercolinaMinutesOf: ercolinaMinutes,
    diagonalMinutesOf: diagonalMinutes,
    weakSideOf: weakSide,
    snowMinutesOf: snowMinutes,
    equipmentOf: (athlete) {
      final has = equipment(athlete);
      return (
        on: {for (final e in has) ...e.modalities},
        off: {
          for (final e in Equipment.values)
            if (!has.contains(e)) ...e.modalities,
        },
      );
    },
    // XC-EINST-1: the fallback pool of a day whose sports all drop out –
    // the athlete's equipment (Sportarten & Geräte), no longer a separate
    // profile list of sports.
    profileModalitiesOf: (athlete) => {
      for (final e in equipment(athlete)) ...e.modalities,
      // XC-FRISCH-1: and the sports the athlete trains (history).
      ...historySports(athlete),
    },
    minuteCapsOf: (athlete) {
      final bike = int.tryParse(
        platform.appState('xc.limit.$athlete.cyclingMinutes') ?? '',
      );
      return {XcModality.cycling: ?bike};
    },
    recoveryOf: (athlete, day) {
      final garmin = GarminArchive(this, athlete);
      return ObjectiveRecoveryContext.fromSeries(
        hrvMs: HealthMeasure.hrv.series(garmin, day, days: 63),
        restingHeartRate: HealthMeasure.pulse.series(garmin, day, days: 29),
        sleepSeconds: HealthMeasure.sleep.series(garmin, day, days: 29),
      );
    },
    recoveryHistoryOf: (athlete, end, days) {
      final garmin = GarminArchive(this, athlete);
      return (
        hrvMs: HealthMeasure.hrv.series(garmin, end, days: days),
        restingHr: HealthMeasure.pulse.series(garmin, end, days: days),
      );
    },
  );

  List<AthleteSummary> get athletes => platform
      .visibleAthleteSummaries(userId: owner, organizationId: organization)
      .where(
        (a) =>
            privateProfiles.containsKey(a.id) ||
            platform.appState('xc.profile.${a.id}.enabled') == '1',
      )
      .toList();

  void createProfiles({Map<String, String> profiles = privateProfiles}) {
    final now = clock.now().microsecondsSinceEpoch;
    db.transaction(() {
      final exists = db.raw.select('SELECT 1 FROM organization WHERE id = ?', [
        organization,
      ]).isNotEmpty;
      if (exists) {
        _createAthletes(profiles, now);
        return;
      }
      platform.createOrganization(
        id: organization,
        name: 'XC Ski Coach',
        kind: OrganizationKind.private,
        nowUtcUs: now,
      );
      platform.createUser(
        id: owner,
        displayName: 'Privater Coach',
        nowUtcUs: now,
      );
      platform.grantMembership(
        id: 'xc-owner',
        organizationId: organization,
        userId: owner,
        role: PlatformRole.admin,
        nowUtcUs: now,
      );
      _createAthletes(profiles, now);
    });
  }

  void _createAthletes(Map<String, String> profiles, int now) {
    for (final a in profiles.entries) {
      platform.createAthlete(
        id: a.key,
        organizationId: organization,
        name: a.value,
        nowUtcUs: now,
      );
      if (!privateProfiles.containsKey(a.key))
        platform.setAppState(
          key: 'xc.profile.${a.key}.enabled',
          value: '1',
          nowUtcUs: now,
        );
    }
  }

  /// Ein neuer Nutzer ohne Profil durchläuft die Einrichtung. Bestehende
  /// Archive (Jan, Karina oder früher eingerichtete Profile) nie.
  bool get needsOnboarding => athletes.isEmpty;

  /// Legt das Profil aus der Einrichtung an, samt Ziel und Wochenzeiten
  /// (Ruhetage als [WeekdayAvailability.restDay]). Gibt die Profil-Id zurück.
  String completeOnboarding(OnboardingData data, {int? nowUtcUs}) {
    final now = nowUtcUs ?? clock.now().microsecondsSinceEpoch;
    final id = 'athlete-$now';
    db.transaction(() {
      createProfiles(profiles: {id: data.name.trim()});
      final goal = data.goal;
      if (goal != null) {
        goals.saveGoal(
          TrainingGoal(
            id: 'goal-$now',
            name: goal.name,
            kind: goal.kind,
            priority: GoalPriority.a,
            day: goal.day,
            modality: goal.modality,
            distanceKm: goal.distanceKm,
            targetSeconds: goal.targetSeconds,
          ),
          id: 'goal-$now',
          organizationId: organization,
          athleteId: id,
          nowUtcUs: now,
        );
      }
      goals.saveAvailability(
        data.availability,
        organizationId: organization,
        athleteId: id,
        nowUtcUs: now,
      );
      platform.setAppState(key: 'xc.active', value: id, nowUtcUs: now);
    });
    return id;
  }

  void importFit(String athlete, ExternalActivityImport fit) {
    final now = clock.now().microsecondsSinceEpoch;
    db.transaction(() {
      final result = ActivityImportRepository(db).write(
        fit,
        organizationId: organization,
        athleteId: athlete,
        actorUserId: owner,
        importedAtUtcUs: now,
      );
      if (result.athleteId != athlete) {
        throw StateError('Diese FIT-Datei gehört bereits zum anderen Profil.');
      }
      storage.saveNormalizedSession(
        ExternalActivityAdapter.toNormalized(fit, athleteId: athlete),
        nowUtcUs: now,
      );
    });
    today.invalidate(athlete);
  }
}

/// Creates a consistent private snapshot including committed WAL transactions.
/// Publish the finished file only after validation. The caller holds the
/// first-run lock and has not created a live coach database yet.
///
/// [withPrivateProfiles] decides whether a fresh archive starts with the
/// built-in profiles. A new user starts without, and the app's onboarding
/// creates their profile.
void initializeArchive(
  String destination,
  String? source, {
  bool withPrivateProfiles = true,
}) {
  final target = File(destination);
  final lock = File('$destination.lock').openSync(mode: FileMode.append);
  try {
    lock.lockSync(FileLock.exclusive);
    if (target.existsSync()) {
      throw StateError('An diesem Ort existiert bereits ein Trainingsarchiv.');
    }
    final staging = target.parent.createTempSync('xc-archive-');
    try {
      final path = '${staging.path}/coach.db';
      if (source != null) {
        copyGiuliaTrainingArchive(
          source,
          path,
          allowedAthletes: privateProfiles.keys.toSet(),
        );
      }
      final db = GiuliaDatabase.open(path);
      try {
        final store = CoachStore(db);
        if (source == null) {
          store.createProfiles(
            profiles: withPrivateProfiles ? privateProfiles : const {},
          );
        } else {
          if (store.athletes.length != privateProfiles.length) {
            throw const FormatException(
              'Im Archiv fehlen die historischen Profile des Archivs.',
            );
          }
          if (db.raw.select('PRAGMA quick_check').single.values.single !=
              'ok') {
            throw const FormatException('Archivprüfung fehlgeschlagen.');
          }
        }
        final checkpoint = db.raw
            .select('PRAGMA wal_checkpoint(TRUNCATE)')
            .single;
        if (checkpoint['busy'] != 0 ||
            checkpoint['log'] != checkpoint['checkpointed']) {
          throw StateError(
            'Das Trainingsarchiv konnte nicht vollständig gesichert werden.',
          );
        }
        // Publish a portable single-file checkpoint. The next ordinary app
        // connection re-enables WAL after the file is in its final location.
        final mode = db.raw
            .select('PRAGMA journal_mode=DELETE')
            .single
            .values
            .single;
        if (mode != 'delete') {
          throw StateError(
            'Das Trainingsarchiv konnte nicht als Einzeldatei gesichert werden.',
          );
        }
      } finally {
        db.dispose();
      }
      File(path).renameSync(destination);
    } finally {
      staging.deleteSync(recursive: true);
    }
  } finally {
    lock.closeSync();
  }
}

/// Was die Einrichtung erfasst.
class OnboardingData {
  const OnboardingData({
    required this.name,
    required this.availability,
    this.goal,
  });

  final String name;
  final WeeklyAvailability availability;
  final OnboardingGoal? goal;
}

class OnboardingGoal {
  const OnboardingGoal({
    required this.name,
    required this.modality,
    this.kind = GoalKind.race,
    this.day,
    this.distanceKm,
    this.targetSeconds,
  });

  final String name;
  final TrainingModality modality;
  final GoalKind kind;
  final CalendarDay? day;
  final double? distanceKm;
  final int? targetSeconds;
}

/// XC-SOLL-1/2 · The weekly volume the goal sets. [outOfReach]: the target
/// time is out of reach even with 20 h, the Soll is the time the week
/// offers and [forecastSeconds] the realistic race time with it.
typedef GoalSoll = ({
  int minutes,
  double requiredHours,
  double currentHours,
  bool outOfReach,
  int forecastSeconds,
});
