// Sidebar of the desktop and tablet layout: brand, athlete, navigation,
// the next race and the tools.

import 'package:flutter/material.dart';

import 'xc_design.dart';

class XcSidebar extends StatelessWidget {
  const XcSidebar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.profiles,
    required this.profileId,
    required this.onProfile,
    this.race,
    this.tools = const [],
    this.compact = false,
    this.onSettings,
    this.onDiagnostics,
  });

  /// Opens the performance diagnostics (lactate tests).
  final VoidCallback? onDiagnostics;

  /// Opens the settings page; shown as the last navigation entry.
  final VoidCallback? onSettings;

  /// (label, icon) of the main areas.
  final List<(String, IconData)> items;
  final int selected;
  final ValueChanged<int> onSelect;

  /// (id, name) of the athletes.
  final List<(String, String)> profiles;
  final String profileId;
  final ValueChanged<String> onProfile;

  /// (name, days left, date text) of the next race.
  final (String, int, String)? race;

  /// Icon buttons at the bottom (calendar, Garmin, menu …).
  final List<Widget> tools;

  /// Icons only, for narrow windows.
  final bool compact;

  static String initials(String name) => name
      .split(' ')
      .where((p) => p.isNotEmpty)
      .take(2)
      .map((p) => p[0].toUpperCase())
      .join();

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final name = profiles.where((p) => p.$1 == profileId).firstOrNull?.$2 ?? '';
    final width = compact ? 84.0 : 252.0;
    return Container(
      width: width,
      decoration: xcHeroGradient(c),
      child: CustomPaint(
        painter: _SideGlow(c),
        child: SafeArea(
          right: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? Gap.s + 4 : Gap.m + 2,
              Gap.l,
              compact ? Gap.s + 4 : Gap.m + 2,
              Gap.m,
            ),
            child: Column(
              crossAxisAlignment: compact
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.stretch,
              children: [
                _Brand(compact: compact),
                const SizedBox(height: Gap.l),
                _ProfileSwitch(
                  name: name,
                  profiles: profiles,
                  profileId: profileId,
                  onProfile: onProfile,
                  compact: compact,
                ),
                const SizedBox(height: Gap.l),
                if (!compact)
                  Padding(
                    padding: const EdgeInsets.only(left: 12, bottom: Gap.s),
                    child: Text(
                      'TRAINING',
                      style: XcType.label(c).copyWith(
                        color: c.onHeroMuted.withValues(alpha: .7),
                        fontSize: 10.5,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                for (final (i, (label, icon)) in items.indexed)
                  _NavItem(
                    label: label,
                    icon: icon,
                    active: i == selected,
                    compact: compact,
                    onTap: () => onSelect(i),
                  ),
                if (onDiagnostics != null || onSettings != null)
                  const SizedBox(height: Gap.m),
                if (onDiagnostics != null)
                  _NavItem(
                    key: const ValueKey('sidebar-diagnostics'),
                    label: 'Leistungsdiagnostik',
                    icon: Icons.water_drop_outlined,
                    active: false,
                    compact: compact,
                    onTap: onDiagnostics!,
                  ),
                if (onSettings != null) ...[
                  _NavItem(
                    key: const ValueKey('sidebar-settings'),
                    label: 'Einstellungen',
                    icon: Icons.settings_outlined,
                    active: false,
                    compact: compact,
                    onTap: onSettings!,
                  ),
                ],
                const Spacer(),
                if (race case (final raceName, final days, final date))
                  _RaceCard(
                    name: raceName,
                    days: days,
                    date: date,
                    compact: compact,
                  ),
                const SizedBox(height: Gap.m),
                Theme(
                  data: Theme.of(context).copyWith(
                    iconButtonTheme: IconButtonThemeData(
                      style: IconButton.styleFrom(
                        foregroundColor: c.onHeroMuted,
                        hoverColor: c.onHero.withValues(alpha: .08),
                      ),
                    ),
                  ),
                  child: IconTheme(
                    data: IconThemeData(color: c.onHeroMuted, size: 21),
                    child: Wrap(
                      alignment: compact
                          ? WrapAlignment.center
                          : WrapAlignment.spaceBetween,
                      children: tools,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SideGlow extends CustomPainter {
  _SideGlow(this.c);
  final XcColors c;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * .2, size.height * .02);
    final r = size.width * 1.4;
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            c.action.withValues(alpha: .09),
            c.action.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_SideGlow old) => old.c != c;
}

class _Brand extends StatelessWidget {
  const _Brand({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final mark = Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            c.action,
            Color.lerp(c.action, const Color(0xff7fd3a8), .5)!,
          ],
        ),
        borderRadius: BorderRadius.circular(11),
        boxShadow: [
          BoxShadow(
            color: c.action.withValues(alpha: .25),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: CustomPaint(painter: _MarkPainter(c.onAction)),
    );
    if (compact) return mark;
    return Row(
      children: [
        mark,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'XC Ski Coach',
                style: TextStyle(
                  color: c.onHero,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.5,
                ),
              ),
              Text(
                'Training · Daten · Ziel',
                style: TextStyle(color: c.onHeroMuted, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Two ski tracks rising into a peak.
class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(
      Path()
        ..moveTo(w * .2, h * .72)
        ..lineTo(w * .45, h * .34)
        ..lineTo(w * .58, h * .52)
        ..lineTo(w * .68, h * .4)
        ..lineTo(w * .82, h * .72),
      pen,
    );
    canvas.drawLine(
      Offset(w * .18, h * .82),
      Offset(w * .84, h * .82),
      pen..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

class _ProfileSwitch extends StatelessWidget {
  const _ProfileSwitch({
    required this.name,
    required this.profiles,
    required this.profileId,
    required this.onProfile,
    required this.compact,
  });
  final String name, profileId;
  final List<(String, String)> profiles;
  final ValueChanged<String> onProfile;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final avatar = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c.onHero.withValues(alpha: .14),
        border: Border.all(color: c.action.withValues(alpha: .7), width: 1.5),
      ),
      child: Text(
        XcSidebar.initials(name),
        style: TextStyle(
          color: c.onHero,
          fontWeight: FontWeight.w800,
          fontSize: 13,
        ),
      ),
    );
    return PopupMenuButton<String>(
      key: const ValueKey('athlete-selector'),
      tooltip: 'Athlet wechseln',
      position: PopupMenuPosition.under,
      onSelected: onProfile,
      itemBuilder: (_) => [
        for (final (id, n) in profiles)
          CheckedPopupMenuItem(
            value: id,
            checked: id == profileId,
            child: Text(n.split(' ').first),
          ),
      ],
      child: Container(
        padding: EdgeInsets.all(compact ? 4 : 10),
        decoration: BoxDecoration(
          color: c.onHero.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.onHero.withValues(alpha: .10)),
        ),
        child: compact
            ? avatar
            : Row(
                children: [
                  avatar,
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.onHero,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          'Athlet wechseln',
                          style: TextStyle(
                            color: c.onHeroMuted,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.unfold_more, size: 18, color: c.onHeroMuted),
                ],
              ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.compact,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool active, compact;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool hover = false;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final active = widget.active;
    final fg = active ? c.onHero : c.onHeroMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: active,
        label: widget.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => hover = true),
          onExit: (_) => setState(() => hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 44,
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 0 : 12,
              ),
              decoration: BoxDecoration(
                color: active
                    ? c.onHero.withValues(alpha: .12)
                    : hover
                    ? c.onHero.withValues(alpha: .06)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: widget.compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (!widget.compact)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 3,
                      height: active ? 18 : 0,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: c.action,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  Icon(widget.icon, size: 21, color: active ? c.action : fg),
                  if (!widget.compact) ...[
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: fg,
                          fontSize: 14.5,
                          fontWeight: active
                              ? FontWeight.w700
                              : FontWeight.w500,
                          letterSpacing: -.1,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RaceCard extends StatelessWidget {
  const _RaceCard({
    required this.name,
    required this.days,
    required this.date,
    required this.compact,
  });
  final String name, date;
  final int days;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    if (compact) {
      return Column(
        children: [
          Text('$days', style: XcType.figure(c, color: c.onHero, size: 22)),
          Text('Tage', style: TextStyle(color: c.onHeroMuted, fontSize: 11)),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            c.action.withValues(alpha: .16),
            c.action.withValues(alpha: .03),
          ],
        ),
        border: Border.all(color: c.action.withValues(alpha: .28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.flag_rounded, size: 15, color: c.action),
              const SizedBox(width: 6),
              Text(
                'NÄCHSTES RENNEN',
                style: XcType.label(
                  c,
                ).copyWith(color: c.action, fontSize: 10.5, letterSpacing: 1.4),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.onHero,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('$days', style: XcType.figure(c, color: c.onHero, size: 30)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Tage · $date',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.onHeroMuted, fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
