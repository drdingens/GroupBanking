<p align="center"><img src="App/Startsymbol.png" width="128" alt="App-Symbol von GroupBanking"></p>

<h1 align="center">GroupBanking</h1>

<p align="center"><strong>Deine Konten, nach Gruppen geordnet.</strong><br>
Banking für den Mac: Girokonten, Karten, PayPal, Stripe, SumUp und Kredite in einem Fenster, sortiert, wie Du es brauchst.</p>

<p align="center"><a href="Doku/HANDBUCH.md">Handbuch</a> · <a href="https://bodhranlabs.com">bodhránlabs</a> · <a href="#english">English</a></p>

<img src="Doku/Bilder/mac_konto.png" alt="Links die Konten in Gruppen mit ihrer Summe, rechts die Umsätze eines Kontos">

<p align="center"><sub>Alle Bilder zeigen erfundene Konten.</sub></p>

## Was die App kann

- **Gruppen statt Gesamtsumme.** Alltag, Sparen, Geschäft: Jede Gruppe zeigt, was dort da ist.
- **Neues auf einen Blick.** Alle ungelesenen Umsätze in einer Liste, mit dem Logo der Bank.
- **Überweisen ohne Abtippen.** Rechnung oder QR-Code ins Fenster ziehen, prüfen, bei Deiner Bank freigeben.
- **Kredite im Blick.** Restschuld, Tilgung und Zinsen, auch ohne Online-Zugang.
- **Kontoauszüge abgelegt.** Bietet Deine Bank sie zum Abruf an, landen sie als PDF im Ordner Deiner Wahl.
- **Überweisung per Link.** Ein Link aus Deinem eigenen Werkzeug füllt die Überweisung aus. Senden kannst nur Du.
- **KI-Zugriff, wenn Du willst.** Ein Assistent wie Claude liest nur Konten, die Du freigibst. Ab Werk ist das aus.
- **Deine Daten bleiben bei Dir.** Verschlüsselt auf Deinem Mac, Abgleich über Deine iCloud. Kein Konto bei uns, keine Werbung.

## Stripe und SumUp, neben Deinen Bankkonten

Du nimmst Geld über Stripe oder SumUp ein? GroupBanking zeigt beide wie ein Konto: Guthaben, Zahlungen, Gebühren,
Erstattungen und Auszahlungen. PayPal-Geschäftskonten gehen genauso.

- **Was wirklich ankommt.** Jede Zeile zeigt den Betrag nach Abzug der Gebühr, dahinter die Zahlung und die Gebühr.
- **Auszahlungen im Blick.** Du siehst, was schon auf Dein Bankkonto unterwegs ist und was noch bei Stripe oder SumUp liegt.
- **Es wird nur gelesen.** GroupBanking ruft dort nur Umsätze ab. Bei Stripe genügt ein Schlüssel nur mit Leserechten.

<img src="Doku/Bilder/mac_stripe.png" alt="Umsätze bei Stripe, in jeder Zeile der Betrag nach Abzug der Gebühr">

## Mehr Bilder

<table>
<tr>
<td width="50%"><img src="Doku/Bilder/mac_ungelesen.png" alt="Ungelesene Umsätze aus allen Konten"></td>
<td width="50%"><img src="Doku/Bilder/mac_ueberweisung.png" alt="Ausgefülltes Überweisungsformular"></td>
</tr>
<tr>
<td><img src="Doku/Bilder/mac_kredit.png" alt="Kredit mit Restschuld, Tilgung und Zinsen"></td>
<td><img src="Doku/Bilder/mac_einstellungen.png" alt="Einstellungen, Seite Gruppierung"></td>
</tr>
</table>

## Danke, GiroCrab

GroupBanking baut auf [GiroCrab](https://github.com/GiroCrab/GiroCrab) auf. Ohne die Arbeit von Dr. Prinz und allen
Mitwirkenden gäbe es diese App nicht. Vielen Dank!

Von GiroCrab kommt der Kern: der verschlüsselte Tresor, die Anbindung der Banken, Überweisungen und das
Zusammenführen der Daten. Die Oberfläche, die Gruppenansicht, der Abgleich über iCloud und die Einstellungen sind
eigene Teile. Unsere Änderungen am Kern stehen im
[Zweig `groupbanking`](https://github.com/drdingens/GiroCrab/tree/groupbanking) unserer Abzweigung. Was auch für
andere nützlich ist, reichen wir bei GiroCrab ein.

Suchst Du eine Banking-App mit deutlich mehr Funktionen und für mehr Systeme? Dann sieh Dir GiroCrab an.

## Laden

Die fertige App für den Mac gibt es demnächst auf [bodhranlabs.com](https://bodhranlabs.com). Sie braucht einen Mac mit
Apple-Chip und macOS 26. Eine iPhone-Fassung ist in Vorbereitung.

## Selbst bauen

Du brauchst Xcode 26 oder neuer, [XcodeGen](https://github.com/yonaskolb/XcodeGen) und Rust über
[rustup](https://rustup.rs).

```sh
git clone --recurse-submodules https://github.com/drdingens/GroupBanking.git
cd GroupBanking
(cd vendor/GiroCrab && ./build-xcframework.sh --macos-only)
echo 'FINTS_PRODUKTNUMMER = <Deine Nummer>' > Config/Geheim.xcconfig
xcodegen generate
open GroupBanking.xcodeproj
```

- **FinTS-Produktnummer:** Für den Abruf bei Banken braucht jede App eine eigene Nummer. Du bekommst sie kostenlos über
  [fints.org](https://www.fints.org/de/hersteller/produktregistrierung). Ohne Nummer startet die App, ruft aber nichts
  per FinTS ab. Checke die Datei nie ein, sie steht in `.gitignore`.
- **Signatur:** Trage in `project.yml` Dein eigenes Team und eine eigene Kennung ein. Der Abgleich über iCloud braucht
  außerdem einen eigenen iCloud-Behälter (`App/GroupBanking.entitlements`, `App/Abgleich.swift`).
- **Ansehen ohne Bankzugang:** Das Ziel `GroupBankingDemo` startet mit erfundenen Konten.

## Fehler und Sicherheit

Fehler meldest Du über die [Issues](https://github.com/drdingens/GroupBanking/issues). Bitte keine echten Kontodaten,
PINs oder Schlüssel hineinschreiben. Sicherheitslücken schickst Du an <support@bodhranlabs.com> und nicht als Issue.

## Lizenz

GroupBanking ist freie Software unter der [GPL-3.0](LICENSE). Du darfst sie nutzen, weitergeben und ändern. Sie kommt
ohne Gewährleistung, soweit das Gesetz es zulässt. Die Lizenzen der verwendeten Bibliotheken stehen in
[`THIRD_PARTY_NOTICES.md`](https://github.com/drdingens/GiroCrab/blob/groupbanking/THIRD_PARTY_NOTICES.md).

© 2026 Dr. Rolf Wagels (bodhránlabs) und die Mitwirkenden von GiroCrab. Die genannten Marken gehören ihren Inhabern.
GroupBanking ist unabhängig von diesen Anbietern.

## English

GroupBanking is a banking app for the Mac that sorts your accounts into groups. It connects directly to banks in Germany
(FinTS) and to PayPal, Stripe, SumUp and Bitpanda. The app and its manual are in German.

It is built on [GiroCrab](https://github.com/GiroCrab/GiroCrab). Without the work of Dr. Prinz and all contributors, this
app would not exist. Thank you! GroupBanking is free software under the [GPL-3.0](LICENSE).
