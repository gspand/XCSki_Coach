/// A GIULIA training as a FIT activity for Garmin Connect.
///
/// Port of GIULIA's own export (`app/lib/export/fit_activity_export.dart`,
/// App 1.5.368) without the route map: the same numbers GIULIA sends to
/// Strava, built from the server package exactly as GIULIA measured it
/// (no XC re-calibration).
///
/// Per second: power (stroke work of that second, J/s), stroke rate as
/// cadence, heart rate when a strap was connected, distance and speed of
/// the flat virtual track. Sport: cross-country skiing, sub sport indoor
/// skiing, so nobody takes it for a GPS track.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fit_sdk/fit_sdk.dart';
import 'package:xc_coach/core/models.dart';
import 'package:xc_coach/metrics/virtual_ski_track.dart';

class GiuliaFitInput {
  const GiuliaFitInput({
    required this.startedAtUtcUs,
    required this.strokes,
    this.heartRates = const [],
    this.strokeClockToUtcUs,
    this.pausedUs = 0,
    this.endedAtUtcUs,
    this.track,
  });

  final int startedAtUtcUs;
  final int? endedAtUtcUs;
  final List<Stroke> strokes;
  final List<HeartRateSample> heartRates;
  final int pausedUs;

  /// Offset from the stroke clock to UTC (event `stroke_clock_anchor`).
  /// Without it the first stroke starts at the start of the training.
  final int? strokeClockToUtcUs;

  /// Virtual track of the recording (event `virtual_track`).
  final VirtualTrackSetup? track;
}

/// Seconds since the FIT epoch (1989-12-31 UTC).
int _fitSeconds(int utcUs) =>
    (utcUs ~/ Duration.microsecondsPerSecond) - 631065600;

/// Start of the activity in the file (UTC µs): what Garmin shows as start.
int giuliaFitStartUtcUs(GiuliaFitInput input) {
  final strokes = input.strokes;
  if (strokes.isEmpty) return input.startedAtUtcUs;
  final offsetUs =
      input.strokeClockToUtcUs ?? input.startedAtUtcUs - strokes.first.startUs;
  return math.min(input.startedAtUtcUs, strokes.first.startUs + offsetUs);
}

/// The FIT file, or null when the training has no strokes.
Uint8List? encodeGiuliaFit(GiuliaFitInput input) {
  final strokes = input.strokes;
  if (strokes.isEmpty) return null;
  final offsetUs =
      input.strokeClockToUtcUs ?? input.startedAtUtcUs - strokes.first.startUs;
  int utc(int strokeUs) => strokeUs + offsetUs;

  final startUs = giuliaFitStartUtcUs(input);
  final lastStrokeEndUs = utc(strokes.map((s) => s.endUs).reduce(math.max));
  final ended = input.endedAtUtcUs;
  // The stored pause also holds the rest after the last stroke, so the file
  // runs to the end of the recording, not to the last stroke.
  final endUs = ended != null && ended > lastStrokeEndUs
      ? ended
      : lastStrokeEndUs;
  final seconds = math.max(1, ((endUs - startUs) / 1e6).ceil());

  // Work per second: each stroke spreads its work evenly over its pull.
  final work = List<double>.filled(seconds, 0);
  for (final stroke in strokes) {
    final from = utc(stroke.startUs) - startUs;
    final to = utc(stroke.endUs) - startUs;
    final span = to - from;
    if (span <= 0 || stroke.workJoule <= 0) continue;
    for (var s = math.max(0, from ~/ 1000000); s * 1000000 < to; s++) {
      if (s >= seconds) break;
      final overlap =
          math.min(to, (s + 1) * 1000000) - math.max(from, s * 1000000);
      if (overlap > 0) work[s] += stroke.workJoule * overlap / span;
    }
  }

  final track = VirtualSkiTrack(
    input.track ?? VirtualTrackSetup.forAthlete(glide: SnowGlide.fast),
  );
  final strokeEnds = <int>[];
  final distances = <double>[];
  final speeds = <double>[];
  final cadenceAt = <int, double>{};
  for (final (index, stroke) in strokes.indexed) {
    track.addStroke(stroke);
    strokeEnds.add((utc(stroke.endUs) - startUs) ~/ 1000000);
    distances.add(track.distanceMetres);
    speeds.add(track.speedMetresPerSecond);
    if (index > 0) {
      final cycle = stroke.startUs - strokes[index - 1].startUs;
      if (cycle > 0 && cycle <= 10 * 1000000) {
        cadenceAt[(utc(stroke.startUs) - startUs) ~/ 1000000] =
            60 * 1e6 / cycle;
      }
    }
  }

  final heartRates = [...input.heartRates]
    ..sort((a, b) => a.recordedAtUs.compareTo(b.recordedAtUs));

  final encoder = Encode()..open();
  final definitions = <int, String>{};
  void write(Mesg mesg, int local) {
    mesg.localNum = local;
    final key = [for (final f in mesg.fields) f.num].join(',');
    if (definitions[local] != key) {
      encoder.writeMesgDefinition(MesgDefinition.fromMesg(mesg));
      definitions[local] = key;
    }
    encoder.writeMesg(mesg);
  }

  write(
    FileIdMesg()
      ..setFieldValue(FileIdMesg.fieldType, File.activity)
      ..setFieldValue(FileIdMesg.fieldManufacturer, Manufacturer.development)
      ..setFieldValue(FileIdMesg.fieldProduct, 1)
      ..setFieldValue(FileIdMesg.fieldSerialNumber, 1)
      ..setFieldValue(FileIdMesg.fieldTimeCreated, _fitSeconds(startUs)),
    0,
  );
  write(
    EventMesg()
      ..setFieldValue(EventMesg.fieldTimestamp, _fitSeconds(startUs))
      ..setFieldValue(EventMesg.fieldEvent, Event.timer)
      ..setFieldValue(EventMesg.fieldEventType, EventType.start),
    1,
  );

  var hrIndex = 0;
  var distanceIndex = -1;
  double? cadence;
  var cadenceSecond = -1;
  final cadenceOf = List<double?>.filled(seconds, null);
  final bpmOf = List<int?>.filled(seconds, null);
  for (var s = 0; s < seconds; s++) {
    final atUs = startUs + s * 1000000;
    while (distanceIndex + 1 < strokeEnds.length &&
        strokeEnds[distanceIndex + 1] <= s) {
      distanceIndex++;
    }
    if (cadenceAt[s] case final value?) {
      cadence = value;
      cadenceSecond = s;
    }
    // A cadence holds for at most ten seconds; after that it is a pause.
    if (s - cadenceSecond > 10) cadence = null;
    while (hrIndex + 1 < heartRates.length &&
        heartRates[hrIndex + 1].recordedAtUs <= atUs) {
      hrIndex++;
    }
    int? bpm;
    if (heartRates.isNotEmpty) {
      final sample = heartRates[hrIndex];
      if ((sample.recordedAtUs - atUs).abs() <= 5 * 1000000) bpm = sample.bpm;
    }
    cadenceOf[s] = cadence;
    bpmOf[s] = bpm;
    final record = RecordMesg()
      ..setFieldValue(RecordMesg.fieldTimestamp, _fitSeconds(atUs))
      ..setFieldValue(RecordMesg.fieldPower, work[s].round())
      ..setFieldValue(
        RecordMesg.fieldDistance,
        distanceIndex < 0 ? 0.0 : distances[distanceIndex],
      )
      ..setFieldValue(
        RecordMesg.fieldSpeed,
        distanceIndex < 0 ? 0.0 : speeds[distanceIndex],
      )
      ..setFieldValue(RecordMesg.fieldCadence, (cadence ?? 0).round());
    if (bpm != null) record.setFieldValue(RecordMesg.fieldHeartRate, bpm);
    write(record, 2);
  }

  final elapsed = seconds.toDouble();
  final timer = math.max(1.0, elapsed - input.pausedUs / 1e6);
  final endFit = _fitSeconds(startUs + seconds * 1000000);
  write(
    EventMesg()
      ..setFieldValue(EventMesg.fieldTimestamp, endFit)
      ..setFieldValue(EventMesg.fieldEvent, Event.timer)
      ..setFieldValue(EventMesg.fieldEventType, EventType.stopAll),
    1,
  );

  final totalWork = work.fold(0.0, (a, b) => a + b);
  final maxPower = work.fold(0.0, math.max);
  final cad = [for (final c in cadenceOf) ?c];
  final hr = [for (final b in bpmOf) ?b];
  final distance = distances.isEmpty ? 0.0 : distances.last;

  // Field numbers per message: lap and session carry the same values under
  // different numbers (the package sets values reliably only by number).
  void summary(Mesg mesg, Map<String, int> n) {
    void set(String name, Object value) => mesg.setFieldValue(n[name]!, value);
    set('Timestamp', endFit);
    set('StartTime', _fitSeconds(startUs));
    set('TotalElapsedTime', elapsed);
    set('TotalTimerTime', timer);
    set('TotalDistance', distance);
    set('TotalCycles', strokes.length);
    set('TotalWork', totalWork.round());
    set('AvgPower', (totalWork / timer).round());
    set('MaxPower', maxPower.round());
    set('EventType', EventType.stop);
    set('Sport', Sport.crossCountrySkiing);
    set('SubSport', SubSport.indoorSkiing);
    if (cad.isNotEmpty) {
      set('AvgCadence', (cad.reduce((a, b) => a + b) / cad.length).round());
      set('MaxCadence', cad.reduce(math.max).round());
    }
    if (hr.isNotEmpty) {
      set('AvgHeartRate', (hr.reduce((a, b) => a + b) / hr.length).round());
      set('MaxHeartRate', hr.reduce(math.max));
    }
  }

  final lap = LapMesg();
  summary(lap, const {
    'Timestamp': LapMesg.fieldTimestamp,
    'StartTime': LapMesg.fieldStartTime,
    'TotalElapsedTime': LapMesg.fieldTotalElapsedTime,
    'TotalTimerTime': LapMesg.fieldTotalTimerTime,
    'TotalDistance': LapMesg.fieldTotalDistance,
    'TotalCycles': LapMesg.fieldTotalCycles,
    'TotalWork': LapMesg.fieldTotalWork,
    'AvgPower': LapMesg.fieldAvgPower,
    'MaxPower': LapMesg.fieldMaxPower,
    'EventType': LapMesg.fieldEventType,
    'Sport': LapMesg.fieldSport,
    'SubSport': LapMesg.fieldSubSport,
    'AvgCadence': LapMesg.fieldAvgCadence,
    'MaxCadence': LapMesg.fieldMaxCadence,
    'AvgHeartRate': LapMesg.fieldAvgHeartRate,
    'MaxHeartRate': LapMesg.fieldMaxHeartRate,
  });
  lap
    ..setFieldValue(LapMesg.fieldEvent, Event.lap)
    ..setFieldValue(LapMesg.fieldLapTrigger, LapTrigger.sessionEnd);
  write(lap, 3);

  final session = SessionMesg();
  summary(session, const {
    'Timestamp': SessionMesg.fieldTimestamp,
    'StartTime': SessionMesg.fieldStartTime,
    'TotalElapsedTime': SessionMesg.fieldTotalElapsedTime,
    'TotalTimerTime': SessionMesg.fieldTotalTimerTime,
    'TotalDistance': SessionMesg.fieldTotalDistance,
    'TotalCycles': SessionMesg.fieldTotalCycles,
    'TotalWork': SessionMesg.fieldTotalWork,
    'AvgPower': SessionMesg.fieldAvgPower,
    'MaxPower': SessionMesg.fieldMaxPower,
    'EventType': SessionMesg.fieldEventType,
    'Sport': SessionMesg.fieldSport,
    'SubSport': SessionMesg.fieldSubSport,
    'AvgCadence': SessionMesg.fieldAvgCadence,
    'MaxCadence': SessionMesg.fieldMaxCadence,
    'AvgHeartRate': SessionMesg.fieldAvgHeartRate,
    'MaxHeartRate': SessionMesg.fieldMaxHeartRate,
  });
  session
    ..setFieldValue(SessionMesg.fieldEvent, Event.session)
    ..setFieldValue(SessionMesg.fieldTrigger, SessionTrigger.activityEnd)
    ..setFieldValue(SessionMesg.fieldFirstLapIndex, 0)
    ..setFieldValue(SessionMesg.fieldNumLaps, 1);
  write(session, 4);

  final localOffsetUs = DateTime.fromMicrosecondsSinceEpoch(
    startUs,
    isUtc: true,
  ).toLocal().timeZoneOffset.inMicroseconds;
  write(
    ActivityMesg()
      ..setFieldValue(ActivityMesg.fieldTimestamp, endFit)
      ..setFieldValue(ActivityMesg.fieldTotalTimerTime, timer)
      ..setFieldValue(ActivityMesg.fieldNumSessions, 1)
      ..setFieldValue(ActivityMesg.fieldType, Activity.manual)
      ..setFieldValue(ActivityMesg.fieldEvent, Event.activity)
      ..setFieldValue(ActivityMesg.fieldEventType, EventType.stop)
      ..setFieldValue(
        ActivityMesg.fieldLocalTimestamp,
        _fitSeconds(startUs + seconds * 1000000 + localOffsetUs),
      ),
    5,
  );
  return encoder.close();
}
