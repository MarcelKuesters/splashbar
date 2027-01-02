# Einstellungen-Referenz

**Sprache: [English](SETTINGS.md) | Deutsch**

SplashBar ist ein **Controller** für einen lokalen Splash-Inferenzserver — und
bringt die Standard-Runtime gleich mit: Splash 1.9.2 liegt gebündelt unter
`Contents/Resources/splash-versions/` und läuft direkt aus der App, ohne
separate Installation. Es arbeitet auf zwei unabhängigen Untersystemen, und
fast jede Einstellung gehört genau zu einem davon:

```
        SplashBar app (Menüleiste)
         │                    │
   [launchd + plist]      [HTTP API]
   "wer startet den     "wie die App mit dem
    Server, stoppt ihn,  laufenden Server
    wo er loggt"         spricht: Status, Modell, Chat"
         │                    │
    Splash-Server auf 127.0.0.1:8080
```

Es gibt 15 Einstellungen in sechs Gruppen.

## 1. App — „Startet SplashBar selbst bei der Anmeldung?"

| Einstellung | Standard | Was sie tut |
|---|---|---|
| **Bei der Anmeldung starten** | entspricht dem Zustand auf der Platte | SplashBars *eigener* LaunchAgent — `~/Library/LaunchAgents/local.splashbar.plist`, installiert von `build.sh`. **Aus:** Die App entlädt den Agenten und **löst die Plist-Datei auf** (der Bootout wird übersprungen, wenn der Prozess des Agenten die laufende App-Instanz selbst ist — das würde die App beenden). **An:** Die App legt die Datei neu an; sie enthält keinen Nutzerzustand (festes Label, fester Binary-Pfad), bei der Entfernung geht nichts verloren. Die Änderung wirkt ab dem **nächsten Login** — aus der laufenden App heraus wird der Agent nie gebootstrapt, das würde eine zweite Instanz starten. **Steuert zugleich den LLM-Server:** Der `RunAtLoad`-Key des Server-Agenten wird mit diesem Schalter synchron gehalten (von der App bei jedem Speichern, bei jedem Refresh und von `build.sh`), das Splash-Executable startet bei der Anmeldung also nur automatisch, wenn die App ebenfalls startet — und es beaufsichtigen kann. **Aus** → der Server-Agent bleibt auf der Platte (er trägt die serve-Konfiguration, die **Starten**/**Stoppen** nutzen), aber mit `RunAtLoad=false`; das Executable startet dann nur noch über das Menü |

## 2. Verbindung — „Wo ist der Server?"

| Einstellung | Standard | Was sie tut |
|---|---|---|
| **Server-URL** | `http://127.0.0.1:8080` | Ziel des Health-Checks (`GET /v1/models`), des Modell-Pickers und des Chat-Kurzbefehls. **Wichtig:** Zeigt die URL nicht auf localhost/127.0.0.1, werden die LaunchAgent-Funktionen (Start, Stopp, Modell, Kontext) mit einer Warnung deaktiviert — launchd kann nur lokale Dienste verwalten |
| **API-Timeout** | 2 s | Zeitbudget für den Health-Check (`URLSession`, Timeout im Code gesetzt). Kommt nicht rechtzeitig ein 200 zurück, gilt der Server als nicht erreichbar: Der Punkt zeigt orange (lädt), solange der launchd-Prozess lebt, grau (gestoppt), sobald er fort ist. Bewusst niedrig, damit ein toter Server schnell als solcher erkannt wird und nicht als langsam durchgeht |
| **Aktualisierungsintervall** | 5 s | Wie oft die App Status, Speicherbezug und geladenes Modell abfragt. Größer = ruhiger, kleiner = frischer |

## 3. Start — „Wie startet der Server?" (nur localhost)

| Einstellung | Standard | Was sie tut |
|---|---|---|
| **LaunchAgent-Label** | `local.llm.splash` | Der launchd-Dienstname — die Adresse für Start/Stopp/Status. Ein Wechsel erfordert, dass das alte plist vorher entfernt wird (sonst wird das Speichern abgelehnt) |
| **LaunchAgent-plist** | `~/Library/LaunchAgents/local.llm.splash.plist` | Die Datei, die definiert, wie `splash serve` gestartet wird — das einzige Stück, das Neustarts überlebt. SplashBar **überschreibt** diese Datei bei jedem Speichern — *außer im Modus **Eigener Agent — nur lesen*** (nächste Zeile). Ihr `RunAtLoad`-Key folgt dem Schalter **Bei der Anmeldung starten** (Gruppe 1): **an** → der Server startet bei jedem Login zusammen mit der App; **aus** → das Executable startet nicht mehr automatisch, und **Starten** im Menü ist der einzige Weg, es zu fahren |
| **Eigener Agent — nur lesen** | aus | Für den Fall, dass der LaunchAgent *nicht* von SplashBar verwaltet werden soll (z. B. ein eigenes Wrapper-Skript mit `KeepAlive` oder tailnet-weitem `--host`). **An:** SplashBar **schreibt nie** in die plist — kein `RunAtLoad`-Sync, kein Erzwingen von serve-Parametern/`KeepAlive` beim Speichern, keine Auto-Repair. Sie liest den Agenten (Status) und startet/stoppt ihn per `launchctl`; pflege ihn selbst. Der Crash-Watchdog ist in diesem Modus **aus**. **Aus** (Standard): SplashBar verwaltet den Agenten wie oben. |
| **Splash automatisch aktualisieren** | an | Täglicher Check der veröffentlichten Splash-Releases (beim Start, danach stündliche Versuche, gedrosselt auf einen erfolgreichen GitHub-API-Call pro Tag, damit Neustarts die API nicht hämmern und ein Start ohne Netz nachgeholt wird). Eine neuere Version lädt im Hintergrund nach `~/.splashbar/splash-versions` (SHA-256-geprüft) und erscheint als persistenter Menü-Eintrag; **der Wechsel fragt immer erst nach** — der Dialog warnt vor dem Server-Neustart und unterbrochenen laufenden Anfragen und bietet eine Opt-in-Checkbox, die ersetzte Version danach zu löschen (nie automatisch; löschbar sind nur Versionen in `~/.splashbar`, nie das Bundle). Der Check entfällt im Modus „Eigener Agent — nur lesen“ und für eine installierte globale Version — dort gehört der Lebenszyklus dir. Ist die globale Version gewählt, aber kein `splash` im PATH (frische Lite-Installation), bietet der Check stattdessen das neueste Release an |
| **Protokollpfad** | `~/Library/Logs/Splash/splash.log` | Wohin launchd die stdout/stderr-Ausgabe des Servers schreibt (`StandardOutPath`/`StandardErrorPath`). „Protokoll anzeigen" im Menü öffnet diese Datei |

Zusätzlich wechselt der **Versionsauswahl** im Menü (ein Menüeintrag, kein
Einstellungsfeld) zwischen der globalen Splash-Installation in deinem PATH
(Homebrew, …) und stabilen GitHub-Releases — die werden nach
`~/.splashbar/splash-versions/<version>` heruntergeladen und nur von
SplashBar verwendet, ohne den PATH anzufassen. Die Auswahl listet die
**drei neuesten** GitHub-Releases plus alle lokal installierten und
gebündelten Versionen; ältere Releases gibt es bei Bedarf weiterhin
direkt von GitHub. Versionen, die mit der App
gebündelt sind (`Contents/Resources/splash-versions/`), erscheinen ebenfalls
in der Auswahl (als Standard markiert) und laufen direkt aus dem Bundle —
ohne Download und offline. `~/.splashbar/splash-versions` ist damit optional:
es hält nur zusätzliche Versionen, die du selbst lädst (neuere Releases oder
ältere zum Testen). Die Auswahl wird mit den Einstellungen
gespeichert, ändert aber direkt den ausführbaren Pfad des LaunchAgenten —
sie braucht nie ein „Speichern".

**Crash-Watchdog (nur im Standard-Modus):** Stirbt der Server Unerwartet
(lief → gestoppt, ohne dass du **Stoppen** gedrückt hast), startet ihn
SplashBar selbst neu per `launchctl` — mit Backoff (max. 3 Versuche in
5 Minuten, dann zeigt sie „Splash ist abgestürzt — Neustart
fehlgeschlagen"), damit ein harter Fehler (z. B. ein Modell, das bei
jedem Laden mit OOM crasht) nicht in eine Endlosschleife kippt. Jeder
Versuch landet im Backup-Log. Im Modus **Eigener Agent — nur lesen** ist
der Watchdog aus (du besitzt den Lebenszyklus).

## 4. Modell & Kontext — „Was lädt der Server?"

| Einstellung | Standard | Was sie tut |
|---|---|---|
| **✓ Passend für Splash x.y** | — | Eine einzige Liste mit jedem Modell, das tatsächlich auf diesem Mac liegt: dem Splash-Installationsordner, dem Hugging-Face-Hub-Cache (Varianten-IDs werden aus den GGUF-Dateinamen des Snapshots abgeleitet), dem zusätzlichen Pfad und LM-Studio-Ordnern. Nur wählbar, nicht editierbar. DFlash2-Draft-Repos und Repo-IDs ohne Variante, deren Variante bekannt ist, werden ausgeblendet |
| **Eigene Modell-ID** | leer = automatisch | Freies Feld für alles andere (z. B. eine Hugging-Face-ID) → wird als `--model` in das plist geschrieben. Leer lässt Splash seinen Standard wählen |
| **Kontextgröße** | Automatisch | Setzt `--max-context` (16K–256K). **Automatisch** lässt das Flag komplett weg → Splash dimensioniert seinen KV-Cache aus dem freien RAM beim Start (deshalb siehst du z. B. 180K auf einer 36-GB-Maschine). Ein fester Wert gibt planbaren, reproduzierbaren RAM-Verbrauch |
| **Modell-Cache-Ordner** | `~/.cache/huggingface/hub` | Wo Splash die Modell-Gewichte liest — der Hugging-Face-Hub-Cache. Wird als `HF_HUB_CACHE`-Umgebungsvariable in das plist geschrieben, damit alle künftigen Downloads (und vorhandenen Gewichte) dort landen. Zeige ihn auf einen sichtbaren Home-Ordner, um die Modell-Dateien zu sehen; ein leeres Feld fällt auf den Standardort zurück. Der Ordner wird automatisch angelegt |

### Modelle herunterladen („Modelle herunterladen …" im Menü)

Der Menüeintrag öffnet ein eigenes Download-Fenster — kein Teil der
Einstellungen — mit dem Katalog der unterstützten GGUF-Modelle
(Qwen4-35B-A3B, Qwen3.6-35B-A3B, Qwen3.8-27B, Muse-Glimmer-1.5-30B,
Inkling-2-Mini, Ternary-Bonsai-2.5-27B — Spiegel der
suggested-models.tsv von Splash 1.9.2, ergänzt um Qwen4-35B-A3B-Uncensored (AtomicChat-Edit von Qwen4, Root-Level-Split-Shards)). Jede Zeile
nennt Downloadgröße und RAM-Bedarf; pro Modell wählt der Katalog 
die Variante, die zum Arbeitsspeicher des Macs passt.

- Ein Download holt das **komplette Paket**: das GGUF der Variante, genau
  einen Vision-Projector (ein GGUF, dessen Name `mmproj` enthält, BF16
  bevorzugt) und den DFlash2-Draft der Familie, die die Engine für das
  Modell meldet (Ternary-Bonsai-2.5-27B ist eine Ternary-Quantisierung
  von Qwen3.8-27B und nutzt deren Draft; Inkling-2-Mini hat einen eigenen
  Draft bei incoai; Muse-Glimmer-1.5-30B nutzt Metas eigenen Draft unter
  meta-models und wird ab Splash 1.9.0 ausgeliefert).
- Die Dateien landen im Standard-Hugging-Face-Hub-Cache
  (`blobs/<sha256>` + Snapshot-Symlinks + `refs/main`), geprüft gegen die
  SHA-256, die der Hub meldet — `splash serve` findet alles auch offline
  (`HF_HUB_OFFLINE`).
- Der Fortschritt ist live pro Datei, das Protokoll liegt in
  `~/.splashbar/downloads.log`, abgebrochene Übertragungen werden fortgesetzt
  (auch über App-Neustarts), und **Löschen …** entfernt ein Modell — das
  aktive ist geschützt, und der Familien-Draft verschwindet mit seinem
  letzten Modell.

### Wo das Modell tatsächlich liegt

Drei Schichten, und nur die erste ist die echten Daten:

```
~/.cache/huggingface/hub/models--<org>--<modell>/…        ← die Gewichte (GB)
~/Library/Application Support/Splash/models/.resolved/    ← Symlinks in den Cache
~/Library/Application Support/Splash/models/<org>/<m>     ← ein Symlink auf .resolved
```

Den Application-Support-Baum löschen ist harmlos (er wird beim nächsten
Start aus dem Cache neu aufgebaut); den Hub-Cache löschen kappt das Modell,
bis es neu heruntergeladen wurde. Die Offline-Rückroute steht unter
**Hermes-Backup (APFS-Snapshots)** weiter unten.

## 5. Zugriff — „Wer darf mit dem Server sprechen?"

| Einstellung | Standard | Was sie tut |
|---|---|---|
| **API-Schlüssel** | keiner | Wird bei Splash **ab 1.8.0** als Umgebungsvariable `SPLASH_API_KEY` in das plist geschrieben (nicht per `ps` lesbar), bei älteren Versionen als `--api-key`-Flag; bei jedem Health-Check und Modell-Abfrage als `x-api-key`-Header gesendet, damit ein mit Schlüssel gestarteter Server weiterhin grün statt „nicht erreichbar" liest. **Speicherung sicher:** Der Schlüssel liegt verschlüsselt im Schlüsselbund (Keychain), nie im Klartext der Einstellungsdatei; ältere Installationen migrieren beim ersten Start automatisch. Die Status-Probes laufen über URLSession mit Header im Code — der Schlüssel erscheint nie in einer Prozess-Kommandozeile und ist damit nicht über `ps` ablesbar |
| **Erlaubter Host** | keiner | Wird als `--allowed-host` geschrieben; der Server akzeptiert nur Anfragen von diesem Host (nützlich, wenn der Port nicht an Loopback gebunden ist). Ein leerer Wert entfernt das Flag |

Beide Felder werden im plist im Klartext gespeichert — in Ordnung für
einen nur-Loopback-Server, aber zeige einen mit Schlüssel versehenen
Server nicht mit einem wichtigen Schlüssel ins Netzwerk. **Ausnahme:** Der
API-Schlüssel selbst liegt verschlüsselt im Schlüsselbund, nur der
`--api-key`-Verweis im plist ist Klartext (siehe oben).

**Extern gepflegter Schlüssel:** Wird der Key von Hand in die
LaunchAgent-plist geschrieben (z. B. nach einem LAN-Umzug), aber das
App-Feld ist leer, probe'd die App zunächst ohne Key — der Server antwortet
401 und der Statuspunkt wird orange, obwohl der Server einwandfrei läuft.
Fix: Key einmalig ins App-Feld eintragen. Ab 1.4.11 überlebt ein extern
gepflegter Key-Träger (Flag oder Env) außerdem das Speichern der
Einstellungen — geschrieben wird nur, was dieser Save geändert hat.

## 6. Überwachung — „Was bedeuten die Punkt-Farben?"

| Einstellung | Standard | Was sie tut |
|---|---|---|
| **Idle-Grenze** | 3,0 GB | Footprint-Schwelle: Der Server läuft, aber sein RAM-Spitzenwert bleibt *unter* dieser Linie und keine Anfrage ist aktiv → „idle" (blau). Darüber → „aktiv" (grün). Auf einer Maschine, deren Modell-Ruhelage über dem Standard liegt, den Wert entsprechend anheben |

## So funktioniert „Speichern"

```
Speichern → alles validieren → ① App-Einstellungen in UserDefaults
                                    (defaults read local.splashbar,
                                     inkl. Bei-der-Anmeldung-Starten)
                                      → ② LaunchAgent-plist neu schreiben
                                         (--model, --max-context, --api-key (vor 1.8),
                                          --allowed-host, Protokollpfad,
                                          Label,
                                          EnvironmentVariables:
                                          HF_HUB_CACHE + SPLASH_API_KEY ab 1.8.0)
                                      → ③ „Anwenden und neu starten?"
                                          → „speichern, später anwenden"
                                            verzögert den Neustart;
                                          „anwenden" = stop + bootout + bootstrap
                                      → ④ (wieder-)anlegen oder löschen des
                                          eigenen local.splashbar.plist,
                                          wenn sich der Schalter geändert
                                          hat, und den RunAtLoad des
                                          Splash-Agenten daran ausrichten
```

- **Sofort aktiv** (nur App, kein Server-Neustart nötig): Server-URL,
  Timeout, Aktualisierungsintervall, Idle-Grenze
- **Beim nächsten Start aktiv** (wegen ③): Modell, Kontextgröße,
  API-Schlüssel, erlaubter Host, Modell-Cache-Ordner, plist-Pfade, Label

## Wo Einstellungen gespeichert werden

- **App-Präferenzen** (URL, Timeout, Aktualisierung, Idle, Modell, Kontext,
  API-Schlüssel, erlaubter Host, Modell-Cache-Ordner, gewählte Version,
  Pfade, Bei-der-Anmeldung-Starten): macOS-UserDefaults, Domain
  `local.splashbar` — einsehbar mit `defaults read local.splashbar`
- **Eigener LaunchAgent der App** (Bei der Anmeldung starten):
  `~/Library/LaunchAgents/local.splashbar.plist` — von der App und von
  `build.sh` (de)installiert; `build.sh` überspringt die Neu-Installation,
  wenn das Setting aus ist, und patcht den `RunAtLoad`-Key des
  Splash-Agenten entsprechend
- **Server-Startkonfiguration**: das LaunchAgent-plist aus Gruppe 3 — die
  Quelle dafür, wie `splash serve` gestartet wird. Das plist von Hand zu
  editieren funktioniert für die meisten Keys. Ab 1.4.11 schreibt ein
  „Speichern" in der App auch Handgepflegtes nicht mehr platt: `--host` und
  `--allowed-host` werden nur bei echter Änderung (oder wenn das Flag fehlt)
  neu geschrieben, und ein leeres API-Key-Feld zerstört einen vorhandenen
  Key-Träger nicht mehr — ein extern gepflegter LAN-Bind (z. B.
  `--host 0.0.0.0`) und ein per Hand gesetzter Key überleben den Save.
  `RunAtLoad` wird weiter bei jedem Speichern *und* bei jedem Refresh mit dem
  Bei-der-Anmeldung-Starten-Schalter neu synchronisiert — ein Hand-Edit an
  dem Key wird also zurückgerollt
- **Hermes-Backup**: `~/.splashbar/backup-state.json` (Snapshot-Anker,
  letzte Backups), `~/.splashbar/backup.log` (Protokoll), Quarantänen unter
  `~/.splashbar-quarantine/` (siehe unten) und
  `~/SplashBar-Backups/*.tar` (manuelle Zustandsexporte)

## Hermes-Backup (APFS-Snapshots)

Das Sicherheitsnetz für einen kaputten Hermes-Zustand (zerstörte
Python-Venv, LLM-Schleifen, korrupte Konfig): SplashBar legt per
`tmutil`/`mount_apfs` lokale APFS-Snapshots des Datenvolumens an —
Copy-on-Write, also ohne zusätzlichen Speicherplatzbedarf und in
Sekunden.

- **Opt-in:** Automatische Snapshots sind standardmäßig **aus**; der
  Menüpunkt **Autosnapshots** im Untermenü **Backup** (Häkchen = an)
  schaltet sie ein und aus. Ausgeschaltet stoppt das nur zukünftige
  Snapshots — bestehende Snapshots und der Anker bleiben wiederherstellbar.
- **Rhythmus:** stündlich (24 gehalten) plus ein täglicher Anker nach
  03:00 (7 gehalten). Die App startet dafür nichts Externes — der Timer
  läuft im Menü-Refresh, Time Machine ist irrelevant.
- **Gesicherte Pfade:** `~/.hermes`, `~/.splashbar`,
  `~/Library/Application Support/splash`, Modell-Cache.
- **„Zuletzt bekannt gut“:** Der Anker, der zuletzt die Health-Checks
  (Gateway `running`, Splash-Server antwortet) bestanden hat. Der
  gleichnamige Menüeintrag (letzter Eintrag im Backup-Untermenü) stellt
  genau diesen Zustand wieder her.
- **Ordner oder App zurücksetzen …:** Stellt einen einzelnen Ordner,
  eine App oder eine Datei aus einem Snapshot wieder her — Snapshot
  wählen, dann im Datei-Dialog direkt durch den Snapshot blättern
  (Time-Machine-artig; auch gelöschte Ordner sind noch sichtbar).
  Ausgewähltes wird an Ort und Stelle zurückgesetzt — der Ordner selbst
  wird nie verschoben. Der aktuelle Inhalt geht vorher in eine
  temporäre Quarantäne (`path-restore-<zeitstempel>`), dann wird der
  Snapshot-Stand darübergespielt: ein exakter Rollback, neuere Dateien
  entfallen (liegen bis zum Lauf-Ende in der Quarantäne). Scheitert der
  Reset, rollt die App automatisch zurück; bei Erfolg wird die
  Quarantäne entfernt. Services werden nur
  gestoppt, wenn der Pfad einen geschützten Zustand berührt.
  Ausgeschlossen: der Home-Ordner und alle Vorfahren (sie enthalten die
  Quarantäne — Recursion) sowie Systempfade und externe Volumes.
  Headless: `--restore-path <pfad>`.
- **Restore-Ablauf (zweiphasig):** Phase 1 kopiert aus dem gemounteten
  Snapshot in ein Staging-Verzeichnis, während das System weiterläuft
  (kein Race mit Live-Schreibern wie der Hermes-Desktop-App). Phase 2:
  Services stoppen → pro Pfad: aktueller Zustand in Quarantäne
  (`~/.splashbar-quarantine/restore-<zeitstempel>`, als Rückweg behalten —
  nur die jüngste bleibt erhalten) → Staging per Rename einschieben →
  Services starten → Health-Check (20 × 3 s). Downtime: Sekunden statt
  Minuten. Ein Fehler rollt den betroffenen Pfad aus der Quarantäne zurück.
- **Berechtigung:** Das Mounten eines Snapshots für die Wiederherstellung
  benötigt Festplattenvollzugriff für SplashBar. Nach jedem App-Update
  muss macOS die Berechtigung neu bestätigen; der Fehler-Dialog erklärt
  die Schritte (Systemeinstellungen → Datenschutz & Sicherheit →
  Festplattenvollzugriff → SplashBar aus/an → App neu starten).
- **Selbsttest:** Bei der ersten Aktivierung des Schalters (Snapshot
  anlegen/mounten/prüfen/löschen), bei jeder Reaktivierung nach einem
  Fehlschlag und per CLI. Verweigert macOS das Mounten, zeigt der Dialog
  die Schritte zum Neuerteilen des Festplattenvollzugriffs; sonst — z. B.
  in einer VM ohne echtes APFS — einen allgemeinen Hinweis.
- **Zustand sichern …:** TAR-Export aller Pfade nach
  `~/SplashBar-Backups/` (Modell-Cache optional) — die Ebene für
  Plattenfehler und Transport, die Snapshots nicht abdecken.
- **Zustand wiederherstellen …:** Tar-Archiv über Datei-Dialog wählen und
  wiederherstellen (Gegenpart zu „Zustand sichern …") — gleicher
  zweiphasiger Ablauf mit Quarantäne (`import-<zeitstempel>`), Rollback
  und Health-Check. Der Weg für den schlimmsten Fall: neue Platte, neuer
  Mac, keine Snapshots mehr.
- **Headless-CLI:** `SplashBar --status | --self-test | --snapshot |
  --restore-dry | --restore-path <pfad> | --check-update` (siehe README,
  „Hermes-Backup & Wiederherstellung“).

Ein Time-Machine- oder sonstiges externes Platten-Backup von `~/` bleibt
als dritte, vom Mac unabhängige Ebene sinnvoll — die Snapshots selbst
leben auf dem Datenvolumen.

## Hinweise

- Bei jedem Start richtet die App den Zustand auf der Platte mit der
  gespeicherten Bei-der-Anmeldung-Starten-Präferenz ab: Ist der Schalter
  aus, wird der eigene Agent der App entfernt, falls er wieder existiert
  (z. B. weil `build.sh` mit einer älteren Version gelaufen ist), und der
  `RunAtLoad`-Key des Splash-Agenten wird auf false gesetzt — mit dem
  Schalter aus startet beim Login also **nichts** automatisch. `build.sh`
  wendet dasselbe Abgleichen zum Build-Zeitpunkt an und deckt so die Lücke
  bis zum nächsten App-Start ab.
- Der Chat-Kurzbefehl, der Modell-Picker und das Kontext-/Modell-Menü
  lesen vom **laufenden** Server aus `/v1/models` — nicht aus den
  Einstellungen — und spiegeln also immer wider, was der Server tatsächlich
  geladen hat.
- Eine Server-URL im Netz funktioniert für Überwachung und Chat, aber der
  Server-Lebenszyklus (Start/Stopp/Version/Modell/Kontext) ist immer
  nur-lokal.
- Von SplashBar verwaltete Versionen liegen in
  `~/.splashbar/splash-versions/`; ein Ordner zu löschen entfernt diese
  Version aus der Auswahl. Ein Release-Archiv wird heruntergeladen,
  SHA-256-verifiziert und in einen Staging-Ordner entpackt, bevor es an
  seinen Platz gezogen wird — ein unvollendeter Download kann also eine
  vorhandene Version nie beschädigen. Eine gebündelte Version wird nicht
  kopiert: sie ist die Standard-Version und läuft direkt aus
  `Contents/Resources/splash-versions/`.
