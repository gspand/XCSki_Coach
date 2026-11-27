import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'garmin_personal.dart';

enum HealthGroup { recovery, activity }

enum HealthFormat { number, duration, decimal }

/// One Garmin measurement. [paths] read stored day series (push projection
/// and direct pull) with a SQL expression over `value`. [push] reads raw
/// Garmin push summaries by type; when a day holds several interim
/// summaries, the one covering the longest duration wins.
enum HealthMeasure {
  battery(
    'Body Battery',
    Icons.battery_charging_full_outlined,
    Color(0xff357968),
    '',
    {
      'connectMetrics': r"json_extract(value,'$.battery')",
      'summary': r"json_extract(value,'$.bodyBatteryMostRecentValue')",
      'dailyV2': r"json_extract(value,'$.bodyBattery.latestValue')",
    },
    max: 100,
  ),
  batteryCharged(
    'Body Battery geladen',
    Icons.battery_std_outlined,
    Color(0xff357968),
    '',
    {'summary': r"json_extract(value,'$.bodyBatteryChargedValue')"},
    push: {'dailies': r"json_extract(value,'$.bodyBatteryChargedValue')"},
    max: 100,
  ),
  sleep(
    'Schlaf',
    Icons.bedtime_outlined,
    Color(0xff5b619b),
    '',
    {
      'connectMetrics': r"json_extract(value,'$.sleep')",
      'sleep': r"json_extract(value,'$.sleepTimeSeconds')",
    },
    push: {'sleeps': r"json_extract(value,'$.durationInSeconds')"},
    positive: true,
    format: HealthFormat.duration,
  ),
  sleepScore(
    'Schlafwert',
    Icons.nights_stay_outlined,
    Color(0xff5b619b),
    '',
    {'sleep': r"json_extract(value,'$.sleepScores.overall.value')"},
    push: {'sleeps': r"json_extract(value,'$.overallSleepScore.value')"},
    positive: true,
    max: 100,
  ),
  deepSleep(
    'Tiefschlaf',
    Icons.dark_mode_outlined,
    Color(0xff5b619b),
    '',
    {'sleep': r"json_extract(value,'$.deepSleepSeconds')"},
    push: {'sleeps': r"json_extract(value,'$.deepSleepDurationInSeconds')"},
    format: HealthFormat.duration,
  ),
  remSleep(
    'REM-Schlaf',
    Icons.auto_awesome_outlined,
    Color(0xff5b619b),
    '',
    {'sleep': r"json_extract(value,'$.remSleepSeconds')"},
    push: {'sleeps': r"json_extract(value,'$.remSleepInSeconds')"},
    format: HealthFormat.duration,
  ),
  hrv(
    'HRV nachts',
    Icons.monitor_heart_outlined,
    Color(0xff206c7a),
    ' ms',
    {
      'connectMetrics': r"json_extract(value,'$.hrv')",
      'hrv': r"json_extract(value,'$.hrvSummary.lastNightAvg')",
    },
    push: {'hrv': r"json_extract(value,'$.lastNightAvg')"},
    positive: true,
  ),
  hrvHigh(
    'HRV 5-min-Hoch',
    Icons.trending_up,
    Color(0xff206c7a),
    ' ms',
    {'hrv': r"json_extract(value,'$.hrvSummary.lastNight5MinHigh')"},
    push: {'hrv': r"json_extract(value,'$.lastNight5MinHigh')"},
    positive: true,
  ),
  pulse(
    'Ruhepuls',
    Icons.favorite_border,
    Color(0xffa35c48),
    ' bpm',
    {
      'connectMetrics': r"json_extract(value,'$.pulse')",
      'summary': r"json_extract(value,'$.restingHeartRate')",
      'dailyV2': r"json_extract(value,'$.heartRate.restingValue')",
    },
    push: {
      'dailies': r"json_extract(value,'$.restingHeartRateInBeatsPerMinute')",
    },
    positive: true,
  ),
  respiration(
    'Atemfrequenz',
    Icons.waves_outlined,
    Color(0xff397399),
    ' /min',
    {
      'sleep': r"json_extract(value,'$.averageRespirationValue')",
      'summary': r"json_extract(value,'$.avgWakingRespirationValue')",
    },
    push: {
      'sleeps':
          r"(SELECT AVG(night.value) FROM json_each(app_state.value, '$.timeOffsetSleepRespiration') night)",
    },
    positive: true,
    format: HealthFormat.decimal,
  ),
  oxygen(
    'SpO₂',
    Icons.air_outlined,
    Color(0xff397399),
    ' %',
    {
      'connectMetrics': r"json_extract(value,'$.oxygen')",
      'summary': r"json_extract(value,'$.averageSpo2')",
      'dailyV2': r"json_extract(value,'$.pulseOx.avgValue')",
    },
    push: {
      'sleeps':
          r"(SELECT AVG(night.value) FROM json_each(app_state.value, '$.timeOffsetSleepSpo2') night)",
    },
    max: 100,
    positive: true,
  ),
  stress(
    'Stress',
    Icons.spa_outlined,
    Color(0xff926e2d),
    '',
    {
      'connectMetrics': r"json_extract(value,'$.stress')",
      'summary': r"json_extract(value,'$.averageStressLevel')",
      'dailyV2': r"json_extract(value,'$.stress.avgLevel')",
    },
    push: {'dailies': r"json_extract(value,'$.averageStressLevel')"},
    max: 100,
  ),
  cycle('Zyklustag', Icons.calendar_today_outlined, Color(0xff94546f), '', {
    'cycleConnectMetrics': r"json_extract(value,'$.cycle')",
    'cycle': r"json_extract(value,'$.dayInCycle')",
  }, positive: true),
  steps(
    'Schritte',
    Icons.directions_walk,
    Color(0xff2f6f4f),
    '',
    {'summary': r"json_extract(value,'$.totalSteps')"},
    push: {'dailies': r"json_extract(value,'$.steps')"},
    group: HealthGroup.activity,
  ),
  activeCalories(
    'Aktive Kalorien',
    Icons.local_fire_department_outlined,
    Color(0xffa3542e),
    ' kcal',
    {'summary': r"json_extract(value,'$.activeKilocalories')"},
    push: {'dailies': r"json_extract(value,'$.activeKilocalories')"},
    group: HealthGroup.activity,
  ),
  intensity(
    'Intensitätsminuten',
    Icons.bolt_outlined,
    Color(0xffa3542e),
    ' min',
    {
      'summary':
          r"json_extract(value,'$.moderateIntensityMinutes') + 2 * json_extract(value,'$.vigorousIntensityMinutes')",
    },
    push: {
      'dailies':
          r"(json_extract(value,'$.moderateIntensityDurationInSeconds') + 2 * json_extract(value,'$.vigorousIntensityDurationInSeconds')) / 60.0",
    },
    group: HealthGroup.activity,
  ),
  floors(
    'Stockwerke',
    Icons.stairs_outlined,
    Color(0xff2f6f4f),
    '',
    {'summary': r"json_extract(value,'$.floorsAscended')"},
    push: {'dailies': r"json_extract(value,'$.floorsClimbed')"},
    group: HealthGroup.activity,
  ),
  minPulse(
    'Puls min',
    Icons.south_outlined,
    Color(0xffa35c48),
    ' bpm',
    {'summary': r"json_extract(value,'$.minHeartRate')"},
    push: {'dailies': r"json_extract(value,'$.minHeartRateInBeatsPerMinute')"},
    positive: true,
    group: HealthGroup.activity,
  ),
  maxPulse(
    'Puls max',
    Icons.north_outlined,
    Color(0xffa35c48),
    ' bpm',
    {'summary': r"json_extract(value,'$.maxHeartRate')"},
    push: {'dailies': r"json_extract(value,'$.maxHeartRateInBeatsPerMinute')"},
    positive: true,
    group: HealthGroup.activity,
  ),
  vo2(
    'VO₂max (Garmin)',
    Icons.speed_outlined,
    Color(0xff206c7a),
    '',
    {
      'vo2':
          r"COALESCE(json_extract(value,'$[0].generic.vo2MaxPreciseValue'), json_extract(value,'$[0].generic.vo2MaxValue'))",
    },
    push: {'userMetrics': r"json_extract(value,'$.vo2Max')"},
    positive: true,
    group: HealthGroup.activity,
    format: HealthFormat.decimal,
  ),
  fitnessAge(
    'Fitnessalter',
    Icons.cake_outlined,
    Color(0xff206c7a),
    ' J',
    {
      'fitnessAge':
          r"COALESCE(json_extract(value,'$.fitnessAge'), json_extract(value,'$.achievableFitnessAge'))",
    },
    push: {'userMetrics': r"json_extract(value,'$.fitnessAge')"},
    positive: true,
    group: HealthGroup.activity,
  ),
  weight(
    'Gewicht',
    Icons.monitor_weight_outlined,
    Color(0xff526760),
    ' kg',
    {'weight': r"json_extract(value,'$.dateWeightList[0].weight') / 1000.0"},
    push: {'bodyComps': r"json_extract(value,'$.weightInGrams') / 1000.0"},
    positive: true,
    group: HealthGroup.activity,
    format: HealthFormat.decimal,
  );

  const HealthMeasure(
    this.label,
    this.icon,
    this.color,
    this.unit,
    this.paths, {
    this.push = const {},
    this.positive = false,
    this.max,
    this.group = HealthGroup.recovery,
    this.format = HealthFormat.number,
  });
  final String label, unit;
  final IconData icon;
  final Color color;
  final Map<String, String> paths, push;
  final bool positive;
  final int? max;
  final HealthGroup group;
  final HealthFormat format;

  String show(double? value) {
    if (value == null) return '—';
    switch (format) {
      case HealthFormat.duration:
        final minutes = (value / 60).round();
        return '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min';
      case HealthFormat.decimal:
        return '${value.toStringAsFixed(1).replaceFirst('.', ',')}$unit';
      case HealthFormat.number:
        final whole = value.round().toString();
        final grouped = whole.length > 4
            ? whole.replaceAllMapped(
                RegExp(r'(\d)(?=(\d{3})+$)'),
                (m) => '${m[1]}.',
              )
            : whole;
        return '$grouped$unit';
    }
  }

  /// Totals that grow during the day (steps, calories, ...).
  bool get cumulative => const {
    HealthMeasure.steps,
    HealthMeasure.activeCalories,
    HealthMeasure.intensity,
    HealthMeasure.floors,
  }.contains(this);

  /// Values for the [days] days ending with [end], oldest first.
  List<double?> series(GarminArchive archive, CalendarDay end, {int days = 7}) {
    final values = List<double?>.filled(days, null);
    if (this == cycle && !archive.cycleEnabled) return values;
    final first = end.addDays(1 - days);
    final from = '${archive.prefix}day.${first.key}';
    final until = '${archive.prefix}day.${end.addDays(1).key}';
    final dayAt = archive.prefix.length + 5;
    void accept(String day, Object? number, num? weight, Map<int, num> best) {
      if (number is! num ||
          !number.isFinite ||
          number < 0 ||
          (positive && number == 0) ||
          (max != null && number > max!)) {
        return;
      }
      final index = first.daysUntil(CalendarDay.parse(day));
      if (index < 0 || index >= days) return;
      if (weight == null) {
        values[index] ??= number.toDouble();
      } else if (values[index] == null || weight > (best[index] ?? -1)) {
        values[index] = number.toDouble();
        best[index] = weight;
      }
    }

    for (final source in paths.entries) {
      for (final row in archive.store.db.raw.select(
        'SELECT substr(key, ?, 10) AS day, ${source.value} AS measurement '
        'FROM app_state WHERE key >= ? AND key < ? AND key GLOB ?',
        [dayAt, from, until, '${archive.prefix}day.*.${source.key}'],
      )) {
        accept(row['day'] as String, row['measurement'], null, const {});
      }
    }
    for (final source in push.entries) {
      final best = <int, num>{};
      final measured = <int>{
        for (final (i, v) in values.indexed)
          if (v != null) i,
      };
      for (final row in archive.store.db.raw.select(
        'SELECT substr(key, ?, 10) AS day, ${source.value} AS measurement, '
        "COALESCE(json_extract(value,'\$.durationInSeconds'), 0) AS covered "
        'FROM app_state WHERE key >= ? AND key < ? AND key GLOB ?',
        [
          dayAt,
          from,
          until,
          '${archive.prefix}day.*.connectPush.${source.key}.*',
        ],
      )) {
        final day = row['day'] as String;
        if (measured.contains(first.daysUntil(CalendarDay.parse(day)))) {
          continue;
        }
        accept(day, row['measurement'], row['covered'] as num, best);
      }
    }
    // Day totals of a day still in progress are not a day value yet.
    if (cumulative) {
      final today = first.daysUntil(CalendarDay.ofLocal(DateTime.now()));
      if (today >= 0 && today < days) values[today] = null;
    }
    return values;
  }
}

class HealthTrendTile extends StatelessWidget {
  const HealthTrendTile({
    super.key,
    required this.metric,
    required this.values,
    required this.end,
  });
  final HealthMeasure metric;
  final List<double?> values;
  final CalendarDay end;
  @override
  Widget build(BuildContext context) {
    final measured = values.whereType<double>().toList();
    final count = measured.length;
    final days = values.length;
    final mean = count == 0 ? null : measured.reduce((a, b) => a + b) / count;
    final first = end.addDays(1 - days);
    return Material(
      color: Color.lerp(metric.color, Colors.white, .95),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Color.lerp(metric.color, Colors.white, .77)!),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (c) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(c).height * .8,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                children: [
                  Text(metric.label, style: Theme.of(c).textTheme.titleLarge),
                  Text(
                    count == 0
                        ? 'Kein Messwert in diesem Zeitraum.'
                        : '$count von $days Tagen gemessen · Ø ${metric.show(mean)}',
                  ),
                  for (var i = days - 1; i >= 0; i--)
                    if (values[i] != null || days <= 31)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(first.addDays(i).key),
                        trailing: Text(metric.show(values[i])),
                      ),
                ],
              ),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(metric.icon, color: metric.color, size: 18),
              const SizedBox(height: 8),
              Text(
                metric.label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xff445a56),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                metric.show(values.last),
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.7,
                ),
              ),
              if (days > 7)
                Text(
                  mean == null ? 'kein Wert' : 'Ø ${metric.show(mean)}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xff526760),
                  ),
                ),
              const SizedBox(height: 8),
              Semantics(
                label: '$count von $days Messtagen vorhanden',
                child: SizedBox(
                  height: 25,
                  width: double.infinity,
                  child: CustomPaint(painter: _Sparkline(values, metric.color)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Sparkline extends CustomPainter {
  const _Sparkline(this.values, this.color);
  final List<double?> values;
  final Color color;
  @override
  void paint(Canvas c, Size size) {
    final measured = values.whereType<double>();
    final grid = Paint()
      ..color = color.withValues(alpha: .15)
      ..strokeWidth = 1;
    c.drawLine(
      Offset(0, size.height - 2),
      Offset(size.width, size.height - 2),
      grid,
    );
    if (measured.isEmpty) return;
    final lo = measured.reduce(math.min), hi = measured.reduce(math.max);
    final dense = values.length > 31;
    final line = Paint()
      ..color = color
      ..strokeWidth = dense ? 1.2 : 1.8
      ..strokeCap = StrokeCap.round;
    final last = math.max(1, values.length - 1);
    Offset? previous;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      if (v == null) {
        previous = null;
        continue;
      }
      final dot = Offset(
        2 + (size.width - 4) * i / last,
        hi == lo
            ? size.height / 2
            : 2 + (size.height - 4) * (hi - v) / (hi - lo),
      );
      if (previous != null) c.drawLine(previous, dot, line);
      if (!dense || i == values.length - 1) {
        c.drawCircle(dot, i == values.length - 1 ? 2.7 : 1.8, line);
      }
      previous = dot;
    }
  }

  @override
  bool shouldRepaint(_Sparkline old) =>
      values != old.values || color != old.color;
}
