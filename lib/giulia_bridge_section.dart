import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'giulia_garmin_bridge.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

/// "GIULIA-Trainings zu Garmin Connect" on the Garmin screen of a profile.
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
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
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

  Future<void> _signIn() => _work(() async {
    await bridge.signIn(email.text, password.text);
    password.clear();
    bridge.setEnabled(widget.athlete, true);
    await bridge.run();
  });

  Future<void> _toggle(bool on) => _work(() async {
    bridge.setEnabled(widget.athlete, on);
    if (on) await bridge.run();
  });

  @override
  Widget build(BuildContext context) {
    final account = bridge.accountEmail;
    final on = bridge.enabledFor(widget.athlete);
    return XcSection(
      title: 'GIULIA-Trainings zu Garmin',
      footer:
          'Nur Trainings ab gestern, nicht die ganze Vergangenheit. Jedes '
          'Training geht einmal hoch und erscheint hier nicht doppelt.',
      children: [
        if (account == null)
          Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Fertige Ercolina-Trainings von ${widget.name} landen '
                    'automatisch in Garmin Connect. Dafür einmal mit dem '
                    'GIULIA-Konto anmelden.',
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: email,
                    enabled: !busy,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(
                      labelText: 'E-Mail des GIULIA-Kontos',
                    ),
                  ),
                  TextField(
                    controller: password,
                    enabled: !busy,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    decoration: const InputDecoration(labelText: 'Passwort'),
                    onSubmitted: (_) => _signIn(),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: busy ? null : _signIn,
                    child: const Text('Anmelden und einschalten'),
                  ),
                ],
              ),
            ),
          )
        else ...[
          XcSwitchRow(
            title: 'Automatisch zu Garmin Connect',
            subtitle:
                'Fertige GIULIA-Trainings von ${widget.name} hochladen '
                '(GIULIA-Konto $account).',
            value: on,
            onChanged: busy ? null : _toggle,
          ),
          Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: ValueListenableBuilder(
              valueListenable: GiuliaGarminBridge.status,
              builder: (context, live, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if ((live.isEmpty ? bridge.lastStatus : live).isNotEmpty)
                    Text(live.isEmpty ? bridge.lastStatus : live),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.upload),
                        label: const Text('Jetzt senden'),
                        onPressed: busy || !on
                            ? null
                            : () => _work(() => bridge.run()),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => _work(() => bridge.signOut()),
                        child: const Text('GIULIA abmelden'),
                      ),
                    ],
                  ),
                ],
              ),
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
