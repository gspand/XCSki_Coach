import 'package:flutter/material.dart';
import 'package:xc_coach/database/platform_repository.dart';
import 'package:xc_coach/products/garmin_fit_import.dart';
import 'coach_store.dart';
import 'heart_rate_estimate.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

class Connections extends StatefulWidget {
  const Connections({super.key, required this.store, required this.athlete});
  final CoachStore store;
  final AthleteSummary athlete;
  @override
  State<Connections> createState() => _ConnectionsState();
}

class _ConnectionsState extends State<Connections> {
  bool busy = false;
  String message = '';
  Future<void> run(Future<String> Function() operation) async {
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final result = await operation();
      if (mounted) setState(() => message = result);
    } catch (e) {
      if (mounted) setState(() => message = e.toString());
    } finally {
      widget.store.today.invalidate(widget.athlete.id);
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.athlete.id;
    return PopScope(
      canPop: !busy,
      child: XcSettingsPage(
        title: 'Datenquellen & Import',
        intro:
            'Garmin verbindest du unter Einstellungen › Garmin Connect. Hier '
            'kommen einzelne Dateien und ältere Archive dazu.',
        children: [
          XcSection(
            title: 'Datei importieren',
            footer:
                'Die Rohdatei bleibt erhalten. Doppelte Aufzeichnungen derselben '
                'Einheit werden zusammengeführt.',
            children: [
              XcSettingTile(
                icon: Icons.file_open_outlined,
                title: 'FIT-Datei importieren',
                value: 'Aktivität von Uhr, Radcomputer oder Ercolina',
                onTap: busy
                    ? null
                    : () => run(() async {
                        final fit = await garminFitImport(
                          context: context,
                          trainingActivity: true,
                        ).pick();
                        if (fit == null) return '';
                        widget.store.importFit(id, fit);
                        return '${fit.fileName} ist im Trainingsbuch.';
                      }),
              ),
            ],
          ),
          XcSection(
            title: 'Historie',
            children: [
              XcSwitchRow(
                title: 'Strava-Archiv ab 2019 mitnutzen',
                subtitle:
                    'Nur Einheiten, die nie in Garmin Connect waren. Es wird '
                    'nichts neu von Strava abgerufen. Aus: Trainingsbuch, '
                    'Übersicht und Coach nutzen nur Garmin und Ercolina.',
                value: widget.store.stravaHistory(id),
                onChanged: busy
                    ? null
                    : (on) => setState(() {
                        widget.store.setStravaHistory(id, on);
                        final e = applyHeartRateEstimate(widget.store, id);
                        message = on && e.maxBpm != null
                            ? 'Historie übernommen. HFmax ${e.maxBpm} bpm aus ${e.peaks} Einheiten geschätzt'
                                  '${e.restBpm == null ? '' : ', Ruhepuls ${e.restBpm} bpm aus ${e.nights} Nächten'}.'
                            : '';
                      }),
              ),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Gap.s),
              child: XcNote(message, icon: Icons.check_circle_outline),
            ),
        ],
      ),
    );
  }
}
