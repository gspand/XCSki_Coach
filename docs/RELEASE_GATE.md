# Release-Gate (XC-GATE-1)

Jan, 30.11.2026: «sowas darf nicht passieren, wir bauen den besten
Langlauftrainer der Welt!» Die Ercolina war als erledigt gemeldet, kam aber auf
seinem Gerät nicht. Die Prüfung lief mit Einstellungen, die er nicht hat. Seit
XC-GATE-1 prüft ein Gate jede Zusage am **sichtbaren** Plan, also an dem, was
Heute und Plan zeigen. Geprüft wird jede Einstellungslage, die eine
Installation haben kann. Bricht eine Zusage, scheitert der Build.

## Aufruf

```sh
tool/release_gate.sh   # läuft auch in tool/package_mobile.sh vor dem Build
```

1. `test/gate/release_gate_test.dart` prüft zehn synthetische Lagen mit Jans
   Historie (Ski, Laufen, Ercolina):
   - frische Installation ohne Verfügbarkeit;
   - Onboarding-Vorgabe mit und ohne Geräte;
   - nur Ski eingetragen;
   - Jans Woche mit «Coach entscheidet»;
   - Jans Woche mit 10 h oder 12 h eigenem Umfang, ohne Steigerungsgrenze;
   - Mittagsfenster;
   - Jans Einstellungen, danach frisch installiert.

   Dazu prüft es die Einstellungsseite (Diagnostik, Trainingswoche,
   Trainingsgeräte, Regeln).
2. `test/gate/real_gate_test.dart` prüft die echte Historie.
   - Grundlage ist eine Kopie der Coach-Datenbank des Macs. Jedes Profil wird
     einmal mit den eigenen Einstellungen geprüft und einmal wie frisch
     installiert (Historie da, keine Einstellungen).
   - Ohne lesbare Datenbank scheitert das Gate.
   - `XC_GATE_SKIP_REAL=1` überspringt diesen Teil ausdrücklich und meldet das.
   - Die Kopie wird gelöscht. Der Bericht (`build/release_gate.md`) enthält nur
     Wochen, Tage, Minuten und Zusagen.

## Die Zusagen (`test/gate/promises.dart`)

| Zusage | Prüfung am Plan |
|---|---|
| Bauregeln | keine Planerfehler in irgendeiner Woche des Saisonbogens (XC-WOCHE-12) |
| Ruhetage | nie drei Ruhetage am Stück, auch über den Wochenwechsel. Ausnahme: Die Verfügbarkeit erzwingt sie, und die Woche nennt den Hebel. |
| Eigener Umfang | Die Vorgabe ist der eigene Umfang (außer Taper und eingeschalteter Entlastungswoche). Der Plan legt ihn, außer die Verfügbarkeit begrenzt, und die Woche sagt es. |
| Ercolina | Wer eine hat (Einstellung oder Historie), bekommt in jeder normalen Woche eine Einheit. Ausnahmen: Taper und weniger als drei Trainingstage. |
| Rad heißt, was es ist | An Tagen ohne Rad draußen heißt eine Rad-Einheit «Rolle …», an Tagen mit Rad draußen «Rad …» (XC-ROLLE-1). |
| Rollski bleibt Rollski | Ein Rollski-Platz wird Rollski; ein Tag mit einer Rollski-Technik bekommt nur diese (XC-ROLLE-2). |
| Eine Ercolina pro Tag | Nie zwei Ercolina-Einheiten an einem Tag (XC-ERCOLINA-4). |
| Folge | Zusage «sequence»: keine Ercolina an zwei Tagen hintereinander, außer der Tag hat keine andere Sportart (Schnee unter 90 min zählt nicht). Die Ercolina-Zusage zählt höchstens so viele Einheiten, wie nicht benachbarte lockere oder lange Tage erlauben. Ruhetage, die eine Schutzregel setzt (gestern dieselbe Sportart, Laufgrenze), formt die Verfügbarkeit, und die Woche nennt den Hebel (XC-FOLGE-1). |
| Harte Einheit spezifisch | Eine harte Einheit zu Fuß ist Skigang oder Sprunggang bergauf, kein flacher Lauf, außer der Athlet hat den Tag selbst gesetzt (XC-SPEZ-1). Der Bericht nennt je Woche den Anteil skispezifischer Minuten (Schnee, Rollski, Ercolina, Imitation). |
| Renntechnik | Harte Ski-Tage der letzten acht Wochen und jedes Renntempo laufen in der Renntechnik des Ziels, wo der Tag sie erlaubt; die lange Einheit der Generalprobe-Woche ist die Generalprobe, und es gibt höchstens eine (XC-RENNTECHNIK-1, XC-GENERALPROBE-1). Lagen «Januar, klassisches Rennen / Skating-Rennen / Rollski und Ski» prüfen dazu: Generalprobe So 10.01., VO₂max als 30/15 (XC-SCHAERFE-1). «Ohne Uhr trainiert» macht aus einer Lücke von fünf Wochen wieder eine Woche mit harten Reizen (XC-OHNEUHR-1). |
| Woche = Tage | Die Wochenzeile und die Tage sagen dasselbe: keine lange Einheit über der Obergrenze der Woche (XC-TAPER-2), weniger harte Einheiten als vorgesehen nur mit genanntem Grund (Abstand, Zeit, Häufigkeit …). Die Januar-Lagen laufen zusätzlich mit 13 h eigenem Umfang und ausgeschalteter Steigerungsgrenze. |
| Kontrolltest | Höchstens alle 14 Tage, auf einem lockeren Platz nach einem Tag ohne harte oder lange Einheit, auf dem eingestellten Gerät (XC-KONTROLLE-1). Die Lage «Kontrolltest in Jans Woche» prüft: keiner in der Woche nach dem fälligen Stufentest, nach einem Eintrag frühestens 14 Tage später, ausgeschaltet keiner. Der Bericht nennt je Woche die geplante Verteilung (XC-ZONEN-1). |
| Intensitätsmodell | XC-MODELL-1/2: Ausdauerprofil mit 5 Tagen → pyramidal, vier Stufen bis zum Rennen, unter LT1 nie unter 75 %, zwei Qualitätseinheiten; 3 Tage → «nach Einheiten», höchstens eine harte Einheit pro Woche; polarisiert gewählt → Kosten genannt, zwei Intervalltage; eigene Verteilung jenseits der Leitplanken wird begrenzt, der Taper bleibt. Alle Zusagen halten in jeder Lage. Widget: Wahl und Schalter speichern. |
| Lauftoleranz | XC-LAUFHART-1: mit rund einem Lauf pro Woche keine harte Einheit zu Fuß; mit Schalter aus nie; Zusagen halten auch mit mehr Laufen. Paket-Test: Regel je Woche und Schalter. |
| Sprints und lange Einheit | XC-SPRINT-1/XC-TEMPO-2, Lagen Dezember und Januar: Sprints genau einmal pro Woche, nie hart, nie zu Fuß oder auf der Ercolina; im Dezember nur Tempoblöcke, im Januar der harte Schluss in der letzten langen Einheit. Alle Zusagen halten. |
| Verteilung erreicht | Zusage «zones» in jeder Lage: Eine normale, ganz sichtbare Woche (keine Entlastung, kein Taper, keine Generalprobe, kein Rennen, keine harte Einheit mit genanntem Grund ausgefallen) erreicht den Richtwert des Modells, Mitte −3 bis +5 Punkte, oben −2 bis +3 (die Untergrenze oben nur in Wochen mit VO₂max-Tag). Zusage «weekMatchesDays»: nie mehr harte Einheiten als vorgesehen; Renntag und feste Tage zählen nicht mit. |
| Ein Plan | Zusage «onePlan»: Die Tage des 14-Tage-Plans und die Wochen des Saisonbogens danach sind eine Folge aus einem Planer; harte Tage liegen auch über die Grenze mindestens drei Tage auseinander. |
| Freigabe nach Erholung | Zusage «hrvRelease»: Der eigene längere Abstand zwischen harten Tagen (XC-REAKTION-1) gilt im Plan; kürzer (zwei lockere Tage) nur heute, wenn HRV, Ruhepuls und Schlaf der letzten Nacht im Normalbereich liegen, und der Tag beginnt mit «Heute freigegeben:» (XC-ERHOLUNG-3). |
| Ercolina wechselt | Lockere Ercolina-Einheiten haben in einer Kalenderwoche nie denselben Inhalt (XC-ERCOLINA-5). |
| Lange Einheit | jede Woche ab 4 h Vorgabe und drei Trainingstagen (außer Taper) |
| Harte Einheiten | Aufbauwochen haben zwei. Weniger nur mit einem Grund des Planers: Abstand, Häufigkeit, Zeit, Budget oder Sportarten. |
| Schwelle | Ein Block mit Schwerpunkt Schwelle hat Schwelleneinheiten. |
| Doppeltage | Tragen die Hauptzeiten den Umfang nicht und ist ein zweites Fenster eingetragen, gibt es Zweiteinheiten. |
| Beschreibung | Jede Einheit hat Ziel, Aufwärmen, Hauptteil und Ausklang. |
| Skispezifisch | keine Woche nur aus kurzen Läufen |
| Tag wie geplant | Der Tag zeigt Dauer und Art, die der Wochenplan ihm gibt (höchstens 15 min weniger, hart bleibt hart). Ausnahmen: Erholungswerte, Dosis der Sportart, Testprotokoll. |

## Was das Gate beim ersten Lauf fand und was behoben ist

- **Ercolina-Tage, die das Gerät nicht kann.** Die Ercolina spielt feste
  Programme von der SD-Karte ab: Technik 20 und 25 min, E4 55 min, E6 75 min.
  - Ein 45-min-Ercolina-Tag wurde zur 25-min-Technikeinheit, oder die Woche
    verlor die Ercolina ganz.
  - Behoben durch XC-ERCOLINA-2: Ein lockerer Ercolina-Tag hat die Länge
    eines Programms.
- **Dritter Ercolina-Tag als Technik.** Lockere Doppelstock-Grundlage zählte
  als «dieselbe Einheitsart» (höchstens zweimal in sieben Tagen). Sie zählt
  jetzt wie Grundlage.
- **Ohne gespeicherte Woche** plante der Coach sieben Ercolina-Stunden ohne
  lange Einheit. Die Trainingswoche zeigte dabei Ski mit 60 und 120 min. Jetzt
  plant er die Woche, die die Seite zeigt.
- **Onboarding-Vorgabe nur Ski.** Ski plant der Coach erst ab 90 min, also
  blieben die 60-min-Wochentage leer: Der Planer gab ihnen Minuten, der Tag
  zeigte Ruhetag.
  - Laufen ist jetzt Teil der Vorgabe.
  - Tage, die keine Sportart füllen kann, sind für den Planer keine
    Trainingstage.
  - Der Hebel der Woche sagt, was fehlt: Laufen oder ein Gerät eintragen.
- **Harte Tage kürzer als geplant.** Ein 75-min-Schwellentag zeigte die
  50-min-Bibliothekseinheit. Die Einheit füllt jetzt den Tag im lockeren Teil,
  innerhalb der Dosis der Sportart. Die Intervalle bleiben gleich.

## Befund mit Jans echter Historie (XC-GATE-2, 30.11.2026)

Der erste Lauf gegen die Datenbank des Macs ließ Build 65 scheitern.

- **Frisch installiert: sieben Wochen ohne Ercolina.** Zwei Ursachen.
  - Die Ercolina-Dosis aus der Historie lag unter einer lockeren Einheit.
    Die 60-min-Wochentage ließen sich nicht in Hauptteil und kurzes
    Ercolina-Programm teilen, und die langen Tage hatten keinen Platz für den
    Rest. Jetzt prüft ein letzter Schritt jede normale Woche (kein Taper, ab
    vier Trainingstagen): Fehlt die Ercolina, trägt der lockere Tag, der am
    wenigsten Minuten verliert, ein Programm. Das geht als kurze
    Zweiteinheit nach einer vollen Einheit (Schnee 90 min) oder als die
    Einheit des Tages. Die Minuten gehen an Tage mit Platz.
  - Der 14-Tage-Plan schnitt seine letzte Woche ab. Der Planer sah drei
    statt fünf Trainingstage, und die Ercolina-Regel griff erst ab vier.
    Jetzt plant er immer ganze Kalenderwochen bis zum Sonntag.
- **Eigene Einstellungen: kein Ercolina im Plan, das Gate bestand.** Die
  Ercolina ist bei Jan offenbar in den Einstellungen ausgeschaltet. Das Gate
  prüft die Zusage nur, wenn das Gerät da ist. Der Bericht nennt jetzt für
  jedes Gerät die Quelle (eigene Einstellung oder Historie) und die
  Einheiten der letzten 180 Tage. Ist ein Gerät ausgeschaltet, das die
  Historie nutzt, steht ein Hinweis oben im Bericht. Der Plan folgt der
  Einstellung, denn der Athlet entscheidet.
- **Zwei sehr lange Tage hintereinander** (beide über 2:30 h) waren nur ein
  Hinweis, wenn die Verfügbarkeit sie erzwang. Jan lehnt sie ab, also sind
  sie jetzt ein Gate-Fehler. Der Planer kürzt den Tag neben dem langen auf
  2:15 h: zuerst die Zweiteinheit, dann die Haupteinheit. Die Minuten gehen
  an Tage mit Platz.
- Drei neue synthetische Lagen bilden das nach: viele kurze
  Ercolina-Einheiten, frisch installiert, mit Onboarding-Woche und mit 13 h
  eigenem Umfang. Eine vierte Lage hat ein Zweitfenster an jedem Tag.

### Zweiter Lauf (PR #54)

- **Eigene Einstellungen: drei Wochen ohne Ercolina.** Die Ercolina war nicht
  ausgeschaltet; die Vermutung aus PR #53 war falsch. Der Planer hatte die
  Ercolina als kurzes Programm nach der Samstagseinheit gesetzt. Der neue
  Schritt «keine zwei sehr langen Tage» kürzte den Samstag neben der langen
  Einheit am Sonntag und strich dabei zuerst diese Zweiteinheit. Jetzt läuft
  die Kürzung zuerst und behält eine Ercolina-Zweiteinheit. Danach sichert
  der Ercolina-Schritt die Woche.
- Jans gespeicherte Woche vom Mac ist jetzt eine eigene Gate-Lage: Ercolina,
  Rad und Laufen an jedem Tag, Ski Sa/So, Do frei, 13 h, Steigerung aus,
  Klassisch bevorzugt.
- **Der Bericht zeigt pro Tag**, welche Sportarten erlaubt sind, eine Wahl
  oder Ausnahme, Regeln, die Ercolina ausschließen, und die Zweiteinheit mit
  Sportart und Titel. Ein Ercolina-Fehler nennt die Tage, an denen sie
  möglich gewesen wäre.
- **Ohne Zweitfenster** heißt eine solche Einheit «Zweiteinheit direkt
  danach» statt «mittags»: Sie folgt der Haupteinheit.
- **Freitag mit Ski**, obwohl die Woche dort keinen Ski nennt: Das ist
  XC-SKI-AUTO. Ab 120 min Zeit und mit Skieinheiten in den letzten 14 Tagen
  erlaubt der Coach Ski, weil Schnee liegt.
- Die Wochenprüfung zählt eine Zweiteinheit mit, wenn sie Platz für mehr
  Umfang sucht. Sonst hätte sie die Kürzung neben dem langen Tag als
  vermeidbar gemeldet.

## Was das Gate nicht automatisch prüfen kann

- **Das iPhone selbst.** Das Gate liest die Datenbank des Macs. Was auf dem
  iPhone gespeichert ist (Einstellungen, ein anderer Garmin-Stand), sieht es
  nicht. Die Lage «frisch installiert» deckt den häufigsten Unterschied ab.
- **Den Morgen.** Erholungswerte (HRV, Ruhepuls, Schlaf) ändern einen Tag erst
  am Tag selbst. Das Gate prüft den Plan, wie er heute aussieht.
- **Schnee.** Der Plan nimmt Schnee aus den Skieinheiten der letzten 14 Tage
  an. Ob morgen wirklich Schnee liegt, weiß das Gate nicht.
- **Wirkung.** Das Gate prüft Regeln und Zusagen, nicht ob das Training
  physiologisch wirkt. Das prüft der Replay gegen die echte Historie
  (docs/VALIDIERUNG.md).
- **Lesbarkeit.** Das Gate prüft, dass Einträge da sind. Wie gut sie lesbar
  sind, prüfen die Layout-Tests (test/layout) nur für Überlauf und Größe.

### Mehr Ercolina (XC-ERCOLINA-3)

- **Zusage nach Häufigkeit.** Das Gate erwartet so viele Ercolina-Einheiten
  pro Woche, wie der Athlet trainiert: Blöcke der letzten 28 Tage / 4, eine
  oder zwei (Entlastungswoche: eine). Der Fehler nennt «X von N
  Ercolina-Einheiten» und die Tage, an denen sie möglich gewesen wäre.
- **Neue Lage «Jans echte Woche, Ercolina fast täglich».** Jans Woche vom
  Mac mit fast täglichen kurzen Ercolina-Einheiten: zwei Ercolina pro Woche,
  davon eine als lockerer Doppelstock direkt nach der Haupteinheit.
- **Raumprüfung.** Ein Programm direkt nach der Haupteinheit teilt sich das
  Zeitfenster des Tags. «Unter eigenem Umfang» zählt diesen Tag nicht mehr
  als Tag mit Platz.

### Build 66 mit echten Daten (XC-ERCOLINA-3b)

- **Ercolina über der Dosis.** Jans Dosis ist 35 min, sein Mittwoch (45 min)
  bekam trotzdem jede Woche 45 min lockeren Doppelstock. Der Planer hielt
  einen Ercolina-Tag, wenn ein Programm ihn bis auf 10 min füllte, und ließ
  ihn dann 45 min lang. Jetzt nimmt ein Ercolina-Tag über der Dosis die
  Länge dieses Programms an (35 min). Das Gate prüft jeden Tag des Plans:
  keine Ercolina-Einheit über der Dosis. Neue Lage «Jans echte Woche,
  Ercolina-Dosis 35».
- **Taper zu kurz.** Die Taperwoche am 18.1. plante 345 von 445 min. Die
  lockeren Taper-Einheiten waren auf ein Siebtel der Woche gedeckelt, und
  die kurzen Wochentage ließen den Rest liegen. Jetzt steigt die Decke in
  Viertelstunden (bis 120 min), bis die Tage die Vorgabe tragen, verteilt
  gleichmäßig. Die normalen Tage einer Taperwoche tragen die übliche Woche
  der letzten vier Wochen, höchstens das Budget, nicht ein Soll, das die
  Verfügbarkeit nie erreicht.

### Neues iPhone (XC-GATE-3, Build 67)

Jan auf dem neuen iPhone: «immer noch keine Ercolina-Einheiten, Radfahren
max 1,5 h wird nicht genommen». Jedes Gerät hat seine eigene Datenbank; das
Telefon hat keine Historie und nur, was dort eingestellt ist. Sechs neue
Lagen «neues iPhone» bilden das nach: Onboarding mit und ohne Ercolina,
Ercolina-Schalter an (mit und ohne Wochenzeiten), Jans Woche, Jans Woche mit
der Regel «Radfahren höchstens 1,5 h» und mit «Rolle höchstens 1,5 h».

- **Rad-Regel gestreckt.** Die Regel kürzte die Einheit der Bibliothek;
  danach streckte der Planer sie auf den Anteil des Tags (120 min). Jetzt
  ist jede «höchstens»-Regel ohne Intensitätsbezug eine Obergrenze der
  Sportart an ihren Tagen. Die Rollen-Regel gilt weiter nur an Tagen ohne
  Rad draußen.
- **Ercolina ohne Historie 105 min.** Mit eigenem Umfang und ausgeschalteter
  Steigerungsgrenze folgte die Dosis dem Tagesanteil; ein Rad-Tag wurde zum
  E7-Programm mit 105 min. Die Ercolina-Dosis gilt jetzt immer (Einstieg
  30 min, dann die Stufen von XC-ERCOLINA-3).
- **Tag über seinem Zeitfenster.** Freitag 120 min: 120 min Rad plus 30 min
  Ercolina direkt danach. Das Auffüllen der Woche sah das Programm danach
  nicht. Jetzt teilt es sich das Fenster.
- Das Gate prüft neu an jedem Plantag: das Zeitfenster und die eigene
  «höchstens»-Regel fürs Rad.
- Der alte Schlüssel `xc.limit.<id>.cyclingMinutes` (Rad 90 min auf dem Mac)
  wird von der App nicht mehr geschrieben. Auf einem neuen Gerät gilt die
  Grenze nur als eigene Regel; die Rollen-Vorgabe 90 min gilt an Tagen ohne
  Rad draußen.

### Rolle und Ercolina ohne Historie (XC-ROLLE-1, Build 68)

Jan: «jetzt ist immer Rad im Trainingsplan, aber das ist ja eigentlich Rad
Rolle! Das muss ich auch noch auswählen können, und immer noch keine
Ercolina.»

- **Ercolina ohne Historie fehlte.** Ein Telefon ohne Historie plant
  Einstiegswochen mit drei Trainingstagen. Die Ercolina kam erst ab vier
  Tagen, also nie, auch mit eingeschaltetem Schalter. Jetzt ab drei Tagen,
  wenn sie höchstens eine Viertelstunde der Woche kostet. Die alte Lage
  «Schalter an» lief mit festem Datum am Sonntag und sah das nicht; der neue
  Widget-Test läuft mit dem echten Datum.
- **Gerätefrage.** Das Onboarding fragt die Geräte (Ercolina, Rollski,
  Rad-Rolle) getrennt von den Sportarten. Der Plan zeigt einen Hinweis, wenn
  weder Einstellung, Historie noch Trainingswoche ein Gerät kennen; er führt
  zu den Trainingsgeräten.
- **Rad oder Rolle.** Trainingswoche › Rad: Kein Rad, Rolle oder Draußen.
  Der Plan nennt die Einheit «Rolle …», wo kein Rad draußen geht.
- Gate: die Prüfung «Rad heißt, was es ist», die Lagen «Jans Woche, Rad:
  Rolle» und «Onboarding, Rad: Rolle, Ercolina an», und der Weg Hinweis →
  Schalter → Plan. Jede schlägt ohne ihren Fix fehl.
- **Karina (Mac-Gate, Build 69):** Drei Trainingstage, Ercolina oft genutzt
  (zwei pro Woche nach Häufigkeit). Das Gate verlangte zwei Ercolina in
  Wochen mit drei Tagen. Neu verlangen Planer und Gate dort eine
  (`WeekComposer.ercolinaWantedOf`). Lage «drei Trainingstage, Ercolina oft».

### Ercolina als Trainingsform, Rolle und Rollski je Tag (XC-ERCOLINA-4, XC-ROLLE-2)

Jan: «auf meinem alten Handy ist das jetzt jeden Montag 1 h Rad + 30 min
locker Ercolina … wir haben ja die ganzen Einheiten für die Ercolina!»

- **Altes Handy vs. Mac.** Die 206 Ercolina-Aufzeichnungen liegen nur in der
  Mac-Datenbank (Import vom Gerät). Das Telefon sieht nur Garmin, also
  weniger Blöcke, kürzere Dosis und eine Ercolina pro Woche. Mit der
  Sicherung (XC-SICHERUNG-1) vom Mac aufs iPhone plant das Telefon wie der
  Mac. Ohne Historie gelten jetzt zwei pro Woche statt einer.
- **Dosis.** Bis zum längsten Block (47 → 50 min), eigene Dauer wählbar,
  Intervalle zählen nur die Arbeit.
- **Harte Ercolina.** Ohne Schnee trägt die Ercolina die zweite harte
  Einheit (z. B. E10 VO2max 5 × 5).
- **Rollski-Fehler.** Ein Tag mit Ercolina galt als «drinnen»; Rollski war
  dort nie möglich, der Rollski-Platz wurde Rad. Die neue Prüfung «Rollski
  bleibt Rollski» schlägt ohne den Fix fehl.
- Lagen: «Jans echte Woche, Ercolina fast täglich, einmal 47 min», «eigene
  Ercolina-Dauer 60 min», «ohne Schnee, …», «Jans Woche, Rolle Mo–Fr, Rad
  draußen Sa/So», «Jans Woche, Rollski klassisch Di/Do, Skating Sa».

### Mac-Gate Build 70 (XC-WOCHE-14, XC-ERCOLINA-5, XC-ROLLE-3)

- **Jan frisch installiert:** Entlastungswoche ab 21.12. mit Ruhetag, Ruhetag,
  Ercolina 50, Ruhetag, Ruhetag (215 von 252 min). Ohne Rad und mit
  erschöpfter Laufgrenze blieb unter der Woche nichts. Neu bekommt einer der
  beiden Ruhetage eine kurze lockere Einheit, wenn die Woche Zeit hat.
  Nachgestellt im Raster `packages/xc_coach/test/planning/rest_pairs_test.dart`
  (schlägt ohne den Fix fehl).
- **Ercolina immer «locker»:** Inhalt wechselt jetzt; die Prüfung «Ercolina
  wechselt» schlägt ohne den Wechsel in sechs Lagen fehl.
- **«Rad GA» im Dezember:** Rolle und Rad draußen erlaubt heißt im Winter
  Rolle (Unit-Test in `test/training_equipment_test.dart`).

