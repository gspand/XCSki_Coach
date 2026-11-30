# Abgleich zwischen den Geräten eines GIULIA-Kontos (XC-KONTO-1)

Ein Konto, zwei Apps: XC Ski Coach meldet sich mit dem bestehenden GIULIA-Konto an (`server/giulia/src/accounts.js`, E-Mail und Passwort, dazu Apple und Google). Dieses Modul ergänzt nur den Datenabgleich des Coaches zwischen den Geräten eines Kontos. Es läuft im GIULIA-Gateway und braucht keinen zweiten Dienst und kein zweites Kontosystem.

## Einbau ins Gateway

1. `src/xc_sync_service.js` und `src/blob_crypto.js` nach `server/giulia/src/` kopieren.
2. In `server/giulia/src/server.js`:

```js
import { XcSyncService } from "./xc_sync_service.js";

// nach dem Anlegen von accounts, mit dem Schlüssel und dem Datenordner des Gateways:
const xcSync = new XcSyncService({
  dataDir,
  key: tokenEncryptionKey,
  // Installations-Token → Konto-ID (gu_…) oder null.
  authenticate: async req => {
    const installation = await authenticateInstallation(req);
    return installation ? accounts.userOf(installation)?.id ?? null : null;
  },
});

// in accounts.onDelete zusätzlich:
await xcSync.removeAccount(user.id);

// in handleRequest vor den übrigen Routen:
if (await xcSync.handle(req, res, apiPath)) return;
```

3. nginx: Für `/giulia/api/xc/sync/snapshot` eine eigene Location mit `client_max_body_size 8g;`, `proxy_request_buffering off;` und langen Zeitgrenzen. Das ganze Archiv kommt als eine Datei, bei Jan etwa 0,5 GB.
4. Gateway neu starten. Danach antwortet `GET /giulia/api/xc/sync/state` ohne Anmeldung mit `401`.

## Ablauf in der App

1. `POST /install` einmal je Gerät, der Schlüssel `gi_…` liegt im Schlüsselbund.
2. `POST /account/login` oder `/account/register` mit diesem Schlüssel verknüpft das Gerät mit dem GIULIA-Konto. `POST /account/logout` löst die Verknüpfung, `POST /account/delete {password}` löscht das Konto und über `onDelete` auch die Abgleichsdaten.
3. Abgleich über `/xc/sync/*` (unten).
4. GIULIA-Trainings (auch Ercolina) holt die App über `GET /account/trainings` und `GET /account/trainings/{installation}/{upload}/data`.

## Schnittstelle des Abgleichs

| Methode und Pfad | Zweck |
|---|---|
| `GET /xc/sync/state` | Stand: `head_seq`, `epoch`, Schnappschuss, Änderungsdateien |
| `PUT /xc/sync/snapshot` | ganzes Archiv (Sicherungsdatei). Header: `X-XC-Covers-Seq`, `X-XC-Schema`, optional `X-XC-Sha256`, `X-XC-Replace: 1`, `X-XC-Device` |
| `GET /xc/sync/snapshot` | ganzes Archiv herunterladen |
| `POST /xc/sync/batches` | Änderungsdatei anhängen. Header: `X-XC-Base-Seq` (muss `head_seq` sein), `X-XC-Epoch`, `X-XC-Schema`, `X-XC-Sha256` |
| `GET /xc/sync/batches/{seq}` | eine Änderungsdatei |

Fehler kommen als `{"error": "…"}`: `401 not_signed_in`, `409 stale|epoch_changed|no_snapshot`, `422 checksum_mismatch`, `413 too_large`.

## Schutz der Daten

- Anmeldung, Passwörter und Bremsen sind die von GIULIA (`accounts.js`). Dieses Modul kennt weder Passwort noch E-Mail, nur die Konto-ID.
- Jede Abfrage ist an das Konto der Installation gebunden. Ein Konto kann die Daten eines anderen weder lesen noch überschreiben.
- Alle Dateien liegen mit AES-256-GCM verschlüsselt auf der Platte, in Rahmen zu 1 MiB mit Reihenfolge- und Endschutz. Der Schlüssel ist der des Gateways. Die Datenbank `xc-sync.sqlite` hat die Rechte 0600, die Ordner 0700.
- Wird das Konto gelöscht, entfernt `removeAccount` alle Abgleichsdaten.

## Prüfen

`npm test` (Node ≥ 22.13). `src/fake_giulia.js` ist ein kleiner Nachbau des Gateways (Installation, Konto, Trainings) nur für Tests. Ein lokaler Dienst: `XC_ACCOUNT_KEY=<64 hex> node src/serve.js ./data 8787`. Der App-Test `test/account_sync_test.dart` startet ihn selbst und spielt Mac und iPhone gegeneinander durch.
