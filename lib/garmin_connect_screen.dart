import 'package:clock/clock.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'settings_kit.dart';
import 'xc_design.dart';
import 'package:http/http.dart' as http;
import 'package:xc_coach/domain/training_plan.dart';
import 'garmin_history_job.dart';
import 'garmin_login.dart';
import 'garmin_personal.dart';
import 'giulia_garmin.dart';
import 'giulia_garmin_panel.dart';
import 'giulia_bridge_section.dart';
import 'ski_technique.dart';

/// One Garmin connection per profile: a single "Mit Garmin verbinden" gives
/// Garmin's consent for new data (system browser) and then opens the sign-in
/// that loads all earlier days. Both stay stored; nothing else to set up.
class GarminConnectScreen extends StatefulWidget {
  const GarminConnectScreen({
    super.key,
    required this.archive,
    required this.name,
  });
  final GarminArchive archive;
  final String name;
  @override
  State<GarminConnectScreen> createState() => _GarminConnectScreenState();
}

class _GarminConnectScreenState extends State<GarminConnectScreen> {
  static const vault = GiuliaGarmin.deviceVault;
  final client = http.Client();
  bool businessBusy = false, busy = false, checking = true;
  late final business = GiuliaGarmin(
    widget.archive.store,
    widget.archive.athlete,
    client,
    vault,
  );
  late final job = GarminHistoryJob.of(
    widget.archive.store,
    widget.archive.athlete,
  );
  String status = '';
  String get sessionKey => GarminHistoryJob.sessionKey(widget.archive.athlete);
  GarminSession? session;

  @override
  void initState() {
    super.initState();
    job.running.addListener(_jobChanged);
    checkSession();
  }

  void _jobChanged() {
    if (!job.running.value) checkSession();
  }

  Future<void> checkSession() async {
    try {
      final stored = GarminSession.decode(await vault.read(key: sessionKey));
      if (mounted) setState(() => session = stored);
    } catch (_) {
      /* No key store (widget tests); shown as not signed in. */
    }
    if (mounted) setState(() => checking = false);
  }

  void _diagnose(int code, String type) => widget.archive.set(
    'loginDiagnostic',
    '${clock.now().toUtc().toIso8601String()} $code $type',
  );

  /// Step 2 of the connection, or on its own when the history is missing.
  Future<void> signInHistory({bool afterConnect = false}) async {
    final ticket = await Navigator.of(context)
        .push<({String ticket, String service})>(
          MaterialPageRoute(
            builder: (_) => GarminLoginPage(
              afterConnect: afterConnect,
              onResult: _diagnose,
            ),
          ),
        );
    if (ticket == null || !mounted) {
      if (mounted) {
        setState(
          () => status =
              'Bisherige Trainings noch nicht geladen. Später hier „Bisherige Trainings laden“ tippen.',
        );
      }
      return;
    }
    await adoptHistory(ticket);
  }

  /// Stores the sign-in, assigns the account to this profile and starts
  /// loading the history in the background.
  Future<void> adoptHistory(({String ticket, String service}) ticket) async {
    if (mounted) {
      setState(() {
        busy = true;
        status = 'Bisherige Trainings werden vorbereitet …';
      });
    }
    final personal = GarminPersonal(widget.archive, client)
      ..onSession = (s) => vault.write(key: sessionKey, value: s.encode());
    try {
      final s = await GarminLogin.exchangeTicket(
        client,
        ticket.ticket,
        service: ticket.service,
      );
      await vault.write(key: sessionKey, value: s.encode());
      personal.session = s;
      final identity = await personal.identifySession(
        CalendarDay.ofLocal(clock.now()),
      );
      personal.bind();
      widget.archive.set('loginName', identity.name);
      if (mounted) {
        setState(() {
          session = personal.session;
          status = '';
        });
      }
      unawaited(job.run(personal.session ?? s));
    } catch (e) {
      if (e is GarminFailure && e.status == 401) await signOut();
      if (mounted) {
        setState(
          () => status = e is GarminFailure || e is StateError
              ? '$e'.replaceFirst('Bad state: ', '')
              : 'Die bisherigen Trainings konnten nicht geladen werden. Bitte erneut versuchen.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Ends the history sign-in together with the Garmin connection.
  Future<void> signOut() async {
    job.stop();
    try {
      await vault.delete(key: sessionKey);
    } catch (_) {
      /* Nothing stored. */
    }
    widget.archive.set('loginName', '');
    if (mounted) setState(() => session = null);
  }

  Future<void> changeCycle(bool value) async {
    if (!value) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Garmin-Zyklusdaten entfernen?'),
          content: Text(
            'Die bisher von Garmin importierten Zyklusdaten für ${widget.name} werden von diesem Gerät entfernt. Ausstehende Zyklusdaten werden auf dem Server gelöscht.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Entfernen'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => businessBusy = true);
    try {
      await business.configureCycle(value);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Zyklusfreigabe konnte nicht geändert werden: $error',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => businessBusy = false);
    }
  }

  /// Progress of the history, and a way back in when Garmin ended the
  /// sign-in (expired or refused).
  Widget historySection(
    BuildContext context,
    bool connected,
  ) => ValueListenableBuilder(
    valueListenable: job.running,
    builder: (context, running, _) => ValueListenableBuilder(
      valueListenable: job.status,
      builder: (context, text, _) {
        final shown = busy || text.isEmpty ? status : text;
        final missing = connected && !checking && session == null && !busy;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (busy || running) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (shown.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(liveRegion: true, child: Text(shown)),
              ),
            if (running)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Der Bildschirm bleibt an, bis alles geladen ist. Bitte die App '
                  'geöffnet lassen; danach sperrt sich das iPhone wieder normal.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (missing) ...[
              const SizedBox(height: 12),
              const Text(
                'Deine Trainings vor der Verbindung fehlen noch. Garmin gibt '
                'sie nur mit deiner Garmin-Anmeldung heraus.',
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  icon: const Icon(Icons.history),
                  label: const Text('Bisherige Trainings laden'),
                  onPressed: businessBusy ? null : signInHistory,
                ),
              ),
            ],
          ],
        );
      },
    ),
  );

  @override
  void dispose() {
    job.running.removeListener(_jobChanged);
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !businessBusy,
    child: XcSettingsPage(
      title: 'Garmin Connect',
      children: [
        XcSection(
          title: 'Verbindung',
          children: [
            Padding(
              padding: const EdgeInsets.all(Gap.m),
              child: IgnorePointer(
                ignoring: busy,
                child: GiuliaGarminPanel(
                  service: business,
                  name: widget.name,
                  onBusy: (v) => setState(() => businessBusy = v),
                  onConnected: () {
                    if (session == null) {
                      unawaited(signInHistory(afterConnect: true));
                    }
                  },
                  onSynchronize: () {
                    // Compare the whole activity list now, not tomorrow.
                    widget.archive.set('activitiesComparedAt', '');
                    unawaited(job.resume(now: true));
                  },
                  onDisconnected: signOut,
                  footer: (connected) => historySection(context, connected),
                ),
              ),
            ),
          ],
        ),
        // Needs this profile's Garmin sign-in (upload as in Garmin's app).
        if (session != null)
          GiuliaBridgeSection(
            store: widget.archive.store,
            athlete: widget.archive.athlete,
            name: widget.name,
            client: client,
          ),
        XcSection(
          title: 'Deine Uhr',
          children: [
            Padding(
              padding: const EdgeInsets.all(Gap.m),
              child: WatchSkatingQuestion(
                book: SkiTechniqueBook(
                  widget.archive.store,
                  widget.archive.athlete,
                ),
                onChanged: () => setState(() {}),
              ),
            ),
            if (widget.archive.cycleApplies)
              XcSwitchRow(
                title: 'Zyklusdaten von Garmin',
                subtitle:
                    'Mit deiner Zustimmung im Profil von ${widget.name} '
                    'automatisch empfangen und anzeigen.',
                value: widget.archive.setting('pushCycleAllowed') == '1',
                onChanged: busy || businessBusy ? null : changeCycle,
              ),
          ],
        ),
      ],
    ),
  );
}
