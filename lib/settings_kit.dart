/// Bausteine aller Einstellungsseiten: Seite, Gruppe, Zeile, Schalter,
/// Zähler, Hinweis. Eine Gruppe ist eine Fläche mit Haarlinien zwischen den
/// Zeilen, darüber ein Titel in Versalien, darunter eine Erklärung – wie die
/// Systemeinstellungen von iOS und Android, im Designsystem der App.
library;

import 'package:flutter/material.dart';

import 'xc_design.dart';

/// Einstellungsseite: Titel, ruhige Fläche, Inhalt höchstens 720 pt breit.
class XcSettingsPage extends StatelessWidget {
  const XcSettingsPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.intro,
  });

  final String title;
  final String? intro;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Scaffold(
      backgroundColor: c.page,
      appBar: AppBar(
        title: Text(title),
        backgroundColor: c.page,
        scrolledUnderElevation: 0,
        actions: actions,
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final pad = box.maxWidth < 500 ? Gap.m : Gap.l;
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, Gap.s, pad, Gap.xl * 2),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (intro != null) ...[
                        Text(intro!, style: XcType.small(c)),
                        const SizedBox(height: Gap.m),
                      ],
                      ...children,
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Eine Gruppe von Zeilen auf einer Fläche.
class XcSection extends StatelessWidget {
  const XcSection({
    super.key,
    this.title,
    this.footer,
    required this.children,
    this.trailing,
  });

  final String? title;
  final Widget? trailing;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final rows = <Widget>[];
    for (final (i, child) in children.indexed) {
      if (i > 0) {
        rows.add(Divider(height: 1, indent: Gap.m, color: c.line));
      }
      rows.add(child);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xs, 0, Gap.xs, Gap.s),
              child: Row(
                children: [
                  Expanded(
                    child: Text(title!.toUpperCase(), style: XcType.label(c)),
                  ),
                  ?trailing,
                ],
              ),
            ),
          DecoratedBox(
            decoration: xcSurface(c),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Radii.card),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rows,
                ),
              ),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.s, Gap.xs, 0),
              child: Text(footer!, style: XcType.small(c)),
            ),
        ],
      ),
    );
  }
}

/// Zeile, die eine Unterseite öffnet: Symbol, Titel, aktueller Stand.
class XcSettingTile extends StatelessWidget {
  const XcSettingTile({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.onTap,
    this.color,
    this.trailing,
    this.badge,
  });

  final IconData icon;
  final String title;

  /// Der aktuelle Stand in einem Satz, z. B. «10 h pro Woche · 6 Tage».
  final String? value;
  final VoidCallback? onTap;
  final Color? color;
  final Widget? trailing;

  /// Hinweis, der Aufmerksamkeit braucht (z. B. «offen»).
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 13),
        child: Row(
          children: [
            XcIconBadge(icon, color: color, size: 34),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: XcType.body(
                      c,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (value != null && value!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(value!, style: XcType.small(c)),
                    ),
                ],
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: Gap.s),
              XcPill(badge!, color: c.warn),
            ],
            if (trailing != null) ...[const SizedBox(width: Gap.s), trailing!]
            else if (onTap != null) ...[
              const SizedBox(width: Gap.xs),
              Icon(Icons.chevron_right, color: c.muted),
            ],
          ],
        ),
      ),
    );
  }
}

/// Schalter mit Titel, Erklärung und optional der Wirkung auf den Plan.
class XcSwitchRow extends StatelessWidget {
  const XcSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.effect,
  });

  final String title;
  final String? subtitle;

  /// Was der Schalter diese Woche im Plan bewirkt, in einem Satz.
  final String? effect;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, 12, Gap.s, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: XcType.body(
                      c,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!, style: XcType.small(c)),
                    ),
                  if (effect != null)
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.xs),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(
                              Icons.subdirectory_arrow_right,
                              size: 15,
                              color: c.accent,
                            ),
                          ),
                          const SizedBox(width: Gap.xs),
                          Expanded(
                            child: Text(
                              effect!,
                              style: XcType.small(c).copyWith(
                                color: c.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: Gap.s),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// Zahl mit − und +, z. B. «Stabi pro Woche 3×».
class XcStepperRow extends StatelessWidget {
  const XcStepperRow({
    super.key,
    required this.title,
    required this.value,
    this.subtitle,
    this.onMinus,
    this.onPlus,
    this.valueKey,
  });

  final String title;
  final String? subtitle;
  final String value;
  final VoidCallback? onMinus, onPlus;
  final String? valueKey;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    Widget button(IconData icon, VoidCallback? onTap, String tip, String k) =>
        IconButton(
          key: valueKey == null ? null : ValueKey('$valueKey-$k'),
          tooltip: tip,
          onPressed: onTap,
          style: IconButton.styleFrom(
            backgroundColor: c.surfaceMuted,
            disabledBackgroundColor: c.surfaceMuted.withValues(alpha: .4),
          ),
          icon: Icon(icon, size: 18),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.s, Gap.s),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: XcType.body(c).copyWith(fontWeight: FontWeight.w600),
                ),
                if (subtitle != null)
                  Text(subtitle!, style: XcType.small(c)),
              ],
            ),
          ),
          button(Icons.remove, onMinus, 'Weniger', 'minus'),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 64),
            child: Text(
              value,
              key: valueKey == null ? null : ValueKey('$valueKey-value'),
              textAlign: TextAlign.center,
              style: XcType.number(c).copyWith(fontSize: 17),
            ),
          ),
          button(Icons.add, onPlus, 'Mehr', 'plus'),
        ],
      ),
    );
  }
}

/// Kleine Kapsel in einer Farbe, z. B. Status «greift» oder «offen».
class XcPill extends StatelessWidget {
  const XcPill(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final tint = color ?? c.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: c.isDark ? .2 : .12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: Color.lerp(tint, c.ink, c.isDark ? 0 : .25),
        ),
      ),
    );
  }
}

/// Hinweis in einer Gruppe oder frei: Symbol und Text in Akzent- oder
/// Warnfarbe, optional mit Aktion.
class XcNote extends StatelessWidget {
  const XcNote(
    this.text, {
    super.key,
    this.warn = false,
    this.action,
    this.onAction,
    this.icon,
  });

  final String text;
  final bool warn;
  final String? action;
  final VoidCallback? onAction;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final tint = warn ? c.warn : c.accent;
    return Container(
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: c.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(Radii.chip + 4),
        border: Border.all(color: tint.withValues(alpha: .25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon ?? (warn ? Icons.info_outline : Icons.lightbulb_outline),
            size: 18,
            color: tint,
          ),
          const SizedBox(width: Gap.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: XcType.small(c).copyWith(color: c.ink)),
                if (action != null && onAction != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Gap.xs),
                    child: InkWell(
                      onTap: onAction,
                      child: Text(
                        action!,
                        style: XcType.small(c).copyWith(
                          color: tint,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// «10 h», «7,5 h», «45 min» – Wochenumfänge in Stunden.
String hoursText(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes / 60;
  final rounded = (h * 10).round() / 10;
  return rounded == rounded.roundToDouble()
      ? '${rounded.round()} h'
      : '${deNumber(rounded, 1)} h';
}

/// Ein Absatz auf einer Fläche, mit demselben Rand wie die Zeilen.
class XcText extends StatelessWidget {
  const XcText(this.text, {super.key, this.small = false, this.textKey});
  final String text;
  final bool small;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, 12, Gap.m, 12),
      child: Text(
        text,
        key: textKey,
        style: small ? XcType.small(c).copyWith(color: c.ink) : XcType.body(c),
      ),
    );
  }
}

/// Eine von mehreren Möglichkeiten: Titel, ein Satz, Haken bei der Wahl.
class XcChoiceRow extends StatelessWidget {
  const XcChoiceRow({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.badge,
  });

  final String title;
  final String? subtitle;
  final String? badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, 12, Gap.m, 12),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? c.accent : c.muted,
              size: 22,
            ),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: Gap.s,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        title,
                        style: XcType.body(
                          c,
                        ).copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (badge != null) XcPill(badge!, color: c.accent),
                    ],
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!, style: XcType.small(c)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
