/// Einstellungen › Trainingswoche: Wochenumfang, Zeit je Wochentag und die
/// Grenzen des Plans an einem Ort, mit der Herleitung, was diese Woche im
/// Plan steht (XC-UMFANG-4).
///
/// Grundsatz (Jan, 29.11.2026): Der Coach empfiehlt, der Athlet entscheidet.
/// Jede Schutzregel steht hier mit ihrer Wirkung in Stunden, ihrer Quelle
/// und einem Schalter – sichtbar, begründet, abschaltbar.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/athlete_profile/athlete_profile.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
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

/// XC-ROLLE-1: wie Rad in die Woche kommt.
enum _Bike { off, trainer, outdoor }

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

/// Kurzer Stand für die Einstellungsübersicht.
String trainingWeekSummary(CoachStore s, String athlete) {
  final own = s.ownWeeklyMinutes(athlete);
  final a = s.goals.availabilityOf(athlete);
  final days = a?.days.where((d) => !d.restDay && d.modalities.isNotEmpty);
  return [
    own == null ? 'Umfang: Coach entscheidet' : '${hoursText(own)} pro Woche',
    if (days != null) '${days.length} Trainingstage',
  ].join(' · ');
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
  CalendarDay get today => widget.today ?? CalendarDay.ofLocal(DateTime.now());

  void _replan() {
    s
      ..clearEquipmentCache(id)
      ..today.invalidate(id);
    setState(() {});
  }

  void _setOwn(int? minutes) {
    s.setOwnWeeklyMinutes(id, minutes);
    _replan();
  }

  void _setVolume(VolumeSettings v) {
    s.rules.save(
      id,
      s.rules.rulesOf(id).withVolume(v),
      nowUtcUs: DateTime.now().toUtc().microsecondsSinceEpoch,
    );
    _replan();
  }

  WeeklyAvailability get _availability =>
      s.goals.availabilityOf(id) ??
      defaultAvailability({
        for (final sport in AthleteProfileRepository(s.db).load(id).sports)
          ...switch (sport) {
            'skiSkating' => {TrainingModality.skiSkating},
            'skiClassic' => {TrainingModality.skiClassic},
            'rollerSki' => {
              TrainingModality.rollerSkiSkating,
              TrainingModality.rollerSkiClassic,
            },
            'ercolina' => {TrainingModality.ercolina},
            'running' => {TrainingModality.running},
            'cycling' => {TrainingModality.bikeOutdoor},
            _ => const <TrainingModality>{},
          },
      });

  void _saveDay(WeekdayAvailability day) {
    final days = [
      for (final d in _availability.days)
        if (d.weekday == day.weekday) day else d,
    ];
    s.goals.saveAvailability(
      WeeklyAvailability(days),
      organizationId: organization,
      athleteId: id,
      nowUtcUs: DateTime.now().toUtc().microsecondsSinceEpoch,
    );
    _replan();
  }

  /// XC-ROLLE-1/2 (Jan, 30.11.2026: «immer Rad im Plan, aber das ist ja
  /// eigentlich Rad-Rolle» und «Sportarten, die ich tageweise auswähle,
  /// sollen auch Radfahren innen sein»): Rad draußen and Rad-Rolle are sports
  /// of the weekday. This choice sets them on every training day at once;
  /// a single day is changed in its sheet. The plan names the ride by what
  /// the day allows: «Rad» where riding outside is listed, else «Rolle».
  void _setBike(_Bike bike) {
    final days = [
      for (final d in _availability.days)
        d.restDay
            ? d
            : d.copyWith(
                modalities: {...d.modalities}
                  ..remove(TrainingModality.bikeOutdoor)
                  ..remove(TrainingModality.bikeIndoor)
                  ..addAll(switch (bike) {
                    _Bike.off => const <TrainingModality>{},
                    _Bike.trainer => {TrainingModality.bikeIndoor},
                    _Bike.outdoor => {TrainingModality.bikeOutdoor},
                  }),
              ),
    ];
    s.goals.saveAvailability(
      WeeklyAvailability(days),
      organizationId: organization,
      athleteId: id,
      nowUtcUs: DateTime.now().toUtc().microsecondsSinceEpoch,
    );
    _replan();
  }

  Widget _bikeSection(WeeklyAvailability availability) {
    final training = [
      for (final d in availability.days)
        if (!d.restDay) d,
    ];
    List<String> on(TrainingModality t) => [
      for (final d in training)
        if (d.modalities.contains(t))
          weekdayNames[d.weekday - 1].substring(0, 2),
    ];
    final outdoor = on(TrainingModality.bikeOutdoor);
    final trainer = on(TrainingModality.bikeIndoor);
    final bike = outdoor.isEmpty && trainer.isEmpty
        ? _Bike.off
        : trainer.isEmpty && outdoor.length == training.length
        ? _Bike.outdoor
        : outdoor.isEmpty && trainer.length == training.length
        ? _Bike.trainer
        : null;
    return XcSection(
      title: 'Rad',
      footer: switch (bike) {
        _Bike.off =>
          'Kein Rad im Plan, außer als letzte Wahl, wenn sonst nichts '
              'geht.',
        _Bike.trainer =>
          'An jedem Trainingstag die Rolle. Im Plan steht «Rolle», und '
              'deine Regeln für die Rolle gelten, z. B. höchstens 90 min.',
        _Bike.outdoor =>
          'An jedem Trainingstag Rad draußen. Im Plan steht «Rad»; Regeln '
              'für die Rolle gelten dann nicht.',
        null =>
          'Je Tag gewählt: ${[if (trainer.isNotEmpty) 'Rolle ${trainer.join(', ')}', if (outdoor.isNotEmpty) 'Rad draußen ${outdoor.join(', ')}'].join('; ')}. '
              'Einzelne Tage änderst du oben im Tag.',
      },
      children: [
        Padding(
          padding: const EdgeInsets.all(Gap.m),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<_Bike>(
              key: const ValueKey('bike-mode'),
              showSelectedIcon: false,
              emptySelectionAllowed: true,
              segments: const [
                ButtonSegment(value: _Bike.off, label: Text('Kein Rad')),
                ButtonSegment(value: _Bike.trainer, label: Text('Rolle')),
                ButtonSegment(value: _Bike.outdoor, label: Text('Draußen')),
              ],
              selected: {?bike},
              onSelectionChanged: (v) {
                if (v.isNotEmpty) _setBike(v.first);
              },
            ),
          ),
        ),
      ],
    );
  }

  /// XC-OHNEUHR-1: a period trained without a watch counts like training
  /// for the volume limit and the re-entry after a break.
  Widget _untrackedSection() {
    final u = s.untracked(id);
    String date(CalendarDay d) => '${d.day}.${d.month}.${d.year}';
    return XcSection(
      title: 'Ohne Uhr trainiert',
      footer:
          'Eine Zeit ohne Aufzeichnung sieht sonst wie eine Pause aus: Der '
          'Coach hielte deine Belastbarkeit für klein und plante einen '
          'Wiedereinstieg. Eingetragen zählt sie wie Training, an sechs Tagen '
          'pro Woche gleich viel. Die Sportart bleibt offen.',
      children: [
        XcSettingTile(
          key: const ValueKey('untracked-period'),
          icon: Icons.watch_off_outlined,
          title: u == null ? 'Zeitraum eintragen' : 'Zeitraum',
          value: u == null ? 'Keiner' : '${date(u.from)} – ${date(u.to)}',
          onTap: _pickUntracked,
        ),
        if (u != null) ...[
          XcStepperRow(
            title: 'Stunden pro Woche ohne Uhr',
            value: hoursText(u.minutesPerWeek),
            valueKey: 'untracked-hours',
            onMinus: u.minutesPerWeek <= 60
                ? null
                : () => _setUntracked(u, u.minutesPerWeek - 60),
            onPlus: u.minutesPerWeek >= 25 * 60
                ? null
                : () => _setUntracked(u, u.minutesPerWeek + 60),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('untracked-remove'),
              onPressed: () {
                s.setUntracked(id, null);
                _replan();
              },
              child: const Text('Zeitraum entfernen'),
            ),
          ),
        ],
      ],
    );
  }

  void _setUntracked(UntrackedTraining u, int minutesPerWeek) {
    s.setUntracked(
      id,
      UntrackedTraining(from: u.from, to: u.to, minutesPerWeek: minutesPerWeek),
    );
    _replan();
  }

  Future<void> _pickUntracked() async {
    final u = s.untracked(id);
    DateTime at(CalendarDay d) => DateTime(d.year, d.month, d.day);
    final last = at(today.addDays(-1));
    final range = await showDateRangePicker(
      context: context,
      firstDate: at(today.addDays(-365)),
      lastDate: last,
      initialDateRange: u == null
          ? null
          : DateTimeRange(
              start: at(u.from),
              end: at(u.to).isAfter(last) ? last : at(u.to),
            ),
      helpText: 'Ohne Uhr trainiert',
    );
    if (range == null) return;
    s.setUntracked(
      id,
      UntrackedTraining(
        from: CalendarDay.ofLocal(range.start),
        to: CalendarDay.ofLocal(range.end),
        // A start value; the athlete sets his own below.
        minutesPerWeek: u?.minutesPerWeek ?? s.ownWeeklyMinutes(id) ?? 8 * 60,
      ),
    );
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
    final soll = s.goalWeeklyMinutes(id);
    final volume = s.rules.rulesOf(id).volume;
    final availability = _availability;
    final cycle = GarminArchive(s, id).cycleApplies;
    return XcSettingsPage(
      title: 'Trainingswoche',
      children: [
        _Summary(thisWeek: thisWeek, nextWeek: nextWeek, own: own),
        // XC-WOCHE-12: does the own availability shape the week badly, the
        // page says which days and what helps.
        if (s.today
                .planQuality(id)
                .map((w) => w.quality.lever)
                .nonNulls
                .firstOrNull
            case final lever?) ...[
          const SizedBox(height: Gap.m),
          XcSection(
            title: 'So formt deine Zeit die Woche',
            children: [
              Padding(
                padding: const EdgeInsets.all(Gap.m),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, size: 18, color: c.accent),
                    const SizedBox(width: Gap.s),
                    Expanded(
                      child: Text(
                        lever,
                        key: const ValueKey('week-shape-lever'),
                        style: XcType.small(c).copyWith(color: c.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: Gap.l),
        XcSection(
          title: 'Wochenumfang',
          footer: own == null
              ? 'Ohne eigenen Wert plant der Coach '
                    '${soll == null ? 'mit deiner Zeit laut Verfügbarkeit' : 'das Soll für deine Zielzeit (${hoursText(soll.minutes)})'}.'
              : 'Das ist dein Umfang. Der Coach legt nie mehr in die Woche; '
                    'weniger nur, wenn eine Grenze greift. Mit «Coach bestimmt» '
                    'plant er wieder selbst.',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, Gap.s),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  key: const ValueKey('volume-mode'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.auto_awesome_outlined, size: 17),
                      label: Text('Coach bestimmt'),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.tune, size: 17),
                      label: Text('Eigener Umfang'),
                    ),
                  ],
                  selected: {own != null},
                  onSelectionChanged: (v) => _setOwn(
                    v.first
                        ? _step(soll?.minutes ?? thisWeek.prescribedMinutes, 0)
                        : null,
                  ),
                ),
              ),
            ),
            if (own != null)
              XcStepperRow(
                valueKey: 'weekly-hours',
                title: 'Stunden pro Woche',
                subtitle: soll == null
                    ? null
                    : 'Empfehlung für deine Zielzeit: ${hoursText(soll.minutes)}',
                value: hoursText(own),
                onMinus: own <= 60 ? null : () => _setOwn(_step(own, -30)),
                onPlus: own >= 30 * 60 ? null : () => _setOwn(_step(own, 30)),
              ),
          ],
        ),
        XcSection(
          title: 'So rechnet der Plan diese Woche',
          footer:
              'Der Coach nimmt den kleinsten dieser Werte. Die Schalter sind '
              'Empfehlungen aus der Forschung; du entscheidest.',
          children: [
            _Step(
              label: own != null
                  ? 'Dein Wochenumfang'
                  : soll != null
                  ? 'Soll für deine Zielzeit'
                  : 'Wochenumfang',
              value: thisWeek.budgetMinutes == null
                  ? 'offen'
                  : hoursText(thisWeek.budgetMinutes!),
              note: own != null
                  ? null
                  : soll != null
                  ? 'Aus Zielzeit und Rennprognose (Tanda 2011). Mit einem '
                        'eigenen Umfang oben gilt deiner.'
                  : 'Nicht eingestellt.',
              binding:
                  thisWeek.binding == VolumeLimit.budget ||
                  thisWeek.binding == VolumeLimit.goal,
            ),
            _Step(
              label: 'Zeit laut Verfügbarkeit',
              value: thisWeek.availableMinutes == null
                  ? 'offen'
                  : hoursText(thisWeek.availableMinutes!),
              note: thisWeek.binding == VolumeLimit.availability
                  ? 'Du hast weniger Zeit eingetragen als dein Umfang. Trag '
                        'unten an einzelnen Tagen mehr Zeit ein.'
                  : 'Summe deiner Tage unten, mit Urlaub und Ausnahmen.',
              binding: thisWeek.binding == VolumeLimit.availability,
            ),
            XcSwitchRow(
              key: const ValueKey('volume-ramp'),
              title: 'Steigerungsgrenze',
              subtitle:
                  'Höchstens ${deNumber(CanonicalTodayService.progressionFactor, 1)} × '
                  'dein Schnitt der letzten vier Wochen '
                  '(${hoursText(thisWeek.chronicMinutes)}). Große Sprünge im '
                  'Umfang erhöhen das Risiko für Überlastung (Gabbett 2016).',
              effect: !volume.autoRampUp
                  ? 'Aus: dein Umfang gilt ab sofort voll.'
                  : thisWeek.binding == VolumeLimit.ramp
                  ? 'Greift: diese Woche höchstens '
                        '${hoursText(thisWeek.rampCapMinutes!)}'
                        '${thisWeek.budgetMinutes == null ? '' : ' statt ${hoursText(thisWeek.budgetMinutes!)}'}. '
                        'Jede Woche, die du so trainierst, hebt die Grenze.'
                  : 'Greift diese Woche nicht '
                        '(Grenze ${hoursText(thisWeek.rampCapMinutes ?? 0)}).',
              value: volume.autoRampUp,
              onChanged: (on) => _setVolume(volume.copyWith(autoRampUp: on)),
            ),
            XcSwitchRow(
              key: const ValueKey('volume-deload'),
              title: 'Entlastungswochen',
              subtitle:
                  'Nach ${DeloadWeek.buildWeeks} Wochen mit mindestens '
                  '${(DeloadWeek.buildShare * 100).round()} % deines Umfangs '
                  'eine Woche mit ${(DeloadWeek.factor * 100).round()} %, '
                  'damit sich der Körper anpasst (Trainingspraxis, 3:1-Zyklus).',
              effect: !volume.deloadWeeks
                  ? null
                  : thisWeek.deloadMinutes != null
                  ? 'Diese Woche ist eine Entlastungswoche: '
                        '${hoursText(thisWeek.deloadMinutes!)}.'
                  : nextWeek.deloadMinutes != null
                  ? 'Nächste Woche ist eine Entlastungswoche.'
                  : 'Diese Woche nicht fällig.',
              value: volume.deloadWeeks,
              onChanged: (on) => _setVolume(volume.copyWith(deloadWeeks: on)),
            ),
            if (thisWeek.taper)
              const _Step(
                label: 'Taper',
                value: '−45 %',
                note:
                    'Die letzten zehn Tage vor dem Rennen: weniger Umfang, '
                    'Intensität bleibt (Bosquet et al. 2007).',
                binding: true,
              ),
            _Result(thisWeek: thisWeek),
          ],
        ),
        XcSection(
          title: 'Wann kannst du trainieren?',
          footer:
              'Zusammen bis ${hoursText(availability.trainableMinutesPerWeek)} '
              'pro Woche. Das sind Grenzen, keine Vorgaben: Der Coach wählt '
              'innerhalb dieser Zeiten, was dich am meisten weiterbringt, '
              'und plant mindestens einen Ruhetag. Einzelne Tage (Urlaub, '
              'Skitag) änderst du im Plan unter „Urlaub & Ausnahmen“.',
          children: [
            if (s.goals.availabilityOf(id) == null)
              const Padding(
                padding: EdgeInsets.all(Gap.m),
                child: XcNote(
                  'Noch nicht eingetragen. Unten steht ein Vorschlag; sobald '
                  'du einen Tag änderst, gilt die ganze Woche so.',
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
        _bikeSection(availability),
        _untrackedSection(),
        XcSection(
          title: 'Vorlieben',
          children: [
            XcSwitchRow(
              title: 'Viel klassisch laufen',
              subtitle:
                  'An Schneetagen öfter Klassisch statt Skating, z. B. vor '
                  'einem klassischen Rennen.',
              value: s.classicPreferred(id),
              onChanged: (v) {
                s.setClassicPreferred(id, v);
                _replan();
              },
            ),
            if (cycle)
              XcSwitchRow(
                title: 'Zyklusangepasst planen',
                subtitle:
                    'Harte Einheiten bevorzugt in der ersten Zyklushälfte; '
                    'Befinden geht immer vor.',
                value: s.cycleAdapt(id),
                onChanged: (v) {
                  s.setCycleAdapt(id, v);
                  _replan();
                },
              ),
          ],
        ),
        Text(
          'Umfang und Zeiten liegen nur auf diesem Gerät.',
          style: XcType.small(c),
        ),
      ],
    );
  }

  /// Auf halbe Stunden gerundet, mindestens eine Stunde.
  static int _step(int minutes, int delta) {
    final next = ((minutes + delta) / 30).round() * 30;
    return next < 60 ? 60 : next;
  }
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
      'Deine eingetragene Zeit je Tag reicht nur für $planned. Mit mehr '
          'Zeit plant der Coach mehr.',
    VolumeLimit.taper => 'Taper vor dem Rennen: $planned, Intensität bleibt.',
    VolumeLimit.none => 'Deine eingetragene Zeit ist der Rahmen: $planned.',
  };
}

/// Eine Stufe der Herleitung.
class _Step extends StatelessWidget {
  const _Step({
    required this.label,
    required this.value,
    this.note,
    this.binding = false,
  });

  final String label, value;
  final String? note;
  final bool binding;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, 12, Gap.m, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Gap.s,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      label,
                      style: XcType.body(
                        c,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (binding) XcPill('greift', color: c.warn),
                  ],
                ),
                if (note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(note!, style: XcType.small(c)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: Gap.m),
          Text(value, style: XcType.number(c).copyWith(fontSize: 17)),
        ],
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.thisWeek});
  final WeekVolumeExplanation thisWeek;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return ColoredBox(
      color: c.surfaceMuted,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, 14, Gap.m, 14),
        child: Row(
          children: [
            Icon(Icons.east, size: 18, color: c.accent),
            const SizedBox(width: Gap.s),
            Expanded(
              child: Text(
                'Im Plan diese Woche',
                style: XcType.body(c).copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Text(
              hoursText(thisWeek.plannedMinutes),
              style: XcType.figure(c, size: 22, color: c.accent),
            ),
          ],
        ),
      ),
    );
  }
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
              subtitle: 'An diesem Tag plant der Coach nie Training.',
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
                'Die Ercolina gilt für jeden Trainingstag: Einstellungen › '
                'Trainingsgeräte. Rollski wählst du hier je Tag mit Technik; '
                'ohne Wahl nimmt der Coach beide, wenn Rollski in den '
                'Trainingsgeräten an ist. Rad draußen heißt im Plan «Rad», '
                'Rad-Rolle «Rolle».',
                style: XcType.small(c),
              ),
              const SizedBox(height: Gap.xs),
              Text(
                'Langlauf heißt: du kommst an diesem Tag auf die Loipe. '
                'Schnee braucht mindestens 90 min, damit sich die Anfahrt '
                'lohnt (Trainingspraxis).',
                style: XcType.small(c),
              ),
              const SizedBox(height: Gap.m),
              XcSwitchRow(
                key: const ValueKey('day-long'),
                title: 'Langer Tag',
                subtitle:
                    'Hier darf die lange Einheit der Woche liegen, z. B. am '
                    'Wochenende auf Schnee.',
                value: long,
                onChanged: (v) => setState(() => long = v),
              ),
              const SizedBox(height: Gap.l),
              Text('ZWEITE EINHEIT', style: XcType.label(c)),
              const SizedBox(height: Gap.xs),
              Text(
                'Zusätzlich zur Haupteinheit, zum Beispiel ein Nüchternlauf '
                'in der Früh oder 30 min in der Mittagspause. Der Coach plant '
                'sie immer locker und rechnet sie in Wochenumfang und '
                'Erholung ein.',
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
                        'Vor dem Frühstück, nur locker. Vor einem harten Tag '
                        'plant der Coach sie mit Frühstück.',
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
