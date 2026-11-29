/// XC-REAKTION-2 · Individuelle Trainingswirkung.
///
/// Objektiver, häufig gemessener Marker der aeroben Fitness: Leistung bei
/// festem submaximalem Puls aus eigenen Radfahrten mit Leistungsmessung
/// (≥ 30 min). Die Steigung Leistung↔Puls wird innerhalb der Blöcke
/// geschätzt (Fitnessänderungen zwischen Blöcken verzerren sie so nicht),
/// jede Fahrt auf den Referenzpuls umgerechnet. Submaximale Puls-Leistungs-
/// Beziehungen gelten als praxistaugliches Monitoring der Ausdauerfitness
/// (Buchheit 2014, doi:10.3389/fphys.2014.00073; Lamberts et al. 2011,
/// doi:10.1136/bjsm.2009.061325). Individuelle Reaktionen auf Training
/// unterscheiden sich stark und lassen sich nur am Einzelnen beurteilen
/// (Mann et al. 2014, doi:10.1007/s40279-014-0197-3).
///
/// Zwei Aussagen:
/// 1. Trend: letzter Block gegen den davor, 95-%-Konfidenzintervall.
/// 2. Dosis-Wirkung: Änderung des Markers zum nächsten Block gegen
///    Wochenstunden und intensive Tage pro Woche im Block davor.
///
/// Beobachtung über Jahre, kein Experiment: Saison, Temperatur und Geräte
/// überlagern. Ein Zusammenhang gilt nur, wenn das Intervall die Null
/// ausschließt; sonst „nicht belegt“.
library;

import 'dart:math' as math;

import '../../domain/training_plan.dart' show CalendarDay;

/// Eine Fahrt mit Durchschnittsleistung und -puls.
class EfficiencyRide {
  const EfficiencyRide({
    required this.day,
    required this.watts,
    required this.heartRate,
  });
  final CalendarDay day;
  final double watts;
  final double heartRate;
}

/// Ein Block von [AdaptationModel.blockDays] Tagen.
class AdaptationBlock {
  const AdaptationBlock({
    required this.start,
    required this.rides,
    required this.markerWatts,
    required this.hoursPerWeek,
    required this.intenseDaysPerWeek,
    required this.knownDays,
  });
  final CalendarDay start;
  final int rides;

  /// Mittlere Leistung beim Referenzpuls; null ohne genug Fahrten.
  final double? markerWatts;
  final double hoursPerWeek;
  final double intenseDaysPerWeek;
  final int knownDays;

  Map<String, Object?> toJson() => {
    'start': start.key,
    'rides': rides,
    'markerWatts': markerWatts,
    'hoursPerWeek': hoursPerWeek,
    'intenseDaysPerWeek': intenseDaysPerWeek,
    'knownDays': knownDays,
  };
}

enum EffectVerdict {
  insufficient('zu wenige Daten'),
  positive('belegt positiv'),
  negative('belegt negativ'),
  unclear('nicht belegt');

  const EffectVerdict(this.label);
  final String label;
}

/// Schätzung mit 95-%-Konfidenzintervall.
class Effect {
  const Effect({
    required this.n,
    this.estimate,
    this.low,
    this.high,
    required this.verdict,
    this.note,
  });
  final int n;
  final double? estimate, low, high;
  final EffectVerdict verdict;

  /// Warum keine Aussage möglich ist.
  final String? note;

  static Effect of(int n, double estimate, double half, int minimum) {
    final low = estimate - half, high = estimate + half;
    return Effect(
      n: n,
      estimate: estimate,
      low: low,
      high: high,
      verdict: n < minimum
          ? EffectVerdict.insufficient
          : low > 0
          ? EffectVerdict.positive
          : high < 0
          ? EffectVerdict.negative
          : EffectVerdict.unclear,
    );
  }

  String text(String unit) {
    if (estimate == null) {
      return 'n = $n, ${verdict.label}${note == null ? '' : ' ($note)'}';
    }
    String f(double v) =>
        '${v >= 0 ? '+' : '−'}${v.abs().toStringAsFixed(1).replaceAll('.', ',')}';
    return '${f(estimate!)} $unit (95-%-KI ${f(low!)} bis ${f(high!)}, n = $n) – '
        '${verdict.label}';
  }

  Map<String, Object?> toJson() => {
    'n': n,
    'estimate': estimate,
    'low': low,
    'high': high,
    'verdict': verdict.name,
    'note': note,
  };
}

class AdaptationProfile {
  const AdaptationProfile({
    required this.referenceHr,
    required this.slopeWattsPerBpm,
    required this.typicalErrorWatts,
    required this.blocks,
    required this.trend,
    required this.perWeeklyHour,
    required this.perIntenseDay,
  });

  static const empty = AdaptationProfile(
    referenceHr: null,
    slopeWattsPerBpm: null,
    typicalErrorWatts: null,
    blocks: [],
    trend: Effect(n: 0, verdict: EffectVerdict.insufficient),
    perWeeklyHour: Effect(n: 0, verdict: EffectVerdict.insufficient),
    perIntenseDay: Effect(n: 0, verdict: EffectVerdict.insufficient),
  );

  final double? referenceHr;
  final double? slopeWattsPerBpm;

  /// Streuung einer einzelnen Fahrt um ihren Blockmittelwert.
  final double? typicalErrorWatts;
  final List<AdaptationBlock> blocks;

  /// Letzter gegen vorletzten Block (W beim Referenzpuls).
  final Effect trend;

  /// Markeränderung zum Folgeblock je zusätzlicher Wochenstunde.
  final Effect perWeeklyHour;

  /// Markeränderung zum Folgeblock je zusätzlichem intensiven Tag pro Woche.
  final Effect perIntenseDay;

  AdaptationBlock? get current => blocks.lastOrNull;

  List<String> get statements => referenceHr == null
      ? const [
          'Zu wenige Radfahrten mit Leistung und Puls für einen Fitnessmarker.',
        ]
      : [
          'Fitnessmarker: Leistung bei ${referenceHr!.round()} bpm auf dem Rad'
              '${current?.markerWatts == null ? '' : ', zuletzt ${current!.markerWatts!.round()} W'}'
              ' (Messrauschen einer Fahrt ±${typicalErrorWatts!.round()} W)',
          'Trend der letzten ${AdaptationModel.blockDays} Tage gegen die davor: ${trend.text('W')}',
          'Je zusätzlicher Wochenstunde im Block davor: ${perWeeklyHour.text('W')}',
          'Je zusätzlichem intensiven Tag pro Woche im Block davor: ${perIntenseDay.text('W')}',
        ];

  Map<String, Object?> toJson() => {
    'rule': 'XC-REAKTION-2',
    'referenceHr': referenceHr,
    'slopeWattsPerBpm': slopeWattsPerBpm,
    'typicalErrorWatts': typicalErrorWatts,
    'blockDays': AdaptationModel.blockDays,
    'trend': trend.toJson(),
    'perWeeklyHour': perWeeklyHour.toJson(),
    'perIntenseDay': perIntenseDay.toJson(),
    'statements': statements,
    'blocks': [for (final b in blocks) b.toJson()],
  };
}

class AdaptationModel {
  const AdaptationModel._();

  /// Blocklänge: sechs Wochen, typische Dauer eines Trainingsblocks.
  static const blockDays = 42;

  /// Mindestens so viele Fahrten für einen Blockwert.
  static const minimumRides = 4;

  /// Mindestens so viele Blockpaare für eine Dosis-Wirkungs-Aussage.
  static const minimumPairs = 8;

  /// Mindestens so viele bekannte Tage, damit Umfang und Intensität eines
  /// Blocks belastbar sind.
  static const minimumKnownDays = 35;

  /// Mindeststreuung der Blöcke (Standardabweichung), damit eine Steigung
  /// nicht aus winzigen Unterschieden extrapoliert wird.
  static const minimumHoursSpread = 1.0;
  static const minimumIntenseSpread = 0.5;

  /// [training]: bekannte Tage mit Minuten und Intensität; fehlende Tage
  /// gelten als unbekannt. Blöcke enden am Tag vor [today].
  static AdaptationProfile analyse({
    required List<EfficiencyRide> rides,
    required Map<CalendarDay, ({int minutes, bool intense})> training,
    required CalendarDay today,
    required CalendarDay from,
  }) {
    if (rides.length < 2 * minimumRides) return AdaptationProfile.empty;
    final count = from.daysUntil(today) ~/ blockDays;
    if (count < 2) return AdaptationProfile.empty;
    CalendarDay startOf(int k) => today.addDays(-(count - k) * blockDays);
    int blockOf(CalendarDay d) {
      final offset = startOf(0).daysUntil(d);
      return offset < 0 ? -1 : offset ~/ blockDays;
    }

    final byBlock = <int, List<EfficiencyRide>>{};
    for (final r in rides) {
      final k = blockOf(r.day);
      if (k >= 0 && k < count) byBlock.putIfAbsent(k, () => []).add(r);
    }
    // Steigung innerhalb der Blöcke (gepoolt, um Blockmittel zentriert).
    var sxx = 0.0, sxy = 0.0;
    for (final list in byBlock.values.where((l) => l.length >= 2)) {
      final mh = _mean([for (final r in list) r.heartRate]);
      final mw = _mean([for (final r in list) r.watts]);
      for (final r in list) {
        sxx += (r.heartRate - mh) * (r.heartRate - mh);
        sxy += (r.heartRate - mh) * (r.watts - mw);
      }
    }
    if (sxx <= 0) return AdaptationProfile.empty;
    final slope = sxy / sxx;
    if (slope <= 0) return AdaptationProfile.empty;
    final hrs = [for (final r in rides) r.heartRate]..sort();
    final reference = hrs[hrs.length ~/ 2].roundToDouble();
    double marker(EfficiencyRide r) =>
        r.watts + slope * (reference - r.heartRate);

    final blocks = <AdaptationBlock>[];
    final residuals = <double>[];
    final values = <int, List<double>>{};
    for (var k = 0; k < count; k++) {
      final list = byBlock[k] ?? const <EfficiencyRide>[];
      final m = [for (final r in list) marker(r)];
      var minutes = 0, intense = 0, known = 0;
      for (var i = 0; i < blockDays; i++) {
        final t = training[startOf(k).addDays(i)];
        if (t == null) continue;
        known++;
        minutes += t.minutes;
        if (t.intense) intense++;
      }
      final enough = m.length >= minimumRides;
      if (enough) {
        values[k] = m;
        final mean = _mean(m);
        residuals.addAll(m.map((v) => v - mean));
      }
      blocks.add(
        AdaptationBlock(
          start: startOf(k),
          rides: m.length,
          markerWatts: enough ? _mean(m) : null,
          hoursPerWeek: known == 0 ? 0 : minutes / 60 / known * 7,
          intenseDaysPerWeek: known == 0 ? 0 : intense / known * 7,
          knownDays: known,
        ),
      );
    }
    final dfRes = residuals.length - values.length;
    final typical = dfRes <= 0
        ? 0.0
        : math.sqrt(residuals.fold(0.0, (a, v) => a + v * v) / dfRes);

    // Trend: letzter gegen vorletzten Block (Welch).
    var trend = const Effect(n: 0, verdict: EffectVerdict.insufficient);
    final last = values[count - 1], previous = values[count - 2];
    if (last != null && previous != null) {
      final d = _mean(last) - _mean(previous);
      final va = _var(last) / last.length,
          vb = _var(previous) / previous.length;
      final se = math.sqrt(va + vb);
      final df = se == 0
          ? 1
          : ((va + vb) *
                    (va + vb) /
                    (va * va / (last.length - 1) +
                        vb * vb / (previous.length - 1)))
                .floor()
                .clamp(1, 1000);
      trend = Effect.of(
        math.min(last.length, previous.length),
        d,
        _t95(df) * se,
        minimumRides,
      );
    }

    // Dosis-Wirkung über aufeinanderfolgende Blockpaare.
    final xsHours = <double>[], xsIntense = <double>[], ys = <double>[];
    for (var k = 0; k + 1 < count; k++) {
      final a = blocks[k], b = blocks[k + 1];
      if (a.markerWatts == null || b.markerWatts == null) continue;
      if (a.knownDays < minimumKnownDays) continue;
      xsHours.add(a.hoursPerWeek);
      xsIntense.add(a.intenseDaysPerWeek);
      ys.add(b.markerWatts! - a.markerWatts!);
    }
    return AdaptationProfile(
      referenceHr: reference,
      slopeWattsPerBpm: slope,
      typicalErrorWatts: typical,
      blocks: blocks,
      trend: trend,
      perWeeklyHour: _regression(
        xsHours,
        ys,
        minimumHoursSpread,
        'Wochenstunden unterscheiden sich zwischen den Blöcken zu wenig',
      ),
      perIntenseDay: _regression(
        xsIntense,
        ys,
        minimumIntenseSpread,
        'zu wenige Blöcke mit regelmäßig intensiven Tagen',
      ),
    );
  }

  static Effect _regression(
    List<double> xs,
    List<double> ys,
    double minimumSpread,
    String spreadNote,
  ) {
    final n = xs.length;
    if (n < 3) return Effect(n: n, verdict: EffectVerdict.insufficient);
    if (math.sqrt(_var(xs)) < minimumSpread) {
      return Effect(
        n: n,
        verdict: EffectVerdict.insufficient,
        note: spreadNote,
      );
    }
    final mx = _mean(xs), my = _mean(ys);
    var sxx = 0.0, sxy = 0.0;
    for (var i = 0; i < n; i++) {
      sxx += (xs[i] - mx) * (xs[i] - mx);
      sxy += (xs[i] - mx) * (ys[i] - my);
    }
    if (sxx <= 0) return Effect(n: n, verdict: EffectVerdict.insufficient);
    final b = sxy / sxx;
    final a = my - b * mx;
    var ss = 0.0;
    for (var i = 0; i < n; i++) {
      final r = ys[i] - (a + b * xs[i]);
      ss += r * r;
    }
    final se = math.sqrt(ss / (n - 2) / sxx);
    return Effect.of(n, b, _t95(n - 2) * se, minimumPairs);
  }

  static double _mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;

  static double _var(List<double> v) {
    if (v.length < 2) return 0;
    final m = _mean(v);
    return v.fold(0.0, (a, x) => a + (x - m) * (x - m)) / (v.length - 1);
  }

  static double _t95(int df) {
    const table = [
      12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, //
      2.201, 2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086, //
      2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042, //
    ];
    if (df < 1) return double.infinity;
    if (df <= table.length) return table[df - 1];
    if (df <= 60) return 2.0;
    return 1.96;
  }
}
