/// HR and power streams from an original Garmin activity file (as Garmin
/// Connect hands it out: a ZIP with one FIT file, or the FIT file itself).
///
/// The shape is the one of Strava streams (`time` in seconds from the first
/// record, `heartrate`, `watts`), so [buildNormalizedStreamFeatures] turns
/// both into the same HR histogram.
library;

import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import 'package:fit_sdk/fit_sdk.dart';

/// Null when the file has no records with heart rate.
Map<String, List<num>>? fitActivityStreams(Uint8List bytes) {
  final fit = fitFromDownload(bytes);
  if (fit == null) return null;
  final records = <RecordMesg>[];
  try {
    final decoder = Decode()
      ..onMesg = (message) {
        if (message.num == MesgNum.record) {
          records.add(RecordMesg.fromMesg(message));
        }
      };
    decoder.read(fit);
  } on Object {
    return null;
  }
  DateTime? first;
  final time = <num>[], heartRate = <num>[], watts = <num>[];
  var withHeartRate = 0, withPower = 0;
  final timed = [
    for (final r in records)
      if (r.getTimestamp() case final t?) (t, r),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  for (final (t, r) in timed) {
    first ??= t;
    final hr = r.getHeartRate() ?? 0;
    final w = r.getPower() ?? 0;
    // 30–240 bpm: outside is a sensor artefact (FIT 255 = invalid).
    final validHr = hr >= 30 && hr <= 240 ? hr : 0;
    if (validHr > 0) withHeartRate++;
    if (w > 0 && w < 3000) withPower++;
    time.add(t.difference(first).inMilliseconds / 1000);
    heartRate.add(validHr);
    watts.add(w > 0 && w < 3000 ? w : 0);
  }
  if (withHeartRate < 2) return null;
  return {
    'time': time,
    'heartrate': heartRate,
    if (withPower > 0) 'watts': watts,
  };
}

/// The FIT bytes of a download: the first `.fit` entry of a ZIP (stored or
/// deflated), or the bytes themselves when they are a FIT file.
Uint8List? fitFromDownload(Uint8List bytes) {
  if (_isFit(bytes)) return bytes;
  if (bytes.length < 22 || bytes[0] != 0x50 || bytes[1] != 0x4b) return null;
  final data = ByteData.sublistView(bytes);
  // End of central directory: the last 0x06054b50 within 64 KiB + 22.
  var eocd = -1;
  for (var i = bytes.length - 22; i >= 0 && i >= bytes.length - 65557; i--) {
    if (data.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) return null;
  final entries = data.getUint16(eocd + 10, Endian.little);
  var p = data.getUint32(eocd + 16, Endian.little);
  for (var e = 0; e < entries; e++) {
    if (p + 46 > bytes.length ||
        data.getUint32(p, Endian.little) != 0x02014b50) {
      return null;
    }
    final method = data.getUint16(p + 10, Endian.little);
    final compressed = data.getUint32(p + 20, Endian.little);
    final nameLength = data.getUint16(p + 28, Endian.little);
    final extra = data.getUint16(p + 30, Endian.little);
    final comment = data.getUint16(p + 32, Endian.little);
    final local = data.getUint32(p + 42, Endian.little);
    final name = String.fromCharCodes(bytes.sublist(p + 46, p + 46 + nameLength));
    p += 46 + nameLength + extra + comment;
    if (!name.toLowerCase().endsWith('.fit')) continue;
    if (local + 30 > bytes.length) return null;
    final start =
        local +
        30 +
        data.getUint16(local + 26, Endian.little) +
        data.getUint16(local + 28, Endian.little);
    if (start + compressed > bytes.length) return null;
    final body = bytes.sublist(start, start + compressed);
    try {
      final out = switch (method) {
        0 => body,
        8 => Uint8List.fromList(ZLibDecoder(raw: true).convert(body)),
        _ => null,
      };
      return out != null && _isFit(out) ? out : null;
    } on Object {
      return null;
    }
  }
  return null;
}

bool _isFit(Uint8List b) =>
    b.length >= 12 && b[8] == 0x2e && b[9] == 0x46 && b[10] == 0x49 && b[11] == 0x54;
