import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fit_sdk/fit_sdk.dart' hide File;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_connect_screen.dart';
import 'package:xc_ski_coach/garmin_export_import.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/health_trend.dart';

const _fitEpochSeconds = 631065600;

Uint8List _skiFit() {
  int second(int offset) =>
      DateTime.utc(2025, 1, 12, 9).millisecondsSinceEpoch ~/ 1000 +
      offset -
      _fitEpochSeconds;
  void write(Encode e, Mesg m) {
    e.writeMesgDefinition(MesgDefinition.fromMesg(m));
    e.writeMesg(m);
  }

  final encoder = Encode()..open();
  write(
    encoder,
    FileIdMesg()
      ..setFieldValue(FileIdMesg.fieldType, 4)
      ..setFieldValue(FileIdMesg.fieldManufacturer, Manufacturer.garmin)
      ..setFieldValue(FileIdMesg.fieldProduct, 123)
      ..setFieldValue(FileIdMesg.fieldTimeCreated, second(0)),
  );
  for (final (t, hr) in [(0, 132), (1800, 148), (3600, 151)]) {
    write(
      encoder,
      RecordMesg()
        ..setFieldValue(RecordMesg.fieldTimestamp, second(t))
        ..setFieldValue(RecordMesg.fieldEnhancedSpeed, 4.2)
        ..setFieldValue(RecordMesg.fieldHeartRate, hr),
    );
  }
  write(
    encoder,
    SessionMesg()
      ..setFieldValue(SessionMesg.fieldMessageIndex, 0)
      ..setFieldValue(SessionMesg.fieldStartTime, second(0))
      ..setFieldValue(SessionMesg.fieldTimestamp, second(3600))
      ..setFieldValue(SessionMesg.fieldSport, Sport.crossCountrySkiing),
  );
  return encoder.close();
}

ArchiveFile _json(String name, Object value) {
  final bytes = utf8.encode(jsonEncode(value));
  return ArchiveFile(name, bytes.length, bytes);
}

String _export(Directory dir) {
  final uploads = Archive()
    ..addFile(ArchiveFile('ski.fit', _skiFit().length, _skiFit()))
    ..addFile(ArchiveFile('notes.txt', 2, utf8.encode('hi')));
  final uploadsZip = ZipEncoder().encodeBytes(uploads);
  const base = 'DI_CONNECT';
  final archive = Archive()
    ..addFile(
      _json('$base/DI-Connect-Aggregator/UDSFile_2025-01-01_2025-04-10.json', [
        {
          'calendarDate': '2025-01-12',
          'totalSteps': 11234,
          'restingHeartRate': 42,
          'activeKilocalories': 905,
          'moderateIntensityMinutes': 20,
          'vigorousIntensityMinutes': 35,
          'allDayStress': {
            'aggregatorList': [
              {'type': 'ASLEEP', 'averageStressLevel': 12},
              {'type': 'TOTAL', 'averageStressLevel': 24},
            ],
          },
          'bodyBattery': {
            'chargedValue': 61,
            'bodyBatteryStatList': [
              {'bodyBatteryStatType': 'HIGHEST', 'statsValue': 91},
              {'bodyBatteryStatType': 'MOSTRECENT', 'statsValue': 38},
            ],
          },
        },
      ]),
    )
    ..addFile(
      _json(
        '$base/DI-Connect-Wellness/2025-01-01_2025-04-10_1_sleepData.json',
        [
          {
            'calendarDate': '2025-01-12',
            'deepSleepSeconds': 5400,
            'lightSleepSeconds': 16200,
            'remSleepSeconds': 6300,
            'awakeSleepSeconds': 900,
            'averageRespiration': 13.5,
            'sleepScores': {'overallScore': 86},
          },
        ],
      ),
    )
    ..addFile(
      _json('$base/DI-Connect-Wellness/1_healthStatusData.json', [
        {
          'calendarDate': '2025-01-12',
          'metrics': [
            {'type': 'HRV', 'value': 71.0},
            {'type': 'SPO2', 'value': 96.0},
          ],
        },
      ]),
    )
    ..addFile(
      _json('$base/DI-Connect-Metrics/MetricsMaxMetData_20250101.json', [
        {'calendarDate': '2025-01-12', 'vo2MaxValue': 61.0},
      ]),
    )
    ..addFile(
      ArchiveFile(
        '$base/DI-Connect-Uploaded-Files/UploadedFiles_0-_Part1.zip',
        uploadsZip.length,
        uploadsZip,
      ),
    );
  final path = '${dir.path}/garmin-export.zip';
  File(path).writeAsBytesSync(ZipEncoder().encodeBytes(archive));
  return path;
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('garmin-export'));
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'a Garmin account export fills health history and training book',
    () async {
      final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
      addTearDown(store.db.dispose);
      final path = _export(dir);

      final report = await importGarminExport(store, 'own-athlete', path);
      expect(report.activities, 1);
      expect(report.days, {'2025-01-12'});

      final garmin = GarminArchive(store, 'own-athlete');
      const day = CalendarDay(2025, 1, 12);
      double? value(HealthMeasure m) => m.series(garmin, day, days: 1).single;
      expect(value(HealthMeasure.steps), 11234);
      expect(value(HealthMeasure.pulse), 42);
      expect(value(HealthMeasure.stress), 24);
      expect(value(HealthMeasure.battery), 38);
      expect(value(HealthMeasure.batteryCharged), 61);
      expect(value(HealthMeasure.intensity), 90);
      expect(value(HealthMeasure.sleep), 27900);
      expect(value(HealthMeasure.sleepScore), 86);
      expect(value(HealthMeasure.respiration), 13.5);
      expect(value(HealthMeasure.hrv), 71);
      expect(value(HealthMeasure.vo2), 61);
      final sessions = store.storage.loadNormalizedSessions('own-athlete');
      expect(sessions, hasLength(1));
      expect(sessions.single.movingTimeSeconds, 3600);

      final again = await importGarminExport(store, 'own-athlete', path);
      expect(again.records, 0);
      expect(store.storage.loadNormalizedSessions('own-athlete'), hasLength(1));
      expect(GarminArchive(store, 'karina-puercher').dates(), isEmpty);
    },
  );

  test('a file without DI_CONNECT is rejected', () async {
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    final path = '${dir.path}/other.zip';
    final other = Archive()..addFile(_json('readme.json', {'a': 1}));
    File(path).writeAsBytesSync(ZipEncoder().encodeBytes(other));
    expect(
      () => importGarminExport(store, 'own-athlete', path),
      throwsA(isA<FormatException>()),
    );
  });

  testWidgets('the Garmin screen offers the full-history export import', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: GarminConnectScreen(
          archive: GarminArchive(store, 'own-athlete'),
          name: 'Jan',
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Mit Garmin anmelden'), findsOneWidget);
    for (final text in const [
      'Gesamte Garmin-Historie',
      'Export bei Garmin anfordern',
      'Export-ZIP importieren',
    ]) {
      await tester.scrollUntilVisible(find.text(text), 200);
      expect(find.text(text), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
