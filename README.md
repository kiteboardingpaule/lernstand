<p align="center"><img src="docs/bilder/symbol.png" width="128" alt=""></p>

<h1 align="center">Lernstand</h1>

<p align="center">Mac-App für Uni und Schule: Vorlesungen, Hausaufgaben und Prüfungsthemen abhaken, Rückstand sehen, Lernzeiten planen.</p>

<p align="center"><b><a href="https://github.com/kiteboardingpaule/lernstand/releases/latest/download/Lernstand.zip">⬇︎ Neueste Version herunterladen</a></b></p>

![Wochenansicht mit eingeteiltem Lernblock](docs/bilder/woche.png)

## Installieren

Du brauchst einen Mac mit **macOS 26 oder neuer** (Apple-Menü → „Über diesen Mac“). Apple-Chip und Intel gehen beide.

1. [Lernstand.zip herunterladen](https://github.com/kiteboardingpaule/lernstand/releases/latest/download/Lernstand.zip) und per Doppelklick entpacken, falls Safari das nicht schon getan hat.
2. **Lernstand** doppelklicken.
3. macOS blockiert die App beim ersten Mal. Klick auf **Fertig**, nicht auf „In den Papierkorb legen“.
4. Öffne **Systemeinstellungen → Datenschutz & Sicherheit**, scroll nach unten und klick bei Lernstand auf **Dennoch öffnen**. Einmal bestätigen.
5. Die App bietet an, sich in den Ordner **Programme** zu legen. Ist dort schon eine ältere Version, ersetzt sie die von selbst.

Die Schritte 3 und 4 sind nur einmal nötig. macOS fragt nach, weil die App nicht bei Apple registriert ist (das kostet jährlich Geld). Mach das nur, wenn du der Person vertraust, von der du den Link hast. Der ganze Quelltext liegt hier offen.

## Loslegen

- **Uni oder Schule?** Das fragt die App beim ersten Start. Danach trägst du den Zeitraum und deine Fächer ein.
- **Umstellen:** oben links auf den Namen des Semesters klicken und unter „Modus“ wechseln, oder in den Einstellungen. Alle Daten bleiben, auch beim Zurückwechseln.
- **Schule:** Hausaufgaben mit Vorschlag „bis zur nächsten Stunde“, Klausuren, Kurzarbeiten, Stegreifaufgaben und Referate mit ihren Themengebieten zum Abhaken, ein Lernplan, der die Themen auf die Tage davor verteilt, und eine Notenübersicht mit Durchschnitt je Fach.
- **Erst mal ausprobieren:** [beispiel-schule.json](setup/beispiel-schule.json) herunterladen und in der App unter **Ablage → Importieren …** öffnen. ⌘Z macht den Import rückgängig.
- **Kalender:** Unter Kalender → Woche ziehst du Offenes auf eine Uhrzeit. Auf Wunsch schreibt die App deine Lernzeiten in einen eigenen Kalender, der über iCloud auch auf dem iPhone erscheint. Was du dort verschiebst oder löschst, übernimmt die App. Das ist anfangs aus.
- **Tag selbst einteilen:** In der Woche leert **Leeren** neben dem Datum den Tag. Danach ziehst du alles aus dem Tagesplan auf die Uhrzeiten, die dir passen.
- **Menüleiste:** Ein Klick auf das Symbol oben am Bildschirm zeigt Hausaufgaben, Klausuren, Fristen und den Tagesplan zum Abhaken, auf Wunsch nur für einzelne Fächer.

## Aktualisieren

Die App schaut einmal am Tag nach und meldet sich unten in der Seitenleiste, wenn es etwas Neues gibt. Ein Klick auf **Aktualisieren** lädt die neue Version, ersetzt die alte und startet neu. Deine Daten bleiben erhalten.

**Du hast noch „Semester Progress“?** So hieß die App bis Version 34, und die konnte sich noch nicht selbst aktualisieren. Lad Lernstand einmal wie oben herunter und öffne es: Es ersetzt die alte App und übernimmt alle Daten.

## Deine Daten

Alles bleibt auf deinem Mac, es gibt kein Konto und keinen eigenen Server. Nach neuen Versionen fragt die App bei GitHub, ohne etwas von dir zu übertragen (abschaltbar in den Einstellungen). Nur wenn du den Kalender-Abgleich einschaltest, stehen deine Lernzeiten auch in deinem Kalender. Eine Sicherung zum Mitnehmen machst du mit **Ablage → Exportieren …**.

## Mehr

Alle Funktionen, die Dateiformate und das Bauen aus dem Quelltext stehen im [Handbuch](docs/HANDBUCH.md).

## Lizenz

[PolyForm Noncommercial 1.0.0](LICENSE), verbindlich ist der englische Text. Kurz gesagt:

- **Erlaubt:** privat, in Schule und Studium und für andere nicht-gewerbliche Zwecke nutzen, ändern und weitergeben. Beim Weitergeben müssen der Lizenztext und die Zeile „Required Notice“ dabeibleiben.
- **Nicht erlaubt:** jede gewerbliche Nutzung, auch von geänderten Fassungen.
- Ohne Gewähr.

Das gilt für alle Versionen. Vom 28. bis 30. Dezember 2026 stand das Projekt unter der MIT-Lizenz; wer es in dieser Zeit bekommen hat, behält für diese Fassung die damaligen Rechte.
