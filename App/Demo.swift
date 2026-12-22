#if DEMO
import Foundation
import SwiftUI
import GiroCrabCore

/// Demo-Fassung für Handbuch und Webseite: eigener Tresor mit erfundenen Konten und Umsätzen,
/// ohne iCloud, ohne Sperre, ohne Links. Alle Namen, Beträge und Nummern sind ausgedacht.
/// Startargumente wählen die Ansicht für ein Bild, zum Beispiel `-demo.konto Gemeinschaftskonto`.
enum Demo {
    /// Fester Schlüssel: In diesem Tresor steht nichts Echtes.
    static let schluessel = Data(repeating: 0x5A, count: 32)

    // MARK: Konten

    struct Konto {
        let name: String
        let art: AccountKind
        let ende: Int64          // Kontostand heute in Cent
        let gruppe: String
        let symbol: String       // Suchbegriff im App Store für das Kontosymbol
    }

    static let obergruppen: [(String, [String])] = [
        ("Privat", ["Alltag", "Sparen"]),
        ("Geschäftlich", ["Klangwerk"]),
    ]
    static let gruppenOhneOber = ["Kredit"]

    static let konten: [Konto] = [
        Konto(name: "Gemeinschaftskonto", art: .checking, ende: 4_826_37, gruppe: "Alltag", symbol: "Sparkasse"),
        Konto(name: "Girokonto Max", art: .checking, ende: 2_139_84, gruppe: "Alltag", symbol: "DKB"),
        Konto(name: "Kreditkarte", art: .creditCard, ende: -186_40, gruppe: "Alltag", symbol: "DKB"),
        Konto(name: "PayPal privat", art: .paymentService, ende: 64_90, gruppe: "Alltag", symbol: "PayPal"),
        Konto(name: "Tagesgeld", art: .savings, ende: 18_412_55, gruppe: "Sparen", symbol: "Consorsbank"),
        Konto(name: "Bitpanda", art: .savings, ende: 3_275_18, gruppe: "Sparen", symbol: "Bitpanda"),
        Konto(name: "Geschäftskonto", art: .checking, ende: 14_873_52, gruppe: "Klangwerk", symbol: "Postbank"),
        Konto(name: "PayPal Shop", art: .paymentService, ende: 2_143_90, gruppe: "Klangwerk", symbol: "PayPal"),
        Konto(name: "Stripe", art: .paymentService, ende: 1_318_72, gruppe: "Klangwerk", symbol: "Stripe Dashboard"),
        Konto(name: "SumUp", art: .paymentService, ende: 486_15, gruppe: "Klangwerk", symbol: "SumUp"),
    ]

    static let darlehen = "7012345678"

    // MARK: Füllen

    /// Legt die Demo-Daten an, wenn der Tresor noch leer ist.
    static func fuellen(_ t: Vault) throws {
        guard try t.listAccounts().isEmpty else { return }
        var zufall = Zufall(17)
        var ids: [String: Int64] = [:]
        var gruppen: [String: String] = [:]
        for (ober, kinder) in obergruppen {
            let o = try t.createUserGroup(name: ober, sfSymbol: Modell.oberSymbol)
            for k in kinder {
                let g = try t.createUserGroup(name: k, sfSymbol: "folder")
                try t.setUserGroupParent(uuid: g, parentUuid: o)
                gruppen[k] = g
            }
        }
        for k in gruppenOhneOber { gruppen[k] = try t.createUserGroup(name: k, sfSymbol: "folder") }

        for k in konten {
            let buchungen = umsaetze(k.name, &zufall)
            let summe = buchungen.reduce(0) { $0 + $1.amountCents }
            let id = try t.createOfflineAccount(name: k.name, kind: k.art, currency: "EUR", openingCents: k.ende - summe)
            ids[k.name] = id
            for b in buchungen { _ = try t.saveManualBooking(accountId: id, bookingId: nil, setup: b) }
            try t.moveAccountToGroup(accountId: id, groupUuid: gruppen[k.gruppe], index: nil)
        }

        // Hauskredit ohne Online-Zugang: Stand laut Jahresauszug, Raten vom Gemeinschaftskonto
        let haus = try t.createManualLoan(setup: LoanSetup(
            name: "Haus", originalCents: 250_000_00, anchorDate: jahrEnde(), anchorBalanceCents: 186_524_10,
            interestRatePpm: 31_500, matchExpr: darlehen))
        try t.moveAccountToGroup(accountId: haus, groupUuid: gruppen["Kredit"], index: nil)
        try? t.setLoanRatePeriods(accountId: haus, periods: [LoanRatePeriod(until: "2024-06-30", ratePpm: 12_500)])

        // Fast alles gelesen; die neuesten Umsätze bleiben ungelesen.
        var f = BookingFilter(accountIds: [], categoryId: nil, includeSubcategories: false, uncategorizedOnly: false,
                              search: nil, dateFrom: nil, dateTo: nil, limit: 1000, offset: 0, scope: .all,
                              merchantKey: nil, direction: .all, checked: nil, wholeDays: false, withBalances: false)
        var alle: [Booking] = []
        while true {
            let seite = try t.listTransactions(filter: f).transactions
            alle += seite
            if seite.count < 1000 { break }
            f.offset += 1000
        }
        // Gebührenzeilen bleiben gelesen: Die App zeigt sie in der Zeile ihrer Zahlung, sie zählen nicht mit.
        // Große Abbuchungen (Miete) bleiben gelesen, damit die Summe der Ungelesenen freundlich aussieht.
        let wahl = alle.filter { $0.purpose != "Gebühr" && $0.amountCents > -50_000 }.sorted { $0.bookingDate > $1.bookingDate }.prefix(7)
        // Die Gebühr einer ungelesenen Zahlung bleibt mit ihr ungelesen (gleiches Konto, gleicher Tag).
        let gebuehren = alle.filter { f in f.purpose == "Gebühr" && wahl.contains { $0.accountId == f.accountId && $0.bookingDate == f.bookingDate && $0.amountCents > 0 } }
        let neueste = Set(wahl.map(\.id) + gebuehren.map(\.id))
        try t.setCheckedForIds(ids: alle.map(\.id).filter { !neueste.contains($0) }, checked: true)
        try t.setCheckedForIds(ids: Array(neueste), checked: false)
        // Die Kreditgruppe zeigt keine Summe (Einstellungen › Summen).
        if let k = gruppen["Kredit"] { UserDefaults.standard.set(false, forKey: "summe.\(k)") }
    }

    // MARK: Umsätze

    private static func tag(_ vorTagen: Int) -> String {
        let d = Calendar(identifier: .gregorian).date(byAdding: .day, value: -vorTagen, to: Date())!
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    private static func jahrEnde() -> String {
        let j = Calendar(identifier: .gregorian).component(.year, from: Date()) - 1
        return "\(j)-12-31"
    }

    /// Monatstage der letzten Monate: (Tage zurück) für einen festen Tag im Monat, nur Vergangenes.
    private static func monatlich(_ tagImMonat: Int, monate: Int = 4) -> [Int] {
        let cal = Calendar(identifier: .gregorian)
        let heute = Date()
        return (0..<monate).compactMap { m in
            guard let monat = cal.date(byAdding: .month, value: -m, to: heute) else { return nil }
            var c = cal.dateComponents([.year, .month], from: monat)
            c.day = min(tagImMonat, cal.range(of: .day, in: .month, for: monat)?.count ?? 28)
            guard let d = cal.date(from: c), d <= heute else { return nil }
            return cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: heute)).day
        }
    }

    private static func b(_ vor: Int, _ cent: Int64, _ name: String, _ zweck: String) -> ManualBookingSetup {
        ManualBookingSetup(bookingDate: tag(vor), amountCents: cent, counterparty: name, purpose: zweck, categoryId: nil, note: "")
    }

    private static func umsaetze(_ konto: String, _ z: inout Zufall) -> [ManualBookingSetup] {
        var l: [ManualBookingSetup] = []
        switch konto {
        case "Gemeinschaftskonto":
            for v in monatlich(28) { l.append(b(v, 4_312_80, "Weber & Partner Ingenieure GmbH", "Gehalt Erika Muster")) }
            for v in monatlich(10) { l.append(b(v, 510_00, "Familienkasse", "Kindergeld")) }
            for v in monatlich(30, monate: 12) {
                l.append(b(v, -1_150_00, "Sparkasse", "Darl.-Leistung \(darlehen) Tilgung und Zinsen"))
            }
            for v in monatlich(2) { l.append(b(v, -138_00, "Stadtwerke Musterstadt", "Abschlag Strom und Gas")) }
            for v in monatlich(5) { l.append(b(v, -49_95, "Telekom Deutschland GmbH", "Festnetz und Internet")) }
            for v in monatlich(1) { l.append(b(v, -500_00, "Erika und Max Muster", "Sparrate Tagesgeld")) }
            for v in monatlich(15) { l.append(b(v, -89_40, "Allianz Versicherungs-AG", "Wohngebäude und Hausrat")) }
            for v in monatlich(20) { l.append(b(v, -60_00, "Musikschule Musterstadt", "Unterricht Lea")) }
            l.append(b(46, -55_08, "Rundfunk ARD, ZDF, DRadio", "Rundfunkbeitrag"))
            for v in stride(from: 1, to: 100, by: 4) {
                let laden = ["REWE", "EDEKA", "ALDI SÜD", "dm-drogerie markt", "Bäckerei Kamps"][z.n(5)]
                l.append(b(v, -Int64(1_800 + z.n(9_000)), laden, "Kartenzahlung"))
            }
        case "Girokonto Max":
            for v in monatlich(27) { l.append(b(v, 1_986_40, "Musikschule Musterstadt", "Gehalt Max Muster")) }
            for v in monatlich(3) { l.append(b(v, -10_99, "Spotify", "Spotify Family")) }
            for v in monatlich(1) { l.append(b(v, -39_90, "FitX Deutschland", "Mitgliedsbeitrag")) }
            for v in monatlich(18) { l.append(b(v, -400_00, "Erika und Max Muster", "Haushaltsgeld")) }
            for v in stride(from: 2, to: 100, by: 9) {
                let p = [("Aral Tankstelle", "Kartenzahlung"), ("Deutsche Bahn", "Fahrkarte"), ("Thalia", "Kartenzahlung"),
                         ("Café Ludwig", "Kartenzahlung")][z.n(4)]
                l.append(b(v, -Int64(900 + z.n(7_500)), p.0, p.1))
            }
        case "Kreditkarte":
            for v in stride(from: 3, to: 100, by: 6) {
                let p = ["Amazon", "Lufthansa", "Booking.com", "Apple", "IKEA"][z.n(5)]
                l.append(b(v, -Int64(1_500 + z.n(14_000)), p, "Kartenumsatz"))
            }
            for v in monatlich(25) { l.append(b(v, 420_00, "Ausgleich", "Lastschrift vom Girokonto")) }
        case "PayPal privat":
            for v in stride(from: 6, to: 100, by: 17) {
                let p = ["eBay Kleinanzeigen", "Etsy", "Zalando", "Steam"][z.n(4)]
                l.append(b(v, -Int64(800 + z.n(5_000)), p, "Zahlung"))
            }
            for v in monatlich(12, monate: 3) { l.append(b(v, 50_00, "Max Muster", "Aufladung")) }
        case "Tagesgeld":
            for v in monatlich(1) { l.append(b(v, 500_00, "Erika und Max Muster", "Sparrate Tagesgeld")) }
            for v in monatlich(31) { l.append(b(v, 44_37, "Consorsbank", "Zinsen")) }
        case "Bitpanda":
            for v in monatlich(15) { l.append(b(v, 100_00, "Sparplan", "Sparplan ETF und Bitcoin")) }
            l.append(b(33, 212_40, "Kursgewinn", "Bewertung"))
        case "Geschäftskonto":
            let kunden = ["Anna Schneider", "Jonas Becker", "Musikverein Talheim e. V.", "Laura Hoffmann", "Felix Wagner",
                          "Grundschule am Park", "Sophie Richter", "Tobias Klein"]
            for v in stride(from: 1, to: 100, by: 3) {
                let k = kunden[z.n(kunden.count)]
                l.append(b(v, Int64(4_900 + z.n(38_000)), k, "Rechnung R-2026-\(400 + z.n(500))"))
            }
            for v in monatlich(8) { l.append(b(v, -1_240_00, "Holzwerkstatt Berger", "Einkauf Rahmen und Felle")) }
            for v in monatlich(14) { l.append(b(v, -385_00, "DHL Paket GmbH", "Versandkosten")) }
            for v in monatlich(22) { l.append(b(v, -950_00, "Ladenmiete Hauptstraße 12", "Miete")) }
            for v in monatlich(10) { l.append(b(v, -1_812_00, "Finanzamt Musterstadt", "Umsatzsteuer")) }
            for v in stride(from: 4, to: 100, by: 7) { l.append(b(v, Int64(30_000 + z.n(90_000)), "Stripe Payments Europe", "Auszahlung")) }
            for v in stride(from: 5, to: 100, by: 14) { l.append(b(v, Int64(20_000 + z.n(40_000)), "SumUp Payments", "Auszahlung")) }
        case "PayPal Shop":
            for v in stride(from: 1, to: 100, by: 2) {
                let betrag = Int64(2_900 + z.n(24_000))
                l.append(b(v, betrag, ["Emma Krause", "Paul Neumann", "Mia Schwarz", "Ben Zimmermann", "Lena Braun"][z.n(5)], "Bestellung \(10_400 + z.n(900))"))
                l.append(b(v, -(betrag * 249 / 10_000 + 35), "PayPal", "Gebühr"))
            }
            for v in monatlich(16) { l.append(b(v, -1_500_00, "Klangwerk Musikinstrumente", "Abbuchung auf Geschäftskonto")) }
        case "Stripe":
            for v in stride(from: 1, to: 100, by: 2) {
                let betrag = Int64(3_900 + z.n(26_000))
                l.append(b(v, betrag, ["David Lange", "Clara Fuchs", "Noah Peters", "Hannah Scholz"][z.n(4)], "Bestellung \(10_400 + z.n(900))"))
                l.append(b(v, -(betrag * 15 / 1_000 + 25), "Stripe", "Gebühr"))
            }
            for v in stride(from: 4, to: 100, by: 7) { l.append(b(v, -Int64(30_000 + z.n(90_000)), "Klangwerk Musikinstrumente", "Auszahlung")) }
        case "SumUp":
            for v in stride(from: 2, to: 100, by: 4) {
                let betrag = Int64(1_500 + z.n(12_000))
                l.append(b(v, betrag, "Kartenzahlung", "Verkauf im Laden"))
                l.append(b(v, -(betrag * 139 / 10_000), "SumUp", "Gebühr"))
            }
            for v in stride(from: 5, to: 100, by: 14) { l.append(b(v, -Int64(20_000 + z.n(40_000)), "Klangwerk Musikinstrumente", "Auszahlung")) }
        default: break
        }
        return l
    }

    // MARK: Nach dem Start

    /// Kontosymbole aus dem App Store und die Ansicht aus den Startargumenten.
    @MainActor static func nachStart() async {
        let m = Kern.modell
        let fertig = m.alleKonten.contains { FileManager.default.fileExists(atPath: Account.eigenesBild($0.id).path) }
        if !fertig {
            for k in konten {
                guard let konto = m.alleKonten.first(where: { $0.name == k.name }) else { continue }
                let treffer = await Kern.logos.appSymbole(suche: k.symbol)
                var diag = UserDefaults.standard.stringArray(forKey: "demo.diag") ?? []
                diag.append("\(k.name): \(treffer.count) \(treffer.prefix(3).map(\.name))")
                UserDefaults.standard.set(diag, forKey: "demo.diag")
                if let t = treffer.first(where: { k.symbol.localizedCaseInsensitiveContains($0.name) || $0.name.localizedCaseInsensitiveContains(k.symbol) })
                    ?? treffer.first(where: \.finanzen) {
                    await Kern.logos.appSymbolUebernehmen(t, konto: konto.id)
                }
            }
            if let haus = m.alleKonten.first(where: { $0.name == "Haus" }),
               let t = await Kern.logos.appSymbole(suche: "Sparkasse").first(where: \.finanzen) {
                await Kern.logos.appSymbolUebernehmen(t, konto: haus.id)
            }
        }
        let d = UserDefaults.standard
        if let name = d.string(forKey: "demo.konto"), let k = m.alleKonten.first(where: { $0.name == name }) {
            m.auswahl = k.id
            #if os(iOS)
            m.kontoOffen = true
            #endif
        }
        if d.bool(forKey: "demo.ungelesen") { m.alleUngelesenen = true }
        if let suche = d.string(forKey: "demo.buchung") {
            try? await Task.sleep(for: .milliseconds(600))
            m.gewaehlteBuchung = m.buchungen.first { $0.counterparty == suche }?.id
        }
        if d.bool(forKey: "demo.ueberweisung") {
            m.ueberweisungEntwurf = Modell.UeberweisungEntwurf(
                konto: m.alleKonten.first { $0.name == "Geschäftskonto" }?.id, name: "Holzwerkstatt Berger",
                iban: "DE02 1203 0000 0000 2020 51", betrag: "1.240,00", zweck: "Rechnung 2026-118")
            m.ueberweisungOffen = true
        }
    }
}

/// Fester Zufall, damit die Demo bei jedem Anlegen gleich aussieht.
struct Zufall {
    private var s: UInt64
    init(_ start: UInt64) { s = start }
    mutating func n(_ grenze: Int) -> Int {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Int((s >> 33) % UInt64(grenze))
    }
}
#endif
