# Konto und Abgleich (XC-KONTO-1)

Dieses Modul stellt ein gemeinsames Konto für GIULIA und XC Ski Coach bereit, mit E-Mail und Passwort. Dazu kommt der Datenabgleich des Coaches zwischen den Geräten eines Kontos. Es läuft im bestehenden GIULIA-Gateway und braucht keinen zweiten Dienst.

## Einbau ins Gateway

1. `src/account_service.js` und `src/blob_crypto.js` nach `server/giulia/src/` kopieren.
2. In `server/giulia/src/server.js` die beiden folgenden Stellen ergänzen. Den Schlüssel `tokenEncryptionKey` (32 Byte) und `dataDir` hat das Gateway schon.

```js
import { AccountService } from "./account_service.js";
// nach requireEncryptionKey(...) und ensureStore():
const accounts = new AccountService({ dataDir, key: tokenEncryptionKey });

// in handleRequest, vor den übrigen Routen:
if (await accounts.handle(req, res, apiPath)) return;
```

3. nginx: Für `/giulia/api/xc/sync/snapshot` braucht es `client_max_body_size 8g;` und `proxy_request_buffering off;`. Das ganze Archiv wird als eine Datei hochgeladen, bei Jan sind es etwa 0,5 GB. Für die übrigen Pfade unter `/giulia/api/` genügen `client_max_body_size 64m;` und `proxy_set_header X-Real-IP $remote_addr;`.
4. Gateway neu starten. Danach antwortet `GET /giulia/api/account` ohne Anmeldung mit `401`.

## Schnittstelle

| Methode und Pfad | Zweck |
|---|---|
| `POST /account/register` `{email, password, product, device}` | Konto anlegen, liefert `{token, account}` |
| `POST /account/login` | gleiche Felder, gleiche Antwort |
| `GET /account` | Konto zum Token |
| `POST /account/logout` | nur dieses Gerät abmelden |
| `POST /account/password` `{password, new_password}` | Passwort ändern, meldet die anderen Geräte ab |
| `POST /account/delete` `{password}` | Konto, alle Anmeldungen und alle Abgleichsdaten löschen |
| `GET /xc/sync/state` | Stand: `head_seq`, `epoch`, Schnappschuss, Änderungsdateien |
| `PUT /xc/sync/snapshot` | ganzes Archiv (Sicherungsdatei). Header: `X-XC-Covers-Seq`, `X-XC-Schema`, `X-XC-Sha256`, optional `X-XC-Replace: 1` |
| `GET /xc/sync/snapshot` | ganzes Archiv herunterladen |
| `POST /xc/sync/batches` | Änderungsdatei anhängen. Header: `X-XC-Base-Seq` (muss `head_seq` sein), `X-XC-Epoch`, `X-XC-Schema`, `X-XC-Sha256` |
| `GET /xc/sync/batches/{seq}` | eine Änderungsdatei |

Für GIULIA: Die App meldet sich mit denselben Endpunkten an und schickt dabei `product: "giulia"`. Daten, die der Server für ein Konto empfängt, zum Beispiel GIULIA-Trainings, ordnet er über `authenticate(req).id` diesem Konto zu.

## Schutz der Daten

- Passwörter werden mit scrypt gespeichert (N=2^15, r=8, p=1, Salt pro Konto).
- Vom Geräteschlüssel speichert der Server nur den SHA-256-Wert. Ein Schlüssel läuft nach 180 Tagen ohne Nutzung ab.
- Anmelden und Registrieren sind auf 10 Versuche je 15 Minuten begrenzt, gezählt je E-Mail und je IP.
- Alle Dateien liegen mit AES-256-GCM verschlüsselt auf der Platte, in Rahmen zu 1 MiB mit Reihenfolge- und Endschutz. Der Schlüssel ist der des Gateways. Die Datenbank hat die Rechte 0600, die Ordner 0700.
- Jede Abfrage ist an das Konto des Tokens gebunden. Ein Konto kann die Daten eines anderen weder lesen noch überschreiben.
- Das Konto lässt sich in der App löschen (Einstellungen › Konto & Abgleich). Dabei werden das Konto, alle Anmeldungen und alle Dateien entfernt.
- Die Übertragung läuft über HTTPS, über das nginx vor dem Gateway.

Noch offen: Die E-Mail wird nicht bestätigt, und es gibt kein «Passwort vergessen», weil der Server keine Mails versendet. Wer sein Passwort vergisst, behält seine Daten auf den Geräten und kann ein neues Konto anlegen.

## Prüfen

`npm test` (Node ≥ 22.13). Für einen lokalen Dienst: `XC_ACCOUNT_KEY=<64 hex> node src/serve.js ./data 8787`. Der App-Test `test/account_sync_test.dart` startet diesen Dienst selbst und spielt Mac und iPhone gegeneinander durch.
