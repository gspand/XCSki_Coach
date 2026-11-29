import 'dart:io' show ZLibEncoder;
import 'dart:typed_data';

import 'package:fit_sdk/fit_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/external_data/garmin_fit/fit_streams.dart';

DateTime _at(int s) => DateTime.utc(2026, 11, 20, 9).add(Duration(seconds: s));

Uint8List _fit() {
  final e = Encode()..open();
  void write(Mesg m) {
    e.writeMesgDefinition(MesgDefinition.fromMesg(m));
    e.writeMesg(m);
  }

  write(
    FileIdMesg()
      ..setFieldValue(FileIdMesg.fieldType, 4)
      ..setFieldValue(FileIdMesg.fieldManufacturer, Manufacturer.garmin)
      ..setFieldValue(FileIdMesg.fieldProduct, 1)
      ..setFieldValue(FileIdMesg.fieldTimeCreated, _fitTime(0)),
  );
  // 10 min at 130 bpm, 10 min at 185 bpm, one second each.
  for (var s = 0; s < 1200; s++) {
    write(
      RecordMesg()
        ..setFieldValue(RecordMesg.fieldTimestamp, _fitTime(s))
        ..setFieldValue(RecordMesg.fieldHeartRate, s < 600 ? 130 : 185)
        ..setFieldValue(RecordMesg.fieldPower, 200),
    );
  }
  return e.close();
}

int _fitTime(int s) =>
    (_at(s).millisecondsSinceEpoch ~/ 1000) - 631065600; // FIT epoch 1989-12-31

/// A one-entry ZIP (deflated), as Garmin Connect's download returns it.
Uint8List _zip(Uint8List fit, String name) {
  final body = Uint8List.fromList(ZLibEncoder(raw: true).convert(fit));
  final n = name.codeUnits;
  final b = BytesBuilder();
  void u16(int v) => b.add([v & 255, v >> 8 & 255]);
  void u32(int v) => b.add([v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255]);
  u32(0x04034b50); u16(20); u16(0); u16(8); u16(0); u16(0); u32(0);
  u32(body.length); u32(fit.length); u16(n.length); u16(0); b.add(n); b.add(body);
  final central = b.length;
  u32(0x02014b50); u16(20); u16(20); u16(0); u16(8); u16(0); u16(0); u32(0);
  u32(body.length); u32(fit.length); u16(n.length); u16(0); u16(0); u16(0);
  u16(0); u32(0); u32(0); b.add(n);
  final size = b.length - central;
  u32(0x06054b50); u16(0); u16(0); u16(1); u16(1); u32(size); u32(central); u16(0);
  return b.toBytes();
}

void main() {
  test('FIT in a Garmin ZIP gives HR streams and the same histogram', () {
    final streams = fitActivityStreams(_zip(_fit(), '123_ACTIVITY.fit'))!;
    expect(streams['time']!.length, 1200);
    expect(streams['watts'], isNotNull);
    final features = buildNormalizedStreamFeatures(streams, movingTimeSeconds: 1200);
    final zones = heartRateZonesFromStreamFeatures(features, maxHeartRateBpm: 196);
    expect(zones['z5']! ~/ 60, 9); // 185 bpm = 94 % HFmax
    expect(zones['z1']! ~/ 60, 10);
  });

  test('a plain FIT file works too, other bytes do not', () {
    expect(fitActivityStreams(_fit()), isNotNull);
    expect(fitActivityStreams(Uint8List.fromList(List.filled(40, 7))), isNull);
  });
}
