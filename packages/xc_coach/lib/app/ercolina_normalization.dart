/// Jede gefahrene Ercolina-Einheit erreicht den Coach — über genau einen Weg.
///
/// ## Was vorher fehlte
///
/// Der Coach liest seinen Zustand aus `normalized_session_record`. In diesem
/// Bestand lagen am 05.10.2026 **nur Strava-Aktivitäten** (1355), während
/// 114 lokale Ercolina-Einheiten der vorangegangenen drei Wochen fehlten:
/// das tatsächliche aktuelle Training des Athleten. `XCAthleteState` meldete
/// folgerichtig `unknownDays28d = 25` — fünfundzwanzig von achtundzwanzig
/// Tagen ohne Daten — und leitete daraus einen Doppelstock-Bedarf ab, der
/// zum Teil ein Datenloch war.
///
/// Die Ursache war keine fehlende Abbildung: [ErcolinaRecapAdapter] gab es
/// längst. Sie war nur an *einen* Bildschirm gekoppelt
/// (`athlete_surface.onSessionCompleted`). Wer über das Geräteprodukt oder
/// den Entwicklungsstand trainierte, erzeugte keine normalisierte Einheit —
/// die Persistenz hing am Einstiegsweg.
///
/// ## Warum hier und nicht im Bildschirm
///
/// Diese Datei kennt keine Oberfläche. Sie wird vom Abschluss der Einheit
/// gerufen — von [ErcolinaTrainingScope], der beide Produkte umhüllt — und
/// vom Backfill. Beide nehmen denselben fachlichen Weg; es gibt keine
/// Sonderdaten für historische Einheiten.
///
/// ## Genau einmal
///
/// [ErcolinaRecapAdapter] bildet `sourceId` deterministisch auf die
/// Sitzungskennung ab, und `saveNormalizedSession` schreibt mit
/// `ON CONFLICT(athlete_id, source, source_id) DO UPDATE`. Mehrfaches
/// Normalisieren derselben Einheit — Neustart, Wiederholung, Backfill über
/// bereits normalisierte Einheiten — aktualisiert denselben Satz und legt
/// keinen zweiten an.
library;

import '../database/coach_storage_repository.dart';
import '../database/session_repository.dart' hide SessionDataQuality;
import '../domain/normalized_session.dart';
import '../core/models.dart';
import '../domain/normalized_session_adapters.dart';
import '../domain/normalized_session_stream_analysis.dart';
import 'ercolina_calibration.dart';
import 'session_recap.dart';

/// Normalisiert eine abgeschlossene Ercolina-Einheit.
///
/// Gibt die geschriebene Einheit zurück, oder null, wenn aus der Sitzung
/// keine Einheit wird — ohne Züge war es keine.
NormalizedSession? normalizeErcolinaSession({
  required SessionRepository sessions,
  required SqliteCoachStorageRepository storage,
  required String athleteId,
  required String sessionId,
  required int nowUtcUs,
}) {
  final summary = sessions.sessionById(sessionId);
  if (summary == null) return null;
  final recap = SessionRecapReader(sessions).of(summary);
  if (recap == null) return null;
  final normalized = withPowerCalibration(
    withRecordedHeartRate(
      ErcolinaRecapAdapter.toNormalized(recap, athleteId: athleteId),
      sessions.loadHeartRates(sessionId),
    ),
    calibrated: ercolinaPowerCalibrated(summary.firmwareVersion),
  );
  storage.saveNormalizedSession(normalized, nowUtcUs: nowUtcUs);
  return normalized;
}

/// XC-ERCOLINA-KALIB-2: the power calibration of the session from its
/// firmware ([ercolinaPowerCalibrated]). Before, no session carried it, and
/// the athlete state called every Ercolina «nicht kalibriert» although the
/// plan used the calibrated watts (audit 01.12.2026). Older firmware stays
/// below the 0.85 the state asks for.
NormalizedSession withPowerCalibration(
  NormalizedSession session, {
  required bool calibrated,
}) {
  final q = session.dataQuality;
  return session.copyWith(
    dataQuality: SessionDataQuality(
      confidence: q.confidence,
      externalConfidence: q.externalConfidence,
      internalConfidence: q.internalConfidence,
      calibrationConfidence: calibrated ? 1.0 : 0.5,
      hasHeartRate: q.hasHeartRate,
      hasPower: q.hasPower,
      hasCadenceOrStroke: q.hasCadenceOrStroke,
      hasGps: q.hasGps,
      hasDropouts: q.hasDropouts,
      warnings: q.warnings,
    ),
  );
}

/// Adds the heart rate the chest strap recorded during the Ercolina session.
///
/// Before 0.12.0 the samples were stored in `heart_rate_sample` but never
/// reached the normalized session, so the coach saw Ercolina training without
/// heart rate. Samples without skin contact are skipped; gaps stay gaps
/// (same rule as every other stream, see [buildNormalizedStreamFeatures]).
NormalizedSession withRecordedHeartRate(
  NormalizedSession session,
  List<HeartRateSample> samples,
) {
  final valid = [
    for (final s in samples)
      if (s.contactDetected != false &&
          s.recordedAtUs >= session.startedAtUtcUs &&
          s.recordedAtUs <=
              session.startedAtUtcUs + session.durationSeconds * 1000000 &&
          s.bpm >= 30 &&
          s.bpm <= 240)
        s,
  ];
  if (valid.length < 2) return session;
  final features = buildNormalizedStreamFeatures({
    'time': [
      for (final s in valid) (s.recordedAtUs - session.startedAtUtcUs) / 1e6,
    ],
    'heartrate': [for (final s in valid) s.bpm.toDouble()],
  }, movingTimeSeconds: session.movingTimeSeconds);
  final histogram = features[heartRateSecondsByBpmKey];
  if (histogram is! Map || histogram.isEmpty) return session;
  var seconds = 0;
  var weighted = 0.0;
  for (final e in histogram.entries) {
    final s = e.value as int;
    seconds += s;
    weighted += double.parse(e.key as String) * s;
  }
  if (seconds == 0) return session;
  final q = session.dataQuality;
  return session.copyWith(
    internalMetrics: SessionInternalMetrics(
      averageHeartRateBpm: weighted / seconds,
      peakHeartRateBpm: valid.map((s) => s.bpm).reduce((a, b) => a > b ? a : b),
      rpe: session.internalMetrics.rpe,
      peakLactateMmolPerLitre: session.internalMetrics.peakLactateMmolPerLitre,
    ),
    dataQuality: SessionDataQuality(
      confidence: q.confidence,
      externalConfidence: q.externalConfidence,
      internalConfidence: (seconds / session.movingTimeSeconds).clamp(0.0, 1.0),
      calibrationConfidence: q.calibrationConfidence,
      hasHeartRate: true,
      hasPower: q.hasPower,
      hasCadenceOrStroke: q.hasCadenceOrStroke,
      hasGps: q.hasGps,
      hasDropouts: q.hasDropouts,
      warnings: q.warnings,
    ),
    rawMetadata: {
      normalizedStreamFeaturesKey: features,
      'heartRateSource': 'ercolina_chest_strap',
    },
  );
}

/// Stored session without heart rate although the strap recorded some.
bool _heartRateMissing(
  SessionRepository sessions,
  String athleteId,
  String sessionId,
) => sessions.database.raw
    .select(
      r'''SELECT 1 FROM normalized_session_record n
      WHERE n.athlete_id = ? AND n.source = 'ercolina' AND n.source_id = ?
        AND json_extract(COALESCE(n.analysis_json, n.data_json),
                         '$.dataQuality.hasHeartRate') = 0
        AND EXISTS (SELECT 1 FROM heart_rate_sample h
                     WHERE h.session_id = n.source_id LIMIT 1)''',
      [athleteId, sessionId],
    )
    .isNotEmpty;

/// Was ein Backfill bewegt hat.
class ErcolinaBackfillReport {
  const ErcolinaBackfillReport({
    required this.considered,
    required this.normalized,
    required this.withoutStrokes,
    this.alreadyPresent = 0,
  });

  /// Gespeicherte Ercolina-Sitzungen dieses Athleten.
  final int considered;

  /// Davon als Einheit normalisiert (neu oder aktualisiert).
  final int normalized;

  /// Ohne Züge — keine Einheit, bewusst übersprungen.
  final int withoutStrokes;

  /// Lag schon im Coach-Bestand. Beim zweiten Lauf ist das der Normalfall.
  final int alreadyPresent;

  @override
  String toString() =>
      'betrachtet $considered, normalisiert $normalized, '
      'schon vorhanden $alreadyPresent, ohne Züge $withoutStrokes';
}

/// Holt bereits gespeicherte Ercolina-Einheiten in den Coach-Bestand nach.
///
/// Wiederholbar: Dieselbe Einheit landet auf demselben Satz. Wird beim Start
/// gerufen, damit kein Mensch daran denken muss.
ErcolinaBackfillReport backfillErcolinaSessions({
  required SessionRepository sessions,
  required SqliteCoachStorageRepository storage,
  required String athleteId,
  required int nowUtcUs,
  bool force = false,
}) {
  var normalized = 0;
  var withoutStrokes = 0;
  var alreadyPresent = 0;
  final summaries = sessions.sessionsOfAthlete(athleteId);
  for (final summary in summaries) {
    // Billig bleiben: Wer schon im Bestand liegt, braucht kein erneutes
    // Lesen aller Zuege. Das Ergebnis waere dasselbe.
    if (storage.hasNormalizedSession(
          athleteId: athleteId,
          source: NormalizedSessionSource.ercolina,
          sourceId: summary.id,
        ) &&
        !force &&
        !_heartRateMissing(sessions, athleteId, summary.id)) {
      alreadyPresent++;
      continue;
    }
    NormalizedSession? written;
    try {
      written = normalizeErcolinaSession(
        sessions: sessions,
        storage: storage,
        athleteId: athleteId,
        sessionId: summary.id,
        nowUtcUs: nowUtcUs,
      );
    } on UnsupportedError {
      // Restricted provenance stays out of the coach.
      written = null;
    }
    if (written == null) {
      withoutStrokes++;
    } else {
      normalized++;
    }
  }
  return ErcolinaBackfillReport(
    considered: summaries.length,
    normalized: normalized,
    withoutStrokes: withoutStrokes,
    alreadyPresent: alreadyPresent,
  );
}
