import 'dart:convert';
import 'package:flutter/material.dart';

import 'xc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'garmin_personal.dart';
import 'giulia_garmin.dart';
import 'garmin_training_status.dart';

class GiuliaGarminPanel extends StatefulWidget {
  const GiuliaGarminPanel({
    super.key,
    required this.service,
    required this.name,
    required this.onBusy,
    required this.onConnected,
    required this.onSynchronize,
    required this.onDisconnected,
    required this.footer,
  });
  final GiuliaGarmin service;
  final String name;
  final ValueChanged<bool> onBusy;

  /// Step 2 of the connection: the history sign-in.
  final VoidCallback onConnected;

  /// "Jetzt synchronisieren" also compares the history with Garmin Connect.
  final VoidCallback onSynchronize;
  final Future<void> Function() onDisconnected;

  /// Status of the history below the connection, by connection state.
  final Widget Function(bool connected) footer;
  @override
  State<GiuliaGarminPanel> createState() => _GiuliaGarminPanelState();
}

class _GiuliaGarminPanelState extends State<GiuliaGarminPanel> {
  GarminJson? account;
  String message = '';
  bool busy = true;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      account = await widget.service.status();
    } catch (_) {
      message = 'Verbindungsstatus konnte nicht geladen werden.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> run(Future<void> Function() task) async {
    setState(() {
      busy = true;
      message = '';
    });
    widget.onBusy(true);
    try {
      await task();
    } on PlatformException catch (e) {
      message = e.code == 'CANCELED'
          ? 'Anmeldung abgebrochen.'
          : 'Anmeldung oder sicherer Gerätespeicher nicht verfügbar.';
    } on GarminFailure catch (e) {
      message = e.message;
    } on StateError catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Verbindung unterbrochen. Bitte erneut versuchen.';
    } finally {
      if (mounted) {
        setState(() => busy = false);
        widget.onBusy(false);
      }
    }
  }

  Future<void> connect() async {
    // Garmin's consent runs in the system browser: proven, and Garmin's bot
    // check trusts it. Saved before the history step, which may fail.
    account = await widget.service.connect(
      (url) async => Uri.parse(
        await FlutterWebAuth2.authenticate(
          url: url.toString(),
          callbackUrlScheme: 'xcski',
          options: const FlutterWebAuth2Options(
            httpsHost: 'garmin',
            httpsPath: '/callback',
            preferEphemeral: true,
          ),
        ),
      ),
    );
    message = 'Verbunden. Neue Trainings kommen ab jetzt automatisch.';
    widget.onConnected();
    await widget.service.synchronize();
  }

  @override
  Widget build(BuildContext context) {
    final connected = account?['connected'] == true;
    final saved = widget.service.archive.setting('pushPermissions');
    final permissions =
        account?['permissions'] ?? (saved == null ? null : jsonDecode(saved));
    final name = account?['account']?['display_name'];
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: activePalette.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.watch_outlined),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Garmin Connect',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            connected
                ? 'Verbunden${name is String && name.isNotEmpty ? ' als $name' : ''} · Profil ${widget.name}'
                : 'Einmal verbinden: Danach kommen alle bisherigen Trainings seit 2019 und laufend alle neuen in das Profil von ${widget.name}.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (!connected)
                FilledButton(
                  onPressed: busy ? null : () => run(connect),
                  child: const Text('Mit Garmin verbinden'),
                ),
              if (connected) ...[
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          final n = await widget.service.synchronize();
                          widget.onSynchronize();
                          message =
                              '${n == 0 ? 'Keine neue Lieferung von Garmin.' : '$n Garmin-Datensätze übernommen.'} '
                              'Die bisherigen Einheiten werden jetzt mit Garmin Connect abgeglichen, '
                              'auch dort geänderte Sportarten.';
                        }),
                  child: const Text('Jetzt synchronisieren'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final yes = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: const Text('Garmin-Verbindung trennen?'),
                              content: Text(
                                'Die Garmin-Freigabe für dieses Profil wird widerrufen und die Garmin-Anmeldung auf diesem Gerät gelöscht. Bereits geladene Trainings bleiben erhalten.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(c, false),
                                  child: const Text('Abbrechen'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(c, true),
                                  child: const Text('Trennen'),
                                ),
                              ],
                            ),
                          );
                          if (yes == true && mounted)
                            await run(() async {
                              await widget.service.disconnect();
                              await widget.onDisconnected();
                              account = await widget.service.status();
                            });
                        },
                  child: const Text('Trennen'),
                ),
              ],
            ],
          ),
          if (connected) ...[
            const SizedBox(height: 10),
            Text(
              widget.service.archive.setting('lastPushReceived') == null
                  ? 'Wartet auf die erste Garmin-Lieferung. Synchronisiere deine Uhr mit Garmin Connect.'
                  : 'Letzter Datenempfang: ${_localTime(widget.service.archive.setting("lastPushReceived")!)}',
            ),
            Text(historyLabel(widget.service.archive)),
            if (permissions is List) ...[
              for (final entry in const {
                'ACTIVITY_EXPORT': 'Aktivitäten',
                'HEALTH_EXPORT': 'Gesundheit mit Schlaf und HRV',
                'MCT_EXPORT': 'Zyklusdaten',
              }.entries)
                if (!permissions.contains(entry.key) &&
                    (entry.key != 'MCT_EXPORT' ||
                        widget.service.archive.setting('pushCycleAllowed') ==
                            '1'))
                  Text('Bei Garmin fehlt die Freigabe für ${entry.value}.'),
            ],
            if ((widget.service.archive.setting('pushError') ?? '').isNotEmpty)
              Text(widget.service.archive.setting('pushError')!),
          ],
          widget.footer(connected),
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Semantics(liveRegion: true, child: Text(message)),
            ),
        ],
      ),
    );
  }
}

String _localTime(String iso) {
  final date = DateTime.parse(iso).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}.${two(date.month)}.${date.year}, ${two(date.hour)}:${two(date.minute)}';
}
