import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/training_need/training_need_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/availability_context.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/device_day_reader.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/elite_analysis_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

// Software-Tests der Belastungsabdeckung: Sensorlücke ≠ Trainingslücke,
// gerätebeobachtete trainingsfreie Tage, Athletentrennung beim Lesen.

const _athlete = 'coverage_test';
const _physiology = AthletePhysiologyState(
  maxHeartRateBpm: 190,
  restingHeartRateBpm: 50,
);

NormalizedSession _ercolina(
  String id,
  DateTime at,
  int minutes, {
  double? hr,
}) => NormalizedSession(
  id: id,
  athleteId: _athlete,
  source: NormalizedSessionSource.ercolina,
  sourceId: id,
  startedAtUtcUs: at.microsecondsSinceEpoch,
  durationSeconds: minutes * 60,
  movingTimeSeconds: minutes * 60,
  modality: XcModality.ercolinaDoublePoling,
  isIndoor: true,
  title: 'Ercolina $id',
  internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
);

void main() {
  const builder = XCAthleteStateBuilder();
  final asOf = DateTime(2026, 11, 28, 12).toUtc();
  DateTime daysAgo(int d) => DateTime(2026, 11, 28 - d, 9).toUtc();

  group('Sensorlücke statt Trainingslücke', () {
    test('HF-lose Einheit wird aus persönlicher Referenz geschätzt', () {
      final sessions = [
        for (final d in [20, 15, 10])
          _ercolina('ref$d', daysAgo(d), 30, hr: 140),
        _ercolina('nohr', daysAgo(2), 20),
      ];
      final state = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
      );
      final load = state.trainingLoad;
      expect(load.imputedTrimpDays28d, 1);
      expect(load.unmeasuredTrainingDays28d, 0);
      // Gemessen: nur die drei HF-Einheiten; die Schätzung zählt getrennt.
      expect(load.measuredLoadDays28d, 3);
      // Das Fenster beginnt am ersten Trainingstag (vor 20 Tagen): 21 Tage.
      expect(load.measuredCoverageRatio28d, closeTo(3 / 21, 1e-9));
      expect(
        load.dataCoverageRatio28d,
        greaterThan(load.measuredCoverageRatio28d),
      );
      expect(
        load.trimpPerMinuteReference[XcModality.ercolinaDoublePoling.name],
        isNotNull,
      );
      expect(state.dataCoverage.imputedLoadDays28d, 1);
      final day = load.banisterTrimpSeries!.states.firstWhere(
        (s) => s.date.year == 2026 && s.date.month == 11 && s.date.day == 26,
      );
      expect(day.dailyLoad, greaterThan(0));
    });

    test('Ohne drei HF-Referenzen bleibt die Last unbekannt', () {
      final sessions = [
        _ercolina('ref', daysAgo(10), 30, hr: 140),
        _ercolina('nohr', daysAgo(2), 20),
      ];
      final state = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
      );
      expect(state.trainingLoad.imputedTrimpDays28d, 0);
      expect(state.trainingLoad.unmeasuredTrainingDays28d, 1);
      expect(state.dataCoverage.observedTrainingDays28d, 2);
    });
  });

  group('Gerätebeobachtete trainingsfreie Tage', () {
    test('erhöhen die Abdeckung und werden getrennt ausgewiesen', () {
      final sessions = [
        for (var d = 1; d <= 27; d += 2)
          _ercolina('s$d', daysAgo(d), 30, hr: 140),
      ];
      final restDays = {
        for (var d = 0; d <= 27; d += 2) DateTime(2026, 11, 28 - d),
      };
      final without = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
      );
      final withDevice = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
        deviceObservedRestDays: restDays,
      );
      expect(without.trainingLoad.dataCoverageRatio28d, lessThan(0.8));
      expect(withDevice.trainingLoad.dataCoverageRatio28d, greaterThan(0.95));
      expect(withDevice.dataCoverage.deviceObservedRestDays28d, 14);
      // Uhr-Ruhetage sind abgeleitet und erhöhen die gemessene Abdeckung nicht.
      expect(withDevice.trainingLoad.derivedRestDays28d, 14);
      expect(
        withDevice.trainingLoad.measuredCoverageRatio28d,
        without.trainingLoad.measuredCoverageRatio28d,
      );
      expect(withDevice.dataCoverage.confirmedRestDays28d, 0);
    });

    test('Trainingstag bleibt Trainingstag, auch wenn die Uhr Ruhe meldet', () {
      final state = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: [_ercolina('s', daysAgo(3), 30, hr: 140)],
        physiology: _physiology,
        deviceObservedRestDays: {DateTime(2026, 11, 25)},
      );
      expect(state.dataCoverage.deviceObservedRestDays28d, 0);
      expect(state.dataCoverage.observedTrainingDays28d, 1);
    });
  });

  group('Garmin-Tagesreader', () {
    late GiuliaDatabase db;
    setUp(() => db = GiuliaDatabase.inMemory());
    tearDown(() => db.dispose());

    void put(String athlete, String day, String json) => db.raw.execute(
      'INSERT INTO app_state(key, value, updated_at_utc_us) VALUES (?, ?, 0)',
      ['xc.personal.$athlete.day.$day.summary', json],
    );

    test('liest nur ruhige getragene Tage des angefragten Athleten', () {
      put(
        _athlete,
        '2026-11-24',
        '{"includesWellnessData":true,"includesActivityData":false,'
            '"moderateIntensityMinutes":0,"vigorousIntensityMinutes":0}',
      );
      put(
        _athlete,
        '2026-11-25',
        '{"includesWellnessData":true,"includesActivityData":false,'
            '"moderateIntensityMinutes":30,"vigorousIntensityMinutes":20}',
      );
      put(
        _athlete,
        '2026-11-26',
        '{"includesWellnessData":true,"includesActivityData":true,'
            '"moderateIntensityMinutes":0,"vigorousIntensityMinutes":0}',
      );
      put(
        'other',
        '2026-11-27',
        '{"includesWellnessData":true,"includesActivityData":false,'
            '"moderateIntensityMinutes":0,"vigorousIntensityMinutes":0}',
      );
      final days = readDeviceObservedRestDays(
        db,
        athleteId: _athlete,
        asOf: asOf,
      );
      expect(days, {DateTime(2026, 11, 24)});
    });
  });

  test('Fehlende HF-Daten erzwingen keinen Ruhetag', () {
    final sessions = [
      for (var d = 1; d <= 20; d += 2) _ercolina('nohr$d', daysAgo(d), 30),
    ];
    final state = builder.buildState(
      athleteId: _athlete,
      asOf: asOf,
      sessions: sessions,
    );
    final needs = const TrainingNeedEngine().evaluate(state: state);
    final decision = const DailyDecisionEngine().decide(
      state: state,
      needResult: needs,
      availability: DayAvailability(date: asOf, availableMinutes: 60),
    );
    expect(decision.actionType, isNot(CoachingActionType.restDay));
    expect(decision.prescribedWorkout, isNotNull);
  });

  test('überwiegend geschätzte Last: HF-Gurt in der betroffenen Sportart', () {
    final sessions = [
      for (final d in [25, 22, 19]) _ercolina('ref$d', daysAgo(d), 30, hr: 140),
      for (var d = 1; d <= 18; d += 1) _ercolina('nohr$d', daysAgo(d), 25),
    ];
    final state = builder.buildState(
      athleteId: _athlete,
      asOf: asOf,
      sessions: sessions,
      physiology: _physiology,
    );
    expect(state.trainingLoad.measuredCoverageRatio28d, lessThan(0.5));
    expect(
      state.trainingLoad.hrMissingDaysByModality28d[XcModality
          .ercolinaDoublePoling
          .label],
      18,
    );
    final need = const TrainingNeedEngine()
        .evaluate(state: state)
        .informationNeeds
        .singleWhere((n) => n.id == 'info_hr_coverage');
    expect(need.reasons.last, contains(XcModality.ercolinaDoublePoling.label));
  });
}
