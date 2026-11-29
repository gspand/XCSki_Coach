import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/provider_import.dart';
import 'package:xc_ski_coach/xc_design.dart';

/// iPhone 12 / 13 / 14 (390×844 pt) and iPhone SE (375×667 pt), each with
/// the notch or home indicator insets of the real device.
const phones = <(String, Size, EdgeInsets)>[
  ('iPhone 12', Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
  ('iPhone SE', Size(375, 667), EdgeInsets.only(top: 20)),
];

/// Standard text and the largest size the layouts must hold (iOS
/// "Larger Text" about two steps up).
const textScales = [1.0, 1.3];

/// Puts the test view into the shape of [phone] at [scale].
void usePhone(
  WidgetTester tester,
  (String, Size, EdgeInsets) phone,
  double scale,
) {
  final (_, size, insets) = phone;
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = size * 3;
  tester.view.padding = FakeViewPadding(
    top: insets.top * 3,
    bottom: insets.bottom * 3,
  );
  tester.view.viewPadding = tester.view.padding;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Collects every layout overflow instead of stopping at the first one,
/// so one run lists all places that do not fit.
class OverflowLog {
  OverflowLog() {
    _previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString();
      if (!text.contains('overflowed')) {
        _previous?.call(details);
        return;
      }
      var chain = '';
      for (final node
          in details.informationCollector?.call() ??
              const <DiagnosticsNode>[]) {
        if (node.value case DebugCreator creator) {
          chain = creator.element.debugGetCreatorChain(14);
        }
      }
      entries.add('[$where] ${text.split('\n').first}\n    $chain');
    };
  }

  FlutterExceptionHandler? _previous;
  final entries = <String>[];
  String where = '';

  void close() => FlutterError.onError = _previous;

  /// Notes every word that the layout splits over two lines, such as
  /// "Grundlagenausda-uer" under a headline that is too large.
  void checkWords() {
    final word = RegExp(r'[\p{L}\p{N}]{2,}', unicode: true);
    void visit(RenderObject o) {
      if (o is RenderParagraph && o.attached && o.hasSize) {
        final text = o.text.toPlainText(includeSemanticsLabels: false);
        for (final m in word.allMatches(text)) {
          final boxes = o.getBoxesForSelection(
            TextSelection(baseOffset: m.start, extentOffset: m.end),
          );
          if (boxes.map((b) => b.top.round()).toSet().length > 1) {
            var chain = '';
            if (o.debugCreator case DebugCreator creator) {
              chain = creator.element.debugGetCreatorChain(25);
            }
            final e =
                '[$where] word split over lines: "${m[0]}" in "$text"'
                '${Platform.environment['PHONE_FIT_CHAIN'] == null ? '' : '\n    $chain'}';
            if (!entries.contains(e)) entries.add(e);
          }
        }
      }
      o.visitChildren(visit);
    }

    for (final view in WidgetsBinding.instance.renderViews) {
      visit(view);
    }
  }
}

/// Scrolls every downward list on screen to its end, so lazily built
/// rows are laid out too.
Future<void> scrollThrough(WidgetTester tester, OverflowLog log) async {
  for (var i = 0; i < 30; i++) {
    log.checkWords();
    await shot(tester, '${log.where}_$i');
    final lists = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    var moved = false;
    for (final e in lists.evaluate()) {
      final state = (e as StatefulElement).state as ScrollableState;
      final p = state.position;
      if (p.pixels < p.maxScrollExtent) {
        p.jumpTo(
          (p.pixels + p.viewportDimension * .8).clamp(0, p.maxScrollExtent),
        );
        moved = true;
      }
    }
    await tester.pump();
    if (!moved) break;
  }
  await settle(tester);
  log.checkWords();
}

/// pumpAndSettle that tolerates endless progress indicators.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (!tester.binding.hasScheduledFrame) return;
  }
}

final _shotKey = GlobalKey();

/// The app's own MaterialApp setup around [home].
Widget phoneApp(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: const Locale('de', 'AT'),
  supportedLocales: const [Locale('de', 'AT')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  theme: xcTheme(),
  builder: (context, child) => RepaintBoundary(
    key: _shotKey,
    child: PaletteScope(child: child!),
  ),
  home: home,
);

/// Saves the current screen as PNG when PHONE_FIT_SHOTS names a folder,
/// for looking at the layouts by eye.
Future<void> shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['PHONE_FIT_SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// The real typefaces, so text takes the width it takes on the phone
/// (the test font draws every glyph a full em wide).
Future<void> loadAppFonts() async {
  final root = File(
    Platform.resolvedExecutable,
  ).parent.parent.parent.parent.parent.path;
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
      );
    }
    await loader.load();
  }

  final material =
      '${Platform.environment['FLUTTER_ROOT'] ?? root}'
      '/bin/cache/artifacts/material_fonts';
  await load('Roboto', [
    for (final w in ['Regular', 'Medium', 'Bold', 'Light'])
      '$material/Roboto-$w.ttf',
  ]);
  await load('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  await load('Inter', [
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'])
      'assets/fonts/inter/Inter-$w.ttf',
  ]);
}

/// Two profiles with a month of Garmin skiing and a race goal, enough
/// that every card, day and unit has content to lay out.
CoachStore seededStore() {
  final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
  final now = DateTime.now().toUtc();
  for (final a in s.athletes) {
    for (var d = 1; d < 30; d += 2) {
      s.storage.saveNormalizedSession(
        garminSession({
          'providerActivityId': '${a.id}-$d',
          'title': d % 4 == 1
              ? 'Skating Intervalle am Berg mit Doppelstock'
              : 'Klassisch Grundlage lang im Gelände',
          'activityType': d % 4 == 1
              ? 'skate_skiing_ws'
              : 'cross_country_skiing',
          'startedAt': now.subtract(Duration(days: d)).toIso8601String(),
          'elapsedTime': 3600 + d * 300,
          'movingTime': 3500 + d * 300,
          'distance': 14.5 + d,
          'averageHr': 141,
          'maxHr': 178,
        }, a.id),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.goals.saveGoal(
      TrainingGoal(
        name: 'König-Ludwig-Lauf Klassisch 50 km',
        day: CalendarDay.ofLocal(DateTime.now().add(const Duration(days: 60))),
        modality: TrainingModality.values.first,
        distanceKm: 50,
        targetSeconds: 3 * 3600 + 15 * 60,
      ),
      id: 'goal-${a.id}',
      organizationId: organization,
      athleteId: a.id,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
  }
  return s;
}

/// Scrolls [target] to the middle of the screen and taps it.
Future<void> tapCentered(WidgetTester tester, Finder target) async {
  await tester.runAsync(() async {});
  await Scrollable.ensureVisible(tester.element(target.first), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(target.first);
  await tester.pumpAndSettle();
}
