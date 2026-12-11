import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'giulia_garmin_bridge.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

/// "GIULIA-Trainings zu Garmin" on the Garmin screen of a profile. Needs
/// the profile's Garmin sign-in (shown only then) and the XC account,
/// which is the GIULIA account (Einstellungen › Daten › Konto & Abgleich).
class GiuliaBridgeSection extends StatefulWidget {
  const GiuliaBridgeSection({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.client,
  });
  final CoachStore store;
  final String athlete;
  final String name;
  final http.Client client;

  @override
  State<GiuliaBridgeSection> createState() => _GiuliaBridgeSectionState();
}

class _GiuliaBridgeSectionState extends State<GiuliaBridgeSection> {
  late final bridge = GiuliaGarminBridge(widget.store, widget.client);
  bool busy = false;
  bool? signedIn;
  String? error;

  @override
  void initState() {
    super.initState();
    bridge.signedIn.then(
      (v) {
        if (mounted) setState(() => signedIn = v);
      },
      onError: (Object _) {
        if (mounted) setState(() => signedIn = false);
      },
    );
  }

  Future<void> _work(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on GarminFailure catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Das hat nicht geklappt. Bitte erneut versuchen.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _toggle(bool on) => _work(() async {
    bridge.setEnabled(widget.athlete, on);
    if (on) await bridge.run();
  });

  @override
  Widget build(BuildContext context) {
    final on = bridge.enabledFor(widget.athlete);
    return XcSection(
      title: 'GIULIA-Trainings zu Garmin',
      footer:
          'Nur Trainings ab gestern, nicht die ganze Vergangenheit. Jedes '
          'Training geht einmal hoch und erscheint hier nicht doppelt.',
      children: [
        if (signedIn == false)
          const Padding(
            padding: EdgeInsets.all(Gap.m),
            child: Text(
              'Dafür einmal mit dem GIULIA-Konto anmelden: Einstellungen › '
              'Daten › Konto & Abgleich.',
            ),
          )
        else ...[
          XcSwitchRow(
            title: 'Automatisch zu Garmin Connect',
            subtitle:
                'Fertige GIULIA-Trainings von ${widget.name} hochladen '
                '(Leistung, Zugfrequenz, Puls).',
            value: on,
            onChanged: busy || signedIn != true ? null : _toggle,
          ),
          Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: ValueListenableBuilder(
              valueListenable: GiuliaGarminBridge.status,
              builder: (context, live, _) {
                final text = live.isEmpty ? bridge.lastStatus : live;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (text.isNotEmpty) Text(text),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.upload),
                      label: const Text('Jetzt senden'),
                      onPressed: busy || !on
                          ? null
                          : () => _work(() => bridge.run()),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.m),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
