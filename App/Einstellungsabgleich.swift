import Foundation
import CryptoKit
import GiroCrabCore

/// Gleicht Einstellungen zwischen den Geräten ab, die nicht im Tresor liegen: Darstellung, Abruf-Abstände,
/// letzter Abruf je Konto, Website für das Logo. Sie stehen in „Abgleich/einstellungen.json“ mit dem Zeitpunkt
/// der Änderung; je Einstellung gewinnt die neuere. Konten und Zugänge tragen dort Kennungen, die auf allen
/// Geräten gleich sind (die Nummern des Kerns sind es nicht).
/// Je Gerät bleiben: Sperre, Hintergrundabruf, der Schalter für den Abgleich selbst, auf- und zugeklappte Gruppen.
extension Abgleich {
    struct Eintrag: Codable, Equatable, Sendable { var w: String; var t: Double }

    private enum Art { case wahr, zahl, kommazahl, text }
    private struct Feld { let fern: String; let lokal: String; let art: Art; let konto: Int64?; var pinVon: Int64? = nil }

    private static let fest: [(String, Art)] = [
        ("gruppe.nurKopf", .wahr), ("ober.summe", .wahr), ("badge.an", .wahr), ("stripe.eineZeile", .wahr), ("paypal.einzuegeAus", .wahr),
        (Logos.bankenSchluessel, .wahr), (Logos.haendlerSchluessel, .wahr),
    ]

    /// Kennung eines Zugangs ohne den Anmeldenamen im Klartext: die geräteübergreifende Kennung des Kerns.
    /// Sie unterscheidet auch gleichartige Zugänge (mehrere PayPal-Konten ohne Anmeldename).
    private static func kennung(_ z: BankConnection, _ m: Modell) -> String {
        if let k = try? m.tresor?.connectionSyncKey(connectionId: z.id), !k.isEmpty { return "s" + k.prefix(16) }
        let roh = "\(z.connector)|\(z.bankCode)|\(z.loginName)"
        return SHA256.hash(data: Data(roh.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private func felder(_ m: Modell) -> [Feld] {
        var f = Self.fest.map { Feld(fern: $0.0, lokal: $0.0, art: $0.1, konto: nil) }
        for z in m.zugaenge {
            f.append(Feld(fern: "abruf.abstand.z:\(Self.kennung(z, m))", lokal: "abruf.abstand.\(z.id)", art: .zahl, konto: nil))
            f.append(Feld(fern: "abruf.tag.z:\(Self.kennung(z, m))", lokal: "abruf.tag.\(z.id)", art: .zahl, konto: nil))
            // „PIN gespeichert“ oder „PIN gelöscht“: Das Löschen gilt für alle Geräte.
            f.append(Feld(fern: "pin.z:\(Self.kennung(z, m))", lokal: "pin.stand.\(z.id)", art: .wahr, konto: nil, pinVon: z.id))
        }
        for g in m.gruppen where !g.isUngrouped {
            f.append(Feld(fern: "summe.\(g.uuid)", lokal: "summe.\(g.uuid)", art: .wahr, konto: nil))
            f.append(Feld(fern: "einrechnen.\(g.uuid)", lokal: "einrechnen.\(g.uuid)", art: .wahr, konto: nil))
        }
        // Konten stehen mit dem Hash ihrer Kennung in der Datei („kh:“), nicht mit der IBAN („k:“, bis 18.12.2026).
        for k in m.alleKonten where !k.kennung.isEmpty {
            f.append(Feld(fern: "abruf.abstand.kh:\(k.wolke)", lokal: "abruf.abstand.konto.\(k.id)", art: .zahl, konto: nil))
            f.append(Feld(fern: "abruf.tag.kh:\(k.wolke)", lokal: "abruf.tag.konto.\(k.id)", art: .zahl, konto: nil))
            f.append(Feld(fern: "abruf.zuletzt.kh:\(k.wolke)", lokal: "abruf.konto.zuletzt.\(k.id)", art: .kommazahl, konto: nil))
            f.append(Feld(fern: "logo.kh:\(k.wolke)", lokal: Account.logoSchluessel(k.id), art: .text, konto: k.id))
        }
        return f
    }

    /// Einträge früherer Fassungen, die die IBAN im Schlüssel tragen.
    nonisolated static func alt(_ schluessel: String) -> Bool {
        ["abruf.abstand.k:", "abruf.zuletzt.k:", "logo.k:"].contains { schluessel.hasPrefix($0) }
    }

    private static func lesen(_ f: Feld) -> String? {
        let d = UserDefaults.standard
        guard d.object(forKey: f.lokal) != nil else { return nil }
        switch f.art {
        case .wahr: return d.bool(forKey: f.lokal) ? "1" : "0"
        case .zahl: return String(d.integer(forKey: f.lokal))
        case .kommazahl: return String(Int(d.double(forKey: f.lokal)))
        case .text: return d.string(forKey: f.lokal) ?? ""
        }
    }

    func einstellungenAbgleichen(_ m: Modell) async {
        let d = UserDefaults.standard
        let felder = felder(m)
        var stand = (d.dictionary(forKey: "abgleich.einst.stand") as? [String: String]) ?? [:]
        var zeit = (d.dictionary(forKey: "abgleich.einst.zeit") as? [String: Double]) ?? [:]
        stand = stand.filter { !Self.alt($0.key) }
        zeit = zeit.filter { !Self.alt($0.key) }
        let jetzt = Date().timeIntervalSince1970
        // Was sich hier seit dem letzten Abgleich geändert hat, bekommt den Zeitpunkt von jetzt.
        var lokal: [String: Eintrag] = [:]
        for f in felder {
            guard let w = Self.lesen(f) else { continue }
            if stand[f.fern] != w { zeit[f.fern] = jetzt; stand[f.fern] = w }
            lokal[f.fern] = Eintrag(w: w, t: zeit[f.fern] ?? jetzt)
        }
        let eigene = lokal
        guard let alle = await Task.detached(priority: .utility, operation: { Abgleich.einstellungenTauschen(eigene) }).value else {
            d.set(stand, forKey: "abgleich.einst.stand"); d.set(zeit, forKey: "abgleich.einst.zeit")
            return
        }
        // Was ein anderes Gerät später geändert hat, hier übernehmen.
        for f in felder {
            guard let e = alle[f.fern], e != lokal[f.fern], e.t > (lokal[f.fern]?.t ?? 0) else { continue }
            // Während des Laufs hier geändert: Die eigene Änderung bleibt und geht beim nächsten Lauf hinaus.
            guard Self.lesen(f) == lokal[f.fern]?.w else { continue }
            switch f.art {
            case .wahr:
                let an = e.w == "1"
                if let z = f.pinVon {
                    // Gelingt das Löschen nicht, bleibt der Vermerk unerledigt und kommt beim nächsten Lauf wieder.
                    if !an, !m.pinVomAbgleichLoeschen(z) { continue }
                    d.set(an, forKey: f.lokal)
                    if an { d.removeObject(forKey: "abgleich.gesehen.5") }   // Abbilder neu lesen, die PIN kommt mit
                }
                else if f.lokal == "stripe.eineZeile" { m.stripeEineZeile = an }
                else if f.lokal == "paypal.einzuegeAus" { m.paypalEinzuegeAus = an }
                else if f.lokal == Logos.bankenSchluessel { logos?.banken = an }
                else if f.lokal == Logos.haendlerSchluessel { logos?.haendler = an }
                else { d.set(an, forKey: f.lokal) }
            case .zahl: d.set(Int(e.w) ?? 0, forKey: f.lokal)
            case .kommazahl: d.set(Double(e.w) ?? 0, forKey: f.lokal)
            case .text:
                d.set(e.w, forKey: f.lokal)
                if let k = f.konto { logos?.kontoGeaendert(k) }
            }
            stand[f.fern] = e.w
            zeit[f.fern] = e.t
        }
        m.summenStand += 1
        d.set(stand, forKey: "abgleich.einst.stand")
        d.set(zeit, forKey: "abgleich.einst.zeit")
    }

    /// Liest die gemeinsame Datei, führt sie mit den eigenen Einstellungen zusammen (je Eintrag gewinnt der neuere)
    /// und schreibt sie zurück, wenn sich etwas geändert hat. `nil`: iCloud nicht verfügbar oder Datei noch nicht geladen.
    nonisolated private static func einstellungenTauschen(_ eigene: [String: Eintrag]) -> [String: Eintrag]? {
        let fm = FileManager.default
        guard let wurzel = fm.url(forUbiquityContainerIdentifier: behaelter) else { return nil }
        let ordner = wurzel.appendingPathComponent("Abgleich", isDirectory: true)
        let datei = ordner.appendingPathComponent("einstellungen.json")
        let platzhalter = ordner.appendingPathComponent(".einstellungen.json.icloud")
        if fm.fileExists(atPath: platzhalter.path) {
            try? fm.startDownloadingUbiquitousItem(at: datei)
            return nil
        }
        var fern: [String: Eintrag] = [:]
        if fm.fileExists(atPath: datei.path) {
            var gelesen: Data?
            var koordFehler: NSError?
            NSFileCoordinator().coordinate(readingItemAt: datei, options: [], error: &koordFehler) { url in
                gelesen = try? Data(contentsOf: url)
            }
            guard koordFehler == nil, let gelesen, let d = try? JSONDecoder().decode([String: Eintrag].self, from: gelesen) else { return nil }
            fern = d
        }
        // Alte Einträge mit der IBAN im Schlüssel fallen weg. Zeiten aus der Zukunft (verstellte Uhr) zählen als jetzt,
        // sonst gewönne ein solcher Eintrag auf Dauer.
        let jetzt = Date().timeIntervalSince1970
        var alle = fern.filter { !alt($0.key) }
        for (k, e) in alle where e.t > jetzt + 300 { alle[k] = Eintrag(w: e.w, t: jetzt) }
        for (k, e) in eigene where e.t > (fern[k]?.t ?? 0) { alle[k] = e }
        if alle != fern, let daten = try? JSONEncoder().encode(alle) {
            try? fm.createDirectory(at: ordner, withIntermediateDirectories: true)
            var koordFehler: NSError?
            NSFileCoordinator().coordinate(writingItemAt: datei, options: .forReplacing, error: &koordFehler) { url in
                try? daten.write(to: url, options: .atomic)
            }
        }
        return alle
    }
}
