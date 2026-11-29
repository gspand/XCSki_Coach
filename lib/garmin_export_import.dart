/// Imports Garmin's account data export ("Export your data").
///
/// The export is a ZIP with the folder `DI_CONNECT`. Daily summaries, sleep,
/// health status and VO2max are JSON lists per period; activities are the
/// originally uploaded FIT files inside nested ZIP archives. Health values go
/// into the same day series as the direct pull, so the dashboard and the
/// coach read them without a second code path. Existing values of a day are
/// never overwritten, and every activity passes the regular FIT import with
/// its duplicate detection.
///
/// Field names are read tolerantly because Garmin has used several spellings
/// across export versions; the mapping still needs confirmation against a
/// real export of this account.
library;

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xc_coach/external_data/normalization/external_data.dart';
import 'package:xc_coach/external_data/garmin_fit/garmin_fit_decoder.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';

const garminExportPage =
    'https://www.garmin.com/de-DE/account/datamanagement/exportdata/';

class GarminExportReport {
  final days = <String>{};
  int records = 0;
  int activities = 0;
  int skippedFiles = 0;
  final problems = <String>[];

  String get summary {
    final sorted = days.toList()..sort();
    return [
      '$activities Aktivitäten und $records Tageswerte übernommen',
      if (sorted.isNotEmpty)
        'Gesundheitsdaten ${sorted.first} bis ${sorted.last} (${sorted.length} Tage)',
      if (skippedFiles > 0) '$skippedFiles Dateien ohne Training übersprungen',
    ].join(' · ');
  }
}

Future<GarminExportReport> importGarminExport(
  CoachStore store,
  String athlete,
  String zipPath, {
  void Function(String)? progress,
  bool Function()? cancelled,
  GarminFitDecoder decoder = const GarminFitDecoder(),
}) async {
  final report = GarminExportReport();
  final stream = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(stream);
    if (!archive.files.any((f) => f.name.contains('DI_CONNECT')) &&
        !archive.files.any((f) => f.name.toLowerCase().endsWith('.fit'))) {
      throw const FormatException(
        'Die Datei ist kein Garmin-Datenexport (Ordner DI_CONNECT fehlt).',
      );
    }
    final garmin = GarminArchive(store, athlete);
    for (final file in archive.files.where((f) => f.isFile)) {
      if (cancelled?.call() == true) break;
      final name = file.name;
      final lower = name.toLowerCase();
      if (lower.endsWith('.json')) {
        progress?.call('Gesundheitsdaten · ${name.split('/').last}');
        await Future<void>.delayed(Duration.zero);
        _health(garmin, name, file.readBytes(), report);
      } else if (lower.endsWith('.zip') && lower.contains('upload')) {
        final inner = ZipDecoder().decodeBytes(file.readBytes() ?? const []);
        for (final fit in inner.files.where(
          (f) => f.isFile && f.name.toLowerCase().endsWith('.fit'),
        )) {
          if (cancelled?.call() == true) break;
          await _activity(store, athlete, fit, decoder, report, progress);
        }
      } else if (lower.endsWith('.fit')) {
        await _activity(store, athlete, file, decoder, report, progress);
      }
      file.closeSync();
    }
  } finally {
    await stream.close();
  }
  store.today.invalidate(athlete);
  return report;
}

Future<void> _activity(
  CoachStore store,
  String athlete,
  ArchiveFile file,
  GarminFitDecoder decoder,
  GarminExportReport report,
  void Function(String)? progress,
) async {
  final bytes = file.readBytes();
  if (bytes == null || bytes.isEmpty) return;
  try {
    final fit = decoder.decode(
      bytes,
      fileName: file.name.split('/').last,
      fileOrigin: FitFileOrigin.garminConnect,
      trainingActivity: true,
    );
    store.importFit(athlete, fit);
    report.activities++;
    if (report.activities % 25 == 0) {
      progress?.call('${report.activities} Aktivitäten übernommen …');
      await Future<void>.delayed(Duration.zero);
    }
  } on GarminFitDecodeException {
    // Monitoring, settings and course files are no training sessions.
    report.skippedFiles++;
  } on StateError catch (e) {
    report.problems.add('${file.name.split('/').last}: ${e.message}');
  }
}

void _health(
  GarminArchive garmin,
  String name,
  List<int>? bytes,
  GarminExportReport report,
) {
  if (bytes == null) return;
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
  } on FormatException {
    report.skippedFiles++;
    return;
  }
  final rows = _rows(decoded);
  final file = name.split('/').last;
  void save(String? day, String series, Object? value) {
    if (day == null || value == null || !_isDay(day)) return;
    if (value is Map && value.keys.every((k) => k == 'calendarDate')) return;
    if (garmin.read(day, series) != null) return;
    garmin.save(day, series, value);
    report.records++;
    report.days.add(day);
  }

  garmin.store.db.transaction(() {
    for (final row in rows) {
      final day = _day(row);
      if (file.startsWith('UDSFile') || file.contains('UDSFile')) {
        save(day, 'summary', _summary(row));
      } else if (file.contains('sleepData')) {
        save(day, 'sleep', _sleep(row));
      } else if (file.contains('healthStatusData')) {
        final metrics = _metrics(row);
        if (metrics['HRV'] case final hrv?) {
          save(day, 'hrv', {
            'hrvSummary': {'calendarDate': day, 'lastNightAvg': hrv},
          });
        }
      } else if (file.contains('MaxMetData')) {
        final vo2 = _num(row['vo2MaxPreciseValue'] ?? row['vo2MaxValue']);
        if (vo2 != null) {
          save(day, 'vo2', [
            {
              'generic': {'vo2MaxPreciseValue': vo2},
            },
          ]);
        }
      } else if (file.contains('BioMetrics') || file.contains('weight')) {
        final weight = _num(row['weight']);
        if (weight != null && weight > 0) {
          save(day, 'weight', {
            'dateWeightList': [
              {'weight': weight > 1000 ? weight : weight * 1000},
            ],
          });
        }
      }
    }
  });
}

List<Map<String, dynamic>> _rows(Object? decoded) {
  if (decoded is List) {
    return [
      for (final e in decoded)
        if (e is Map<String, dynamic>) e,
    ];
  }
  if (decoded is Map<String, dynamic>) {
    for (final v in decoded.values) {
      if (v is List && v.isNotEmpty && v.first is Map) return _rows(v);
    }
    return [decoded];
  }
  return const [];
}

bool _isDay(String day) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day);

String? _day(Map<String, dynamic> row) {
  for (final value in [
    row['calendarDate'],
    row['date'],
    if (row['metaData'] is Map) (row['metaData'] as Map)['calendarDate'],
  ]) {
    if (value is String && value.length >= 10) return value.substring(0, 10);
  }
  return null;
}

num? _num(Object? v) => v is num && v.isFinite ? v : null;

Map<String, dynamic> _clean(Map<String, dynamic> m) => {
  for (final e in m.entries)
    if (e.value != null) e.key: e.value,
};

Map<String, dynamic> _summary(Map<String, dynamic> u) {
  num? stat(String key, String type, String field) {
    final group = u[key];
    final list = group is Map
        ? (group['aggregatorList'] ?? group['bodyBatteryStatList'])
        : null;
    if (list is! List) return null;
    for (final e in list) {
      if (e is Map && (e['type'] == type || e['bodyBatteryStatType'] == type)) {
        return _num(e[field]);
      }
    }
    return null;
  }

  final floorsMetres = _num(u['floorsAscendedInMeters']);
  return _clean({
    'calendarDate': _day(u),
    'totalSteps': _num(u['totalSteps']),
    'restingHeartRate': _num(
      u['restingHeartRate'] ?? u['currentDayRestingHeartRate'],
    ),
    'minHeartRate': _num(u['minHeartRate']),
    'maxHeartRate': _num(u['maxHeartRate']),
    'activeKilocalories': _num(u['activeKilocalories']),
    'moderateIntensityMinutes': _num(u['moderateIntensityMinutes']),
    'vigorousIntensityMinutes': _num(u['vigorousIntensityMinutes']),
    'floorsAscended':
        _num(u['floorsAscended']) ??
        (floorsMetres == null ? null : (floorsMetres / 3).round()),
    'averageStressLevel':
        stat('allDayStress', 'TOTAL', 'averageStressLevel') ??
        _num(u['averageStressLevel']),
    'bodyBatteryMostRecentValue':
        stat('bodyBattery', 'MOSTRECENT', 'statsValue') ??
        stat('bodyBattery', 'ENDOFDAY', 'statsValue') ??
        _num(u['bodyBatteryMostRecentValue']),
    'bodyBatteryChargedValue': _num(
      u['bodyBatteryChargedValue'] ??
          (u['bodyBattery'] is Map
              ? (u['bodyBattery'] as Map)['chargedValue']
              : null),
    ),
    'avgWakingRespirationValue': _num(
      u['avgWakingRespirationValue'] ??
          (u['respiration'] is Map
              ? (u['respiration'] as Map)['avgWakingRespirationValue']
              : null),
    ),
    'averageSpo2': _num(
      u['averageSpo2'] ??
          (u['spo2'] is Map ? (u['spo2'] as Map)['averageValue'] : null),
    ),
    'source': 'garminExport',
  });
}

Map<String, dynamic> _sleep(Map<String, dynamic> s) {
  final parts = [
    s['deepSleepSeconds'],
    s['lightSleepSeconds'],
    s['remSleepSeconds'],
  ].map(_num).whereType<num>().toList();
  final scores = s['sleepScores'];
  final overall = scores is Map
      ? (scores['overallScore'] ??
            (scores['overall'] is Map
                ? (scores['overall'] as Map)['value']
                : null))
      : null;
  return _clean({
    'calendarDate': _day(s),
    'sleepTimeSeconds':
        _num(s['sleepTimeSeconds']) ??
        (parts.isEmpty ? null : parts.reduce((a, b) => a + b)),
    'deepSleepSeconds': _num(s['deepSleepSeconds']),
    'remSleepSeconds': _num(s['remSleepSeconds']),
    if (_num(overall) case final v?)
      'sleepScores': {
        'overall': {'value': v},
      },
    'averageRespirationValue': _num(
      s['averageRespirationValue'] ?? s['averageRespiration'],
    ),
    'source': 'garminExport',
  });
}

Map<String, num> _metrics(Map<String, dynamic> row) {
  final list = row['metrics'];
  return {
    if (list is List)
      for (final m in list)
        if (m is Map && m['type'] is String && _num(m['value']) != null)
          m['type'] as String: _num(m['value'])!,
  };
}
