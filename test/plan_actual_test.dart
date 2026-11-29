import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/plan_actual.dart';

const _jan = 'own-athlete';

NormalizedSession _session(
  String id,
  DateTime start,
  int minutes, {
  NormalizedSessionSource source = NormalizedSessionSource.ercolina,
  XcModality modality = XcModality.ercolinaDoublePoling,
}) => NormalizedSession(
  id: id,
  athleteId: _jan,
  source: source,
  sourceId: id,
  startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
  durationSeconds: minutes * 60,
  movingTimeSeconds: minutes * 60,
  modality: modality,
  isIndoor: true,
  title: id,
  dataQuality: const SessionDataQuality(confidence: 1),
);

void main() {
  test('short recordings form one unit; a later session stays separate', () {
    final t = DateTime(2026, 11, 21, 12);
    final units = trainingUnits([
      _session('a', t, 12),
      _session('b', t.add(const Duration(minutes: 15)), 10),
      _session('c', t.add(const Duration(minutes: 30)), 14),
      _session('late', t.add(const Duration(hours: 4)), 40),
    ]);
    expect(units, hasLength(2));
    expect(units.first.records.map((r) => r.id), ['a', 'b', 'c']);
    expect(units.first.movingMinutes, 36);
    expect(units.last.records.single.id, 'late');
  });

  test('day states separate done, partial, skipped, no record and rest', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: const CalendarDay(2027, 1, 30),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: DateTime(2026, 11, 16).microsecondsSinceEpoch,
    );
    // Without history the progression cap starts at 150 min; this test is
    // about day states, not volume.
    s.rules.save(
      _jan,
      s.rules.rulesOf(_jan).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: DateTime(2026, 11, 16).microsecondsSinceEpoch,
    );
    final first = DateTime(2026, 11, 16, 8);
    final plan = s.plan.days(_jan, now: first);
    final training = plan.where((d) => d.kind == PlanDayKind.training).toList();
    final rest = plan.where((d) => d.isRest).toList();
    expect(training.length, greaterThanOrEqualTo(3));

    DateTime at(CalendarDay d) => DateTime(d.year, d.month, d.day, 17);
    // The planned sport, so a session counts as that plan's training.
    XcModality sportOf(PlanDay d) {
      final m = (d.modality ?? '').toLowerCase();
      if (m.contains('ercolina')) return XcModality.ercolinaDoublePoling;
      if (m.contains('langlauf')) return XcModality.skiSkating;
      if (m.contains('rad')) return XcModality.cycling;
      return XcModality.running;
    }

    final done = training[0], partial = training[1];
    s.storage.saveNormalizedSession(
      _session('full', at(done.day), done.minutes, modality: sportOf(done)),
      nowUtcUs: 1,
    );
    s.storage.saveNormalizedSession(
      _session(
        'half',
        at(partial.day),
        partial.minutes ~/ 3,
        modality: sportOf(partial),
      ),
      nowUtcUs: 1,
    );
    // Another sport than planned on a further training day.
    final other = training.length > 4 ? training[4] : null;
    if (other != null) {
      s.storage.saveNormalizedSession(
        _session(
          'other',
          at(other.day),
          other.minutes,
          modality: sportOf(other) == XcModality.cycling
              ? XcModality.running
              : XcModality.cycling,
        ),
        nowUtcUs: 1,
      );
    }
    final skipped = training[2];
    GarminArchive(s, _jan).save(skipped.day.key, 'summary', {'steps': 4000});

    final week = planActual(
      s,
      _jan,
      CalendarDay.ofLocal(first),
      days: 14,
      now: DateTime(2026, 11, 30, 23),
    );
    DayState stateOf(CalendarDay d) => week.firstWhere((e) => e.day == d).state;
    expect(stateOf(done.day), DayState.done);
    expect(stateOf(partial.day), DayState.partial);
    expect(stateOf(skipped.day), DayState.skipped);
    if (other != null) expect(stateOf(other.day), DayState.different);
    if (training.length > 3 &&
        training[3].day.isBefore(const CalendarDay(2026, 11, 30))) {
      expect(stateOf(training[3].day), DayState.noRecord);
    }
    for (final r in rest.where(
      (r) => r.day.isBefore(const CalendarDay(2026, 11, 30)),
    )) {
      expect(stateOf(r.day), DayState.rest);
    }
    expect(
      week.firstWhere((e) => e.day == partial.day).lactate,
      isEmpty,
      reason: 'no sample is no sample, not 0 mmol/L',
    );
  });
}
