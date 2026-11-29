import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/training_goal_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/volume_performance_model.dart';

const _target = 2 * 3600 + 15 * 60; // 2:15:00

WeeklyAvailability _hoursPerWeek(double hours) {
  final perDay = (hours * 60 / 5).round();
  return WeeklyAvailability([
    for (var weekday = 1; weekday <= 7; weekday++)
      WeekdayAvailability(
        weekday: weekday,
        minutes: weekday <= 5 ? perDay : 120,
        modalities: const {TrainingModality.skiSkating},
        restDay: weekday > 5,
      ),
  ]);
}

void main() {
  const model = VolumePerformanceModel();

  group('VolumePerformanceModel', () {
    test('same hours keep the target time unchanged', () {
      final p = model.project(
        referenceSeconds: _target,
        referenceWeeklyHours: 6,
        plannedWeeklyHours: 6,
        weeksToRace: 12,
      )!;
      expect(p.isUnchanged, isTrue);
      expect(p.projectedSeconds, _target);
      expect(p.fastestSeconds, _target);
      expect(p.slowestSeconds, _target);
    });

    test('more hours make the target time faster, within a band', () {
      final p = model.project(
        referenceSeconds: _target,
        referenceWeeklyHours: 5,
        plannedWeeklyHours: 8,
        weeksToRace: 12,
      )!;
      expect(p.projectedSeconds, lessThan(_target));
      // 5 → 8 h über 12 Wochen: rund 4–5 % schneller, nicht 20 %.
      expect(p.relativeChange, closeTo(-0.048, 0.005));
      expect(p.fastestSeconds, lessThan(p.projectedSeconds));
      expect(p.slowestSeconds, greaterThan(p.projectedSeconds));
      expect(p.slowestSeconds, lessThan(_target));
      expect(p.evidence, VolumeProjectionEvidence.transferredDoseResponse);
    });

    test('each extra hour brings less than the one before', () {
      double gain(double from) => -model
          .project(
            referenceSeconds: _target,
            referenceWeeklyHours: from,
            plannedWeeklyHours: from + 1,
            weeksToRace: 52,
          )!
          .relativeChange;
      expect(gain(3), greaterThan(gain(8)));
      expect(gain(8), greaterThan(gain(14)));
      expect(gain(14), greaterThan(0));
    });

    test('the effect needs time: few weeks to the race change little', () {
      double change(double weeks) => model
          .project(
            referenceSeconds: _target,
            referenceWeeklyHours: 5,
            plannedWeeklyHours: 8,
            weeksToRace: weeks,
          )!
          .relativeChange;
      expect(change(2).abs(), lessThan(change(12).abs()));
      expect(change(12).abs(), lessThan(change(52).abs()));
      expect(change(0), 0);
    });

    test('moderate reduction keeps the possibility of no loss', () {
      final p = model.project(
        referenceSeconds: _target,
        referenceWeeklyHours: 8,
        plannedWeeklyHours: 5,
        weeksToRace: 10,
      )!;
      expect(p.evidence, VolumeProjectionEvidence.maintenanceRange);
      expect(p.fastestSeconds, _target);
      expect(p.projectedSeconds, greaterThan(_target));
      expect(p.slowestSeconds, greaterThan(p.projectedSeconds));
    });

    test('a long or drastic reduction costs time with a full band', () {
      final drastic = model.project(
        referenceSeconds: _target,
        referenceWeeklyHours: 9,
        plannedWeeklyHours: 2,
        weeksToRace: 10,
      )!;
      expect(
        drastic.evidence,
        VolumeProjectionEvidence.transferredDoseResponse,
      );
      expect(drastic.fastestSeconds, greaterThan(_target));

      final long = model.project(
        referenceSeconds: _target,
        referenceWeeklyHours: 8,
        plannedWeeklyHours: 5,
        weeksToRace: 30,
      )!;
      expect(long.evidence, VolumeProjectionEvidence.transferredDoseResponse);
      expect(long.fastestSeconds, greaterThan(_target));
    });

    test('hours beyond the model range do not keep shortening the time', () {
      double at(double hours) => model
          .project(
            referenceSeconds: _target,
            referenceWeeklyHours: 6,
            plannedWeeklyHours: hours,
            weeksToRace: 52,
          )!
          .relativeChange;
      expect(at(35), at(20));
    });

    test('invalid inputs give no projection', () {
      expect(
        model.project(
          referenceSeconds: 0,
          referenceWeeklyHours: 5,
          plannedWeeklyHours: 6,
          weeksToRace: 10,
        ),
        isNull,
      );
      expect(
        model.project(
          referenceSeconds: _target,
          referenceWeeklyHours: 0,
          plannedWeeklyHours: 6,
          weeksToRace: 10,
        ),
        isNull,
      );
    });

    test('explanation names both volumes and the realized share', () {
      final p = model.project(
        referenceSeconds: _target,
        referenceWeeklyHours: 5,
        plannedWeeklyHours: 6.5,
        weeksToRace: 12,
      )!;
      expect(p.explanation, contains('5 h'));
      expect(p.explanation, contains('6,5 h'));
      expect(p.explanation, contains('12 Wochen'));
    });
  });

  group('projectGoalTime', () {
    const today = CalendarDay(2026, 11, 29);
    const goal = TrainingGoal(
      name: 'Engadin',
      day: CalendarDay(2027, 3, 14),
      modality: TrainingModality.skiSkating,
      distanceKm: 42,
      targetSeconds: _target,
      referenceWeeklyMinutes: 300,
    );

    test('uses trainable availability minutes and weeks to the race', () {
      final p = projectGoalTime(
        goal: goal,
        availability: _hoursPerWeek(8),
        today: today,
      )!;
      expect(p.referenceWeeklyHours, 5);
      expect(p.plannedWeeklyHours, 8);
      expect(p.weeksToRace, closeTo(15, 0.1));
      expect(p.projectedSeconds, lessThan(_target));
    });

    test('rest days and days without a sport do not count as hours', () {
      final availability = WeeklyAvailability([
        const WeekdayAvailability(
          weekday: 1,
          minutes: 120,
          modalities: {TrainingModality.skiClassic},
        ),
        const WeekdayAvailability(
          weekday: 2,
          minutes: 120,
          modalities: {TrainingModality.skiClassic},
          restDay: true,
        ),
        const WeekdayAvailability(weekday: 3, minutes: 120, modalities: {}),
      ]);
      expect(availability.trainableMinutesPerWeek, 120);
    });

    test('goals without an anchor are not re-projected', () {
      const legacy = TrainingGoal(
        name: 'Alt',
        day: CalendarDay(2027, 3, 14),
        modality: TrainingModality.skiSkating,
        targetSeconds: _target,
      );
      expect(
        projectGoalTime(
          goal: legacy,
          availability: _hoursPerWeek(8),
          today: today,
        ),
        isNull,
      );
    });
  });

  test('repository keeps the weekly volume a target time was set for', () {
    final db = GiuliaDatabase.inMemory();
    final nowUs = DateTime.utc(2026, 11, 29).microsecondsSinceEpoch;
    db.raw.execute(
      "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_1', 'Org', 'club', ?, ?)",
      [nowUs, nowUs],
    );
    db.raw.execute(
      "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES ('ath_1', 'org_1', 'Jan', ?, ?)",
      [nowUs, nowUs],
    );
    final repo = SqliteTrainingGoalRepository(db);
    repo.saveGoal(
      const TrainingGoal(
        name: 'Engadin',
        day: CalendarDay(2027, 3, 14),
        modality: TrainingModality.skiSkating,
        distanceKm: 42,
        targetSeconds: _target,
        referenceWeeklyMinutes: 390,
      ),
      id: 'g1',
      organizationId: 'org_1',
      athleteId: 'ath_1',
      nowUtcUs: nowUs,
    );
    expect(repo.goalsOf('ath_1').single.referenceWeeklyMinutes, 390);
  });
}
