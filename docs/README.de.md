# ESFMA — Externer Speicher für Mac-Apps

**Verschiebe die Daten einer App auf ein USB-Laufwerk. Nutze die App weiter. Die App bleibt auf deinem Mac.**

[English](../README.md) · [简体中文](README.zh-Hans.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [हिन्दी](README.hi.md) · Deutsch · [Русский](README.ru.md)

<a href="../../releases/latest"><img src="https://img.shields.io/badge/Download-macOS-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="Für macOS herunterladen"></a>

macOS 13 oder neuer. Kostenlos. Am besten mit einem APFS-USB-Laufwerk.

![ESFMA Hauptfenster](screenshots/app-de.png)

## Was es macht

- Zeigt jede App auf deinem Mac und wo sie ihre Daten speichert.
- Verschiebt die Datenordner, die du auswählst, auf ein USB-Laufwerk.
- Zwei Arten, Daten zu verschieben: **Transfer to USB** (Links) und **Mount on USB** (APFS-Volumes).
- Markiert die beste Schaltfläche für die App mit **(Recommended)**.
- **Bring back to Mac** holt die Daten zurück und löscht die Kopie auf dem USB-Laufwerk.
- **Move app to USB** verschiebt die App selbst auf das Laufwerk.
- **Re-sign App** entfernt die App-Store-Sandbox von einer Mac-App.
- Beim ersten Start erscheint ein kurzer Leitfaden. **How it works** öffnet ihn wieder.

## So geht es

1. Stecke das USB-Laufwerk an und beende die App, die du verschieben willst.
2. Wähle die App in der Liste links.
3. Wähle die Ordner in der Ordnerliste. Wenn du keinen auswählst, nimmt ESFMA alle lokalen Ordner.
4. Drücke die Schaltfläche mit **(Recommended)**.

![So funktioniert ESFMA](screenshots/how-it-works-de.png)

## Transfer oder Mount?

| | Transfer to USB | Mount on USB |
| --- | --- | --- |
| Was es tut | Kopiert die Ordner auf das Laufwerk und lässt einen Link am alten Ort. | Erstellt für jeden Ordner ein neues APFS-Volume auf dem Laufwerk und hängt es am selben Ordnerpfad ein. |
| Am besten für | Normale Mac-Apps. | Sandbox-Apps: App-Store-Apps und PlayCover-Spiele. |
| Laufwerkformat | Beliebig. | Nur APFS. |
| Wenn du das Laufwerk abziehst | Die App findet die Ordner nicht. | Ziehe das Laufwerk vorher aus (auswerfen), sonst können Daten kaputtgehen. |

Ein Link zeigt aus dem Container einer Sandbox-App heraus, deshalb blockiert macOS Schreiben und Löschen. Ein eingehängtes Volume liegt am selben Pfad, deshalb erlaubt es die Sandbox.

## Gut zu wissen

- Beende die App, bevor du ihre Daten verschiebst.
- Lass das Laufwerk angesteckt, während die App es nutzt. Wirf es aus, bevor du es abziehst.
- Wenn ein Spiel aufgeht, aber einen Fehler beim Lesen oder Löschen von Daten zeigt, nutze **Mount on USB**.
- Manche Ordner brauchen „Vollzugriff auf die Festplatte“. Wenn ESFMA App-Daten nicht lesen kann, schalte ESFMA in Systemeinstellungen → Datenschutz & Sicherheit → Vollzugriff auf die Festplatte ein.
- Die App ist lokal signiert (ad-hoc, nicht notarisiert). Öffne sie beim ersten Mal per Rechtsklick und **Öffnen**, oder erlaube sie in Systemeinstellungen → Datenschutz & Sicherheit.

## Download

Hol dir die neueste App unter **[Releases](../../releases/latest)**.

1. Lade `ESFMA-macOS.zip` aus dem neuesten Release herunter.
2. Entpacke die Datei.
3. Verschiebe `ESFMA.app` in den Ordner Programme und öffne sie.

Releases baut GitHub Actions, wenn ein Versions-Tag (zum Beispiel `v0.1.0`) gepusht wird.

## Aus dem Quellcode bauen

Du brauchst macOS 13 oder neuer und die Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone <deine-Repo-URL>
cd <repo-ordner>
scripts/build.sh
open dist/ESFMA.app
```

Bei Erfolg gibt der Build `Built .../dist/ESFMA.app` aus. Ein fehlgeschlagener Build ersetzt nie die laufende App.

## Gut zu wissen für Entwickler

- Geschrieben in Objective-C mit AppKit. Keine Fremdbibliotheken.
- Einstellungen liegen in `~/Library/Application Support/ESFMA/config.json`.
- Verlinkte Daten liegen unter `<USB>/ESFMA/<AppName>/<originaler Pfad>`. Eingehängte Daten liegen auf APFS-Volumes mit dem Namen `ESFMA <AppName>` (oder `ESFMA <AppName> <Ordner>`).
- `README.md` und die Übersetzungen in `docs/` sind einfache Seiten für Nutzer.
