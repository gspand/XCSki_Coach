/// Einstellungen › Konto & Abgleich (XC-KONTO-1).
///
/// Ein Konto für GIULIA und XC Ski Coach. Angemeldet gleichen alle Geräte
/// Plan, Trainingsbuch, Laktattests, Ziele und Einstellungen über den
/// GIULIA-Server ab. Beim ersten Mal geschieht nichts still: der Sportler
/// sieht, was am Konto und was hier liegt, und tippt selbst auf Hoch- oder
/// Herunterladen. Beides zeigt Fortschritt und lässt sich jederzeit
/// abbrechen; Abmelden bricht es ebenfalls ab.
library;

import 'package:clock/clock.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import 'account_client.dart';
import 'account_sync.dart';
import 'account_trainings.dart';
import 'archive_backup.dart';
import 'backup_page.dart' show describeArchive;
import 'coach_store.dart';
import 'keep_awake.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

const _emailKey = 'xc.sync.email';

/// Angezeigte E-Mail des angemeldeten Kontos (nur auf diesem Gerät).
String? accountEmail(CoachStore s) => s.platform.appState(_emailKey);

class AccountPage extends StatefulWidget {
  const AccountPage({
    super.key,
    required this.store,
    required this.sync,
    this.onSynced,
  });

  final CoachStore store;
  final AccountSync sync;

  /// Nach einem Abgleich mit empfangenen Änderungen.
  final VoidCallback? onSynced;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool register = false;
  bool busy = false;
  bool signedIn = false;
  bool checked = false;
  String message = '';
  bool failed = false;
  String step = '';
  double? fraction;
  SyncPlan? plan;

  AccountSync get sync => widget.sync;

  @override
  void initState() {
    super.initState();
    email.text = accountEmail(widget.store) ?? '';
    sync.client.vault.read().catchError((Object _) => null).then((t) {
      if (!mounted) return;
      setState(() {
        signedIn = t != null;
        checked = true;
      });
      if (signedIn && sync.linkedAccount == null) _run(_prepare);
    });
  }

  @override
  void dispose() {
    // Wer die Seite verlässt, bricht ein laufendes Hochladen ab.
    if (busy) unawaited(AccountSync.cancel());
    email.dispose();
    password.dispose();
    super.dispose();
  }

  void _progress(String s, double? f) {
    if (mounted) {
      setState(() {
        step = s;
        fraction = f;
      });
    }
  }

  /// Nur der jüngste Lauf zeigt sein Ergebnis (Abmelden während eines
  /// Hochladens startet einen neuen Lauf).
  int _generation = 0;

  Future<void> _run(Future<String> Function() action) async {
    final g = ++_generation;
    bool current() => mounted && g == _generation;
    setState(() {
      busy = true;
      message = '';
      failed = false;
      step = '';
      fraction = null;
    });
    try {
      final result = await KeepAwake.during(action);
      if (current()) setState(() => message = result);
    } on AccountFailure catch (e) {
      if (e.code != 'cancelled') sync.recordError(e.message);
      if (current()) {
        setState(() {
          message = e.message;
          failed = true;
          if (e.code == 'unauthorized') signedIn = false;
        });
      }
    } on BackupRejected catch (e) {
      if (current()) {
        setState(() {
          message = e.message;
          failed = true;
        });
      }
    } catch (e) {
      sync.recordError('$e');
      if (current()) {
        setState(() {
          message = 'Das hat nicht geklappt: $e';
          failed = true;
        });
      }
    } finally {
      if (current()) setState(() => busy = false);
    }
  }

  Future<String> _signIn() async {
    final mail = email.text.trim();
    final pass = password.text;
    final account = register
        ? await sync.client.register(mail, pass)
        : await sync.client.login(mail, pass);
    password.clear();
    return _signedIn(account);
  }

  /// Apple oder Google: dasselbe GIULIA-Konto, Anmeldung im System-Browser.
  Future<String> _signInWith(String provider) async {
    final AccountInfo account;
    try {
      account = await sync.client.signInWith(
        provider,
        (url) async => Uri.parse(
          await FlutterWebAuth2.authenticate(
            url: url.toString(),
            callbackUrlScheme: 'xcski',
            options: const FlutterWebAuth2Options(
              httpsHost: 'account',
              httpsPath: '/callback',
              preferEphemeral: true,
            ),
          ),
        ),
      );
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED') return '';
      rethrow;
    }
    return _signedIn(account);
  }

  Future<String> _signedIn(AccountInfo account) async {
    widget.store.platform.setAppState(
      key: _emailKey,
      value: account.email,
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    setState(() => signedIn = true);
    if (sync.linkedAccount == account.id) return await _syncNow();
    return _prepare();
  }

  /// Erster Abgleich dieses Geräts: zeigt nur, was am Konto und was hier
  /// liegt. Hoch- oder heruntergeladen wird erst auf Tippen, nie still.
  Future<String> _prepare() async {
    final p = await sync.plan();
    if (mounted) setState(() => plan = p);
    return '';
  }

  /// Abbrechen: am Konto ändert sich nichts.
  Future<void> _cancel() async {
    await AccountSync.cancel();
  }

  Future<void> _signOutNow() async {
    await AccountSync.cancel();
    if (mounted) await _run(_signOut);
  }

  Future<String> _upload({required bool replace}) async {
    try {
      await sync.upload(replace: replace, progress: _progress);
    } on AccountFailure catch (e) {
      if (e.code != 'cancelled') rethrow;
      return 'Hochladen abgebrochen. Am Konto hat sich nichts geändert.';
    }
    setState(() => plan = null);
    return 'Dein Profil ist jetzt auf dem Konto, ohne andere Profile dieses '
        'Geräts. Andere Geräte holen es nach der Anmeldung.';
  }

  Future<String> _download() async {
    try {
      await sync.download(progress: _progress);
    } on AccountFailure catch (e) {
      if (e.code != 'cancelled') rethrow;
      return 'Herunterladen abgebrochen. Hier hat sich nichts geändert.';
    }
    widget.onSynced?.call();
    setState(() => plan = null);
    return 'Dein Profil hat jetzt den Stand des Kontos. Andere Profile auf '
        'diesem Gerät bleiben unverändert.';
  }

  Future<String> _syncNow() async {
    final r = await sync.sync(progress: _progress);
    if (r.needsSetup) return _prepare();
    if (r.reloaded) {
      widget.onSynced?.call();
      return 'Ein anderes Gerät hat das Konto neu geladen. Dein Profil hat '
          'jetzt diesen Stand.';
    }
    final t = r.trainings;
    final fresh = t?.imported.length ?? 0;
    if (r.received > 0 || fresh > 0 || (t?.heartRates ?? 0) > 0) {
      widget.onSynced?.call();
    }
    final giulia = [
      if (fresh > 0)
        '$fresh ${fresh == 1 ? 'Training' : 'Trainings'} von GIULIA übernommen',
      if (t != null && t.rejected.isNotEmpty)
        '${t.rejected.length} GIULIA-${t.rejected.length == 1 ? 'Training' : 'Trainings'} '
            'nicht zugeordnet',
    ].join(', ');
    final tail = giulia.isEmpty ? '' : ' $giulia.';
    if (r.received == 0 && r.sent == 0) return 'Alles abgeglichen.$tail';
    return 'Abgeglichen: ${r.received} empfangen, ${r.sent} gesendet.$tail';
  }

  Future<String> _signOut() async {
    await sync.signOut();
    setState(() {
      signedIn = false;
      plan = null;
    });
    return 'Abgemeldet. Die Daten bleiben auf diesem Gerät.';
  }

  Future<String> _delete() async {
    final pass = await _askPassword(
      'Konto löschen?',
      'Das Konto und alle Daten am Server werden endgültig gelöscht, auch '
          'für GIULIA. Die Daten auf diesem Gerät bleiben. Zum Bestätigen '
          'das Passwort eingeben.',
      'Endgültig löschen',
    );
    if (pass == null) return '';
    await sync.deleteAccount(pass);
    widget.store.platform.setAppState(
      key: _emailKey,
      value: '',
      nowUtcUs: clock.now().microsecondsSinceEpoch,
    );
    setState(() {
      signedIn = false;
      plan = null;
    });
    return 'Konto und Serverdaten gelöscht. Die Daten auf diesem Gerät bleiben.';
  }

  Future<bool> _confirmReplaceAccount() async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Dieses Gerät aufs Konto laden?'),
          content: const Text(
            'Der Stand am Konto wird durch die Daten dieses Geräts ersetzt. '
            'Andere Geräte laden ihn beim nächsten Abgleich neu; ihr '
            'bisheriger Stand bleibt dort als «vorheriger Stand» erhalten.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              key: const ValueKey('account-replace-confirm'),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Ersetzen'),
            ),
          ],
        ),
      ) ==
      true;

  Future<String?> _askPassword(String title, String text, String action) {
    final field = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text),
            const SizedBox(height: Gap.s),
            TextField(
              controller: field,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Passwort'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, field.text),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(d).colorScheme.error,
            ),
            child: Text(action),
          ),
        ],
      ),
    ).whenComplete(field.dispose);
  }

  String _when(DateTime? t) {
    if (t == null) return 'noch nie';
    String two(int v) => v.toString().padLeft(2, '0');
    final now = clock.now();
    final today =
        t.year == now.year && t.month == now.month && t.day == now.day;
    return today
        ? 'heute ${two(t.hour)}:${two(t.minute)}'
        : '${t.day}.${t.month}.${t.year} ${two(t.hour)}:${two(t.minute)}';
  }

  Widget _signInForm(XcColors c) => XcSection(
    title: register ? 'Konto anlegen' : 'Anmelden',
    footer: register
        ? 'Mindestens 8 Zeichen. Mit diesem Konto meldest du dich auch in '
              'GIULIA an.'
        : 'Hast du schon ein GIULIA-Konto, gilt es auch hier.',
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, 0),
        child: Column(
          children: [
            for (final (provider, label, icon) in const [
              ('apple', 'Mit Apple anmelden', Icons.apple),
              ('google', 'Mit Google anmelden', Icons.account_circle_outlined),
            ]) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: ValueKey('account-$provider'),
                  onPressed: busy
                      ? null
                      : () => _run(() => _signInWith(provider)),
                  icon: Icon(icon),
                  label: Text(label),
                ),
              ),
              const SizedBox(height: Gap.s),
            ],
            Text('oder mit E-Mail', style: TextStyle(color: c.muted)),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: AutofillGroup(
          child: Column(
            children: [
              TextField(
                key: const ValueKey('account-email'),
                controller: email,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'E-Mail'),
              ),
              const SizedBox(height: Gap.s),
              TextField(
                key: const ValueKey('account-password'),
                controller: password,
                obscureText: true,
                autofillHints: [
                  register ? AutofillHints.newPassword : AutofillHints.password,
                ],
                decoration: const InputDecoration(labelText: 'Passwort'),
                onSubmitted: (_) => busy ? null : _run(_signIn),
              ),
              const SizedBox(height: Gap.m),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('account-submit'),
                  onPressed: busy ? null : () => _run(_signIn),
                  child: Text(register ? 'Konto anlegen' : 'Anmelden'),
                ),
              ),
              TextButton(
                key: const ValueKey('account-toggle'),
                onPressed: busy
                    ? null
                    : () => setState(() {
                        register = !register;
                        message = '';
                      }),
                child: Text(
                  register
                      ? 'Ich habe schon ein Konto'
                      : 'Noch kein Konto? Konto anlegen',
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  String _accountStand(SyncPlan p) {
    final snap = p.state.snapshot;
    final at = snap == null || snap.createdS == 0
        ? ''
        : ' am ${_when(DateTime.fromMillisecondsSinceEpoch(snap.createdS * 1000))}';
    return 'Stand vom ${snap?.device ?? 'anderen Gerät'}$at. Hier jetzt: '
        '${describeArchive(p.local)}';
  }

  Widget _choice(SyncPlan p, XcColors c) {
    final here = describeArchive(p.local);
    final old = p.state.snapshot != null;
    // Leeres Gerät, am Konto noch nichts Brauchbares: es gibt nichts
    // hochzuladen. Erst das Gerät mit den Daten (z. B. der Mac) lädt hoch,
    // dann übernimmt dieses Gerät.
    final waiting = p.kind == FirstSync.upload && p.local.isEmpty;
    Future<void> push() async {
      if (p.kind == FirstSync.upload && !old) {
        await _run(() => _upload(replace: false));
      } else if (await _confirmReplaceAccount()) {
        await _run(() => _upload(replace: true));
      }
    }

    return XcSection(
      title: switch (p.kind) {
        FirstSync.upload when waiting => 'Am Konto liegen noch keine Daten',
        FirstSync.upload => 'Dieses Gerät verbinden',
        FirstSync.download => 'Daten vom Konto holen',
        FirstSync.ask => 'Welche Daten sollen gelten?',
      },
      footer:
          'Nichts startet von selbst. Hoch- und Herunterladen zeigen den '
          'Fortschritt und lassen sich jederzeit abbrechen; dann ändert sich '
          'am Konto nichts. Aufs Konto kommt nur das geöffnete Profil.',
      children: [
        if (p.kind != FirstSync.upload)
          XcSettingTile(
            key: const ValueKey('account-take'),
            icon: Icons.cloud_download_outlined,
            title: 'Daten vom Konto übernehmen',
            value: _accountStand(p),
            color: c.accent,
            onTap: busy ? null : () => _run(_download),
          ),
        if (waiting)
          XcSettingTile(
            key: const ValueKey('account-wait'),
            icon: Icons.hourglass_empty,
            title: 'Zuerst am Gerät mit deinen Daten hochladen',
            value:
                'Z. B. am Mac: Konto & Abgleich › «Mein Profil aufs Konto '
                'laden». Danach hier tippen, um erneut zu prüfen.',
            color: c.accent,
            onTap: busy ? null : () => _run(_prepare),
          ),
        if (!waiting && (!p.local.isEmpty || p.kind == FirstSync.upload))
          XcSettingTile(
            key: const ValueKey('account-push'),
            icon: Icons.cloud_upload_outlined,
            title: 'Mein Profil aufs Konto laden',
            value: p.kind == FirstSync.upload
                ? '${old ? 'Ersetzt den Stand im alten Format. ' : ''}'
                      'Hier: $here'
                : 'Wenn hier der vollständigere Stand liegt, z. B. am Mac',
            color: p.kind == FirstSync.upload ? c.accent : c.muted,
            onTap: busy ? null : push,
          ),
      ],
    );
  }

  /// GIULIA-Trainings eines Profils, das der Coach nicht kennt (z. B. eine
  /// neue GIULIA-Installation): der Sportler bestätigt, dass es seines ist.
  List<Widget> _unknownProfiles(XcColors c) {
    final owner = sync.profile;
    final list = unknownGiuliaProfiles(widget.store);
    if (owner == null || list.isEmpty) return const [];
    return [
      XcSection(
        title: 'GIULIA-Trainings ohne Profil',
        footer:
            'GIULIA führt dich auf einem Gerät unter einer eigenen Nummer. '
            'Gehören diese Trainings dir, übernimmt der Coach sie in dein '
            'Profil. Trainings anderer Personen hier nicht bestätigen.',
        children: [
          for (final u in list)
            XcSettingTile(
              key: ValueKey('account-unknown-${u.id}'),
              icon: Icons.person_add_alt,
              title: 'Das bin ich',
              value:
                  'GIULIA-Profil ${u.id}: '
                  '${u.trainings} ${u.trainings == 1 ? 'Training' : 'Trainings'}, '
                  'zuletzt am ${u.last.day}.${u.last.month}.${u.last.year}',
              color: c.accent,
              onTap: busy
                  ? null
                  : () => _run(() async {
                      assignGiuliaProfile(widget.store, u.id);
                      return _syncNow();
                    }),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final linked = signedIn && sync.linkedAccount != null;
    final mail = accountEmail(widget.store);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && busy) unawaited(AccountSync.cancel());
      },
      child: XcSettingsPage(
        title: 'Konto & Abgleich',
        intro:
            'Ein Konto für GIULIA und XC Ski Coach. Angemeldet sind Plan, '
            'Trainingsbuch, Laktattests, Ziele und Einstellungen auf jedem '
            'Gerät gleich, und deine GIULIA- und Ercolina-Trainings kommen '
            'von selbst ins Trainingsbuch. Die Daten liegen verschlüsselt '
            'auf dem GIULIA-Server, nur für dich. Aufs Konto kommt nur das '
            'geöffnete Profil, nie die anderen Profile dieses Geräts.',
        children: [
          if (!checked)
            const Padding(
              padding: EdgeInsets.all(Gap.l),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (!signedIn)
            _signInForm(c)
          else ...[
            XcSection(
              title: 'Angemeldet',
              children: [
                XcSettingTile(
                  icon: Icons.account_circle_outlined,
                  title: (mail == null || mail.isEmpty) ? 'Konto' : mail,
                  value: linked
                      ? 'Zuletzt abgeglichen: ${_when(sync.lastSync)}'
                            '${sync.pendingChanges > 0 ? ' · ${sync.pendingChanges} Änderungen offen' : ''}'
                      : 'Auf diesem Gerät noch nicht abgeglichen',
                  color: c.accent,
                ),
                if (linked)
                  XcSettingTile(
                    key: const ValueKey('account-sync'),
                    icon: Icons.sync,
                    title: 'Jetzt abgleichen',
                    value: 'Läuft sonst beim Öffnen und alle 5 Minuten',
                    onTap: busy ? null : () => _run(_syncNow),
                  ),
              ],
            ),
            if (plan case final p? when !linked) _choice(p, c),
            if (linked) ..._unknownProfiles(c),
            XcSection(
              title: 'Konto',
              children: [
                if (linked)
                  XcSettingTile(
                    key: const ValueKey('account-reupload'),
                    icon: Icons.cloud_upload_outlined,
                    title: 'Dieses Gerät aufs Konto laden',
                    value: 'Ersetzt den Stand am Konto, nach Rückfrage',
                    color: c.muted,
                    onTap: busy
                        ? null
                        : () async {
                            if (await _confirmReplaceAccount()) {
                              await _run(() => _upload(replace: true));
                            }
                          },
                  ),
                XcSettingTile(
                  key: const ValueKey('account-signout'),
                  icon: Icons.logout,
                  title: 'Abmelden',
                  value: 'Die Daten bleiben auf diesem Gerät',
                  color: c.muted,
                  // Auch während eines Hochladens: bricht es zuerst ab.
                  onTap: _signOutNow,
                ),
                XcSettingTile(
                  key: const ValueKey('account-delete'),
                  icon: Icons.delete_outline,
                  title: 'Konto löschen',
                  value: 'Konto und alle Daten am Server, endgültig',
                  color: c.warn,
                  onTap: busy ? null : () => _run(_delete),
                ),
              ],
            ),
          ],
          if (busy) ...[
            LinearProgressIndicator(value: fraction),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('account-cancel'),
                onPressed: _cancel,
                icon: const Icon(Icons.close),
                label: const Text('Abbrechen'),
              ),
            ),
            if (step.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(
                  fraction == null
                      ? '$step …'
                      : '$step · ${(fraction! * 100).round()} %',
                  style: XcType.small(c),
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
