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
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

/// Tabellen, die nur dieses Gerät betreffen.
const _localTables = {'sync_outbox', 'athlete_state_refresh_queue'};

/// `app_state`-Schlüssel, die auf dem Gerät bleiben.
const localStatePrefixes = [
  'xc.account.',
  'xc.garmin.session.',
  'xc.giulia.installation.',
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
  _Table(this.name, this.columns, this.key, this.hasPrimaryKey);
  final String name;
  final List<String> columns;
  final List<String> key;
  final bool hasPrimaryKey;
}

String _q(String id) => '"${id.replaceAll('"', '""')}"';

/// Ein Eintrag einer Änderungsdatei: Zeile [row] oder gelöscht (null).
class SyncRecord {
  const SyncRecord(this.table, this.key, this.row);
  final String table;
  final List<Object?> key;
  final Map<String, Object?>? row;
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
      if (pk.isNotEmpty) {
        out.add(_Table(name, columns, pk, true));
      } else if (_naturalKeys[name] case final key?
          when key.every(columns.contains)) {
        out.add(_Table(name, columns, key, false));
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
    db.execute(
      'CREATE TABLE IF NOT EXISTS $changeTable ('
      'tbl TEXT NOT NULL, pk TEXT NOT NULL, stamp INTEGER NOT NULL, '
      'PRIMARY KEY (tbl, pk)) WITHOUT ROWID',
    );
    final existing = {
      for (final r in db.select(
        "SELECT name FROM sqlite_master WHERE type = 'trigger' "
        "AND name LIKE '$_prefix%'",
      ))
        r['name'] as String,
    };
    const stamp =
        "CAST((julianday('now') - 2440587.5) * 86400000000 AS INTEGER)";
    const guard =
        "(SELECT value FROM $metaTable WHERE key = 'applying') IS NOT '1'";
    db.execute('BEGIN');
    try {
      for (final t in _tables()) {
        String key(String row) =>
            'json_array(${t.key.map((c) => '$row.${_q(c)}').join(', ')})';
        String record(String row) =>
            'INSERT INTO $changeTable(tbl, pk, stamp) '
            "VALUES ('${t.name}', ${key(row)}, $stamp) "
            'ON CONFLICT(tbl, pk) DO UPDATE SET stamp = excluded.stamp;';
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
          if (!existing.contains(key)) {
            db.execute('CREATE TRIGGER ${_q(key)} $value');
          }
        }
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Entfernt Trigger und Protokoll (Abmelden, Konto gelöscht).
  void uninstall() {
    for (final r in db.select(
      "SELECT name FROM sqlite_master WHERE type = 'trigger' "
      "AND name LIKE '$_prefix%'",
    )) {
      db.execute('DROP TRIGGER IF EXISTS ${_q(r['name'] as String)}');
    }
    db.execute('DROP TABLE IF EXISTS $changeTable');
    db.execute('DROP TABLE IF EXISTS $metaTable');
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
      'SELECT tbl, pk, stamp FROM $changeTable ORDER BY stamp',
    )) {
      final name = c['tbl'] as String;
      final pk = c['pk'] as String;
      entries.add((name, pk, c['stamp'] as int));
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

  // ---------------------------------------------------------------- apply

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
        final t = tables[r.table];
        if (t == null || r.key.length != t.key.length) continue;
        if (pendingHere != null &&
            pendingHere.select([r.table, jsonEncode(r.key)]).isNotEmpty) {
          continue;
        }
        if (t.name == 'app_state' &&
            r.key.first is String &&
            isLocalStateKey(r.key.first as String)) {
          continue;
        }
        touched.add(t.name);
        final where = t.key.map((k) => '${_q(k)} IS ?').join(' AND ');
        final row = r.row;
        if (row == null) {
          db.execute('DELETE FROM ${_q(t.name)} WHERE $where', r.key);
          continue;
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
          db.execute(
            'INSERT INTO ${_q(t.name)}($names) VALUES ($marks)',
            values,
          );
          continue;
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
          db.execute(
            'INSERT OR REPLACE INTO ${_q(t.name)}($names) VALUES ($marks)',
            values,
          );
        }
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
          db.execute('DELETE FROM ${_q(t.name)} WHERE $where', r.key);
          if (row == null) continue;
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
