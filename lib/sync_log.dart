/// Änderungsprotokoll für den Konto-Abgleich (XC-KONTO-1).
///
/// Solange ein Konto angemeldet ist, merken sich Trigger in der Datenbank,
/// welche Zeile sich geändert hat (Tabelle + Schlüssel, nicht der Inhalt).
/// Beim Abgleich liest [SyncLog.collect] den aktuellen Stand dieser Zeilen
/// und schreibt ihn als kleine Änderungsdatei; [SyncLog.apply] spielt die
/// Dateien der anderen Geräte ein, ohne dass die Trigger sie erneut
/// aufzeichnen. So reicht nach der ersten Übertragung des ganzen Archivs
/// (der Sicherungsdatei) ein Abgleich von wenigen Kilobyte.
///
/// Gerätegebundene Werte bleiben auf dem Gerät: die Anbindung an Garmin und
/// Strava, der Anmeldestand des Garmin-Verlaufs, das Erscheinungsbild und
/// das zuletzt geöffnete Profil.
///
/// Ein Konto gehört einem Profil (XC-KONTO-4): Auf dem Mac liegen mehrere
/// Profile (Jan, Karina), aufs Konto kommt nur das eigene. Jede Zeile hat
/// darum einen Besitzer ([ownerSql]); gesendet werden nur Zeilen dieses
/// Profils und geteilte Stammdaten (Organisation, Geräte), nie die eines
/// anderen Profils.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

/// Tabellen, die nur dieses Gerät betreffen.
const _localTables = {
  'sync_outbox',
  'athlete_state_refresh_queue',
  'audit_log',
  // Rohe Ercolina-Gerätedaten (auf dem Mac 2/3 des Archivs). Sie liegen
  // schon als GIULIA-Training am Konto; jedes Gerät holt sie von dort
  // (account_trainings.dart), statt sie ein zweites Mal hochzuladen.
  'raw_device_frame',
};

/// Stammdaten ohne Besitzer: sie gehen mit jedem Profil mit.
const _sharedTables = {
  'organization',
  'app_user',
  'team',
  'membership',
  'device',
  'sensor',
  'calibration',
};

/// Besitzer über eine Elterntabelle: Spalte → (Tabelle, Schlüsselspalte).
const _ownerVia = [
  ('session_id', 'session', 'id'),
  ('test_id', 'performance_test', 'id'),
  ('workout_id', 'workout', 'id'),
  ('zone_set_id', 'training_zone_set', 'id'),
  ('canonical_activity_id', 'canonical_activity', 'id'),
];

/// SQL für den Besitzer einer Zeile von [table] (Spalten [columns]) mit dem
/// Zeilennamen [row] (`NEW`, `OLD` oder ein Tabellenalias): die Profil-ID,
/// `''` für geteilte Stammdaten, `'?'`, wenn er sich nicht bestimmen lässt
/// (solche Zeilen werden nie gesendet).
String ownerSql(String table, List<String> columns, String row) {
  String c(String col) => '$row.${_q(col)}';
  if (_sharedTables.contains(table)) return "''";
  if (table == 'athlete') return c('id');
  if (table == 'app_state') {
    // Schlüssel wie xc.pref.<profil>.classic gehören dem Profil im Namen.
    // Ohne Profil im Schlüssel gilt er für alle Profile, außer der Wert
    // nennt ein Profil (z. B. GIULIAs Gurtliste mit Namen aller Profile):
    // dann wird er nie gesendet.
    return "COALESCE((SELECT a.id FROM athlete a WHERE instr(${c('key')}, "
        "'.' || a.id || '.') > 0 OR ${c('key')} LIKE '%.' || a.id "
        "ORDER BY length(a.id) DESC LIMIT 1), "
        "CASE WHEN EXISTS (SELECT 1 FROM athlete a WHERE "
        "instr(CAST(${c('value')} AS TEXT), a.id) > 0) THEN '?' ELSE '' END)";
  }
  if (columns.contains('athlete_id'))
    return "COALESCE(${c('athlete_id')}, '?')";
  for (final (col, parent, key) in _ownerVia) {
    if (columns.contains(col)) {
      return "COALESCE((SELECT athlete_id FROM ${_q(parent)} "
          "WHERE ${_q(key)} = ${c(col)}), '?')";
    }
  }
  if (table == 'external_activity_sample') {
    return "COALESCE((SELECT athlete_id FROM external_activity_import i "
        "WHERE i.provider_id = ${c('provider_id')} "
        "AND i.source_id = ${c('source_id')} LIMIT 1), '?')";
  }
  return "'?'";
}

/// `app_state`-Schlüssel, die auf dem Gerät bleiben.
const localStatePrefixes = [
  'xc.account.',
  'xc.garmin.session.',
  'xc.giulia.installation.',
  // Profilnummern gelten nur auf einem Gerät; «Das bin ich» geht als
  // xc.giulia.mine.* mit.
  'xc.giulia.profile.',
  'xc.ui.',
  'xc.active',
  'xc.watch.',
  'xc.sync.',
];

bool isLocalStateKey(String key) =>
    localStatePrefixes.any((p) => key == p || key.startsWith(p));

/// Tabellen ohne Primärschlüssel: ihr fachlicher Schlüssel (der eindeutige
/// Index), verglichen mit `IS`, damit NULL gleich NULL ist.
const _naturalKeys = {
  'raw_sensor_sample': [
    'session_id',
    'sensor_id',
    'source_epoch',
    'device_time_us',
    'sequence',
  ],
  'derived_sample': [
    'session_id',
    'sensor_id',
    'source_epoch',
    'aligned_time_us',
  ],
};

class _Table {
  _Table(
    this.name,
    this.columns,
    this.key,
    this.hasPrimaryKey, {
    this.noUpdate = false,
    this.noDelete = false,
  });
  final String name;
  final List<String> columns;
  final List<String> key;
  final bool hasPrimaryKey;

  /// Ein Schema-Trigger verbietet UPDATE (RAISE): Zeilen sind
  /// Beobachtungen, die nie geändert werden. Eine vorhandene Zeile mit
  /// demselben Schlüssel ist dieselbe Beobachtung und bleibt, wie sie ist.
  final bool noUpdate;

  /// Ein Schema-Trigger verbietet DELETE (RAISE): Zeilen bleiben immer.
  final bool noDelete;
}

String _q(String id) => '"${id.replaceAll('"', '""')}"';

/// Ein Eintrag einer Änderungsdatei: Zeile [row] oder gelöscht (null).
class SyncRecord {
  const SyncRecord(this.table, this.key, this.row);
  final String table;
  final List<Object?> key;
  final Map<String, Object?>? row;
}

/// Was beim Ergänzen eines Profils immer beim Zielgerät bleibt: das Profil
/// selbst, Einstellungen, Ziele, Wochenplan, Tagesentscheidungen und daraus
/// berechnete Zustände. Ergänzt werden Beobachtungen: Aufzeichnungen, Tests,
/// Schwellen, Zonen, Puls, Check-ins.
const _mergeKeeps = {
  'app_state',
  'athlete',
  'athlete_consent',
  'athlete_model_snapshot',
  'athlete_profile',
  'athlete_state_current',
  'athlete_state_refresh_queue',
  'athlete_state_snapshot',
  'athlete_user_override',
  'audit_log',
  'coach_athlete_assignment',
  'coach_decision',
  'coach_decision_record',
  'coaching_mode',
  'female_athlete_profile',
  'membership',
  'planned_workout',
  'race_forecast_snapshot',
  'strava_sync_state',
  'sync_outbox',
  'team_athlete',
  'training_availability',
  'training_goal',
  'xc_coach_plan_day',
  'xc_scout_revision',
};

/// Massendaten, die eine Profil-Datei nicht mitnimmt und beim Ergänzen
/// übergeht: Rohwerte der Sensoren und daraus abgeleitete Zeitreihen
/// (Hunderttausende Zeilen, auf einem Handy zu viel). Aufzeichnungen,
/// Züge, Puls, Tests, Schwellen und Zonen kommen mit.
const _mergeBulk = {
  'derived_sample',
  'derived_sample_v28',
  'raw_sensor_frame',
  'raw_sensor_sample',
  'raw_sensor_sample_v28',
};

bool _bulkLine(String line) =>
    _mergeBulk.any((t) => line.startsWith('{"t":"$t"'));

/// Zeilen je Transaktion beim Ergänzen; dazwischen bleibt die App bedienbar.
int mergeChunkRows = 2000;

/// Kennung im Kopf einer Profil-Datei ([SyncLog.mergeProfile]).
const profileFileKind = 'xc.profile.v1';

/// Eine Profil-Datei kann auch als Änderung im Konto liegen (vom Server
/// dazugelegt): Ihr `schema` im Kopf ist dann [mergeSchemaBase] plus
/// Datenbank-Version. Ältere Apps halten sie für eine neuere Fassung und
/// spielen sie nicht als gewöhnliche Änderung ein; diese ergänzen sie.
const mergeSchemaBase = 1000000;

/// Ergebnis von [SyncLog.mergeProfile]: Quell-ID, neu dazugekommene Zeilen
/// je Tabelle, schon vorhandene (unverändert gelassene) Zeilen.
class ProfileMerge {
  const ProfileMerge(this.source, this.added, this.kept);
  final String source;
  final Map<String, int> added;
  final int kept;
  int get total => added.values.fold(0, (a, b) => a + b);
}

/// Ergebnis von [SyncLog.collect]: die Datei und was sie quittiert.
class CollectedBatch {
  CollectedBatch(this.bytes, this.entries, this.records);
  final Uint8List bytes;
  final List<(String, String, int)> entries;
  final int records;
}

class SyncLog {
  SyncLog(this.db);
  final Database db;

  static const metaTable = 'xc_sync_meta';
  static const changeTable = 'xc_sync_change';
  static const _prefix = 'xc_sync_t_';

  // ---------------------------------------------------------------- meta

  static void ensureMeta(Database db) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS $metaTable '
      '(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
  }

  String? meta(String key) {
    ensureMeta(db);
    final r = db.select('SELECT value FROM $metaTable WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  void setMeta(String key, String? value) {
    ensureMeta(db);
    if (value == null) {
      db.execute('DELETE FROM $metaTable WHERE key = ?', [key]);
    } else {
      db.execute(
        'INSERT INTO $metaTable(key, value) VALUES (?, ?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
        [key, value],
      );
    }
  }

  // ---------------------------------------------------------------- tables

  List<_Table> _tables() {
    final out = <_Table>[];
    // Unveränderlich-Schutz des Schemas (BEFORE UPDATE/DELETE … RAISE).
    final guarded = <String, Set<String>>{};
    for (final r in db.select(
      "SELECT tbl_name, sql FROM sqlite_master WHERE type = 'trigger' "
      "AND name NOT LIKE '$_prefix%' AND sql LIKE '%RAISE%'",
    )) {
      final sql = (r['sql'] as String? ?? '').toUpperCase().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      final kinds = guarded.putIfAbsent(r['tbl_name'] as String, () => {});
      if (sql.contains('BEFORE UPDATE')) kinds.add('u');
      if (sql.contains('BEFORE DELETE')) kinds.add('d');
    }
    for (final t in db.select(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'xc_sync_%' "
      'ORDER BY name',
    )) {
      final name = t['name'] as String;
      if (_localTables.contains(name)) continue;
      final info = db.select('PRAGMA table_info(${_q(name)})');
      final columns = [for (final c in info) c['name'] as String];
      final pk = [
        for (final c
            in info.where((c) => (c['pk'] as int) > 0).toList()
              ..sort((a, b) => (a['pk'] as int).compareTo(b['pk'] as int)))
          c['name'] as String,
      ];
      final kinds = guarded[name] ?? const <String>{};
      if (pk.isNotEmpty) {
        out.add(
          _Table(
            name,
            columns,
            pk,
            true,
            noUpdate: kinds.contains('u'),
            noDelete: kinds.contains('d'),
          ),
        );
      } else if (_naturalKeys[name] case final key?
          when key.every(columns.contains)) {
        out.add(
          _Table(
            name,
            columns,
            key,
            false,
            noUpdate: kinds.contains('u'),
            noDelete: kinds.contains('d'),
          ),
        );
      }
      // Ohne Schlüssel lässt sich eine Zeile nicht eindeutig abgleichen;
      // solche Tabellen gibt es im Schema nicht.
    }
    return out;
  }

  bool get installed => db.select(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
    [changeTable],
  ).isNotEmpty;

  /// Legt Protokolltabelle und Trigger an (idempotent; Tabellen, die eine
  /// Migration neu angelegt hat, bekommen ihre Trigger wieder).
  void install() {
    ensureMeta(db);
    // Protokoll einer früheren Fassung ohne Besitzer: neu anlegen.
    if (installed &&
        !db
            .select('PRAGMA table_info($changeTable)')
            .any((c) => c['name'] == 'owner')) {
      _dropTriggers();
      db.execute('DROP TABLE $changeTable');
    }
    db.execute(
      'CREATE TABLE IF NOT EXISTS $changeTable ('
      'tbl TEXT NOT NULL, pk TEXT NOT NULL, stamp INTEGER NOT NULL, '
      'owner TEXT NOT NULL, PRIMARY KEY (tbl, pk)) WITHOUT ROWID',
    );
    // Name → gespeicherter Text: ein Trigger einer älteren App-Fassung
    // (anderer Besitzer-Ausdruck) wird ersetzt, nicht stehen gelassen.
    final existing = {
      for (final r in db.select(
        "SELECT name, sql FROM sqlite_master WHERE type = 'trigger' "
        "AND name LIKE '$_prefix%'",
      ))
        r['name'] as String: r['sql'] as String? ?? '',
    };
    const stamp =
        "CAST((julianday('now') - 2440587.5) * 86400000000 AS INTEGER)";
    const guard =
        "(SELECT value FROM $metaTable WHERE key = 'applying') IS NOT '1'";
    db.execute('BEGIN');
    try {
      final wanted = <String>{};
      for (final t in _tables()) {
        String key(String row) =>
            'json_array(${t.key.map((c) => '$row.${_q(c)}').join(', ')})';
        String record(String row) =>
            'INSERT INTO $changeTable(tbl, pk, stamp, owner) '
            "VALUES ('${t.name}', ${key(row)}, $stamp, "
            '${ownerSql(t.name, t.columns, row)}) '
            'ON CONFLICT(tbl, pk) DO UPDATE SET stamp = excluded.stamp, '
            'owner = excluded.owner;';
        var when = guard;
        if (t.name == 'app_state') {
          // Gerätegebundene Schlüssel nie aufzeichnen.
          final local = localStatePrefixes
              .map(
                (p) =>
                    "NEW.key NOT LIKE '${p.replaceAll('_', r'\_')}%' ESCAPE '\\'",
              )
              .join(' AND ');
          when = '$guard AND $local';
        }
        final whenOld = when.replaceAll('NEW.', 'OLD.');
        final triggers = {
          '${_prefix}i_${t.name}':
              'AFTER INSERT ON ${_q(t.name)} WHEN $when BEGIN ${record('NEW')} END',
          '${_prefix}u_${t.name}':
              'AFTER UPDATE ON ${_q(t.name)} WHEN $when BEGIN '
              '${record('OLD')} ${record('NEW')} END',
          '${_prefix}d_${t.name}':
              'AFTER DELETE ON ${_q(t.name)} WHEN $whenOld BEGIN ${record('OLD')} END',
        };
        for (final MapEntry(:key, :value) in triggers.entries) {
          wanted.add(key);
          final create = 'CREATE TRIGGER ${_q(key)} $value';
          if (existing[key] != create) {
            db.execute('DROP TRIGGER IF EXISTS ${_q(key)}');
            db.execute(create);
          }
        }
      }
      // Tabellen, die nicht mehr abgeglichen werden: Trigger weg, offene
      // Einträge ebenso.
      for (final stale in existing.keys.toSet().difference(wanted)) {
        db.execute('DROP TRIGGER IF EXISTS ${_q(stale)}');
      }
      for (final t in _localTables) {
        db.execute('DELETE FROM $changeTable WHERE tbl = ?', [t]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Entfernt Trigger und Protokoll (Abmelden, Konto gelöscht).
  void uninstall() {
    _dropTriggers();
    db.execute('DROP TABLE IF EXISTS $changeTable');
    db.execute('DROP TABLE IF EXISTS $metaTable');
  }

  void _dropTriggers() {
    for (final r in db.select(
      "SELECT name FROM sqlite_master WHERE type = 'trigger' "
      "AND name LIKE '$_prefix%'",
    )) {
      db.execute('DROP TRIGGER IF EXISTS ${_q(r['name'] as String)}');
    }
  }

  /// Vergisst alle aufgezeichneten Änderungen (der Stand ist im Schnappschuss).
  void clear() {
    if (installed) db.execute('DELETE FROM $changeTable');
  }

  int get pending => installed
      ? db.select('SELECT count(*) AS n FROM $changeTable').first['n'] as int
      : 0;

  // ---------------------------------------------------------------- encode

  static Object? _encode(Object? v) => switch (v) {
    Uint8List b => {'b': base64Encode(b)},
    double d when d.isNaN || d.isInfinite => {'f': d.toString()},
    _ => v,
  };

  static Object? _decode(Object? v) => switch (v) {
    {'b': final String b} => base64Decode(b),
    {'f': final String f} => double.parse(f),
    _ => v,
  };

  // ---------------------------------------------------------------- collect

  /// Liest bis zu [maxBytes] (unkomprimiert) geänderte Zeilen als
  /// gzip-Datei. Null, wenn nichts offen ist.
  CollectedBatch? collect({
    required int schema,
    required String device,
    required String profile,
    int maxBytes = 16 * 1024 * 1024,
  }) {
    if (!installed) return null;
    final tables = {for (final t in _tables()) t.name: t};
    final lines = <String>[
      jsonEncode({'v': 1, 'schema': schema, 'device': device}),
    ];
    final entries = <(String, String, int)>[];
    var size = 0;
    var records = 0;
    for (final c in db.select(
      'SELECT tbl, pk, stamp, owner FROM $changeTable ORDER BY stamp',
    )) {
      final name = c['tbl'] as String;
      final pk = c['pk'] as String;
      entries.add((name, pk, c['stamp'] as int));
      // Zeilen eines anderen Profils verlassen das Gerät nie; quittieren.
      final owner = c['owner'] as String;
      if (owner != profile && owner != '') continue;
      final t = tables[name];
      if (t == null) continue; // Tabelle gibt es nicht mehr: quittieren.
      final key = jsonDecode(pk) as List<Object?>;
      final where = t.key.map((k) => '${_q(k)} IS ?').join(' AND ');
      final rows = db.select(
        'SELECT * FROM ${_q(name)} WHERE $where LIMIT 1',
        key,
      );
      final row = rows.isEmpty
          ? null
          : {for (final col in t.columns) col: _encode(rows.first[col])};
      final line = jsonEncode({'t': name, 'k': key, 'r': row});
      lines.add(line);
      records++;
      size += line.length;
      if (size >= maxBytes) break;
    }
    if (entries.isEmpty) return null;
    final bytes = Uint8List.fromList(
      gzip.encode(utf8.encode('${lines.join('\n')}\n')),
    );
    return CollectedBatch(bytes, entries, records);
  }

  /// Quittiert gesendete Einträge, die sich seither nicht geändert haben.
  void acknowledge(
    List<(String, String, int)> entries, {
    void Function()? afterAck,
  }) {
    final stmt = db.prepare(
      'DELETE FROM $changeTable WHERE tbl = ? AND pk = ? AND stamp = ?',
    );
    db.execute('BEGIN');
    try {
      for (final (t, k, s) in entries) {
        stmt.execute([t, k, s]);
      }
      afterAck?.call();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.dispose();
    }
  }

  // ---------------------------------------------------------------- snapshot

  /// Alle Zeilen von [profile] und die geteilten Stammdaten als Zeilen einer
  /// Änderungsdatei (ohne Kopfzeile), Tabelle für Tabelle. Läuft in einer
  /// Lesetransaktion des Aufrufers und hält nie mehr als eine Zeile.
  ///
  /// [observationsOnly]: nur, was [mergeProfile] ergänzt (Profil-Datei),
  /// ohne Einstellungen, Plan und geteilte Gerätewerte.
  Iterable<String> exportProfile(
    String profile, {
    bool observationsOnly = false,
  }) sync* {
    for (final t in _tables()) {
      if (observationsOnly &&
          (_mergeKeeps.contains(t.name) || _mergeBulk.contains(t.name))) {
        continue;
      }
      final stmt = db.prepare(
        'SELECT * FROM ${_q(t.name)} AS r '
        'WHERE ${ownerSql(t.name, t.columns, 'r')} IN (?, \'\')',
      );
      try {
        final cursor = stmt.selectCursor([profile]);
        while (cursor.moveNext()) {
          final row = cursor.current;
          // Gerätegebundene Werte (Konto-Adresse, Garmin-Sitzung …) gehören
          // weder in einen Schnappschuss noch in eine Profil-Datei.
          if (t.name == 'app_state' && isLocalStateKey(row['key'] as String)) {
            continue;
          }
          yield jsonEncode({
            't': t.name,
            'k': [for (final k in t.key) _encode(row[k])],
            'r': {for (final col in t.columns) col: _encode(row[col])},
          });
        }
      } finally {
        stmt.dispose();
      }
    }
  }

  /// Ersetzt alle Zeilen von [profile] durch [lines] (Zeilen einer
  /// Änderungsdatei, die erste ist der Kopf). Andere Profile bleiben, wie
  /// sie sind. Eine Transaktion: bricht etwas ab, bleibt alles beim Alten.
  /// [afterApply] läuft in derselben Transaktion.
  Future<int> replaceProfile(
    String profile,
    Stream<String> lines, {
    void Function()? afterApply,
  }) async {
    final tables = {for (final t in _tables()) t.name: t};
    var count = 0;
    db.execute('PRAGMA foreign_keys = OFF');
    db.execute('BEGIN IMMEDIATE');
    try {
      setMeta('applying', '1');
      // Kinder vor Eltern: ihr Besitzer hängt an der Elternzeile.
      final ordered = tables.values.toList()
        ..sort((a, b) {
          int rank(_Table t) {
            final sql = ownerSql(t.name, t.columns, 'r');
            return t.name == 'athlete'
                ? 2
                : sql.contains('SELECT')
                ? 0
                : 1;
          }

          return rank(a).compareTo(rank(b));
        });
      for (final t in ordered) {
        if (t.name == 'app_state') {
          // Gerätegebundene Werte bleiben, auch die dieses Profils.
          for (final r in db.select(
            'SELECT key FROM app_state AS r '
            'WHERE ${ownerSql(t.name, t.columns, 'r')} = ?',
            [profile],
          )) {
            final key = r['key'] as String;
            if (!isLocalStateKey(key)) {
              db.execute('DELETE FROM app_state WHERE key = ?', [key]);
            }
          }
          continue;
        }
        // Unlöschbare Beobachtungen bleiben; dieselben Zeilen vom Konto
        // werden beim Einspielen übersprungen.
        if (t.noDelete) continue;
        db.execute(
          'DELETE FROM ${_q(t.name)} AS r '
          'WHERE ${ownerSql(t.name, t.columns, 'r')} = ?',
          [profile],
        );
      }
      var first = true;
      await for (final line in lines) {
        if (first) {
          first = false;
          continue;
        }
        if (line.isEmpty) continue;
        final m = jsonDecode(line) as Map<String, Object?>;
        final row = m['r'] as Map<String, Object?>?;
        final record = SyncRecord(
          m['t'] as String,
          [for (final k in m['k'] as List) _decode(k)],
          row == null
              ? null
              : {for (final e in row.entries) e.key: _decode(e.value)},
        );
        if (_upsert(tables, record, null)) count++;
      }
      setMeta('applying', null);
      afterApply?.call();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      db.execute('PRAGMA foreign_keys = ON');
    }
    return count;
  }

  /// Ergänzt Profil [target] um die Zeilen einer Profil-Datei (erste Zeile
  /// Kopf mit `profile`, die Quell-ID). Nur was hier fehlt, kommt dazu:
  /// vorhandene Zeilen bleiben, wie sie sind, ebenso alles in
  /// [_mergeKeeps] (Profil, Einstellungen, Plan). Die Quell-ID wird zu
  /// [target].
  /// Ist das Gerät mit einem Konto verbunden, zeichnen die Trigger die neuen
  /// Zeilen auf, sodass sie mit dem nächsten Abgleich ins Konto gehen.
  /// Eine Transaktion: bricht etwas ab, bleibt alles beim Alten.
  ///
  /// Ein Stufentest, den [target] am selben Tag mit demselben Protokoll
  /// schon hat (auf beiden Geräten eingetragen), kommt nicht doppelt; seine
  /// Stufen, Laktatwerte und Schwellen auch nicht. Dafür liest es die Datei
  /// zweimal ([lines] liefert sie jedes Mal von vorn).
  ///
  /// [record] false: die neuen Zeilen nicht fürs Konto aufzeichnen (sie
  /// kamen vom Konto). [afterApply] läuft in derselben Transaktion.
  Future<ProfileMerge> mergeProfile(
    String target,
    Stream<String> Function() lines, {
    bool record = true,
    void Function()? afterApply,
  }) async {
    final tables = {for (final t in _tables()) t.name: t};
    final sameTest = <Object?>{};
    var head = true;
    var seen = 0;
    await for (final line in lines()) {
      if (line.isEmpty) continue;
      if (head) {
        head = false;
        continue;
      }
      if (++seen % mergeChunkRows == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      // Zeilen beginnen mit {"t":"<tabelle>": billig vorsortieren.
      if (!line.startsWith('{"t":"performance_test"')) continue;
      final m = jsonDecode(line) as Map<String, Object?>;
      if (m['t'] != 'performance_test') continue;
      final r = m['r'] as Map<String, Object?>?;
      final at = r?['started_at_utc_us'];
      if (r == null || at is! int) continue;
      const day = 86400000000;
      final start = at ~/ day * day;
      if (db.select(
        'SELECT 1 FROM performance_test WHERE athlete_id = ? AND protocol IS ? '
        'AND started_at_utc_us >= ? AND started_at_utc_us < ? AND id <> ?',
        [target, r['protocol'], start, start + day, r['id']],
      ).isNotEmpty) {
        sameTest.add(r['id']);
      }
    }
    var source = '';
    var first = true;
    final added = <String, int>{};
    var kept = 0;

    // In Stücken von [mergeChunkRows] Zeilen, jedes in einer eigenen,
    // kurzen Transaktion ohne Unterbrechung; dazwischen kommt die Oberfläche
    // zum Zug. Ergänzen ist wiederholbar (nur Fehlendes kommt dazu): bricht
    // es ab, holt der nächste Lauf den Rest nach.
    void apply(List<String> chunk, {required bool last}) {
      db.execute('PRAGMA foreign_keys = OFF');
      db.execute('BEGIN IMMEDIATE');
      try {
        if (!record) setMeta('applying', '1');
        for (final line in chunk) {
          final m = jsonDecode(line) as Map<String, Object?>;
          if (first) {
            first = false;
            final profile = m['profile'];
            if (m['kind'] != profileFileKind || profile is! String) {
              throw const FormatException('keine Profil-Datei');
            }
            source = profile;
            continue;
          }
          final t = tables[m['t']];
          final raw = m['r'] as Map<String, Object?>?;
          if (t == null || raw == null) continue;
          if (_mergeKeeps.contains(t.name) || _mergeBulk.contains(t.name)) {
            continue;
          }
          if (sameTest.isNotEmpty &&
              (sameTest.contains(
                    t.name == 'performance_test' ? raw['id'] : null,
                  ) ||
                  sameTest.contains(raw['test_id']) ||
                  sameTest.contains(raw['derived_from_test_id']))) {
            kept++;
            continue;
          }
          Object? map(Object? v) => v == source ? target : _decode(v);
          final row = {for (final e in raw.entries) e.key: map(e.value)};
          final key = [for (final k in t.key) row[k]];
          final where = t.key.map((k) => '${_q(k)} IS ?').join(' AND ');
          if (db
              .select('SELECT 1 FROM ${_q(t.name)} WHERE $where', key)
              .isNotEmpty) {
            kept++;
            continue;
          }
          final cols = [
            for (final c in t.columns)
              if (row.containsKey(c)) c,
          ];
          db.execute(
            'INSERT OR IGNORE INTO ${_q(t.name)}(${cols.map(_q).join(', ')}) '
            'VALUES (${List.filled(cols.length, '?').join(', ')})',
            [for (final c in cols) row[c]],
          );
          if (db.updatedRows > 0) {
            added.update(t.name, (n) => n + 1, ifAbsent: () => 1);
          } else {
            kept++;
          }
        }
        if (last) {
          if (first) throw const FormatException('leere Profil-Datei');
          afterApply?.call();
        }
        if (!record) setMeta('applying', null);
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      } finally {
        db.execute('PRAGMA foreign_keys = ON');
      }
    }

    var chunk = <String>[];
    await for (final line in lines()) {
      if (line.isEmpty) continue;
      if (!first && _bulkLine(line)) {
        // Massendaten: nicht einmal dekodieren, nur der Oberfläche Luft lassen.
        if (++seen % (mergeChunkRows * 10) == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        continue;
      }
      chunk.add(line);
      if (chunk.length >= mergeChunkRows) {
        apply(chunk, last: false);
        chunk = <String>[];
        await Future<void>.delayed(Duration.zero);
      }
    }
    apply(chunk, last: true);
    return ProfileMerge(source, added, kept);
  }

  // ---------------------------------------------------------------- apply

  /// Zeilen einer gzip-Datei, ohne sie ganz zu entpacken.
  static Stream<String> gzipLines(List<int> gz) {
    const step = 1 << 16;
    return Stream.fromIterable([
          for (var i = 0; i < gz.length; i += step)
            gz.sublist(i, i + step < gz.length ? i + step : gz.length),
        ])
        .transform(gzip.decoder)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
  }

  /// Nur der Kopf einer Änderungsdatei.
  static Future<Map<String, Object?>> batchHeader(List<int> gz) async =>
      jsonDecode(await gzipLines(gz).first) as Map<String, Object?>;

  static (Map<String, Object?>, List<SyncRecord>) decodeBatch(List<int> gz) {
    final text = utf8.decode(gzip.decode(gz));
    final lines = const LineSplitter().convert(text);
    if (lines.isEmpty) throw const FormatException('leere Änderungsdatei');
    final header = jsonDecode(lines.first) as Map<String, Object?>;
    final records = <SyncRecord>[];
    for (final line in lines.skip(1)) {
      if (line.isEmpty) continue;
      final m = jsonDecode(line) as Map<String, Object?>;
      final row = m['r'] as Map<String, Object?>?;
      records.add(
        SyncRecord(
          m['t'] as String,
          (m['k'] as List).cast<Object?>(),
          row == null
              ? null
              : {for (final e in row.entries) e.key: _decode(e.value)},
        ),
      );
    }
    return (header, records);
  }

  /// Spielt die Änderungen eines anderen Geräts in einer Transaktion ein.
  /// [afterApply] läuft in derselben Transaktion (Abgleichstand speichern).
  /// Gibt zurück, welche Tabellen betroffen waren.
  Set<String> apply(List<SyncRecord> records, {void Function()? afterApply}) {
    try {
      return _apply(records, afterApply, foreignKeys: true);
    } on SqliteException catch (e) {
      // Eine Datei eines konsistenten Geräts; scheitert nur die Reihenfolge
      // der Fremdschlüssel, wird ohne Prüfung eingespielt.
      if (e.extendedResultCode != 787) rethrow;
      db.execute('PRAGMA foreign_keys = OFF');
      try {
        return _apply(records, afterApply, foreignKeys: false);
      } finally {
        db.execute('PRAGMA foreign_keys = ON');
      }
    }
  }

  Set<String> _apply(
    List<SyncRecord> records,
    void Function()? afterApply, {
    required bool foreignKeys,
  }) {
    final tables = {for (final t in _tables()) t.name: t};
    final touched = <String>{};
    db.execute('BEGIN IMMEDIATE');
    try {
      if (foreignKeys) db.execute('PRAGMA defer_foreign_keys = ON');
      setMeta('applying', '1');
      // Hier noch nicht gesendete Änderungen sind neuer als die eines
      // anderen Geräts: sie gewinnen und gehen gleich danach hinaus.
      final pendingHere = installed
          ? db.prepare('SELECT 1 FROM $changeTable WHERE tbl = ? AND pk = ?')
          : null;
      for (final r in records) {
        if (_upsert(tables, r, pendingHere)) touched.add(r.table);
      }
      pendingHere?.dispose();
      setMeta('applying', null);
      afterApply?.call();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return touched;
  }

  /// Spielt eine Zeile ein; false, wenn sie übersprungen wurde.
  bool _upsert(
    Map<String, _Table> tables,
    SyncRecord r,
    PreparedStatement? pendingHere,
  ) {
    final t = tables[r.table];
    if (t == null || r.key.length != t.key.length) return false;
    if (pendingHere != null &&
        pendingHere.select([r.table, jsonEncode(r.key)]).isNotEmpty) {
      return false;
    }
    if (t.name == 'app_state' &&
        r.key.first is String &&
        isLocalStateKey(r.key.first as String)) {
      return false;
    }
    final where = t.key.map((k) => '${_q(k)} IS ?').join(' AND ');
    final row = r.row;
    if (row == null) {
      if (t.noDelete) return false;
      db.execute('DELETE FROM ${_q(t.name)} WHERE $where', r.key);
      return true;
    }
    if (t.noUpdate || t.noDelete) {
      // Unveränderlich: nur einfügen, was hier noch fehlt.
      if (db
          .select('SELECT 1 FROM ${_q(t.name)} WHERE $where', r.key)
          .isNotEmpty) {
        return false;
      }
    }
    // Spalten einer älteren App-Version fehlen hier: Standardwert.
    final cols = [
      for (final c in t.columns)
        if (row.containsKey(c)) c,
    ];
    final values = [for (final c in cols) row[c]];
    final names = cols.map(_q).join(', ');
    final marks = List.filled(cols.length, '?').join(', ');
    if (!t.hasPrimaryKey) {
      db.execute('DELETE FROM ${_q(t.name)} WHERE $where', r.key);
      db.execute('INSERT INTO ${_q(t.name)}($names) VALUES ($marks)', values);
      return true;
    }
    final updates = [
      for (final c in cols)
        if (!t.key.contains(c)) '${_q(c)} = excluded.${_q(c)}',
    ];
    try {
      db.execute(
        'INSERT INTO ${_q(t.name)}($names) VALUES ($marks) '
        'ON CONFLICT(${t.key.map(_q).join(', ')}) DO '
        '${updates.isEmpty ? 'NOTHING' : 'UPDATE SET ${updates.join(', ')}'}',
        values,
      );
    } on SqliteException catch (e) {
      // Ein anderer eindeutiger Schlüssel ist belegt: der Stand des
      // Kontos gewinnt, die widersprechende Zeile weicht.
      if (e.extendedResultCode != 2067) rethrow;
      if (t.noUpdate || t.noDelete) return false;
      db.execute(
        'INSERT OR REPLACE INTO ${_q(t.name)}($names) VALUES ($marks)',
        values,
      );
    }
    return true;
  }

  /// Zeichnet alle Einträge von [records] als eigene Änderungen auf, z. B.
  /// zurückgestellte Änderungen nach dem Neuladen vom Konto.
  void replayAsLocal(List<SyncRecord> records) {
    // Ohne Schutzschalter: die Trigger nehmen jede Zeile ins Protokoll.
    final saved = meta('applying');
    setMeta('applying', null);
    try {
      _applyRecorded(records);
    } finally {
      if (saved != null) setMeta('applying', saved);
    }
  }

  void _applyRecorded(List<SyncRecord> records) {
    db.execute('PRAGMA foreign_keys = OFF');
    try {
      final tables = {for (final t in _tables()) t.name: t};
      db.execute('BEGIN IMMEDIATE');
      try {
        for (final r in records) {
          final t = tables[r.table];
          if (t == null) continue;
          final where = t.key.map((k) => '${_q(k)} IS ?').join(' AND ');
          final row = r.row;
          if (t.noUpdate || t.noDelete) {
            final exists = db
                .select('SELECT 1 FROM ${_q(t.name)} WHERE $where', r.key)
                .isNotEmpty;
            if (exists || row == null) continue;
          } else {
            db.execute('DELETE FROM ${_q(t.name)} WHERE $where', r.key);
            if (row == null) continue;
          }
          final cols = [
            for (final c in t.columns)
              if (row.containsKey(c)) c,
          ];
          db.execute(
            'INSERT OR REPLACE INTO ${_q(t.name)}(${cols.map(_q).join(', ')}) '
            'VALUES (${List.filled(cols.length, '?').join(', ')})',
            [for (final c in cols) row[c]],
          );
        }
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    } finally {
      db.execute('PRAGMA foreign_keys = ON');
    }
  }
}
