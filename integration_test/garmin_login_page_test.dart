import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:xc_ski_coach/garmin_login.dart';

/// Loads Garmin's real sign-in page in WebKit (network required). Does not
/// sign in and does not touch the archive.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Garmin-Anmeldeseite lädt und übergibt das Ticket', (
    tester,
  ) async {
    ({String ticket, String service})? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async => result = await Navigator.of(context)
                    .push<({String ticket, String service})>(
                      MaterialPageRoute(
                        builder: (_) => const GarminLoginPage(),
                      ),
                    ),
                child: const Text('Anmelden'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Anmelden'));
    await tester.pumpAndSettle();
    final page = tester.state<GarminLoginPageState>(
      find.byType(GarminLoginPage),
    );
    Object? fields;
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      try {
        fields = await page.web.runJavaScriptReturningResult(
          "document.querySelectorAll('input[type=password]').length",
        );
      } catch (_) {
        continue;
      }
      if (fields is num && fields > 0) break;
    }
    final url = await page.web.currentUrl();
    // ignore: avoid_print
    print('GARMIN-PAGE url=$url passwordFields=$fields');
    expect(fields, isA<num>().having((n) => n, 'password fields', 1));
    expect(
      await page.web.runJavaScriptReturningResult(
        'typeof window.GMNEventHandler.handleEvent',
      ),
      'function',
    );
    // The hook that passes Garmin's answers to sign-in requests to the app.
    expect(
      await page.web.runJavaScriptReturningResult('String(window.__xcHooked)'),
      'true',
    );
    // The call Garmin's page makes after a successful sign-in.
    final event = jsonEncode({
      'eventType': 'USER_AUTHENTICATED',
      'data': {
        'serviceTicket': 'ST-integration-test',
        'serviceUrl': GarminLogin.serviceUrl,
      },
    });
    await page.web.runJavaScript(
      'window.GMNEventHandler.handleEvent(${jsonEncode(event)})',
    );
    for (var i = 0; i < 40 && result == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(result?.ticket, 'ST-integration-test');
    await tester.pumpAndSettle();
    expect(find.byType(GarminLoginPage), findsNothing);
  });
}
