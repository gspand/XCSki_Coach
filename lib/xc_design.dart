/// The XC Ski Coach design system: one set of colors, spacing, type and
/// components for every screen. See docs/DESIGN_SYSTEM.md.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/ui/design_system.dart' show GiuliaTokens;
import 'package:flutter/rendering.dart';

/// Spacing on a 4/8 grid.
/// The typeface of the app: Inter (SIL Open Font License, bundled in
/// assets/fonts/inter) with real weights 400–800 and tabular figures.
const xcFont = 'Inter';

abstract final class Gap {
  static const xs = 4.0, s = 8.0, m = 16.0, l = 24.0, xl = 32.0;
}

abstract final class Radii {
  static const card = 18.0, chip = 10.0, bar = 3.0;
}

/// Palette of the current theme for painters and helpers without a
/// BuildContext; the app root keeps it in sync with light or dark mode.
XcColors activePalette = XcColors.light;

/// Keeps [activePalette] in step with the theme. When light and dark
/// switch, every element below is rebuilt once so that helpers reading the
/// palette directly follow along.
class PaletteScope extends StatefulWidget {
  const PaletteScope({super.key, required this.child});
  final Widget child;

  @override
  State<PaletteScope> createState() => _PaletteScopeState();
}

class _PaletteScopeState extends State<PaletteScope> {
  XcColors? last;

  static void _rebuild(Element e) {
    e.markNeedsBuild();
    e.visitChildren(_rebuild);
  }

  @override
  Widget build(BuildContext context) {
    final palette = XcColors.of(context);
    activePalette = palette;
    // Older screens of the coach package read GiuliaTokens; they follow.
    GiuliaTokens.dark = palette.isDark;
    if (last != null && !identical(last, palette)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.visitChildElements(_rebuild);
      });
    }
    last = palette;
    return widget.child;
  }
}

/// Semantic and data colors. Data colors keep their meaning everywhere:
/// heart rate orange, power blue, lactate violet.
@immutable
class XcColors extends ThemeExtension<XcColors> {
  const XcColors({
    required this.page,
    required this.surface,
    required this.surfaceMuted,
    required this.hero,
    required this.onHero,
    required this.onHeroMuted,
    required this.ink,
    required this.muted,
    required this.line,
    required this.accent,
    required this.action,
    required this.onAction,
    required this.ok,
    required this.warn,
    required this.alert,
    required this.heartRate,
    required this.power,
    required this.lactate,
    required this.planned,
    required this.sports,
    required this.zones,
  });

  final Color page, surface, surfaceMuted, hero, onHero, onHeroMuted;
  final Color ink, muted, line, accent, action, onAction;
  final Color ok, warn, alert;
  final Color heartRate, power, lactate, planned;

  /// Ski/Ercolina, Rad, Laufen, Sonstiges.
  final List<Color> sports;

  /// Z1–Z5 (Olympiatoppen).
  final List<Color> zones;

  static const light = XcColors(
    page: Color(0xfff4f5f0),
    surface: Colors.white,
    surfaceMuted: Color(0xfff1f4ef),
    hero: Color(0xff123b3c),
    onHero: Colors.white,
    onHeroMuted: Color(0xffc2d5ce),
    ink: Color(0xff172d29),
    muted: Color(0xff4d625b),
    line: Color(0xffd5ddd7),
    accent: Color(0xff15745e),
    action: Color(0xffd9ef86),
    onAction: Color(0xff122829),
    ok: Color(0xff15745e),
    warn: Color(0xff94560f),
    alert: Color(0xffa3402e),
    heartRate: Color(0xffc2571a),
    power: Color(0xff2f67a3),
    lactate: Color(0xff7a4aa8),
    planned: Color(0xff9fb3a9),
    sports: [
      Color(0xff15745e),
      Color(0xff2f67a3),
      Color(0xffb7872f),
      Color(0xff8c9a94),
    ],
    zones: [
      Color(0xff7fb8a4),
      Color(0xff2f8f73),
      Color(0xffd0a23b),
      Color(0xffd06a2b),
      Color(0xffa3402e),
    ],
  );

  static const dark = XcColors(
    page: Color(0xff0d1715),
    surface: Color(0xff15221f),
    surfaceMuted: Color(0xff1b2a26),
    hero: Color(0xff0f3130),
    onHero: Color(0xffeef4f1),
    onHeroMuted: Color(0xffa9c2b9),
    ink: Color(0xffe6eee9),
    muted: Color(0xffa3b5ad),
    line: Color(0xff2c3d38),
    accent: Color(0xff5cc3a2),
    action: Color(0xffd9ef86),
    onAction: Color(0xff122829),
    ok: Color(0xff5cc3a2),
    warn: Color(0xffe0a64e),
    alert: Color(0xffef8a74),
    heartRate: Color(0xfff08a4b),
    power: Color(0xff74a7e0),
    lactate: Color(0xffb995e0),
    planned: Color(0xff5d726a),
    sports: [
      Color(0xff5cc3a2),
      Color(0xff74a7e0),
      Color(0xffdcb15a),
      Color(0xff98a8a1),
    ],
    zones: [
      Color(0xff8fcab5),
      Color(0xff4fb08f),
      Color(0xffe0b54f),
      Color(0xffeb8a4d),
      Color(0xffef8a74),
    ],
  );

  bool get isDark => page.computeLuminance() < .2;

  static XcColors of(BuildContext context) =>
      Theme.of(context).extension<XcColors>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  XcColors copyWith() => this;

  @override
  XcColors lerp(ThemeExtension<XcColors>? other, double t) =>
      t < .5 ? this : (other as XcColors? ?? this);
}

/// Type scale: 16 body, 13 chart labels, 20–24 section titles, large
/// figures only for a few key values.
abstract final class XcType {
  static const _tab = [FontFeature.tabularFigures()];
  static TextStyle title(XcColors c) => TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w800,
    color: c.ink,
    letterSpacing: -.7,
    height: 1.15,
  );
  static TextStyle section(XcColors c) => TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    color: c.ink,
    letterSpacing: -.35,
    height: 1.2,
  );
  static TextStyle body(XcColors c) =>
      TextStyle(fontSize: 15, color: c.ink, height: 1.35);
  static TextStyle small(XcColors c) =>
      TextStyle(fontSize: 13, color: c.muted, height: 1.3);
  static TextStyle label(XcColors c) => TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 1,
    color: c.muted,
  );
  static TextStyle figure(XcColors c, {Color? color, double size = 28}) =>
      TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color ?? c.ink,
        letterSpacing: -.6,
        fontFeatures: _tab,
      );
  static TextStyle number(XcColors c, {Color? color}) => TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: color ?? c.ink,
    fontFeatures: _tab,
  );
}

/// Text that never breaks inside a word. German compounds such as
/// "Grundlagenausdauer" in a large headline can be wider than a phone; the
/// font then shrinks just enough for the longest word to fit one line, down
/// to [minScale] of its size. Ordinary text keeps its size and wraps between
/// words as before. Builds a plain [Text]; unlike a LayoutBuilder it answers
/// intrinsic size queries, so it may sit in IntrinsicHeight rows and tables.
class XcFitText extends StatelessWidget {
  const XcFitText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.minScale = .6,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final double minScale;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final factors = <double, double>{};
    double factor(double width) => factors.putIfAbsent(width, () {
      if (!width.isFinite || width <= 0) return 1;
      var widest = 0.0;
      for (final word in text.split(RegExp(r'\s+'))) {
        if (word.isEmpty) continue;
        final p = TextPainter(
          text: TextSpan(text: word, style: base),
          textScaler: scaler,
          textDirection: direction,
          maxLines: 1,
        )..layout();
        widest = math.max(widest, p.width);
        p.dispose();
      }
      // A hair below the exact ratio, so rounding never breaks the word.
      return widest <= width ? 1 : math.max(minScale, width / widest * .98);
    });
    TextStyle fitted(double width) {
      final f = factor(width);
      if (f == 1) return base;
      return base.copyWith(
        fontSize: (base.fontSize ?? 14) * f,
        letterSpacing: base.letterSpacing == null
            ? null
            : base.letterSpacing! * f,
      );
    }

    Size measure(double width, {bool widest = false}) {
      final p = TextPainter(
        text: TextSpan(text: text, style: widest ? base : fitted(width)),
        textScaler: scaler,
        textDirection: direction,
        textAlign: textAlign ?? TextAlign.start,
        maxLines: maxLines,
        ellipsis: overflow == TextOverflow.ellipsis ? '\u2026' : null,
      )..layout(maxWidth: width);
      final size = widest
          ? Size(p.minIntrinsicWidth * minScale, p.maxIntrinsicWidth)
          : p.size;
      p.dispose();
      return size;
    }

    return _FitLayout(
      measure: measure,
      builder: (context, box) => Text(
        text,
        style: fitted(box.maxWidth),
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      ),
    );
  }
}

/// A LayoutBuilder that can report its size without building: [measure]
/// gives the text size for a width (or, with widest, the min and max
/// intrinsic widths as width and height).
class _FitLayout extends ConstrainedLayoutBuilder<BoxConstraints> {
  const _FitLayout({required this.measure, required super.builder});
  final Size Function(double width, {bool widest}) measure;

  @override
  _RenderFitLayout createRenderObject(BuildContext context) =>
      _RenderFitLayout(measure);

  @override
  void updateRenderObject(BuildContext context, _RenderFitLayout renderObject) {
    if (renderObject.measure != measure) {
      renderObject.measure = measure;
      renderObject.markNeedsLayout();
    }
  }
}

class _RenderFitLayout extends RenderBox
    with
        RenderObjectWithChildMixin<RenderBox>,
        RenderObjectWithLayoutCallbackMixin,
        RenderAbstractLayoutBuilderMixin<BoxConstraints, RenderBox> {
  _RenderFitLayout(this.measure);
  Size Function(double width, {bool widest}) measure;

  @override
  double computeMinIntrinsicWidth(double height) =>
      measure(double.infinity, widest: true).width.ceilToDouble();

  @override
  double computeMaxIntrinsicWidth(double height) =>
      measure(double.infinity, widest: true).height.ceilToDouble();

  @override
  double computeMinIntrinsicHeight(double width) =>
      measure(width).height.ceilToDouble();

  @override
  double computeMaxIntrinsicHeight(double width) =>
      measure(width).height.ceilToDouble();

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final s = measure(constraints.maxWidth);
    return constraints.constrain(
      Size(s.width.ceilToDouble(), s.height.ceilToDouble()),
    );
  }

  @override
  void performLayout() {
    runLayoutCallback();
    if (child case final child?) {
      child.layout(constraints, parentUsesSize: true);
      size = constraints.constrain(child.size);
    } else {
      size = constraints.smallest;
    }
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      child?.getDistanceToActualBaseline(baseline);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      child?.hitTest(result, position: position) ?? false;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child case final child?) context.paintChild(child, offset);
  }
}

/// Austrian number format with a decimal comma.
String deNumber(num v, [int digits = 0]) =>
    v.toStringAsFixed(digits).replaceFirst('.', ',');

/// The one card of the app: title, optional key figure, a time reference,
/// content, an optional source line and a consistent path to details.
class XcCard extends StatelessWidget {
  const XcCard({
    super.key,
    required this.title,
    required this.child,
    this.period,
    this.figure,
    this.figureUnit,
    this.source,
    this.onDetails,
    this.detailsLabel = 'Details',
    this.icon,
    this.semantics,
  });

  final String title;
  final String? period, figure, figureUnit, source, semantics;
  final Widget child;
  final VoidCallback? onDetails;
  final String detailsLabel;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Semantics(
      container: true,
      label: semantics,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          Gap.m + 4,
          Gap.m + 2,
          Gap.m + 4,
          Gap.s + 4,
        ),
        decoration: xcSurface(c),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // No LayoutBuilder here: cards sit inside IntrinsicHeight rows.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null) ...[
                  XcIconBadge(icon!),
                  const SizedBox(width: Gap.s + 4),
                ],
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      XcFitText(title, style: XcType.section(c)),
                      if (period != null) Text(period!, style: XcType.small(c)),
                    ],
                  ),
                ),
                if (source != null && source!.isNotEmpty) XcInfo(source!),
                if (figure != null) ...[
                  const SizedBox(width: Gap.s),
                  // At most 40 % of the free width; the title keeps the rest.
                  Flexible(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: figure,
                              style: XcType.figure(c, size: 22),
                            ),
                            if (figureUnit != null)
                              TextSpan(
                                text: ' $figureUnit',
                                style: XcType.small(c),
                              ),
                          ],
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: Gap.m - 4),
            child,
            // Method and source sit behind the ⓘ in the header; the card
            // itself shows only the chart and the way to the details.
            if (onDetails != null) ...[
              const SizedBox(height: Gap.xs),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onDetails,
                  child: Text('$detailsLabel ›'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The one surface of cards and tiles: hairline, soft layered shadow in
/// light mode, a slightly lifted surface in dark mode.
BoxDecoration xcSurface(
  XcColors c, {
  Color? color,
  double radius = Radii.card,
}) => BoxDecoration(
  color: color ?? c.surface,
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: c.line.withValues(alpha: c.isDark ? .9 : .65)),
  boxShadow: c.isDark
      ? const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 18,
            offset: Offset(0, 6),
            spreadRadius: -8,
          ),
        ]
      : const [
          BoxShadow(
            color: Color(0x0A0F2B26),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
          BoxShadow(
            color: Color(0x120F2B26),
            blurRadius: 28,
            offset: Offset(0, 10),
            spreadRadius: -10,
          ),
        ],
);

/// Card icon on a tinted rounded square.
class XcIconBadge extends StatelessWidget {
  const XcIconBadge(this.icon, {super.key, this.color, this.size = 30});
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final tint = color ?? c.accent;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: c.isDark ? .18 : .11),
        borderRadius: BorderRadius.circular(size * .3),
      ),
      child: Icon(icon, size: size * .6, color: tint),
    );
  }
}

/// The dark hero surface (goal, way to the goal, sidebar): a deep pine
/// gradient with a faint aurora glow – the one place with atmosphere.
class XcHeroSurface extends StatelessWidget {
  const XcHeroSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Gap.l),
    this.radius = Radii.card,
  });
  final Widget child;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        decoration: xcHeroGradient(c),
        child: CustomPaint(
          painter: _AuroraPainter(c),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

BoxDecoration xcHeroGradient(XcColors c) => BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color.lerp(c.hero, const Color(0xff1f5a55), .55)!,
      c.hero,
      Color.lerp(c.hero, Colors.black, .28)!,
    ],
    stops: const [0, .45, 1],
  ),
);

class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.c);
  final XcColors c;

  @override
  void paint(Canvas canvas, Size size) {
    void glow(Offset center, double r, Color color) {
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: center, radius: r)),
      );
    }

    final r = math.max(size.width, size.height);
    glow(
      Offset(size.width * .92, -size.height * .1),
      r * .55,
      c.action.withValues(alpha: .10),
    );
    glow(
      Offset(size.width * .1, size.height * 1.1),
      r * .5,
      const Color(0xff4fc3a1).withValues(alpha: .10),
    );
  }

  @override
  bool shouldRepaint(_AuroraPainter old) => old.c != c;
}

/// Explanation on demand: an ⓘ that shows [text] on hover or tap.
class XcInfo extends StatelessWidget {
  const XcInfo(this.text, {super.key, this.color, this.size = 18});
  final String text;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Tooltip(
      message: text,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 12),
      waitDuration: const Duration(milliseconds: 250),
      constraints: const BoxConstraints(maxWidth: 380),
      padding: const EdgeInsets.all(12),
      textStyle: TextStyle(
        fontFamily: xcFont,
        color: c.onHero,
        fontSize: 12.5,
        height: 1.4,
      ),
      child: Semantics(
        label: 'Erklärung: $text',
        button: true,
        child: Padding(
          padding: const EdgeInsets.only(left: 6, top: 2),
          child: Icon(
            Icons.info_outline,
            size: size,
            color: color ?? c.muted.withValues(alpha: .8),
          ),
        ),
      ),
    );
  }
}

/// A designed empty or partial state: what is missing and why.
class DataState extends StatelessWidget {
  const DataState(this.text, {super.key, this.warn = false});
  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Container(
      padding: const EdgeInsets.all(Gap.m - 4),
      decoration: BoxDecoration(
        color: c.surfaceMuted,
        borderRadius: BorderRadius.circular(Radii.chip),
        border: Border.all(color: c.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warn ? Icons.info_outline : Icons.remove_circle_outline,
            size: 18,
            color: warn ? c.warn : c.muted,
          ),
          const SizedBox(width: Gap.s),
          Expanded(
            child: Text(
              text,
              style: XcType.small(c).copyWith(color: warn ? c.warn : c.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// Colored dot plus text: status never depends on color alone.
class Legend extends StatelessWidget {
  const Legend(this.items, {super.key});
  final List<(Color, String, bool)> items;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Wrap(
      spacing: Gap.m - 4,
      runSpacing: Gap.xs,
      children: [
        for (final (color, text, outlined) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: outlined ? Colors.transparent : color,
                  border: Border.all(color: color, width: 2),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 6),
              Text(text, style: XcType.small(c)),
            ],
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------- charts

/// A point of a series; null value = gap, never zero.
typedef ChartPoint = ({DateTime x, double? y});

/// Round axis: bounds and ticks on 1, 2, 2.5, 5 × 10ⁿ (or on [steps]).
({double lo, double hi, List<double> ticks}) niceAxis(
  double lo,
  double hi, {
  int target = 4,
  List<double>? steps,
}) {
  if (hi - lo < 1e-9) {
    final d = lo.abs() < 1e-9 ? 1.0 : lo.abs() * .1;
    lo -= d;
    hi += d;
  }
  final raw = (hi - lo) / target;
  double step;
  if (steps != null) {
    step = steps.firstWhere((v) => v >= raw, orElse: () => steps.last);
  } else {
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final f = raw / mag;
    step =
        (f <= 1
            ? 1
            : f <= 2
            ? 2
            : f <= 2.5
            ? 2.5
            : f <= 5
            ? 5
            : 10) *
        mag;
  }
  final a = (lo / step).floor() * step, b = (hi / step).ceil() * step;
  return (
    lo: a,
    hi: b,
    ticks: [for (var v = a; v <= b + step * .001; v += step) v],
  );
}

const _shortMonths = [
  'Jan',
  'Feb',
  'Mär',
  'Apr',
  'Mai',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Okt',
  'Nov',
  'Dez',
];

/// Date label for an axis: day for short spans, month for long ones.
String axisDate(DateTime t, {required bool long}) => long
    ? '${_shortMonths[t.month - 1]} ${(t.year % 100).toString().padLeft(2, '0')}'
    : '${t.day}.${t.month}.';

TextStyle _axisStyle(XcColors c) => TextStyle(
  fontFamily: xcFont,
  fontSize: 11.5,
  color: c.muted,
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// Floating readout drawn on a chart: a title and colored value rows.
void _paintTooltip(
  Canvas canvas,
  Size size,
  XcColors c,
  double anchorX,
  String title,
  List<(Color, String)> rows,
) {
  final tp = TextPainter(textDirection: TextDirection.ltr);
  final lines = <TextPainter>[];
  tp.text = TextSpan(
    text: title,
    style: TextStyle(
      fontFamily: xcFont,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: c.onHero,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
  tp.layout();
  var width = tp.width;
  for (final (_, text) in rows) {
    final l = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: xcFont,
          fontSize: 12,
          color: c.onHero,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    )..layout();
    lines.add(l);
    width = math.max(width, l.width + 14);
  }
  const pad = 8.0, lineH = 17.0;
  final boxW = width + 2 * pad;
  final boxH = pad * 2 + tp.height + rows.length * lineH;
  var x = anchorX + 12;
  if (x + boxW > size.width) x = anchorX - 12 - boxW;
  x = x.clamp(0, math.max(0, size.width - boxW)).toDouble();
  final box = RRect.fromRectAndRadius(
    Rect.fromLTWH(x, 2, boxW, boxH),
    const Radius.circular(8),
  );
  canvas.drawRRect(
    box.shift(const Offset(0, 2)),
    Paint()
      ..color = Colors.black.withValues(alpha: .18)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
  );
  canvas.drawRRect(box, Paint()..color = c.hero.withValues(alpha: .96));
  tp.paint(canvas, Offset(x + pad, 2 + pad));
  for (final (i, (color, _)) in rows.indexed) {
    final top = 2 + pad + tp.height + i * lineH + 3;
    canvas.drawCircle(
      Offset(x + pad + 4, top + lines[i].height / 2),
      4,
      Paint()..color = color,
    );
    lines[i].paint(canvas, Offset(x + pad + 14, top));
  }
}

/// Line chart: round y-axis, distributed date axis, gaps stay gaps,
/// hover / touch crosshair with a floating readout.
class XcLineChart extends StatefulWidget {
  const XcLineChart({
    super.key,
    required this.series,
    required this.unit,
    this.height = 140,
    this.digits = 0,
    this.zeroBased = false,
    this.format,
    this.band,
    this.area = false,
    this.tickSteps,
    this.markers = const [],
    this.monthAxis = false,
  });

  /// Month names without year on the date axis (season overlays).
  final bool monthAxis;

  /// (name, color, points, dashed).
  final List<(String, Color, List<ChartPoint>, bool)> series;
  final String unit;
  final double height;
  final int digits;
  final bool zeroBased;

  /// Value text instead of a number with [digits] (e.g. a race time).
  final String Function(double)? format;

  /// A shaded horizontal range (low, high, color, label), e.g. a normal range.
  final (double, double, Color, String)? band;

  /// Fill the area under the first series.
  final bool area;

  /// Allowed tick distances (e.g. minutes for a clock axis).
  final List<double>? tickSteps;

  /// Horizontal reference lines (value, color, label).
  final List<(double, Color, String)> markers;

  String text(double v) => format?.call(v) ?? deNumber(v, digits);

  @override
  State<XcLineChart> createState() => _XcLineChartState();
}

class _XcLineChartState extends State<XcLineChart> {
  int? selected;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final all = [
      for (final s in widget.series)
        for (final p in s.$3)
          if (p.y != null) p.y!,
    ];
    if (all.isEmpty) {
      return const DataState('Keine Werte im gewählten Zeitraum.');
    }
    final first = widget.series.first.$3;
    var lo = all.reduce(math.min);
    var hi = all.reduce(math.max);
    if (widget.band case (final bLo, final bHi, _, _)) {
      lo = math.min(lo, bLo);
      hi = math.max(hi, bHi);
    }
    for (final m in widget.markers) {
      lo = math.min(lo, m.$1);
      hi = math.max(hi, m.$1);
    }
    if (widget.zeroBased) lo = math.min(0, lo);
    final axis = niceAxis(
      lo,
      hi,
      steps: widget.tickSteps,
      target: widget.height < 100 ? 2 : 4,
    );
    // Non-negative data never gets a negative axis.
    final yLo = lo >= 0 ? math.max(0.0, axis.lo) : axis.lo;
    final ticks = [
      for (final t in axis.ticks)
        if (t >= yLo - 1e-9) t,
    ];
    final measure = TextPainter(textDirection: TextDirection.ltr);
    var left = 0.0;
    for (final t in ticks) {
      measure
        ..text = TextSpan(text: widget.text(t), style: _axisStyle(c))
        ..layout();
      left = math.max(left, measure.width);
    }
    left += 10;
    String d(DateTime t) => '${t.day}.${t.month}.${t.year}';
    final lastValues = [
      for (final s in widget.series)
        () {
          ChartPoint? v;
          for (final p in s.$3) {
            if (p.y != null) v = p;
          }
          return '${s.$1} zuletzt ${v == null ? 'kein Wert' : '${widget.text(v.y!)} ${widget.unit} am ${d(v.x)}'}';
        }(),
    ].join('; ');
    void pick(double dx, double width) {
      final i =
          ((dx - left) / math.max(1, width - left - 7) * (first.length - 1))
              .round()
              .clamp(0, first.length - 1);
      if (i != selected) setState(() => selected = i);
    }

    return Semantics(
      label:
          'Verlauf ${widget.series.map((s) => s.$1).join(', ')} von ${d(first.first.x)} bis ${d(first.last.x)}, '
          'Bereich ${widget.text(lo)} bis ${widget.text(hi)} ${widget.unit}. $lastValues.'
          '${widget.band == null ? '' : ' ${widget.band!.$4}: ${widget.text(widget.band!.$1)} bis ${widget.text(widget.band!.$2)}.'}',
      child: SizedBox(
        height: widget.height + 22,
        child: LayoutBuilder(
          builder: (context, box) => MouseRegion(
            onHover: (e) => pick(e.localPosition.dx, box.maxWidth),
            onExit: (_) => setState(() => selected = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (e) => pick(e.localPosition.dx, box.maxWidth),
              onHorizontalDragUpdate: (e) =>
                  pick(e.localPosition.dx, box.maxWidth),
              child: CustomPaint(
                size: Size(box.maxWidth, widget.height + 22),
                painter: _LinePainter(
                  series: widget.series,
                  lo: yLo,
                  hi: axis.hi,
                  ticks: ticks,
                  left: left,
                  plotHeight: widget.height,
                  colors: c,
                  selected: selected,
                  unit: widget.unit,
                  format: widget.text,
                  band: widget.band,
                  area: widget.area,
                  markers: widget.markers,
                  monthAxis: widget.monthAxis,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.series,
    required this.lo,
    required this.hi,
    required this.ticks,
    required this.left,
    required this.plotHeight,
    required this.colors,
    required this.selected,
    required this.unit,
    required this.format,
    this.band,
    this.area = false,
    this.markers = const [],
    this.monthAxis = false,
  });
  final bool monthAxis;
  final List<(String, Color, List<ChartPoint>, bool)> series;
  final double lo, hi, left, plotHeight;
  final List<double> ticks;
  final XcColors colors;
  final int? selected;
  final String unit;
  final String Function(double) format;
  final (double, double, Color, String)? band;
  final bool area;
  final List<(double, Color, String)> markers;

  static void _dash(Canvas canvas, Path path, Paint pen, [double on = 5]) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += on + 4) {
        canvas.drawPath(m.extractPath(d, math.min(d + on, m.length)), pen);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const top = 6.0;
    final w = size.width - left - 7, h = plotHeight - top - 2;
    final bottom = top + h;
    double y(double v) => top + h - (v - lo) / (hi - lo) * h;
    final c = colors;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final v in ticks) {
      canvas.drawLine(
        Offset(left, y(v)),
        Offset(size.width, y(v)),
        Paint()
          ..color = c.line.withValues(alpha: v == ticks.first ? 1 : .55)
          ..strokeWidth = 1,
      );
      tp
        ..text = TextSpan(text: format(v), style: _axisStyle(c))
        ..layout();
      tp.paint(canvas, Offset(left - tp.width - 8, y(v) - tp.height / 2));
    }
    if (band case (final bLo, final bHi, final bColor, final bLabel)) {
      final t = y(bHi), b = y(bLo);
      canvas.drawRect(
        Rect.fromLTRB(left, t, size.width, b),
        Paint()..color = bColor.withValues(alpha: .13),
      );
      for (final e in [t, b]) {
        _dash(
          canvas,
          Path()
            ..moveTo(left, e)
            ..lineTo(size.width, e),
          Paint()
            ..color = bColor.withValues(alpha: .45)
            ..strokeWidth = 1,
          3,
        );
      }
      tp
        ..text = TextSpan(
          text: bLabel,
          style: TextStyle(
            fontFamily: xcFont,
            fontSize: 11,
            color: bColor,
            fontWeight: FontWeight.w700,
          ),
        )
        ..layout();
      tp.paint(canvas, Offset(left + 6, t + 3));
    }
    for (final (v, color, label) in markers) {
      _dash(
        canvas,
        Path()
          ..moveTo(left, y(v))
          ..lineTo(size.width, y(v)),
        Paint()
          ..color = color
          ..strokeWidth = 1.4,
      );
      tp
        ..text = TextSpan(
          text: label,
          style: TextStyle(
            fontFamily: xcFont,
            fontSize: 11,
            color: color,
            fontWeight: FontWeight.w700,
          ),
        )
        ..layout();
      tp.paint(canvas, Offset(size.width - tp.width - 4, y(v) - tp.height - 2));
    }

    // Date axis: evenly spread labels, first and last flush to the edges.
    final ref = series.first.$3;
    if (ref.isNotEmpty) {
      final long = ref.last.x.difference(ref.first.x).inDays > 300;
      final count = ref.length == 1
          ? 1
          : math.max(2, math.min(6, (w / 110).floor())).clamp(2, ref.length);
      for (var k = 0; k < count; k++) {
        final i = count == 1 ? 0 : (k * (ref.length - 1) / (count - 1)).round();
        final x = left + (ref.length == 1 ? w / 2 : i / (ref.length - 1) * w);
        tp
          ..text = TextSpan(
            text: monthAxis
                ? _shortMonths[ref[i].x.month - 1]
                : axisDate(ref[i].x, long: long),
            style: _axisStyle(c),
          )
          ..layout();
        final dx = k == 0 && count > 1
            ? x
            : k == count - 1 && count > 1
            ? x - tp.width
            : x - tp.width / 2;
        tp.paint(canvas, Offset(dx, plotHeight + 5));
        canvas.drawLine(
          Offset(x, bottom),
          Offset(x, bottom + 3),
          Paint()..color = c.line,
        );
      }
    }

    for (final (index, (_, color, points, dashed)) in series.indexed) {
      if (points.isEmpty) continue;
      final n = points.length;
      double x(int i) => left + (n == 1 ? w / 2 : i / (n - 1) * w);
      final pen = Paint()
        ..color = color
        ..strokeWidth = dashed ? 1.6 : 2.2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final fill = area && index == 0;
      Path? path;
      var run = 0;
      double? startX;
      void flush(double endX) {
        final p = path;
        if (p == null) return;
        if (run < 2) {
          // A single value between gaps stays visible as a dot.
          final m = p.getBounds().center;
          canvas.drawCircle(m, 2.6, Paint()..color = color);
          return;
        }
        if (fill) {
          final under = Path.from(p)
            ..lineTo(endX, bottom)
            ..lineTo(startX!, bottom)
            ..close();
          canvas.drawPath(
            under,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  color.withValues(alpha: .28),
                  color.withValues(alpha: .02),
                ],
              ).createShader(Rect.fromLTWH(left, top, w, h)),
          );
        }
        dashed ? _dash(canvas, p, pen) : canvas.drawPath(p, pen);
      }

      var lastX = left;
      for (var i = 0; i < n; i++) {
        final v = points[i].y;
        if (v == null) {
          flush(lastX);
          path = null;
          run = 0;
          continue;
        }
        final o = Offset(x(i), y(v));
        if (path == null) {
          path = Path()..moveTo(o.dx, o.dy);
          startX = o.dx;
        } else {
          path.lineTo(o.dx, o.dy);
        }
        lastX = o.dx;
        run++;
        // Dots only where single values matter; long series stay a line.
        if (!dashed && n <= 30) {
          canvas.drawCircle(o, 2.4, Paint()..color = color);
        }
      }
      flush(lastX);
      if (!dashed) {
        for (var i = n - 1; i >= 0; i--) {
          if (points[i].y case final v?) {
            final o = Offset(x(i), y(v));
            canvas.drawCircle(o, 5, Paint()..color = c.surface);
            canvas.drawCircle(o, 3.6, Paint()..color = color);
            break;
          }
        }
      }
    }

    final s = selected;
    if (s != null && ref.isNotEmpty && s < ref.length) {
      final n = ref.length;
      final sx = left + (n == 1 ? w / 2 : s / (n - 1) * w);
      canvas.drawLine(
        Offset(sx, top),
        Offset(sx, bottom),
        Paint()
          ..color = c.ink.withValues(alpha: .35)
          ..strokeWidth = 1,
      );
      final rows = <(Color, String)>[];
      for (final (name, color, points, _) in series) {
        if (s >= points.length) continue;
        final v = points[s].y;
        if (v != null) {
          final o = Offset(sx, y(v));
          canvas.drawCircle(o, 6, Paint()..color = c.surface);
          canvas.drawCircle(o, 4.5, Paint()..color = color);
        }
        rows.add((
          color,
          '$name  ${v == null ? 'kein Wert' : '${format(v)} $unit'}',
        ));
      }
      _paintTooltip(
        canvas,
        size,
        c,
        sx,
        '${ref[s].x.day}.${ref[s].x.month}.${ref[s].x.year}',
        rows,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => true;
}

/// Grouped bars from zero: per group several values (e.g. planned / done),
/// each value optionally stacked (sports). Hover shows the values.
class XcBarChart extends StatefulWidget {
  const XcBarChart({
    super.key,
    required this.groups,
    required this.unit,
    this.height = 150,
    this.digits = 1,
    this.barNames = const [],
    this.segmentNames = const [],
  });

  /// (label, bars); a bar is a list of (value, color, outlined) segments.
  final List<(String, List<List<(double, Color, bool)>>)> groups;
  final String unit;
  final double height;
  final int digits;

  /// Name of the n-th bar of each group for the readout (e.g. Geplant).
  final List<String> barNames;

  /// Names of the stacked segments (e.g. sports) for the readout.
  final List<String> segmentNames;

  @override
  State<XcBarChart> createState() => _XcBarChartState();
}

class _XcBarChartState extends State<XcBarChart> {
  int? selected;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final groups = widget.groups;
    final totals = [
      for (final g in groups)
        for (final b in g.$2) b.fold(0.0, (a, s) => a + s.$1),
    ];
    final top = totals.isEmpty ? 1.0 : math.max(1e-6, totals.reduce(math.max));
    final axis = niceAxis(0, top, target: widget.height < 120 ? 2 : 3);
    final measure = TextPainter(textDirection: TextDirection.ltr);
    var left = 0.0;
    for (final t in axis.ticks) {
      measure
        ..text = TextSpan(
          text: deNumber(t, t < 10 && t != t.roundToDouble() ? 1 : 0),
          style: _axisStyle(c),
        )
        ..layout();
      left = math.max(left, measure.width);
    }
    left += 10;
    final every = groups.length <= 8 ? 1 : (groups.length / 5).ceil();
    void pick(double dx, double width) {
      if (groups.isEmpty) return;
      final i = ((dx - left) / math.max(1, width - left) * groups.length)
          .floor()
          .clamp(0, groups.length - 1);
      if (i != selected) setState(() => selected = i);
    }

    return Semantics(
      label: [
        for (final g in groups)
          '${g.$1}: ${g.$2.map((b) => deNumber(b.fold(0.0, (a, s) => a + s.$1), widget.digits)).join(' / ')} ${widget.unit}',
      ].join('; '),
      child: Column(
        children: [
          SizedBox(
            height: widget.height,
            child: LayoutBuilder(
              builder: (context, box) => MouseRegion(
                onHover: (e) => pick(e.localPosition.dx, box.maxWidth),
                onExit: (_) => setState(() => selected = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (e) => pick(e.localPosition.dx, box.maxWidth),
                  child: CustomPaint(
                    size: Size(box.maxWidth, widget.height),
                    painter: _BarPainter(
                      groups,
                      axis.hi,
                      axis.ticks,
                      left,
                      c,
                      widget.unit,
                      widget.digits,
                      selected,
                      widget.barNames,
                      widget.segmentNames,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Gap.xs),
          Row(
            children: [
              SizedBox(width: left),
              // At most about five date labels, each spanning its group of
              // bars, so they stay readable on a phone.
              for (var i = 0; i < groups.length; i += every)
                Expanded(
                  flex: math.min(every, groups.length - i),
                  child: Text(
                    groups[i].$1,
                    textAlign: every == 1 ? TextAlign.center : TextAlign.start,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: _axisStyle(c),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(
    this.groups,
    this.top,
    this.ticks,
    this.left,
    this.colors,
    this.unit,
    this.digits,
    this.selected,
    this.barNames,
    this.segmentNames,
  );
  final List<(String, List<List<(double, Color, bool)>>)> groups;
  final double top, left;
  final List<double> ticks;
  final XcColors colors;
  final String unit;
  final int digits;
  final int? selected;
  final List<String> barNames, segmentNames;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height - 8;
    double y(double v) => 6 + h - v / top * h;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final v in ticks) {
      canvas.drawLine(
        Offset(left, y(v)),
        Offset(size.width, y(v)),
        Paint()
          ..color = colors.line.withValues(alpha: v == 0 ? 1 : .55)
          ..strokeWidth = 1,
      );
      tp
        ..text = TextSpan(
          text: deNumber(v, v < 10 && v != v.roundToDouble() ? 1 : 0),
          style: _axisStyle(colors),
        )
        ..layout();
      tp.paint(canvas, Offset(left - tp.width - 8, y(v) - tp.height / 2));
    }
    if (groups.isEmpty) return;
    final slot = (size.width - left) / groups.length;
    final sel = selected;
    if (sel != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left + sel * slot, 0, slot, size.height),
          const Radius.circular(6),
        ),
        Paint()..color = colors.ink.withValues(alpha: .06),
      );
    }
    for (final (gi, g) in groups.indexed) {
      final bars = g.$2.length;
      final bw = math.min(22.0, slot * .72 / math.max(1, bars));
      final start = left + gi * slot + (slot - bw * bars - 2 * (bars - 1)) / 2;
      final dim = sel != null && sel != gi;
      for (final (bi, segments) in g.$2.indexed) {
        var yy = y(0);
        final x = start + bi * (bw + 2);
        final last = segments.lastIndexWhere((s) => s.$1 > 0);
        for (final (si, (v, color, outlined)) in segments.indexed) {
          if (v <= 0) continue;
          final bh = v / top * h;
          final r = Rect.fromLTWH(x, yy - bh, bw, bh);
          final col = dim ? color.withValues(alpha: .45) : color;
          if (outlined) {
            canvas.drawRect(
              r.deflate(1),
              Paint()
                ..color = col
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.6,
            );
          } else {
            final round = si == last
                ? const Radius.circular(Radii.bar + 1)
                : Radius.zero;
            canvas.drawRRect(
              RRect.fromRectAndCorners(r, topLeft: round, topRight: round),
              Paint()..color = col,
            );
          }
          yy -= bh;
        }
      }
    }
    if (sel != null && sel < groups.length) {
      final g = groups[sel];
      final rows = <(Color, String)>[];
      for (final (bi, segments) in g.$2.indexed) {
        final total = segments.fold(0.0, (a, s) => a + s.$1);
        final color = segments
            .firstWhere((s) => s.$1 > 0, orElse: () => (0, colors.muted, false))
            .$2;
        final name = bi < barNames.length ? '${barNames[bi]}  ' : '';
        if (segments.length > 1 && segmentNames.length >= segments.length) {
          rows.add((color, '$name${deNumber(total, digits)} $unit gesamt'));
          for (final (si, (v, col, _)) in segments.indexed) {
            if (v > 0) {
              rows.add((
                col,
                '${segmentNames[si]}  ${deNumber(v, digits)} $unit',
              ));
            }
          }
        } else {
          rows.add((color, '$name${deNumber(total, digits)} $unit'));
        }
      }
      _paintTooltip(canvas, size, colors, left + (sel + .5) * slot, g.$1, rows);
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) => true;
}

/// One horizontal 100 % bar with labelled shares (zones).
class XcShareBar extends StatelessWidget {
  const XcShareBar({super.key, required this.parts});
  final List<(String, double, Color)> parts;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final total = parts.fold(0.0, (a, p) => a + p.$2);
    if (total <= 0) {
      return const DataState('Keine Pulsaufzeichnung im gewählten Zeitraum.');
    }
    return Semantics(
      label: parts
          .map((p) => '${p.$1} ${deNumber(100 * p.$2 / total)} %')
          .join(', '),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 22,
              child: Row(
                children: [
                  for (final p in parts)
                    if (p.$2 > 0)
                      Expanded(
                        flex: math.max(1, (1000 * p.$2 / total).round()),
                        child: Container(color: p.$3),
                      ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Gap.s),
          Wrap(
            spacing: Gap.m - 4,
            runSpacing: Gap.xs,
            children: [
              for (final p in parts)
                Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          width: 10,
                          height: 10,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: BoxDecoration(
                            color: p.$3,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      TextSpan(text: '${p.$1} ', style: XcType.small(c)),
                      TextSpan(
                        text: '${deNumber(100 * p.$2 / total)} %',
                        style: XcType.number(c),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Measured points of step tests: load on x, lactate on y; points are real
/// samples, the connecting line is marked as connection only.
/// Lactate step tests: measured samples, a monotone curve through them,
/// 2 and 4 mmol/L reference lines, thresholds, and a hover readout.
class XcLactateChart extends StatefulWidget {
  const XcLactateChart({
    super.key,
    required this.tests,
    required this.unit,
    this.height = 170,
    this.curve,
  });

  /// A fitted relation (e.g. from training samples): drawn as one line
  /// instead of connecting scattered samples.
  final double Function(double load)? curve;

  /// (label, color, points (load, mmol/L), thresholds (label, load)).
  final List<(String, Color, List<(double, double)>, List<(String, double)>)>
  tests;
  final String unit;
  final double height;

  @override
  State<XcLactateChart> createState() => _XcLactateChartState();
}

class _XcLactateChartState extends State<XcLactateChart> {
  (int, int)? selected;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final tests = widget.tests;
    final pts = [for (final t in tests) ...t.$3];
    if (pts.isEmpty) return const DataState('Kein Stufentest gespeichert.');
    final xAxis = niceAxis(
      pts.map((p) => p.$1).reduce(math.min),
      pts.map((p) => p.$1).reduce(math.max),
      target: 5,
    );
    final yAxis = niceAxis(
      0,
      math.max(4.5, pts.map((p) => p.$2).reduce(math.max)),
      target: 4,
    );
    void pick(Offset o, Size size) {
      final w = size.width - _lacLeft - 8, h = size.height - _lacBottom - 6;
      (int, int)? best;
      var bestD = 24.0 * 24;
      for (final (ti, t) in tests.indexed) {
        for (final (pi, p) in t.$3.indexed) {
          final px = _lacLeft + (p.$1 - xAxis.lo) / (xAxis.hi - xAxis.lo) * w;
          final py = 6 + h - p.$2 / yAxis.hi * h;
          final d = (Offset(px, py) - o).distanceSquared;
          if (d < bestD) {
            bestD = d;
            best = (ti, pi);
          }
        }
      }
      if (best != selected) setState(() => selected = best);
    }

    return Semantics(
      label: [
        for (final t in tests)
          '${t.$1}: ${t.$3.map((p) => '${deNumber(p.$1, 1)} ${widget.unit} ${deNumber(p.$2, 1)} mmol/L').join(', ')}',
      ].join('; '),
      child: SizedBox(
        height: widget.height,
        child: LayoutBuilder(
          builder: (context, box) {
            final size = Size(box.maxWidth, widget.height);
            return MouseRegion(
              onHover: (e) => pick(e.localPosition, size),
              onExit: (_) => setState(() => selected = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (e) => pick(e.localPosition, size),
                child: CustomPaint(
                  size: size,
                  painter: _LactatePainter(
                    tests,
                    c,
                    widget.unit,
                    xAxis,
                    yAxis,
                    selected,
                    curve: widget.curve,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

const _lacLeft = 30.0, _lacBottom = 22.0;

/// Monotone cubic (Fritsch–Carlson) through the samples: no overshoot,
/// the curve never invents a dip or peak between two measurements.
Path _monotonePath(List<Offset> p) {
  final path = Path()..moveTo(p.first.dx, p.first.dy);
  if (p.length < 3) {
    for (final o in p.skip(1)) {
      path.lineTo(o.dx, o.dy);
    }
    return path;
  }
  final n = p.length;
  final d = [
    for (var i = 0; i < n - 1; i++)
      (p[i + 1].dy - p[i].dy) / math.max(1e-6, p[i + 1].dx - p[i].dx),
  ];
  final m = List<double>.filled(n, 0);
  m[0] = d[0];
  m[n - 1] = d[n - 2];
  for (var i = 1; i < n - 1; i++) {
    m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
  }
  for (var i = 0; i < n - 1; i++) {
    if (d[i] == 0) {
      m[i] = 0;
      m[i + 1] = 0;
      continue;
    }
    final a = m[i] / d[i], b = m[i + 1] / d[i];
    final r = a * a + b * b;
    if (r > 9) {
      final t = 3 / math.sqrt(r);
      m[i] = t * a * d[i];
      m[i + 1] = t * b * d[i];
    }
  }
  for (var i = 0; i < n - 1; i++) {
    final h = p[i + 1].dx - p[i].dx;
    path.cubicTo(
      p[i].dx + h / 3,
      p[i].dy + m[i] * h / 3,
      p[i + 1].dx - h / 3,
      p[i + 1].dy - m[i + 1] * h / 3,
      p[i + 1].dx,
      p[i + 1].dy,
    );
  }
  return path;
}

class _LactatePainter extends CustomPainter {
  _LactatePainter(
    this.tests,
    this.colors,
    this.unit,
    this.xAxis,
    this.yAxis,
    this.selected, {
    this.curve,
  });
  final double Function(double)? curve;
  final List<(String, Color, List<(double, double)>, List<(String, double)>)>
  tests;
  final XcColors colors;
  final String unit;
  final ({double lo, double hi, List<double> ticks}) xAxis, yAxis;
  final (int, int)? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    final w = size.width - _lacLeft - 8, h = size.height - _lacBottom - 6;
    double x(double v) => _lacLeft + (v - xAxis.lo) / (xAxis.hi - xAxis.lo) * w;
    double y(double v) => 6 + h - v / yAxis.hi * h;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    void label(String s, Offset o, {bool right = false, bool center = false}) {
      tp
        ..text = TextSpan(text: s, style: _axisStyle(c))
        ..layout();
      tp.paint(
        canvas,
        right
            ? o - Offset(tp.width, 0)
            : center
            ? o - Offset(tp.width / 2, 0)
            : o,
      );
    }

    for (final v in yAxis.ticks) {
      canvas.drawLine(
        Offset(_lacLeft, y(v)),
        Offset(size.width, y(v)),
        Paint()
          ..color = c.line.withValues(alpha: v == 0 ? 1 : .55)
          ..strokeWidth = 1,
      );
      label(deNumber(v), Offset(_lacLeft - 8, y(v) - 7), right: true);
    }
    for (final (i, v) in xAxis.ticks.indexed) {
      final last = i == xAxis.ticks.length - 1;
      label(
        last ? '${deNumber(v)} $unit' : deNumber(v),
        Offset(x(v), size.height - _lacBottom + 5),
        right: last,
        center: i > 0 && !last,
      );
    }
    // Fixed reference concentrations 2 and 4 mmol/L, dashed and labelled.
    for (final ref in [2.0, 4.0]) {
      _LinePainter._dash(
        canvas,
        Path()
          ..moveTo(_lacLeft, y(ref))
          ..lineTo(size.width, y(ref)),
        Paint()
          ..color = c.lactate.withValues(alpha: .4)
          ..strokeWidth = 1,
        3,
      );
    }
    if (curve case final f?) {
      final path = Path();
      var open = false;
      for (var i = 0; i <= 60; i++) {
        final v = xAxis.lo + (xAxis.hi - xAxis.lo) * i / 60;
        final la = f(v);
        if (la > yAxis.hi) break;
        final o = Offset(x(v), y(la));
        open ? path.lineTo(o.dx, o.dy) : path.moveTo(o.dx, o.dy);
        open = true;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = c.lactate.withValues(alpha: .85)
          ..strokeWidth = 2.2
          ..style = PaintingStyle.stroke,
      );
    }
    for (final (ti, (_, color, points, thresholds)) in tests.indexed) {
      final latest = ti == tests.length - 1;
      if (points.isEmpty) continue;
      final sorted = [...points]..sort((a, b) => a.$1.compareTo(b.$1));
      final offsets = [for (final p in sorted) Offset(x(p.$1), y(p.$2))];
      if (curve == null)
        canvas.drawPath(
          _monotonePath(offsets),
          Paint()
            ..color = color.withValues(alpha: latest ? .9 : .45)
            ..strokeWidth = latest ? 2.2 : 1.5
            ..style = PaintingStyle.stroke,
        );
      for (final o in offsets) {
        canvas.drawCircle(o, latest ? 4.4 : 3.4, Paint()..color = c.surface);
        canvas.drawCircle(o, latest ? 3.2 : 2.4, Paint()..color = color);
      }
      for (final (name, load) in thresholds) {
        final px = x(load);
        _LinePainter._dash(
          canvas,
          Path()
            ..moveTo(px, 6)
            ..lineTo(px, 6 + h),
          Paint()
            ..color = color.withValues(alpha: .8)
            ..strokeWidth = 1.2,
        );
        tp
          ..text = TextSpan(
            text: '$name ${deNumber(load)}',
            style: TextStyle(
              fontFamily: xcFont,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          )
          ..layout();
        final r = RRect.fromRectAndRadius(
          Rect.fromLTWH(px - tp.width / 2 - 5, 6, tp.width + 10, tp.height + 4),
          const Radius.circular(6),
        );
        canvas.drawRRect(r, Paint()..color = c.surface);
        canvas.drawRRect(
          r,
          Paint()
            ..color = color.withValues(alpha: .6)
            ..style = PaintingStyle.stroke,
        );
        tp.paint(canvas, Offset(px - tp.width / 2, 8));
      }
    }
    final sel = selected;
    if (sel != null) {
      final t = tests[sel.$1];
      final p = t.$3[sel.$2];
      final o = Offset(x(p.$1), y(p.$2));
      canvas.drawCircle(o, 7.5, Paint()..color = t.$2.withValues(alpha: .25));
      canvas.drawCircle(o, 4.2, Paint()..color = t.$2);
      _paintTooltip(canvas, size, c, o.dx, t.$1, [
        (t.$2, '${deNumber(p.$1, unit == 'W' ? 0 : 1)} $unit'),
        (c.lactate, '${deNumber(p.$2, 1)} mmol/L'),
      ]);
    }
  }

  @override
  bool shouldRepaint(_LactatePainter old) => true;
}

/// Phases of a session as proportional blocks with their main value.
class PhaseBar extends StatelessWidget {
  const PhaseBar({super.key, required this.phases});

  /// (name, minutes, repeats, emphasis 0..1, label under the block).
  final List<(String, int, int, double, String)> phases;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final blocks = <(String, int, double, String)>[];
    for (final p in phases) {
      for (var r = 0; r < p.$3; r++) {
        blocks.add((p.$1, p.$2, p.$4, r == 0 ? p.$5 : ''));
      }
    }
    final total = blocks.fold(0, (a, b) => a + b.$2);
    if (total == 0) return const SizedBox.shrink();
    return Semantics(
      label: phases
          .map(
            (p) =>
                '${p.$1} ${p.$3 > 1 ? '${p.$3} mal ' : ''}${p.$2} Minuten, ${p.$5}',
          )
          .join('; '),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 34,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, b) in blocks.indexed)
                  Expanded(
                    flex: b.$2,
                    child: Container(
                      margin: EdgeInsets.only(
                        right: i == blocks.length - 1 ? 0 : 2,
                      ),
                      height: 12 + 22 * b.$3,
                      decoration: BoxDecoration(
                        color: Color.lerp(c.planned, c.accent, b.$3),
                        borderRadius: BorderRadius.circular(Radii.bar),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Gap.xs),
          Wrap(
            spacing: Gap.m,
            runSpacing: 2,
            children: [
              for (final p in phases)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text:
                            '${p.$1} ${p.$3 > 1 ? '${p.$3} × ' : ''}${p.$2} min',
                        style: XcType.small(
                          c,
                        ).copyWith(fontWeight: FontWeight.w700, color: c.ink),
                      ),
                      if (p.$5.isNotEmpty)
                        TextSpan(text: '  ${p.$5}', style: XcType.small(c)),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Segmented period filter shared by a clearly named chart group.
enum Period {
  weeks4('4 Wochen', 28),
  weeks12('12 Wochen', 84),
  season('Saison', 0);

  const Period(this.label, this.days);
  final String label;
  final int days;

  /// Season = training year from 1 May.
  DateTime start(DateTime today) => days > 0
      ? DateTime(today.year, today.month, today.day - days + 1)
      : DateTime(today.month >= 5 ? today.year : today.year - 1, 5, 1);
}
