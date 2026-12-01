// Zyklusdaten von Garmin in die Zyklusdokumentation der Athletin.
//
// Garmin liefert je Tag den Zyklustag (menstrualcycle summary/dayview). Aus
// jedem Tag mit Zyklustag ergibt sich der Beginn des Zyklus; jeder neue
// Beginn wird als Blutungsbeginn mit Herkunft „Wearable“ gespeichert, wenn
// die Athletin dort nicht schon selbst einen eingetragen hat.

import 'package:clock/clock.dart';
import 'dart:convert';

import 'package:xc_coach/database/female_athlete_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/female_athlete/female_athlete_models.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';

/// Zyklustag aus einem gespeicherten Garmin-Wert (beliebig verschachtelt).
int? garminCycleDay(Object? value) {
  if (value is String) {
    try {
      return garminCycleDay(jsonDecode(value));
    } catch (_) {
      return null;
    }
  }
  if (value is Map) {
    for (final key in const ['dayInCycle', 'cycleDay', 'currentDayInCycle']) {
      final v = value[key];
      if (v is num && v >= 1 && v <= 60) return v.round();
    }
    for (final v in value.values) {
      final found = garminCycleDay(v);
      if (found != null) return found;
    }
  }
  if (value is List) {
    for (final v in value) {
      final found = garminCycleDay(v);
      if (found != null) return found;
    }
  }
  return null;
}

/// Cycle starts found in the Garmin archive, oldest first.
List<CalendarDay> garminCycleStarts(GarminArchive archive) {
  final starts = <CalendarDay>{};
  for (final d in archive.dates()) {
    final day = CalendarDay.parse(d);
    final n =
        garminCycleDay(archive.read(d, 'cycle')) ??
        garminCycleDay(archive.read(d, 'cycleLog')) ??
        garminCycleDay(archive.read(d, 'cycleConnectMetrics'));
    if (n != null) starts.add(day.addDays(1 - n));
  }
  // The same cycle reported on many days gives the same start; a day or
  // two of drift between reports is the same start too.
  final sorted = starts.toList()..sort((a, b) => a.compareTo(b));
  final merged = <CalendarDay>[];
  for (final s in sorted) {
    if (merged.isEmpty || merged.last.daysUntil(s) > 3) merged.add(s);
  }
  return merged;
}

/// Saves new Garmin cycle starts as periods. Returns how many were added.
int syncGarminCycle(CoachStore store, String athlete) {
  final archive = GarminArchive(store, athlete);
  if (!archive.cycleEnabled) return 0;
  final repo = SqliteFemaleAthleteRepository(store.db);
  final existing = repo.loadPeriods(athlete, limit: 500);
  bool known(CalendarDay s) => existing.any((p) {
    final d = CalendarDay(p.startDate.year, p.startDate.month, p.startDate.day);
    return d.daysUntil(s).abs() <= 3;
  });
  final now = clock.now().microsecondsSinceEpoch;
  final starts = garminCycleStarts(archive);
  var added = 0;
  for (final (i, s) in starts.indexed) {
    if (known(s)) continue;
    final next = i + 1 < starts.length ? starts[i + 1] : null;
    repo.savePeriod(
      athlete,
      RecordedCyclePeriod(
        id: 'garmin-cycle-${s.key}',
        startDate: DateTime.utc(s.year, s.month, s.day),
        cycleLengthDays: next?.let((n) => s.daysUntil(n)),
        provenance: CycleDataProvenance.wearable,
      ),
      nowUtcUs: now,
    );
    added++;
  }
  // Garmin cycle data switched on is consent to cycle-aware planning; an
  // explicit „Deaktiviert“ of the athlete stays.
  final profile = repo.getProfile(athlete);
  if (starts.isNotEmpty &&
      (profile == null ||
          profile.optIn == FemaleCycleTrackingOptIn.undecided)) {
    repo.saveProfile(
      FemaleAthleteProfileData(
        athleteId: athlete,
        optIn: FemaleCycleTrackingOptIn.enabled,
        hormonalStatus:
            profile?.hormonalStatus == null ||
                profile!.hormonalStatus == HormonalStatus.unknown
            ? HormonalStatus.naturalCycle
            : profile.hormonalStatus,
        isRegularCycle: profile?.isRegularCycle,
        typicalCycleLengthDays: profile?.typicalCycleLengthDays,
        contraceptiveDetails: profile?.contraceptiveDetails,
        contraceptiveStartedAtUtcUs: profile?.contraceptiveStartedAtUtcUs,
        updatedAtUtcUs: now,
      ),
    );
  }
  return added;
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
