# Code-Signierung und Berechtigungen über Updates hinweg

_Gekürzte Übersetzung. Maßgeblich ist die [englische Fassung](../signing.md)._

Status: **Option B – Wiederverwendung des Zertifikats „TalkFlow Local Dev“**, gewählt vom Projektinhaber am 9. Oktober 2026 und aktiv ab Version 0.1.8. In diesem Repository befinden sich weder Zertifikate noch Schlüssel oder Geheimnisse, und es dürfen auch niemals welche hinzugefügt werden.

Aktueller Stand:

- `release.sh` signiert die App und ihre mitgelieferten Helper (die Sprach-Engine sowie ab der Notizfunktion den Sprecher-Helper `talkflow-diarize`) mit dem Zertifikat mit dem SHA-1-Hash `F38EDDA5DB8580C91C067FF8EE3AEFEF8B5F05BA`, prüft das *designated requirement* (DR) gegen `RELEASE_DR` und verweigert die Veröffentlichung ohne dieses Zertifikat. Nur `--dry-run` (CI) fällt auf eine Ad-hoc-Signatur zurück.
- `Updater.installBundle` installiert einen Download, der `Updater.releaseRequirement` erfüllt, exakt wie veröffentlicht – ohne Bearbeitung oder Neusignierung. Alles andere wird wie bisher neu signiert.
- Der private Schlüssel des Zertifikats liegt ausschließlich im Anmeldeschlüsselbund (Login Keychain) des Projektinhabers. **Exportiere ihn (Keychain Access > My Certificates > TalkFlow Local Dev > Export, als passwortgeschützte `.p12`-Datei) und bewahre ihn offline auf, bevor dieser Mac ersetzt wird.** Ein Verlust bedeutet für alle Nutzer eine weitere Berechtigungsfreigabe; ein Leak erlaubt es Dritten, eine App zu signieren, die macOS als talkflow behandelt.
- „System Audio Recording“ (benötigt für Besprechungsnotizen ab macOS 14.2) wird wie die übrigen Berechtigungen gegen das DR gespeichert und bleibt daher bei Updates ebenfalls erhalten. Nur die Haupt-App besitzt sie; der Sprecher-Helper liest Dateien, die ihm die App übergibt. **Reset and allow again** deckt nur Microphone, Accessibility und Input Monitoring ab; **Uninstall** setzt alle Berechtigungen einschließlich dieser zurück.
- Bestehende Nutzer: 0.1.8 wird noch vom alten Updater installiert (Ad-hoc-Neusignierung, also eine erneute Freigabe). 0.1.9 wird vom Updater aus 0.1.8 mit der Release-Signatur installiert (eine letzte erneute Freigabe, da sich das DR von einem cdhash auf das stabile DR ändert). Danach bleiben alle Berechtigungen über Updates hinweg erhalten.

Der Rest dieser Datei dokumentiert die Analyse, auf der diese Entscheidung beruhte.

## Das Problem

Nach einem In-App-Update funktioniert talkflow oft nicht mehr: Das Setup öffnet sich erneut, in den Systemeinstellungen steht talkflow weiterhin als aktiviert unter Accessibility und Input Monitoring, doch die App gilt als nicht vertrauenswürdig, `fn` bewirkt nichts und es wird kein Text getippt.

### Warum

macOS (TCC, die Datenschutzdatenbank) merkt sich eine Berechtigung nicht für „die App namens talkflow“. Es speichert das *designated requirement* (DR) des exakt freigegebenen Codes und prüft jede spätere Kopie dagegen.

Eine Ad-hoc-Signatur besitzt keine Identität; ihr DR ist daher der Hash des Codes selbst (`cdhash`). Jeder Build ist für macOS eine andere App.

### Beleg (auf diesem Mac geprüft, nur temporäre Kopien)

Zwei Kopien desselben Builds, die sich nur in `CFBundleVersion` unterscheiden:

```
ad hoc, build a:   # designated => cdhash H"9a441fbec90171cb17332a559e352f22c9f44d4c"
ad hoc, build b:   # designated => cdhash H"4cd4b9d43c16ce743480a884e7e0240545e06774"
codesign --verify -R='cdhash H"9a44..."' b/talkflow.app
                   -> code failed to satisfy specified code requirement(s)

local identity, build c: designated => identifier "com.samir.talkflow" and certificate leaf = H"f38edda5db8580c91c067ff8ee3aefef8b5f05ba"
local identity, build d: designated => identifier "com.samir.talkflow" and certificate leaf = H"f38edda5db8580c91c067ff8ee3aefef8b5f05ba"
codesign --verify -R='identifier "com.samir.talkflow" and certificate leaf = H"f38e..."' d/talkflow.app
                   -> satisfied
```

Jede stabile Signaturidentität löst das Problem; die Frage war nur, welche.

## Was die App zwischenzeitlich tut

Das Setup (`Onboarding.swift`, `Permissions.swift`) speichert pro Berechtigung das letzte DR (`PermissionHistory`). Weicht das DR eines neuen Builds ab, erklärt der Schritt, dass die Freigabe zu einer älteren Kopie gehört, und bietet **Reset and allow again** an. Dabei wird ausschließlich `/usr/bin/tccutil reset <Accessibility|ListenEvent|Microphone> <bundle-id>` ausgeführt – niemals ohne Bundle-ID.

## Option A: Apple Developer ID und Notarisierung

Beste Nutzererfahrung. Kostet die Gebühr des Apple Developer Program (99 USD pro Jahr).

- DR ist an die Team-ID gebunden und bleibt über Releases und Zertifikatserneuerungen hinweg gleich.
- Gatekeeper öffnet die App ohne die Warnung „nicht identifizierter Entwickler“.
- Notarisierung erfordert Hardened Runtime und das Entitlement `com.apple.security.device.audio-input`.

Plan (nicht ausgeführt):

```bash
# Einmalig
xcrun notarytool store-credentials talkflow-notary \
    --apple-id "<apple id>" --team-id "<TEAMID>" --password "<app-specific password>"

# Packaging/talkflow.entitlements (neue Datei)
#   <key>com.apple.security.device.audio-input</key><true/>

IDENTITY="Developer ID Application: <Name> (<TEAMID>)"
codesign --force --deep --options runtime --timestamp \
    --entitlements Packaging/talkflow.entitlements --sign "$IDENTITY" "$APP"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
xcrun notarytool submit "$OUT/notarize.zip" --keychain-profile talkflow-notary --wait
xcrun stapler staple "$APP"
codesign --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile talkflow-notary --wait
xcrun stapler staple "$DMG"
```

## Option B: ein persistentes selbstsigniertes Zertifikat für jedes Release

Kostenlos. Gleiche Wirkung auf Berechtigungen wie Option A; Gatekeeper warnt beim ersten Öffnen einer heruntergeladenen Kopie weiterhin wie bisher.

- DR: `identifier "com.samir.talkflow" and certificate leaf = H"<sha1 des Zertifikats>"`.
- Das DR muss an den Zertifikats-Hash gepinnt bleiben (Standard), niemals an den Namen: Jeder kann ein selbstsigniertes Zertifikat mit beliebigem Namen erstellen und so talkflows Accessibility- und Input-Monitoring-Rechte erben.
- **Der private Schlüssel ist der Schlüssel zu den Berechtigungen aller Nutzer.** Wer ihn besitzt, kann eine App mit talkflows Bundle-ID signieren, die macOS als talkflow behandelt und die ohne Nachfrage Tastatureingaben mitliest und in andere Apps tippt. Bewahre die `.p12`-Datei und ihr Passwort offline oder in einem Passwortmanager auf; falls CI signiert, gehören beide als Actions-Secret in eine geschützte Umgebung. Committe sie niemals.

Plan (nicht ausgeführt):

```bash
# Einmalig: Zertifikat erstellen
openssl req -x509 -newkey rsa:3072 -nodes -days 7300 \
    -keyout talkflow-release.key -out talkflow-release.crt \
    -subj "/CN=talkflow Release Signing" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning"
openssl pkcs12 -export -legacy -inkey talkflow-release.key -in talkflow-release.crt \
    -name "talkflow Release Signing" -out talkflow-release.p12
security import talkflow-release.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
rm talkflow-release.key   # nur die passwortgeschützte .p12 an einem sicheren Ort behalten
shasum -a 1 < <(openssl x509 -in talkflow-release.crt -outform der)   # der Leaf-Hash

# In release.sh, anstelle der Ad-hoc-codesign-Zeile
IDENTITY="${TALKFLOW_RELEASE_IDENTITY:-talkflow Release Signing}"
EXPECTED_DR='identifier "com.samir.talkflow" and certificate leaf = H"<leaf sha1>"'
codesign --force --deep --sign "$IDENTITY" "$APP"
ACTUAL_DR=$(codesign -dr - "$APP" 2>/dev/null | sed -n 's/^designated => //p')
[ "$ACTUAL_DR" = "$EXPECTED_DR" ] || { echo "error: unexpected DR: $ACTUAL_DR" >&2; exit 1; }
```

## Option C: Ad-hoc-Signierung beibehalten

Keine Kosten und kein zu schützender Schlüssel. Dafür müssen bei jedem Update alle drei Berechtigungen erneut erteilt werden.

## Zusammenfassung

| | A: Developer ID | B: selbstsigniert | C: ad hoc |
|---|---|---|---|
| Kosten | 99 USD/Jahr | kostenlos | kostenlos |
| Berechtigungen nach Updates | bleiben erhalten | bleiben erhalten | bei jedem Update neu |
| Gatekeeper beim ersten Öffnen | keine Warnung | Warnung (wie bisher) | Warnung |
| Zu schützendes Geheimnis | Developer-ID-Schlüssel | Release-`.p12` (kritisch) | keines |
| Übersteht neues Zertifikat | ja (Team-basiert) | nein, eine Neugenehmigung | entfällt |
| Aufwand | `release.sh`, Entitlements, Notarisierung, Updater | `release.sh`, Updater | keiner |
