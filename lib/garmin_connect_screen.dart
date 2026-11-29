import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'garmin_export_import.dart';
import 'garmin_history_job.dart';
import 'garmin_login.dart';
import 'garmin_personal.dart';
import 'giulia_garmin.dart';
import 'giulia_garmin_panel.dart';
import 'ski_technique.dart';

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
  final keyField = TextEditingController();
  final client = http.Client();
  late final personal = GarminPersonal(widget.archive, client);
  DateTime end = DateUtils.dateOnly(DateTime.now());
  bool businessBusy = false;
  late final business = GiuliaGarmin(
    widget.archive.store,
    widget.archive.athlete,
    client,
    vault,
  );
  bool stop = false;
  bool exportBusy = false, exportStop = false;
  String exportStatus = '';
  int days = 1;
  DateTime? from;
  bool skipLoaded = true;
  bool fullHistory = true;
  bool extended = true,
      busy = false,
      remember = true,
      saved = false,
      checking = true;
  String status = '';
  String get vaultKey => 'xc.personal.garmin.${widget.archive.athlete}';
  String get sessionKey => GarminHistoryJob.sessionKey(widget.archive.athlete);
  GarminSession? session;
  @override
  void initState() {
    super.initState();
    personal.onSession = (s) => vault.write(key: sessionKey, value: s.encode());
    job.running.addListener(_jobChanged);
    checkKey();
  }

  void _jobChanged() {
    if (!job.running.value) checkKey();
  }

  Future<void> checkKey() async {
    try {
      saved = await vault.containsKey(key: vaultKey);
      final stored = GarminSession.decode(await vault.read(key: sessionKey));
      if (mounted) setState(() => session = stored);
    } catch (_) {
      remember = false;
    }
    if (mounted) setState(() => checking = false);
  }

  Future<bool> confirmAccount(String accountName) async {
    final a = widget.archive;
    if (a.store.platform.appState('xc.account.garminPersonal.${a.athlete}') !=
        null) {
      return true;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Garmin-Konto zuordnen'),
        content: Text(
          'Die Daten von „$accountName“ werden im Trainingsprofil von ${widget.name} gespeichert. Gehört dieses Konto zu diesem Profil?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Konto zuordnen'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> signIn() async {
    final ticket = await Navigator.of(context)
        .push<({String ticket, String service})>(
          MaterialPageRoute(
            builder: (_) => GarminLoginPage(
              // Only Garmin's status and result type, never credentials.
              onResult: (code, type) => widget.archive.set(
                'loginDiagnostic',
                '${DateTime.now().toUtc().toIso8601String()} $code $type',
              ),
            ),
          ),
        );
    if (ticket == null || !mounted) return;
    setState(() {
      busy = true;
      status = 'Anmeldung wird bestätigt …';
    });
    try {
      final s = await GarminLogin.exchangeTicket(
        client,
        ticket.ticket,
        service: ticket.service,
      );
      await vault.write(key: sessionKey, value: s.encode());
      if (mounted) setState(() => session = s);
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is GarminFailure
              ? e.message
              : 'Die Anmeldung konnte nicht abgeschlossen werden. Bitte erneut versuchen.',
        );
      }
      return;
    } finally {
      if (mounted) setState(() => busy = false);
    }
    await syncSignedIn();
  }

  Future<void> signOut() async {
    try {
      await vault.delete(key: sessionKey);
    } catch (_) {
      /* Nothing stored. */
    }
    widget.archive.set('loginName', '');
    if (mounted) {
      setState(() {
        session = null;
        status = 'Von Garmin abgemeldet. Gespeicherte Daten bleiben erhalten.';
      });
    }
  }

  late final job = GarminHistoryJob.of(
    widget.archive.store,
    widget.archive.athlete,
  );

  /// Checks and assigns the account, then loads the history in the
  /// background; the app stays usable while it runs.
  Future<void> syncSignedIn() async {
    final s = session;
    if (s == null) return;
    final a = widget.archive;
    if (a.store.platform.appState('xc.account.garminPersonal.${a.athlete}') !=
        null) {
      // Assigned already: the job reads and renews the tokens itself, so the
      // screen never uses an outdated refresh token.
      unawaited(job.resume(now: true));
      return;
    }
    setState(() {
      busy = true;
      status = 'Garmin-Konto wird geprüft …';
    });
    try {
      personal.session = s;
      final identity = await personal.identifySession(
        CalendarDay.ofLocal(DateTime.now()),
      );
      if (!mounted) return;
      if (!await confirmAccount(identity.name)) {
        if (mounted) setState(() => status = 'Verbindung abgebrochen.');
        return;
      }
      personal.bind();
      widget.archive.set('loginName', identity.name);
      if (mounted) setState(() => status = '');
      // Core values only; the extended types multiply the requests per day.
      unawaited(job.run(personal.session ?? s));
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is GarminFailure
              ? e.message
              : 'Garmin-Konto konnte nicht geprüft werden. Bitte erneut versuchen.',
        );
        if (e is GarminFailure && e.status == 401) await signOut();
      }
    } finally {
      personal.session = null;
      if (mounted) setState(() => busy = false);
    }
  }

  Widget loginSection(BuildContext context) {
    final name = widget.archive.setting('loginName') ?? '';
    final signedIn = session != null;
    return Card(
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Garmin-Konto · alle Daten seit 2019',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              signedIn
                  ? 'Angemeldet${name.isEmpty ? '' : ' als $name'}. Abgerufen werden Aktivitäten, Ruhepuls, Stress, Body Battery, Schritte, Schlaf, HRV und VO₂max – Tag für Tag, neueste zuerst. Bereits geladene Tage werden übersprungen; ein Abbruch setzt beim nächsten Mal fort.'
                  : 'Anmeldung auf der echten Garmin-Seite, wie in der Garmin-Connect-App. Danach holt die App deine gesamte Historie direkt aus Garmin Connect. Hinweis: Garmin erlaubt diesen Zugang für fremde Apps offiziell nicht.',
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder(
              valueListenable: job.running,
              builder: (context, jobRunning, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!signedIn)
                        FilledButton.icon(
                          icon: const Icon(Icons.login),
                          label: const Text('Mit Garmin anmelden'),
                          onPressed:
                              busy || businessBusy || exportBusy || checking
                              ? null
                              : signIn,
                        )
                      else ...[
                        if (jobRunning)
                          OutlinedButton(
                            onPressed: job.stop,
                            child: const Text('Abruf beenden'),
                          )
                        else
                          FilledButton.icon(
                            icon: const Icon(Icons.cloud_download_outlined),
                            label: Text(
                              job.complete
                                  ? 'Letzte Tage aktualisieren'
                                  : 'Alles abrufen / fortsetzen',
                            ),
                            onPressed: busy || businessBusy || exportBusy
                                ? null
                                : syncSignedIn,
                          ),
                        OutlinedButton(
                          onPressed: busy || jobRunning ? null : signOut,
                          child: const Text('Abmelden'),
                        ),
                      ],
                    ],
                  ),
                  if (busy || jobRunning) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  if (jobRunning)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Läuft im Hintergrund weiter – du kannst diese Seite verlassen.',
                      ),
                    ),
                  ValueListenableBuilder(
                    valueListenable: job.status,
                    builder: (context, text, _) {
                      final shown = busy || text.isEmpty ? status : text;
                      return shown.isEmpty
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Semantics(
                                liveRegion: true,
                                child: Text(shown),
                              ),
                            );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    job.running.removeListener(_jobChanged);
    keyField.dispose();
    client.close();
    super.dispose();
  }

  Future<void> synchronize() async {
    setState(() {
      busy = true;
      stop = false;
      status = 'Garmin-Konto wird geprüft …';
    });
    try {
      final input = keyField.text.trim();
      final key = input.isEmpty && saved
          ? await vault.read(key: vaultKey)
          : input;
      if (key == null || key.isEmpty) {
        throw const GarminFailure(
          'Bitte den eigenen Garmin-Schlüssel eingeben.',
        );
      }
      final endDay = CalendarDay.ofLocal(end);
      final today = CalendarDay.ofLocal(DateTime.now());
      final identity = await personal.identify(key, today);
      if (!mounted) return;
      if (stop) throw const GarminFailure('Abruf beendet.');
      final a = widget.archive;
      if (!await confirmAccount(identity.name)) {
        if (mounted) setState(() => status = 'Verbindung abgebrochen.');
        return;
      }
      personal.bind();
      var storedKey = saved;
      String keyNote = '';
      if (input.isNotEmpty && remember) {
        try {
          await vault.write(key: vaultKey, value: key);
          if (await vault.read(key: vaultKey) != key)
            throw StateError('Schlüssel wurde nicht gespeichert.');
          storedKey = true;
        } catch (_) {
          keyNote = ' Der Gerätespeicher konnte den Schlüssel nicht sichern.';
        }
      }
      if (mounted) {
        setState(() {
          saved = storedKey;
          if (storedKey || !remember) keyField.clear();
        });
      }
      final result = await personal.sync(
        start: from != null
            ? CalendarDay.ofLocal(from!)
            : endDay.addDays(1 - days),
        end: endDay,
        extended: extended,
        fullActivityHistory: fullHistory,
        checkpointActivities: fullHistory && endDay == today,
        skipLoadedDays: skipLoaded,
        cancelled: () => stop,
        progress: (message) {
          if (mounted) setState(() => status = message);
        },
      );
      if (fullHistory) a.set('activityHistory', '1');
      final unavailable = result.unavailable
          .map((s) => garminSeries[s])
          .join(', ');
      if (mounted) {
        setState(
          () => status =
              '${result.activities} Aktivitäten und ${result.records} Gesundheitsdatensätze abgerufen.'
              '${result.skippedDays == 0 ? '' : ' ${result.skippedDays} bereits geladene Tage übersprungen.'}'
              '${unavailable.isEmpty ? '' : ' Ohne Freigabe: $unavailable.'}$keyNote',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => status =
              e is GarminFailure || e is StateError || e is FormatException
              ? e.toString()
              : 'Synchronisierung unterbrochen. Bereits gespeicherte Daten bleiben verfügbar. Bitte erneut versuchen.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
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
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Zyklusfreigabe konnte nicht geändert werden: $error',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => businessBusy = false);
    }
  }

  Future<void> importExport() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Garmin-Datenexport', extensions: ['zip']),
      ],
    );
    if (file == null || !mounted) return;
    setState(() {
      exportBusy = true;
      exportStop = false;
      exportStatus = 'Export wird gelesen …';
    });
    try {
      final report = await importGarminExport(
        widget.archive.store,
        widget.archive.athlete,
        file.path,
        progress: (text) {
          if (mounted) setState(() => exportStatus = text);
        },
        cancelled: () => exportStop,
      );
      if (mounted) {
        setState(
          () => exportStatus =
              '${exportStop ? 'Abgebrochen. ' : ''}${report.summary}',
        );
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => exportStatus = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => exportStatus = 'Export konnte nicht gelesen werden: $e');
      }
    } finally {
      if (mounted) setState(() => exportBusy = false);
    }
  }

  Widget exportSection(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Gesamte Garmin-Historie',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          const Text(
            'Garmin liefert über die Verbindung nur Daten ab dem Verbindungstag. '
            'Für alle früheren Jahre fordere bei Garmin deinen Datenexport an '
            '(Konto › Datenverwaltung › Daten exportieren). Die ZIP-Datei kommt '
            'per E-Mail – hier auswählen, dann landen Schlaf, HRV, Ruhepuls, '
            'Stress, Body Battery, VO2max, Gewicht und alle Aktivitäten im '
            'Trainingsbuch. Vorhandene Daten werden nicht überschrieben.',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.open_in_new, size: 17),
                label: const Text('Export bei Garmin anfordern'),
                onPressed: () => launchUrl(
                  Uri.parse(garminExportPage),
                  mode: LaunchMode.externalApplication,
                ),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.folder_zip_outlined),
                label: const Text('Export-ZIP importieren'),
                onPressed: exportBusy || busy || businessBusy
                    ? null
                    : importExport,
              ),
            ],
          ),
          if (exportBusy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: exportStop
                    ? null
                    : () => setState(() => exportStop = true),
                child: Text(exportStop ? 'Wird beendet …' : 'Import beenden'),
              ),
            ),
          ],
          if (exportStatus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(liveRegion: true, child: Text(exportStatus)),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy && !businessBusy && !exportBusy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Garmin Connect')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Garmin für ${widget.name}',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              IgnorePointer(
                ignoring: busy || businessBusy,
                child: GiuliaGarminPanel(
                  service: business,
                  name: widget.name,
                  onBusy: (v) => setState(() => businessBusy = v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: WatchSkatingQuestion(
                  book: SkiTechniqueBook(
                    widget.archive.store,
                    widget.archive.athlete,
                  ),
                  onChanged: () => setState(() {}),
                ),
              ),
              if (widget.archive.cycleApplies)
                SwitchListTile(
                  title: const Text('Zyklusdaten von Garmin'),
                  subtitle: Text(
                    'Mit deiner Zustimmung im Profil von ${widget.name} automatisch empfangen und anzeigen.',
                  ),
                  value: widget.archive.setting('pushCycleAllowed') == '1',
                  onChanged: busy || businessBusy ? null : changeCycle,
                ),
              loginSection(context),
              exportSection(context),
              const SizedBox(height: 16),
              ExpansionTile(
                initiallyExpanded: saved,
                title: const Text('Optionaler Direktabruf'),
                subtitle: const Text(
                  'Zusätzlicher Zugang für einen selbst gewählten Zeitraum',
                ),
                children: [
                  IgnorePointer(
                    ignoring: businessBusy,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Erstelle in deinem Garmin-Konto einen persönlichen API-Schlüssel und gib ihn hier ein. Die App ruft deine Daten direkt bei Garmin ab.',
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(Icons.open_in_new, size: 17),
                            label: const Text('Schlüssel bei Garmin erstellen'),
                            onPressed: busy
                                ? null
                                : () async {
                                    if (!await launchUrl(
                                          Uri.parse(garminKeyPage),
                                          mode: LaunchMode.externalApplication,
                                        ) &&
                                        mounted) {
                                      setState(
                                        () => status =
                                            'Garmin Connect konnte nicht geöffnet werden.',
                                      );
                                    }
                                  },
                          ),
                        ),
                        TextField(
                          controller: keyField,
                          enabled: !busy && !checking,
                          obscureText: true,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: saved
                                ? 'Gespeicherter Schlüssel · zum Ersetzen eingeben'
                                : 'Persönlicher Garmin-Schlüssel',
                          ),
                        ),
                        if (saved)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      try {
                                        await vault.delete(key: vaultKey);
                                        if (mounted) {
                                          setState(() {
                                            saved = false;
                                            keyField.clear();
                                            status =
                                                'Schlüssel von diesem Gerät entfernt.';
                                          });
                                        }
                                      } catch (_) {
                                        if (mounted) {
                                          setState(
                                            () => status =
                                                'Der Schlüssel konnte nicht entfernt werden.',
                                          );
                                        }
                                      }
                                    },
                              child: const Text(
                                'Gespeicherten Schlüssel entfernen',
                              ),
                            ),
                          )
                        else
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Schlüssel auf diesem Gerät sicher speichern',
                            ),
                            value: remember,
                            onChanged: busy
                                ? null
                                : (v) => setState(() => remember = v == true),
                          ),
                        const Divider(height: 30),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.event_outlined),
                          title: const Text('Letzter Tag des Abrufs'),
                          subtitle: Text(CalendarDay.ofLocal(end).key),
                          onTap: busy
                              ? null
                              : () async {
                                  final day = await showDatePicker(
                                    context: context,
                                    initialDate: end,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime.now(),
                                  );
                                  if (day != null && mounted)
                                    setState(() => end = day);
                                },
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final (count, label) in const [
                              (1, 'Ein Tag'),
                              (7, '7 Tage'),
                              (30, '30 Tage'),
                              (90, '90 Tage'),
                              (365, '1 Jahr'),
                            ])
                              ChoiceChip(
                                label: Text(label),
                                selected: from == null && days == count,
                                onSelected: busy
                                    ? null
                                    : (_) => setState(() {
                                        days = count;
                                        from = null;
                                      }),
                              ),
                            ChoiceChip(
                              label: Text(
                                from == null
                                    ? 'Ab Datum …'
                                    : 'Ab ${CalendarDay.ofLocal(from!).key}',
                              ),
                              selected: from != null,
                              onSelected: busy
                                  ? null
                                  : (_) async {
                                      final day = await showDatePicker(
                                        context: context,
                                        initialDate:
                                            from ??
                                            end.subtract(
                                              const Duration(days: 365),
                                            ),
                                        firstDate: DateTime(2000),
                                        lastDate: end,
                                      );
                                      if (day != null && mounted) {
                                        setState(() => from = day);
                                      }
                                    },
                            ),
                          ],
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Bereits geladene Tage überspringen',
                          ),
                          subtitle: const Text(
                            'Ein abgebrochener Langzeitabruf setzt beim nächsten Start fort.',
                          ),
                          value: skipLoaded,
                          onChanged: busy
                              ? null
                              : (v) => setState(() => skipLoaded = v == true),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Gesamte Aktivitätshistorie'),
                          subtitle: const Text(
                            'Auch Aktivitäten vor dem gewählten Zeitraum importieren.',
                          ),
                          value: fullHistory,
                          onChanged: busy
                              ? null
                              : (v) => setState(() => fullHistory = v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Erweiterte Gesundheitsdaten'),
                          subtitle: const Text(
                            'Unter anderem Herzfrequenzverlauf, Sauerstoffsättigung, Gewicht, Ernährung und VO₂max.',
                          ),
                          value: extended,
                          onChanged: busy
                              ? null
                              : (v) => setState(() => extended = v),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: busy || checking ? null : synchronize,
                          icon: const Icon(Icons.sync),
                          label: const Text('Mit Garmin synchronisieren'),
                        ),
                        if (busy) ...[
                          const LinearProgressIndicator(),
                          TextButton(
                            onPressed: stop
                                ? null
                                : () => setState(() => stop = true),
                            child: Text(
                              stop ? 'Wird beendet …' : 'Abruf beenden',
                            ),
                          ),
                        ],
                        if (status.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(status),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
