/// XC-SEITE-1 · Arbeit je Seite im Diagonal-Armzug und die Steigerung daraus.
///
/// Gilt für jeden Athleten und rechnet nur aus dessen eigenen Zügen. Verglichen
/// wird die **Arbeit pro Zug**, nicht die Leistung im Zug: Die Zugdauer hängt
/// an der Zugerkennung und kann je Seite verschieden sein, die Arbeit nicht.
///
/// Grenzen (Trainingspraxis, keine Diagnose): Für Seitenunterschiede im
/// Diagonalzug gibt es keine belegten Normwerte; die oft genannten 10–15 % sind
/// nicht durchgehend belegt (Parkinson et al. 2021). Deshalb zählt der
/// Vergleich des Athleten mit sich selbst.
library;

import 'dart:math' as math;

import 'normalized_session.dart';

enum ArmSide {
  left('links'),
  right('rechts');

  const ArmSide(this.label);
  final String label;

  ArmSide get other => this == left ? right : left;
}

/// Single-arm strokes of one five-minute block of a session.
class SideBlock {
  const SideBlock({
    required this.index,
    required this.seconds,
    required this.leftStrokes,
    required this.rightStrokes,
    required this.leftWorkJoule,
    required this.rightWorkJoule,
    this.longestRunSeconds = 0,
  });

  /// Length of a block; [index] counts them from the first stroke.
  static const int minutes = 5;

  /// Key of the block list in `rawMetadata` of an Ercolina session.
  static const String metadataKey = 'classicSideBlocks';

  final int index;

  /// Time spent in single-arm pulling, breaks left out.
  final double seconds;
  final int leftStrokes;
  final int rightStrokes;
  final double leftWorkJoule;
  final double rightWorkJoule;

  /// Longest unbroken single-arm pull up to its end in this block.
  final double longestRunSeconds;

  List<num> toJson() => [
    index,
    _round(seconds),
    leftStrokes,
    rightStrokes,
    _round(leftWorkJoule),
    _round(rightWorkJoule),
    _round(longestRunSeconds),
  ];

  static double _round(double v) => (v * 10).round() / 10;

  static SideBlock? fromJson(Object? raw) {
    if (raw is! List || raw.length < 6 || raw.any((v) => v is! num)) {
      return null;
    }
    final v = raw.cast<num>();
    return SideBlock(
      index: v[0].toInt(),
      seconds: v[1].toDouble(),
      leftStrokes: v[2].toInt(),
      rightStrokes: v[3].toInt(),
      leftWorkJoule: v[4].toDouble(),
      rightWorkJoule: v[5].toDouble(),
      longestRunSeconds: v.length > 6 ? v[6].toDouble() : 0,
    );
  }
}

/// How much less work per stroke the weaker side does.
class SideDeficit {
  const SideDeficit(this.weaker, this.percent);

  final ArmSide weaker;
  final double percent;

  /// Null without strokes or work on both sides.
  static SideDeficit? of(Iterable<SideBlock> blocks) {
    var ln = 0, rn = 0;
    var lw = 0.0, rw = 0.0;
    for (final b in blocks) {
      ln += b.leftStrokes;
      rn += b.rightStrokes;
      lw += b.leftWorkJoule;
      rw += b.rightWorkJoule;
    }
    if (ln == 0 || rn == 0 || lw <= 0 || rw <= 0) return null;
    final l = lw / ln, r = rw / rn;
    return SideDeficit(
      r <= l ? ArmSide.right : ArmSide.left,
      100 * (1 - math.min(l, r) / math.max(l, r)),
    );
  }

  /// The deficit of [side]; negative when [side] is the stronger one.
  double on(ArmSide side) => side == weaker ? percent : -percent;
}

/// The single-arm part of one session.
class DiagonalSession {
  DiagonalSession({
    required this.sessionId,
    required this.startedAt,
    required this.blocks,
  });

  /// Fewer strokes per side say nothing about a side difference.
  static const int minStrokesPerSide = 60;

  /// Null when the session has too few single-arm strokes, or watts from a
  /// firmware without reference check.
  static DiagonalSession? of(NormalizedSession s) {
    if (s.source != NormalizedSessionSource.ercolina) return null;
    if ((s.dataQuality.calibrationConfidence ?? 0) < .85) return null;
    final raw = s.rawMetadata[SideBlock.metadataKey];
    if (raw is! List) return null;
    final blocks = [for (final b in raw) ?SideBlock.fromJson(b)];
    final l = blocks.fold(0, (a, b) => a + b.leftStrokes);
    final r = blocks.fold(0, (a, b) => a + b.rightStrokes);
    if (math.min(l, r) < minStrokesPerSide) return null;
    if (SideDeficit.of(blocks) == null) return null;
    return DiagonalSession(
      sessionId: s.id,
      startedAt: s.startedAtLocal,
      blocks: blocks,
    );
  }

  final String sessionId;
  final DateTime startedAt;
  final List<SideBlock> blocks;

  double get diagonalMinutes => blocks.fold(0.0, (a, b) => a + b.seconds) / 60;

  double get longestRunMinutes =>
      blocks.fold(0.0, (a, b) => math.max(a, b.longestRunSeconds)) / 60;

  SideDeficit get deficit => SideDeficit.of(blocks)!;

  /// First and last third of the blocks with enough strokes on both sides;
  /// null under three such blocks.
  ({SideDeficit early, SideDeficit late})? get course {
    final full = [
      for (final b in blocks)
        if (math.min(b.leftStrokes, b.rightStrokes) >= 30) b,
    ];
    if (full.length < 3) return null;
    final n = math.max(1, full.length ~/ 3);
    final early = SideDeficit.of(full.take(n));
    final late = SideDeficit.of(full.skip(full.length - n));
    if (early == null || late == null) return null;
    return (early: early, late: late);
  }

  /// Whether the weaker side held until the end: at most
  /// [DiagonalProgression.holdPercent] behind in the last third, or no more
  /// than [DiagonalProgression.widenPercent] points wider than at the start.
  /// Null without a course: a short session shows no end to judge.
  bool? get held {
    final c = course;
    if (c == null) return null;
    final late = c.late.percent;
    return late <= DiagonalProgression.holdPercent ||
        late - c.early.on(c.late.weaker) <= DiagonalProgression.widenPercent;
  }
}

enum SideFindingKind { noData, balanced, once, recurring }

/// What the sessions of the last weeks say about the sides.
class SideFinding {
  const SideFinding(this.kind, {this.weaker, this.percent, this.sessions = 0});

  static const int windowDays = 42;

  /// From here a difference of a session counts. The session mean is accurate
  /// to about 1 %, so 5 % is no measurement noise (Trainingspraxis).
  static const double notablePercent = 5;

  final SideFindingKind kind;
  final ArmSide? weaker;

  /// Mean deficit of the sessions that show it.
  final double? percent;

  /// Sessions with enough diagonal strokes in the window.
  final int sessions;

  /// Recurring: at least two sessions show the same weaker side, and they are
  /// more than half of the sessions in the window.
  static SideFinding of(List<DiagonalSession> all, {required DateTime now}) {
    final from = now.subtract(const Duration(days: windowDays));
    final recent = [
      for (final s in all)
        if (s.startedAt.isAfter(from) && !s.startedAt.isAfter(now)) s,
    ];
    if (recent.isEmpty) return const SideFinding(SideFindingKind.noData);
    for (final side in ArmSide.values) {
      final shown = [
        for (final s in recent)
          if (s.deficit.weaker == side && s.deficit.percent >= notablePercent)
            s.deficit.percent,
      ];
      if (shown.length >= 2 && shown.length * 2 > recent.length) {
        return SideFinding(
          SideFindingKind.recurring,
          weaker: side,
          percent: shown.reduce((a, b) => a + b) / shown.length,
          sessions: recent.length,
        );
      }
    }
    final last = recent.reduce(
      (a, b) => a.startedAt.isAfter(b.startedAt) ? a : b,
    );
    if (last.deficit.percent >= notablePercent) {
      return SideFinding(
        SideFindingKind.once,
        weaker: last.deficit.weaker,
        percent: last.deficit.percent,
        sessions: recent.length,
      );
    }
    return SideFinding(SideFindingKind.balanced, sessions: recent.length);
  }

  String get text => switch (kind) {
    SideFindingKind.noData =>
      'Noch zu wenige Diagonalzüge in den letzten $windowDays Tagen, um die '
          'Seiten zu vergleichen. Der Plan beginnt mit kurzen Blöcken.',
    SideFindingKind.balanced =>
      'Beide Seiten leisten im Diagonalzug ähnlich viel Arbeit pro Zug.',
    SideFindingKind.once =>
      '${_cap(weaker!.label)} leistete zuletzt ${percent!.round()} % weniger '
          'Arbeit pro Zug als ${weaker!.other.label}. Eine Einheit allein '
          'sagt wenig; der Coach beobachtet es.',
    SideFindingKind.recurring =>
      '${_cap(weaker!.label)} leistet wiederholt weniger Arbeit pro Zug als '
          '${weaker!.other.label} (im Mittel ${percent!.round()} %).',
  };

  static String _cap(String s) => s[0].toUpperCase() + s.substring(1);
}

/// The next step of the diagonal pull: first longer blocks, then resistance.
class DiagonalProgression {
  const DiagonalProgression({
    required this.level,
    required this.reason,
    this.ownBlockMinutes,
    this.weekly = false,
  });

  /// Without own data every athlete starts here.
  static const start = DiagonalProgression(
    level: 0,
    reason: 'Noch keine vergleichbare Diagonal-Einheit: kurze Blöcke.',
  );

  /// Block length per level; the last level keeps the length and raises the
  /// resistance by one step.
  static const List<int> blockMinutesByLevel = [5, 6, 8, 10, 10];
  static const double holdPercent = 10;
  static const double widenPercent = 5;

  /// After a longer break the progression starts again.
  static const Duration resetAfter = Duration(days: 28);

  final int level;
  final String reason;

  /// Block length the athlete set himself; the coach recommends.
  final int? ownBlockMinutes;

  /// Whether a recurring side difference asks for a diagonal session each
  /// week.
  final bool weekly;

  int get coachBlockMinutes => blockMinutesByLevel[level];
  int get blockMinutes => ownBlockMinutes ?? coachBlockMinutes;
  bool get moreResistance =>
      blockMinutes >= blockMinutesByLevel.last &&
      level == blockMinutesByLevel.length - 1;

  DiagonalProgression withOwn(int? minutes) => DiagonalProgression(
    level: level,
    reason: reason,
    ownBlockMinutes: minutes,
    weekly: weekly,
  );

  /// The same step for a weekly diagonal session, with why in front of its
  /// reason; null: no weekly session.
  DiagonalProgression because(String? why) => why == null
      ? this
      : DiagonalProgression(
          level: level,
          reason: '$why $reason',
          ownBlockMinutes: ownBlockMinutes,
          weekly: true,
        );

  /// Walks the sessions from old to new. A session with about two blocks of
  /// the current length (1.6: transitions are not measured), one of them
  /// unbroken, moves one level up when the weaker side held, one
  /// down when it did not; at most one step up in seven days.
  static DiagonalProgression of(
    List<DiagonalSession> all, {
    required DateTime now,
  }) {
    final sorted = [
      for (final s in all)
        if (!s.startedAt.isAfter(now)) s,
    ]..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    var level = 0;
    var reason = start.reason;
    DateTime? last, raised;
    for (final s in sorted) {
      if (last != null && s.startedAt.difference(last) > resetAfter) {
        level = 0;
        raised = null;
      }
      last = s.startedAt;
      if (s.held == false) {
        level = math.max(0, level - 1);
        reason =
            'In der letzten Diagonal-Einheit fiel eine Seite hinten ab: '
            'kürzere Blöcke, gleicher Widerstand.';
      } else if (s.held == null ||
          s.diagonalMinutes < 1.6 * blockMinutesByLevel[level] ||
          s.longestRunMinutes < .9 * blockMinutesByLevel[level]) {
        reason =
            'Die letzte Diagonal-Einheit oder ihre Blöcke waren zu kurz für '
            'den nächsten Schritt: gleiche Blöcke.';
      } else if (raised != null && s.startedAt.difference(raised).inDays < 7) {
        reason = 'Höchstens ein Schritt pro Woche: gleiche Blöcke.';
      } else if (level < blockMinutesByLevel.length - 1) {
        level++;
        raised = s.startedAt;
        reason = level == blockMinutesByLevel.length - 1
            ? 'Beide Seiten hielten lange Blöcke durch: jetzt etwas mehr '
                  'Widerstand.'
            : 'Beide Seiten hielten bis zum Schluss: etwas längere Blöcke, '
                  'gleicher Widerstand.';
      } else {
        reason = 'Beide Seiten hielten bis zum Schluss: so beibehalten.';
      }
    }
    if (last == null) return start;
    if (now.difference(last) > resetAfter) {
      return const DiagonalProgression(
        level: 0,
        reason: 'Längere Pause im Diagonalzug: wieder kurze Blöcke.',
      );
    }
    return DiagonalProgression(level: level, reason: reason);
  }
}
