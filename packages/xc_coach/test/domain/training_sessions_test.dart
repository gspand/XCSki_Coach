import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/domain/xc_modality.dart';

final _start = DateTime.utc(2026, 11, 20, 7).microsecondsSinceEpoch;

NormalizedSession _session(
  String id, {
  required String sourceId,
  NormalizedSessionSource source = NormalizedSessionSource.garmin,
  int startOffsetSeconds = 0,
  int duration = 3600,
  double? distance = 14500,
  XcModality modality = XcModality.skiClassic,
  bool heartRate = true,
}) => NormalizedSession(
  id: id,
  athleteId: 'jan',
  source: source,
  sourceId: sourceId,
  startedAtUtcUs: _start + startOffsetSeconds * Duration.microsecondsPerSecond,
  durationSeconds: duration,
  movingTimeSeconds: duration,
  modality: modality,
  isIndoor: false,
  title: id,
  distanceMetres: distance,
  dataQuality: SessionDataQuality(confidence: .9, hasHeartRate: heartRate),
);

void main() {
  test('FIT file and Garmin summary of one outing count once despite '
      'rounding differences between providers', () {
    final fit = _session('fit', sourceId: 'fit:abc', duration: 3601);
    final summary = _session(
      'summary',
      sourceId: '21474836',
      startOffsetSeconds: 1,
      distance: 14487.3,
      heartRate: false,
    );
    expect(trainingSessions([summary, fit]).single.id, 'fit');
    expect(trainingSessions([fit, summary]).single.id, 'fit');
  });

  test('indoor pair without distance on one side still counts once', () {
    final fit = _session(
      'fit',
      sourceId: 'fit:erg',
      distance: null,
      modality: XcModality.ercolinaDoublePoling,
    );
    final summary = _session(
      'summary',
      sourceId: '99',
      startOffsetSeconds: 30,
      duration: 3630,
      distance: 0,
      modality: XcModality.ercolinaDoublePoling,
      heartRate: false,
    );
    expect(trainingSessions([fit, summary]).single.id, 'fit');
  });

  test('a watch recording the Ercolina session as cardio counts once', () {
    final ercolina = _session(
      'ercolina',
      sourceId: 'session-1',
      source: NormalizedSessionSource.ercolina,
      distance: null,
      modality: XcModality.ercolinaDoublePoling,
    );
    final watch = _session(
      'watch',
      sourceId: '25208187607',
      startOffsetSeconds: 40,
      duration: 3570,
      distance: null,
      modality: XcModality.other,
    );
    expect(trainingSessions([watch, ercolina]).single.id, 'ercolina');
    final ride = _session(
      'ride',
      sourceId: '25208187608',
      startOffsetSeconds: 40,
      duration: 3570,
      distance: null,
      modality: XcModality.cycling,
    );
    expect(trainingSessions([ride, ercolina]), hasLength(2));
  });

  test('back-to-back recordings from the same source stay separate', () {
    final first = _session('a', sourceId: '1', duration: 900);
    final second = _session(
      'b',
      sourceId: '2',
      startOffsetSeconds: 120,
      duration: 900,
    );
    expect(trainingSessions([first, second]), hasLength(2));
  });

  test('a different sport, start or duration is a separate session', () {
    final ski = _session('ski', sourceId: 'fit:1');
    expect(
      trainingSessions([
        ski,
        _session('run', sourceId: '2', modality: XcModality.running),
        _session('later', sourceId: '3', startOffsetSeconds: 400),
        _session('shorter', sourceId: '4', duration: 2400),
        _session('farther', sourceId: '5', distance: 16000),
      ]),
      hasLength(5),
    );
  });
}
