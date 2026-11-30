// XC-GERAET-1 · Trainingsgeräte für die ganze Woche (Jan, 30.11.2026:
// «warum keine Ercolina-Einheiten? wo sind die mir zur Verfügung stehenden
// Trainingsgeräte?»). Ein Gerät gilt für jeden Trainingstag; ohne eigene
// Angabe entscheidet die Historie.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/training_equipment.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/equipment_page.dart';

const _a = 'own-athlete';
const _jan = [60, 60, 45, 0, 120, 240, 240];

void main() {
  final now = DateTime(2026, 11, 29, 20);
  final today = CalendarDay.ofLocal(now);
  final monday = today.addDays(1);

  /// Availability only lists skating and running – what a fresh install
  /// keeps – and the history holds Ercolina sessions when [history].
  CoachStore store({required bool history}) {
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
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var wd = 1; wd <= 7; wd++)
          WeekdayAvailability(
            weekday: wd,
            minutes: _jan[wd - 1],
            restDay: _jan[wd - 1] == 0,
            modalities: {TrainingModality.skiSkating, TrainingModality.running},
            longDay: wd == 7,
          ),
      ]),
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
      final erc = history && d % 3 == 2;
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 's$n',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 's$n',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 3600,
          movingTimeSeconds: 3600,
          modality: erc
              ? XcModality.ercolinaDoublePoling
              : d % 3 == 0
              ? XcModality.skiSkating
              : XcModality.running,
          isIndoor: erc,
          title: 'E$n',
          distanceMetres: 10000,
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: 1,
      );
    }
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    s.today.invalidate(_a);
    return s;
  }

  List<CoachDay> nextWeek(CoachStore s) => s.today
      .week(_a, now: now, days: 8)
      .where((d) => !d.day.isBefore(monday))
      .toList();

  bool hasErcolina(List<CoachDay> w) => w.any(
    (d) =>
        d.prescription?.modality == XcModality.ercolinaDoublePoling ||
        d.second?.prescription?.modality == XcModality.ercolinaDoublePoling,
  );

  String show(List<CoachDay> w) => [
    for (final d in w)
      '${d.day.key} ${d.minutes} ${d.prescription?.modality.name}'
          '${d.second?.prescription == null ? '' : ' + ${d.second!.prescription!.modality.name}'}',
  ].join('\n');

  test('Ercolina history counts although no weekday lists it', () {
    final s = store(history: true);
    addTearDown(s.db.dispose);
    expect(s.equipment(_a), contains(Equipment.ercolina));
    expect(s.equipmentSessions(_a, now: now)[Equipment.ercolina], 14);
    expect(hasErcolina(nextWeek(s)), isTrue, reason: show(nextWeek(s)));
  });

  test('switched off, the Ercolina leaves the plan', () {
    final s = store(history: true)..setEquipment(_a, Equipment.ercolina, false);
    addTearDown(s.db.dispose);
    expect(s.equipment(_a), isNot(contains(Equipment.ercolina)));
    expect(hasErcolina(nextWeek(s)), isFalse, reason: show(nextWeek(s)));
  });

  test('switched on without history, the device is had', () {
    final s = store(history: false);
    addTearDown(s.db.dispose);
    expect(s.equipment(_a), isNot(contains(Equipment.ercolina)));
    s.setEquipment(_a, Equipment.ercolina, true);
    expect(s.equipment(_a), contains(Equipment.ercolina));
    expect(s.equipmentSettings(_a).explicit, {Equipment.ercolina: true});
  });

  test('settings round trip and the history default', () {
    const e = EquipmentSettings({Equipment.rollerSki: false});
    final back = EquipmentSettings.decode(e.encode());
    expect(back.explicit, {Equipment.rollerSki: false});
    expect(back.has(Equipment.rollerSki, 9), isFalse);
    expect(back.has(Equipment.ercolina, 1), isTrue);
    expect(back.has(Equipment.ercolina, 0), isFalse);
    expect(EquipmentSettings.decode('nonsense').explicit, isEmpty);
  });

  testWidgets('the page shows the devices and where the plan uses them', (
    tester,
  ) async {
    final s = store(history: true);
    addTearDown(s.db.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: EquipmentPage(store: s, athlete: _a, now: now),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Trainingsgeräte'), findsWidgets);
    expect(find.byKey(const ValueKey('equipment-ercolina')), findsOneWidget);
    expect(
      find.textContaining('Aus deiner Historie: 14 Einheiten'),
      findsOneWidget,
    );
    expect(find.textContaining('Diese Woche im Plan:'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('equipment-ercolina')));
    await tester.pumpAndSettle();
    expect(s.equipment(_a), isNot(contains(Equipment.ercolina)));
    expect(find.textContaining('Diese Woche im Plan:'), findsNothing);
  });
}
