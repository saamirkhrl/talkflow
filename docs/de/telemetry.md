# Installationszähler

_Gekürzte Übersetzung. Maßgeblich ist die [englische Fassung](../telemetry.md)._

Das Einzige, was talkflow über sich selbst meldet: Beim ersten Start einer frischen Installation sendet die App eine einzelne leere Anfrage, und die Website erhöht eine einzelne Zahl in einer Datenbank um 1. Diese Zahl ist der Installationszähler.

## Was gezählt wird – und was nicht

Gezählt wird: eine einzelne Gesamtzahl (`count`) in der einzigen Zeile der Tabelle `install_counter`.

Nicht gesendet und nicht gespeichert werden:

- keinerlei IDs (keine Installations-ID, Nutzer-ID, UUID oder Geräte-ID);
- keine App-Version, kein Betriebssystem, keine Architektur, Sprache oder Einstellungen;
- keine Nutzungsdaten, Audio, Texte oder Statistiken;
- keine IP-Adresse, kein User-Agent oder andere Header und kein Zeitstempel pro Installation.

Die Anfrage ist ein `POST` ohne Body und ohne eigene App-Header. Der HTTP-Stack des Betriebssystems fügt seine üblichen Standard-Header hinzu (unter macOS z. B. Standard-`User-Agent` und `Accept-Language`); die Route liest sie niemals aus, und sie landen nur wie bei jedem normalen Website-Besuch in den regulären Request-Logs von Vercel (siehe Datenschutzerklärung).

Builds aus dem Quellcode, Contributor-Builds und CI-Builds senden nichts: Die URL wird ausschließlich im Release-Build einkompiliert, und ohne sie sendet die App überhaupt keine Anfrage. In Selbsttests oder wenn `CI` gesetzt ist, wird ebenfalls niemals gesendet.

## Funktionsweise

| Bestandteil | Speicherort |
|---|---|
| Route: `POST /api/install`, 204 ohne Body; jede andere Methode 405 | `client/app/api/install/route.ts` |
| Anfrageverarbeitung, Ablehnung von Bodies, Rate-Limit (ohne DB) | `client/lib/install-counter.ts` |
| Die einzige SQL-Anweisung | `client/lib/install-db.ts` |
| Tests (`npm test` in `client/`) | `client/lib/install-counter.test.mts` |
| Tabelle | `client/db/migrations/0001_install_counter.sql` |

Die Route führt genau eine SQL-Anweisung aus, die keinerlei Eingaben aus der Anfrage übernimmt:

```sql
UPDATE install_counter SET count = count + 1 WHERE id
```

Jede App speichert lokal das Flag `installCounted` (macOS: `UserDefaults`; Windows: `windows.json`) und setzt es erst nach einer 2xx-Antwort, sodass ein Fehler oder Timeout beim nächsten Start still wiederholt wird. Das Flag ist nicht Teil des Einstellungs-Backups und wird daher niemals auf einen anderen Rechner übertragen.

## Umgebungsvariablen

Nur Namen; Werte dürfen niemals in Git eingecheckt werden.

| Name | Ort | Zweck |
|---|---|---|
| `DATABASE_URL` | Vercel, **nur Production** | Neon-Verbindungsstring zum Schreiben. Nur serverseitig: niemals `NEXT_PUBLIC_`. In Preview nicht gesetzt, damit Test-Deployments den echten Zähler nicht verändern können (die Route liefert dort 500). |
| `TALKFLOW_TELEMETRY_URL` | Release-Rechner bei `release.sh` | Vollständige URL der Route, z. B. `https://<site>/api/install`. Wird nur in die Release-`.app` eingebaut. |
| `TALKFLOW_TELEMETRY_URL` | GitHub-Actions-Secret (Windows-Workflow) | Wird nur bei veröffentlichten Releases an den Windows-Installer-Build übergeben. |
| `TALKFLOW_STATS_DB_URL` | Nur Shell des Owners | Schreibgeschützter Verbindungsstring zum Ablesen des Zählers. Niemals in einer Datei dieses Repos. |

## Die Tabelle (Migration)

`neon.ts` deklariert Neon-Dienste und Branch-Richtlinien; es enthält keine SQL-Migrationen, daher legt `neon deploy` die Tabelle nicht an. Führe die Migration einmal pro Datenbank aus. Sie ist idempotent:

```sql
CREATE TABLE IF NOT EXISTS install_counter (
  id    boolean PRIMARY KEY DEFAULT true CONSTRAINT install_counter_single_row CHECK (id),
  count bigint  NOT NULL DEFAULT 0
);
INSERT INTO install_counter (id) VALUES (true) ON CONFLICT (id) DO NOTHING;
```

Der boolesche Primärschlüssel, der immer `true` sein muss, stellt sicher, dass die Tabelle höchstens eine Zeile enthalten kann.

Ausführung: Entweder im SQL-Editor der Neon-Konsole (Branch `production`, Datenbank `neondb`) oder per `psql`:
`psql "$(neon connection-string production --role-name neondb_owner)" -f client/db/migrations/0001_install_counter.sql`.

## Rollen mit minimalen Rechten

Erstelle diese Rollen per SQL (nicht über die Konsole oder `neon roles create`, da dort `neon_superuser` vergeben wird) und ersetze `<password>` durch ein langes Zufallspasswort.

**Viewer** (für `TALKFLOW_STATS_DB_URL`): darf nur lesen.

```sql
CREATE ROLE talkflow_stats WITH LOGIN PASSWORD '<password>';
GRANT CONNECT ON DATABASE neondb TO talkflow_stats;
GRANT USAGE ON SCHEMA public TO talkflow_stats;
GRANT SELECT ON install_counter TO talkflow_stats;
ALTER ROLE talkflow_stats SET default_transaction_read_only = on;
```

**Writer** (optional für `DATABASE_URL` statt der Owner-Rolle): darf nur `count` erhöhen; kann weder Zeilen löschen noch `id` ändern, einfügen oder Tabellen anlegen.

```sql
CREATE ROLE talkflow_counter WITH LOGIN PASSWORD '<password>';
GRANT CONNECT ON DATABASE neondb TO talkflow_counter;
GRANT USAGE ON SCHEMA public TO talkflow_counter;
GRANT SELECT, UPDATE (count) ON install_counter TO talkflow_counter;
```

Verwende für die Website den gepoolten Host (`-pooler`).

## Schutz vor Missbrauch

Der Zähler ist anonym, daher kann jeder, der die URL kennt, ihn erhöhen. Die Limits halten das günstig und begrenzt, ohne Daten über Personen zu speichern:

- **Body:** Jede Anfrage mit einem Body (`Content-Length` > 0) oder `Transfer-Encoding` wird sofort mit `413` abgelehnt, ohne den Body zu lesen.
- **Pro Instanz:** Jede Server-Instanz akzeptiert höchstens 30 Erhöhungen pro Minute und antwortet danach mit `429`.
- **Pro IP (Vercel WAF):** Damit im Code keine IP-Adressen verarbeitet werden müssen, greift stattdessen eine Firewall-Regel (`Project > Firewall > Configure > New Rule`):
  - If: Request Path equals `/api/install` und Method equals `POST`
  - Then: Rate Limit, fixed window, 60 Sekunden, 5 Anfragen, nach IP-Adresse, Aktion `Too Many Requests (429)`

  Vercel zählt pro Region. Setze die Aktion zuerst für einige Tage auf `Log` und stelle sie danach auf 429 um.

  Oder über die CLI (zuerst mit `log` testen, dann auf `rate_limit` ändern):

  ```bash
  vercel firewall rules add "Install counter" \
    --condition '{"type":"path","op":"eq","value":"/api/install"}' \
    --condition '{"type":"method","op":"eq","value":"POST"}' \
    --action rate_limit --rate-limit-window 60 --rate-limit-requests 5 \
    --rate-limit-keys ip --rate-limit-action log
  ```

Der Zähler stellt daher eine Obergrenze der tatsächlichen Installationen dar, keine exakte Zahl.
