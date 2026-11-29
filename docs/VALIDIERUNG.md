# Validierung mit echten Daten (Konzept 5.3)

Stand 29.11.2026, main 98d2588 (Build 50), Jans Archiv auf seinem Mac. Ausgewertet sind nur Kennzahlen; Rohdaten haben den Mac nicht verlassen. Karinas Daten fehlen noch.

## Ergebnis in einem Satz

Der Coach rechnet mit Jans echter Historie ohne Fehler. Er plant 1,7 bis 2,1 harte Tage pro Woche und glättet den Umfang. 2:15:00 am Steiralauf ist auch mit vollem Training unwahrscheinlich; mit 10 h ab sofort liegt die Prognose bei rund 2:21 (Nachtrag unten).

## Läufe

| Test | Ergebnis |
|---|---|
| `test/audit/real_replay_test.dart` | PASS (2:51 min) |
| `real_week_diagnosis_test.dart` | PASS |
| `real_goal_diagnosis_test.dart` | PASS |
| `real_intensity_diagnosis_test.dart` | PASS |

Datengrundlage: 1498 coachfähige Einheiten (17.01.2019 bis 29.11.2026), 667 Nächte mit HRV.

## Replay: was der Coach an jedem Tag geplant hätte

| | Fenster A, 04.01.2021 bis 27.03.2022 (64 Wochen) | Fenster B, 05.09.2022 bis 22.11.2026 (220 Wochen) |
|---|---|---|
| Umfang echt, Ø min/Woche (Spanne) | 391 (0 bis 1826) | 268 (0 bis 1492) |
| Umfang Coach, Ø min/Woche | 286 | 318 |
| Echte Wochen über 1,3 × Vierwochenschnitt | 20 von 60 | 55 von 216 |
| Echte Wochen unter 0,8 × Vierwochenschnitt | 20 von 60 | 97 von 216 |
| Längste echte Serie von Trainingstagen | 18 | 11 |
| Harte Tage/Woche, echt (Zonen aus dem HF-Histogramm) | 0,48 | 0,22 |
| Harte Tage/Woche, Coach | 2,14 | 1,70 |
| Harte Tage: beide / nur Coach / nur echt | 6 / 131 / 25 | 19 / 356 / 30 |

**Umfang [PROVEN für das Archiv].** Jans echter Umfang schwankt stark: In einem Drittel der Wochen von Fenster A lag er über der Steigerungsgrenze von 1,3 × (Gabbett 2016). Der Coach plant gleichmäßiger und steigert nur vom echten Schnitt aus.

**Harte Tage.** Der Replay zählte in beiden Fenstern 0 echte harte Tage. Das ist ein Messfehler des Replays, kein Befund über Jan. Er zählte nur Herzfrequenzzonen, die die Uhr selbst liefert, und die fehlen im Garmin- und Strava-Archiv fast immer. Die Intensitätsdiagnose findet aus dem Herzfrequenz-Histogramm der Streams pro Jahr und Sportart mehrere Einheiten mit mindestens 10 min Zone 4 und 5 (etwa 2021 Laufen 13, 2022 Rad 12, 2025 Rad 16). Der Coach selbst nutzt dieses Histogramm schon (LoadCalculator). Der Replay rechnet jetzt genauso (Lauf auf Build 52, PASS): echt 0,48 bzw. 0,22 harte Tage pro Woche, also einer alle zwei bis fünf Wochen. Das bestätigt den Befund, dass Jan Schwellenarbeit fehlt (Konzept 2).

**Tagesform [LIKELY].** Nach lockeren Tagen mit Morgenstatus «belastet» liegt die HRV am Folgemorgen im Schnitt bei z = −0,31 (n = 66), nach zwei Tagen bei −0,19. Bei Status «normal» liegt sie bei 0,01 (n = 477), nach zwei Tagen bei 0,00. Der Status trennt also echte Belastung von normalen Tagen, und die Regel «bei belastetem Morgen locker statt hart» (Plews et al. 2013; Javaloyes et al. 2019) ist durch Jans eigene Daten gestützt. Der Befund ist eine Korrelation, kein Wirkungsnachweis. Für Fenster A gibt es keine HRV-Nächte.

## Ziel und Prognose

Ziel: Steiralauf am 30.01.2027, 50 km, Zielzeit 2:15:00. HFmax 196 (geschätzt), Ruhe-HF 42. Stufentests gibt es für Rad (08/2026) und Lauf (02/2022), auf Ski noch keinen.

- Ski-Einheiten der letzten 18 Monate: 265, davon 1 rennähnlich. Nicht rennähnlich waren 206 ohne Schnee, 39 unter 15 km, 9 mit Ø-HF unter 85 % und 10 mit mehr als 10 % Pausen.
- Leistungsschätzung heute: 2:37:57. Prognose für den Renntag: 2:33:36 (2:23:43 bis 2:44:10).
- Geplant sind 12,8 h pro Woche. Echt waren es in den letzten 12 Wochen 2,5 h Bewegungszeit. Wahrscheinlichkeit für die Zielzeit: 0,01 (n = 1).

Die Zielzeit ist damit derzeit außer Reichweite. Die App sagt das in der Prognose und plant trotzdem vom Ist aus. Sie hebt den Umfang nicht über die Steigerungsgrenze: Budget 600 min, Obergrenze 357 min bei einem chronischen Schnitt von 275 min pro Woche.

**Soll [PROVEN im Code, mit Jans Daten].** Die Diagnosen melden „Soll: null“. Das ist kein fehlendes Soll. Das Rennzeitmodell (Tanda 2011, Banister-Anpassung mit τ ≈ 6 Wochen) findet keinen Umfang bis 20 h pro Woche, mit dem die mittlere Prognose in den neun Wochen bis zum Rennen 2:15:00 trifft. Weil jede zusätzliche Stunde die Prognose trotzdem senkt, plant der Coach dann das volle eigene Budget (600 min) als Ziel der Woche. Der sichere Weg dorthin läuft über die Steigerungsgrenze, diese Woche also 357 min. Ein höheres Soll würde am Plan nichts ändern, weil die Steigerungsgrenze vorher greift. Neu sagt der Plan das, wenn das Budget die Woche bestimmt: „dein Wochenbudget, weil die Zielzeit derzeit außer Reichweite ist“.

**Nachtrag: Prognose und Plan rechnen jetzt gleich.** Die Prognose stieg bisher fest um 10 % pro Woche, unabhängig von Budget und Steigerungsgrenze. Bei Jans 2,5 h Ist kam sie so bis zum Renntag auf unter 6 h wirksamen Umfang, egal wie viel er trainieren wollte. Jetzt rechnet sie mit dem Budget und der Einstellung zur Steigerungsgrenze. Mit dem Modell und der Form von heute (2:37:57):

| Plan ab 30.11. | Prognose Renntag | Spanne (80 %) | P(≤ 2:22) |
|---|---|---|---|
| 10 h, Steigerungsgrenze an (+30 %/Woche) | 2:24 | 2:12 bis 2:37 | 0,39 |
| 10 h sofort, Steigerungsgrenze aus | 2:21 | 2:08 bis 2:35 | 0,52 |
| bisher (fest +10 %/Woche) | 2:33 | 2:23 bis 2:44 | 0,06 |

Die Spanne bleibt breit, weil die Form auf einer einzigen rennähnlichen Einheit beruht (n = 1). Der Sprung von 2,5 h auf 10 h ist das Vierfache: Das Verletzungs- und Infektrisiko steigt bei so schnellen Umfangssprüngen (Gabbett 2016). Jans Archiv zeigt allerdings Wochen bis 30 h; die Belastbarkeit eines erfahrenen Athleten ist höher als die eines Einsteigers.

## Kommende Woche

Der 14-Tage-Plan enthält am 04.12. einen Ski-Feldstufentest, weil es keinen Ski-Test gibt, und am 11.12. Renntempo. Das ist sieben Wochen vor dem Rennen und liegt damit im Fenster von acht Wochen (XC-KAT-1).

## Behoben durch diese Prüfung

1. **Replay zählt harte Tage aus dem Histogramm.** Wie beim Coach werden die Zonen aus dem Herzfrequenz-Histogramm gegen die individuelle HFmax berechnet, wenn die Uhr keine Zonen liefert.
2. **Sensorausreißer.** Die Diagnose meldete 254 bpm als höchste Herzfrequenz. Werte über 220 bpm zählen jetzt in keiner Zone und erscheinen nicht mehr als «höchste aufgezeichnete Herzfrequenz». HFmax über 220 ist bei Erwachsenen nicht beschrieben (Tanaka et al. 2001). Die HFmax-Schätzung selbst war davon nicht betroffen.

## Offen

- Karinas Daten.
- Ein Ski-Stufentest, sobald Schnee liegt. Er ersetzt die geschätzte HFmax und die Ski-Zonen durch gemessene Werte.

## Literatur

- Gabbett TJ (2016). The training–injury prevention paradox. Br J Sports Med 50:273–280.
- Javaloyes A et al. (2019). Training prescription guided by heart-rate variability in cycling. Int J Sports Physiol Perform 14:23–32.
- Plews DJ et al. (2013). Training adaptation and heart rate variability in elite endurance athletes. Sports Med 43:773–781.
- Tanaka H, Monahan KD, Seals DR (2001). Age-predicted maximal heart rate revisited. J Am Coll Cardiol 37:153–156.
