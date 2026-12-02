/// GIULIA-Trainings (auch Ercolina) vom Konto ins Trainingsbuch.
///
/// GIULIA lädt jedes abgeschlossene Training aufs Konto hoch. Angemeldet
/// holt XC bei jedem Abgleich, was hier noch fehlt, und übernimmt es über
/// denselben Weg wie ein Trainingspaket aus einer Datei
/// ([importTelemetryPackage]). Danach gelten die Ercolina-Regeln wie für
/// jedes andere übernommene Training ([normalizeImportedTrainings]).
library;

import 'package:clock/clock.dart';
import 'dart:convert';
import 'dart:math' show max;

import 'account_client.dart';
import 'coach_store.dart';
import 'giulia_import.dart';

/// Pakete, die schon einmal abgelehnt wurden (Session → Prüfsumme). Sie
/// werden erst wieder geholt, wenn GIULIA ein anderes Paket hochlädt.
const _skipKey = 'xc.sync.trainings.skip';

/// GIULIA-Profile am Konto, die keinem XC-Profil gehören (nur auf diesem
/// Gerät): ID → Einheiten und Beginn der neuesten. Der Sportler ordnet sie
/// in Konto & Abgleich zu ([assignGiuliaProfile]); geraten wird nie.
const _unknownKey = 'xc.sync.trainings.unknown';

Map<String, Map<String, Object?>> _readUnknown(CoachStore store) {
  try {
    return (jsonDecode(store.platform.appState(_unknownKey) ?? '{}') as Map)
        .map(
          (k, v) => MapEntry(k as String, (v as Map).cast<String, Object?>()),
        );
  } catch (_) {
    return {};
  }
}

void _writeUnknown(CoachStore store, Map<String, Map<String, Object?>> m) =>
    store.platform.setAppState(
      key: _unknownKey,
      value: jsonEncode(m),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );

void _rememberUnknown(CoachStore store, String packaged, AccountTraining t) {
  final all = _readUnknown(store);
  final e = all[packaged] ?? {'sessions': <String>[], 'last': 0};
  final sessions = {...(e['sessions'] as List).cast<String>(), t.sessionId};
  all[packaged] = {
    'sessions': sessions.toList(),
    'last': max(e['last'] as int, t.startedUs),
  };
  _writeUnknown(store, all);
}

/// GIULIA-Profile mit Trainings am Konto, die noch keinem Profil gehören.
List<({String id, int trainings, DateTime last})> unknownGiuliaProfiles(
  CoachStore store,
) => [
  for (final MapEntry(:key, :value) in _readUnknown(store).entries)
    (
      id: key,
      trainings: (value['sessions'] as List).length,
      last: DateTime.fromMicrosecondsSinceEpoch(value['last'] as int),
    ),
]..sort((a, b) => b.last.compareTo(a.last));

/// «Dieses GIULIA-Profil bin ich», bestätigt vom Sportler des Kontos.
///
/// Gespeichert wird nur die Tatsache, nicht eine Profilnummer: Das Konto
/// gehört genau einem Profil, aber dieses Profil hat auf jedem Gerät eine
/// andere Nummer. Der Abgleich trägt die Bestätigung auf alle Geräte des
/// Kontos, jedes setzt sein eigenes Profil ein ([resolveGiuliaProfile]).
void assignGiuliaProfile(CoachStore store, String packaged) {
  store.platform.setAppState(
    key: '$giuliaMinePrefix$packaged',
    value: '1',
    nowUtcUs: clock.now().microsecondsSinceEpoch,
  );
  _releaseResolved(store, owner: null, mine: packaged);
}

/// Gibt Trainings frei, deren GIULIA-Profil inzwischen zugeordnet ist,
/// hier oder auf einem anderen Gerät des Kontos: Sie kommen aus der Liste
/// «ohne Profil» und werden beim nächsten Abgleich geholt.
void _releaseResolved(CoachStore store, {String? owner, String? mine}) {
  final all = _readUnknown(store);
  final skip = _readSkip(store);
  var changed = false;
  for (final packaged in [...all.keys]) {
    final resolved =
        packaged == mine ||
        resolveGiuliaProfile(store, packaged, owner: owner) != null;
    if (!resolved) continue;
    for (final id in (all.remove(packaged)!['sessions'] as List)) {
      skip.remove(id);
    }
    changed = true;
  }
  if (!changed) return;
  _saveSkip(store, skip);
  _writeUnknown(store, all);
}

/// Höchstens so viele Pakete je Abgleich; der Rest kommt beim nächsten.
const trainingsPerRun = 25;

/// Bestätigt «das bin ich» (Schlüssel + GIULIA-Profil, Wert '1').
const giuliaMinePrefix = 'xc.giulia.mine.';

/// Zuordnung GIULIA-Profil → Profilnummer auf diesem Gerät (z. B. iPad-
/// Dateien in Karinas Profil). Sie bleibt auf dem Gerät
/// ([localStatePrefixes]), denn die Nummer gilt nur hier.
const giuliaProfilePrefix = 'xc.giulia.profile.';

/// Bis Build 109 wurde die Zuordnung zwischen Geräten abgeglichen und dem
/// eigenen Profil teils geraten. Was aufs eigene Profil oder auf ein hier
/// unbekanntes zeigt, fällt weg; für das eigene Profil gilt nur noch die
/// Bestätigung «Das bin ich».
void _dropGuessedProfileMap(CoachStore store, String? owner) =>
    store.db.raw.execute(
      "DELETE FROM app_state WHERE key LIKE '$giuliaProfilePrefix%' "
      'AND (value IS ? OR value NOT IN (SELECT id FROM athlete))',
      [owner],
    );

/// Das XC-Profil zu einem GIULIA-Profil auf diesem Gerät, oder null.
///
/// Eine Zuordnung auf diesem Gerät gilt zuerst, dann gehört ein
/// GIULIA-Profil mit derselben Nummer wie ein Profil hier diesem.
/// Eine Bestätigung «das bin ich» gehört dem eigenen Profil [owner]. Sonst
/// wird nichts geraten: auch nicht, wenn es das einzige unbekannte ist,
/// denn am Konto können Trainings anderer Personen liegen (gemeinsames
/// iPad, ältere Uploads).
String? resolveGiuliaProfile(
  CoachStore store,
  String packaged, {
  String? owner,
}) {
  bool exists(String id) => store.db.raw.select(
    'SELECT 1 FROM athlete WHERE id = ?',
    [id],
  ).isNotEmpty;
  final mapped = store.platform.appState('$giuliaProfilePrefix$packaged');
  if (mapped != null && exists(mapped)) return mapped;
  if (exists(packaged)) return packaged;
  if (owner != null &&
      store.platform.appState('$giuliaMinePrefix$packaged') == '1') {
    return owner;
  }
  return null;
}

/// Holt neue Trainings des Kontos. [owner] ist das eigene Profil auf
/// diesem Gerät. Ein GIULIA-Profil, das hier unbekannt ist, wird erst nach
/// «Das bin ich» übernommen ([assignGiuliaProfile]); bis dahin wird es als
/// nicht zugeordnet gemeldet und in Konto & Abgleich angeboten.
Future<GiuliaImportReport> importAccountTrainings(
  CoachStore store,
  AccountClient client, {
  String? owner,
}) async {
  final report = GiuliaImportReport();
  final db = store.db.raw;
  _dropGuessedProfileMap(store, owner);
  _releaseResolved(store, owner: owner);
  final skip = _readSkip(store);
  final all = await client.trainings();
  final present = <String, String>{
    for (final t in all)
      for (final r in db.select('SELECT athlete_id FROM session WHERE id = ?', [
        t.sessionId,
      ]))
        t.sessionId: r['athlete_id'] as String,
  };
  final todo = [
    for (final t in all)
      if (!present.containsKey(t.sessionId) && skip[t.sessionId] != t.sha256) t,
  ];
  if (todo.isEmpty) {
    await _heartRates(store, client, all, skip, report, owner);
    await _deviceFrames(store, client, all, skip, report, owner);
    _saveSkip(store, skip);
    normalizeImportedTrainings(store, report);
    return report;
  }
  // Neueste zuerst: die letzte Einheit soll gleich im Plan zählen.
  todo.sort((a, b) => b.startedUs.compareTo(a.startedUs));
  void take(AccountTraining t, List<int> bytes, String? athleteId) {
    final before = report.rejected.length;
    try {
      importTelemetryPackage(store, bytes, report, athleteId: athleteId);
    } on FormatException catch (e) {
      report.rejected.add('${t.sessionId}: ${e.message}');
    }
    if (report.rejected.length > before) skip[t.sessionId] = t.sha256;
  }

  for (final t in todo.take(trainingsPerRun)) {
    final bytes = await client.trainingData(t);
    final packaged = _tryPackaged(bytes);
    final resolved = packaged == null
        ? null
        : resolveGiuliaProfile(store, packaged, owner: owner);
    if (packaged != null && resolved == null) {
      // Nicht raten: melden und in Konto & Abgleich anbieten. Das Paket
      // wird erst wieder geholt, wenn GIULIA es neu hochlädt oder der
      // Sportler «Das bin ich» bestätigt.
      report.rejected.add(
        '${t.sessionId}: Profil $packaged ist keinem Profil zugeordnet',
      );
      skip[t.sessionId] = t.sha256;
      _rememberUnknown(store, packaged, t);
      continue;
    }
    if (owner != null && resolved != null && resolved != owner) {
      // Training eines anderen Profils (z. B. Karina am selben iPad): das
      // Konto ist nur für das eigene Profil da, es bleibt draußen.
      report.otherProfile++;
      skip[t.sessionId] = t.sha256;
      continue;
    }
    take(t, bytes, resolved);
  }
  await _heartRates(store, client, all, skip, report, owner);
  await _deviceFrames(store, client, all, skip, report, owner);
  _saveSkip(store, skip);
  normalizeImportedTrainings(store, report);
  return report;
}

/// Rohe Gerätedaten werden zwischen Geräten nicht abgeglichen (sie liegen
/// schon am Konto): eigene Einheiten ohne Rohdaten holen sie hier aus dem
/// GIULIA-Paket, einige je Lauf.
const framesPerRun = 10;

Future<void> _deviceFrames(
  CoachStore store,
  AccountClient client,
  List<AccountTraining> all,
  Map<String, String> skip,
  GiuliaImportReport report,
  String? owner,
) async {
  final db = store.db.raw;
  final fresh = {for (final t in report.imported) t.session};
  var fetched = 0;
  for (final t in [
    ...all,
  ]..sort((a, b) => b.startedUs.compareTo(a.startedUs))) {
    if (fetched >= framesPerRun) break;
    if (skip['r:${t.sessionId}'] == t.sha256) continue;
    if (fresh.contains(t.sessionId)) {
      // Eben mit dem ganzen Paket übernommen, Rohdaten inklusive.
      skip['r:${t.sessionId}'] = t.sha256;
      continue;
    }
    final row = db.select('SELECT athlete_id FROM session WHERE id = ?', [
      t.sessionId,
    ]).firstOrNull;
    if (row == null) continue;
    if (owner != null && row['athlete_id'] != owner) continue;
    final has = db.select(
      'SELECT 1 FROM raw_device_frame WHERE session_id = ? LIMIT 1',
      [t.sessionId],
    ).isNotEmpty;
    if (!has) {
      fetched++;
      try {
        if (importDeviceFrames(
              store,
              t.sessionId,
              await client.trainingData(t),
            ) >
            0) {
          report.deviceFrames++;
        }
      } on FormatException catch (e) {
        report.rejected.add('${t.sessionId}: ${e.message}');
      }
    }
    skip['r:${t.sessionId}'] = t.sha256;
  }
}

void _saveSkip(CoachStore store, Map<String, String> skip) =>
    store.platform.setAppState(
      key: _skipKey,
      value: jsonEncode(skip),
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );

/// Herzfrequenz zu Einheiten, die hier noch keine haben. Kommt sie zu
/// einer schon übernommenen Einheit, rechnet der Coach diese neu.
Future<void> _heartRates(
  CoachStore store,
  AccountClient client,
  List<AccountTraining> all,
  Map<String, String> skip,
  GiuliaImportReport report,
  String? owner,
) async {
  final db = store.db.raw;
  final fresh = {for (final t in report.imported) t.session};
  final refresh = GiuliaImportReport();
  for (final t in all) {
    if (t.healthSha256.isEmpty || skip['h:${t.sessionId}'] == t.healthSha256) {
      continue;
    }
    final row = db.select('SELECT athlete_id FROM session WHERE id = ?', [
      t.sessionId,
    ]).firstOrNull;
    if (row == null) continue;
    if (owner != null && row['athlete_id'] != owner) continue;
    final has = db.select(
      'SELECT 1 FROM heart_rate_sample WHERE session_id = ? LIMIT 1',
      [t.sessionId],
    ).isNotEmpty;
    if (!has) {
      try {
        final added = importHealthPackage(
          store,
          t.sessionId,
          await client.trainingHealth(t),
        );
        report.heartRates += added;
        if (added > 0 && !fresh.contains(t.sessionId)) {
          refresh.imported.add((
            athlete: row['athlete_id'] as String,
            session: t.sessionId,
          ));
        }
      } on FormatException catch (e) {
        report.rejected.add('${t.sessionId}: ${e.message}');
      }
    }
    skip['h:${t.sessionId}'] = t.healthSha256;
  }
  normalizeImportedTrainings(store, refresh);
}

String? _tryPackaged(List<int> bytes) {
  try {
    return packagedAthleteId(bytes);
  } on FormatException {
    return null;
  }
}

Map<String, String> _readSkip(CoachStore store) {
  try {
    return (jsonDecode(store.platform.appState(_skipKey) ?? '{}') as Map)
        .cast<String, String>();
  } catch (_) {
    return {};
  }
}
