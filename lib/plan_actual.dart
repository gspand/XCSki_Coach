/// Planned against done, per day: the plan valid on that day, the training
/// units actually recorded, a clear day state and the measured values that
/// belong to the targets (time in the heart-rate range, lactate samples).
///
/// A day without recordings is not automatically a missed session: without
/// any data of the watch that day it is «Keine Aufzeichnung», because a
/// missing sync looks the same. A shortened session is «Teilweise», which
/// is a description, not a grade.
library;

import 'package:clock/clock.dart';
import 'dart:math' as math;

import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'garmin_personal.dart';
import 'training_targets.dart';

enum DayState {
  done('Durchgeführt'),
  different('Anders als geplant'),
  partial('Teilweise durchgeführt'),
  skipped('Ausgelassen'),
  noRecord('Keine Aufzeichnung'),
  rest('Geplanter Ruhetag'),
  extra('Zusätzlich trainiert'),
  withoutPlan('Ohne Plan trainiert'),
  noPlan('Kein Plan, keine Aufzeichnung'),
  open('Geplant'),
  unplanned('Noch nicht geplant');

  const DayState(this.label);
  final String label;
}

/// One training: recordings less than 20 minutes apart, across sources.
class TrainingUnit {
  TrainingUnit(this.records);
  final List<NormalizedSession> records;

  DateTime get start => records.first.startedAtLocal;
  int get movingMinutes =>
      records.fold(0, (a, s) => a + s.movingTimeSeconds) ~/ 60;

  String get sport {
    final byModality = <String, int>{};
    for (final r in records) {
      byModality.update(
        r.modality.label,
        (v) => v + r.movingTimeSeconds,
        ifAbsent: () => r.movingTimeSeconds,
      );
    }
    return (byModality.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .first
        .key;
  }

  Set<String> get sources => {for (final r in records) r.source.label};

  /// Seconds per bpm of all records with a heart-rate stream.
  Map<double, int> get heartRateHistogram {
    final h = <double, int>{};
    for (final r in records) {
      final f = r.rawMetadata[normalizedStreamFeaturesKey];
      final bpm = f is Map ? f[heartRateSecondsByBpmKey] : null;
      if (bpm is! Map) continue;
      for (final e in bpm.entries) {
        final k = double.tryParse(e.key.toString());
        final v = e.value;
        if (k != null && v is num) {
          h.update(k, (x) => x + v.toInt(), ifAbsent: () => v.toInt());
        }
      }
    }
    return h;
  }

  /// Seconds below, inside and above a heart-rate range, and the seconds
  /// without heart rate.
  ({int below, int inside, int above, int missing})? heartRateIn(
    int low,
    int high,
  ) {
    final h = heartRateHistogram;
    if (h.isEmpty) return null;
    var below = 0, inside = 0, above = 0;
    for (final e in h.entries) {
      if (e.key < low) {
        below += e.value;
      } else if (e.key > high) {
        above += e.value;
      } else {
        inside += e.value;
      }
    }
    final covered = below + inside + above;
    final total = records.fold(0, (a, s) => a + s.movingTimeSeconds);
    return (
      below: below,
      inside: inside,
      above: above,
      missing: math.max(0, total - covered),
    );
  }
}

class DayPlanActual {
  const DayPlanActual({
    required this.day,
    required this.planned,
    required this.units,
    required this.state,
    required this.lactate,
  });
  final CalendarDay day;

  /// The plan version that was valid on that day.
  final PlanDay? planned;
  final List<TrainingUnit> units;
  final DayState state;

  /// Measured lactate samples of that day: (local time, mmol/L).
  final List<(DateTime, double)> lactate;

  int get doneMinutes => units.fold(0, (a, u) => a + u.movingMinutes);
  int get plannedMinutes =>
      planned == null || planned!.isRest ? 0 : planned!.minutes;

  /// Main section of the targets, if the plan has one.
  TargetPhase? get mainTarget => planned?.targets?.phases
      .where((p) => p.name == 'Hauptteil' || p.name.startsWith('Intervall'))
      .firstOrNull;
}

const _unitGap = Duration(minutes: 20);

/// Coarse sport of a planned modality label; null if unknown.
String? _sportOf(String? label) {
  final l = (label ?? '').toLowerCase();
  if (l.contains('ercolina') || l.contains('doppelstock')) return 'ercolina';
  if (l.contains('langlauf') || l.contains('ski')) return 'ski';
  if (l.contains('rad')) return 'bike';
  if (l.contains('lauf')) return 'run';
  return null;
}

String _unitSport(TrainingUnit u) {
  final m = u.records.first.modality;
  if (m.isErcolina) return 'ercolina';
  return switch (m.sportGroup) {
    'skiing' => 'ski',
    'cycling' => 'bike',
    'running' => 'run',
    _ => 'other',
  };
}

List<TrainingUnit> trainingUnits(List<NormalizedSession> sessions) {
  final sorted = [...sessions]
    ..sort((a, b) => a.startedAtUtcUs.compareTo(b.startedAtUtcUs));
  final units = <List<NormalizedSession>>[];
  int? lastEnd;
  for (final s in sorted) {
    final end = s.startedAtUtcUs + s.durationSeconds * 1000000;
    if (units.isEmpty ||
        lastEnd == null ||
        s.startedAtUtcUs - lastEnd > _unitGap.inMicroseconds) {
      units.add([s]);
    } else {
      units.last.add(s);
    }
    lastEnd = math.max(lastEnd ?? end, end);
  }
  return [for (final u in units) TrainingUnit(u)];
}

/// Planned against done for [days] days from [from].
List<DayPlanActual> planActual(
  CoachStore store,
  String athlete,
  CalendarDay from, {
  int days = 7,
  DateTime? now,
}) {
  final today = CalendarDay.ofLocal(now ?? clock.now());
  int us(CalendarDay d) =>
      DateTime(d.year, d.month, d.day).microsecondsSinceEpoch;
  final end = from.addDays(days);
  final sessions = trainingSessions(
    store.storage.loadNormalizedSessions(
      athlete,
      fromUtcUs: us(from),
      toUtcUs: us(end) - 1,
      limit: null,
    ),
  ).where((s) => s.movingTimeSeconds >= 120).toList();
  final lactate = store.db.raw.select(
    '''SELECT observed_at_utc_us AS t, value FROM xc_observation
        WHERE athlete_id = ? AND type = 'lactate' AND value IS NOT NULL
          AND observed_at_utc_us BETWEEN ? AND ?''',
    [athlete, us(from), us(end) - 1],
  );
  final garmin = GarminArchive(store, athlete);
  final watchDays = garmin.dates().toSet();
  return [
    for (var i = 0; i < days; i++)
      () {
        final day = from.addDays(i);
        final mine = sessions
            .where((s) => CalendarDay.ofLocal(s.startedAtLocal) == day)
            .toList();
        final units = trainingUnits(mine);
        final planned = store.plan.validOn(athlete, day);
        final done = units.fold(0, (a, u) => a + u.movingMinutes);
        final future = today.daysUntil(day) > 0;
        final DayState state;
        if (planned == null) {
          state = units.isNotEmpty
              ? DayState.withoutPlan
              : future
              ? DayState.unplanned
              : DayState.noPlan;
        } else if (planned.isRest) {
          state = units.isNotEmpty ? DayState.extra : DayState.rest;
        } else if (planned.isUnplanned) {
          state = units.isNotEmpty ? DayState.withoutPlan : DayState.unplanned;
        } else if (units.isEmpty) {
          state = future || day == today
              ? DayState.open
              : watchDays.contains(day.key)
              ? DayState.skipped
              : DayState.noRecord;
        } else if (_sportOf(planned.modality) case final want?
            when units.every((u) => _unitSport(u) != want)) {
          // Trained, but another sport than planned (e.g. bike instead of
          // Ercolina): not «done», the stimulus differs.
          state = DayState.different;
        } else {
          state = done >= planned.minutes * .8
              ? DayState.done
              : day == today
              ? DayState.open
              : DayState.partial;
        }
        return DayPlanActual(
          day: day,
          planned: planned,
          units: units,
          state: state,
          lactate: [
            for (final r in lactate)
              if (CalendarDay.ofLocal(
                    DateTime.fromMicrosecondsSinceEpoch(r['t'] as int),
                  ) ==
                  day)
                (
                  DateTime.fromMicrosecondsSinceEpoch(r['t'] as int),
                  (r['value'] as num).toDouble(),
                ),
          ],
        );
      }(),
  ];
}
