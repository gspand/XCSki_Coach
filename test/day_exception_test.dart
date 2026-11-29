import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _jan = 'own-athlete';

void main() {
  // Thursday 26.11.2026; the weekday pattern is Jan's: weekdays without
  // snow, Thursday a fixed rest day.
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);

  CoachStore store() {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: today.addDays(65),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday >= 6 ? 240 : 60,
            restDay: weekday == 4,
            modalities: {
              TrainingModality.ercolina,
              TrainingModality.bikeIndoor,
              TrainingModality.running,
              if (weekday >= 6) ...{
                TrainingModality.skiSkating,
                TrainingModality.skiClassic,
              },
            },
          ),
      ]),
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    // Four weeks of skiing and riding, so skiing has a dose.
    for (var i = 2; i <= 28; i += 2) {
      final start = DateTime(2026, 11, 26 - i, 10);
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'ski$i',
          athleteId: _jan,
          source: NormalizedSessionSource.manual,
          sourceId: 'ski$i',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 120 * 60,
          movingTimeSeconds: 120 * 60,
          modality: i % 4 == 0 ? XcModality.skiSkating : XcModality.cycling,
          isIndoor: false,
          title: 'Einheit $i',
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    return s;
  }

  test('XC-TAG-1: a holiday makes weekdays ski days, also a rest day', () {
    final s = store();
    addTearDown(s.db.dispose);
    final tuesday = today.addDays(5); // Di 1.12.
    final thursday = today.addDays(7); // Do 3.12. – fixed rest day
    var week = s.today.week(_jan, now: now, days: 8);
    final before = week.firstWhere((d) => d.day == tuesday);
    expect(before.prescription?.modality.isSkiing ?? false, isFalse);
    expect(week.firstWhere((d) => d.day == thursday).title, 'Ruhetag');

    s.setDayException(
      _jan,
      tuesday,
      thursday,
      const DayException(
        minutes: 180,
        modalities: {XcModality.skiSkating, XcModality.skiClassic},
        note: 'Urlaub',
      ),
    );
    expect(s.dayExceptions(_jan, today), hasLength(3));
    week = s.today.week(_jan, now: now, days: 8);
    final holiday = [
      for (final d in week)
        if (!d.day.isBefore(tuesday) && !thursday.isBefore(d.day)) d,
    ];
    final ski = holiday.where(
      (d) =>
          d.prescription?.modality == XcModality.skiSkating ||
          d.prescription?.modality == XcModality.skiClassic,
    );
    expect(
      ski,
      isNotEmpty,
      reason: [for (final d in holiday) d.title].join(' | '),
    );
    for (final d in ski) {
      expect(d.prescription!.totalDurationMinutes, greaterThanOrEqualTo(90));
    }
    // No other sport on these days.
    for (final d in holiday.where((d) => d.prescription != null)) {
      expect(
        d.prescription!.modality == XcModality.skiSkating ||
            d.prescription!.modality == XcModality.skiClassic,
        isTrue,
        reason: d.title,
      );
    }
    // The fixed rest day no longer forces a rest.
    expect(
      holiday.firstWhere((d) => d.day == thursday).note ?? '',
      isNot(contains('als Ruhetag festgelegt')),
    );

    // A tight budget: earlier days leave the 90 minutes of the ski day free.
    // (Without history the progression cap would bind first.)
    s.rules.save(
      _jan,
      s.rules.rulesOf(_jan).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.setDayException(_jan, tuesday, thursday, null);
    s.platform.setAppState(
      key: 'xc.budget.$_jan.weeklyMinutes',
      value: '300',
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.setDayException(
      _jan,
      thursday,
      thursday,
      const DayException(
        minutes: 150,
        modalities: {XcModality.skiSkating, XcModality.skiClassic},
      ),
    );
    week = s.today.week(_jan, now: now, days: 8);
    final skiDay = week.firstWhere((d) => d.day == thursday);
    expect(
      skiDay.prescription?.modality.isSkiing ?? false,
      isTrue,
      reason: '${skiDay.title} ${skiDay.note}\n${[for (final d in week) '${d.day.key} ${d.slot} ${d.minutes} ${d.reason}'].join('\n')}',
    );
    expect(skiDay.prescription!.totalDurationMinutes, greaterThanOrEqualTo(90));

    s.setDayException(_jan, tuesday, thursday, null);
    expect(s.dayExceptions(_jan, today), isEmpty);
    week = s.today.week(_jan, now: now, days: 8);
    expect(week.firstWhere((d) => d.day == thursday).title, 'Ruhetag');
  });
}
