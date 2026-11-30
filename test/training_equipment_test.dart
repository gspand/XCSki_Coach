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
import 'package:xc_ski_coach/training_week_page.dart';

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
    expect(find.text('Sportarten & Geräte'), findsWidgets);
    expect(find.byKey(const ValueKey('equipment-ercolina')), findsOneWidget);
    expect(
      find.textContaining('Aus deiner Historie: an 14 Tagen'),
      findsOneWidget,
    );
    expect(find.textContaining('Diese Woche im Plan:'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('equipment-ercolina')));
    await tester.pumpAndSettle();
    expect(s.equipment(_a), isNot(contains(Equipment.ercolina)));
    expect(find.textContaining('Diese Woche im Plan:'), findsNothing);
  });

  // XC-ROLLE-1 (Jan, 30.11.2026: «immer noch keine Ercolina»): on a phone
  // without history the switch must reach the stored 14-day plan at once,
  // also when that plan was computed before the switch.
  testWidgets('switched on, the next plan shows the Ercolina', (tester) async {
    final s = store(history: false);
    addTearDown(s.db.dispose);
    bool planHas() => s.plan
        .days(_a, now: now)
        .any(
          (d) =>
              d.modality == XcModality.ercolinaDoublePoling.label ||
              (d.second?.modality == XcModality.ercolinaDoublePoling.label),
        );
    expect(planHas(), isFalse);
    await tester.pumpWidget(
      MaterialApp(
        home: EquipmentPage(store: s, athlete: _a, now: now),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('equipment-ercolina')));
    await tester.pumpAndSettle();
    expect(s.equipment(_a), contains(Equipment.ercolina));
    expect(find.textContaining('Diese Woche im Plan:'), findsOneWidget);
    expect(planHas(), isTrue);
  });

  // XC-ROLLE-3 (Mac-Gate Build 70: «Rad GA» an einem Dezember-Mittwoch,
  // obwohl Jan im Winter auf der Rolle fährt).
  test('XC-ROLLE-3 · Rolle und Rad draußen: im Winter Rolle', () {
    const both = {TrainingModality.bikeIndoor, TrainingModality.bikeOutdoor};
    bool at(int m, Set<TrainingModality> s) =>
        CanonicalTodayService.ridesIndoors(CalendarDay(2026, m, 9), s);
    expect(at(12, both), isTrue);
    expect(at(3, both), isTrue);
    expect(at(6, both), isFalse);
    expect(at(10, both), isFalse);
    expect(at(6, const {TrainingModality.bikeIndoor}), isTrue);
    expect(at(12, const {TrainingModality.bikeOutdoor}), isFalse);
  });

  group('XC-ROLLE-2 · Rad draußen oder Rolle je Tag', () {
    CoachStore bikeOn(Set<TrainingModality> bikes) {
      final s = store(history: false);
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var wd = 1; wd <= 7; wd++)
            WeekdayAvailability(
              weekday: wd,
              minutes: 60,
              restDay: wd == 4,
              modalities: bikes,
            ),
        ]),
        organizationId: organization,
        athleteId: _a,
        nowUtcUs: 3,
      );
      s.today.invalidate(_a);
      return s;
    }

    List<String> rideTitles(CoachStore s) => [
      for (final d in nextWeek(s))
        if (d.prescription?.modality == XcModality.cycling) d.title,
    ];

    for (final (bikes, word) in [
      ({TrainingModality.bikeIndoor}, 'Rolle '),
      ({TrainingModality.bikeOutdoor}, 'Rad '),
      // XC-ROLLE-3: both listed – the season decides (winter: Rolle).
      (
        {TrainingModality.bikeOutdoor, TrainingModality.bikeIndoor},
        CanonicalTodayService.ridesIndoors(
              CalendarDay.ofLocal(DateTime.now()),
              const {TrainingModality.bikeOutdoor, TrainingModality.bikeIndoor},
            )
            ? 'Rolle '
            : 'Rad ',
      ),
    ]) {
      test('${bikes.map((b) => b.label).join(' + ')} → «${word.trim()}»', () {
        final s = bikeOn(bikes);
        addTearDown(s.db.dispose);
        final titles = rideTitles(s);
        expect(titles, isNotEmpty, reason: show(nextWeek(s)));
        expect(
          titles.every((t) => t.startsWith(word)),
          isTrue,
          reason: titles.join('\n'),
        );
      });
    }
  });

  testWidgets('Sportarten & Geräte › Rad setzt die Tage, der Tag wählt Rolle', (
    tester,
  ) async {
    final s = store(history: false);
    addTearDown(s.db.dispose);
    await tester.binding.setSurfaceSize(const Size(800, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> equipment() async {
      await tester.pumpWidget(
        MaterialApp(
          home: EquipmentPage(key: UniqueKey(), store: s, athlete: _a, now: now),
        ),
      );
      await tester.pumpAndSettle();
    }

    await equipment();
    List<WeekdayAvailability> training() => [
      for (final d in s.goals.availabilityOf(_a)!.days)
        if (!d.restDay) d,
    ];
    await tester.tap(find.text('Draußen'));
    await tester.pumpAndSettle();
    expect(
      training().every(
        (d) =>
            d.modalities.contains(TrainingModality.bikeOutdoor) &&
            !d.modalities.contains(TrainingModality.bikeIndoor),
      ),
      isTrue,
    );
    await tester.tap(find.text('Rolle'));
    await tester.pumpAndSettle();
    expect(
      training().every(
        (d) =>
            d.modalities.contains(TrainingModality.bikeIndoor) &&
            !d.modalities.contains(TrainingModality.bikeOutdoor),
      ),
      isTrue,
    );
    expect(find.textContaining('Im Plan steht «Rolle»'), findsOneWidget);
    expect(equipmentSummary(s, _a), contains('Rolle'));
    // One day: Rad draußen in its sheet (Trainingswoche) – «je Tag».
    await tester.pumpWidget(
      MaterialApp(
        home: TrainingWeekPage(store: s, athlete: _a, today: today),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('availability-6')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Rad draußen'));
    await tester.tap(find.widgetWithText(FilterChip, 'Rad-Rolle'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('day-save')));
    await tester.pumpAndSettle();
    await equipment();
    expect(find.textContaining('Je Tag gewählt'), findsOneWidget);
    expect(find.textContaining('draußen Sa'), findsOneWidget);
    await tester.tap(find.text('Kein Rad'));
    await tester.pumpAndSettle();
    expect(
      training().any(
        (d) =>
            d.modalities.contains(TrainingModality.bikeIndoor) ||
            d.modalities.contains(TrainingModality.bikeOutdoor),
      ),
      isFalse,
    );
  });
}
