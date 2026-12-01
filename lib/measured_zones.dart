/// XC-ZONEN-2 · Die gemessene Intensitätsverteilung: Zeit unter LT1,
/// zwischen LT1 und LT2 und über LT2 aus den Aufzeichnungen der letzten
/// Wochen, gegen den Richtwert des Intensitätsmodells.
///
/// Grenzen: die eigenen Schwellen der Sportart (Stufentest, Laktatproben,
/// Ercolina übertragen), sonst 82 % und 87 % der HFmax (Olympiatoppen),
/// wie in der Auswertung einer Einheit. Zeit: der Pulsverlauf, sonst die
/// ganze Einheit in der Zone ihres Durchschnittspulses (Session-Methode,
/// grob: unterschätzt Zone 2 und 3; Seiler & Kjerland 2006). Wie viel davon
/// grob ist, steht dabei.
///
/// Herzfrequenz-Zeit unterschätzt kurze Intervalle (der Puls steigt
/// verzögert) und überschätzt im Gelände die Mitte (Seiler 2010). Die
/// Verteilung ist eine Richtgröße über Wochen, keine Tagesquote.
library;

import 'dart:convert';

import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart'
    show heartRateZoneUpperPercent;
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';

import 'coach_store.dart';
import 'training_targets.dart';

class MeasuredZones {
  const MeasuredZones({
    required this.low,
    required this.mid,
    required this.high,
    required this.roughMinutes,
    required this.personalMinutes,
  });

  /// Minuten unter LT1, zwischen den Schwellen, über LT2.
  final double low, mid, high;

  /// Minuten, die nur aus dem Durchschnittspuls der Einheit stammen.
  final double roughMinutes;

  /// Minuten mit eigenen Schwellen (nicht % HFmax).
  final double personalMinutes;

  double get total => low + mid + high;
  int get lowPercent => total <= 0 ? 0 : (100 * low / total).round();
  int get midPercent => total <= 0 ? 0 : (100 * mid / total).round();
  int get highPercent => total <= 0 ? 0 : (100 * high / total).round();

  /// Grob, wenn mehr als die Hälfte nur aus dem Durchschnittspuls stammt.
  bool get rough => total > 0 && roughMinutes > total / 2;

  /// Für den Planer: Anteile 0–1 und wie viele Minuten sie tragen.
  ({double low, double mid, double high, int minutes, bool rough}) get shares =>
      (
        low: total <= 0 ? 0 : low / total,
        mid: total <= 0 ? 0 : mid / total,
        high: total <= 0 ? 0 : high / total,
        minutes: total.round(),
        rough: rough,
      );

  static const empty = MeasuredZones(
    low: 0,
    mid: 0,
    high: 0,
    roughMinutes: 0,
    personalMinutes: 0,
  );

  /// Die [days] Tage bis einschließlich [to].
  static MeasuredZones of(
    CoachStore store,
    String athlete, {
    required CalendarDay to,
    int days = 28,
  }) {
    final from = to.addDays(1 - days);
    final sessions = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: DateTime(
          from.year,
          from.month,
          from.day,
        ).toUtc().microsecondsSinceEpoch,
        toUtcUs:
            DateTime(
              to.year,
              to.month,
              to.day + 1,
            ).toUtc().microsecondsSinceEpoch -
            1,
        limit: null,
      ),
    );
    if (sessions.isEmpty) return empty;
    final refs = IntensityReferences.load(store, athlete);
    var low = 0.0, mid = 0.0, high = 0.0, rough = 0.0, personal = 0.0;
    for (final s in sessions) {
      final th = heartThresholdsOf(refs, s.modality);
      final mx = refs.maxHr;
      final int lt1, lt2;
      if (th != null) {
        lt1 = th.lt1;
        lt2 = th.lt2;
      } else if (mx != null) {
        lt1 = (mx * heartRateZoneUpperPercent[1] / 100).round();
        lt2 = (mx * heartRateZoneUpperPercent[2] / 100).round();
      } else {
        continue;
      }
      var l = 0.0, m = 0.0, h = 0.0;
      void add(double bpm, double seconds) {
        if (bpm < lt1) {
          l += seconds;
        } else if (bpm <= lt2) {
          m += seconds;
        } else {
          h += seconds;
        }
      }

      final hr = _heartRate(store, s);
      var sampled = false;
      if (hr.length > 10) {
        for (var i = 0; i < hr.length - 1; i++) {
          final dt = (hr[i + 1].$1 - hr[i].$1).clamp(0.0, 10.0);
          if (dt > 0) add(hr[i].$2, dt);
        }
        sampled = l + m + h >= 60;
      }
      if (!sampled) {
        l = m = h = 0;
        final avg = s.internalMetrics.averageHeartRateBpm;
        if (avg == null || avg <= 0) continue;
        add(avg, s.movingTimeSeconds.toDouble());
        rough += s.movingTimeSeconds / 60;
      }
      // Scale to moving time: the stream also covers pauses.
      final sum = l + m + h;
      final scale = sum <= 0 ? 0 : s.movingTimeSeconds / sum;
      low += l * scale / 60;
      mid += m * scale / 60;
      high += h * scale / 60;
      if (th != null) personal += s.movingTimeSeconds / 60;
    }
    return MeasuredZones(
      low: low,
      mid: mid,
      high: high,
      roughMinutes: rough,
      personalMinutes: personal,
    );
  }

  /// (Sekunde seit Start, bpm) ohne Sensorfehler.
  static List<(double, double)> _heartRate(
    CoachStore store,
    NormalizedSession s,
  ) {
    final out = <(double, double)>[];
    bool plausible(double v) => v >= 30 && v <= 220;
    if (s.source == NormalizedSessionSource.ercolina) {
      final id = s.rawMetadata['sessionId'] as String? ?? s.sourceId;
      for (final r in store.db.raw.select(
        'SELECT recorded_at_us, bpm FROM heart_rate_sample '
        'WHERE session_id = ? ORDER BY recorded_at_us',
        [id],
      )) {
        final v = (r['bpm'] as num).toDouble();
        if (plausible(v)) {
          out.add((((r['recorded_at_us'] as int) - s.startedAtUtcUs) / 1e6, v));
        }
      }
      return out;
    }
    final row = store.db.raw.select(
      r"SELECT json_extract(data_json, '$.rawMetadata.garmin.samples') AS s "
      'FROM normalized_session_record WHERE id = ?',
      [s.id],
    ).firstOrNull;
    final raw = row?['s'];
    if (raw is! String) return out;
    final start = s.startedAtUtc;
    try {
      for (final x in jsonDecode(raw) as List) {
        if (x is! Map || x['timestamp'] is! String) continue;
        final v = (x['heartRate'] as num?)?.toDouble();
        if (v == null || !plausible(v)) continue;
        out.add((
          DateTime.parse(
                x['timestamp'] as String,
              ).difference(start).inMilliseconds /
              1000,
          v,
        ));
      }
    } catch (_) {}
    return out;
  }
}
