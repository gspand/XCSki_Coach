/// XC-HRV-2 · Puls bei gleicher Leistung als Erholungssignal.
///
/// Ohne Morgenwerte (keine HRV, kein Ruhepuls, kein Check-in) liest der
/// Coach die Erholung aus der lockeren Einheit von gestern: Lag der Puls
/// bei derselben Leistung (Ercolina, Rad, Skiroller mit Leistungsmessung)
/// oder demselben Tempo (flacher Lauf im Freien) höher als sonst, ist das
/// autonome Nervensystem noch belastet. Puls bei fester submaximaler Last
/// ist ein etabliertes Erholungs- und Fitnesssignal (Lamberts et al. 2011,
/// doi:10.1136/bjsm.2009.061325; Buchheit 2014,
/// doi:10.3389/fphys.2014.00073). Er ist weniger empfindlich als die HRV und
/// kann bei funktioneller Überlastung auch *sinken* (Le Meur et al. 2013,
/// doi:10.1249/MSS.0b013e31829a6caf); ein tieferer Puls gibt darum nichts
/// frei und hält nichts zurück.
///
/// Erwartungswert: die eigene Beziehung Puls ↔ Leistung derselben Sportart
/// aus den lockeren Einheiten der acht Wochen davor (wie die Basis der
/// HRV) (lineare Regression,
/// mindestens sechs Einheiten). Trainingspraxis: die Grenzen
/// (≥ max(5 bpm, 2 SEE) über dem Erwartungswert hält, ≤ max(3 bpm, 1 SEE)
/// gibt frei), «locker» als höchstens 10 % der Zeit in Zone 4–5, mindestens
/// 15 min (der Puls steht nach 3–4 min einer Stufe, Lamberts et al. 2011),
/// Streuung der eigenen Linie höchstens 6 bpm, Lauf nur im Freien mit
/// höchstens 10 Höhenmetern pro km.
library;

import 'dart:math' as math;

import '../../domain/normalized_session.dart';
import '../../domain/training_plan.dart' show CalendarDay;
import '../../domain/xc_modality.dart';

class LoadHeartRateCheck {
  const LoadHeartRateCheck({
    required this.modality,
    required this.day,
    required this.heartRate,
    required this.load,
    required this.expected,
    required this.see,
    required this.sessions,
  });

  static const baselineDays = 56;
  static const minimumSessions = 6;
  static const minimumMinutes = 15;

  /// Streut die eigene Linie mehr als so viele bpm, trennt das Signal einen
  /// relevanten Anstieg (≥ 5 bpm) nicht vom Rauschen und entscheidet nichts
  /// (Trainingspraxis; echte Daten 02.12.2026: ± 11 bpm hätten +8 bpm
  /// freigegeben).
  static const maximumSee = 6.0;

  final XcModality modality;
  final CalendarDay day;

  /// Mittlerer Puls der Einheit.
  final double heartRate;

  /// Leistung in Watt, beim Lauf Tempo in m/s.
  final double load;

  /// Erwarteter Puls bei dieser Last aus der eigenen Basis.
  final double expected;

  /// Standardfehler der Schätzung (Streuung um die eigene Linie), bpm.
  final double see;

  /// Zahl der lockeren Einheiten in der Basis.
  final int sessions;

  double get delta => heartRate - expected;
  double get holdAbove => math.max(5, 2 * see);
  double get readyWithin => math.max(3, see);

  bool get elevated => delta >= holdAbove;
  bool get normal => delta.abs() <= readyWithin;

  bool get _running => modality == XcModality.running;

  String get loadText {
    if (!_running) return '${load.round()} W';
    final secPerKm = 1000 / load;
    final m = secPerKm ~/ 60;
    final s = (secPerKm - m * 60).round().toString().padLeft(2, '0');
    return '$m:$s min/km';
  }

  /// Die Werte in Worten.
  String get summary {
    final sign = delta >= 0 ? '+' : '−';
    return '${modality.label} gestern ${heartRate.round()} bpm bei '
        '$loadText, sonst ${expected.round()} ± ${see.round()} bpm '
        '($sign${delta.abs().round()} bpm, Basis $sessions lockere '
        'Einheiten)';
  }

  /// Die lockere Einheit von gestern ([day] − 1) gegen die eigene Basis;
  /// null, wenn es keine passende Einheit oder zu wenig Basis gibt.
  ///
  /// [hardDays]: Tage mit belegter intensiver Einheit; sie zählen weder
  /// als gestern noch in der Basis. Ältere harte Einheiten ohne
  /// Zonenangabe fängt die robuste Anpassung ab.
  static LoadHeartRateCheck? of(
    Iterable<NormalizedSession> sessions,
    CalendarDay day, {
    Set<CalendarDay> hardDays = const {},
  }) {
    final yesterday = day.addDays(-1);
    final from = day.addDays(-baselineDays);
    final usable = <({NormalizedSession s, CalendarDay d, double load})>[];
    for (final s in sessions) {
      final d = CalendarDay.ofLocal(s.startedAtLocal);
      if (d.compareTo(from) < 0 || d.compareTo(yesterday) > 0) continue;
      final load = _load(s);
      if (load == null || !_easy(s) || hardDays.contains(d)) continue;
      usable.add((s: s, d: d, load: load));
    }
    final probes = usable.where((u) => u.d == yesterday).toList()
      ..sort((a, b) => b.s.durationSeconds.compareTo(a.s.durationSeconds));
    for (final p in probes) {
      final base = [
        for (final u in usable)
          if (u.d.compareTo(yesterday) < 0 && u.s.modality == p.s.modality) u,
      ];
      if (base.length < minimumSessions) continue;
      final fit = _fit(
        [for (final u in base) u.load],
        [for (final u in base) u.s.internalMetrics.averageHeartRateBpm!],
        p.load,
      );
      if (fit == null || fit.$2 > maximumSee) continue;
      return LoadHeartRateCheck(
        modality: p.s.modality,
        day: yesterday,
        heartRate: p.s.internalMetrics.averageHeartRateBpm!,
        load: p.load,
        expected: fit.$1,
        see: fit.$2,
        sessions: base.length,
      );
    }
    return null;
  }

  static const _powerModalities = {
    XcModality.ercolinaDoublePoling,
    XcModality.cycling,
    XcModality.rollerSkiUnknown,
    XcModality.rollerSkiSkating,
    XcModality.rollerSkiClassic,
    XcModality.rollerSkiDoublePoling,
  };

  static double? _load(NormalizedSession s) {
    if (!s.eligibleForCoach || !s.plausibleDurationForCoach) return null;
    if (!s.internalMetrics.hasHeartRate) return null;
    if (s.movingTimeSeconds < minimumMinutes * 60) return null;
    if (_powerModalities.contains(s.modality)) {
      final w = s.externalMetrics.averagePowerWatt;
      return w != null && w > 0 ? w : null;
    }
    if (s.modality == XcModality.running && !s.isIndoor) {
      final m = s.distanceMetres;
      if (m == null || m < 3000) return null;
      final climb = (s.elevationGainMetres ?? 0) / (m / 1000);
      if (climb > 10) return null;
      return m / s.movingTimeSeconds;
    }
    return null;
  }

  static bool _easy(NormalizedSession s) {
    final z = s.internalMetrics.timeInHrZonesSeconds;
    if (z.isEmpty) return true;
    final total = z.values.fold(0, (a, b) => a + b);
    if (total <= 0) return true;
    final hard = (z['z4'] ?? 0) + (z['z5'] ?? 0);
    return hard <= 0.1 * total;
  }

  /// Erwarteter Puls bei [x] und Standardfehler. Einheiten, die mehr als
  /// drei robuste Standardabweichungen (1,4826 × MAD) neben der Linie
  /// liegen (etwa harte Einheiten ohne Zonenangabe), fallen vor der
  /// zweiten Anpassung heraus.
  static (double, double)? _fit(List<double> xs, List<double> ys, double x) {
    final first = _line(xs, ys, x);
    if (first == null) return null;
    final residuals = [
      for (var i = 0; i < xs.length; i++) (ys[i] - first.$3(xs[i])).abs(),
    ]..sort();
    final mad = residuals[residuals.length ~/ 2];
    final limit = 3 * math.max(1.5, 1.4826 * mad);
    final keep = [
      for (var i = 0; i < xs.length; i++)
        if ((ys[i] - first.$3(xs[i])).abs() <= limit) i,
    ];
    if (keep.length == xs.length) return (first.$1, first.$2);
    if (keep.length < minimumSessions) return null;
    final again = _line(
      [for (final i in keep) xs[i]],
      [for (final i in keep) ys[i]],
      x,
    );
    return again == null ? null : (again.$1, again.$2);
  }

  /// Lineare Linie; ohne tragfähige Steigung der Mittelwert der Einheiten
  /// mit ähnlicher Last (± 10 %).
  static (double, double, double Function(double))? _line(
    List<double> xs,
    List<double> ys,
    double x,
  ) {
    final n = xs.length;
    final mx = xs.reduce((a, b) => a + b) / n;
    final my = ys.reduce((a, b) => a + b) / n;
    var sxx = 0.0, sxy = 0.0;
    for (var i = 0; i < n; i++) {
      sxx += (xs[i] - mx) * (xs[i] - mx);
      sxy += (xs[i] - mx) * (ys[i] - my);
    }
    final spread = math.sqrt(sxx / n) / mx;
    final slope = sxx > 0 ? sxy / sxx : 0.0;
    // Lineare Linie nur innerhalb der eigenen Lasten.
    final inside =
        x >= xs.reduce(math.min) * 0.9 && x <= xs.reduce(math.max) * 1.1;
    if (spread >= 0.03 && slope > 0 && inside) {
      final a = my - slope * mx;
      var sse = 0.0;
      for (var i = 0; i < n; i++) {
        final r = ys[i] - (a + slope * xs[i]);
        sse += r * r;
      }
      return (
        a + slope * x,
        math.max(1.5, math.sqrt(sse / (n - 2))),
        (double v) => a + slope * v,
      );
    }
    final near = [
      for (var i = 0; i < n; i++)
        if ((xs[i] - x).abs() <= 0.1 * x) ys[i],
    ];
    if (near.length < minimumSessions) return null;
    final m = near.reduce((a, b) => a + b) / near.length;
    final v =
        near.map((y) => (y - m) * (y - m)).reduce((a, b) => a + b) /
        (near.length - 1);
    return (m, math.max(1.5, math.sqrt(v)), (double _) => m);
  }
}
