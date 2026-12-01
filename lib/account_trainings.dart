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
      nowUtcUs: DateTime.now().microsecondsSinceEpoch,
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

/// Der Sportler bestätigt: dieses GIULIA-Profil ist [owner]. Seine
/// Trainings werden beim nächsten Abgleich übernommen.
void assignGiuliaProfile(CoachStore store, String packaged, String owner) {
  final now = DateTime.now().microsecondsSinceEpoch;
  store.platform.setAppState(
    key: 'xc.giulia.profile.$packaged',
    value: owner,
    nowUtcUs: now,
  );
  final all = _readUnknown(store);
  final sessions = (all.remove(packaged)?['sessions'] as List? ?? const [])
      .cast<String>();
  final skip = _readSkip(store);
  for (final id in sessions) {
    skip.remove(id);
  }
  _saveSkip(store, skip);
  _writeUnknown(store, all);
}

/// Höchstens so viele Pakete je Abgleich; der Rest kommt beim nächsten.
const trainingsPerRun = 25;

/// Holt neue Trainings des Kontos. [owner] ist das eigene Profil auf
/// diesem Gerät. Ein GIULIA-Profil, das hier unbekannt ist, wird ihm nur
/// zugeordnet, wenn es das einzige unbekannte im Konto ist und das eigene
/// Profil noch keine GIULIA-Trainings hat. Ein zweites Profil (z. B. jemand
/// anderes am selben iPad) wird nie geraten, sondern als abgelehnt gemeldet.
Future<GiuliaImportReport> importAccountTrainings(
  CoachStore store,
  AccountClient client, {
  String? owner,
}) async {
  final report = GiuliaImportReport();
  final db = store.db.raw;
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
  final now = clock.now().microsecondsSinceEpoch;
  var ownerUsed = present.values.contains(owner);
  final unknown = <String, List<AccountTraining>>{};

  void take(AccountTraining t, List<int> bytes) {
    final before = report.rejected.length;
    try {
      importTelemetryPackage(store, bytes, report);
    } on FormatException catch (e) {
      report.rejected.add('${t.sessionId}: ${e.message}');
    }
    if (report.rejected.length > before) skip[t.sessionId] = t.sha256;
  }

  for (final t in todo.take(trainingsPerRun)) {
    final bytes = await client.trainingData(t);
    final packaged = _tryPackaged(bytes);
    final resolved = packaged == null ? null : _resolve(store, packaged);
    if (packaged != null && resolved == null) {
      // Erst entscheiden, wenn alle unbekannten Profile bekannt sind.
      (unknown[packaged] ??= []).add(t);
      continue;
    }
    if (owner != null && resolved != null && resolved != owner) {
      // Training eines anderen Profils (z. B. Karina am selben iPad): das
      // Konto ist nur für das eigene Profil da, es bleibt draußen.
      report.otherProfile++;
      skip[t.sessionId] = t.sha256;
      continue;
    }
    if (resolved == owner) ownerUsed = true;
    take(t, bytes);
  }
  if (unknown.isNotEmpty) {
    final assign = owner != null && !ownerUsed && unknown.length == 1;
    if (assign) {
      store.platform.setAppState(
        key: 'xc.giulia.profile.${unknown.keys.single}',
        value: owner,
        nowUtcUs: now,
      );
    }
    // Zugeordnet: übernehmen. Sonst als «nicht zugeordnet» melden; das
    // Paket wird erst wieder geholt, wenn GIULIA es neu hochlädt.
    for (final MapEntry(key: packaged, value: list) in unknown.entries) {
      for (final t in list) {
        if (assign) {
          take(t, await client.trainingData(t));
        } else {
          report.rejected.add(
            '${t.sessionId}: Profil $packaged ist keinem Profil zugeordnet',
          );
          skip[t.sessionId] = t.sha256;
          _rememberUnknown(store, packaged, t);
        }
      }
    }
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

/// Das XC-Profil zu einem GIULIA-Profil, oder null, wenn es keines gibt.
String? _resolve(CoachStore store, String packaged) {
  final mapped = store.platform.appState('xc.giulia.profile.$packaged');
  final id = mapped ?? packaged;
  return store.db.raw.select('SELECT 1 FROM athlete WHERE id = ?', [id]).isEmpty
      ? null
      : id;
}

Map<String, String> _readSkip(CoachStore store) {
  try {
    return (jsonDecode(store.platform.appState(_skipKey) ?? '{}') as Map)
        .cast<String, String>();
  } catch (_) {
    return {};
  }
}
