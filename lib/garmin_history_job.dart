import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'garmin_login.dart';
import 'garmin_personal.dart';
import 'giulia_garmin.dart';
import 'keep_awake.dart';
import 'ski_technique.dart';

/// Loads the complete Garmin history of one profile in the background.
///
/// Runs independently of any screen, waits out Garmin's rate limit and
/// continues where it stopped, also after a restart (loaded days are
/// skipped). After the first complete pass it only refreshes recent days.
class GarminHistoryJob {
  GarminHistoryJob._(this.archive);
  static final _jobs = Expando<Map<String, GarminHistoryJob>>();
  static GarminHistoryJob of(CoachStore store, String athlete) =>
      (_jobs[store] ??= {}).putIfAbsent(
        athlete,
        () => GarminHistoryJob._(GarminArchive(store, athlete)),
      );

  static final historyStart = CalendarDay(2019, 1, 1);
  static String sessionKey(String athlete) => 'xc.garmin.session.$athlete';

  final GarminArchive archive;
  final status = ValueNotifier<String>('');

  void _report(String text) {
    status.value = text;
    // Kept for the status line and for diagnosis after a restart.
    archive.set('historyStatus', text);
  }

  final running = ValueNotifier<bool>(false);
  bool _stop = false;
  int _retries = 0;

  /// Pause between requests, so a run of thousands of days stays polite.
  Duration pace = const Duration(milliseconds: 150);

  bool get complete => archive.setting('historyComplete') == '1';

  /// Sports can be changed in Garmin Connect at any time (e.g. an old
  /// watch's "Sonstiges" set to cross-country skiing afterwards). The whole
  /// activity list is cheap (99 per request), so it is compared once a day.
  bool get compareDue {
    final checked = DateTime.tryParse(
      archive.setting('activitiesComparedAt') ?? '',
    );
    return checked == null ||
        DateTime.now().toUtc().difference(checked) > const Duration(hours: 20);
  }

  void stop() {
    _stop = true;
    _report('Wird beendet …');
  }

  /// Continues automatically when signed in and the account is assigned.
  Future<void> resume({bool now = false}) async {
    if (running.value) return;
    final a = archive;
    if (a.store.platform.appState('xc.account.garminPersonal.${a.athlete}') ==
        null) {
      return;
    }
    final last = DateTime.tryParse(a.setting('lastSync') ?? '');
    if (!now &&
        complete &&
        !compareDue &&
        last != null &&
        DateTime.now().toUtc().difference(last) < const Duration(hours: 1)) {
      return;
    }
    GarminSession? session;
    try {
      session = GarminSession.decode(
        await GiuliaGarmin.deviceVault.read(key: sessionKey(a.athlete)),
      );
    } catch (_) {
      return;
    }
    if (session != null) await run(session);
  }

  /// Keeps the screen on until the run ends, also on failure or stop: a
  /// locked iPhone suspends the app and the history would stall.
  Future<void> run(GarminSession session, {bool extended = false}) async {
    if (running.value) return;
    running.value = true;
    await KeepAwake.during(() => _run(session, extended: extended));
  }

  Future<void> _run(GarminSession session, {required bool extended}) async {
    _stop = false;
    final client = http.Client();
    final g = GarminPersonal(archive, client)
      ..session = session
      ..pace = pace
      ..onSession = (s) => GiuliaGarmin.deviceVault.write(
        key: sessionKey(archive.athlete),
        value: s.encode(),
      );
    try {
      _report('Garmin-Konto wird geprüft …');
      final today = CalendarDay.ofLocal(DateTime.now());
      await g.identifySession(today);
      g.bind();
      // After the first full pass, only the last days can still change.
      final start = complete ? today.addDays(-6) : historyStart;
      final compareAll = !complete || compareDue;
      var activities = 0, records = 0, skipped = 0, changed = 0;
      final failed = <String, int>{};
      while (true) {
        try {
          final r = await g.sync(
            start: start,
            end: today,
            extended: extended,
            // Only activities from [historyStart] on; older ones are of no
            // interest and would otherwise come back with every full pass.
            fullActivityHistory: false,
            activitiesFrom: compareAll ? historyStart : start,
            checkpointActivities: !complete,
            skipLoadedDays: !complete,
            cancelled: () => _stop,
            progress: _report,
          );
          activities += r.activities;
          records += r.records;
          skipped += r.skippedDays;
          changed += r.changedSports;
          for (final f in r.failed.entries) {
            failed[f.key] = (failed[f.key] ?? 0) + f.value;
          }
          break;
        } on GarminFailure catch (e) {
          if (e.status != 429 || _stop) rethrow;
          final until =
              DateTime.tryParse(archive.setting('retryAfter') ?? '') ??
              DateTime.now().toUtc().add(const Duration(minutes: 15));
          final local = until.toLocal();
          _report(
            'Garmin-Abruflimit erreicht – geht um ${local.hour}:${local.minute.toString().padLeft(2, '0')} Uhr automatisch weiter.',
          );
          while (!_stop && DateTime.now().toUtc().isBefore(until)) {
            await Future<void>.delayed(const Duration(seconds: 5));
          }
          if (_stop) rethrow;
        }
      }
      // XC-HF-3: HR curves for activities that only have Garmin's summary.
      var curves = 0;
      while (!_stop) {
        try {
          curves += await g.loadCurves(
            cancelled: () => _stop,
            progress: _report,
          );
          break;
        } on GarminFailure catch (e) {
          if (e.status != 429 || _stop) rethrow;
          final until =
              DateTime.tryParse(archive.setting('retryAfter') ?? '') ??
              DateTime.now().toUtc().add(const Duration(minutes: 15));
          final local = until.toLocal();
          _report(
            'Garmin-Abruflimit erreicht – Pulskurven laden um ${local.hour}:${local.minute.toString().padLeft(2, '0')} Uhr weiter.',
          );
          while (!_stop && DateTime.now().toUtc().isBefore(until)) {
            await Future<void>.delayed(const Duration(seconds: 5));
          }
        }
      }
      if (!complete) archive.set('historyComplete', '1');
      archive.set('activityHistory', '1');
      if (compareAll) {
        archive.set(
          'activitiesComparedAt',
          DateTime.now().toUtc().toIso8601String(),
        );
      }
      // Technique the athlete chose in the app stays hers.
      if (changed > 0) SkiTechniqueBook(archive.store, archive.athlete).apply();
      _report(
        'Fertig: $activities neue Aktivitäten und $records Tageswerte abgerufen'
        '${changed == 0 ? '' : ', bei $changed Einheiten die in Garmin geänderte Sportart übernommen'}'
        '${curves == 0 ? '' : ', bei $curves Einheiten die Pulskurve nachgeladen'}'
        '${skipped == 0 ? '' : ', $skipped bereits geladene Tage übersprungen'}'
        '${failed.isEmpty ? '' : '; nicht lesbar: ${failed.entries.map((f) => f.key == 'activity' ? '${f.value} Aktivitäten ohne gültige Dauer' : '${garminSeries[f.key] ?? f.key} an ${f.value} Tagen').join(', ')}'}.',
      );
    } on GarminFailure catch (e) {
      _report(
        e.status == 401
            ? e.message
            : '${e.message} Bereits geladene Tage bleiben gespeichert; der Abruf setzt beim nächsten Start fort.',
      );
      if (e.status == 401) {
        try {
          await GiuliaGarmin.deviceVault.delete(
            key: sessionKey(archive.athlete),
          );
        } catch (_) {
          /* Sign in again in any case. */
        }
      }
    } catch (error) {
      // Unexpected answers are retried a few times without waiting for the
      // next app start; loaded days are skipped on the next pass.
      final again = !_stop && _retries < 5;
      if (again) _retries++;
      _report(
        'Abruf unterbrochen ($error). Bereits geladene Tage bleiben gespeichert; '
        '${again ? 'neuer Versuch in 2 Minuten.' : 'der Abruf setzt beim nächsten Start fort.'}',
      );
      if (again) {
        Timer(const Duration(minutes: 2), () => unawaited(resume(now: true)));
      }
    } finally {
      client.close();
      running.value = false;
      archive.store.today.invalidate(archive.athlete);
    }
  }
}
