/// Einstellungen › Daten sichern & übertragen (XC-SICHERUNG-1).
///
/// Neues iPhone oder Mac → iPhone: auf dem alten Gerät eine Sicherung
/// erstellen, auf dem neuen einlesen. Vor dem Ersetzen zeigt die Seite, was
/// auf dem Gerät ist und was in der Datei ist, und fragt nach.
library;

import 'package:clock/clock.dart';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'archive_backup.dart';
import 'coach_store.dart';
import 'device_storage.dart';
import 'keep_awake.dart';
import 'profile_transfer.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

/// «Jan, Karina · 1412 Aufzeichnungen · 3 Stufentests · zuletzt 29.11.2026»
String describeArchive(ArchiveSummary s) {
  final last = s.lastSession;
  return [
    if (s.profiles.isNotEmpty) s.profiles.join(', '),
    '${s.sessions} ${s.sessions == 1 ? 'Aufzeichnung' : 'Aufzeichnungen'}',
    '${s.tests} ${s.tests == 1 ? 'Stufentest' : 'Stufentests'}',
    if (last != null) 'zuletzt ${last.day}.${last.month}.${last.year}',
  ].join(' · ');
}

String _size(int bytes) => bytes >= 1024 * 1024
    ? '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB'
    : '${(bytes / 1024).ceil()} KB';

class BackupPage extends StatefulWidget {
  const BackupPage({
    super.key,
    required this.store,
    required this.athlete,
    required this.archivePath,
    required this.onReplace,
  });

  final CoachStore store;

  /// Das gerade gewählte Profil: wird als Datei geteilt bzw. ergänzt.
  final String athlete;
  final String archivePath;

  /// Schließt das Archiv, tauscht es gegen die geprüfte Kopie und startet
  /// die App mit den eingelesenen Daten neu.
  final Future<void> Function(StagedImport staged) onReplace;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool busy = false;
  String message = '';
  bool failed = false;
  String step = '';
  double? fraction;

  void _progress(String s, double? f) {
    if (mounted) {
      setState(() {
        step = s;
        fraction = f;
      });
    }
  }

  /// Bricht vor dem Schreiben ab, wenn das Gerät meldet, dass [needed]
  /// Bytes nicht frei sind.
  Future<void> _ensureSpace(int needed) async {
    final free = await DeviceStorage.freeBytes();
    if (free != null && free < needed) {
      throw BackupRejected(
        'Zu wenig freier Speicher: nötig sind etwa ${_size(needed)}, frei '
        'sind ${_size(free)}. Es wurde nichts geändert. Bitte Platz '
        'schaffen (Einstellungen › Allgemein › iPhone-Speicher) und erneut '
        'versuchen.',
      );
    }
  }

  String get _directory => File(widget.archivePath).parent.path;
  File get _previous => File('$_directory/$previousArchiveFileName');

  ArchiveSummary _here() => summarizeArchive(
    widget.store.db,
    bytes: File(widget.archivePath).existsSync()
        ? File(widget.archivePath).lengthSync()
        : 0,
  );

  Future<void> _run(Future<String> Function() action) async {
    setState(() {
      busy = true;
      message = '';
      failed = false;
      step = '';
      fraction = null;
    });
    try {
      // Große Archive brauchen eine Weile; das Telefon soll dabei nicht
      // sperren und die App anhalten.
      final result = await KeepAwake.during(action);
      if (mounted) setState(() => message = result);
    } on BackupRejected catch (e) {
      if (mounted) {
        setState(() {
          message = e.message;
          failed = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          message = 'Das hat nicht geklappt: $e';
          failed = true;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String> _export(BuildContext anchor) async {
    final name = backupFileName(clock.now());
    final desktop = !(Platform.isIOS || Platform.isAndroid);
    String destination;
    if (desktop) {
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'XC Ski Coach Sicherung',
            extensions: [backupExtension],
          ),
        ],
      );
      if (location == null) return '';
      destination = location.path;
    } else {
      final temp = await getTemporaryDirectory();
      // Ältere Sicherungen aus früheren Weitergaben nicht ansammeln.
      for (final old in temp.listSync().whereType<File>()) {
        if (old.path.endsWith('.$backupExtension')) old.deleteSync();
      }
      destination = '${temp.path}/$name';
    }
    // Schnappschuss (so groß wie das Archiv) plus komprimierte Datei.
    final archive = File(widget.archivePath).lengthSync();
    await _ensureSpace(archive + archive ~/ 3 + 100 * 1024 * 1024);
    final summary = await writeBackupInBackground(
      widget.archivePath,
      destination,
      _progress,
    );
    if (desktop) {
      return 'Gesichert: ${describeArchive(summary)} (${_size(summary.bytes)}). '
          'Per AirDrop oder iCloud Drive aufs iPhone bringen und dort '
          '«Sicherung einlesen» wählen.';
    }
    if (!anchor.mounted) return '';
    final box = anchor.findRenderObject() as RenderBox?;
    final result = await Share.shareXFiles(
      [XFile(destination, mimeType: 'application/octet-stream')],
      subject: name,
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    );
    if (result.status == ShareResultStatus.dismissed) {
      return 'Abgebrochen. Es wurde nichts weitergegeben.';
    }
    return 'Sicherung weitergegeben: ${describeArchive(summary)} '
        '(${_size(summary.bytes)}).';
  }

  Future<String> _import() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'XC Ski Coach Sicherung',
          extensions: [backupExtension],
          mimeTypes: ['application/octet-stream'],
          uniformTypeIdentifiers: ['public.data'],
        ),
      ],
    );
    if (file == null) return '';
    try {
      return await _replaceWith(file.path, fromBackup: true);
    } finally {
      // iOS legt eine Kopie der gewählten Datei im App-Temp-Ordner ab; die
      // Datei des Nutzers (Mac, Dateien-App) bleibt unberührt.
      if (Platform.isIOS || Platform.isAndroid) {
        final temp = [
          Directory.systemTemp.path,
          (await getTemporaryDirectory()).path,
        ];
        final copy = File(file.path);
        if (temp.any(file.path.startsWith) && copy.existsSync()) {
          copy.deleteSync();
        }
      }
    }
  }

  Future<String> _replaceWith(String source, {required bool fromBackup}) async {
    await _ensureSpace(importSpaceNeeded(source, widget.archivePath));
    final staged = await stageImportInBackground(source, _directory, _progress);
    _progress('', null);
    if (!mounted) {
      staged.discard();
      return '';
    }
    final ok = await _confirm(staged.summary, fromBackup: fromBackup);
    if (ok != true || !mounted) {
      staged.discard();
      return 'Nichts geändert.';
    }
    final replace = widget.onReplace;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await replace(staged);
    return '';
  }

  String get _profileName =>
      widget.store.db.raw.select('SELECT name FROM athlete WHERE id = ?', [
            widget.athlete,
          ]).firstOrNull?['name']
          as String? ??
      'Profil';

  Future<String> _shareProfile(BuildContext anchor) async {
    final name = profileFileName(_profileName, DateTime.now());
    final desktop = !(Platform.isIOS || Platform.isAndroid);
    String destination;
    if (desktop) {
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'XC-Profil', extensions: [profileFileExtension]),
        ],
      );
      if (location == null) return '';
      destination = location.path;
    } else {
      final temp = await getTemporaryDirectory();
      for (final old in temp.listSync().whereType<File>()) {
        if (old.path.endsWith('.$profileFileExtension')) old.deleteSync();
      }
      destination = '${temp.path}/$name';
    }
    _progress('Profil wird geschrieben', null);
    final summary = summarizeProfile(widget.store.db, widget.athlete);
    writeProfileFile(widget.store.db.raw, widget.athlete, destination);
    final size = _size(File(destination).lengthSync());
    final what =
        '$_profileName · ${summary.sessions} Aufzeichnungen · '
        '${summary.tests} Stufentests ($size)';
    if (desktop) {
      return 'Gespeichert: $what. Auf dem anderen Gerät im selben Profil '
          '«Profil-Datei ergänzen» wählen.';
    }
    if (!anchor.mounted) return '';
    final box = anchor.findRenderObject() as RenderBox?;
    final result = await Share.shareXFiles(
      [XFile(destination, mimeType: 'application/octet-stream')],
      subject: name,
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    );
    if (result.status == ShareResultStatus.dismissed) {
      return 'Abgebrochen. Es wurde nichts weitergegeben.';
    }
    return 'Profil weitergegeben: $what.';
  }

  Future<String> _mergeProfile() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'XC-Profil',
          extensions: [profileFileExtension],
          mimeTypes: ['application/octet-stream'],
          uniformTypeIdentifiers: ['public.data'],
        ),
      ],
    );
    if (file == null) return '';
    final header = await readProfileHeader(file.path);
    if (!mounted) return '';
    final target = _profileName;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Profil-Datei ergänzen?'),
        content: Text(
          'Aus der Datei «${header.name}» kommen Aufzeichnungen, Stufentests, '
          'Schwellen, Zonen und Puls dazu, die im Profil «$target» noch '
          'fehlen. Nichts wird ersetzt oder gelöscht: Profil, Einstellungen, '
          'Ziele und Plan auf diesem Gerät bleiben, wie sie sind.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            key: const ValueKey('profile-merge-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Ergänzen'),
          ),
        ],
      ),
    );
    if (ok != true) return 'Nichts geändert.';
    final before = summarizeProfile(widget.store.db, widget.athlete);
    _progress('Profil wird ergänzt', null);
    final merge = await mergeProfileFile(
      widget.store.db.raw,
      file.path,
      widget.athlete,
    );
    final after = summarizeProfile(widget.store.db, widget.athlete);
    if (merge.total == 0) {
      return 'Nichts Neues: alles aus der Datei war schon da.';
    }
    final sessions = after.sessions - before.sessions;
    final tests = after.tests - before.tests;
    return 'Ergänzt: $sessions Aufzeichnungen, $tests Stufentests '
        '(${merge.total} Einträge). Mit Konto gehen sie beim nächsten '
        'Abgleich mit.';
  }

  Future<bool?> _confirm(ArchiveSummary incoming, {required bool fromBackup}) {
    final here = _here();
    return showDialog<bool>(
      context: context,
      builder: (dialog) {
        final c = XcColors.of(dialog);
        Widget block(String label, ArchiveSummary s) => Padding(
          padding: const EdgeInsets.only(bottom: Gap.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: XcType.small(c)),
              const SizedBox(height: 2),
              Text(describeArchive(s), style: XcType.body(c)),
            ],
          ),
        );
        return AlertDialog(
          title: Text(
            fromBackup
                ? 'Sicherung einlesen?'
                : 'Vorherigen Stand zurückholen?',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                block(
                  fromBackup ? 'In der Sicherung' : 'Vorheriger Stand',
                  incoming,
                ),
                block('Jetzt auf diesem Gerät (wird ersetzt)', here),
                const SizedBox(height: Gap.s),
                Text(
                  'Der jetzige Stand bleibt als «vorheriger Stand» auf dem '
                  'Gerät und lässt sich hier zurückholen. Garmin danach unter '
                  'Einstellungen › Garmin Connect neu verbinden.',
                  style: XcType.small(c),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              key: const ValueKey('backup-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Ersetzen'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final here = _here();
    final previous = _previous.existsSync();
    final desktop = !(Platform.isIOS || Platform.isAndroid);
    return PopScope(
      canPop: !busy,
      child: XcSettingsPage(
        title: 'Daten sichern & übertragen',
        intro:
            'Mit Konto (Einstellungen › Konto & Abgleich) gleichen sich alle '
            'Geräte von selbst ab. Ohne Konto liegen die Daten nur hier: für '
            'ein neues iPhone eine Sicherung erstellen und dort einlesen. '
            'Das geht auch vom Mac aufs iPhone.',
        children: [
          XcSection(
            title: 'Auf diesem Gerät',
            children: [
              XcSettingTile(
                icon: Icons.inventory_2_outlined,
                title: describeArchive(here),
                value: _size(here.bytes),
              ),
            ],
          ),
          XcSection(
            title: 'Sichern',
            footer:
                'Enthält Profile, Trainingsbuch, Laktattests, Ziele, '
                'Trainingswoche, Tagesentscheidungen, Check-ins und '
                'Einstellungen. Die Garmin-Anmeldung ist nicht dabei.',
            children: [
              Builder(
                builder: (anchor) => XcSettingTile(
                  key: const ValueKey('backup-export'),
                  icon: Icons.ios_share_outlined,
                  title: 'Sicherung erstellen',
                  value: desktop
                      ? 'Als Datei speichern, dann per AirDrop aufs iPhone'
                      : 'Per AirDrop, Dateien oder Mail weitergeben',
                  onTap: busy ? null : () => _run(() => _export(anchor)),
                ),
              ),
            ],
          ),
          XcSection(
            title: 'Einlesen',
            footer:
                'Ersetzt alle Daten auf diesem Gerät durch die Sicherung. '
                'Vorher siehst du, was drin ist, und bestätigst. Danach '
                'Garmin neu verbinden.',
            children: [
              XcSettingTile(
                key: const ValueKey('backup-import'),
                icon: Icons.download_outlined,
                title: 'Sicherung einlesen',
                value: 'Datei aus Dateien, iCloud Drive oder AirDrop wählen',
                onTap: busy ? null : () => _run(_import),
              ),
              if (previous)
                XcSettingTile(
                  key: const ValueKey('backup-previous'),
                  icon: Icons.history,
                  title: 'Vorherigen Stand zurückholen',
                  value: 'Der Stand vor dem letzten Einlesen',
                  onTap: busy
                      ? null
                      : () => _run(
                          () => _replaceWith(_previous.path, fromBackup: false),
                        ),
                ),
            ],
          ),
          XcSection(
            title: 'Profil weitergeben',
            footer:
                'Für ein Gerät, das schon eigene Daten hat: Das Profil kommt '
                'als Datei hinüber und ergänzt dort nur, was fehlt. Nichts '
                'wird ersetzt. Gilt für das gerade gewählte Profil.',
            children: [
              Builder(
                builder: (anchor) => XcSettingTile(
                  key: const ValueKey('profile-share'),
                  icon: Icons.person_outline,
                  title: 'Profil als Datei teilen',
                  value: _profileName,
                  onTap: busy ? null : () => _run(() => _shareProfile(anchor)),
                ),
              ),
              XcSettingTile(
                key: const ValueKey('profile-merge'),
                icon: Icons.merge_type,
                title: 'Profil-Datei ergänzen',
                value: 'Ins Profil $_profileName, ohne etwas zu ersetzen',
                onTap: busy ? null : () => _run(_mergeProfile),
              ),
            ],
          ),
          if (busy) ...[
            LinearProgressIndicator(value: fraction),
            if (step.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(
                  fraction == null
                      ? '$step …'
                      : '$step · ${(fraction! * 100).round()} %',
                  style: XcType.small(XcColors.of(context)),
                ),
              ),
          ],
          if (message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Gap.s),
              child: XcNote(
                message,
                warn: failed,
                icon: failed ? Icons.error_outline : Icons.check_circle_outline,
              ),
            ),
        ],
      ),
    );
  }
}
