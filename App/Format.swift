import Foundation
import SwiftUI
import CryptoKit

extension Color {
    /// Farben der Beträge, abgenommen aus Outbank (16.12.2026).
    static let minus = Color(red: 220 / 255, green: 105 / 255, blue: 78 / 255)   // wie Outbank
    static let plus = Color(red: 82 / 255, green: 166 / 255, blue: 90 / 255)
    static let vorgemerkt = Color(red: 0.90, green: 0.52, blue: 0.10)
}

enum Format {
    private static let euro: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "de_DE")
        return f
    }()

    static func betrag(_ cents: Int64, _ waehrung: String = "EUR") -> String {
        euro.currencyCode = waehrung.isEmpty ? "EUR" : waehrung
        return euro.string(from: NSNumber(value: Double(cents) / 100)) ?? "\(cents)"
    }

    /// "2026-12-14" → "14.12.2026"
    static func datum(_ iso: String) -> String {
        let t = iso.prefix(10).split(separator: "-")
        guard t.count == 3 else { return iso }
        return "\(t[2]).\(t[1]).\(t[0])"
    }

    private static let monate = ["Jan.", "Feb.", "März", "Apr.", "Mai", "Juni", "Juli", "Aug.", "Sept.", "Okt.", "Nov.", "Dez."]

    /// Datum in der Umsatzliste: "Heute", "Gestern", sonst "14. Dez."
    static func listendatum(_ iso: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        if let tag = f.date(from: String(iso.prefix(10))) {
            if Calendar.current.isDateInToday(tag) { return "Heute" }
            if Calendar.current.isDateInYesterday(tag) { return "Gestern" }
        }
        return kurzdatum(iso)
    }

    /// "2026-12-14" → "14. Dez."
    static func kurzdatum(_ iso: String) -> String {
        let t = iso.prefix(10).split(separator: "-")
        guard t.count == 3, let m = Int(t[1]), let d = Int(t[2]), (1...12).contains(m) else { return iso }
        return "\(d). \(monate[m - 1])"
    }

    /// Kopf eines Tages: "Heute, 16. Dez.", "Gestern, 15. Dez.", sonst "Montag, 14. Dez."
    static func tageskopf(_ iso: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "yyyy-MM-dd"
        guard let tag = f.date(from: String(iso.prefix(10))) else { return iso }
        let k = Calendar.current
        let vorne: String
        if k.isDateInToday(tag) { vorne = "Heute" }
        else if k.isDateInYesterday(tag) { vorne = "Gestern" }
        else { f.dateFormat = "EEEE"; vorne = f.string(from: tag) }
        var text = "\(vorne), \(kurzdatum(iso))"
        if !k.isDate(tag, equalTo: Date(), toGranularity: .year) { text += " " + iso.prefix(4) }
        return text
    }

    /// Zweck für die Umsatzliste: ohne die ausgeschriebenen SEPA-Referenzen, die manche Banken
    /// (comdirect) anhängen. Der vollständige Text steht in den Einzelheiten.
    static func listenzweck(_ text: String) -> String {
        var ende = text.endIndex
        for marke in ["End-to-End-Ref.:", "Mandatsref.:", "Gläubiger-ID:"] {
            if let r = text.range(of: marke), r.lowerBound < ende { ende = r.lowerBound }
        }
        var s = String(text[..<ende]).trimmingCharacters(in: .whitespaces)
        if let r = s.range(of: #"\s*\b(CORE|COR1|B2B)\s*/$"#, options: .regularExpression) { s.removeSubrange(r) }
        // Kreditkarte per FinTS (Miles & More): Die Bank stellt jedem Zweck dieses Wort voran.
        if let r = s.range(of: #"^Kreditkartenumsatz\b[\s:,-]*"#, options: [.regularExpression, .caseInsensitive]) { s.removeSubrange(r) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// IBAN in Vierergruppen; alles andere (Kartennummer, E-Mail-Adresse) unverändert.
    static func ibanGruppen(_ iban: String) -> String {
        let n = iban.replacingOccurrences(of: " ", with: "")
        guard n.count >= 15, n.prefix(2).allSatisfy(\.isLetter) else { return iban }
        return stride(from: 0, to: n.count, by: 4).map { i in
            String(n[n.index(n.startIndex, offsetBy: i)..<n.index(n.startIndex, offsetBy: min(i + 4, n.count))])
        }.joined(separator: " ")
    }

    /// Zeile unter dem Kontonamen in der Kontenliste: die ganze IBAN, sonst die Kontonummer (PayPal: E-Mail-Adresse), sonst die Bank.
    static func kontoKennung(_ bank: String, _ iban: String, _ nummer: String) -> String {
        if !iban.isEmpty { return ibanGruppen(iban) }
        return nummer.isEmpty ? bank : nummer
    }

    /// Letzter Abruf in der Kontenliste: heute die Uhrzeit, sonst „Gestern“ oder das Datum.
    static func abrufstand(_ d: Date) -> String {
        let k = Calendar.current, f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        if k.isDateInToday(d) { f.dateFormat = "HH:mm"; return f.string(from: d) }
        if k.isDateInYesterday(d) { return "Gestern" }
        f.dateFormat = "yyyy-MM-dd"
        let iso = f.string(from: d)
        return k.isDate(d, equalTo: Date(), toGranularity: .year) ? kurzdatum(iso) : "\(kurzdatum(iso)) \(iso.prefix(4))"
    }

    static func kurznummer(_ iban: String, _ nummer: String) -> String {
        let n = iban.isEmpty ? nummer : iban
        if n.contains("@") { return n }   // PayPal: die E-Mail-Adresse ganz, nur so sind die Konten zu unterscheiden
        return n.count > 4 ? "…" + n.suffix(4) : n
    }

    /// Zeile unter dem Kontonamen: Bank und Kurznummer; bei einer E-Mail-Adresse (PayPal) nur die Adresse.
    static func unterzeile(_ bank: String, _ iban: String, _ nummer: String) -> String {
        let n = kurznummer(iban, nummer)
        if n.contains("@") { return n }
        return [bank, n].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func monogramm(_ name: String) -> String {
        String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }
}

import GiroCrabCore

extension Account {
    /// Website der Bank für das Logo (Zuordnung des Kerns über Konnektor, BIC oder Bankgruppe).
    /// Eigene Angabe (in GroupBanking gespeichert) geht vor; Miles-&-More-Karten bekommen ihre eigene Marke.
    var logoDomain: String? {
        if FileManager.default.fileExists(atPath: Account.eigenesBild(id).path) { return "datei:\(id)" }
        if let eigen = UserDefaults.standard.string(forKey: Account.logoSchluessel(id)), !eigen.isEmpty { return eigen }
        if name.localizedCaseInsensitiveContains("miles & more") || name.localizedCaseInsensitiveContains("miles and more") {
            return "miles-and-more.com"
        }
        return institutionDomain(connector: connector, kind: kind, iban: iban, bankName: bankName)
    }

    static func logoSchluessel(_ id: Int64) -> String { "logo.konto.\(id)" }

    /// Kennung, die auf allen Geräten gleich ist (die Nummern des Kerns sind es nicht): IBAN oder Kontonummer.
    /// Konten ohne beides (ohne Online-Zugang, Bargeld) nehmen die Abgleich-Kennung des Kerns.
    var kennung: String {
        let roh = iban.isEmpty ? accountNumber : iban
        let k = String(roh.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return k.isEmpty ? Account.ersatzKennungen.wert(id) : k
    }

    /// Abgleich-Kennungen des Kerns für Konten ohne IBAN und Kontonummer, vom Modell beim Laden gefüllt.
    static let ersatzKennungen = ErsatzKennungen()

    /// Die Kennung als Hash: So heißen Dateien und Einträge im iCloud-Ordner, die IBAN selbst steht dort nicht.
    var wolke: String {
        let k = kennung
        guard !k.isEmpty else { return "" }
        return SHA256.hash(data: Data(("konto|" + k).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Ablage eines eigenen Logobilds je Konto.
    static func eigenesBild(_ id: Int64) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(Tresor.ordnerName)/Logos/konto-\(id).png")
    }
}

/// Ablage der Ersatzkennungen; wird auch vom Abgleich außerhalb des Hauptthreads gelesen.
final class ErsatzKennungen: @unchecked Sendable {
    private let sperre = NSLock()
    private var werte: [Int64: String] = [:]
    func wert(_ id: Int64) -> String { sperre.lock(); defer { sperre.unlock() }; return werte[id] ?? "" }
    func setzen(_ neu: [Int64: String]) { sperre.lock(); werte = neu; sperre.unlock() }
}
