// Renders the app icon for iOS, macOS and Android from code, so the mark of
// the sidebar and the app icon stay one design.
//
//   flutter test tool/app_icon_test.dart
//
// writes build/app_icon/icon_1024.png (square, opaque – iOS, Android) and
// build/app_icon/icon_macos_1024.png (rounded with margin – macOS).
// tool/make_icons.sh scales them into the platform folders.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _bgTop = Color(0xff1c5450);
const _bgBottom = Color(0xff0a2226);
const _lime = Color(0xffd9ef86);
const _mint = Color(0xff7fd3a8);

void _paint(
  Canvas canvas,
  double s, {
  required bool rounded,
  bool foregroundOnly = false,
}) {
  // Android adaptive icon: the mark alone inside the 66 % safe zone.
  final inset = foregroundOnly
      ? s * .19
      : rounded
      ? s * .1
      : 0.0;
  final box = Rect.fromLTWH(inset, inset, s - 2 * inset, s - 2 * inset);
  final r = RRect.fromRectAndRadius(box, Radius.circular(box.width * .225));
  if (!foregroundOnly) _background(canvas, s, box, r, rounded: rounded);
  _mark(canvas, box);
}

void _background(
  Canvas canvas,
  double s,
  Rect box,
  RRect r, {
  required bool rounded,
}) {
  if (rounded) {
    canvas.drawRRect(
      r.shift(Offset(0, s * .012)),
      Paint()
        ..color = Colors.black.withValues(alpha: .28)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * .018),
    );
    canvas.clipRRect(r);
  }
  canvas.drawRect(
    box,
    Paint()
      ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, [
        _bgTop,
        _bgBottom,
      ]),
  );
  // Morning glow behind the peak.
  canvas.drawCircle(
    Offset(box.left + box.width * .62, box.top + box.height * .34),
    box.width * .42,
    Paint()
      ..shader = ui.Gradient.radial(
        Offset(box.left + box.width * .62, box.top + box.height * .34),
        box.width * .42,
        [_lime.withValues(alpha: .22), _lime.withValues(alpha: 0)],
      ),
  );
}

void _mark(Canvas canvas, Rect box) {
  Offset p(double x, double y) =>
      Offset(box.left + box.width * x, box.top + box.height * y);
  final w = box.width;
  // Ridge: the sidebar mark, bold.
  final ridge = Paint()
    ..shader = ui.Gradient.linear(p(.18, .3), p(.84, .62), [_lime, _mint])
    ..style = PaintingStyle.stroke
    ..strokeWidth = w * .062
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  canvas.drawPath(
    Path()
      ..moveTo(p(.16, .6).dx, p(.16, .6).dy)
      ..lineTo(p(.42, .24).dx, p(.42, .24).dy)
      ..lineTo(p(.56, .43).dx, p(.56, .43).dy)
      ..lineTo(p(.67, .31).dx, p(.67, .31).dy)
      ..lineTo(p(.86, .6).dx, p(.86, .6).dy),
    ridge,
  );
  // The trail: two grooves winding towards the mountain, narrowing with
  // the distance.
  final track = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  for (final (x0, cx, x1) in [(.2, .46, .475), (.62, .64, .525)]) {
    canvas.drawPath(
      Path()
        ..moveTo(p(x0, .98).dx, p(x0, .98).dy)
        ..quadraticBezierTo(p(cx, .84).dx, p(cx, .84).dy, p(x1, .68).dx, p(x1, .68).dy),
      track
        ..strokeWidth = w * .04
        ..shader = ui.Gradient.linear(p(.5, .98), p(.5, .68), [
          _lime,
          _lime.withValues(alpha: .25),
        ]),
    );
  }
}

Future<void> _write(
  String path, {
  required bool rounded,
  bool foregroundOnly = false,
}) async {
  const s = 1024.0;
  final recorder = ui.PictureRecorder();
  _paint(
    Canvas(recorder),
    s,
    rounded: rounded,
    foregroundOnly: foregroundOnly,
  );
  final image = await recorder.endRecording().toImage(1024, 1024);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  testWidgets('render app icon', (tester) async {
    await tester.runAsync(() async {
      await _write('build/app_icon/icon_1024.png', rounded: false);
      await _write('build/app_icon/icon_macos_1024.png', rounded: true);
      await _write(
        'build/app_icon/icon_foreground_1024.png',
        rounded: false,
        foregroundOnly: true,
      );
    });
  });
}
