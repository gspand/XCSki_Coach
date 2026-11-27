import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/xc_design.dart';

void main() {
  test('axes land on round values', () {
    final a = niceAxis(65, 880);
    expect(a.ticks, [0, 250, 500, 750, 1000]);
    final b = niceAxis(7.1, 9.4);
    expect(b.ticks, [7, 8, 9, 10]);
    // Race times in hours, ticks on 5 or 10 minutes.
    final c = niceAxis(
      2.1,
      2.66,
      steps: const [1 / 60, 2 / 60, 5 / 60, 10 / 60, 15 / 60, .5, 1],
    );
    for (final t in c.ticks) {
      expect((t * 60).roundToDouble(), closeTo(t * 60, 1e-6));
      expect((t * 60).round() % 5, 0);
    }
  });

  testWidgets('hovering a chart shows the values of that day', (tester) async {
    final out = Platform.environment['XC_PREVIEW_OUT'];
    if (out != null) {
      final fonts =
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
      await tester.runAsync(() async {
        final loader = FontLoader('Roboto');
        for (final f in ['Roboto-Regular.ttf', 'Roboto-Bold.ttf']) {
          loader.addFont(
            Future.value(
              ByteData.sublistView(File('$fonts/$f').readAsBytesSync()),
            ),
          );
        }
        await loader.load();
      });
    }
    tester.view.physicalSize = const Size(700, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final start = DateTime(2026, 9, 1);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: xcTheme(),
        home: RepaintBoundary(
          key: key,
          child: Scaffold(
            body: Builder(
              builder: (context) {
                final c = XcColors.of(context);
                return Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      XcLineChart(
                        unit: 'ms',
                        band: (63, 85, c.ok, 'normal'),
                        series: [
                          (
                            'HRV',
                            c.lactate,
                            [
                              for (var i = 0; i < 60; i++)
                                (
                                  x: start.add(Duration(days: i)),
                                  y: i % 9 == 4 ? null : 70 + (i % 7) * 2.5,
                                ),
                            ],
                            false,
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      XcBarChart(
                        unit: 'h',
                        barNames: const ['Geplant', 'Durchgeführt'],
                        groups: [
                          for (var w = 0; w < 8; w++)
                            (
                              '${w + 1}.',
                              [
                                [(4.0 + w % 3, c.planned, true)],
                                [(3.0 + w % 4, c.accent, false)],
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(1, 1));
    await gesture.moveTo(const Offset(400, 80));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    if (out != null) {
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/chart-hover.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
    await gesture.moveTo(const Offset(300, 330));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
