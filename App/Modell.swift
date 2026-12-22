import SwiftUI
import GiroCrabCore

/// Zustand der App: Tresor, Gruppen mit Konten, Buchungen des gewählten Kontos und der laufende Abruf.
@MainActor @Observable
final class Modell {
    private(set) var tresor: Vault?
    private(set) var gruppen: [UserGroup] = []
    private(set) var zugaenge: [BankConnection] = []
    private(set) var buchungen: [Booking] = []
    /// Stripe und SumUp: Gebühr nicht als eigene Zeile, sondern in der Zeile der Zahlung (nur Anzeige, die Buchungen bleiben getrennt).
    var stripeEineZeile = UserDefaults.standard.object(forKey: "stripe.eineZeile") as? Bool ?? true {
        didSet {
            guard stripeEineZeile != oldValue else { return }
            UserDefaults.standard.set(stripeEineZeile, forKey: "stripe.eineZeile")
            buchungenLaden(); ungelesenZaehlen(); abgleich?.anstossen()
        }
    }
    /// Zahlung → ihre ausgeblendete Gebührenbuchung.
    private(set) var stripeGebuehr: [Int64: Booking] = [:]
    /// PayPal (direkte Anbindung): Einzüge vom Bankkonto oder von der Karte, die einen Kauf decken, nicht als eigene Zeile zeigen.
    var paypalEinzuegeAus = UserDefaults.standard.object(forKey: "paypal.einzuegeAus") as? Bool ?? true {
        didSet {
            guard paypalEinzuegeAus != oldValue else { return }
            UserDefaults.standard.set(paypalEinzuegeAus, forKey: "paypal.einzuegeAus")
            buchungenLaden(); ungelesenZaehlen(); abgleich?.anstossen()
        }
    }
    /// Einzug → Name der Zahlung, die er deckt (leer, wenn keine in der Liste steht).
    private(set) var paypalEinzugFuer: [Int64: String] = [:]
    /// Zahlung → ihr ausgeblendeter Einzug: wird mit ihr gelesen oder ungelesen.
    private var paypalEinzugVon: [Int64: Int64] = [:]
    private static let einzugTexte = ["Übertrag vom Bankkonto": "Einzug vom Bankkonto", "Einzug vom Bankkonto": "Einzug vom Bankkonto",
                                      "Kartenvorgang": "Einzug von der Karte", "Einzug von der Karte": "Einzug von der Karte"]
    private var paypalKonten: Set<Int64> {
        let z = Set(zugaenge.filter { $0.connector == .payPal }.map(\.id))
        return Set(alleKonten.filter { $0.connectionId.map(z.contains) ?? false }.map(\.id))
    }
    private static func istEinzug(_ b: Booking, _ konten: Set<Int64>) -> Bool {
        konten.contains(b.accountId) && b.counterparty.isEmpty && b.amountCents > 0 && einzugTexte[b.bookingText] != nil
    }
    /// Beschriftung eines PayPal-Einzugs; nil bei jeder anderen Buchung.
    func einzugName(_ b: Booking) -> String? { paypalEinzugFuer[b.id] != nil ? Self.einzugTexte[b.bookingText] : nil }
    /// Ordnet jedem Einzug die Zahlung desselben Tages zu, die er deckt: gleicher Artikeltext, Betrag höchstens der
    /// der Zahlung. Ein gleich hoher Betrag geht vor; bleibt mehr als eine Zahlung übrig, wird nichts zugeordnet.
    /// Ohne Artikeltext zählt nur eine einzige Zahlung mit genau diesem Betrag.
    private static func einzugPaare(_ liste: [Booking], _ konten: Set<Int64>) -> [(einzug: Booking, zahlung: Booking?)] {
        guard !konten.isEmpty else { return [] }
        var vergeben = Set<Int64>()
        // Zahlungen je Konto und Tag vorsortiert: jede Suche ist ein Nachschlagen statt eines Durchlaufs.
        var tag: [String: [Booking]] = [:]
        for z in liste where z.amountCents < 0 && !z.counterparty.isEmpty && konten.contains(z.accountId) {
            tag["\(z.accountId)|\(z.bookingDate.prefix(10))", default: []].append(z)
        }
        return liste.filter { istEinzug($0, konten) }.map { e in
            let moeglich = (tag["\(e.accountId)|\(e.bookingDate.prefix(10))"] ?? []).filter { z in
                -z.amountCents >= e.amountCents && !vergeben.contains(z.id)
                    && (e.purpose.isEmpty || z.purpose.hasPrefix(e.purpose))
            }
            let genau = moeglich.filter { -$0.amountCents == e.amountCents }
            let z: Booking? = genau.count == 1 ? genau[0] : (e.purpose.isEmpty || !genau.isEmpty ? nil : (moeglich.count == 1 ? moeglich[0] : nil))
            if let z { vergeben.insert(z.id) }
            return (e, z)
        }
    }
    /// Währungsumrechnung im Euro-Konto: Name aus dem Artikeltext, darunter die Zahlung im Fremdwährungskonto.
    private(set) var paypalUmrechnung: [Int64: (name: String, dazu: String)] = [:]
    /// „[SETAPP] 1x Setapp“ wird „Setapp“: vorangestellte Kennung in Klammern und Stückzahl fallen weg.
    private static func artikelName(_ text: String) -> String {
        var s = text.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
        for muster in [#"^\s*\[[^\]]*\]\s*"#, #"^\d+\s*[x×]\s+"#] {
            if let r = s.range(of: muster, options: [.regularExpression, .caseInsensitive]) { s.removeSubrange(r) }
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
    private func umrechnungenOrdnen(_ konten: Set<Int64>) {
        paypalUmrechnung = [:]
        let zeilen = buchungen.filter { konten.contains($0.accountId) && $0.counterparty.isEmpty && $0.amountCents < 0 && $0.bookingText == "Währungsumrechnung" }
        guard !zeilen.isEmpty, let tresor else { return }
        var fremd: [Int64: [Booking]] = [:]   // Konto der Umrechnung → Buchungen der anderen Währungskonten desselben Zugangs
        var vergeben = Set<Int64>()
        for b in zeilen {
            if fremd[b.accountId] == nil {
                let zugang = alleKonten.first { $0.id == b.accountId }?.connectionId
                let andere = alleKonten.filter { $0.connectionId == zugang && $0.id != b.accountId }.map(\.id)
                fremd[b.accountId] = andere.isEmpty ? [] : alleBuchungen(andere, gelesen: nil, ab: zeilen.map { String($0.bookingDate.prefix(10)) }.min())
            }
            // Nur eine Zahlung in anderer Währung, die noch keiner Umrechnung gehört; mehrdeutig heißt keine.
            let moeglich = (fremd[b.accountId] ?? []).filter { z in
                z.amountCents < 0 && !z.counterparty.isEmpty && z.bookingDate.prefix(10) == b.bookingDate.prefix(10)
                    && z.currency != b.currency && !vergeben.contains(z.id)
                    && (b.purpose.isEmpty || z.purpose.hasPrefix(b.purpose))
            }
            let z = moeglich.count == 1 ? moeglich[0] : nil
            if let z { vergeben.insert(z.id) }
            let artikel = Self.artikelName(b.purpose)
            let haendler = z.map { $0.merchantName.isEmpty ? $0.counterparty : $0.merchantName } ?? ""
            let name = !artikel.isEmpty ? artikel : (!haendler.isEmpty ? haendler : b.bookingText)
            var dazu = "Währungsumrechnung"
            if let z { dazu = "\(Format.betrag(-z.amountCents, z.currency)) an \(haendler) · Währungsumrechnung" }
            paypalUmrechnung[b.id] = (name, dazu)
        }
    }
    private func paypalOrdnen() {
        paypalEinzugFuer = [:]; paypalEinzugVon = [:]
        let konten = paypalKonten
        umrechnungenOrdnen(konten)
        // Paare aus allen Buchungen der gezeigten PayPal-Konten, nicht nur aus den Treffern einer Suche:
        // Sonst bliebe beim Lesen einer gefundenen Zahlung ihr Einzug ungelesen.
        let gezeigt = Array(Set(buchungen.map(\.accountId)).intersection(konten))
        guard !gezeigt.isEmpty else { return }
        // Einzug und Zahlung stehen am selben Tag: Es reichen die Buchungen ab dem ältesten gezeigten Tag.
        let ab = buchungen.filter { konten.contains($0.accountId) }.map { String($0.bookingDate.prefix(10)) }.min()
        let paare = Self.einzugPaare(alleBuchungen(gezeigt, gelesen: nil, ab: ab), konten)
        guard !paare.isEmpty else { return }
        let sichtbar = Set(buchungen.map(\.id))
        for p in paare where sichtbar.contains(p.einzug.id) || p.zahlung.map({ sichtbar.contains($0.id) }) == true {
            paypalEinzugFuer[p.einzug.id] = p.zahlung.map { $0.merchantName.isEmpty ? $0.counterparty : $0.merchantName } ?? ""
            if paypalEinzuegeAus, let z = p.zahlung { paypalEinzugVon[z.id] = p.einzug.id }
        }
        // Ausgeblendet wird nur ein Einzug, der einer Zahlung sicher zugeordnet ist (keine Aufladung ohne Kauf).
        if paypalEinzuegeAus {
            let weg = Set(paare.filter { $0.zahlung != nil }.map(\.einzug.id))
            if !weg.isEmpty { buchungen.removeAll { weg.contains($0.id) } }
        }
    }

    /// Alle Buchungen der Konten, Seite für Seite (der Kern liefert höchstens 1000 auf einmal).
    private func alleBuchungen(_ konten: [Int64], gelesen: Bool?, ab: String? = nil) -> [Booking] {
        guard let tresor else { return [] }
        var alle: [Booking] = []
        var f = filter(konten: konten, suche: nil, gelesen: gelesen, salden: false)
        f.dateFrom = ab
        while true {
            guard let seite = try? tresor.listTransactions(filter: f).transactions else { break }
            alle += seite
            if seite.count < Int(f.limit) || alle.count >= 200_000 { break }
            f.offset += f.limit
        }
        return alle
    }
    /// Betrag der Zeile: bei zusammengelegter Stripe-Gebühr das Netto.
    func zeilenbetrag(_ b: Booking) -> Int64 { b.amountCents + (stripeGebuehr[b.id]?.amountCents ?? 0) }
    private static func istStripeGebuehr(_ b: Booking) -> Bool { (b.externalId.hasPrefix("stripe:") || b.externalId.hasPrefix("sumup:")) && b.externalId.hasSuffix(":fee") }
    /// Gebührenbuchungen, deren Zahlung in derselben Liste steht.
    private static func stripePaare(_ liste: [Booking]) -> [Int64: Booking] {
        #if DEMO
        // Demo-Buchungen haben keine Kennung des Anbieters: Gebühr und Zahlung stehen am selben Tag nebeneinander.
        var demo: [Int64: Booking] = [:]
        for (i, f) in liste.enumerated() where f.purpose == "Gebühr" && ["Stripe", "SumUp", "PayPal"].contains(f.counterparty) {
            for j in [i + 1, i - 1] where liste.indices.contains(j) {
                let z = liste[j]
                if z.amountCents > 0, z.bookingDate == f.bookingDate, demo[z.id] == nil { demo[z.id] = f; break }
            }
        }
        return demo
        #endif
        let g = Dictionary(liste.filter(istStripeGebuehr).map { ("\($0.accountId)|\($0.externalId.dropLast(4))", $0) }, uniquingKeysWith: { a, _ in a })
        guard !g.isEmpty else { return [:] }
        var paare: [Int64: Booking] = [:]
        for b in liste { if let f = g["\(b.accountId)|\(b.externalId)"] { paare[b.id] = f } }
        return paare
    }
    private func stripeZusammenlegen() {
        stripeGebuehr = stripeEineZeile ? Self.stripePaare(buchungen) : [:]
        guard !stripeGebuehr.isEmpty else { return }
        for (id, f) in stripeGebuehr {
            // Kontostand nach beiden Buchungen: der der Gebühr, wenn sie nach der Zahlung steht.
            if let sb = saldoDanach[id], let sf = saldoDanach[f.id], sf == sb + f.amountCents { saldoDanach[id] = sf }
        }
        let weg = Set(stripeGebuehr.values.map(\.id))
        buchungen.removeAll { weg.contains($0.id) }
    }
    var auswahl: Int64? { didSet { gewaehlteBuchung = nil; buchungenLaden() } }
    /// Eine Buchung zu öffnen markiert sie als gelesen.
    var gewaehlteBuchung: Int64? { didSet { if let id = gewaehlteBuchung, id != oldValue { gelesenSetzen([id], true, listeNeu: false) } } }
    /// Nur ungelesene Umsätze zeigen.
    var nurUngelesene = false { didSet { buchungenLaden() } }
    private(set) var ungelesen: [Int64: Int] = [:]
    /// Konten ohne Online-Zugang, die Buchungen von Hand annehmen.
    private(set) var manuell: Set<Int64> = []
    /// Von Hand geführte Kredite mit ihrem berechneten Stand, nach Konto.
    private(set) var kredite: [Int64: ManualLoan] = [:]
    /// Zählt jede Änderung an Kreditangaben hoch; die Kreditköpfe lesen ihn, damit sie sich danach neu zeichnen.
    private(set) var kreditStand = 0
    /// Zählt Änderungen an Auszügen und Ablageorten, damit die Einstellungen neu zeichnen.
    private(set) var auszugStand = 0
    /// Liste aller ungelesenen Umsätze über alle Konten.
    var alleUngelesenen = false { didSet { if alleUngelesenen != oldValue { gewaehlteBuchung = nil; buchungenLaden() } } }
    private(set) var ungelesenSumme: Int64 = 0
    var ungelesenGesamt: Int { ungelesen.values.reduce(0, +) }
    /// Die Zeile nennt das Konto, wenn die Liste über mehrere Konten geht.
    var kontoInZeile: Bool { globaleSuche || alleUngelesenen }
    var ueberweisungOffen = false
    /// Vorbelegung für das Überweisungsblatt (später auch von der KI-Schnittstelle).
    struct UeberweisungEntwurf { var konto: Int64?; var name = ""; var iban = ""; var betrag = ""; var zweck = ""; var vorbereitetVon = ""; var hinweis = ""; var ausLink = false }
    var ueberweisungEntwurf: UeberweisungEntwurf?
    /// Mac: offene Hauptfenster, ältestes zuerst. Nur das erste zeigt eine Überweisung.
    var hauptfenster: [UUID] = []
    /// Ein Entwurf aus einem Link, der kam, während schon ein Überweisungsfenster offen war: Das Fenster fragt, ob es ihn übernehmen soll.
    var linkWartet: UeberweisungEntwurf?

    /// Zurücküberweisung gibt es für Eingänge mit gültiger IBAN der Gegenseite auf einem Konto, das überweisen kann.
    func kannZurueckueberweisen(_ b: Booking) -> Bool {
        // Nur gebuchte Eingänge in Euro: Der Auftrag ist eine SEPA-Überweisung in Euro.
        b.amountCents > 0 && !b.isPending && b.currency.uppercased() == "EUR" && !b.counterparty.isEmpty
            && validateIban(iban: b.counterpartyIban.uppercased().filter { !$0.isWhitespace })
            && alleKonten.contains { $0.id == b.accountId && !$0.iban.isEmpty && $0.connectionId != nil }
    }

    /// Öffnet das Überweisungsblatt mit Absender, Empfänger, IBAN und Betrag des Eingangs. Gesendet wird nichts.
    func zurueckueberweisen(_ b: Booking) {
        guard kannZurueckueberweisen(b), !ueberweisungOffen else { return }
        let alt = b.purpose.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        ueberweisungEntwurf = UeberweisungEntwurf(
            konto: b.accountId, name: String(b.counterparty.prefix(70)),
            iban: b.counterpartyIban.uppercased().filter { !$0.isWhitespace },
            betrag: Ueberweisung.betragText(b.amountCents),
            zweck: String((alt.isEmpty ? "Rückzahlung" : "Rückzahlung: " + alt).prefix(140)),
            hinweis: "Zurücküberweisung eines Eingangs. Bitte Betrag und Verwendungszweck prüfen.")
        ueberweisungOffen = true
    }

    /// Datei mit Zahlungsdaten (PDF, Bild) lesen und das Überweisungsblatt vorbelegt öffnen.
    func ueberweisungAus(_ url: URL) {
        Task {
            guard let f = await Einlesen.datei(url) else {
                fehler = "In „\(url.lastPathComponent)“ wurden keine Zahlungsdaten gefunden."
                return
            }
            // Inzwischen ist eine Überweisung offen oder wartet: nichts überschreiben.
            guard !ueberweisungOffen, ueberweisungEntwurf == nil else {
                fehler = "Es ist schon eine Überweisung offen. Bitte sie erst abschließen und die Datei dann noch einmal hineinziehen."
                return
            }
            let d = f.details
            ueberweisungEntwurf = UeberweisungEntwurf(konto: nil, name: d.name ?? "", iban: d.iban ?? "",
                                                      betrag: d.amountCents.map(Ueberweisung.betragText) ?? "",
                                                      zweck: d.purpose ?? "", hinweis: f.hinweis)
            ueberweisungOffen = true
        }
    }
    /// iPhone: die Kontoansicht ist aufgeschoben.
    var kontoOffen = false
    /// Mac, Pfeiltasten: nächste oder vorige Buchung in der Reihenfolge der Anzeige (Vormerkungen zuerst, dann je Tag).
    func buchungWeiter(_ schritt: Int) {
        // Keine Buchung gewählt: Die Pfeiltasten gehen durch die Konten der Seitenleiste.
        if gewaehlteBuchung == nil, !alleUngelesenen {
            let konten = gruppen.flatMap(\.accounts).map(\.id)
            guard !konten.isEmpty else { return }
            guard let jetzt = auswahl, let i = konten.firstIndex(of: jetzt) else { auswahl = konten[0]; return }
            if konten.indices.contains(i + schritt) { auswahl = konten[i + schritt] }
            return
        }
        var schluessel: [String] = alleUngelesenen ? [] : [""]
        var je: [String: [Int64]] = [:]
        for b in buchungen {
            let t = b.isPending ? "" : String(b.bookingDate.prefix(10))
            if je[t] == nil, !schluessel.contains(t) { schluessel.append(t) }
            je[t, default: []].append(b.id)
        }
        let folge = schluessel.flatMap { je[$0] ?? [] }
        guard !folge.isEmpty else { return }
        guard let jetzt = gewaehlteBuchung, let i = folge.firstIndex(of: jetzt) else { gewaehlteBuchung = folge[0]; return }
        let neu = i + schritt
        // Mit der Tastatur ans Ende der geladenen Umsätze: die nächste Seite dazu.
        if neu >= folge.count - 1, mehrDa { mehrLaden() }
        if folge.indices.contains(neu) { gewaehlteBuchung = folge[neu] }
    }

    var buchungImDetail: Booking? { buchungen.first { $0.id == gewaehlteBuchung } }
    var suche = "" { didSet { buchungenLaden() } }
    /// Suche über alle Konten statt nur im gewählten.
    var sucheUeberall = false { didSet { buchungenLaden() } }
    var globaleSuche: Bool { sucheUeberall && !suche.isEmpty }
    /// Kontostand nach jeder Buchung (nur bei einem Konto, ohne Vormerkungen).
    private(set) var saldoDanach: [Int64: Int64] = [:]
    var fehler: String? {
        didSet { if fehler != nil, oldValue == nil { fehlerInEinstellungen = Plattform.einstellungenVorn } }
    }
    /// Mac: Abruf oder Hinweis wurde aus dem Einstellungsfenster ausgelöst und erscheint dort.
    private(set) var fehlerInEinstellungen = false

    /// Das Einstellungsfenster ist zu: Ein laufender Abruf und offene Hinweise erscheinen im Hauptfenster.
    func einstellungenGeschlossen() {
        abrufInEinstellungen = false
        fehlerInEinstellungen = false
    }
    private(set) var abrufInEinstellungen = false
    var zugeklappt: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "zugeklappt") ?? []) {
        didSet { UserDefaults.standard.set(Array(zugeklappt), forKey: "zugeklappt") }
    }

    // Laufender Abruf
    private(set) var abruf: Abrufstand? {
        didSet {
            #if os(macOS)
            // Mac: Ein Abruf-Blatt, das nach dem Ende des Abrufs als leerer Rahmen stehen bleibt, wird gezielt geschlossen.
            guard abruf == nil, oldValue != nil else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                guard self.abruf == nil else { return }
                for w in self.abrufFenster.allObjects where w.isVisible {
                    if let eltern = w.sheetParent { eltern.endSheet(w) } else { w.orderOut(nil) }
                }
            }
            #endif
        }
    }
    #if os(macOS)
    /// Fenster, in denen ein Abruf-Blatt gezeigt wurde (schwach gehalten).
    @ObservationIgnored let abrufFenster = NSHashTable<NSWindow>.weakObjects()
    #endif
    private(set) var eingabeArt: EingabeArt?
    private var eingabeFortsetzung: CheckedContinuation<String?, Never>?
    private var abbrechen = false

    struct Abrufstand {
        var bank: String
        var meldung: String
        var frage: Challenge?
        /// Anmeldeseite der Bank, die im Abruf-Fenster gezeigt wird.
        var browser: URL?
        /// Freigabe-Geräte der Bank, wenn eines gewählt werden soll.
        var geraete: [String] = []
        var ergebnisse: [String] = []
        var fertig = false
        /// Ein Konto des laufenden Zugangs, für das Logo im Abruf-Fenster.
        var konto: Account?
        /// Es gab eine Rückfrage (PIN, TAN, Gerät, Anmeldung).
        var gefragt = false
        var abgebrochen = false
        /// Ohne Rückfrage und ohne Fehler durchgelaufen: Das Fenster darf sich selbst schließen.
        var glatt: Bool {
            fertig && !gefragt && !abgebrochen && !ergebnisse.isEmpty && ergebnisse.allSatisfy { $0.hasSuffix("neue Buchungen") }
        }
    }
    enum EingabeArt { case pin, code, browser, geraet }

    var alleKonten: [Account] { gruppen.flatMap(\.accounts) }
    /// Konto zu einer Id, ohne eine neue Liste zu bauen (für Zeilen in kontoübergreifenden Listen).
    func konto(_ id: Int64) -> Account? {
        for g in gruppen { if let k = g.accounts.first(where: { $0.id == id }) { return k } }
        return nil
    }

    /// Obergruppen sind Gruppen der obersten Ebene mit diesem Symbol; sie tragen selbst keine Konten.
    /// Demo-Fassung für Bilder: Ihre Konten sind von Hand geführt, sollen aber wie Bankkonten aussehen.
    #if DEMO
    static let istDemo = true
    #else
    static let istDemo = false
    #endif
    static let oberSymbol = "square.stack"
    func istOber(_ g: UserGroup) -> Bool { g.sfSymbol == Self.oberSymbol && g.parentUuid == nil && !g.isUngrouped }
    var obergruppen: [UserGroup] { gruppen.filter(istOber) }
    /// Gruppen, die Konten tragen (ohne Obergruppen und ohne „Ohne Gruppe“).
    var kontoGruppen: [UserGroup] { gruppen.filter { !$0.isUngrouped && !istOber($0) } }
    func obergruppe(von g: UserGroup) -> UserGroup? { obergruppen.first { $0.uuid == g.parentUuid } }
    /// Oberste Ebene in ihrer Reihenfolge: Obergruppen und Gruppen ohne Obergruppe gemischt.
    var obersteEbene: [UserGroup] { gruppen.filter { !$0.isUngrouped && obergruppe(von: $0) == nil } }
    /// Eine Gruppe ohne Obergruppe, die auf den Block einer Obergruppe folgt, braucht eine Trennlinie davor.
    func brauchtLinie(_ g: UserGroup) -> Bool {
        guard !istOber(g), obergruppe(von: g) == nil, let i = gruppen.firstIndex(where: { $0.uuid == g.uuid }), i > 0 else { return false }
        let davor = gruppen[i - 1]
        return istOber(davor) || obergruppe(von: davor) != nil
    }
    func gruppen(in ober: UserGroup?) -> [UserGroup] {
        kontoGruppen.filter { obergruppe(von: $0)?.uuid == ober?.uuid }
    }

    // MARK: Summen je Gruppe
    /// Zählt hoch, wenn sich eine Summen-Einstellung ändert, damit die Ansichten neu zeichnen.
    var summenStand = 0
    /// Ob die Summe im Kopf der Gruppe oder Obergruppe steht. Obergruppen erben den früheren gemeinsamen Schalter.
    func summeZeigen(_ g: UserGroup) -> Bool {
        _ = summenStand
        let d = UserDefaults.standard
        if let w = d.object(forKey: "summe.\(g.uuid)") as? Bool { return w }
        return istOber(g) ? (d.object(forKey: "ober.summe") as? Bool ?? true) : true
    }
    func summeZeigenSetzen(_ g: UserGroup, _ an: Bool) {
        UserDefaults.standard.set(an, forKey: "summe.\(g.uuid)")
        summenStand += 1
        abgleich?.anstossen()
    }
    /// Ob die Gruppe in die Summe ihrer Obergruppe zählt.
    func eingerechnet(_ g: UserGroup) -> Bool {
        _ = summenStand
        return UserDefaults.standard.object(forKey: "einrechnen.\(g.uuid)") as? Bool ?? true
    }
    func eingerechnetSetzen(_ g: UserGroup, _ an: Bool) {
        UserDefaults.standard.set(an, forKey: "einrechnen.\(g.uuid)")
        summenStand += 1
        abgleich?.anstossen()
    }
    /// Gruppen einer Obergruppe, die nicht in ihre Summe zählen.
    func nichtEingerechnet(_ ober: UserGroup) -> [UserGroup] { gruppen(in: ober).filter { !eingerechnet($0) } }
    func oberSumme(_ ober: UserGroup) -> Int64 {
        nichtEingerechnet(ober).isEmpty ? ober.balanceCents
            : gruppen(in: ober).filter(eingerechnet).reduce(0) { $0 + $1.balanceCents }
    }
    var ausgewaehltesKonto: Account? { alleKonten.first { $0.id == auswahl } }
    var echteGruppen: [UserGroup] { gruppen.filter { !$0.isUngrouped } }

    // MARK: Laden

    func starten() {
        guard tresor == nil else { return }
        do {
            tresor = try Tresor.oeffnen()
            Plattform.temporaereAufraeumen()
            neuLaden()
            // Was schon geholt, aber noch nicht abgelegt ist (etwa nach neu gesetztem Ablageort).
            auszuegeAblegen()
            #if DEMO
            let ohneNummer = false
            #else
            let ohneNummer = Tresor.produktnummer == nil
            #endif
            if ohneNummer {
                fehler = "Die FinTS-Produktnummer fehlt in diesem Build. Abrufe sind erst möglich, wenn sie eingetragen ist."
            }
        } catch {
            fehler = "Der Tresor ließ sich nicht öffnen: \(beschreibung(error))"
        }
    }

    /// Seit dem letzten Abgleich hat sich hier etwas geändert: Das eigene Abbild muss neu geschrieben werden.
    /// Bleibt über einen Neustart erhalten, damit Änderungen ohne iCloud oder kurz vor dem Beenden nicht liegen bleiben.
    @ObservationIgnored var lokalGeaendert: Bool {
        get { UserDefaults.standard.bool(forKey: "abgleich.offen") }
        set { UserDefaults.standard.set(newValue, forKey: "abgleich.offen") }
    }
    @ObservationIgnored weak var abgleich: Abgleich?

    func neuLaden(vonAbgleich: Bool = false) {
        guard let tresor else { return }
        if !vonAbgleich {
            lokalGeaendert = true
            abgleich?.anstossen()
        }
        do {
            zugaenge = try tresor.listBankConnections()
            manuell = Set((try? tresor.listOfflineAccountIds()) ?? [])
            kredite = ((try? tresor.listManualLoans()) ?? []).reduce(into: [:]) { $0[$1.accountId] = $1 }
            let alle = try tresor.listUserGroups().filter { !$0.isUngrouped || !$0.accounts.isEmpty }
            // Anzeige: oberste Ebene (Obergruppen und Gruppen ohne Obergruppe) in frei gewählter Reihenfolge,
            // jede Obergruppe gefolgt von ihren Gruppen, zuletzt „Ohne Gruppe“.
            let ober = alle.filter { $0.sfSymbol == Self.oberSymbol && $0.parentUuid == nil && !$0.isUngrouped }
            let oberIds = Set(ober.map(\.uuid))
            let tragend = alle.filter { !$0.isUngrouped && !oberIds.contains($0.uuid) }
            let oben = alle.filter { !$0.isUngrouped && ($0.parentUuid.map { !oberIds.contains($0) } ?? true) }
            gruppen = oben.flatMap { g in oberIds.contains(g.uuid) ? [g] + tragend.filter { $0.parentUuid == g.uuid } : [g] }
                + alle.filter(\.isUngrouped)
            Account.ersatzKennungen.setzen(gruppen.flatMap(\.accounts)
                .filter { $0.iban.isEmpty && $0.accountNumber.isEmpty }
                .reduce(into: [:]) { d, k in
                    if let s = try? tresor.accountSyncKey(accountId: k.id), !s.isEmpty { d[k.id] = "x" + s.prefix(24) }
                })
            if auswahl == nil || ausgewaehltesKonto == nil { auswahl = alleKonten.first?.id }
            buchungenLaden()
            ungelesenZaehlen()
        } catch {
            fehler = beschreibung(error)
        }
    }

    private func ungelesenZaehlen() {
        guard let tresor else { ungelesen = [:]; return }
        var z: [Int64: Int] = [:]
        for k in alleKonten {
            if let n = try? tresor.countTransactions(filter: filter(konten: [k.id], suche: nil, gelesen: false, salden: false)), n > 0 {
                var zahl = Int(n)
                // Zusammengelegte Stripe-Gebühren zählen nicht als eigene ungelesene Zeile.
                let pp = paypalEinzuegeAus ? paypalKonten : []
                #if DEMO
                let stripe = stripeEineZeile
                #else
                let stripe = stripeEineZeile && [ConnectorKind.stripe, .sumUp].contains(k.connector)
                #endif
                if stripe || pp.contains(k.id) {
                    let liste = alleBuchungen([k.id], gelesen: false)
                    if stripe {
                        zahl -= Self.stripePaare(liste).count
                        zahl -= gebuehrenZuGelesenem(liste, konto: k.id)
                    }
                    // Ausgeblendete PayPal-Einzüge (einer Zahlung zugeordnet) zählen nicht als ungelesene Zeile.
                    if pp.contains(k.id) { zahl -= Self.einzugPaare(liste, pp).filter { $0.zahlung != nil }.count }
                }
                guard zahl > 0 else { continue }
                z[k.id] = zahl
            }
        }
        ungelesen = z
        if z.isEmpty { ungelesenSumme = 0 } else {
            let liste = alleBuchungen([], gelesen: false)
            let weg = paypalEinzuegeAus ? Set(Self.einzugPaare(liste, paypalKonten).filter { $0.zahlung != nil }.map(\.einzug.id)) : []
            ungelesenSumme = liste.filter { !weg.contains($0.id) }.reduce(0) { $0 + $1.amountCents }
        }
        if z.isEmpty, alleUngelesenen, buchungen.isEmpty { alleUngelesenen = false }
        Badge.setzen(ungelesenGesamt)
    }

    /// Stripe und SumUp liefern die Gebühr oft erst mit der Auszahlung, Tage nach der Zahlung. Ist die Zahlung
    /// dann schon gelesen, gilt die Gebühr gleich mit als gelesen: Sie steht in deren Zeile. Gibt die Zahl
    /// der so gelesenen Gebühren zurück.
    private func gebuehrenZuGelesenem(_ ungelesene: [Booking], konto: Int64) -> Int {
        guard let tresor else { return 0 }
        let offen = Set(ungelesene.map(\.externalId))
        let waisen = ungelesene.filter { Self.istStripeGebuehr($0) && !offen.contains(String($0.externalId.dropLast(4))) }
        guard let frueh = waisen.map({ String($0.bookingDate.prefix(10)) }).min() else { return 0 }
        // Zahlungen liegen vor ihrer Gebühr; 90 Tage zurück reichen für jede Auszahlung.
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        let ab = f.date(from: frueh).flatMap { Calendar.current.date(byAdding: .day, value: -90, to: $0) }.map(f.string) ?? frueh
        let gelesen = Set(alleBuchungen([konto], gelesen: true, ab: ab).map(\.externalId))
        let ids = waisen.filter { gelesen.contains(String($0.externalId.dropLast(4))) }.map(\.id)
        guard !ids.isEmpty else { return 0 }
        do { try tresor.setCheckedForIds(ids: ids, checked: true) } catch { return 0 }
        lokalGeaendert = true
        abgleich?.anstossen()
        let weg = Set(ids)
        rohMerken(weg, true)
        if nurUngelesene || alleUngelesenen { buchungen.removeAll { weg.contains($0.id) } }
        else { for i in buchungen.indices where weg.contains(buchungen[i].id) { buchungen[i].checked = true } }
        return ids.count
    }

    private func filter(konten: [Int64], suche: String?, gelesen: Bool?, salden: Bool) -> BookingFilter {
        BookingFilter(accountIds: konten, categoryId: nil, includeSubcategories: false,
                      uncategorizedOnly: false, search: suche,
                      dateFrom: nil, dateTo: nil, limit: 1000, offset: 0, scope: .all,
                      merchantKey: nil, direction: .all, checked: gelesen, wholeDays: false,
                      withBalances: salden)
    }

    // MARK: Export

    /// Umsätze als CSV (Semikolon, Dezimalkomma, für Excel und Numbers). `konten` leer heißt alle Konten.
    /// Dateiname „Name 2019-12-05 bis 2026-12-21.csv“.
    func umsaetzeExportieren(konten: [Int64], name: String, suche: String? = nil, gelesen: Bool? = nil) {
        guard let tresor else { return }
        let spalten = ExportCsvColumns(category: true, note: true, dailyBalance: false, runningBalance: false,
                                       iban: true, tags: true, valueDate: true, bank: konten.count != 1)
        let anfrage = BookingCsvRequest(filter: filter(konten: konten, suche: suche, gelesen: gelesen, salden: false),
                                        bookingIds: nil, direction: .all, columns: spalten,
                                        currentBalance: true, firstLineOnly: false, newestFirst: true)
        do {
            let datei = try tresor.exportBookingCsv(request: anfrage)
            guard datei.bookingCount > 0 else { fehler = "Hier gibt es keine Umsätze zum Exportieren."; return }
            if let f = Plattform.dateiWeitergeben(datei.text, name: Self.exportName(name, datei.filename)) { fehler = f }
        } catch { fehler = beschreibung(error) }
    }

    /// Die aktuelle Liste so, wie sie zu sehen ist: Konto oder Suche über alle, mit Suchbegriff und Filter.
    func listeExportieren() {
        guard let auswahl else { return }
        let ueberall = globaleSuche || alleUngelesenen
        let name = alleUngelesenen ? "Ungelesene Umsätze" : globaleSuche ? "Suche \(suche)" : (alleKonten.first { $0.id == auswahl }?.name ?? "Umsätze")
        umsaetzeExportieren(konten: ueberall ? [] : [auswahl], name: name, suche: suche.isEmpty ? nil : suche,
                            gelesen: nurUngelesene || alleUngelesenen ? false : nil)
    }

    static func exportName(_ name: String, _ kern: String) -> String {
        let sauber = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        let tage = kern.matches(of: /\d{4}-\d{2}-\d{2}/).map { String($0.output) }
        switch tage.count {
        case 0: return "\(sauber).csv"
        case 1: return "\(sauber) \(tage[0]).csv"
        default: return "\(sauber) \(tage[0]) bis \(tage[1]).csv"
        }
    }

    /// `listeNeu: false` lässt die Zeile stehen, auch wenn nur Ungelesene gezeigt werden.
    func gelesenSetzen(_ ids: [Int64], _ wert: Bool, listeNeu: Bool = true) {
        guard let tresor else { return }
        let noetig = ids.filter { id in buchungen.first { $0.id == id }.map { $0.checked != wert } ?? true }
        guard !noetig.isEmpty else { return }
        // Die ausgeblendete Gebühr wird mit ihrer Zahlung gelesen oder ungelesen.
        let alle = noetig + noetig.compactMap { stripeGebuehr[$0]?.id } + noetig.compactMap { paypalEinzugVon[$0] }
        do { try tresor.setCheckedForIds(ids: alle, checked: wert) } catch { fehler = beschreibung(error); return }
        rohMerken(Set(alle), wert)
        lokalGeaendert = true
        abgleich?.anstossen()
        if listeNeu { buchungenLaden() }
        else { for i in buchungen.indices where noetig.contains(buchungen[i].id) { buchungen[i].checked = wert } }
        ungelesenZaehlen()
    }

    /// Führt die Lesemarke in den geladenen Rohdaten nach, aus denen das Nachladen die Liste neu aufbaut.
    private func rohMerken(_ ids: Set<Int64>, _ wert: Bool) {
        for i in roh.indices where ids.contains(roh[i].id) { roh[i].checked = wert }
    }

    /// `nil` = alle Konten.
    func alleGelesen(_ konto: Int64?) {
        guard let tresor else { return }
        do { _ = try tresor.setCheckedForFilter(filter: filter(konten: konto.map { [$0] } ?? [], suche: nil, gelesen: false, salden: false), checked: true) }
        catch { fehler = beschreibung(error); return }
        lokalGeaendert = true
        abgleich?.anstossen()
        buchungenLaden()
        ungelesenZaehlen()
    }

    /// So viele Umsätze lädt die Liste zuerst; beim Scrollen ans Ende kommen jeweils so viele dazu.
    static let seite = 500
    /// Es gibt mehr Umsätze, als geladen sind.
    private(set) var mehrDa = false
    private var geladen = 0
    private var ladeSchluessel = ""
    /// Die geladenen Umsätze in der Reihenfolge des Kerns und ihre Kontostände; Nachladen hängt an.
    private var roh: [Booking] = []
    private var rohSalden: [Int64: Int64] = [:]

    /// Lädt die Liste neu. Bleibt es bei derselben Ansicht (Konto, Suche, Filter), bleiben so viele Umsätze
    /// geladen wie vorher, damit die Liste beim Neuladen nicht springt; sonst zuerst eine Seite.
    func buchungenLaden() {
        guard let auswahl else { buchungen = []; saldoDanach = [:]; mehrDa = false; geladen = 0; roh = []; rohSalden = [:]; return }
        let schluessel = "\(auswahl)|\(suche)|\(globaleSuche)|\(alleUngelesenen)|\(nurUngelesene)"
        let anzahl = schluessel == ladeSchluessel ? max(Self.seite, geladen) : Self.seite
        ladeSchluessel = schluessel
        laden(anzahl)
    }

    /// Die nächste Seite, wenn die Liste ans Ende gescrollt ist.
    func mehrLaden() {
        guard mehrDa else { return }
        laden(geladen + Self.seite, anhaengen: true)
    }

    /// `anhaengen`: nur die nächste Seite holen und an die geladenen anhängen (Scrollen ans Ende); sonst alles neu.
    private func laden(_ anzahl: Int, anhaengen: Bool = false) {
        guard let tresor, let auswahl else { return }
        let global = globaleSuche
        let alle = alleUngelesenen
        var f = filter(konten: global || alle ? [] : [auswahl], suche: suche.isEmpty ? nil : suche,
                       gelesen: nurUngelesene || alle ? false : nil, salden: !global && !alle && !nurUngelesene)
        // Seite für Seite: Der Kern liefert höchstens 1000 auf einmal.
        var liste: [Booking] = anhaengen ? roh : []
        var salden: [Int64: Int64] = anhaengen ? rohSalden : [:]
        // Zeigt die Liste nur Ungelesene, zählen inzwischen gelesene Zeilen beim Kern nicht mehr mit.
        f.offset = UInt32(nurUngelesene || alle ? liste.count { !$0.checked } : liste.count)
        var mehr = false
        func holen(_ n: Int) -> [Booking]? {
            f.limit = UInt32(n)
            guard let seite = try? tresor.listTransactions(filter: f) else { return nil }
            for s in seite.runningBalances where salden[s.bookingId] == nil { salden[s.bookingId] = s.balanceCents }
            return seite.transactions
        }
        while liste.count < anzahl {
            let n = min(1000, anzahl - liste.count)
            guard let seite = holen(n) else { break }
            liste += seite
            f.offset += UInt32(seite.count)
            mehr = seite.count == n
            if !mehr { break }
        }
        // Die Seite endet nicht mitten in einem Tag: Gebühr und Zahlung (Stripe, SumUp) oder Einzug und
        // Zahlung (PayPal) stehen am selben Tag und kämen sonst getrennt auf zwei Seiten.
        while mehr, let tag = liste.last.map({ String($0.bookingDate.prefix(10)) }), let seite = holen(50) {
            let gleich = Array(seite.prefix { String($0.bookingDate.prefix(10)) == tag })
            liste += gleich
            f.offset += UInt32(gleich.count)
            if gleich.count < seite.count { break }
            mehr = seite.count == 50
        }
        roh = liste
        rohSalden = salden
        geladen = liste.count
        mehrDa = mehr
        // Vormerkungen zuerst, einmal hier statt bei jedem Zeichnen der Liste.
        buchungen = liste.filter(\.isPending) + liste.filter { !$0.isPending }
        saldoDanach = salden
        stripeZusammenlegen()
        paypalOrdnen()
    }

    // MARK: Gruppen

    func gruppeAnlegen(_ name: String, mitKonto konto: Int64? = nil) {
        guard let tresor, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        ausfuehren {
            let uuid = try tresor.createUserGroup(name: name, sfSymbol: "folder")
            if let konto { try tresor.moveAccountToGroup(accountId: konto, groupUuid: uuid, index: nil) }
        }
    }

    /// Gruppe der obersten Ebene, die schon so heißt (der Kern erlaubt den Namen dort nur einmal).
    func gleichnamig(_ name: String) -> UserGroup? {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        return echteGruppen.first { $0.parentUuid == nil && $0.name.lowercased() == n }
    }

    /// Legt eine Obergruppe an. `mit`: eine gleichnamige Gruppe, die gleich hineingelegt wird;
    /// dafür entsteht die Obergruppe unter einem Zwischennamen und heißt erst am Ende richtig.
    func obergruppeAnlegen(_ name: String, mit gruppe: UserGroup? = nil) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard let tresor, !name.isEmpty else { return }
        ausfuehren {
            guard let gruppe else {
                _ = try tresor.createUserGroup(name: name, sfSymbol: Self.oberSymbol)
                return
            }
            var zwischen = name + " (neu)"
            while gleichnamig(zwischen) != nil { zwischen += "+" }
            let uuid = try tresor.createUserGroup(name: zwischen, sfSymbol: Self.oberSymbol)
            try tresor.setUserGroupParent(uuid: gruppe.uuid, parentUuid: uuid)
            try tresor.updateUserGroup(uuid: uuid, name: name, sfSymbol: Self.oberSymbol, includeInTotal: true)
        }
    }

    /// Ordnet eine Gruppe einer Obergruppe zu (nil = keine).
    func gruppeZuordnen(_ g: UserGroup, _ ober: UserGroup?) {
        guard let tresor, !istOber(g), g.parentUuid != ober?.uuid else { return }
        ausfuehren { try tresor.setUserGroupParent(uuid: g.uuid, parentUuid: ober?.uuid) }
    }

    func gruppeUmbenennen(_ g: UserGroup, _ name: String) {
        guard let tresor, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        ausfuehren { try tresor.updateUserGroup(uuid: g.uuid, name: name, sfSymbol: g.sfSymbol, includeInTotal: g.includeInTotal) }
    }

    func gruppeLoeschen(_ g: UserGroup) {
        guard let tresor else { return }
        ausfuehren { try tresor.deleteUserGroup(uuid: g.uuid) }
    }

    func gruppeFaerben(_ g: UserGroup, _ hex: String?) {
        guard let tresor else { return }
        ausfuehren { try tresor.setUserGroupColor(uuid: g.uuid, colorHex: hex) }
    }

    func kontoUmbenennen(_ konto: Int64, _ name: String) {
        guard let tresor, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        ausfuehren { try tresor.renameAccount(accountId: konto, name: name) }
    }

    func kontoLogoSetzen(_ konto: Int64, _ website: String) {
        var w = website.trimmingCharacters(in: .whitespaces).lowercased()
        for p in ["https://", "http://", "www."] where w.hasPrefix(p) { w.removeFirst(p.count) }
        w = String(w.split(separator: "/").first ?? "")
        // Leer wird als leerer Wert gespeichert, nicht gelöscht: Sonst holt der Abgleich die alte Website zurück.
        UserDefaults.standard.set(w, forKey: Account.logoSchluessel(konto))
        neuLaden()
    }

    func kontoBildSetzen(_ konto: Int64, _ quelle: URL?) {
        guard let quelle else {
            try? FileManager.default.removeItem(at: Account.eigenesBild(konto))
            // Für den Abgleich festhalten, damit das Bild auch auf den anderen Geräten verschwindet.
            if let k = alleKonten.first(where: { $0.id == konto })?.kennung, !k.isEmpty {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "logo.entfernt.\(k)")
            }
            neuLaden()
            return
        }
        guard let daten = try? Data(contentsOf: quelle), kontoBildSetzen(konto, daten: daten) else {
            fehler = "Das Bild ließ sich nicht lesen."; return
        }
    }

    /// Speichert Bilddaten als eigenes Logo des Kontos (als PNG). Liefert false, wenn es kein Bild ist.
    @discardableResult
    func kontoBildSetzen(_ konto: Int64, daten: Data) -> Bool {
        guard let png = Plattform.png(daten) else { return false }
        let ziel = Account.eigenesBild(konto)
        do {
            try FileManager.default.createDirectory(at: ziel.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: ziel)
        } catch { fehler = beschreibung(error); return false }
        neuLaden()
        return true
    }

    /// Steht im Gerätefeld der Anmeldename (etwa von der Anmeldehilfe des Systems eingesetzt)?
    static func geraetIstAnmeldename(_ geraet: String, _ anmeldename: String) -> Bool {
        let g = geraet.trimmingCharacters(in: .whitespaces)
        return !g.isEmpty && g.caseInsensitiveCompare(anmeldename.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    func zugangAendern(_ z: BankConnection, name: String, anmeldename: String, geraet: String) {
        guard let tresor else { return }
        guard !Self.geraetIstAnmeldename(geraet, anmeldename) else { return }
        ausfuehren {
            try tresor.updateBankConnection(connectionId: z.id, displayName: name, loginName: anmeldename)
            let g = geraet.trimmingCharacters(in: .whitespaces)
            if g != geraetName(z) {
                try tresor.setSetting(key: "fints.tan_medium.\(z.id)", value: g)
                try tresor.clearConnectionSession(connectionId: z.id)
            }
        }
    }

    func geraetName(_ z: BankConnection) -> String {
        ((try? tresor?.getSetting(key: "fints.tan_medium.\(z.id)")) ?? nil) ?? ""
    }

    func pinGespeichert(_ z: BankConnection) -> Bool {
        _ = zugaenge   // beobachtet: nach Speichern oder Löschen neu lesen
        return ((try? tresor?.connectionStatus(connectionId: z.id))?.hasPin) ?? false
    }

    /// Speichert oder löscht die PIN. Das Löschen gilt für alle Geräte: Der Vermerk geht über den
    /// Einstellungsabgleich, die anderen löschen ihre PIN und übernehmen keine mehr aus einem Abbild.
    func pinSetzen(_ z: BankConnection, _ pin: String?) {
        guard let tresor else { return }
        // Der Vermerk geht erst hinaus, wenn der Tresor die Änderung angenommen hat.
        ausfuehren {
            try tresor.setConnectionPin(connectionId: z.id, pin: pin)
            UserDefaults.standard.set(pin != nil, forKey: "pin.stand.\(z.id)")
        }
    }

    /// Ein anderes Gerät hat die PIN dieses Zugangs gelöscht.
    /// `false`: Es ließ sich nicht feststellen oder nicht löschen; der Abgleich versucht es beim nächsten Lauf wieder.
    func pinVomAbgleichLoeschen(_ zugang: Int64) -> Bool {
        guard let tresor else { return false }
        // Den Zugang gibt es hier nicht (mehr): nichts zu löschen.
        guard (try? tresor.listBankConnections())?.contains(where: { $0.id == zugang }) != false else { return true }
        guard let status = try? tresor.connectionStatus(connectionId: zugang) else { return false }
        guard status.hasPin else { return true }
        guard (try? tresor.setConnectionPin(connectionId: zugang, pin: nil)) != nil else { return false }
        // Das eigene Abbild in iCloud enthält die PIN noch: neu schreiben.
        lokalGeaendert = true
        neuLaden(vonAbgleich: true)
        return true
    }

    /// Positionen eines Depots, nach Wert absteigend.
    func positionen(_ konto: Account) -> [Holding] {
        _ = gruppen   // beobachtet: nach jedem Abruf neu lesen
        return ((try? tresor?.listHoldings(accountId: konto.id)) ?? []).sorted { $0.valueCents > $1.valueCents }
    }

    func konten(von z: BankConnection) -> [Account] {
        _ = gruppen   // beobachtet: nach jeder Änderung neu lesen
        return ((try? tresor?.listAccounts()) ?? []).filter { $0.connectionId == z.id }
    }

    /// Löscht ein Konto samt Umsätzen; der Kern ruft es danach nicht mehr ab.
    func kontoEntfernen(_ konto: Int64) {
        guard let tresor, !laeuftAbruf else { fehler = "Gerade läuft ein Abruf. Bitte danach noch einmal entfernen."; return }
        ausfuehren {
            try tresor.setAccountArchived(accountId: konto, archived: true)
            do { try tresor.deleteAccount(accountId: konto) }
            catch {
                // nicht gelöscht: dann auch nicht stillgelegt zurücklassen
                try? tresor.setAccountArchived(accountId: konto, archived: false)
                throw error
            }
        }
    }

    /// Konten, die die Bank für diesen Zugang meldet, die aber entfernt oder abgewählt sind.
    func entfernteKonten(von z: BankConnection) -> [ConnectionAccountChoice] {
        _ = gruppen
        return ((try? tresor?.connectionAccountChoices(connectionId: z.id)) ?? []).filter { !$0.enabled && !$0.pending }
    }

    func kontoWiederAbrufen(_ z: BankConnection, _ ref: String) {
        guard let tresor else { return }
        do {
            let aktiv = try tresor.connectionAccountChoices(connectionId: z.id).filter(\.enabled).map(\.accountRef)
            try tresor.setConnectionAccountChoices(connectionId: z.id, enabledRefs: aktiv + [ref])
            neuLaden()
            zugangAbrufen(z)
        } catch { fehler = beschreibung(error) }
    }

    func kontoVerschieben(_ konto: Int64, nach gruppe: UserGroup?) {
        guard let tresor else { return }
        ausfuehren { try tresor.moveAccountToGroup(accountId: konto, groupUuid: gruppe?.uuid, index: nil) }
    }

    /// Setzt ein Konto in seiner Gruppe eine Stelle nach oben (-1) oder unten (+1).
    func kontoSchieben(_ konto: Int64, um schritt: Int) {
        guard let g = gruppen.first(where: { $0.accounts.contains { $0.id == konto } }),
              let i = g.accounts.firstIndex(where: { $0.id == konto }) else { return }
        let neu = i + schritt
        guard neu >= 0, neu < g.accounts.count else { return }
        kontoSetzen(konto, in: g, an: neu)
    }

    func kannSchieben(_ konto: Int64, um schritt: Int) -> Bool {
        guard let g = gruppen.first(where: { $0.accounts.contains { $0.id == konto } }),
              let i = g.accounts.firstIndex(where: { $0.id == konto }) else { return false }
        return i + schritt >= 0 && i + schritt < g.accounts.count
    }

    /// Ziehen: Das Konto landet an der Stelle des Zielkontos, in dessen Gruppe.
    func kontoZiehen(_ konto: Int64, auf ziel: Int64) {
        guard konto != ziel, let g = gruppen.first(where: { $0.accounts.contains { $0.id == ziel } }),
              let stelle = g.accounts.firstIndex(where: { $0.id == ziel }) else { return }
        kontoSetzen(konto, in: g, an: stelle)
    }

    /// Einstellungen: Konto in seiner Gruppe von einer Stelle an eine andere ziehen.
    func kontoReihe(_ g: UserGroup, von: IndexSet, nach: Int) {
        guard let i = von.first, i < g.accounts.count else { return }
        let ziel = nach > i ? nach - 1 : nach
        if ziel != i { kontoSetzen(g.accounts[i].id, in: g, an: ziel) }
    }

    private func kontoSetzen(_ konto: Int64, in g: UserGroup, an stelle: Int) {
        guard let tresor else { return }
        ausfuehren {
            try tresor.moveAccountToGroup(accountId: konto, groupUuid: g.isUngrouped ? nil : g.uuid, index: UInt32(stelle))
        }
    }

    /// Geschwister beim Sortieren: die oberste Ebene untereinander, sonst die Gruppen derselben Obergruppe.
    private func geschwister(_ g: UserGroup) -> [String] {
        (obergruppe(von: g).map { gruppen(in: $0) } ?? obersteEbene).map(\.uuid)
    }

    func gruppeSchieben(_ g: UserGroup, um schritt: Int) {
        let reihe = geschwister(g)
        guard let i = reihe.firstIndex(of: g.uuid), i + schritt >= 0, i + schritt < reihe.count else { return }
        var alle = echteGruppen.map(\.uuid)
        guard let a = alle.firstIndex(of: g.uuid), let b = alle.firstIndex(of: reihe[i + schritt]) else { return }
        alle.swapAt(a, b)
        gruppenOrdnen(alle)
    }

    func kannSchieben(_ g: UserGroup, um schritt: Int) -> Bool {
        let reihe = geschwister(g)
        guard let i = reihe.firstIndex(of: g.uuid) else { return false }
        return i + schritt >= 0 && i + schritt < reihe.count
    }

    /// Ziehen: Die Gruppe landet an der Stelle der Zielgruppe und in deren Obergruppe.
    /// Auf eine Obergruppe gezogen, kommt eine Gruppe an deren Ende; eine Obergruppe rückt an die Stelle der Zielobergruppe.
    func gruppeZiehen(_ uuid: String, auf ziel: UserGroup) {
        guard let tresor, uuid != ziel.uuid, let g = echteGruppen.first(where: { $0.uuid == uuid }) else { return }
        let gOber = istOber(g), zOber = istOber(ziel)
        if gOber && obergruppe(von: ziel) != nil { return }
        var reihe = echteGruppen.map(\.uuid)
        guard let von = reihe.firstIndex(of: uuid) else { return }
        reihe.remove(at: von)
        if !gOber && zOber {
            reihe.append(uuid)
        } else {
            guard let nach = reihe.firstIndex(of: ziel.uuid) else { return }
            reihe.insert(uuid, at: von <= nach ? nach + 1 : nach)
        }
        let eltern: String?? = gOber ? nil : .some(zOber ? ziel.uuid : obergruppe(von: ziel)?.uuid)
        ausfuehren {
            if let eltern, eltern != g.parentUuid { try tresor.setUserGroupParent(uuid: uuid, parentUuid: eltern) }
            try tresor.reorderUserGroups(uuids: reihe)
        }
    }

    /// Neue Reihenfolge der Geschwister (aus der Liste in den Einstellungen).
    func gruppenReihe(_ neu: [String]) {
        var alle = echteGruppen.map(\.uuid)
        let plaetze = alle.indices.filter { neu.contains(alle[$0]) }
        guard plaetze.count == neu.count else { return }
        for (platz, uuid) in zip(plaetze, neu) { alle[platz] = uuid }
        gruppenOrdnen(alle)
    }

    private func gruppenOrdnen(_ uuids: [String]) {
        guard let tresor else { return }
        ausfuehren { try tresor.reorderUserGroups(uuids: uuids) }
    }

    private func ausfuehren(_ aktion: () throws -> Void) {
        do { try aktion() } catch { fehler = beschreibung(error) }
        neuLaden()
    }

    // MARK: Kontoauszüge

    /// Die Auszüge eines Kontos im Tresor, die neuesten zuerst.
    func auszuege(_ konto: Int64) -> [DocumentInfo] {
        _ = auszugStand
        guard let tresor else { return [] }
        let f = DocumentFilter(accountId: konto, docType: "kontoauszug", search: nil, unlinkedOnly: false, connectionId: nil)
        return ((try? tresor.listAllDocuments(filter: f)) ?? []).sorted { Self.auszugDatum($0) > Self.auszugDatum($1) }
    }

    func auszuegeMitAbruf(_ konto: Int64) -> Bool {
        _ = auszugStand
        return (try? tresor?.autoStatementsEnabled(accountId: konto)) ?? false
    }

    func auszuegeMitAbrufSetzen(_ konto: Int64, _ an: Bool) {
        ausfuehren { try tresor?.setAutoStatements(accountId: konto, enabled: an) }
        auszugStand += 1
    }

    /// Holt die Auszüge eines Kontos jetzt, mit Freigabe wie beim Abruf, und legt sie danach ab.
    /// Zugang eines Kontos.
    func zugang(von konto: Account) -> BankConnection? {
        zugaenge.first { $0.id == konto.connectionId }
    }

    /// Consorsbank per FinTS: Auszüge gibt es nur im Online-Archiv; comdirect per FinTS: nur in der Postbox
    /// über ihre eigene Schnittstelle. Der Kern holt beides auf demselben Weg.
    static func hatArchiv(_ z: BankConnection) -> Bool { z.connector == .finTsGeneric && (z.bankCode == "76030080" || istComdirect(z)) }
    static func istComdirect(_ z: BankConnection) -> Bool { z.connector == .finTsGeneric && z.bankCode.hasPrefix("2004") }

    /// Client-ID und Secret der comdirect-Schnittstelle sind eingetragen (Werte werden nie angezeigt).
    func comdirectSchluesselDa() -> Bool {
        _ = auszugStand
        guard let tresor else { return false }
        return ["comdirect.client_id", "comdirect.client_secret"].allSatisfy { !((((try? tresor.getSetting(key: $0)) ?? nil) ?? "").isEmpty) }
    }

    func comdirectSchluesselSetzen(id: String, secret: String) {
        guard !demoGesperrt(), let tresor else { return }
        do {
            try tresor.setSetting(key: "comdirect.client_id", value: id.trimmingCharacters(in: .whitespacesAndNewlines))
            try tresor.setSetting(key: "comdirect.client_secret", value: secret.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch { fehler = beschreibung(error) }
        auszugStand += 1
    }

    func archivAn(_ z: BankConnection) -> Bool {
        _ = auszugStand
        return Self.hatArchiv(z) && ((try? tresor?.comdirectPostboxEnabled(connectionId: z.id)) ?? false)
    }

    func archivSetzen(_ z: BankConnection, _ an: Bool) {
        guard let tresor else { return }
        do { try tresor.setComdirectPostbox(connectionId: z.id, enabled: an) } catch { fehler = beschreibung(error) }
        auszugStand += 1
    }

    func auszuegeHolen(_ konto: Account) {
        guard abruf == nil, !stillLaeuft, !ueberweisungOffen, let tresor,
              let z = (try? tresor.listBankConnections())?.first(where: { $0.id == konto.connectionId }) else { return }
        // Archiv/Postbox: alle Konten des Zugangs abrufen, sonst kann der Kern Dokumente der ausgelassenen
        // Konten keinem Konto zuordnen (Consorsbank 21.12.2026: Tagesgeld fehlte, 124 Dokumente ohne Konto).
        Task { await abrufLauf([z], pin: [:], alles: archivAn(z), auszuege: konto.id); auszugStand += 1 }
    }

    /// Ablageort eines Kontos, nur auf diesem Mac (das iPhone kann nicht in die Dropbox-Ordner schreiben).
    func auszugOrdner(_ konto: Int64) -> URL? {
        _ = auszugStand
        return UserDefaults.standard.string(forKey: "auszug.ordner.\(konto)").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    func auszugOrdnerSetzen(_ konto: Int64, _ ordner: URL?) {
        UserDefaults.standard.set(ordner?.path, forKey: "auszug.ordner.\(konto)")
        auszugStand += 1
        // Schon geholte Auszüge gleich ablegen, nicht erst beim nächsten Abruf.
        if ordner != nil { auszuegeAblegen() }
    }

    /// Consorsbank-Archiv: Der Dateiname der Bank nennt das Konto („KONTOAUSZUG_TAGESGELDKONTO_<Nummer>_dat…“).
    /// Dokumente ohne Konto oder bei einem anderen Konto als dem genannten kommen zu diesem. Wertpapierbelege
    /// ohne passende Nummer bleiben, wo der Kern sie hingelegt hat.
    /// Gibt die Dokumente zurück, deren Zuordnung scheiterte: Sie werden nicht abgelegt.
    private func archivZuordnen() -> Set<Int64> {
        guard let tresor else { return [] }
        let f = DocumentFilter(accountId: nil, docType: nil, search: nil, unlinkedOnly: false, connectionId: nil)
        guard let docs = try? tresor.listAllDocuments(filter: f) else { return [] }
        var gescheitert: Set<Int64> = []
        let ziffern = { (s: String) in String(s.filter(\.isNumber).drop { $0 == "0" }) }
        var neu = 0
        for d in docs where d.sourceUrl.hasPrefix("consorsbank:archive:") {
            // Nur Konten des Zugangs, aus dem das Dokument kommt: der des bisherigen Kontos, sonst der einzige
            // Consorsbank-Zugang. Ist das nicht eindeutig, bleibt das Dokument, wo es ist.
            let consors = zugaenge.filter { $0.bankCode == "76030080" }.map(\.id)
            guard let zugang = d.accountId.flatMap({ a in alleKonten.first { $0.id == a }?.connectionId })
                    ?? (consors.count == 1 ? consors.first : nil) else { continue }
            guard let r = d.fileName.range(of: #"_(\d{6,})_dat"#, options: .regularExpression) else { continue }
            let nummer = ziffern(String(d.fileName[r]))
            guard !nummer.isEmpty else { continue }
            let treffer = alleKonten.filter { k in
                guard k.connectionId == zugang else { return false }
                // Kontonummer ganz, oder die Kontonummer am Ende der IBAN (deutsche IBAN: 10 Stellen)
                return ziffern(k.accountNumber) == nummer || ziffern(String(k.iban.suffix(10))) == nummer
            }
            guard treffer.count == 1, let ziel = treffer.first, d.accountId != ziel.id else { continue }
            if (try? tresor.setDocumentAccount(docId: d.id, accountId: ziel.id)) != nil { neu += 1 } else { gescheitert.insert(d.id) }
        }
        if neu > 0 { auszugStand += 1 }
        return gescheitert
    }

    /// Auszüge eines Kontos in Jahresordner unter dem Ablageort legen.
    func auszugJahre(_ konto: Int64) -> Bool {
        _ = auszugStand
        return UserDefaults.standard.bool(forKey: "auszug.jahre.\(konto)")
    }

    func auszugJahreSetzen(_ konto: Int64, _ an: Bool) {
        UserDefaults.standard.set(an, forKey: "auszug.jahre.\(konto)")
        auszugStand += 1
    }

    func auszugAbgelegt(_ konto: Int64, _ doc: Int64) -> Bool {
        _ = auszugStand
        return Set(UserDefaults.standard.array(forKey: "auszug.abgelegt.\(konto)") as? [Int64] ?? []).contains(doc)
    }

    /// Legt neue Auszüge in den Ablageort ihres Kontos, als „2026_10_31_Kontoname.pdf“ mit dem Datum des
    /// Auszugs. Nichts wird überschrieben: Gibt es den Namen schon, kommt eine Nummer dazu. Was einmal
    /// abgelegt ist, merkt sich die App je Ablageort: Nach einem Wechsel des Ablageorts legt sie alles im
    /// neuen Ort ab (der Schalter für Jahresordner gilt nur für neue Auszüge). Liegt dort schon dieselbe
    /// Datei (gleicher Inhalt), gilt sie als abgelegt.
    @discardableResult
    func auszuegeAblegen() -> Int {
        guard let tresor else { return 0 }
        // Erst die Consorsbank-Dokumente ihrem Konto zuordnen: sonst landet ein Auszug im Ordner des falschen Kontos.
        let unsicher = archivZuordnen()
        var neu = 0
        var unlesbar = 0
        for k in alleKonten {
            guard let ordner = auszugOrdner(k.id) else { continue }
            let schluessel = "auszug.abgelegt.\(k.id)"
            var fertig = Set(UserDefaults.standard.array(forKey: schluessel) as? [Int64] ?? [])
            // Wohin die gemerkten Auszüge abgelegt wurden; ohne Vermerk (ältere Fassung) der jetzige Ort.
            let ort = ordner.path
            let ortSchluessel = "auszug.abgelegtIn.\(k.id)"
            if let bisher = UserDefaults.standard.string(forKey: ortSchluessel), bisher != ort {
                // Die alte Liste sofort leeren: Bricht die Ablage ab, gelten sonst die Auszüge des alten Orts als abgelegt.
                fertig = []
                UserDefaults.standard.removeObject(forKey: schluessel)
            }
            UserDefaults.standard.set(ort, forKey: ortSchluessel)
            for d in auszuege(k.id) where !fertig.contains(d.id) && !unsicher.contains(d.id) && d.linkUrl.isEmpty {
                guard let daten = try? tresor.getDocumentBytes(docId: d.id) else { unlesbar += 1; continue }
                guard !daten.isEmpty else { continue }
                let datum = Self.auszugDatum(d)
                // Mit Jahresordnern: „<Ablageort>/2026/…“, der Jahresordner entsteht bei Bedarf. Fehlt der
                // Ablageort selbst (verschoben oder umbenannt), wird er nicht neu angelegt.
                guard FileManager.default.fileExists(atPath: ordner.path) else {
                    fehler = "Der Ablageort für „\(k.name)“ fehlt: \(ordner.path). Bitte in den Einstellungen neu wählen."
                    break
                }
                let ziel = auszugJahre(k.id) && !datum.isEmpty ? ordner.appendingPathComponent(String(datum.prefix(4)), isDirectory: true) : ordner
                do {
                    if ziel != ordner, !FileManager.default.fileExists(atPath: ziel.path) {
                        try FileManager.default.createDirectory(at: ziel, withIntermediateDirectories: false)
                    }
                    let name = Self.auszugName(datum, k.name)
                    if Self.liegtSchon(daten, ziel, name) {
                        fertig.insert(d.id)
                        continue
                    }
                    try daten.write(to: Self.freierName(ziel, name), options: .withoutOverwriting)
                    fertig.insert(d.id)
                    neu += 1
                } catch {
                    fehler = "Der Auszug „\(d.title)“ ließ sich nicht in \(ordner.path) ablegen: \(error.localizedDescription)"
                }
            }
            UserDefaults.standard.set(Array(fertig), forKey: schluessel)
        }
        if unlesbar > 0, fehler == nil {
            fehler = unlesbar == 1 ? "Ein Auszug ließ sich nicht lesen und wurde nicht abgelegt." : "\(unlesbar) Auszüge ließen sich nicht lesen und wurden nicht abgelegt."
        }
        if neu > 0 { auszugStand += 1 }
        return neu
    }

    /// „2026_10_31_Postbank.pdf“: Datum des Auszugs, dann der Name des Kontos.
    /// Datum des Auszugs: Steht im Titel „per 01.12.2026“ (comdirect-Finanzreport), gilt das;
    /// das Dokumentdatum ist dort der Tag der Zustellung. Sonst das Dokumentdatum (FinTS: Ende des Zeitraums).
    static func auszugDatum(_ d: DocumentInfo) -> String {
        for text in [d.title, d.fileName] {
            if let r = text.range(of: #"per (\d{2})\.(\d{2})\.(\d{4})"#, options: .regularExpression) {
                let t = text[r].dropFirst(4).split(separator: ".")
                if t.count == 3, let iso = gueltigesDatum("\(t[2])-\(t[1])-\(t[0])") { return iso }
            }
        }
        return gueltigesDatum(String(d.docDate.prefix(10))) ?? ""
    }

    /// „2026-10-31“, wenn es ein echtes Datum ist; sonst nil (dann ohne Datum im Namen und ohne Jahresordner).
    static func gueltigesDatum(_ s: String) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard s.count == 10, let d = f.date(from: s), f.string(from: d) == s else { return nil }
        return s
    }

    static func auszugName(_ datum: String, _ konto: String) -> String {
        let name = konto.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        let tag = String(datum.prefix(10)).replacingOccurrences(of: "-", with: "_")
        return tag.isEmpty ? "\(name).pdf" : "\(tag)_\(name).pdf"
    }

    /// Der Name im Ordner, an den noch keine Datei steht: sonst „… 2.pdf“, „… 3.pdf“.
    /// Ob unter dem Namen (oder einer seiner Nummern „… 2.pdf“) schon eine Datei mit genau diesem Inhalt liegt.
    static func liegtSchon(_ daten: Data, _ ordner: URL, _ name: String) -> Bool {
        let basis = (name as NSString).deletingPathExtension
        let dateien = (try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return dateien.contains { url in
            let n = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension.lowercased() == "pdf",
                  n == basis || (n.hasPrefix(basis + " ") && Int(n.dropFirst(basis.count + 1)) != nil),
                  (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == daten.count else { return false }
            return (try? Data(contentsOf: url)) == daten
        }
    }

    static func freierName(_ ordner: URL, _ name: String) -> URL {
        let basis = (name as NSString).deletingPathExtension
        var url = ordner.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = ordner.appendingPathComponent("\(basis) \(n).pdf")
            n += 1
        }
        return url
    }

    /// Öffnet einen Auszug (Mac: in Vorschau, iPhone: Teilen-Blatt).
    func auszugOeffnen(_ d: DocumentInfo, _ konto: String) {
        guard let tresor, let daten = try? tresor.getDocumentBytes(docId: d.id) else { return }
        Plattform.pdfZeigen(daten, name: Self.auszugName(Self.auszugDatum(d), konto))
    }

    // MARK: Konten ohne Online-Zugang

    /// Ein Konto, das von Hand geführt wird (kein Depot, kein Kredit).
    func kontoManuellAnlegen(name: String, art: AccountKind, standCent: Int64) {
        guard let tresor else { return }
        ausfuehren { auswahl = try tresor.createOfflineAccount(name: name, kind: art, currency: "EUR", openingCents: standCent) }
    }

    /// Ein Kredit mit Restschuld zu einem Stichtag; die Regel verknüpft die Raten anderer Konten.
    func kreditAnlegen(_ setup: LoanSetup) {
        guard let tresor else { return }
        ausfuehren { auswahl = try tresor.createManualLoan(setup: setup) }
    }

    /// Sichert die Angaben eines Kredits ohne Online-Zugang ganz oder gar nicht: Scheitert ein Schritt, kommt der
    /// vorherige Stand zurück. nil, wenn alles gesichert ist, sonst der Grund.
    func kreditAendern(_ konto: Int64, _ setup: LoanSetup, zinsen: [LoanRatePeriod]) -> String? {
        guard let tresor else { return "Der Tresor ist nicht geöffnet." }
        guard let alt = kredite[konto]?.setup, let altZinsen = try? tresor.loanRatePeriods(accountId: konto) else {
            return "Die bisherigen Angaben ließen sich nicht lesen. Es wurde nichts geändert."
        }
        defer { kreditStand += 1; neuLaden() }
        do {
            try tresor.updateManualLoan(accountId: konto, setup: setup)
            try tresor.setLoanRatePeriods(accountId: konto, periods: zinsen)
            return nil
        } catch {
            return nichtGesichert(error, [{ try tresor.updateManualLoan(accountId: konto, setup: alt) },
                                          { try tresor.setLoanRatePeriods(accountId: konto, periods: altZinsen) }])
        }
    }

    /// Was die Angaben ergäben und welche Buchungen die Regel trifft; der Fehlertext, wenn die Regel nicht lesbar ist.
    func kreditVorschau(_ konto: Int64?, _ setup: LoanSetup, grenze: UInt32 = 3) -> Result<LoanPreview, Meldung> {
        guard let tresor else { return .failure(Meldung(text: "Der Tresor ist nicht geöffnet.")) }
        do { return .success(try tresor.previewManualLoan(accountId: konto, setup: setup, limit: grenze)) }
        catch { return .failure(Meldung(text: beschreibung(error))) }
    }

    func buchungSichern(_ konto: Int64, _ setup: ManualBookingSetup) {
        guard let tresor else { return }
        ausfuehren { _ = try tresor.saveManualBooking(accountId: konto, bookingId: nil, setup: setup) }
    }

    func buchungLoeschen(_ id: Int64) {
        guard let tresor else { return }
        gewaehlteBuchung = nil
        let vonHand = buchungen.first { $0.id == id }.map { manuell.contains($0.accountId) } ?? false
        // In einer Zeile zusammengefasste Gebühr (SumUp, Stripe) geht mit, sonst bliebe sie allein stehen.
        let gebuehr = stripeGebuehr[id].map { [$0.id] } ?? []
        ausfuehren {
            if vonHand { try tresor.deleteManualBooking(bookingId: id) } else { _ = try tresor.deleteBookings(bookingIds: [id] + gebuehr) }
        }
        lokalGeaendert = true
        abgleich?.anstossen()
        ungelesenZaehlen()
    }

    func standKorrigieren(_ konto: Int64, _ ziel: Int64) {
        guard let tresor else { return }
        ausfuehren { _ = try tresor.correctOfflineBalance(accountId: konto, targetCents: ziel) }
    }

    /// Kredit von der Bank (Restschuld kommt als Kontostand), kein von Hand geführter.
    func istBankKredit(_ k: Account) -> Bool { k.kind == .loan && kredite[k.id] == nil && !manuell.contains(k.id) }

    /// Gespeicherte Angaben eines Kredits (alles nil, wenn nichts eingetragen ist).
    func kreditBedingungen(_ konto: Int64) -> LoanConditions? { _ = kreditStand; return try? tresor?.loanConditions(accountId: konto) }

    /// Tilgungsplan aus Restschuld und Angaben; nil ohne Rate oder Tilgung.
    func kreditPlan(_ konto: Int64) -> LoanSchedule? {
        _ = kreditStand
        guard let p = try? tresor?.loanSchedule(accountId: konto), p.paymentCents > 0 else { return nil }
        return p
    }

    /// Ursprüngliche Summe, Konditionen und Suchbegriff der Rate eines Bankkredits; alles wird zwischen den Geräten abgeglichen.
    /// Ganz oder gar nicht: Scheitert ein Schritt, kommt der vorherige Stand zurück. nil, wenn alles gesichert ist,
    /// sonst der Grund.
    func kreditAngabenSetzen(_ konto: Int64, original: Int64?, _ c: LoanConditions, suche: String, sonder: [LoanExtraPayment],
                             zinsen: [LoanRatePeriod]) -> String? {
        guard let tresor else { return "Der Tresor ist nicht geöffnet." }
        guard let k = alleKonten.first(where: { $0.id == konto }),
              let altC = try? tresor.loanConditions(accountId: konto),
              let altSuche = try? tresor.loanMatchExpr(accountId: konto),
              let altSonder = try? tresor.loanExtraPayments(accountId: konto),
              let altZinsen = try? tresor.loanRatePeriods(accountId: konto) else {
            return "Die bisherigen Angaben ließen sich nicht lesen. Es wurde nichts geändert."
        }
        defer { kreditStand += 1; neuLaden() }
        do {
            try tresor.setAccountInitialBalance(accountId: konto, cents: original)
            try tresor.setLoanConditions(accountId: konto, conditions: c)
            try tresor.setLoanMatchExpr(accountId: konto, matchExpr: suche)
            try tresor.setLoanExtraPayments(accountId: konto, extras: sonder)
            try tresor.setLoanRatePeriods(accountId: konto, periods: zinsen)
            return nil
        } catch {
            return nichtGesichert(error, [{ try tresor.setAccountInitialBalance(accountId: konto, cents: k.initialBalanceCents) },
                                          { try tresor.setLoanConditions(accountId: konto, conditions: altC) },
                                          { try tresor.setLoanMatchExpr(accountId: konto, matchExpr: altSuche) },
                                          { try tresor.setLoanExtraPayments(accountId: konto, extras: altSonder) },
                                          { try tresor.setLoanRatePeriods(accountId: konto, periods: altZinsen) }])
        }
    }

    /// Nimmt die schon geschriebenen Schritte zurück und sagt, ob das ganz gelang.
    private func nichtGesichert(_ grund: Error, _ zurueck: [() throws -> Void]) -> String {
        var ganz = true
        for schritt in zurueck { do { try schritt() } catch { ganz = false } }
        return "Nicht gesichert: \(beschreibung(grund)) " + (ganz ? "Es gilt weiter der vorherige Stand."
            : "Der vorherige Stand ließ sich nicht ganz zurückholen. Bitte prüfe die Angaben dieses Kredits.")
    }

    /// Eingetragene Sondertilgungen eines Kredits, älteste zuerst.
    /// nil, wenn sie sich nicht lesen ließen (dann darf das Formular nicht speichern, sonst wären sie weg).
    func kreditSondertilgungen(_ konto: Int64) -> [LoanExtraPayment]? { try? tresor?.loanExtraPayments(accountId: konto) }

    /// Frühere Zinssätze eines Kredits, älteste zuerst; nil, wenn sie sich nicht lesen ließen.
    func kreditZinssaetze(_ konto: Int64) -> [LoanRatePeriod]? { try? tresor?.loanRatePeriods(accountId: konto) }

    /// Suchbegriff, an dem die Raten eines Bankkredits in einem anderen Konto zu erkennen sind; nil, wenn nicht lesbar.
    func kreditRatenSuche(_ konto: Int64) -> String? { try? tresor?.loanMatchExpr(accountId: konto) }

    /// Raten eines Bankkredits aus den zahlenden Konten, fehlende Monate als bezahlt gezählt; nil ohne Raten.
    func kreditRaten(_ konto: Int64) -> LoanPaymentHistory? {
        _ = kreditStand
        guard let h = try? tresor?.loanRateHistory(accountId: konto), !h.payments.isEmpty else { return nil }
        return h
    }

    /// Konten ohne Bankzugang: von Hand geführte Konten und Kredite.
    var ohneZugang: [Account] { alleKonten.filter { manuell.contains($0.id) || kredite[$0.id] != nil } }

    /// Eingetippte IBAN eines Kontos ohne Online-Zugang; leer löscht sie. Mit ihr erkennt der Kern die Bank.
    func kontoIbanSetzen(_ konto: Int64, _ iban: String) {
        guard let tresor else { return }
        let roh = String(iban.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        ausfuehren { try tresor.setAccountIban(accountId: konto, iban: roh) }
    }

    /// Löscht ein von Hand geführtes Konto samt seinen Buchungen.
    func kontoManuellLoeschen(_ konto: Int64) {
        guard let tresor, manuell.contains(konto) || kredite[konto] != nil else { return }
        ausfuehren { try tresor.deleteAccount(accountId: konto) }
    }

    // MARK: Bankzugang

    /// Legt einen FinTS-Zugang an und ruft ihn sofort ab.
    func zugangAnlegen(blz: String, url: String, name: String, anmeldename: String,
                       geraet: String, pin: String, speichern: Bool) {
        guard !demoGesperrt(), let tresor else { return }
        do {
            let id = try tresor.addFintsConnection(blz: blz, url: url, displayName: name,
                                                   loginName: anmeldename, tanMedium: geraet)
            if speichern {
                try tresor.setConnectionPin(connectionId: id, pin: pin)
                UserDefaults.standard.set(true, forKey: "pin.stand.\(id)")
            }
            let zugang = try tresor.listBankConnections().first { $0.id == id }
            guard let zugang else { return }
            ersterAbruf(zugang, pin: [id: pin])
        } catch {
            fehler = beschreibung(error)
        }
    }

    /// Legt einen Zugang über einen eigenen Konnektor des Kerns an (kein FinTS) und ruft ihn ab.
    func zugangAnlegen(konnektor: ConnectorKind, name: String, anmeldename: String, pin: String, speichern: Bool) {
        guard !demoGesperrt(), let tresor else { return }
        do {
            let id = try tresor.addBankConnection(connector: konnektor, displayName: name, loginName: anmeldename)
            if speichern {
                try tresor.setConnectionPin(connectionId: id, pin: pin)
                UserDefaults.standard.set(true, forKey: "pin.stand.\(id)")
            }
            guard let zugang = try tresor.listBankConnections().first(where: { $0.id == id }) else { return }
            ersterAbruf(zugang, pin: [id: pin])
        } catch {
            fehler = beschreibung(error)
        }
    }

    /// PayPal-Geschäftskonto direkt: Client-ID und Secret gehören zu diesem einen Zugang
    /// (`paypal.<feld>.conn.<id>`), damit mehrere PayPal-Konten nebeneinander gehen.
    func paypalDirektAnlegen(name: String, email: String, clientId: String, secret: String) {
        guard !demoGesperrt(), let tresor else { return }
        do {
            let id = try tresor.addBankConnection(connector: .payPal, displayName: name, loginName: email)
            try paypalDatenSetzen(id, clientId: clientId, secret: secret)
            guard let zugang = try tresor.listBankConnections().first(where: { $0.id == id }) else { return }
            ersterAbruf(zugang, pin: [:])
        } catch {
            fehler = beschreibung(error)
        }
    }

    /// Die Demo hat einen Tresor mit bekanntem Schlüssel: Echte Zugangsdaten dürfen dort nie hinein.
    private func demoGesperrt() -> Bool {
        guard Self.istDemo else { return false }
        fehler = "Die Demo nimmt keine echten Zugänge an."
        return true
    }

    func paypalDatenSetzen(_ id: Int64, clientId: String, secret: String) throws {
        guard let tresor else { return }
        try tresor.setSetting(key: "paypal.client_id.conn.\(id)", value: clientId)
        try tresor.setSetting(key: "paypal.client_secret.conn.\(id)", value: secret)
        // Zeitpunkt der Änderung: Das andere Gerät ersetzt damit seine älteren Zugangsdaten.
        try tresor.setSetting(key: "paypal.geaendert.conn.\(id)", value: String(Int(Date().timeIntervalSince1970 * 1000)))   // Millisekunden; ältere Werte in Sekunden sind kleiner und verlieren
        lokalGeaendert = true
        abgleich?.anstossen()
    }

    /// Zugänge, die ohne PIN abrufen: Die Zugangsdaten liegen an anderer Stelle im Tresor.
    static func ohnePin(_ k: ConnectorKind) -> Bool { k == .enableBanking || k == .payPal }

    // MARK: Abruf

    func alleAbrufen() {
        guard abruf == nil, !stillLaeuft, let tresor else { return }
        guard let zugaenge = try? tresor.listBankConnections(), !zugaenge.isEmpty else { return }
        let faellig = zugaenge.filter { abrufFaellig($0) }
        let ausgelassen = zugaenge.filter { !abrufFaellig($0) }.map { "\($0.displayName): \(ausgelassenText($0))" }
        Task { await abrufLauf(faellig, pin: [:], vorab: ausgelassen, gemeinsam: true) }
    }

    /// Runterziehen in einem Konto ist eine bewusste Entscheidung: Dieses Konto wird immer abgerufen, auch wenn
    /// sein Abstand noch nicht um ist. Andere Konten des Zugangs, die noch nicht fällig sind, bleiben dabei aus.
    func kontoAbrufen(_ konto: Account) {
        guard abruf == nil, !stillLaeuft, let tresor else { return }
        guard let z = (try? tresor.listBankConnections())?.first(where: { $0.id == konto.connectionId }) else { return }
        Task { await abrufLauf([z], pin: [:], immer: konto.id) }
    }

    /// Wie oft ein Zugang oder Konto beim gemeinsamen Abruf mitläuft. „Abrufen“ in den Einstellungen des Zugangs läuft immer und holt alle Konten.
    enum Abrufabstand: Int, CaseIterable, Identifiable {
        case immer = 0, stuendlich = 1, vierStunden = 4, taeglich = 24, woechentlich = 168, monatlich = 720, monatstag = 721
        var id: Int { rawValue }
        var titel: String {
            switch self {
            case .immer: "Jedes Mal"
            case .stuendlich: "Höchstens stündlich"
            case .vierStunden: "Höchstens alle 4 Stunden"
            case .taeglich: "Höchstens einmal am Tag"
            case .woechentlich: "Höchstens einmal in der Woche"
            case .monatlich: "Höchstens einmal im Monat"
            case .monatstag: "Einmal im Monat, ab dem …"
            }
        }
        var ausgelassen: String {
            switch self {
            case .taeglich: "heute schon abgerufen"
            case .woechentlich: "diese Woche schon abgerufen"
            case .monatlich: "diesen Monat schon abgerufen"
            case .monatstag: "erst ab dem gewählten Tag wieder fällig"
            default: "vor Kurzem abgerufen"
            }
        }
    }

    func abrufAbstand(_ z: BankConnection) -> Abrufabstand {
        Abrufabstand(rawValue: UserDefaults.standard.integer(forKey: "abruf.abstand.\(z.id)")) ?? .immer
    }

    func abrufAbstandSetzen(_ z: BankConnection, _ a: Abrufabstand) {
        UserDefaults.standard.set(a.rawValue, forKey: "abruf.abstand.\(z.id)")
        abgleich?.anstossen()
    }

    /// Tag im Monat (1 bis 31) für „Einmal im Monat, ab dem …“.
    func abrufTag(_ z: BankConnection) -> Int { Self.tag(UserDefaults.standard.integer(forKey: "abruf.tag.\(z.id)")) }
    func abrufTagSetzen(_ z: BankConnection, _ t: Int) {
        UserDefaults.standard.set(Self.tag(t), forKey: "abruf.tag.\(z.id)")
        abgleich?.anstossen()
    }
    func kontoTag(_ k: Account) -> Int { Self.tag(UserDefaults.standard.integer(forKey: "abruf.tag.konto.\(k.id)")) }
    func kontoTagSetzen(_ k: Account, _ t: Int) {
        UserDefaults.standard.set(Self.tag(t), forKey: "abruf.tag.konto.\(k.id)")
        abgleich?.anstossen()
    }
    private static func tag(_ t: Int) -> Int { min(31, max(1, t)) }

    /// Der jüngste Stichtag (Tagesbeginn) am oder vor `jetzt`; in kürzeren Monaten gilt der letzte Tag des Monats.
    static func stichtag(_ tag: Int, jetzt: Date, kalender: Calendar = .current) -> Date? {
        func imMonat(_ d: Date) -> Date? {
            guard let anfang = kalender.dateInterval(of: .month, for: d)?.start,
                  let tage = kalender.range(of: .day, in: .month, for: d)?.count else { return nil }
            return kalender.date(byAdding: .day, value: min(Self.tag(tag), tage) - 1, to: anfang)
        }
        guard let dieser = imMonat(jetzt) else { return nil }
        if dieser <= jetzt { return dieser }
        return kalender.date(byAdding: .month, value: -1, to: kalender.dateInterval(of: .month, for: jetzt)!.start).flatMap(imMonat)
    }

    /// Eigener Abstand eines Kontos; nil = wie der Zugang.
    func kontoAbstand(_ k: Account) -> Abrufabstand? {
        // -1 heißt „Wie der Zugang“ und bleibt gespeichert, damit auch diese Wahl an die anderen Geräte geht.
        (UserDefaults.standard.object(forKey: "abruf.abstand.konto.\(k.id)") as? Int).flatMap(Abrufabstand.init(rawValue:))
    }

    func kontoAbstandSetzen(_ k: Account, _ a: Abrufabstand?) {
        UserDefaults.standard.set(a?.rawValue ?? -1, forKey: "abruf.abstand.konto.\(k.id)")
        abgleich?.anstossen()
    }

    private func faellig(_ abstand: Abrufabstand, tag: Int, zuletzt: Date?, jetzt: Date) -> Bool {
        guard let zuletzt, zuletzt <= jetzt else { return true }
        switch abstand {
        case .immer: return true
        case .taeglich: return !Calendar.current.isDate(zuletzt, inSameDayAs: jetzt)
        case .woechentlich: return !Calendar.current.isDate(zuletzt, equalTo: jetzt, toGranularity: .weekOfYear)
        case .monatlich: return !Calendar.current.isDate(zuletzt, equalTo: jetzt, toGranularity: .month)
        case .monatstag: return Self.stichtag(tag, jetzt: jetzt).map { zuletzt < $0 } ?? true
        case let a: return jetzt.timeIntervalSince(zuletzt) >= TimeInterval(a.rawValue) * 3600
        }
    }

    private func zuletzt(_ z: BankConnection) -> Date? {
        z.lastSyncUnix.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
    }

    /// Wann dieses Konto zuletzt mit abgerufen wurde. Ohne Vermerk gilt es als fällig: Der letzte Abruf des
    /// Zugangs sagt nichts darüber, ob dieses Konto dabei war.
    private func zuletzt(_ k: Account, _ z: BankConnection) -> Date? {
        let t = UserDefaults.standard.double(forKey: "abruf.konto.zuletzt.\(k.id)")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// Für die Kontenliste: wann das Konto zuletzt abgerufen wurde (eigener Vermerk oder der des Kerns).
    func letzterAbruf(_ k: Account) -> Date? {
        let t = max(UserDefaults.standard.double(forKey: "abruf.konto.zuletzt.\(k.id)"), Double(k.lastFetchUnix ?? 0))
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// IBAN ohne Leerzeichen, für die Zwischenablage.
    func ibanRoh(_ k: Account) -> String { k.iban.replacingOccurrences(of: " ", with: "") }

    /// Kontoinhaber, IBAN und BIC als Text zum Weitergeben.
    func kontodaten(_ k: Account) -> String {
        var zeilen: [String] = []
        if !k.owner.isEmpty { zeilen.append("Kontoinhaber: \(k.owner)") }
        zeilen.append("IBAN: \(ibanRoh(k))")
        if let bic = bicForIban(iban: ibanRoh(k)), !bic.isEmpty { zeilen.append("BIC: \(bic)") }
        return zeilen.joined(separator: "\n")
    }

    func kontoFaellig(_ k: Account, _ z: BankConnection, jetzt: Date = Date()) -> Bool {
        // Der Tag gehört zu dem, der den Abstand vorgibt: zum Konto oder, bei „Wie der Zugang“, zum Zugang.
        let eigen = kontoAbstand(k)
        return faellig(eigen ?? abrufAbstand(z), tag: eigen == nil ? abrufTag(z) : kontoTag(k), zuletzt: zuletzt(k, z), jetzt: jetzt)
    }

    /// Ein Zugang ist fällig, sobald eines seiner Konten fällig ist.
    func abrufFaellig(_ z: BankConnection, jetzt: Date = Date()) -> Bool {
        let konten = alleKonten.filter { $0.connectionId == z.id }
        if konten.isEmpty { return faellig(abrufAbstand(z), tag: abrufTag(z), zuletzt: zuletzt(z), jetzt: jetzt) }
        return konten.contains { kontoFaellig($0, z, jetzt: jetzt) }
    }

    private func ausgelassenText(_ z: BankConnection) -> String {
        let abstaende = Set(alleKonten.filter { $0.connectionId == z.id }.map { kontoAbstand($0) ?? abrufAbstand(z) })
        return abstaende.count == 1 ? abstaende.first!.ausgelassen : (abstaende.isEmpty ? abrufAbstand(z).ausgelassen : "noch nicht wieder fällig")
    }

    /// Sagt dem Kern, welche Konten dieses Zugangs diesmal ausbleiben (eigener Abstand noch nicht um),
    /// und liefert die Konten, die abgerufen werden. `alles`: keinen auslassen.
    private func auslassen(_ z: BankConnection, alles: Bool, immer: Int64? = nil) -> [Account] {
        let konten = alleKonten.filter { $0.connectionId == z.id }
        let aus = alles ? [] : konten.filter { $0.id != immer && !kontoFaellig($0, z) }
        let namen = aus.flatMap { [$0.iban, $0.accountNumber] }.filter { !$0.isEmpty }
        do { try tresor?.setSetting(key: "fints.skip_accounts.\(z.id)", value: namen.joined(separator: "\n")) }
        catch { return [] }   // Liste nicht geschrieben: offen, was der Kern auslässt, also nichts vermerken
        return konten.filter { k in !aus.contains { $0.id == k.id } }
    }

    /// Vermerkt den Abruf je Konto. Nennt eine Warnung des Kerns ein Konto (IBAN, Nummer oder Name),
    /// kann dessen Abruf gescheitert sein: Es bekommt keinen Vermerk und ist beim nächsten Mal wieder dran.
    private func abgerufenMerken(_ konten: [Account], warnungen: [String] = []) {
        let jetzt = Date().timeIntervalSince1970
        for k in konten {
            let namen = [k.iban, k.accountNumber, k.name].filter { $0.count >= 4 }
            if warnungen.contains(where: { w in namen.contains { w.localizedCaseInsensitiveContains($0) } }) { continue }
            UserDefaults.standard.set(jetzt, forKey: "abruf.konto.zuletzt.\(k.id)")
        }
    }

    func abrufAbbrechen() {
        abbrechen = true
        if eingabeArt != nil { eingabeFertig(nil) }
    }

    func eingabeFertig(_ wert: String?) {
        eingabeArt = nil
        eingabeFortsetzung?.resume(returning: wert)
        eingabeFortsetzung = nil
    }

    private func eingabe(_ art: EingabeArt) async -> String? {
        await withCheckedContinuation { k in
            eingabeFortsetzung = k
            eingabeArt = art
            abruf?.gefragt = true
        }
    }

    // MARK: Abruf im Hintergrund

    private(set) var stillLaeuft = false

    /// Im Hintergrund frühestens nach einer Stunde, und nie öfter, als beim Zugang eingestellt ist.
    private func stillFaellig(_ z: BankConnection, jetzt: Date = Date()) -> Bool {
        let d = UserDefaults.standard
        if d.bool(forKey: "abruf.freigabe.\(z.id)") { return false }
        let versuch = d.double(forKey: "abruf.versuch.\(z.id)")
        let zuletzt = max(versuch, TimeInterval(z.lastSyncUnix ?? 0))
        guard jetzt.timeIntervalSince1970 - zuletzt >= 3600 else { return false }
        return abrufFaellig(z, jetzt: jetzt)
    }

    /// Ruft fällige Zugänge ohne Fenster ab. Verlangt die Bank eine Eingabe oder Freigabe, wird der Zugang
    /// abgebrochen und im Hintergrund ausgelassen, bis ein Abruf von Hand ohne Freigabe durchläuft.
    /// `nil`: nichts war fällig.
    func stillAbrufen() async -> String? {
        guard let tresor, abruf == nil, !stillLaeuft, !ueberweisungOffen, Tresor.produktnummer != nil else { return nil }
        guard let alle = try? tresor.listBankConnections() else { return nil }
        let faellig = alle.filter { z in
            guard stillFaellig(z), let stand = try? tresor.connectionStatus(connectionId: z.id) else { return false }
            // Enable Banking ohne Einwilligung käme nur bis zur Anmeldung: im Hintergrund gar nicht erst versuchen.
            if z.connector == .enableBanking { return stand.hasSession }
            return Self.ohnePin(z.connector) || stand.hasPin
        }
        guard !faellig.isEmpty else { return nil }
        stillLaeuft = true
        defer { stillLaeuft = false }
        var zeilen: [String] = []
        for z in faellig where abruf == nil && !Task.isCancelled {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "abruf.versuch.\(z.id)")
            do {
                let dabei = auslassen(z, alles: false)
                let sitzung = try tresor.beginQuietSync(connectionId: z.id, secret: "", demo: false)
                switch try await sitzung.start() {
                case .finished(let s):
                    if let w = s.warnings.first(where: { $0.contains("9370") }) {
                        zeilen.append("\(z.displayName): Fehler: \(w)")
                    } else {
                        abgerufenMerken(dabei, warnungen: s.warnings)
                        zeilen.append("\(z.displayName): \(s.transactionsImported) neue Buchungen")
                    }
                default:
                    await sitzung.cancel()
                    UserDefaults.standard.set(true, forKey: "abruf.freigabe.\(z.id)")
                    zeilen.append("\(z.displayName): verlangt eine Freigabe, ausgelassen")
                }
            } catch {
                zeilen.append("\(z.displayName): Fehler")
            }
        }
        neuLaden()
        auszuegeAblegen()
        return zeilen.joined(separator: "\n")
    }

    /// `false`: Der Abruf lief nicht an (es läuft schon einer oder eine Überweisung ist offen).
    @discardableResult
    private func abrufLauf(_ zugaenge: [BankConnection], pin: [Int64: String], vorab: [String] = [], alles: Bool = false, immer: Int64? = nil, gemeinsam: Bool = false, auszuege: Int64? = nil) async -> Bool {
        // Solange ein Überweisungsfenster offen ist, wird nicht abgerufen: kein zweites Blatt am selben Fenster,
        // kein zweiter Dialog mit derselben Bank.
        guard let tresor, abruf == nil, !stillLaeuft, !ueberweisungOffen else { return false }
        abbrechen = false
        abrufInEinstellungen = Plattform.einstellungenVorn
        abruf = Abrufstand(bank: "", meldung: "", ergebnisse: vorab)
        for z in zugaenge where !abbrechen {
            // Beim gemeinsamen Abruf öffnet sich keine Anmeldung: Ein Zugang über Enable Banking ohne
            // Einwilligung auf diesem Gerät bleibt aus und wird genannt (18.12.2026).
            if gemeinsam, z.connector == .enableBanking,
               (try? tresor.connectionStatus(connectionId: z.id).hasSession) == false {
                abruf?.ergebnisse.append("\(z.displayName): Einwilligung fehlt. Bitte dieses Konto einzeln abrufen und dort anmelden.")
                continue
            }
            abruf?.bank = z.displayName
            abruf?.konto = alleKonten.first { $0.connectionId == z.id }
            abruf?.meldung = "Wird abgerufen …"
            abruf?.frage = nil
            let dabei = auslassen(z, alles: alles, immer: immer)
            warnungen = []
            let ergebnis = await abrufen(z, tresor: tresor, pin: pin[z.id], auszuege: auszuege)
            if ergebnis.hasSuffix("neue Buchungen") { abgerufenMerken(dabei, warnungen: warnungen) }
            abruf?.ergebnisse.append("\(z.displayName): \(ergebnis)")
            neuLaden()
        }
        abruf?.bank = abbrechen ? "Abruf abgebrochen" : "Abruf abgeschlossen"
        abruf?.abgebrochen = abbrechen
        abruf?.konto = nil
        abruf?.meldung = ""
        abruf?.frage = nil
        abruf?.fertig = true
        neuLaden()
        auszuegeAblegen()
        if abruf?.glatt == true {
            try? await Task.sleep(for: .seconds(2))
            if abruf?.glatt == true { abruf = nil }
        }
        return true
    }

    /// Erster Abruf eines eben angelegten Zugangs. Läuft er nicht an, steht der Zugang trotzdem gleich in der Liste.
    private func ersterAbruf(_ zugang: BankConnection, pin: [Int64: String]) {
        Task {
            guard await abrufLauf([zugang], pin: pin) else {
                neuLaden()
                fehler = "„\(zugang.displayName)“ ist gespeichert. Abgerufen wurde noch nicht, weil gerade eine Überweisung oder ein Abruf läuft. Bitte danach abrufen."
                return
            }
        }
    }

    @ObservationIgnored private var warnungen: [String] = []

    func abrufSchliessen() { abruf = nil }

    func zugangAbrufen(_ z: BankConnection) {
        guard abruf == nil, !stillLaeuft else { return }
        Task { await abrufLauf([z], pin: [:], alles: true) }
    }

    /// Holt einmal alle Umsätze, die die Bank herausgibt; danach geht es wie gewohnt weiter.
    /// Lief der Abruf nicht durch, verfällt der Wunsch, damit kein späterer Abruf überraschend weit zurückgeht.
    func aeltereUmsaetzeHolen(_ z: BankConnection) {
        guard abruf == nil, !stillLaeuft, let tresor else { return }
        do { try tresor.requestFullHistory(connectionId: z.id, range: .maximum) } catch { fehler = beschreibung(error); return }
        Task {
            await abrufLauf([z], pin: [:], alles: true)
            // Auch wenn der Abruf gar nicht anlief. Geht das Zurücknehmen schief, sagt die App es; beim
            // nächsten Start nimmt Tresor.oeffnen den Wunsch ohnehin zurück.
            do {
                if try tresor.pendingFullHistory(connectionId: z.id) != nil {
                    try tresor.cancelFullHistory(connectionId: z.id)
                }
            } catch {
                fehler = "Der Wunsch nach allen älteren Umsätzen für „\(z.displayName)“ ließ sich nicht zurücknehmen: \(beschreibung(error)) Beim nächsten Start versucht es die App noch einmal."
            }
        }
    }

    /// Probelauf eines Imports (Outbank, MoneyMoney, CSV, CAMT, MT940): nichts wird gespeichert.
    func importVorschau(_ konto: Int64, _ daten: Data, _ datei: String) -> Result<MoneyMoneyImportPreview, Meldung> {
        guard let tresor else { return .failure(Meldung(text: "Kein Tresor")) }
        do { return .success(try tresor.previewMoneymoneyImport(data: daten, fileName: datei, targetAccountId: konto)) }
        catch { return .failure(Meldung(text: beschreibung(error))) }
    }

    /// Übernimmt die Umsätze einer Datei in das Konto, ohne Kategorien und Notizen. Doppelte erkennt der Kern.
    func importieren(_ konto: Int64, _ daten: Data, _ datei: String) -> Result<MoneyMoneyImportResult, Meldung> {
        guard let tresor else { return .failure(Meldung(text: "Kein Tresor")) }
        defer { neuLaden() }
        do {
            return .success(try tresor.importMoneymoneyData(data: daten, fileName: datei, targetAccountId: konto,
                                                            preserveCategories: false, preserveNotes: false))
        } catch { return .failure(Meldung(text: beschreibung(error))) }
    }

    /// Während eines Abrufs wird nichts gelöscht.
    var laeuftAbruf: Bool { abruf != nil || stillLaeuft }

    func zugangLoeschen(_ z: BankConnection) {
        guard let tresor, !laeuftAbruf else { fehler = "Gerade läuft ein Abruf. Bitte danach noch einmal löschen."; return }
        ausfuehren { try tresor.deleteBankConnection(connectionId: z.id) }
    }

    /// Gerät, das vor „Geräte der Bank zeigen“ eingetragen war; kommt zurück, wenn nichts gewählt wird.
    private var geraetVorher: [Int64: String] = [:]

    /// Einstellungen des Zugangs: Liste der Freigabe-Geräte bei der Bank holen und wählen lassen.
    func geraeteZeigen(_ z: BankConnection) {
        guard abruf == nil, !stillLaeuft, !ueberweisungOffen, let tresor else { return }
        geraetVorher[z.id] = geraetName(z)
        try? tresor.setSetting(key: "fints.tan_medium.\(z.id)", value: "")
        try? tresor.setSetting(key: "fints.ask_tan_media.\(z.id)", value: "1")
        try? tresor.clearConnectionSession(connectionId: z.id)
        Task {
            // Lief der Abruf nicht an, gilt das bisherige Gerät weiter.
            guard await abrufLauf([z], pin: [:], alles: true) else {
                try? tresor.setSetting(key: "fints.tan_medium.\(z.id)", value: geraetVorher[z.id] ?? "")
                try? tresor.setSetting(key: "fints.ask_tan_media.\(z.id)", value: "")
                geraetVorher[z.id] = nil
                neuLaden()
                return
            }
        }
    }

    /// Ein Abruf samt der Frage nach dem Freigabe-Gerät: Lehnt die Bank ohne Gerät mit 9370 ab,
    /// holt der zweite Versuch die Geräteliste; kennt die Bank mehrere, wählst Du im Abruf-Fenster.
    private func abrufen(_ z: BankConnection, tresor: Vault, pin: String?, auszuege: Int64? = nil) async -> String {
        var geheim = pin ?? ""
        var ergebnis = ""
        for versuch in 0..<3 {
            ergebnis = await abrufVersuch(z, tresor: tresor, geheim: &geheim, auszuege: auszuege)
            if let namen = Self.geraeteAus(ergebnis) {
                try? tresor.setSetting(key: "fints.ask_tan_media.\(z.id)", value: "")
                if abbrechen { ergebnis = "abgebrochen"; break }
                var wahl: String? = namen.count == 1 ? namen[0] : nil
                if wahl == nil {
                    abruf?.geraete = namen
                    abruf?.meldung = "Mit welchem Gerät gibst Du frei?"
                    wahl = await eingabe(.geraet)
                    abruf?.geraete = []
                }
                guard let wahl, !wahl.isEmpty else { ergebnis = "abgebrochen"; break }
                try? tresor.setSetting(key: "fints.tan_medium.\(z.id)", value: wahl)
                try? tresor.clearConnectionSession(connectionId: z.id)
                geraetVorher[z.id] = nil
                abruf?.meldung = "Wird abgerufen …"
                continue
            }
            if versuch == 0, ergebnis.contains("9370"), geraetName(z).isEmpty,
               geraetVorher[z.id] == nil, !abbrechen {
                try? tresor.setSetting(key: "fints.ask_tan_media.\(z.id)", value: "1")
                continue
            }
            break
        }
        try? tresor.setSetting(key: "fints.ask_tan_media.\(z.id)", value: "")
        if let alt = geraetVorher.removeValue(forKey: z.id), !alt.isEmpty, geraetName(z).isEmpty {
            try? tresor.setSetting(key: "fints.tan_medium.\(z.id)", value: alt)
            try? tresor.clearConnectionSession(connectionId: z.id)
        }
        return ergebnis
    }

    /// Der Kern meldet die Geräte als Fehler `TANMEDIUM`, ein Name je Zeile.
    private static func geraeteAus(_ ergebnis: String) -> [String]? {
        guard ergebnis.hasPrefix(geraeteMarke) else { return nil }
        let namen = ergebnis.dropFirst(geraeteMarke.count).split(separator: "\n").map(String.init)
        return namen.isEmpty ? nil : namen
    }
    private static let geraeteMarke = "\u{1}GERAETE\n"

    private func abrufVersuch(_ z: BankConnection, tresor: Vault, geheim: inout String, auszuege: Int64? = nil) async -> String {
        if geheim.isEmpty, !Self.ohnePin(z.connector), !((try? tresor.connectionStatus(connectionId: z.id))?.hasPin ?? false) {
            abruf?.meldung = "PIN oder Passwort erforderlich"
            guard let p = await eingabe(.pin), !p.isEmpty else { return "übersprungen" }
            geheim = p
        }
        do {
            // Nur die Auszüge eines Kontos: Umsätze und Salden bleiben unberührt.
            let sitzung = auszuege != nil && archivAn(z)
                ? try tresor.fetchComdirectPostbox(connectionId: z.id, secret: geheim, demo: false)
                : try auszuege.map { try tresor.fetchAccountStatements(accountId: $0, secret: geheim, demo: false) }
                    ?? tresor.beginSync(connectionId: z.id, secret: geheim, demo: false)
            var schritt = try await sitzung.start()
            var gefragt = false
            while true {
                if abbrechen { await sitzung.cancel(); return "abgebrochen" }
                switch schritt {
                case .finished(let s):
                    UserDefaults.standard.set(gefragt, forKey: "abruf.freigabe.\(z.id)")
                    if let w = s.warnings.first(where: { $0.contains("9370") }) { return "Fehler: \(w)" }
                    warnungen = s.warnings
                    if auszuege != nil {
                        // Keine Auszüge: den Grund der Bank zeigen, statt nur „0“.
                        let n = max(s.documentsImported, s.postboxDocuments ?? 0)
                        if n == 0, let h = s.hints.first { return h }
                        // Das Archiv bringt auch Steuer- und Wertpapierbelege, nicht nur Auszüge.
                        let archiv = archivAn(z)
                        if n == 1 { return archiv ? "1 neues Dokument" : "1 neuer Auszug" }
                        return n == 0 ? (archiv ? "keine neuen Dokumente" : "keine neuen Auszüge") : "\(n) neue \(archiv ? "Dokumente" : "Auszüge")"
                    }
                    return "\(s.transactionsImported) neue Buchungen"
                case .needsChallenge(let c), .stillWaiting(let c):
                    if c.kind != .progress { gefragt = true }
                    abruf?.frage = c
                    switch c.kind {
                    case .code, .imageCode:
                        abruf?.meldung = "TAN erforderlich"
                        guard let code = await eingabe(.code), !code.isEmpty else {
                            await sitzung.cancel(); return "abgebrochen"
                        }
                        schritt = try await sitzung.submitCode(code: code)
                    case .redirect:
                        // Neue Einwilligung: Anmeldeseite im Abruf-Fenster, die Rückleitung geht an den Kern.
                        if case .needsChallenge = schritt {
                            guard let u = c.redirectUrl, let url = URL(string: u), url.scheme == "https" else {
                                await sitzung.cancel(); return "Fehler: keine Anmeldeadresse"
                            }
                            abruf?.meldung = "Bitte bei der Bank anmelden und den Zugriff erlauben"
                            abruf?.browser = url
                            let antwort = await eingabe(.browser)
                            abruf?.browser = nil
                            guard let antwort, !antwort.isEmpty else { await sitzung.cancel(); return "abgebrochen" }
                            abruf?.meldung = "Wird abgerufen …"
                            schritt = try await sitzung.submitCode(code: antwort)
                        } else {
                            try await Task.sleep(for: .seconds(Int(max(2, c.pollIntervalSeconds))))
                            schritt = try await sitzung.poll()
                        }
                    default:
                        // Fortschritt (z. B. Postbox-Dokumente) ist keine Freigabe mehr.
                        abruf?.meldung = c.kind == .progress ? "Dokumente werden geladen …" : "Bitte in der App Deiner Bank freigeben"
                        try await Task.sleep(for: .seconds(Int(max(1, c.pollIntervalSeconds))))
                        schritt = try await sitzung.poll()
                    }
                }
            }
        } catch CoreError.Bank(let code, let message) where code == "TANMEDIUM" {
            return Self.geraeteMarke + message
        } catch {
            return "Fehler: \(beschreibung(error))"
        }
    }

    /// Fehler des Kerns als lesbarer Satz, ohne den Namen des Fehlertyps.
    func beschreibung(_ error: Error) -> String {
        func satz(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let letztes = t.last else { return t }
            return ".!?“\"…".contains(letztes) ? (t.hasSuffix("“") || t.hasSuffix("\"") ? t + "." : t) : t + "."
        }
        let text: String
        if let e = error as? CoreError {
            switch e {
            case .Database(let m): text = "Der Tresor meldet einen Fehler: " + satz(m)
            case .WrongKey: text = "Der Schlüssel passt nicht zum Tresor."
            case .NotFound(let was): text = "Nicht gefunden: " + satz(was)
            case .InvalidInput(let m): text = satz(m)
            case .MissingSetting(let key): text = "Eine Einstellung fehlt: " + satz(key)
            case .Network(let m): text = "Keine Verbindung zur Bank: " + satz(m)
            case .Bank(let code, let m):
                var t = "Die Bank meldet: " + satz(m)
                if !code.isEmpty, !m.contains(code) { t += " (Code \(code))" }
                if code == "9370" || m.contains("9370") {
                    t += " Das passiert, wenn bei der Bank mehrere Freigabe-Geräte aktiv sind. Wähle im Zugang unter „Gerät für die Freigabe“ das richtige aus."
                }
                if code == "403", !m.contains("Transaction Search") {
                    t += " Bei einem direkten PayPal-Zugang heißt das: Der App fehlt „Transaction Search“, oder PayPal hat es noch nicht freigeschaltet (das dauert nach dem Einschalten bis zu einigen Stunden)."
                }
                text = t
            case .Authentication(let m): text = "Die Anmeldung bei der Bank ist gescheitert: " + satz(m)
            case .Protocol(let m): text = "Die Antwort der Bank war nicht lesbar: " + satz(m)
            case .BrowserLoginRequired(let m): text = "Die Bank verlangt eine Anmeldung im Browser: " + satz(m)
            case .SessionClosed: text = "Die Sitzung bei der Bank ist beendet. Bitte noch einmal abrufen."
            case .BankingBlocked(let m): text = "Der Zugang ist bei der Bank gesperrt: " + satz(m)
            case .SchemaTooNew: text = "Der Tresor stammt von einer neueren Fassung von GroupBanking. Bitte die App auf diesem Gerät aktualisieren."
            }
        } else {
            text = satz(error.localizedDescription)
        }
        return text.count > 400 ? String(text.prefix(400)) + " …" : text
    }
}
