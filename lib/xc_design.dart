/// The XC Ski Coach design system: one set of colors, spacing, type and
/// components for every screen. See docs/DESIGN_SYSTEM.md.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Spacing on a 4/8 grid.
abstract final class Gap {
  static const xs = 4.0, s = 8.0, m = 16.0, l = 24.0, xl = 32.0;
}

abstract final class Radii {
  static const card = 16.0, chip = 10.0, bar = 3.0;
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
    fontSize: 22,
    fontWeight: FontWeight.w700,
    color: c.ink,
    letterSpacing: -.4,
    height: 1.2,
  );
  static TextStyle section(XcColors c) => TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    color: c.ink,
    letterSpacing: -.2,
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
        padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, Gap.s + 4),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: c.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 20, color: c.accent),
                  const SizedBox(width: Gap.s),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: XcType.section(c)),
                      if (period != null) Text(period!, style: XcType.small(c)),
                    ],
                  ),
                ),
                if (figure != null)
                  Text.rich(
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
                  ),
              ],
            ),
            const SizedBox(height: Gap.m - 4),
            child,
            if (source != null || onDetails != null) ...[
              const SizedBox(height: Gap.s),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      source ?? '',
                      style: XcType.small(c).copyWith(fontSize: 12),
                    ),
                  ),
                  if (onDetails != null)
                    TextButton(
                      onPressed: onDetails,
                      child: Text('$detailsLabel ›'),
                    ),
                ],
              ),
            ],
          ],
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

/// Line chart with labelled y-range, date ends, gaps and a tap readout.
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
  });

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
          if (p.y != null) p,
    ];
    if (all.isEmpty) {
      return const DataState('Keine Werte im gewählten Zeitraum.');
    }
    final first = widget.series.first.$3;
    var lo = all.map((p) => p.y!).reduce(math.min);
    var hi = all.map((p) => p.y!).reduce(math.max);
    if (widget.band case (final bLo, final bHi, _, _)) {
      lo = math.min(lo, bLo);
      hi = math.max(hi, bHi);
    }
    if (widget.zeroBased) lo = math.min(0, lo);
    if (hi - lo < 1e-6) {
      hi += 1;
      lo -= widget.zeroBased ? 0 : 1;
    }
    final pad = (hi - lo) * .08;
    // Non-negative data never gets a negative axis.
    final yLo = widget.zeroBased
            ? lo
            : (lo >= 0 ? math.max(0.0, lo - pad) : lo - pad),
        yHi = hi + pad;
    String d(DateTime t) => '${t.day}.${t.month}.';
    final sel = selected;
    final readout = sel == null || sel >= first.length
        ? null
        : [
            d(first[sel].x),
            for (final s in widget.series)
              if (sel < s.$3.length)
                '${s.$1}: ${s.$3[sel].y == null ? 'kein Wert' : '${widget.text(s.$3[sel].y!)} ${widget.unit}'}',
          ].join(' · ');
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
    return Semantics(
      label:
          'Verlauf ${widget.series.map((s) => s.$1).join(', ')} von ${d(first.first.x)} bis ${d(first.last.x)}, '
          'Bereich ${widget.text(lo)} bis ${widget.text(hi)} ${widget.unit}. $lastValues.'
          '${widget.band == null ? '' : ' ${widget.band!.$4}: ${widget.text(widget.band!.$1)} bis ${widget.text(widget.band!.$2)}.'}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: widget.height,
            child: LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (e) => setState(
                  () => selected =
                      ((e.localPosition.dx - 44) /
                              math.max(1, box.maxWidth - 44) *
                              (first.length - 1))
                          .round()
                          .clamp(0, first.length - 1),
                ),
                child: CustomPaint(
                  size: Size(box.maxWidth, widget.height),
                  painter: _LinePainter(
                    series: widget.series,
                    lo: yLo,
                    hi: yHi,
                    colors: c,
                    selected: sel,
                    unit: widget.unit,
                    digits: widget.digits,
                    format: widget.text,
                    band: widget.band,
                    area: widget.area,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Gap.xs),
          Row(
            children: [
              const SizedBox(width: 44),
              Text(d(first.first.x), style: XcType.small(c)),
              const Spacer(),
              Text(d(first.last.x), style: XcType.small(c)),
            ],
          ),
          if (readout != null)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text(readout, style: XcType.number(c)),
            ),
        ],
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.series,
    required this.lo,
    required this.hi,
    required this.colors,
    required this.selected,
    required this.unit,
    required this.digits,
    required this.format,
    this.band,
    this.area = false,
  });
  final List<(String, Color, List<ChartPoint>, bool)> series;
  final double lo, hi;
  final XcColors colors;
  final int? selected;
  final String unit;
  final int digits;
  final String Function(double) format;
  final (double, double, Color, String)? band;
  final bool area;

  static void _dash(Canvas canvas, Path path, Paint pen) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), pen);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const left = 44.0;
    final w = size.width - left, h = size.height - 8;
    double y(double v) => 4 + h - (v - lo) / (hi - lo) * h;
    final grid = Paint()
      ..color = colors.line
      ..strokeWidth = 1;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final v in [lo, (lo + hi) / 2, hi]) {
      canvas.drawLine(Offset(left, y(v)), Offset(size.width, y(v)), grid);
      tp
        ..text = TextSpan(
          text: format(v),
          style: TextStyle(
            fontSize: 12,
            color: colors.muted,
            fontFamily: 'Roboto',
          ),
        )
        ..layout();
      tp.paint(canvas, Offset(left - tp.width - 6, y(v) - tp.height / 2));
    }
    if (band case (final bLo, final bHi, final bColor, final bLabel)) {
      final top = y(bHi), bottom = y(bLo);
      canvas.drawRect(
        Rect.fromLTRB(left, top, size.width, bottom),
        Paint()..color = bColor.withValues(alpha: .16),
      );
      tp
        ..text = TextSpan(
          text: bLabel,
          style: TextStyle(
            fontSize: 11,
            color: bColor,
            fontWeight: FontWeight.w700,
            fontFamily: 'Roboto',
          ),
        )
        ..layout();
      tp.paint(canvas, Offset(left + 4, top + 2));
    }
    for (final (index, (_, color, points, dashed)) in series.indexed) {
      if (points.isEmpty) continue;
      final n = points.length;
      double x(int i) => left + (n == 1 ? w / 2 : i / (n - 1) * w);
      final pen = Paint()
        ..color = color
        ..strokeWidth = dashed ? 1.8 : 2.4
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final fill = area && index == 0;
      Path? path;
      var run = 0;
      double? startX;
      void flush(double endX) {
        final p = path;
        if (p == null || run < 2) return;
        if (fill) {
          final under = Path.from(p)
            ..lineTo(endX, 4 + h)
            ..lineTo(startX!, 4 + h)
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
              ).createShader(Rect.fromLTWH(left, 4, w, h)),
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
          canvas.drawCircle(o, 2.6, Paint()..color = color);
        }
      }
      flush(lastX);
      if (!dashed) {
        for (var i = n - 1; i >= 0; i--) {
          if (points[i].y case final v?) {
            canvas.drawCircle(Offset(x(i), y(v)), 3.6, Paint()..color = color);
            break;
          }
        }
      }
      final s = selected;
      if (s != null && s < n) {
        canvas.drawLine(
          Offset(x(s), 4),
          Offset(x(s), 4 + h),
          Paint()
            ..color = colors.muted
            ..strokeWidth = 1,
        );
        if (points[s].y != null) {
          canvas.drawCircle(
            Offset(x(s), y(points[s].y!)),
            4.5,
            Paint()..color = color,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => true;
}

/// Grouped bars from zero: per group several values (e.g. planned / done),
/// each value optionally stacked (sports).
class XcBarChart extends StatelessWidget {
  const XcBarChart({
    super.key,
    required this.groups,
    required this.unit,
    this.height = 150,
    this.digits = 1,
  });

  /// (label, bars); a bar is a list of (value, color, outlined) segments.
  final List<(String, List<List<(double, Color, bool)>>)> groups;
  final String unit;
  final double height;
  final int digits;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final totals = [
      for (final g in groups)
        for (final b in g.$2) b.fold(0.0, (a, s) => a + s.$1),
    ];
    final top = totals.isEmpty ? 1.0 : math.max(1.0, totals.reduce(math.max));
    final every = groups.length <= 8 ? 1 : (groups.length / 5).ceil();
    return Semantics(
      label: [
        for (final g in groups)
          '${g.$1}: ${g.$2.map((b) => deNumber(b.fold(0.0, (a, s) => a + s.$1), digits)).join(' / ')} $unit',
      ].join('; '),
      child: Column(
        children: [
          SizedBox(
            height: height,
            child: CustomPaint(
              size: Size.infinite,
              painter: _BarPainter(groups, top, c, unit, digits),
            ),
          ),
          const SizedBox(height: Gap.xs),
          Row(
            children: [
              const SizedBox(width: 40),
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
                    style: XcType.small(c).copyWith(fontSize: 12),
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
  _BarPainter(this.groups, this.top, this.colors, this.unit, this.digits);
  final List<(String, List<List<(double, Color, bool)>>)> groups;
  final double top;
  final XcColors colors;
  final String unit;
  final int digits;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 40.0;
    final h = size.height - 6;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final v in [0.0, top / 2, top]) {
      final y = 3 + h - v / top * h;
      canvas.drawLine(
        Offset(left, y),
        Offset(size.width, y),
        Paint()
          ..color = colors.line
          ..strokeWidth = 1,
      );
      tp
        ..text = TextSpan(
          text: deNumber(v, v < 10 ? digits : 0),
          style: TextStyle(
            fontSize: 12,
            color: colors.muted,
            fontFamily: 'Roboto',
          ),
        )
        ..layout();
      tp.paint(canvas, Offset(left - tp.width - 6, y - tp.height / 2));
    }
    if (groups.isEmpty) return;
    final slot = (size.width - left) / groups.length;
    for (final (gi, g) in groups.indexed) {
      final bars = g.$2.length;
      final bw = math.min(18.0, slot * .7 / math.max(1, bars));
      final start = left + gi * slot + (slot - bw * bars - 2 * (bars - 1)) / 2;
      for (final (bi, segments) in g.$2.indexed) {
        var y = 3 + h;
        final x = start + bi * (bw + 2);
        for (final (v, color, outlined) in segments) {
          if (v <= 0) continue;
          final bh = v / top * h;
          final r = Rect.fromLTWH(x, y - bh, bw, bh);
          if (outlined) {
            canvas.drawRect(
              r.deflate(1),
              Paint()
                ..color = color
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2,
            );
          } else {
            canvas.drawRRect(
              RRect.fromRectAndRadius(r, const Radius.circular(Radii.bar)),
              Paint()..color = color,
            );
          }
          y -= bh;
        }
      }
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
class XcLactateChart extends StatelessWidget {
  const XcLactateChart({
    super.key,
    required this.tests,
    required this.unit,
    this.height = 170,
  });

  /// (label, color, points (load, mmol/L), thresholds (label, load)).
  final List<(String, Color, List<(double, double)>, List<(String, double)>)>
  tests;
  final String unit;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final pts = [for (final t in tests) ...t.$3];
    if (pts.isEmpty) return const DataState('Kein Stufentest gespeichert.');
    return Semantics(
      label: [
        for (final t in tests)
          '${t.$1}: ${t.$3.map((p) => '${deNumber(p.$1, 1)} $unit ${deNumber(p.$2, 1)} mmol/L').join(', ')}',
      ].join('; '),
      child: SizedBox(
        height: height,
        child: CustomPaint(
          size: Size.infinite,
          painter: _LactatePainter(tests, c, unit),
        ),
      ),
    );
  }
}

class _LactatePainter extends CustomPainter {
  _LactatePainter(this.tests, this.colors, this.unit);
  final List<(String, Color, List<(double, double)>, List<(String, double)>)>
  tests;
  final XcColors colors;
  final String unit;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 36.0, bottom = 20.0;
    final pts = [for (final t in tests) ...t.$3];
    final xLo = pts.map((p) => p.$1).reduce(math.min);
    final xHi = pts.map((p) => p.$1).reduce(math.max);
    final yHi = math.max(4.0, pts.map((p) => p.$2).reduce(math.max) * 1.08);
    final w = size.width - left - 6, h = size.height - bottom - 4;
    double x(double v) => left + (v - xLo) / math.max(1e-6, xHi - xLo) * w;
    double y(double v) => 4 + h - v / yHi * h;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    void label(String s, Offset o, {bool right = false}) {
      tp
        ..text = TextSpan(
          text: s,
          style: TextStyle(
            fontSize: 12,
            color: colors.muted,
            fontFamily: 'Roboto',
          ),
        )
        ..layout();
      tp.paint(canvas, right ? o - Offset(tp.width, 0) : o);
    }

    final grid = Paint()
      ..color = colors.line
      ..strokeWidth = 1;
    for (final v in [0.0, 2.0, 4.0, if (yHi > 8) 8.0]) {
      if (v > yHi) continue;
      canvas.drawLine(Offset(left, y(v)), Offset(size.width, y(v)), grid);
      label(deNumber(v), Offset(left - 6, y(v) - 8), right: true);
    }
    label('${deNumber(xLo)} $unit', Offset(left, size.height - bottom + 4));
    label(
      '${deNumber(xHi)} $unit',
      Offset(size.width, size.height - bottom + 4),
      right: true,
    );
    for (final (_, color, points, thresholds) in tests) {
      final line = Paint()
        ..color = color.withValues(alpha: .55)
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (final (i, p) in points.indexed) {
        final o = Offset(x(p.$1), y(p.$2));
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(path, line);
      for (final p in points) {
        canvas.drawCircle(
          Offset(x(p.$1), y(p.$2)),
          3.6,
          Paint()..color = color,
        );
      }
      for (final (name, load) in thresholds) {
        final px = x(load);
        canvas.drawLine(
          Offset(px, 4),
          Offset(px, 4 + h),
          Paint()
            ..color = color.withValues(alpha: .7)
            ..strokeWidth = 1,
        );
        label(name, Offset(px + 3, 4));
      }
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
