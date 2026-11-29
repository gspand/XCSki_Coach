import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import 'garmin_personal.dart';

/// Garmin Connect sign-in as used by Garmin's own mobile app.
///
/// The user signs in on Garmin's real sign-in page inside a web view, so
/// password, captcha and two-factor codes never pass through this app. The
/// page hands a one-time service ticket to the app, which exchanges it for an
/// access and refresh token (stored in the keychain, see [GarminSession]).
abstract final class GarminLogin {
  static const serviceUrl = 'https://mobile.integration.garmin.com/gcm/ios';
  static final signInUrl = Uri.https(
    'sso.garmin.com',
    '/mobile/sso/en_US/sign-in',
    {'clientId': 'GCM_IOS_DARK', 'service': serviceUrl},
  );
  static const tokenUrl =
      'https://diauth.garmin.com/di-oauth2-service/oauth/token';
  static const _ticketGrant =
      'https://connectapi.garmin.com/di-oauth2-service/oauth/grant/service_ticket';
  static const clientIds = [
    'GARMIN_CONNECT_MOBILE_ANDROID_DI_2025Q2',
    'GARMIN_CONNECT_MOBILE_ANDROID_DI_2024Q4',
    'GARMIN_CONNECT_MOBILE_ANDROID_DI',
    'GARMIN_CONNECT_MOBILE_IOS_DI',
  ];

  /// Headers of Garmin's mobile app for the token and data endpoints.
  static Map<String, String> nativeHeaders([Map<String, String>? extra]) => {
    'User-Agent': 'GCM-Android-5.23',
    'X-Garmin-User-Agent':
        'com.garmin.android.apps.connectmobile/5.23; ; Google/sdk_gphone64_arm64/google; Android/33; Dalvik/2.1.0',
    'X-Garmin-Paired-App-Version': '10861',
    'X-Garmin-Client-Platform': 'Android',
    'X-App-Ver': '10861',
    'X-Lang': 'de',
    'X-GCExperience': 'GC5',
    'Accept-Language': 'de-AT,de;q=0.9,en;q=0.8',
    ...?extra,
  };

  static Future<http.Response> _tokenPost(
    http.Client client,
    String clientId,
    Map<String, String> body,
  ) => client
      .post(
        Uri.parse(tokenUrl),
        headers: nativeHeaders({
          'Authorization': 'Basic ${base64.encode(utf8.encode('$clientId:'))}',
          'Accept': 'application/json',
          'Content-Type': 'application/x-www-form-urlencoded',
          'Cache-Control': 'no-cache',
        }),
        body: body,
      )
      .timeout(const Duration(seconds: 30));

  /// Exchanges the one-time ticket from the sign-in page for tokens.
  static Future<GarminSession> exchangeTicket(
    http.Client client,
    String ticket, {
    String service = serviceUrl,
  }) async {
    if (!ticket.startsWith('ST-')) {
      throw const GarminFailure(
        'Garmin hat kein gültiges Anmeldeticket geliefert.',
      );
    }
    int? last;
    for (final id in clientIds) {
      final res = await _tokenPost(client, id, {
        'client_id': id,
        'service_ticket': ticket,
        'grant_type': _ticketGrant,
        'service_url': service,
      });
      if (res.statusCode == 429) {
        throw const GarminFailure(
          'Garmin bremst Anmeldungen gerade. Bitte in einigen Minuten erneut anmelden.',
          429,
        );
      }
      last = res.statusCode;
      if (res.statusCode != 200) continue;
      return GarminSession.fromToken(
        jsonDecode(res.body) as Map<String, dynamic>,
        fallbackClientId: id,
      );
    }
    throw GarminFailure(
      'Garmin hat die Anmeldung nicht bestätigt (HTTP $last). Bitte erneut anmelden.',
      last,
    );
  }

  static Future<GarminSession> refresh(
    http.Client client,
    GarminSession session,
  ) async {
    final res = await _tokenPost(client, session.clientId, {
      'grant_type': 'refresh_token',
      'client_id': session.clientId,
      'refresh_token': session.refreshToken,
    });
    if (res.statusCode != 200) {
      throw GarminFailure(
        'Die Garmin-Anmeldung ist abgelaufen. Bitte erneut mit Garmin anmelden.',
        res.statusCode == 429 ? 429 : 401,
      );
    }
    return GarminSession.fromToken(
      jsonDecode(res.body) as Map<String, dynamic>,
      fallbackClientId: session.clientId,
      previousRefresh: session.refreshToken,
    );
  }

  /// Reads the ticket out of the sign-in page's event to the native app.
  static ({String ticket, String service})? ticketFromEvent(String message) {
    try {
      final e = jsonDecode(message);
      if (e is! Map || e['eventType'] != 'USER_AUTHENTICATED') return null;
      final data = e['data'];
      final ticket = data is Map ? data['serviceTicket'] : null;
      if (ticket is! String || !ticket.startsWith('ST-')) return null;
      final service = data['serviceUrl'];
      return (
        ticket: ticket,
        service: service is String && service.isNotEmpty ? service : serviceUrl,
      );
    } on FormatException {
      return null;
    }
  }

  /// Garmin's answer to a sign-in request, as passed on by the page bridge.
  static ({int status, String type, String? ticket, String? service})?
  loginResult(String message) {
    try {
      final e = jsonDecode(message);
      if (e is! Map || e['eventType'] != 'XC_LOGIN_RESULT') return null;
      final ticket = e['ticket'];
      final service = e['service'];
      return (
        status: (e['status'] as num?)?.toInt() ?? 0,
        type: '${e['type'] ?? ''}',
        ticket: ticket is String && ticket.startsWith('ST-') ? ticket : null,
        service: service is String && service.isNotEmpty ? service : null,
      );
    } on FormatException {
      return null;
    }
  }

  /// Plain words for Garmin's refusal of a sign-in attempt.
  static String? explain(int status, String type) => switch (type) {
    'SUCCESSFUL' => null,
    'INVALID_USERNAME_PASSWORD' =>
      'Garmin: E-Mail oder Passwort stimmt nicht. Bitte die E-Mail-Adresse des '
          'Garmin-Kontos verwenden (nicht den Anzeigenamen). Meldest du dich in der '
          'Garmin-App mit Apple oder Google an, hat das Konto kein eigenes Passwort: '
          'über „Forgot Password?“ ein Garmin-Passwort festlegen, dann hier anmelden.',
    'MFA_REQUIRED' =>
      'Garmin hat dir einen Bestätigungscode geschickt (E-Mail oder App). Bitte hier eingeben.',
    'CAPTCHA_REQUIRED' =>
      'Garmin verlangt eine Sicherheitsprüfung. Bitte die Prüfung auf der Seite lösen oder in einigen Minuten erneut versuchen.',
    'ACCOUNT_LOCKED' || 'ACCOUNT_DISABLED' =>
      'Garmin hat das Konto vorübergehend gesperrt. Bitte in der Garmin-App oder auf garmin.com anmelden und die Sperre aufheben.',
    '429' =>
      'Zu viele Anmeldeversuche. Garmin lässt in einigen Minuten wieder zu.',
    _ when status == 429 =>
      'Zu viele Anmeldeversuche. Garmin lässt in einigen Minuten wieder zu.',
    _ when status >= 400 =>
      'Garmin hat die Anmeldung abgelehnt (HTTP $status${type.isEmpty ? '' : ', $type'}).',
    _ => null,
  };

  /// A redirect to the service URL with `?ticket=ST-…` also completes sign-in.
  static ({String ticket, String service})? ticketFromUrl(String url) {
    final uri = Uri.tryParse(url);
    final ticket = uri?.queryParameters['ticket'];
    if (uri == null || ticket == null || !ticket.startsWith('ST-')) return null;
    if (!uri.host.endsWith('garmin.com')) return null;
    return (
      ticket: ticket,
      service: uri
          .replace(queryParameters: const {})
          .toString()
          .replaceAll(RegExp(r'\?$'), ''),
    );
  }
}

/// Tokens of one Garmin sign-in. Kept in the keychain only.
class GarminSession {
  const GarminSession({
    required this.accessToken,
    required this.refreshToken,
    required this.clientId,
    required this.expiresAt,
  });
  final String accessToken, refreshToken, clientId;
  final DateTime expiresAt;

  factory GarminSession.fromToken(
    Map<String, dynamic> token, {
    required String fallbackClientId,
    String? previousRefresh,
  }) {
    final access = token['access_token'];
    final refresh = token['refresh_token'] ?? previousRefresh;
    if (access is! String || access.isEmpty || refresh is! String) {
      throw const GarminFailure('Garmin hat keinen Zugangstoken geliefert.');
    }
    final seconds = token['expires_in'];
    return GarminSession(
      accessToken: access,
      refreshToken: refresh,
      clientId: _clientIdOf(access) ?? fallbackClientId,
      expiresAt: DateTime.now().toUtc().add(
        Duration(seconds: seconds is int && seconds > 0 ? seconds : 3600),
      ),
    );
  }

  static String? _clientIdOf(String jwt) {
    final parts = jwt.split('.');
    if (parts.length < 2) return null;
    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final id = payload is Map ? payload['client_id'] : null;
      return id is String && id.isNotEmpty ? id : null;
    } on FormatException {
      return null;
    }
  }

  bool get expiresSoon => DateTime.now().toUtc().isAfter(
    expiresAt.subtract(const Duration(minutes: 2)),
  );

  String encode() => jsonEncode({
    'access': accessToken,
    'refresh': refreshToken,
    'client': clientId,
    'expires': expiresAt.toIso8601String(),
  });

  static GarminSession? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return GarminSession(
        accessToken: m['access'] as String,
        refreshToken: m['refresh'] as String,
        clientId: m['client'] as String,
        expiresAt: DateTime.parse(m['expires'] as String),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Garmin's sign-in page; pops with the ticket once the user is signed in.
class GarminLoginPage extends StatefulWidget {
  const GarminLoginPage({super.key, this.onResult});

  /// Garmin's answer to each sign-in attempt (HTTP status, result type),
  /// without any credentials; for the diagnosis in the app.
  final void Function(int status, String type)? onResult;

  @override
  State<GarminLoginPage> createState() => GarminLoginPageState();
}

class GarminLoginPageState extends State<GarminLoginPage> {
  @visibleForTesting
  late final WebViewController web;
  bool loading = true, done = false;
  String? notice;

  // The page reports success to `window.GMNEventHandler.handleEvent(json)`,
  // the hook Garmin's own app provides. Garmin's answers to the sign-in
  // requests are passed on as well (status and result only), so the app can
  // explain a refusal and take the ticket straight from a success.
  static const _bridge = r"""
window.GMNEventHandler={handleEvent:function(s){XcGarmin.postMessage(String(s));}};
(function(){
  if (window.__xcHooked) return; window.__xcHooked = true;
  function report(url, status, text) {
    if (!/\/api\/(login|mfa)/.test(String(url))) return;
    var r = {}; try { r = JSON.parse(text) || {}; } catch (e) {}
    var type = (r.responseStatus && r.responseStatus.type) || (r.error && r.error['status-code']) || '';
    XcGarmin.postMessage(JSON.stringify({eventType: 'XC_LOGIN_RESULT', status: status,
      type: String(type), ticket: r.serviceTicketId || null, service: r.serviceURL || null}));
  }
  var f = window.fetch;
  if (f) window.fetch = function(input, init) {
    var url = typeof input === 'string' ? input : (input && input.url) || '';
    return f.apply(this, arguments).then(function(res) {
      try { res.clone().text().then(function(t) { report(url, res.status, t); }); } catch (e) {}
      return res;
    });
  };
  var open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function(m, u) { this.__xcUrl = u; return open.apply(this, arguments); };
  XMLHttpRequest.prototype.send = function() {
    var x = this;
    x.addEventListener('loadend', function() { try { report(x.__xcUrl || '', x.status, x.responseText || ''); } catch (e) {} });
    return send.apply(this, arguments);
  };
})();
""";

  void _finish(({String ticket, String service})? t) {
    if (t == null || done || !mounted) return;
    done = true;
    Navigator.pop(context, t);
  }

  void _message(String message) {
    final t = GarminLogin.ticketFromEvent(message);
    if (t != null) return _finish(t);
    final r = GarminLogin.loginResult(message);
    if (r == null) return;
    widget.onResult?.call(r.status, r.type);
    if (r.ticket != null) {
      return _finish((
        ticket: r.ticket!,
        service: r.service ?? GarminLogin.serviceUrl,
      ));
    }
    final text = GarminLogin.explain(r.status, r.type);
    if (text != null && mounted) setState(() => notice = text);
  }

  @override
  void initState() {
    super.initState();
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'XcGarmin',
        onMessageReceived: (m) => _message(m.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (r) {
            final t = GarminLogin.ticketFromUrl(r.url);
            if (t == null) return NavigationDecision.navigate;
            _finish(t);
            return NavigationDecision.prevent;
          },
          onPageStarted: (_) => web.runJavaScript(_bridge).ignore(),
          onPageFinished: (_) {
            web.runJavaScript(_bridge).ignore();
            if (mounted) setState(() => loading = false);
          },
        ),
      )
      ..setUserAgent(
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
      )
      ..loadRequest(GarminLogin.signInUrl);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bei Garmin anmelden'),
        bottom: loading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            color: scheme.surfaceContainerHighest,
            child: const Text(
              'Das ist die Anmeldeseite von Garmin (sso.garmin.com). Dein Passwort geht direkt an Garmin; '
              'die App erhält nur einen Zugangstoken, der im Schlüsselbund gespeichert wird.',
            ),
          ),
          if (notice != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              color: scheme.errorContainer,
              child: Semantics(
                liveRegion: true,
                child: Text(
                  notice!,
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
            ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: WebViewWidget(controller: web),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
