# GroupBanking: Handbuch

GroupBanking zeigt Deine Konten bei verschiedenen Banken und Zahlungsdiensten auf dem Mac, geordnet in Gruppen, die Du selbst anlegst. Dieses Handbuch erklärt die App Schritt für Schritt. Alle Bilder zeigen erfundene Konten.

### Installieren und öffnen

Du brauchst einen Mac mit Apple-Chip und macOS 26 oder neuer.

1. Lade GroupBanking von bodhranlabs.com und öffne die geladene Datei.
2. Ziehe GroupBanking in den Ordner „Programme“.
3. Öffne die App. Sie fragt nach Touch ID oder dem Kennwort Deines Macs.

Die App sperrt sich, wenn Du den Bildschirm sperrst oder der Mac in den Ruhezustand geht. Abschalten kannst Du die Sperre unter Einstellungen › Sicherheit.

### Einen Bankzugang hinzufügen

Öffne Einstellungen › Konten und klicke auf „Bankzugang hinzufügen“.

1. Wähle Deine Bank aus der Liste. Steht sie nicht darin, nimm „Andere Bank (Bankleitzahl oder IBAN)“.
2. Trage Anmeldename und PIN ein, wie im Online-Banking. Mit „PIN im Tresor speichern“ fragt die App später nicht mehr danach.
3. Klicke auf „Hinzufügen und abrufen“. Beim ersten Abruf wählst Du, welche Konten Du übernehmen möchtest.

Welche Banken gehen, steht in der [Liste der Banken](https://bodhranlabs.com/de/groupbanking/banken/).

Die Bank kann beim ersten Abruf eine TAN oder eine Freigabe in ihrer App verlangen. Hast Du mehrere Freigabe-Geräte, fragt GroupBanking, welches es sein soll. Der erste Abruf holt die Umsätze der letzten 90 Tage.

| Bank | Was zu beachten ist |
| --- | --- |
| comdirect | Liefert Depot und Tagesgeld mit. Was Du nicht brauchst, wählst Du ab. |
| Consorsbank | Der Anmeldename hat 13 Ziffern: die Kontonummer, mit Nullen vorne auf zehn Stellen aufgefüllt, dahinter `001`. Die PIN ist die fünfstellige Login-PIN. |
| Miles & More | Trage das Gerät für die Freigabe genau so ein, wie es in der Sicherheits-App heißt. |
| Hanseatic Bank (GenialCard) | Der Zugang nutzt keine offizielle Schnittstelle. Er kann ausfallen, wenn die Bank ihr Online-Banking ändert. |

### PayPal, Stripe, SumUp und Bitpanda

Diese Dienste brauchen statt Anmeldename und PIN einen eigenen Schlüssel. Du legst ihn beim Anbieter an und trägst ihn in GroupBanking ein.

| Dienst | Was Du brauchst |
| --- | --- |
| Stripe | Einen eingeschränkten Schlüssel (beginnt mit `rk_`), nur mit Leserechten. Du findest ihn im Stripe-Dashboard unter Entwickler › API-Schlüssel. |
| SumUp | Einen API-Schlüssel (beginnt mit `sup_sk_`) aus den Einstellungen für Entwickler. SumUp kennt keinen Schlüssel nur zum Lesen. GroupBanking fragt damit nur Umsätze ab. |
| Bitpanda | Einen API-Schlüssel mit den lesenden Bereichen `balance`, `transaction` und `trading`. Er gilt höchstens ein Jahr. |
| PayPal Geschäftskonto | Eine eigene App unter developer.paypal.com im Bereich „Live“, in der „Transaction Search“ eingeschaltet ist. In GroupBanking kommen Client-ID und Secret dieser App. |
| PayPal privat | Eine eigene Anwendung bei enablebanking.com, die mit Deinem PayPal-Konto verknüpft ist, und deren Schlüsseldatei. |

Zahlungen bei Stripe und SumUp stehen mit dem Betrag da, der bei Dir ankommt. Dahinter steht, wie hoch die Zahlung und die Gebühr waren.

<img src="Bilder/mac_stripe.png" width="1000" alt="Umsätze eines Stripe-Kontos, in jeder Zeile der Betrag nach Abzug der Gebühr">

### Konten in Gruppen ordnen

Links stehen Deine Konten in Gruppen. Mit Obergruppen trennst Du zum Beispiel „Privat“ und „Geschäftlich“. Jede Gruppe und jede Obergruppe zeigt ihre eigene Summe. Eine Summe über alles gibt es nicht, so vermischen sich privates und geschäftliches Geld nicht.

<img src="Bilder/mac_konto.png" width="1000" alt="Kontenliste mit Gruppen links, rechts die Umsätze eines Kontos">

| Du möchtest | So geht es |
| --- | --- |
| Eine Gruppe anlegen | Unten auf „Neue Gruppe“ klicken |
| Ein Konto in eine Gruppe legen | Das Konto auf die Gruppe ziehen |
| Gruppen zusammenfassen | „Neue Obergruppe …“ anlegen, etwa „Privat“ und „Geschäftlich“, und die Gruppen daraufziehen |
| Die Reihenfolge ändern | Ziehen, oder Einstellungen › Gruppierung |
| Eine Gruppe umbenennen oder färben | Das Menü der Gruppe (drei Punkte) |
| Ein Konto umbenennen oder sein Logo ändern | Rechtsklick auf das Konto |
| Eine Summe ausblenden | Einstellungen › Summen |

Löschst Du eine Gruppe, bleiben ihre Konten erhalten.

<img src="Bilder/mac_einstellungen.png" width="800" alt="Einstellungen, Seite Gruppierung mit Obergruppen, Gruppen und Konten">

### Umsätze lesen

Klicke auf ein Konto, dann erscheinen rechts seine Umsätze. Ein Klick auf einen Umsatz öffnet die Einzelheiten und markiert ihn als gelesen. Vorgemerkte Umsätze stehen oben und tragen eine Uhr.

Neue Umsätze haben einen blauen Punkt. Unter „Ungelesene Umsätze“ stehen sie für alle Konten in einer Liste, jeder mit dem Logo seiner Bank. Die zwei blauen Haken markieren alle als gelesen.

<img src="Bilder/mac_ungelesen.png" width="1000" alt="Liste der ungelesenen Umsätze aus allen Konten mit dem Logo der Bank">

Das Suchfeld oben rechts sucht in diesem Konto oder in allen Konten.

Mit den Pfeiltasten gehst Du durch die Konten. Hast Du einen Umsatz gewählt, blättern sie durch die Umsätze. Escape schließt die Einzelheiten.

### Konten abrufen

- **„Alle abrufen“** (⌘R) holt neue Umsätze für alle Konten, die an der Reihe sind.
- **„Konto abrufen“** holt sie für das gewählte Konto, und zwar immer.

Wie oft ein Zugang bei „Alle abrufen“ mitläuft, stellst Du in den Einstellungen beim Zugang ein, von „Jedes Mal“ bis „Einmal im Monat“. Einzelne Konten können einen eigenen Abstand haben.

Unter Einstellungen › Abruf kannst Du „Im Hintergrund abrufen“ einschalten. Dann holt GroupBanking die Umsätze von selbst, solange die App läuft, höchstens einmal in der Stunde. Zugänge, die eine PIN oder eine Freigabe verlangen, bleiben dabei aus.

### Ältere Umsätze

- **Von der Bank:** Klicke beim Bankzugang auf „Ältere Umsätze holen“. Die Bank liefert dann alles, was sie herausgibt, und verlangt dafür meist eine Freigabe.
- **Aus einer Datei:** Klicke beim Konto auf „Umsätze importieren …“. GroupBanking liest CSV-Dateien aus anderen Banking-Programmen sowie CAMT und MT940. Zuerst siehst Du in einem Probelauf, was neu ist. Umsätze, die schon da sind, werden nicht doppelt übernommen.

### Überweisen

<img src="Bilder/mac_ueberweisung.png" width="1000" alt="Ausgefülltes Überweisungsformular">

1. Klicke auf „Überweisen“.
2. Fülle das Formular aus oder ziehe eine Rechnung oder einen QR-Code auf das Fenster. GroupBanking liest die Angaben auf Deinem Mac aus.
3. Klicke auf „Weiter“ und prüfe alle Angaben.
4. Klicke auf „Jetzt überweisen“ und gib den Auftrag bei Deiner Bank frei.

Passt der Name des Empfängers nicht zur IBAN, zeigt GroupBanking die Rückmeldung der Bank und fragt, ob Du trotzdem senden möchtest.

| Meldung | Bedeutung |
| --- | --- |
| Die Bank hat die Überweisung angenommen. | Erledigt. |
| Echtzeitüberweisung nicht möglich | Es wurde nichts ausgeführt. Du kannst den Auftrag als normale Überweisung senden. |
| Unklar, ob die Überweisung ausgeführt wurde. | Sieh erst auf dem Konto nach, bevor Du noch einmal überweist. GroupBanking sendet nichts von selbst erneut. |

Eine Überweisung kann auch aus einem Link oder von einem KI-Assistenten kommen, siehe „Überweisung per Link“ und „KI-Zugriff“. Das Formular ist dann schon ausgefüllt. Prüfen und freigeben musst Du immer selbst.

Geld zurückschicken: Rechtsklick auf einen Eingang, dann „Zurücküberweisung“. Das Formular ist dann schon ausgefüllt.

### Kredite

GroupBanking zeigt Kredite, die Deine Bank mitliefert, und Kredite ohne Online-Zugang.

<img src="Bilder/mac_kredit.png" width="1000" alt="Kredit mit Restschuld, Tilgung und Zinsen">

Für einen Kredit ohne Online-Zugang wählst Du beim Hinzufügen „Konto ohne Online-Zugang“ und trägst die Restschuld mit ihrem Stichtag ein, dazu auf Wunsch die Kreditsumme und den Zinssatz. Unter „Rate erkennen an“ steht ein Wort oder eine Nummer aus der Abbuchung, zum Beispiel die Darlehensnummer. GroupBanking findet die Raten dann auf Deinem Girokonto und senkt die Restschuld um die Tilgung.

Frühere Zinssätze trägst Du in den Angaben zum Kredit ein, bei Krediten von der Bank auch Sondertilgungen. Hast Du bei einem Kredit ohne Online-Zugang zusätzlich getilgt, trage die neue Restschuld mit ihrem Stichtag ein. Die berechneten Werte können vom Auszug Deiner Bank abweichen. Maßgeblich ist der Auszug.

### Kontoauszüge

Öffne das Konto unter Einstellungen › Konten. Im Abschnitt „Kontoauszüge“ stellst Du ein, ob GroupBanking die Auszüge beim Abruf mitholt und in welchem Ordner sie liegen sollen. Die PDF-Dateien heißen dann zum Beispiel `2026_12_01_Girokonto.pdf`. Auf Wunsch legt die App sie in Jahresordner.

Nicht jede Bank bietet Auszüge zum Abruf an.

### Umsätze exportieren

„Ablage › Umsätze exportieren …“ (⌘E) speichert die Liste, die Du gerade siehst, als CSV-Datei. Mit einem Rechtsklick auf ein Konto oder eine Gruppe exportierst Du alle Umsätze davon.

### Überweisung per Link

Ein Link kann das Überweisungsfenster ausgefüllt öffnen, zum Beispiel aus Deinem eigenen Rechnungsprogramm. Senden kann er nichts: Du prüfst die Angaben und gibst bei Deiner Bank frei.

Einschalten: Einstellungen › Sicherheit › „Überweisungslinks annehmen“. Jede Website kann so einen Link setzen, deshalb ist das zuerst aus.

```
groupbanking://ueberweisung?name=Erika%20Muster&iban=DE89370400440532013000&betrag=12.34&zweck=Rechnung%2017
```

| Angabe | Regel |
| --- | --- |
| `name` | Empfänger, höchstens 70 Zeichen |
| `iban` | Ohne Leerzeichen |
| `betrag` | Euro mit Punkt und zwei Nachkommastellen |
| `zweck` | Darf fehlen, höchstens 140 Zeichen |
| `von` | Darf fehlen, IBAN des Absenderkontos |

Leerzeichen und Sonderzeichen werden kodiert, ein Leerzeichen zum Beispiel als `%20`.

### KI-Zugriff

Ein Assistent wie Claude kann Konten lesen und Überweisungen vorbereiten, wenn Du das erlaubst. Zuerst ist alles aus.

1. Schalte unter Einstellungen › KI-Zugriff den Zugriff ein.
2. Wähle, welche Konten und welche Angaben der Assistent sehen darf.
3. Erzeuge einen Zugangsschlüssel und kopiere den Befehl für Claude Code oder den Eintrag für einen anderen Assistenten.

Der Zugriff geht nur, solange GroupBanking läuft und entsperrt ist. Zugangsdaten und PINs sieht der Assistent nie. Was er liest, kann er an seinen Cloud-Dienst übertragen. Gib deshalb nur frei, was er wirklich braucht.

Überweisungen kann er nur vorbereiten, wenn Du das zusätzlich einschaltest. Gesendet wird erst, wenn Du selbst prüfst und bei Deiner Bank freigibst.

### Mehrere Macs

Mit „Über iCloud abgleichen“ (Einstellungen › Sicherheit, zuerst eingeschaltet) haben Deine Macs dieselben Zugänge, Konten, Gruppen und Umsätze. Jeder Mac legt dafür eine verschlüsselte Kopie in Deiner iCloud ab. Eine Änderung kommt meist nach einigen Minuten an, mit „Jetzt abgleichen“ geht es sofort los.

### Wo Deine Daten liegen

Konten, Umsätze und gespeicherte PINs liegen verschlüsselt auf Deinem Mac und, wenn der Abgleich an ist, in Deiner iCloud. Ein Konto bei uns gibt es nicht. GroupBanking spricht direkt mit Deinen Banken und den Diensten, die Du einrichtest.

Für Logos fragt die App bei DuckDuckGo nach der Website eines Händlers oder einer Bank und im App Store von Apple nach dem Namen der Bank. Suchst Du ein Symbol selbst, geht Dein Suchbegriff an Apple. Beträge und Kontonummern gehen nie mit. Abschalten kannst Du die Logos unter Einstellungen › Darstellung.

### Dank und Lizenz

GroupBanking baut auf GiroCrab auf. Ohne die Arbeit von Dr. Prinz und allen Mitwirkenden gäbe es diese App nicht. Vielen Dank!

GroupBanking ist freie Software unter der GPL-3.0. Den Quellcode findest Du auf [GitHub](https://github.com/drdingens/GroupBanking), GiroCrab [ebenso](https://github.com/GiroCrab/GiroCrab). Den Lizenztext zeigt die App unter Einstellungen › Über.
