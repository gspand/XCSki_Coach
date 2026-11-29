/// Einheit im Detail: everything one recording tells – summary, synchronized
/// heart rate / speed or power / elevation traces, zones, map, laps, load,
/// decoupling, lactate samples and the plan of the day.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';

import 'coach_store.dart';
import 'plan_actual.dart';
import 'plan_evidence.dart';
import 'scout_samples.dart';
import 'ski_technique.dart';
import 'today_home.dart' show formatMinutes, weekdayOf;
import 'training_targets.dart';
import 'xc_design.dart';

/// One measured moment, minutes after the start.
class SessionPoint {
  const SessionPoint(
    this.minute, {
    this.hr,
    this.speed,
    this.elevation,
    this.power,
    this.cadence,
    this.lat,
    this.lon,
  });
  final double minute;
  final double? hr, speed, elevation, power, cadence, lat, lon;
}

class SessionLap {
  const SessionLap({
    required this.index,
    required this.startMinute,
    required this.minutes,
    this.km,
    this.hr,
    this.speed,
    this.power,
    this.ascent,
  });
  final int index;
  final double startMinute, minutes;
  final double? km, hr, speed, power, ascent;
}

class LactateMark {
  const LactateMark({
    required this.id,
    required this.minute,
    required this.value,
    required this.raw,
    required this.occasion,
    this.hr,
    this.power,
  });
  final String id, raw, occasion;
  final double minute, value;
  final double? hr, power;
}

/// Everything the detail view shows, read once.
class SessionDetail {
  SessionDetail({
    required this.session,
    required this.points,
    required this.laps,
    required this.maxHr,
    required this.lactate,
    required this.plan,
    this.device,
    this.lactateReaction,
  });

  /// What the coach does with the lactate samples of this sport
  /// (XC-LAKTAT-1/3), or null without a reaction.
  final String? lactateReaction;
  final NormalizedSession session;
  final String? device;
  final List<SessionPoint> points;
  final List<SessionLap> laps;
  final int? maxHr;
  final List<LactateMark> lactate;
  final DayPlanActual? plan;

  bool get isRun => session.modality == XcModality.running;
  bool get isErcolina => session.modality.isErcolina;
  bool get hasHr => points.any((p) => p.hr != null);
  bool get hasSpeed => points.any((p) => (p.speed ?? 0) > 0);
  bool get hasPower => points.any((p) => (p.power ?? 0) > 0);
  bool get hasElevation => points.any((p) => p.elevation != null);
  bool get hasTrack => points.where((p) => p.lat != null).length > 10;
  double get totalMinutes => math.max(
    session.durationSeconds / 60,
    points.isEmpty ? 0 : points.last.minute,
  );

  static SessionDetail load(
    CoachStore store,
    String athlete,
    NormalizedSession s,
  ) {
    final points = <SessionPoint>[];
    final laps = <SessionLap>[];
    String? device;
    final start = s.startedAtUtc;
    double minuteOf(String iso) =>
        DateTime.parse(iso).difference(start).inMilliseconds / 60000;
    if (s.source == NormalizedSessionSource.ercolina) {
      final id = s.rawMetadata['sessionId'] as String? ?? s.sourceId;
      final begin =
          store.db.raw.select(
                'SELECT started_at_utc_us FROM session WHERE id = ?',
                [id],
              ).firstOrNull?['started_at_utc_us']
              as int? ??
          s.startedAtUtcUs;
      for (final r in store.db.raw.select(
        'SELECT start_us, mean_power_w, end_us, recovery_us FROM stroke WHERE session_id = ? ORDER BY start_us',
        [id],
      )) {
        final w = (r['mean_power_w'] as num?)?.toDouble();
        final st = r['start_us'] as int, en = r['end_us'] as int;
        if (w == null) continue;
        points.add(SessionPoint(st / 60e6, power: w));
        // Stroke rate per minute from the stroke duration incl. recovery.
        final period = (en - st) + ((r['recovery_us'] as int?) ?? 0);
        if (period > 0) {
          points.add(SessionPoint(st / 60e6, cadence: 60e6 / period));
        }
      }
      for (final r in store.db.raw.select(
        'SELECT recorded_at_us, bpm FROM heart_rate_sample WHERE session_id = ? ORDER BY recorded_at_us',
        [id],
      )) {
        points.add(
          SessionPoint(
            ((r['recorded_at_us'] as int) - begin) / 60e6,
            hr: (r['bpm'] as num).toDouble(),
          ),
        );
      }
      points.sort((a, b) => a.minute.compareTo(b.minute));
    } else {
      final row = store.db.raw
          .select(
            r'''SELECT json_extract(data_json, '$.rawMetadata.garmin.samples') AS s,
                       json_extract(data_json, '$.rawMetadata.garmin.laps') AS l,
                       json_extract(data_json, '$.rawMetadata.garmin.deviceName') AS d
                  FROM normalized_session_record WHERE id = ?''',
            [s.id],
          )
          .firstOrNull;
      device = row?['d'] as String?;
      final samples = row?['s'] == null
          ? const []
          : jsonDecode(row!['s'] as String) as List;
      for (final x in samples) {
        if (x is! Map || x['timestamp'] is! String) continue;
        double? n(String k) => (x[k] as num?)?.toDouble();
        points.add(
          SessionPoint(
            minuteOf(x['timestamp'] as String),
            hr: n('heartRate'),
            speed: n('speed'),
            elevation: n('elevation'),
            power: n('power'),
            cadence: n('cadence'),
            lat: n('latitude'),
            lon: n('longitude'),
          ),
        );
      }
      final rawLaps = row?['l'] == null
          ? const []
          : jsonDecode(row!['l'] as String) as List;
      for (final (i, l) in rawLaps.indexed) {
        if (l is! Map || l['startTime'] is! String) continue;
        final from = minuteOf(l['startTime'] as String);
        final len = ((l['elapsedTime'] ?? l['movingTime']) as num? ?? 0) / 60;
        if (len <= 0) continue;
        final inLap = points.where(
          (p) => p.minute >= from && p.minute < from + len,
        );
        double? avg(double? Function(SessionPoint) f) {
          final v = [for (final p in inLap) ?f(p)];
          return v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;
        }

        final km = (l['distance'] as num?)?.toDouble();
        laps.add(
          SessionLap(
            index: i + 1,
            startMinute: from,
            minutes: len.toDouble(),
            km: km,
            hr: avg((p) => p.hr),
            speed: km != null && km > 0 ? km / (len / 60) : null,
            power: avg((p) => (p.power ?? 0) > 0 ? p.power : null),
            ascent: (l['elevationGain'] as num?)?.toDouble(),
          ),
        );
      }
    }
    final refs = IntensityReferences.load(store, athlete);
    final end = s.startedAtUtcUs + s.durationSeconds * 1000000;
    final lactate = <LactateMark>[];
    for (final d in currentScoutSamples(store, athlete)) {
      final at = d['sampledAtUs'] as int?;
      final number = (d['number'] as num?)?.toDouble();
      final mine =
          d['sessionId'] == s.id ||
          (d['sessionId'] == null &&
              at != null &&
              at >= s.startedAtUtcUs - 600000000 &&
              at <= end + 1800000000);
      if (!mine || number == null || at == null) continue;
      lactate.add(
        LactateMark(
          id: d['sampleId'] as String,
          minute: (at - s.startedAtUtcUs) / 60e6,
          value: number,
          raw: d['raw'] as String? ?? deNumber(number, 1),
          occasion: d['occasion'] as String? ?? '',
          hr: (d['heartRate'] as num?)?.toDouble(),
          power: (d['powerW'] as num?)?.toDouble(),
        ),
      );
    }
    lactate.sort((a, b) => a.minute.compareTo(b.minute));
    String? reaction;
    final sport = lactateSportOf(s.modality);
    if (lactate.isNotEmpty) {
      final check = refs.lactateChecks[sport];
      final test =
          refs.tests[sport] ?? refs.tests['cycling'] ?? refs.tests['running'];
      final own = refs.lactate[sport];
      if (own != null) {
        reaction =
            'Fließt in deine eigene Laktatkurve (${own.n} Proben): Puls- und '
            'Laktatbereiche für diese Sportart rechnet der Coach daraus.';
      } else if (check != null) {
        final hr = check.lt1Hr.round();
        final ref = refs.tests[sport]?.lt1Hr;
        reaction = ref != null && hr < ref - 1
            ? 'Erste Schwelle derzeit ≈ ${math.max(ref - LactateCheck.maxDropBpm, hr)} bpm statt $ref bpm '
                  '(Test). Der Coach senkt Puls${check.lt1Watt != null ? ' und Watt' : ''} aller lockeren '
                  'und Grundlageneinheiten der nächsten 28 Tage; die Begründung steht in jeder Einheit.'
            : ref == null && check.latest.lactate > check.lt1Lactate
            ? 'Über ${deNumber(check.lt1Lactate, 1)} mmol/L (LT1${test == null ? ', Standard' : ''}): Der Coach '
                  'begrenzt den Puls lockerer Einheiten dieser Sportart 28 Tage lang auf ≈ ${hr - 3} bpm.'
            : 'Passt zu deiner ersten Schwelle – keine Änderung der Bereiche.';
      }
    }
    DayPlanActual? plan;
    try {
      plan = planActual(
        store,
        athlete,
        CalendarDay.ofLocal(s.startedAtLocal),
        days: 1,
      ).first;
    } catch (_) {
      plan = null;
    }
    return SessionDetail(
      session: s,
      points: points,
      laps: laps,
      maxHr: refs.maxHr,
      lactate: lactate,
      plan: plan,
      device: device,
      lactateReaction: reaction,
    );
  }

  /// Value of [f] around [minute] (nearest sample within two minutes).
  double? valueAt(double minute, double? Function(SessionPoint) f) {
    SessionPoint? best;
    var gap = 2.0;
    for (final p in points) {
      final v = f(p);
      if (v == null) continue;
      final d = (p.minute - minute).abs();
      if (d < gap) {
        gap = d;
        best = p;
      }
    }
    return best == null ? null : f(best);
  }

  /// Seconds per heart-rate zone (Z1–Z5): from the stream, else from the
  /// stored histogram, else the whole session in the zone of its average.
  List<double> zoneSeconds() {
    final z = List<double>.filled(5, 0);
    final mx = maxHr;
    if (mx == null) return z;
    final hr = [
      for (final p in points)
        if (p.hr != null && p.hr! > 0) p,
    ];
    if (hr.length > 10) {
      for (var i = 0; i < hr.length - 1; i++) {
        final dt = math.min(10.0, (hr[i + 1].minute - hr[i].minute) * 60);
        if (dt > 0) z[heartRateZoneOf(hr[i].hr!, mx)] += dt;
      }
      return z;
    }
    final f = session.rawMetadata[normalizedStreamFeaturesKey];
    final histogram = f is Map ? f[heartRateSecondsByBpmKey] : null;
    if (histogram is Map && histogram.isNotEmpty) {
      for (final e in histogram.entries) {
        final bpm = double.tryParse(e.key.toString());
        if (bpm != null && e.value is num) {
          z[heartRateZoneOf(bpm, mx)] += (e.value as num).toDouble();
        }
      }
      return z;
    }
    final avg = session.internalMetrics.averageHeartRateBpm;
    if (avg != null && avg > 0) {
      z[heartRateZoneOf(avg, mx)] = session.movingTimeSeconds.toDouble();
    }
    return z;
  }

  /// Edwards TRIMP: minutes in zone × zone number.
  double get trimp {
    final z = zoneSeconds();
    var t = 0.0;
    for (var i = 0; i < 5; i++) {
      t += z[i] / 60 * (i + 1);
    }
    return t;
  }

  /// Aerobic decoupling (Pa:HR / Pw:HR) between the halves, in percent.
  /// Positive: the heart rate drifted up for the same output.
  double? get decoupling {
    final usePower = hasPower && !hasSpeed || isErcolina;
    double? out(SessionPoint p) => usePower
        ? ((p.power ?? 0) > 0 ? p.power : null)
        : ((p.speed ?? 0) > 0 ? p.speed : null);
    if (totalMinutes < 40) return null;
    final half = totalMinutes / 2;
    double? ef(bool first) {
      final o = <double>[], h = <double>[];
      for (final p in points) {
        if (p.minute < 10 && first) continue;
        if ((p.minute < half) != first) continue;
        if (out(p) case final v?) o.add(v);
        if (p.hr case final v? when v > 0) h.add(v);
      }
      if (o.length < 20 || h.length < 20) return null;
      return (o.reduce((a, b) => a + b) / o.length) /
          (h.reduce((a, b) => a + b) / h.length);
    }

    final a = ef(true), b = ef(false);
    if (a == null || b == null || a == 0) return null;
    return (a - b) / a * 100;
  }
}

class SessionAnalysisScreen extends StatefulWidget {
  const SessionAnalysisScreen({
    super.key,
    required this.store,
    required this.athlete,
    required this.session,
  });
  final CoachStore store;
  final String athlete;
  final NormalizedSession session;

  @override
  State<SessionAnalysisScreen> createState() => _SessionAnalysisScreenState();
}

class _SessionAnalysisScreenState extends State<SessionAnalysisScreen> {
  late NormalizedSession session = widget.session;
  late SessionDetail detail = SessionDetail.load(
    widget.store,
    widget.athlete,
    session,
  );

  void reload() {
    final s = session;
    final fresh = widget.store.storage
        .loadNormalizedSessions(
          widget.athlete,
          fromUtcUs: s.startedAtUtcUs,
          toUtcUs: s.startedAtUtcUs,
          limit: null,
        )
        .where((x) => x.id == s.id)
        .firstOrNull;
    setState(() {
      session = fresh ?? s;
      detail = SessionDetail.load(widget.store, widget.athlete, session);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = detail;
    final s = d.session;
    final t = s.startedAtLocal;
    return Scaffold(
      backgroundColor: c.page,
      appBar: AppBar(
        backgroundColor: c.page,
        title: Text(
          '${weekdayOf(CalendarDay.ofLocal(t))}, ${t.day}.${t.month}.${t.year}',
        ),
      ),
      body: SessionAnalysisView(
        detail: d,
        store: widget.store,
        athlete: widget.athlete,
        onChanged: reload,
      ),
    );
  }
}

class SessionAnalysisView extends StatelessWidget {
  const SessionAnalysisView({
    super.key,
    required this.detail,
    required this.store,
    required this.athlete,
    required this.onChanged,
  });
  final SessionDetail detail;
  final CoachStore store;
  final String athlete;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = detail;
    final s = d.session;
    final ski = isSnowSki(s.modality) || isRollerSki(s.modality);
    return LayoutBuilder(
      builder: (context, box) {
        final pad = box.maxWidth < 600 ? Gap.m : Gap.l;
        final wide = box.maxWidth >= 980;
        Widget pair(Widget a, Widget b) => wide
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: a),
                    const SizedBox(width: Gap.m),
                    Expanded(child: b),
                  ],
                ),
              )
            : Column(
                children: [
                  a,
                  const SizedBox(height: Gap.m),
                  b,
                ],
              );
        return ListView(
          padding: EdgeInsets.fromLTRB(pad, Gap.s, pad, Gap.xl),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Hero(detail: d),
                    if (ski) ...[
                      const SizedBox(height: Gap.m),
                      _TechniqueCard(
                        session: s,
                        book: SkiTechniqueBook(store, athlete),
                        onChanged: onChanged,
                      ),
                    ],
                    const SizedBox(height: Gap.m),
                    _TraceCard(detail: d),
                    const SizedBox(height: Gap.m),
                    pair(
                      _ZoneCard(detail: d),
                      d.hasTrack
                          ? _MapCard(detail: d)
                          : _FiguresCard(detail: d),
                    ),
                    if (d.hasTrack) ...[
                      const SizedBox(height: Gap.m),
                      _FiguresCard(detail: d),
                    ],
                    const SizedBox(height: Gap.m),
                    pair(
                      _LactateCard(
                        detail: d,
                        store: store,
                        athlete: athlete,
                        onChanged: onChanged,
                      ),
                      _PlanCard(detail: d),
                    ),
                    if (d.laps.length > 1) ...[
                      const SizedBox(height: Gap.m),
                      _LapCard(detail: d),
                    ],
                    const SizedBox(height: Gap.s),
                    Text(
                      'Quelle: ${s.source.label}'
                      '${d.device == null ? '' : ' · ${d.device}'}'
                      '${d.points.isEmpty ? ' · keine Detaildaten (nur Zusammenfassung) – Verläufe gibt es für Einheiten mit Sekundendaten' : ''}',
                      style: XcType.small(c).copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

String _clock(double minutes) {
  final m = minutes.round();
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
}

String _mmss(double minutes) {
  final sec = (minutes * 60).round();
  final h = sec ~/ 3600, m = (sec % 3600) ~/ 60, s = sec % 60;
  final ms =
      '${h > 0 ? m.toString().padLeft(2, '0') : m}:${s.toString().padLeft(2, '0')}';
  return h > 0 ? '$h:$ms' : ms;
}

String _pace(double kmh) {
  if (kmh <= 0) return '–';
  final sec = 3600 / kmh;
  return '${sec ~/ 60}:${(sec % 60).round().toString().padLeft(2, '0')}';
}

class _Hero extends StatelessWidget {
  const _Hero({required this.detail});
  final SessionDetail detail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = detail;
    final s = d.session;
    final t = s.startedAtLocal;
    final km = s.distanceKm;
    final moving = s.movingTimeSeconds / 60;
    final kmh = km != null && moving > 0 ? km / (moving / 60) : null;
    final power = s.externalMetrics.averagePowerWatt;
    final figures = <(String, String, String)>[
      ('Dauer', _clock(moving), 'h:min'),
      if (km != null && km >= .2) ('Distanz', deNumber(km, 1), 'km'),
      if (kmh != null && km! >= .2)
        d.isRun
            ? ('Pace', _pace(kmh), 'min/km')
            : ('Tempo', deNumber(kmh, 1), 'km/h'),
      if (s.internalMetrics.averageHeartRateBpm case final hr?)
        (
          'Puls',
          '${hr.round()}',
          s.internalMetrics.peakHeartRateBpm == null
              ? 'bpm Ø'
              : 'Ø · max ${s.internalMetrics.peakHeartRateBpm}',
        ),
      if ((s.elevationGainMetres ?? 0) >= 10)
        ('Anstieg', '${s.elevationGainMetres!.round()}', 'Hm'),
      if (power != null && power > 0) ('Leistung', '${power.round()}', 'W Ø'),
      if (d.trimp > 0) ('Belastung', '${d.trimp.round()}', 'TRIMP'),
    ];
    final tech =
        s.modality == XcModality.skiNordicUnknown ||
            s.modality == XcModality.rollerSkiUnknown
        ? 'Technik offen'
        : null;
    return XcHeroSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(sportIcon(s.modality.label), color: c.action, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '${s.modality.label.toUpperCase()}'
                  '${tech == null ? '' : ' · ${tech.toUpperCase()}'}',
                  style: XcType.label(c).copyWith(color: c.action),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            s.title.isEmpty ? s.modality.label : s.title,
            style: XcType.title(c).copyWith(color: c.onHero, fontSize: 30),
          ),
          Text(
            '${t.hour}:${t.minute.toString().padLeft(2, '0')} Uhr'
            '${s.isIndoor ? ' · drinnen' : ''}',
            style: XcType.small(c).copyWith(color: c.onHeroMuted),
          ),
          const SizedBox(height: Gap.m),
          Wrap(
            spacing: Gap.xl,
            runSpacing: Gap.m,
            children: [
              for (final (label, value, unit) in figures)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label.toUpperCase(),
                      style: XcType.label(
                        c,
                      ).copyWith(color: c.onHeroMuted, fontSize: 10.5),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: XcType.figure(c, size: 28, color: c.onHero),
                    ),
                    Text(
                      unit,
                      style: XcType.small(c).copyWith(color: c.onHeroMuted),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TechniqueCard extends StatelessWidget {
  const _TechniqueCard({
    required this.session,
    required this.book,
    required this.onChanged,
  });
  final NormalizedSession session;
  final SkiTechniqueBook book;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final s = session;
    final open =
        s.modality == XcModality.skiNordicUnknown ||
        s.modality == XcModality.rollerSkiUnknown;
    final manual =
        s.classificationProvenance == ClassificationProvenance.manual;
    return Container(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.s),
      decoration: xcSurface(c, radius: Radii.card),
      child: Wrap(
        spacing: Gap.m,
        runSpacing: Gap.s,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Technik', style: XcType.section(c)),
          TechniqueChooser(
            current: open ? null : s.modality,
            roller: isRollerSki(s.modality),
            onSelected: (m) {
              book.assign([s.id], m);
              onChanged();
            },
          ),
          Text(
            open
                ? 'offen – die Uhr hat die Technik nicht sicher erkannt'
                : manual
                ? 'von dir zugeordnet'
                : 'von der Uhr erkannt',
            style: XcType.small(c).copyWith(color: open ? c.warn : c.muted),
          ),
        ],
      ),
    );
  }
}

/// A lane of the synchronized trace chart.
class _Lane {
  const _Lane(
    this.label,
    this.unit,
    this.color,
    this.values, {
    this.digits = 0,
    this.fill = false,
    this.zoned = false,
    this.height = 96,
    this.format,
  });
  final String label, unit;
  final Color color;
  final List<double?> values;
  final int digits;
  final bool fill, zoned;
  final double height;
  final String Function(double)? format;

  String text(double v) => format?.call(v) ?? deNumber(v, digits);
}

class _TraceCard extends StatelessWidget {
  const _TraceCard({required this.detail});
  final SessionDetail detail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = detail;
    if (d.points.isEmpty) {
      return XcCard(
        title: 'Verlauf',
        icon: Icons.show_chart,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.m),
          child: Text(
            'Für diese Einheit liegen nur Summenwerte vor. Neue Garmin- und '
            'Ercolina-Einheiten bringen den Sekundenverlauf mit.',
            style: XcType.small(c),
          ),
        ),
      );
    }
    final total = d.totalMinutes;
    return LayoutBuilder(
      builder: (context, box) => _lanes(context, c, d, total, box.maxWidth),
    );
  }

  Widget _lanes(
    BuildContext context,
    XcColors c,
    SessionDetail d,
    double total,
    double width,
  ) {
    // About one value per three pixels: smooth, but every interval visible.
    final n = math.max(
      40,
      math.min(math.min(400, (total * 4).round()), (width - _gutter) ~/ 3),
    );
    List<double?> bucket(double? Function(SessionPoint) f) {
      final sum = List<double>.filled(n, 0), cnt = List<int>.filled(n, 0);
      for (final p in d.points) {
        final v = f(p);
        if (v == null) continue;
        final i = (p.minute / total * n).floor().clamp(0, n - 1);
        sum[i] += v;
        cnt[i]++;
      }
      return [for (var i = 0; i < n; i++) cnt[i] == 0 ? null : sum[i] / cnt[i]];
    }

    final lanes = <_Lane>[
      if (d.hasHr)
        _Lane(
          'Puls',
          'bpm',
          c.heartRate,
          bucket((p) => (p.hr ?? 0) > 30 ? p.hr : null),
          zoned: d.maxHr != null,
          height: 120,
        ),
      if (d.hasPower)
        _Lane(
          d.isErcolina ? 'Zugleistung' : 'Leistung',
          'W',
          c.power,
          bucket((p) => (p.power ?? 0) > 0 ? p.power : null),
          fill: true,
        ),
      if (d.hasSpeed && !d.isErcolina)
        d.isRun
            ? _Lane(
                'Pace',
                'min/km',
                c.accent,
                bucket((p) => (p.speed ?? 0) > 2 ? p.speed : null),
                format: _pace,
              )
            : _Lane(
                'Tempo',
                'km/h',
                c.accent,
                bucket((p) => (p.speed ?? 0) > 0 ? p.speed : null),
                digits: 1,
              ),
      if (d.isErcolina && d.points.any((p) => p.cadence != null))
        _Lane(
          'Schlagfrequenz',
          '/min',
          c.accent,
          bucket(
            (p) => p.cadence != null && p.cadence! < 120 ? p.cadence : null,
          ),
        ),
      if (d.hasElevation)
        _Lane(
          'Höhe',
          'm',
          c.muted,
          bucket((p) => p.elevation),
          fill: true,
          height: 72,
        ),
    ];
    return XcCard(
      title: 'Verlauf',
      icon: Icons.show_chart,
      source:
          'Alle Spuren teilen die Zeitachse: Zeiger darüberführen zeigt die Werte '
          'desselben Moments. Puls in den Farben der Zonen (Olympiatoppen, % HFmax), '
          'senkrechte Linien sind Runden, Punkte Laktatproben.',
      child: _Traces(
        lanes: lanes,
        total: total,
        maxHr: d.maxHr,
        laps: [for (final l in d.laps.skip(1)) l.startMinute],
        lactate: d.lactate,
      ),
    );
  }
}

class _Traces extends StatefulWidget {
  const _Traces({
    required this.lanes,
    required this.total,
    required this.maxHr,
    required this.laps,
    required this.lactate,
  });
  final List<_Lane> lanes;
  final double total;
  final int? maxHr;
  final List<double> laps;
  final List<LactateMark> lactate;

  @override
  State<_Traces> createState() => _TracesState();
}

class _TracesState extends State<_Traces> {
  double? hover;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final height = widget.lanes.fold(0.0, (a, l) => a + l.height + 18) + 22;
    return LayoutBuilder(
      builder: (context, box) {
        void at(Offset o) => setState(
          () => hover = ((o.dx - _gutter) / (box.maxWidth - _gutter)).clamp(
            0.0,
            1.0,
          ),
        );
        return MouseRegion(
          onHover: (e) => at(e.localPosition),
          onExit: (_) => setState(() => hover = null),
          child: GestureDetector(
            onPanDown: (e) => at(e.localPosition),
            onPanUpdate: (e) => at(e.localPosition),
            child: CustomPaint(
              size: Size(box.maxWidth, height),
              painter: _TracePainter(
                lanes: widget.lanes,
                total: widget.total,
                maxHr: widget.maxHr,
                laps: widget.laps,
                lactate: widget.lactate,
                hover: hover,
                c: c,
              ),
            ),
          ),
        );
      },
    );
  }
}

const _gutter = 46.0;

class _TracePainter extends CustomPainter {
  _TracePainter({
    required this.lanes,
    required this.total,
    required this.maxHr,
    required this.laps,
    required this.lactate,
    required this.hover,
    required this.c,
  });
  final List<_Lane> lanes;
  final double total;
  final int? maxHr;
  final List<double> laps;
  final List<LactateMark> lactate;
  final double? hover;
  final XcColors c;

  TextPainter _text(
    String s,
    Color color, {
    double size = 10.5,
    bool bold = false,
  }) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        fontFamily: xcFont,
        fontSize: size,
        color: color,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - _gutter;
    double xOf(double minute) => _gutter + minute / total * w;
    var top = 0.0;
    final hoverX = hover == null ? null : _gutter + hover! * w;
    final readouts = <(String, Color)>[];
    for (final lane in lanes) {
      _text(
        lane.label.toUpperCase(),
        c.muted,
        size: 10,
        bold: true,
      ).paint(canvas, Offset(_gutter, top));
      top += 16;
      final vals = [for (final v in lane.values) ?v];
      if (vals.isEmpty) {
        top += lane.height + 2;
        continue;
      }
      var lo = vals.reduce(math.min), hi = vals.reduce(math.max);
      if (hi - lo < 1e-6) {
        hi += 1;
        lo -= 1;
      }
      final padV = (hi - lo) * .08;
      lo -= padV;
      hi += padV;
      if (lane.label != 'Höhe') lo = math.max(lo, 0);
      if (lane.fill && lane.label != 'Höhe') lo = 0;
      final rect = Rect.fromLTWH(_gutter, top, w, lane.height);
      double yOf(double v) => rect.bottom - (v - lo) / (hi - lo) * rect.height;
      final grid = Paint()
        ..color = c.line
        ..strokeWidth = 1;
      for (final f in [0.0, .5, 1.0]) {
        final y = rect.top + rect.height * f;
        canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), grid);
        final v = hi - (hi - lo) * f;
        final tp = _text(lane.text(v), c.muted, size: 10);
        tp.paint(canvas, Offset(_gutter - tp.width - 6, y - tp.height / 2));
      }
      final n = lane.values.length;
      double xi(int i) => _gutter + (i + .5) / n * w;
      // Area.
      if (lane.fill) {
        final path = Path();
        var open = false;
        double? lastX;
        for (var i = 0; i < n; i++) {
          final v = lane.values[i];
          if (v == null) {
            if (open) {
              path.lineTo(lastX!, rect.bottom);
              path.close();
              open = false;
            }
            continue;
          }
          if (!open) {
            path.moveTo(xi(i), rect.bottom);
            open = true;
          }
          path.lineTo(xi(i), yOf(v));
          lastX = xi(i);
        }
        if (open) {
          path.lineTo(lastX!, rect.bottom);
          path.close();
        }
        canvas.drawPath(
          path,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                lane.color.withValues(alpha: .32),
                lane.color.withValues(alpha: .04),
              ],
            ).createShader(rect),
        );
      }
      // Line, per zone colour for the heart rate.
      for (var i = 1; i < n; i++) {
        final a = lane.values[i - 1], b = lane.values[i];
        if (a == null || b == null) continue;
        final color = lane.zoned && maxHr != null
            ? c.zones[heartRateZoneOf((a + b) / 2, maxHr!)]
            : lane.color;
        canvas.drawLine(
          Offset(xi(i - 1), yOf(a)),
          Offset(xi(i), yOf(b)),
          Paint()
            ..color = color
            ..strokeWidth = lane.zoned ? 2.2 : 1.8
            ..strokeCap = StrokeCap.round,
        );
      }
      // Laps.
      for (final m in laps) {
        canvas.drawLine(
          Offset(xOf(m), rect.top),
          Offset(xOf(m), rect.bottom),
          Paint()
            ..color = c.line.withValues(alpha: .55)
            ..strokeWidth = 1,
        );
      }
      // Lactate on the heart-rate lane.
      if (lane.label == 'Puls') {
        for (final l in lactate) {
          final v =
              l.hr ??
              lane.values[(l.minute / total * n).floor().clamp(0, n - 1)];
          if (v == null || l.minute < 0 || l.minute > total) continue;
          final o = Offset(xOf(l.minute), yOf(v));
          canvas.drawCircle(o, 7, Paint()..color = c.lactate);
          canvas.drawCircle(
            o,
            7,
            Paint()
              ..color = c.surface
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
          final tp = _text(
            '${deNumber(l.value, 1)} mmol/L',
            c.lactate,
            size: 10.5,
            bold: true,
          );
          tp.paint(canvas, Offset(o.dx - tp.width / 2, o.dy - 22));
        }
      }
      if (hoverX != null) {
        final i = (hover! * n).floor().clamp(0, n - 1);
        final v = lane.values[i];
        if (v != null) {
          canvas.drawCircle(
            Offset(xi(i), yOf(v)),
            4,
            Paint()
              ..color = lane.zoned && maxHr != null
                  ? c.zones[heartRateZoneOf(v, maxHr!)]
                  : lane.color,
          );
          readouts.add(('${lane.text(v)} ${lane.unit}', lane.color));
        }
      }
      top += lane.height + 2;
    }
    // Time axis.
    final steps = [5, 10, 15, 20, 30, 60, 120];
    final step = steps.firstWhere((s) => total / s <= 8, orElse: () => 240);
    for (var m = 0; m <= total + .01; m += step) {
      final tp = _text(_clock(m.toDouble()), c.muted, size: 10);
      final x = xOf(m.toDouble());
      if (x + tp.width / 2 > size.width) continue;
      tp.paint(canvas, Offset(x - tp.width / 2, top + 6));
    }
    if (hoverX != null) {
      canvas.drawLine(
        Offset(hoverX, 0),
        Offset(hoverX, top),
        Paint()
          ..color = c.ink.withValues(alpha: .35)
          ..strokeWidth = 1,
      );
      final lines = [(_clock(hover! * total), c.ink), ...readouts];
      final painters = [
        for (final (i, (s, color)) in lines.indexed)
          _text(s, i == 0 ? c.muted : color, size: 11.5, bold: i > 0),
      ];
      final bw = painters.map((p) => p.width).reduce(math.max) + 20;
      final bh = painters.fold(0.0, (a, p) => a + p.height + 2) + 14;
      var bx = hoverX + 12;
      if (bx + bw > size.width) bx = hoverX - 12 - bw;
      final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(bx, 18, bw, bh),
        const Radius.circular(8),
      );
      canvas.drawRRect(
        box.shift(const Offset(0, 2)),
        Paint()..color = Colors.black.withValues(alpha: .08),
      );
      canvas.drawRRect(box, Paint()..color = c.surface);
      canvas.drawRRect(
        box,
        Paint()
          ..color = c.line
          ..style = PaintingStyle.stroke,
      );
      var y = 25.0;
      for (final p in painters) {
        p.paint(canvas, Offset(bx + 10, y));
        y += p.height + 2;
      }
    }
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.hover != hover || old.lanes != lanes || old.c != c;
}

class _ZoneCard extends StatelessWidget {
  const _ZoneCard({required this.detail});
  final SessionDetail detail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final z = detail.zoneSeconds();
    final sum = z.fold(0.0, (a, b) => a + b);
    final mx = detail.maxHr;
    final bounds = [0, ...heartRateZoneUpperPercent];
    const names = ['Z1', 'Z2', 'Z3', 'Z4', 'Z5'];
    const meaning = [
      'Regeneration · Grundlage',
      'Grundlage',
      'Schwelle',
      'VO₂max',
      'Spitze',
    ];
    final top = z.reduce(math.max);
    return XcCard(
      title: 'Zeit in Zonen',
      icon: Icons.stacked_bar_chart,
      figure: sum == 0 ? null : '${(100 * (z[0] + z[1]) / sum).round()} %',
      figureUnit: sum == 0 ? null : 'locker (Z1–Z2)',
      source: mx == null
          ? 'Ohne HFmax keine Zonen.'
          : 'Zonen nach Olympiatoppen in % deiner HFmax $mx bpm. '
                'Zeit aus dem Sekundenpuls; ohne Verlauf aus dem Pulshistogramm '
                'oder dem Ø-Puls.',
      child: sum == 0
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.m),
              child: Text('Kein Puls aufgezeichnet.', style: XcType.small(c)),
            )
          : Column(
              children: [
                for (var i = 4; i >= 0; i--)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 92,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                names[i],
                                style: XcType.number(c, color: c.zones[i]),
                              ),
                              if (mx != null)
                                Text(
                                  i == 4
                                      ? '≥ ${(mx * bounds[4] / 100).round()} bpm'
                                      : '${(mx * bounds[i] / 100).round()}–${(mx * bounds[i + 1] / 100).round() - 1}',
                                  style: XcType.small(c).copyWith(fontSize: 11),
                                ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Tooltip(
                            message: meaning[i],
                            child: Stack(
                              children: [
                                Container(
                                  height: 22,
                                  decoration: BoxDecoration(
                                    color: c.surfaceMuted,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                FractionallySizedBox(
                                  widthFactor: top == 0 ? 0 : z[i] / top,
                                  child: Container(
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: c.zones[i],
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 118,
                          child: Text(
                            '${formatMinutes((z[i] / 60).round())} · ${(100 * z[i] / sum).round()} %',
                            textAlign: TextAlign.right,
                            style: XcType.small(c).copyWith(color: c.ink),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _MapCard extends StatelessWidget {
  const _MapCard({required this.detail});
  final SessionDetail detail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final pts = [
      for (final p in detail.points)
        if (p.lat != null && p.lon != null && p.lat != 0) p,
    ];
    return XcCard(
      title: 'Strecke',
      icon: Icons.route_outlined,
      figure: detail.session.distanceKm == null
          ? null
          : deNumber(detail.session.distanceKm!, 1),
      figureUnit: 'km',
      source:
          'GPS-Spur der Uhr, eingefärbt nach Pulszone. Grün: Start, dunkel: Ziel.',
      child: AspectRatio(
        aspectRatio: 1.45,
        child: CustomPaint(
          painter: _MapPainter(points: pts, maxHr: detail.maxHr, c: c),
        ),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({required this.points, required this.maxHr, required this.c});
  final List<SessionPoint> points;
  final int? maxHr;
  final XcColors c;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final lat0 = points.first.lat! * math.pi / 180;
    final xs = [for (final p in points) p.lon! * math.cos(lat0)];
    final ys = [for (final p in points) -p.lat!];
    final minX = xs.reduce(math.min), maxX = xs.reduce(math.max);
    final minY = ys.reduce(math.min), maxY = ys.reduce(math.max);
    const pad = 14.0;
    final scale = math.min(
      (size.width - 2 * pad) / math.max(1e-9, maxX - minX),
      (size.height - 2 * pad) / math.max(1e-9, maxY - minY),
    );
    final ox = (size.width - (maxX - minX) * scale) / 2;
    final oy = (size.height - (maxY - minY) * scale) / 2;
    Offset at(int i) =>
        Offset(ox + (xs[i] - minX) * scale, oy + (ys[i] - minY) * scale);
    final bg = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(10),
    );
    canvas.drawRRect(bg, Paint()..color = c.surfaceMuted);
    final grid = Paint()
      ..color = c.line.withValues(alpha: .6)
      ..strokeWidth = 1;
    for (var g = 1; g < 6; g++) {
      final x = size.width * g / 6, y = size.height * g / 6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    // Casing, then the zone-coloured line.
    final casing = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < points.length; i++) {
      casing.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
      casing,
      Paint()
        ..color = c.surface
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    for (var i = 1; i < points.length; i++) {
      final hr = points[i].hr;
      canvas.drawLine(
        at(i - 1),
        at(i),
        Paint()
          ..color = hr != null && maxHr != null
              ? c.zones[heartRateZoneOf(hr, maxHr!)]
              : c.accent
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
    }
    void dot(Offset o, Color color) {
      canvas.drawCircle(o, 7, Paint()..color = c.surface);
      canvas.drawCircle(o, 5, Paint()..color = color);
    }

    dot(at(points.length - 1), c.ink);
    dot(at(0), c.ok);
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.points != points || old.c != c;
}

class _FiguresCard extends StatelessWidget {
  const _FiguresCard({required this.detail});
  final SessionDetail detail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = detail;
    final s = d.session;
    final dec = d.decoupling;
    double? peak(double? Function(SessionPoint) f) {
      final v = [for (final p in d.points) ?f(p)];
      return v.isEmpty ? null : v.reduce(math.max);
    }

    double? mean(double? Function(SessionPoint) f) {
      final v = [
        for (final p in d.points)
          if (f(p) case final x? when x > 0) x,
      ];
      return v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;
    }

    final km = s.distanceKm;
    final hr = s.internalMetrics.averageHeartRateBpm;
    final kmh = km != null && s.movingTimeSeconds > 0
        ? km / (s.movingTimeSeconds / 3600)
        : null;
    final e = s.externalMetrics;
    final tiles = <(String, String, String, String?)>[
      if (d.trimp > 0)
        (
          'Belastung',
          '${d.trimp.round()}',
          'TRIMP',
          'Edwards-TRIMP: Minuten je Zone × Zonennummer. Lockere 90 min ≈ 120–150, '
              'harte Intervalleinheit ≈ 150–200.',
        ),
      if (dec != null)
        (
          'Entkopplung',
          '${dec >= 0 ? '+' : ''}${deNumber(dec, 1)}',
          '%',
          'Wie stark der Puls im Verhältnis zu ${d.hasPower && !d.hasSpeed || d.isErcolina ? 'Leistung' : 'Tempo'} '
              'in der zweiten Hälfte gestiegen ist. Unter 5 %: aerobe Grundlage trägt '
              'die Dauer. Im Gelände (Anstiege, Abfahrten) nur grob.',
        ),
      if (kmh != null && hr != null && hr > 0 && !d.isErcolina && km! > .5)
        (
          'Effizienz',
          deNumber(kmh * 1000 / 60 / hr, 2),
          'm pro Herzschlag',
          'Strecke je Herzschlag: steigt sie bei gleicher Strecke und Technik, '
              'wirst du ökonomischer.',
        ),
      if (s.internalMetrics.peakHeartRateBpm case final p?)
        (
          'Max. Puls',
          '$p',
          d.maxHr == null ? 'bpm' : '${(100 * p / d.maxHr!).round()} % HFmax',
          null,
        ),
      if (peak((p) => p.speed) case final v? when !d.isErcolina && v > 0)
        ('Max. Tempo', deNumber(v, 1), 'km/h', null),
      if (e.normalizedPowerWatt case final np? when np > 0)
        ('Normalized Power', '${np.round()}', 'W', null),
      if (e.workPhaseAveragePowerWatt case final w? when w > 0)
        (
          'Zugleistung',
          '${w.round()}',
          'W Ø Arbeitsphase',
          'Leistung während des Stockzugs, ohne Rückholphase.',
        ),
      if (e.workJoule case final j? when j > 0)
        ('Arbeit', deNumber(j / 1000, 0), 'kJ', null),
      if (e.leftRightSymmetryPercent case final sym?)
        ('Symmetrie', '${sym.round()}', '% links/rechts', null),
      if (mean((p) => p.cadence) case final cad? when !d.isErcolina)
        (
          d.isRun ? 'Schrittfrequenz' : 'Trittfrequenz',
          '${(d.isRun ? cad * 2 : cad).round()}',
          '/min',
          null,
        ),
      if (e.strokeOrCadenceRate case final r? when d.isErcolina)
        ('Schlagfrequenz', '${r.round()}', '/min', null),
      if ((s.elevationLossMetres ?? 0) >= 10)
        ('Abstieg', '${s.elevationLossMetres!.round()}', 'Hm', null),
    ];
    return XcCard(
      title: 'Kennzahlen',
      icon: Icons.insights_outlined,
      child: tiles.isEmpty
          ? Text('Keine weiteren Kennzahlen.', style: XcType.small(c))
          : Wrap(
              spacing: Gap.s,
              runSpacing: Gap.s,
              children: [
                for (final (label, value, unit, info) in tiles)
                  Container(
                    width: 168,
                    padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                    decoration: BoxDecoration(
                      color: c.surfaceMuted,
                      borderRadius: BorderRadius.circular(Radii.card - 4),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                label.toUpperCase(),
                                style: XcType.label(c),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (info != null) XcInfo(info, size: 14),
                          ],
                        ),
                        Text(value, style: XcType.figure(c, size: 22)),
                        Text(
                          unit,
                          style: XcType.small(c).copyWith(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _LapCard extends StatelessWidget {
  const _LapCard({required this.detail});
  final SessionDetail detail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final laps = detail.laps;
    final run = detail.isRun;
    final speeds = [for (final l in laps) ?l.speed];
    final fastest = speeds.isEmpty ? null : speeds.reduce(math.max);
    Widget cell(String s, {bool head = false, Color? color, int flex = 2}) =>
        Expanded(
          flex: flex,
          child: Text(
            s,
            textAlign: TextAlign.right,
            style: head
                ? XcType.label(c)
                : XcType.number(c, color: color).copyWith(fontSize: 13.5),
          ),
        );
    return XcCard(
      title: 'Runden',
      icon: Icons.flag_outlined,
      figure: '${laps.length}',
      figureUnit: 'Runden',
      source: 'Runden der Uhr (automatisch je km oder per Taste).',
      child: Column(
        children: [
          Row(
            children: [
              cell('#', head: true, flex: 1),
              cell('ZEIT', head: true),
              cell('KM', head: true),
              cell(run ? 'PACE' : 'KM/H', head: true),
              cell('Ø PULS', head: true),
              if (laps.any((l) => l.power != null)) cell('Ø W', head: true),
              cell('HM ↑', head: true),
            ],
          ),
          const SizedBox(height: 4),
          for (final l in laps)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 5),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.line)),
              ),
              child: Row(
                children: [
                  cell('${l.index}', flex: 1),
                  cell(_mmss(l.minutes)),
                  cell(l.km == null ? '–' : deNumber(l.km!, 2)),
                  cell(
                    l.speed == null
                        ? '–'
                        : run
                        ? _pace(l.speed!)
                        : deNumber(l.speed!, 1),
                    color: l.speed != null && l.speed == fastest ? c.ok : null,
                  ),
                  cell(
                    l.hr == null ? '–' : '${l.hr!.round()}',
                    color: l.hr != null && detail.maxHr != null
                        ? c.zones[heartRateZoneOf(l.hr!, detail.maxHr!)]
                        : null,
                  ),
                  if (laps.any((l) => l.power != null))
                    cell(l.power == null ? '–' : '${l.power!.round()}'),
                  cell(l.ascent == null ? '–' : '${l.ascent!.round()}'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LactateCard extends StatelessWidget {
  const _LactateCard({
    required this.detail,
    required this.store,
    required this.athlete,
    required this.onChanged,
  });
  final SessionDetail detail;
  final CoachStore store;
  final String athlete;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final l = detail.lactate;
    final band = detail.plan?.mainTarget?.band;
    String range() =>
        band == null || (band.lactateLow == null && band.lactateHigh == null)
        ? ''
        : band.lactateLow == null
        ? '≤ ${deNumber(band.lactateHigh!, 1)}'
        : band.lactateHigh == null
        ? '≥ ${deNumber(band.lactateLow!, 1)}'
        : '${deNumber(band.lactateLow!, 1)}–${deNumber(band.lactateHigh!, 1)}';
    return XcCard(
      title: 'Laktat',
      icon: Icons.water_drop_outlined,
      figure: l.isEmpty
          ? null
          : deNumber(l.map((x) => x.value).reduce(math.max), 1),
      figureUnit: l.isEmpty ? null : 'mmol/L max',
      source:
          'Proben mit Puls (und Watt) zum Zeitpunkt der Messung. Ab vier Proben '
          'über verschiedene Intensitäten in einer Sportart rechnet der Coach deine '
          'Puls- und Laktatbereiche für diese Sportart selbst um.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (range().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.s),
              child: Text(
                'Ziel laut Plan: ${range()} mmol/L',
                style: XcType.small(c).copyWith(color: c.ink),
              ),
            ),
          if (l.isEmpty)
            Text('Keine Probe zu dieser Einheit.', style: XcType.small(c))
          else
            for (final m in l)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: c.lactate,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 58,
                      child: Text(
                        m.minute < 0 ? 'davor' : _clock(m.minute),
                        style: XcType.small(c),
                      ),
                    ),
                    Text(
                      '${m.raw.replaceAll('.', ',')} mmol/L',
                      style: XcType.number(c, color: c.lactate),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        [
                          m.occasion,
                          if (m.hr != null) '${m.hr!.round()} bpm',
                          if (m.power != null) '${m.power!.round()} W',
                        ].where((x) => x.isNotEmpty).join(' · '),
                        style: XcType.small(c),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          if (detail.lactateReaction case final r?)
            Padding(
              padding: const EdgeInsets.only(top: Gap.s),
              child: Text(r, style: XcType.small(c).copyWith(color: c.ink)),
            ),
          const SizedBox(height: Gap.s),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: () async {
                if (await addLactateSample(
                  context,
                  store: store,
                  athlete: athlete,
                  detail: detail,
                )) {
                  onChanged();
                }
              },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Laktatprobe erfassen'),
            ),
          ),
        ],
      ),
    );
  }
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Minute of a sample in the session from «30» (minute) or «10:45» / «10.45»
/// (clock time on the day of [start]); null if unreadable.
double? sampleMinute(String text, DateTime start) {
  final t = text.trim();
  final clock = RegExp(r'^(\d{1,2})[:.](\d{2})$').firstMatch(t);
  if (clock != null) {
    final h = int.parse(clock[1]!), m = int.parse(clock[2]!);
    if (h > 23 || m > 59) return null;
    var at = DateTime(start.year, start.month, start.day, h, m);
    // Sessions across midnight: a clock time before the start is next day.
    if (at.isBefore(start.subtract(const Duration(minutes: 30)))) {
      at = at.add(const Duration(days: 1));
    }
    return at.difference(start).inSeconds / 60;
  }
  final n = int.tryParse(t);
  return n == null ? null : n.toDouble();
}

/// Dialog: one lactate sample of this session. Heart rate and power at the
/// moment are taken from the recording and stay editable.
Future<bool> addLactateSample(
  BuildContext context, {
  required CoachStore store,
  required String athlete,
  required SessionDetail detail,
}) async {
  final s = detail.session;
  final total = detail.totalMinutes;
  final value = TextEditingController();
  final minute = TextEditingController(
    text: '${math.max(1, (total * .6).round())}',
  );
  final hr = TextEditingController(), watt = TextEditingController();
  var occasion = 'Belastung';
  String? error;
  void fill() {
    final m = sampleMinute(minute.text, s.startedAtLocal);
    if (m == null) return;
    // Mean over the minute before the sample: the value the athlete saw.
    double? before(double? Function(SessionPoint) f) {
      final v = [
        for (final p in detail.points)
          if (p.minute > m - 1 && p.minute <= m)
            if (f(p) case final x? when x > 0) x,
      ];
      return v.isEmpty
          ? detail.valueAt(m, f)
          : v.reduce((a, b) => a + b) / v.length;
    }

    final h = before((p) => p.hr), w = before((p) => p.power);
    hr.text = h == null ? '' : '${h.round()}';
    watt.text = w == null ? '' : '${w.round()}';
  }

  fill();
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        // With the keyboard open the fields must still scroll into view.
        scrollable: true,
        title: const Text('Laktatprobe'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: value,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Anzeige Lactate Scout',
                  suffixText: 'mmol/L',
                  helperText: 'z. B. 2,4 · <0,5 · HI',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: minute,
                keyboardType: TextInputType.datetime,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9:.]')),
                ],
                onChanged: (_) => setState(fill),
                decoration: InputDecoration(
                  labelText: 'Minute in der Einheit oder Uhrzeit',
                  helperText:
                      'z. B. 30 oder ${_hhmm(s.startedAtLocal.add(Duration(minutes: math.max(1, (total * .3).round()))))} · '
                      'Start ${_hhmm(s.startedAtLocal)}, Dauer ${_clock(total)} h',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: occasion,
                decoration: const InputDecoration(labelText: 'Zeitpunkt'),
                items: const [
                  DropdownMenuItem(
                    value: 'Belastung',
                    child: Text('In der Belastung'),
                  ),
                  DropdownMenuItem(
                    value: 'Intervallende',
                    child: Text('Am Intervallende'),
                  ),
                  DropdownMenuItem(value: 'Pause', child: Text('In der Pause')),
                  DropdownMenuItem(
                    value: 'Nachher',
                    child: Text('Nach der Einheit'),
                  ),
                ],
                onChanged: (v) => setState(() => occasion = v!),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: hr,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Puls',
                        suffixText: 'bpm',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: watt,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Leistung',
                        suffixText: 'W',
                      ),
                    ),
                  ),
                ],
              ),
              if (error != null) ...[
                const SizedBox(height: 10),
                Text(error!, style: const TextStyle(color: Colors.red)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = sampleMinute(minute.text, s.startedAtLocal);
              if (parsed == null || parsed > total + 60) {
                setState(
                  () => error =
                      'Minute (z. B. 30) oder Uhrzeit (z. B. 10:45) angeben.',
                );
                return;
              }
              final m = parsed.round();
              try {
                ScoutSamples(store, athlete).save(
                  raw: value.text,
                  sampledAt: s.startedAtLocal.add(Duration(minutes: m)),
                  timing: 'known',
                  occasion: occasion,
                  context: {
                    'sessionId': s.id,
                    'sport': lactateSportOf(s.modality),
                    'modality': s.modality.key,
                    'minute': m,
                    'heartRate': int.tryParse(hr.text),
                    'powerW': int.tryParse(watt.text),
                  },
                );
                Navigator.pop(context, true);
              } on FormatException catch (e) {
                setState(() => error = e.message);
              } on ArgumentError catch (e) {
                setState(() => error = '${e.message}');
              }
            },
            child: const Text('Speichern'),
          ),
        ],
      ),
    ),
  );
  return saved == true;
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.detail});
  final SessionDetail detail;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final plan = detail.plan?.planned;
    final band = detail.plan?.mainTarget?.band;
    ({double below, double inside, double above})? inBand;
    if (band?.hrLow != null && band?.hrHigh != null) {
      final hr = [
        for (final p in detail.points)
          if ((p.hr ?? 0) > 30) p,
      ];
      var below = 0.0, inside = 0.0, above = 0.0;
      for (var i = 0; i < hr.length - 1; i++) {
        final dt = math.min(10.0, (hr[i + 1].minute - hr[i].minute) * 60);
        final v = hr[i].hr!;
        if (v < band!.hrLow!) {
          below += dt;
        } else if (v > band.hrHigh!) {
          above += dt;
        } else {
          inside += dt;
        }
      }
      if (below + inside + above > 60) {
        inBand = (below: below, inside: inside, above: above);
      }
    }
    final done = detail.session.movingTimeSeconds ~/ 60;
    return XcCard(
      title: 'Plan und Durchführung',
      icon: Icons.fact_check_outlined,
      child: plan == null || plan.isRest
          ? Text(
              plan == null
                  ? 'Für diesen Tag war nichts geplant.'
                  : 'Geplant war ein Ruhetag.',
              style: XcType.small(c),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(sportIcon(plan.modality), size: 18, color: c.muted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        plan.title,
                        style: XcType.number(c),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Gap.s),
                _compare(c, 'Dauer', plan.minutes.toDouble(), done.toDouble()),
                if (inBand != null) ...[
                  const SizedBox(height: Gap.s),
                  Text(
                    'Puls im Zielbereich ${band!.hrLow}–${band.hrHigh} bpm',
                    style: XcType.label(c),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      height: 18,
                      child: Row(
                        children: [
                          for (final (v, color) in [
                            (inBand.below, c.zones[0]),
                            (inBand.inside, c.ok),
                            (inBand.above, c.alert),
                          ])
                            if (v > 0)
                              Expanded(
                                flex: math.max(1, v.round()),
                                child: ColoredBox(color: color),
                              ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'darunter ${formatMinutes((inBand.below / 60).round())} · '
                    'im Bereich ${formatMinutes((inBand.inside / 60).round())} · '
                    'darüber ${formatMinutes((inBand.above / 60).round())}',
                    style: XcType.small(c),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _compare(XcColors c, String label, double plan, double done) {
    final ratio = plan <= 0 ? 0.0 : done / plan;
    final color = ratio >= .9 && ratio <= 1.15
        ? c.ok
        : ratio < .75
        ? c.alert
        : c.warn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Gap.s,
          children: [
            Text(label.toUpperCase(), style: XcType.label(c)),
            Text(
              '${formatMinutes(done.round())} von ${formatMinutes(plan.round())}',
              style: XcType.number(c, color: color),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Stack(
          children: [
            Container(
              height: 10,
              decoration: BoxDecoration(
                color: c.surfaceMuted,
                borderRadius: BorderRadius.circular(5),
              ),
            ),
            FractionallySizedBox(
              widthFactor: math.min(1, ratio),
              child: Container(
                height: 10,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
