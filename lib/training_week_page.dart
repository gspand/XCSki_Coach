/// Einstellungen › Trainingswoche: Wochenumfang, Zeit je Wochentag und die
/// Grenzen des Plans an einem Ort, mit der Herleitung, was diese Woche im
/// Plan steht (XC-UMFANG-4).
///
/// Grundsatz (Jan, 29.11.2026): Der Coach empfiehlt, der Athlet entscheidet.
/// Jede Schutzregel steht hier mit ihrer Wirkung in Stunden, ihrer Quelle
/// und einem Schalter – sichtbar, begründet, abschaltbar.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/intelligence/personal_rules/early_deload.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';

import 'coach_store.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

const weekdayNames = [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
];

/// XC-GERAET-1: Sportarten, die ein Trainingsgerät für die ganze Woche
/// setzt (Einstellungen › Trainingsgeräte), nicht der einzelne Wochentag.
const _equipmentSports = {TrainingModality.ercolina};

/// Zeiten, die man für einen Tag wählen kann.
const dayMinuteChoices = [30, 45, 60, 75, 90, 120, 150, 180, 240, 300];

/// Ohne gespeicherte Verfügbarkeit: jeden Tag eine Stunde mit den Sportarten
/// des Profils (sonst Skating, Klassisch und Laufen), am Wochenende zwei.
WeeklyAvailability defaultAvailability(Set<TrainingModality> sports) =>
    WeeklyAvailability([
      for (var d = 1; d <= 7; d++)
        WeekdayAvailability(
          weekday: d,
          minutes: d >= 6 ? 120 : 60,
          modalities: sports.isEmpty
              ? const {
                  TrainingModality.skiSkating,
                  TrainingModality.skiClassic,
                  TrainingModality.running,
                }
              : sports,
          longDay: d == 7,
        ),
    ]);

/// Kurzer Stand für die Einstellungsübersicht: was eingestellt ist und was
/// diese Woche im Plan steht – mit der Grenze, falls es weniger ist.
String trainingWeekSummary(CoachStore s, String athlete, {CalendarDay? today}) {
  final day = today ?? CalendarDay.ofLocal(clock.now());
  final w = s.today.weekVolume(athlete, day.weekStart);
  final own = s.ownWeeklyMinutes(athlete);
  final set = own ?? coachWeeklyMinutes(s, athlete, w);
  final days = athleteAvailability(
    s,
    athlete,
  ).days.where((d) => !d.restDay && d.modalities.isNotEmpty).length;
  final limit = switch (w.binding) {
    VolumeLimit.ramp => 'Steigerungsgrenze',
    VolumeLimit.deload => 'Entlastungswoche',
    VolumeLimit.availability => 'Zeit je Tag',
    VolumeLimit.taper => 'Taper',
    VolumeLimit.sports => 'Sportarten',
    _ => null,
  };
  return [
    own == null
        ? 'Empfehlung ${hoursText(set)}'
        : '${hoursText(own)} eingestellt',
    if (w.plannedMinutes != set)
      'diese Woche ${hoursText(w.plannedMinutes)}'
          '${limit == null ? '' : ' ($limit)'}',
    '$days Trainingstage',
  ].join(' · ');
}

/// Die gespeicherte Woche, sonst der Vorschlag (Ski und Laufen; Geräte
/// gelten ohnehin für jeden Trainingstag).
WeeklyAvailability athleteAvailability(CoachStore s, String id) =>
    s.goals.availabilityOf(id) ?? defaultAvailability(const {});

/// Speichert die Woche und plant neu.
void saveAvailability(CoachStore s, String id, List<WeekdayAvailability> days) {
  s.goals.saveAvailability(
    WeeklyAvailability(days),
    organizationId: organization,
    athleteId: id,
    nowUtcUs: clock.now().toUtc().microsecondsSinceEpoch,
  );
  s
    ..clearEquipmentCache(id)
    ..today.invalidate(id);
}

class TrainingWeekPage extends StatefulWidget {
  const TrainingWeekPage({
    super.key,
    required this.store,
    required this.athlete,
    this.today,
  });

  final CoachStore store;
  final String athlete;
  final CalendarDay? today;

  @override
  State<TrainingWeekPage> createState() => _TrainingWeekPageState();
}

class _TrainingWeekPageState extends State<TrainingWeekPage> {
  CoachStore get s => widget.store;
  String get id => widget.athlete;
  CalendarDay get today => widget.today ?? CalendarDay.ofLocal(clock.now());

  void _replan() {
    s
      ..clearEquipmentCache(id)
      ..today.invalidate(id);
    setState(() {});
  }

  Future<void> _setOwn(int? minutes) async {
    // XC-FOLGE-1: a value above the Steigerungsgrenze asks once how the
    // plan should reach it – before, 7,5 h set and 2,5 h in the plan looked
    // like «es ändert nichts» (Karina, 1.12.2026). The coach recommends,
    // the athlete decides.
    final w = s.today.weekVolume(id, today.weekStart);
    final cap = w.rampCapMinutes;
    final rampOn = s.rules.rulesOf(id).volume.autoRampUp;
    final above = minutes != null && rampOn && cap != null && minutes > cap;
    final wasAbove = (s.ownWeeklyMinutes(id) ?? 0) > (cap ?? 1 << 30);
    if (above && !wasAbove) {
      final now = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Über der Steigerungsgrenze'),
          content: Text(
            'Zuletzt hast du im Schnitt ${hoursText(w.chronicMinutes)} pro '
            'Woche trainiert. Die Steigerungsgrenze erlaubt diese Woche '
            '${hoursText(cap)} und steigt dann Woche für Woche. Große Sprünge '
            'erhöhen das Verletzungsrisiko (Gabbett 2016). Wie soll der Plan '
            '${hoursText(minutes)} erreichen?',
          ),
          actions: [
            TextButton(
              key: const ValueKey('volume-step'),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Schrittweise (empfohlen)'),
            ),
            FilledButton(
              key: const ValueKey('volume-now'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Ab dieser Woche'),
            ),
          ],
        ),
      );
      if (now == null || !mounted) return;
      if (now) {
        s.rules.save(
          id,
          s.rules
              .rulesOf(id)
              .withVolume(
                s.rules.rulesOf(id).volume.copyWith(autoRampUp: false),
              ),
          nowUtcUs: clock.now().toUtc().microsecondsSinceEpoch,
        );
      }
    }
    s.setOwnWeeklyMinutes(id, minutes);
    _replan();
  }

  void _setVolume(VolumeSettings v) {
    s.rules.save(
      id,
      s.rules.rulesOf(id).withVolume(v),
      nowUtcUs: clock.now().toUtc().microsecondsSinceEpoch,
    );
    _replan();
  }

  WeeklyAvailability get _availability => athleteAvailability(s, id);

  void _saveDay(WeekdayAvailability day) {
    saveAvailability(s, id, [
      for (final d in _availability.days)
        if (d.weekday == day.weekday) day else d,
    ]);
    _replan();
  }

  Future<void> _editDay(WeekdayAvailability day) async {
    final result = await editAvailabilityDay(context, day);
    if (result != null) _saveDay(result);
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final monday = today.weekStart;
    final thisWeek = s.today.weekVolume(id, monday);
    final nextWeek = s.today.weekVolume(id, monday.addDays(7));
    final own = s.ownWeeklyMinutes(id);
    final coach = coachWeeklyMinutes(s, id, thisWeek);
    final hours = own ?? coach;
    final volume = s.rules.rulesOf(id).volume;
    final earlySignal = s.today.earlyDeloadSignal(id, monday);
    final availability = _availability;
    return XcSettingsPage(
      title: 'Trainingswoche',
      children: [
        _Summary(thisWeek: thisWeek, nextWeek: nextWeek, own: own),
        const SizedBox(height: Gap.l),
        // XC-EINST-1: Stunden und die zwei Grenzen, die sie kürzen können,
        // stehen zusammen ganz oben – wer 10 h einstellt, sieht hier, ob
        // und warum im Plan weniger steht, und kann die Grenze abschalten.
        XcSection(
          title: 'Wochenumfang',
          footer:
              'Der Coach empfiehlt, du entscheidest: Beide Grenzen schützen '
              'vor Überlastung und lassen sich abschalten.',
          children: [
            XcStepperRow(
              valueKey: 'weekly-hours',
              title: 'Stunden pro Woche',
              subtitle: [
                own == null
                    ? 'Empfehlung des Coachs für diese Woche. Mit − oder + '
                          'gilt dein Wert.'
                    : 'Dein Wert. Der Coach empfiehlt diese Woche '
                          '${hoursText(coach)}.',
                ?goalSollNote(s, id, coach),
              ].join(' '),
              value: hoursText(hours),
              onMinus: hours <= 60 ? null : () => _setOwn(_step(hours, -30)),
              onPlus: hours >= 30 * 60 ? null : () => _setOwn(_step(hours, 30)),
            ),
            if (own != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.xs),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('volume-coach'),
                    onPressed: () => _setOwn(null),
                    icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                    label: Text('Wieder die Empfehlung (${hoursText(coach)})'),
                  ),
                ),
              ),
            XcSwitchRow(
              key: const ValueKey('volume-ramp'),
              title: 'Steigerungsgrenze',
              subtitle:
                  'Höchstens ${deNumber(CanonicalTodayService.progressionFactor, 1)} × '
                  'dein Schnitt der letzten vier Wochen '
                  '(${hoursText(thisWeek.chronicMinutes)}); große Sprünge '
                  'erhöhen das Verletzungsrisiko (Gabbett 2016).',
              effect: !volume.autoRampUp
                  ? 'Aus: dein Umfang gilt ab sofort voll.'
                  : thisWeek.binding == VolumeLimit.ramp
                  ? 'Greift: diese Woche ${hoursText(thisWeek.rampCapMinutes!)} '
                        'statt ${hoursText(hours)}. Sie steigt mit jeder Woche.'
                  : 'Greift diese Woche nicht '
                        '(Grenze ${hoursText(thisWeek.rampCapMinutes ?? 0)}).',
              value: volume.autoRampUp,
              onChanged: (on) => _setVolume(volume.copyWith(autoRampUp: on)),
            ),
            XcSwitchRow(
              key: const ValueKey('volume-deload'),
              title: 'Entlastungswochen',
              subtitle:
                  'Nach ${DeloadWeek.buildWeeks} vollen Wochen eine mit '
                  '${(DeloadWeek.factor * 100).round()} % (Trainingspraxis).',
              effect: !volume.deloadWeeks
                  ? null
                  : thisWeek.deloadMinutes != null
                  ? 'Diese Woche: ${hoursText(thisWeek.deloadMinutes!)}.'
                  : nextWeek.deloadMinutes != null
                  ? 'Nächste Woche ist eine.'
                  : 'Diese Woche nicht fällig.',
              value: volume.deloadWeeks,
              onChanged: (on) => _setVolume(volume.copyWith(deloadWeeks: on)),
            ),
            if (volume.deloadWeeks)
              XcSwitchRow(
                key: const ValueKey('volume-early-deload'),
                title: 'Früher entlasten bei Ermüdung',
                subtitle:
                    'Liegt dein HRV-Sieben-Tage-Schnitt an '
                    '${EarlyDeloadSignal.lowMornings} von '
                    '${EarlyDeloadSignal.windowDays} Morgen unter deinem '
                    'Normalbereich oder zeigt der Kontrolltest zweimal höheren '
                    'Puls, kommt die Entlastungswoche sofort (Plews et al. '
                    '2013; Zahl Trainingspraxis).',
                effect: !volume.earlyDeload
                    ? null
                    : earlySignal != null
                    ? 'Diese Woche: $earlySignal'
                    : 'Keine Ermüdungszeichen diese Woche.',
                value: volume.earlyDeload,
                onChanged: (on) => _setVolume(volume.copyWith(earlyDeload: on)),
              ),
          ],
        ),
        XcSection(
          title: 'Trainingstage',
          footer:
              'Zusammen bis ${hoursText(availability.trainableMinutesPerWeek)}. '
              'Das sind Grenzen: Der Coach wählt darin, was dich am meisten '
              'weiterbringt. Urlaub oder einen Skitag trägst du im Plan ein.',
          children: [
            // XC-WOCHE-12: formt die eigene Zeit die Woche schlecht, steht
            // hier, an welchen Tagen und was hilft – über den Tagen.
            if (s.today
                    .planQuality(id)
                    .map((w) => w.quality.lever)
                    .nonNulls
                    .firstOrNull
                case final lever?)
              Padding(
                padding: const EdgeInsets.all(Gap.m),
                child: XcNote(
                  lever,
                  icon: Icons.info_outline,
                  key: const ValueKey('week-shape-lever'),
                ),
              ),
            if (s.goals.availabilityOf(id) == null)
              const Padding(
                padding: EdgeInsets.all(Gap.m),
                child: XcNote(
                  'Vorschlag – sobald du einen Tag änderst, gilt die Woche so.',
                  warn: true,
                ),
              ),
            for (final d in availability.days)
              AvailabilityDayRow(
                key: ValueKey('availability-${d.weekday}'),
                day: d,
                onTap: () => _editDay(d),
              ),
          ],
        ),
        Text('Gilt nur auf diesem Gerät.', style: XcType.small(c)),
      ],
    );
  }

  /// Auf halbe Stunden gerundet, mindestens eine Stunde.
  static int _step(int minutes, int delta) {
    final next = ((minutes + delta) / 30).round() * 30;
    return next < 60 ? 60 : next;
  }
}

/// Was der Coach diese Woche empfiehlt – genau das, was ohne eigenen Wert
/// im Plan steht: das Soll der Zielzeit (sonst die Verfügbarkeit), gehalten
/// von Steigerungsgrenze und Entlastungswoche. XC-FOLGE-1: vorher stand hier
/// das Soll allein («Empfehlung 15 h») neben 2,5 h im Plan (Karina,
/// 1.12.2026).
int coachWeeklyMinutes(
  CoachStore s,
  String id,
  WeekVolumeExplanation thisWeek,
) {
  if (s.ownWeeklyMinutes(id) == null) return thisWeek.prescribedMinutes;
  return [
    s.goalWeeklyMinutes(id)?.minutes ??
        thisWeek.availableMinutes ??
        thisWeek.prescribedMinutes,
    if (thisWeek.rampOn && thisWeek.rampCapMinutes != null)
      thisWeek.rampCapMinutes!,
    ?thisWeek.deloadMinutes,
  ].reduce((a, b) => a < b ? a : b);
}

/// Das Soll der Zielzeit, wenn es über der Empfehlung dieser Woche liegt:
/// wohin der Coach steigert.
String? goalSollNote(CoachStore s, String id, int coach) {
  final g = s.goalWeeklyMinutes(id);
  if (g == null || g.minutes <= coach + 30) return null;
  if (g.outOfReach) {
    return 'Deine Zielzeit ist auch mit 20 h pro Woche nicht erreichbar. Der '
        'Coach steigert auf die Zeit, die deine Woche hergibt '
        '(${hoursText(g.minutes)}), höchstens '
        '${deNumber(CanonicalTodayService.progressionFactor, 1)} × pro Woche. '
        'Realistisch damit: ${CoachStore.raceTimeText(g.forecastSeconds)}.';
  }
  return 'Für deine Zielzeit wären ${hoursText(g.minutes)} pro Woche nötig. '
      'Der Coach steigert dorthin, höchstens '
      '${deNumber(CanonicalTodayService.progressionFactor, 1)} × pro Woche.';
}

/// Dunkles Kopffeld: was diese und nächste Woche im Plan steht und warum.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.thisWeek,
    required this.nextWeek,
    required this.own,
  });

  final WeekVolumeExplanation thisWeek, nextWeek;
  final int? own;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final on = c.onHero;
    final dim = c.onHeroMuted;
    Widget figure(String label, WeekVolumeExplanation w, {bool big = false}) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              style: XcType.label(c).copyWith(color: dim),
            ),
            const SizedBox(height: 2),
            Text(
              hoursText(w.plannedMinutes),
              key: ValueKey('week-volume-${big ? 'this' : 'next'}'),
              style: XcType.figure(c, color: on, size: big ? 40 : 26),
            ),
            Text(
              w.label.isEmpty ? 'Woche' : w.label,
              style: XcType.small(c).copyWith(color: dim),
            ),
          ],
        );
    return XcHeroSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: figure('Diese Woche im Plan', thisWeek, big: true),
              ),
              figure('Nächste Woche', nextWeek),
            ],
          ),
          const SizedBox(height: Gap.m),
          Text(
            limitSentence(thisWeek, own),
            key: const ValueKey('week-volume-reason'),
            style: XcType.body(c).copyWith(color: on),
          ),
        ],
      ),
    );
  }
}

/// Ein Satz: welche Grenze diese Woche den Umfang setzt.
String limitSentence(WeekVolumeExplanation w, int? own) {
  final planned = hoursText(w.plannedMinutes);
  // XC-UMFANG-5: the days have the time, a construction rule keeps the
  // week shorter – say which and what to change.
  // XC-DOSIS-PLAN: each session stays at the dose of its sport – part of
  // the Steigerungsgrenze; more time per day does not change it.
  if (w.composedShort && w.shortRule == 'dosis' && !w.taper) {
    return 'Im Plan stehen $planned von ${hoursText(w.frameMinutes)}. Jede '
        'Einheit bleibt bei der Dauer, die deine Historie für ihre Sportart '
        'belegt, und wächst, wenn du sie wiederholst. Das gehört zur '
        'Steigerungsgrenze: Mit eigenem Wochenumfang und ausgeschalteter '
        'Grenze füllt der Plan die Woche.';
  }
  if (w.composedShort && w.shortRule != null && !w.taper) {
    final days = w.availableMinutes == null
        ? ''
        : 'Deine Tage haben zusammen ${hoursText(w.availableMinutes!)}. ';
    final why = w.shortRule == 'lange-vor-dem-rennen'
        ? 'Vor dem Rennen bleibt die lange Einheit bei der Renndauer, und '
              'die übrigen Tage sind voll.'
        : 'Neben deiner langen Einheit bleibt der Tag davor oder danach bei '
              'höchstens 60 % von ihr, damit nicht zwei sehr lange Tage '
              '(über 2:30 h) aufeinander folgen, und Ercolina bleibt bei '
              'deiner Dosis (Trainingspraxis).';
    return 'Im Plan stehen $planned von ${hoursText(w.frameMinutes)}. '
        '$days$why Für mehr Umfang: mehr Zeit an den kurzen Tagen oder eine '
        'zweite Einheit (Doppeltag) – unter Trainingstage den Tag antippen.';
  }
  return switch (w.binding) {
    VolumeLimit.budget => 'Genau dein Wochenumfang: $planned.',
    VolumeLimit.goal =>
      'Das Soll für deine Zielzeit: $planned. Mit einem eigenen '
          'Wochenumfang gilt deiner.',
    VolumeLimit.ramp =>
      'Die Steigerungsgrenze hält dich bei $planned, weil du zuletzt im '
          'Schnitt ${hoursText(w.chronicMinutes)} trainiert hast. '
          '${own == null ? '' : 'Dein Umfang ${hoursText(own)} kommt Woche für Woche näher. '}'
          'Die Grenze ist eine Empfehlung und abschaltbar.',
    VolumeLimit.deload =>
      'Entlastungswoche nach drei Aufbauwochen: $planned. Danach geht es '
          'wieder aufwärts.',
    VolumeLimit.availability =>
      'Deine eingetragene Zeit je Tag reicht nur für $planned. Mehr Zeit '
          'an einzelnen Tagen oder eine zweite Einheit (Doppeltag) – unter '
          'Trainingstage den Tag antippen.',
    VolumeLimit.taper => 'Taper vor dem Rennen: $planned, Intensität bleibt.',
    VolumeLimit.sports =>
      'Im Plan stehen $planned von ${hoursText(w.frameMinutes)}: Mehr tragen '
          'deine Tage mit ihren Sportarten nicht, ohne Laufen zu schnell zu '
          'steigern oder dieselbe Belastung zwei Tage hintereinander zu legen. '
          'Mit Rad, Rollski oder Ercolina bei den Trainingstagen plant der '
          'Coach mehr.',
    VolumeLimit.none => 'Deine eingetragene Zeit ist der Rahmen: $planned.',
  };
}

String _sports(Set<TrainingModality> m) {
  String short(TrainingModality t) => switch (t) {
    TrainingModality.skiSkating => 'Skating',
    TrainingModality.skiClassic => 'Klassisch',
    TrainingModality.rollerSkiSkating => 'Rollski Skating',
    TrainingModality.rollerSkiClassic => 'Rollski klassisch',
    TrainingModality.ercolina => 'Ercolina',
    TrainingModality.running => 'Laufen',
    TrainingModality.bikeIndoor => 'Rad-Rolle',
    TrainingModality.bikeOutdoor => 'Rad draußen',
  };
  return [
    for (final t in TrainingModality.values)
      if (m.contains(t)) short(t),
  ].join(' · ');
}

/// Bearbeitet einen Wochentag (Ruhetag, Zeit, Sportarten, langer Tag);
/// null: abgebrochen.
Future<WeekdayAvailability?> editAvailabilityDay(
  BuildContext context,
  WeekdayAvailability day,
) => showModalBottomSheet<WeekdayAvailability>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: XcColors.of(context).surface,
  builder: (_) => _DaySheet(day: day),
);

/// Ein Wochentag der Verfügbarkeit: Zeit, Sportarten, langer Tag.
class AvailabilityDayRow extends StatelessWidget {
  const AvailabilityDayRow({super.key, required this.day, required this.onTap});
  final WeekdayAvailability day;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final rest = day.restDay || day.modalities.isEmpty || day.minutes == 0;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, 12, Gap.s, 12),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: Text(
                weekdayNames[day.weekday - 1].substring(0, 2),
                style: XcType.body(c).copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: Gap.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    rest
                        ? 'Ruhetag'
                        : day.hasSecond
                        ? 'bis ${day.minutes} min + ${day.secondMinutes} min '
                              '${day.secondTime.label.toLowerCase()}'
                              '${day.secondFasted ? ', nüchtern' : ''}'
                        : 'bis ${day.minutes} min',
                    style: XcType.body(c).copyWith(
                      fontWeight: FontWeight.w600,
                      color: rest ? c.muted : c.ink,
                    ),
                  ),
                  if (!rest)
                    Text(_sports(day.modalities), style: XcType.small(c)),
                ],
              ),
            ),
            if (day.longDay && !rest) XcPill('langer Tag', color: c.power),
            const SizedBox(width: Gap.xs),
            if (onTap != null) Icon(Icons.chevron_right, color: c.muted),
          ],
        ),
      ),
    );
  }
}

/// Ein Wochentag zum Bearbeiten: Ruhetag, Zeit, Sportarten, langer Tag.
class _DaySheet extends StatefulWidget {
  const _DaySheet({required this.day});
  final WeekdayAvailability day;

  @override
  State<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends State<_DaySheet> {
  late bool rest = widget.day.restDay;
  late int minutes = widget.day.minutes <= 0 ? 60 : widget.day.minutes;
  late Set<TrainingModality> sports = {...widget.day.modalities};
  late bool long = widget.day.longDay;
  late int second = widget.day.secondMinutes;
  late SessionTime secondTime = widget.day.secondTime;
  late bool fasted = widget.day.secondFasted;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final choices = {...dayMinuteChoices, minutes}.toList()..sort();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(weekdayNames[widget.day.weekday - 1], style: XcType.title(c)),
            const SizedBox(height: Gap.s),
            XcSwitchRow(
              key: const ValueKey('day-rest'),
              title: 'Ruhetag',
              subtitle:
                  'An diesem Tag plant der Coach nie Training. Das ist das '
                  'Minimum: Brauchst du mehr Erholung, plant der Coach '
                  'zusätzliche Ruhetage.',
              value: rest,
              onChanged: (v) => setState(() => rest = v),
            ),
            if (!rest) ...[
              const SizedBox(height: Gap.m),
              Text('ZEIT HÖCHSTENS', style: XcType.label(c)),
              const SizedBox(height: Gap.s),
              Wrap(
                spacing: Gap.s,
                runSpacing: Gap.s,
                children: [
                  for (final m in choices)
                    ChoiceChip(
                      key: ValueKey('day-minutes-$m'),
                      label: Text(
                        m < 120 || m % 60 != 0 ? '$m min' : '${m ~/ 60} h',
                      ),
                      selected: minutes == m,
                      onSelected: (_) => setState(() => minutes = m),
                    ),
                ],
              ),
              const SizedBox(height: Gap.l),
              Text('SPORTARTEN AN DIESEM TAG', style: XcType.label(c)),
              const SizedBox(height: Gap.s),
              Wrap(
                spacing: Gap.s,
                runSpacing: Gap.s,
                children: [
                  for (final t in TrainingModality.values)
                    if (!_equipmentSports.contains(t))
                      FilterChip(
                        label: Text(t.label),
                        selected: sports.contains(t),
                        onSelected: (on) => setState(
                          () => on ? sports.add(t) : sports.remove(t),
                        ),
                      ),
                ],
              ),
              const SizedBox(height: Gap.xs),
              Text(
                'Ski braucht mindestens 90 min, damit sich die Anfahrt lohnt. '
                'Die Ercolina stellst du unter Sportarten & Geräte ein.',
                style: XcType.small(c),
              ),
              const SizedBox(height: Gap.m),
              XcSwitchRow(
                key: const ValueKey('day-long'),
                title: 'Langer Tag',
                subtitle: 'Hier darf die lange Einheit der Woche liegen.',
                value: long,
                onChanged: (v) => setState(() => long = v),
              ),
              const SizedBox(height: Gap.l),
              Text('ZWEITE EINHEIT', style: XcType.label(c)),
              const SizedBox(height: Gap.xs),
              Text(
                'Z. B. 30 min in der Mittagspause. Immer locker, zählt zum '
                'Wochenumfang.',
                style: XcType.small(c),
              ),
              const SizedBox(height: Gap.s),
              Wrap(
                spacing: Gap.s,
                runSpacing: Gap.s,
                children: [
                  for (final m in const [0, 20, 30, 45, 60])
                    ChoiceChip(
                      key: ValueKey('day-second-$m'),
                      label: Text(m == 0 ? 'Keine' : '$m min'),
                      selected: second == m,
                      onSelected: (_) => setState(() => second = m),
                    ),
                ],
              ),
              if (second > 0) ...[
                const SizedBox(height: Gap.s),
                Wrap(
                  spacing: Gap.s,
                  runSpacing: Gap.s,
                  children: [
                    for (final t in SessionTime.values)
                      ChoiceChip(
                        key: ValueKey('day-second-time-${t.name}'),
                        label: Text(t.label),
                        selected: secondTime == t,
                        onSelected: (_) => setState(() {
                          secondTime = t;
                          if (t != SessionTime.morning) fasted = false;
                        }),
                      ),
                  ],
                ),
                if (secondTime == SessionTime.morning)
                  XcSwitchRow(
                    key: const ValueKey('day-second-fasted'),
                    title: 'Nüchtern',
                    subtitle:
                        'Vor dem Frühstück; vor einem harten Tag mit '
                        'Frühstück.',
                    value: fasted,
                    onChanged: (v) => setState(() => fasted = v),
                  ),
              ],
            ],
            const SizedBox(height: Gap.l),
            FilledButton(
              key: const ValueKey('day-save'),
              onPressed: !rest && sports.isEmpty
                  ? null
                  : () => Navigator.pop(
                      context,
                      WeekdayAvailability(
                        weekday: widget.day.weekday,
                        minutes: rest ? 0 : minutes,
                        modalities: rest ? const {} : sports,
                        restDay: rest,
                        longDay: !rest && long,
                        secondMinutes: rest ? 0 : second,
                        secondTime: secondTime,
                        secondFasted:
                            secondTime == SessionTime.morning && fasted,
                      ),
                    ),
              child: Text(
                !rest && sports.isEmpty
                    ? 'Mindestens eine Sportart'
                    : 'Übernehmen',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
