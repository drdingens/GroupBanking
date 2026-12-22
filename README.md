<p align="center"><img src="App/Startsymbol.png" width="128" alt="App-Symbol von GroupBanking"></p>

<h1 align="center">GroupBanking</h1>

<p align="center"><strong>Deine Konten, nach Gruppen geordnet.</strong><br>
Banking für den Mac: Privat und Geschäft sauber getrennt, von Girokonto und Karte bis PayPal, Stripe und SumUp.</p>

<p align="center"><a href="Doku/HANDBUCH.md">Handbuch</a> · <a href="Doku/BANKEN.md">Unterstützte Banken</a> · <a href="https://bodhranlabs.com">bodhránlabs</a> · <a href="#english">English</a></p>

<img src="Doku/Bilder/mac_konto.png" alt="Links die Konten in Gruppen mit ihrer Summe, rechts die Umsätze eines Kontos">

<p align="center"><sub>Alle Bilder zeigen erfundene Konten.</sub></p>

## Privat und Geschäft, sauber getrennt

Du legst Obergruppen an, etwa „Privat“ und „Geschäftlich“, und darunter Gruppen wie Alltag, Sparen oder Dein Laden. Jede
zeigt ihre eigene Summe. Eine Summe über alles gibt es nicht, so vermischt sich nichts. Alle ungelesenen Umsätze stehen
in einer Liste, mit dem Logo der Bank.

<img src="Doku/Bilder/mac_ungelesen.png" alt="Ungelesene Umsätze aus allen Konten mit dem Logo der Bank">

## Überweisen, wie es gerade passt

Abtippen musst Du fast nie. Gesendet wird erst, wenn Du die Angaben geprüft und bei Deiner Bank freigegeben hast.

- **Per Scan.** Rechnung als PDF oder Bild ins Fenster ziehen. Die Angaben werden auf Deinem Mac ausgelesen.
- **Per Code.** Den QR-Code (GiroCode) einer Rechnung einlesen.
- **Per Link.** Ein Link aus Deinem Shop oder Rechnungsprogramm öffnet die ausgefüllte Überweisung.
- **Per KI.** Ein Assistent wie Claude bereitet die Überweisung vor. Ab Werk ist das aus.
- **Zurück mit einem Klick.** Aus einem Eingang mit IBAN wird eine Zurücküberweisung.
- **Sofort oder später.** Als Echtzeitüberweisung oder zu einem festen Termin.

<img src="Doku/Bilder/mac_ueberweisung.png" alt="Ausgefülltes Überweisungsformular">

## Stripe und SumUp, neben Deinen Bankkonten

Du nimmst Geld über Stripe oder SumUp ein? GroupBanking zeigt beide wie ein Konto: Guthaben, Zahlungen, Gebühren,
Erstattungen und Auszahlungen. PayPal-Geschäftskonten gehen genauso.

- **Was wirklich ankommt.** Jede Zeile zeigt den Betrag nach Abzug der Gebühr, dahinter die Zahlung und die Gebühr.
- **Auszahlungen im Blick.** Du siehst, was schon auf Dein Bankkonto unterwegs ist und was noch bei Stripe oder SumUp liegt.
- **Direkt angebunden.** Mit Deinem eigenen Schlüssel, ohne Umweg über einen weiteren Dienst.

<img src="Doku/Bilder/mac_stripe.png" alt="Umsätze bei Stripe, in jeder Zeile der Betrag nach Abzug der Gebühr">

## Kredite, Auszüge und alte Umsätze

- **Kredite im Blick.** Restschuld, Tilgung und Zinsen, auch ohne Online-Zugang.
- **Kontoauszüge abgelegt.** Bietet Deine Bank sie zum Abruf an, landen sie als PDF im Ordner Deiner Wahl.
- **Alte Umsätze mitnehmen.** Import aus anderen Banking-Programmen (CSV) sowie CAMT und MT940, ohne doppelte Buchungen.
- **Alles wieder heraus.** Export als CSV-Datei für ein Konto, eine Gruppe oder eine Suche.

<img src="Doku/Bilder/mac_kredit.png" alt="Kredit mit Restschuld, Tilgung und Zinsen">

## Unterstützte Banken

Bei uns im Einsatz: Postbank, comdirect, Consorsbank, apoBank, DKB, Miles & More, GenialCard, PayPal, Stripe, SumUp und
Bitpanda. Sparkassen, Volksbanken und viele weitere Banken in Deutschland sollten über FinTS gehen.
[Zur Liste](Doku/BANKEN.md)

## Deine Daten bleiben bei Dir

- Verschlüsselt auf Deinem Mac, Abgleich über Deine iCloud.
- Kein Konto bei uns, keine Werbung.
- Ein KI-Assistent sieht nur Konten, die Du freigibst. Ab Werk ist der Zugriff aus.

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

GroupBanking is a banking app for the Mac that keeps private and business accounts apart. It connects directly to banks in Germany
(FinTS) and to PayPal, Stripe, SumUp and Bitpanda. The app and its manual are in German.

It is built on [GiroCrab](https://github.com/GiroCrab/GiroCrab). Without the work of Dr. Prinz and all contributors, this
app would not exist. Thank you! GroupBanking is free software under the [GPL-3.0](LICENSE).
