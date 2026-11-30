// XC-GATE-1 · Das Release-Gate gegen die echte Historie: jede Zusage am
// sichtbaren Plan jedes Profils, einmal mit den gespeicherten Einstellungen
// und einmal wie nach einer frischen Installation (Historie da, keine
// Einstellungen). Läuft nur mit XC_GATE_DB, einer KOPIE der Coach-Datenbank;
// die Kopie wird verändert. Rohdaten verlassen den Rechner nicht, der
// Bericht (XC_GATE_OUT) enthält nur Zusagen, Wochen und Minuten.
//
//   XC_GATE_DB=/tmp/xc-gate.db flutter test test/gate/real_gate_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/coach_store.dart';

import 'promises.dart';

void main() {
  final path = Platform.environment['XC_GATE_DB'];
  test(
    'Zusagen halten mit echter Historie',
    () {
      final s = CoachStore(GiuliaDatabase.open(path!));
      addTearDown(s.db.dispose);
      final report = StringBuffer('# Release-Gate, echte Historie\n\n');
      final broken = <String>[];
      final athletes = [
        for (final a in s.athletes)
          if (s.storage.loadNormalizedSessions(a.id, limit: 1).isNotEmpty) a,
      ];
      expect(athletes, isNotEmpty, reason: 'keine Profile mit Historie');
      for (final a in athletes) {
        for (final fresh in [false, true]) {
          if (fresh) resetToFreshInstall(s, a.id);
          final label =
              '${a.name}, ${fresh ? 'frisch installiert' : 'eigene Einstellungen'}';
          final log = StringBuffer();
          final b = checkPromises(s, a.id, log: log);
          report
            ..writeln(
              '## $label: ${b.isEmpty ? 'alle Zusagen gehalten' : '${b.length} gebrochen'}',
            )
            ..writeln();
          // XC-GATE-2: a device switched off by hand although the history
          // uses it – the athlete decides, the report says it up front.
          final sessions = s.equipmentSessions(a.id);
          for (final e in s.equipmentSettings(a.id).explicit.entries) {
            if (!e.value && (sessions[e.key] ?? 0) > 0) {
              report.writeln(
                '> Hinweis: ${e.key.label} ist in den Einstellungen '
                'ausgeschaltet, die Historie nutzt sie an ${sessions[e.key]} '
                'Tagen. Der Plan hält sich an die Einstellung.\n',
              );
            }
          }
          report
            ..writeln('```')
            ..write(log)
            ..writeln('```')
            ..writeln();
          for (final x in b) {
            broken.add('$label · $x');
            report.writeln('- $x');
          }
        }
      }
      final out = Platform.environment['XC_GATE_OUT'];
      if (out != null) File(out).writeAsStringSync(report.toString());
      expect(broken, isEmpty, reason: broken.join('\n'));
    },
    skip: path == null ? 'XC_GATE_DB nicht gesetzt' : false,
  );
}
