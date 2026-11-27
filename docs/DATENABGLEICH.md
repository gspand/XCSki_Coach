# Datenabgleich Quelle → Anzeige

Stand 27.11.2026, geprüft an einer Kopie des Live-Archivs. In der App zeigt **Heute › Datenstatus** dieselbe Rechnung für 7 Tage, 30 Tage, ein Jahr oder seit 2019 (`lib/data_status.dart`).

Spalten: **Quelle** = beim Anbieter oder Gerät vorhanden · **gespeichert** = Datensatz in `normalized_session_record` · **freigegeben** = für Coach und Analyse zugelassen (`xc_normalized_session`) · **angezeigt** = im Trainingsbuch nach Zusammenführen doppelter Aufzeichnungen.

## Training seit 2019

| Profil | Quelle | Gespeichert | Freigegeben | Angezeigt | Stunden | Zeitraum |
|---|---|---|---|---|---|---|
| Jan | Strava-Archiv | 1.355 | 1.355 (private Freigabe seit 0.10.0) | 1.355 | 2.285,2 | 19.01.2019 – 04.10.2026 |
| Jan | Ercolina (GIULIA) | 206 | 206 | 206 | 10,0 | 15.09. – 23.11.2026 |
| Jan | Garmin | 4 | 4 | 4 | 3,6 | 22.11. – 26.11.2026 |
| Karina | Ercolina (GIULIA) | 18 | 18 | 18 | 3,6 | 06.10. – 23.11.2026 |

Ergebnis: Alle gespeicherten Einheiten werden angezeigt (Jan zusammen 1.565, Trainingshistorie in der Analyse). Zwischen 04.10. und 22.11.2026 gibt es für Jan nur Ercolina-Aufzeichnungen. Ein anderer Weg, auf dem Training aus dieser Zeit ins Archiv kommen könnte, existiert nicht: Strava wird nicht mehr abgerufen, die Uhr fehlte und Garmin liefert die Zeit vor der Verbindung nicht.

Nicht übernommen: 16 GIULIA-Serverpakete mit unbekannter Profilkennung (Installationen rLwZ, zLyp, 1UCL, OAb4). Sie bleiben zurückgehalten, bis die Person bestätigt ist.

## Garmin, konkreter Zeitraum 22.–27.11.2026 (Jan)

| Tag | Von Garmin geliefert | In der App |
|---|---|---|
| 22.11. | dailies, epochs, connectMetrics (eingetroffen am 26.11. 18:03 nach dem Uhren-Sync) | Schritte, Ruhepuls, Stress; kein Schlaf, keine HRV |
| 23.11. – 25.11. | nichts | kein Wert, als Lücke markiert |
| 26.11. | dailies, sleeps, hrv, stressDetails, allDayRespiration, userMetrics, epochs | alle Erholungswerte |
| 27.11. | wie 26.11., Tageswerte noch unvollständig | Schlaf, HRV, Ruhepuls; Tagessummen (Schritte, Kalorien) erst nach Tagesende |

Ursache der Lücke: Jans Garmin-Konto ist seit 08.11.2026 mit GIULIA verbunden (Verbindungen 08.11., 16.11., 25.11.), Gesundheitsdaten nimmt aber nur die XC-Verbindung vom 26.11. 16:26 an; die älteren Verbindungen übernehmen ausschließlich Ski-Aktivitäten. Schlaf, HRV, Ruhepuls usw. vom 08.11. bis 25.11. hat Garmin also gesendet, sie wurden am Server nicht gespeichert und sind dort nicht mehr vorhanden. Garmin liefert nur, was die Uhr danach hochlädt; die historische Lieferung lehnt Garmin für 16 Datenarten mit HTTP 412 ab (`xc_history` am Server). Garmins Begründung lautet „required HISTORICAL_DATA_EXPORT“ und betrifft die App (Starter-Zugang), nicht Jans Konto. Das Serverpostfach löscht Lieferungen nach der Bestätigung durch die App, das nginx-Zugriffsprotokoll ist für den Dienstbenutzer nicht lesbar. Für 23.–25.11. kam keine Lieferung in der App an. Ob die Uhr an diesen Tagen Daten hatte, zeigt nur der Garmin-Datenexport (ZIP), den die App über **Garmin › Gesamte Garmin-Historie** importiert.

## Ercolina-Herzfrequenz und Technik (Korrektur 0.12.0)

| Befund | Vorher | Ursache | Jetzt |
|---|---|---|---|
| Brustgurt-Puls während Ercolina | 51.908 Pulswerte in 32 Einheiten von Jan (12 von Karina) gespeichert (`heart_rate_sample`), aber in keiner Einheit des Trainingsbuchs | `ErcolinaRecapAdapter` setzte `hasHeartRate: false` und las die Pulswerte nie | Mittel, Spitze und Sekundenhistogramm je Einheit (`withRecordedHeartRate`); einmalige Nachnormalisierung beim Start (`xc.ercolina.normalization = v2`). Letzte 8 Wochen: Pulszeit 7,2 h statt 2,7 h |
| Technik der Ercolina-Einheit | 143 „Wechselzug / Diagonal“, 63 „Doppelstock“ | Ein einziger Einarmzug genügte für „Wechselzug“ (Beispiel 21.11.: 2.008 Doppelstock- und 112 Einarmzüge) | Mehrheit der Züge entscheidet: 164 Doppelstock, 42 Wechselzug / Diagonal |
| Doppelte Erfassung Ercolina + Uhr | Uhr-Aufzeichnung als „Kardio/Sonstige“ wäre als zweite Einheit gezählt worden | Sportgruppe `generic` ≠ `skiing` | Gleichzeitige Kardio-Aufzeichnung einer anderen Quelle gilt als dieselbe Einheit; die Ercolina-Aufzeichnung (Leistung, Züge, Brustgurt) bleibt |

## Regeln der Anzeige

- Ein Tag ohne Wert bleibt leer (—) und wird nie als 0 gezeigt.
- Tagessummen eines laufenden Tages (Schritte, aktive Kalorien, Intensitätsminuten, Stockwerke) gelten erst nach Tagesende als Tageswert.
- Vom Anbieter abgelehnte Datenarten werden im Datenstatus namentlich mit HTTP-Code genannt.
- Geschätzte Profilwerte (HFmax, Ruhepuls) tragen den Hinweis „geschätzt“.
