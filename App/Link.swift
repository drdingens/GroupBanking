import SwiftUI
import GiroCrabCore

/// Überweisungsentwurf aus einem Link `groupbanking://ueberweisung?name=…&iban=…&betrag=…&zweck=…&von=…`
/// (etwa aus dem Gutschrift-Werkzeug des Shops). Der Link öffnet nur das ausgefüllte Überweisungsfenster;
/// gesendet wird ausschließlich durch den Nutzer. Jede Website kann so einen Link setzen, deshalb ist die
/// Annahme in der Vorgabe aus, und das Fenster sagt deutlich, woher die Angaben stammen.
@MainActor
enum Ueberweisungslink {
    static var an: Bool {
        get { UserDefaults.standard.bool(forKey: "link.an") }
        set { UserDefaults.standard.set(newValue, forKey: "link.an") }
    }
    /// Ein Link, der bei gesperrter App kam: Er wird erst nach dem Entsperren ausgewertet.
    private static var wartet: URL?

    struct Fehler: Error { let text: String }

    static func oeffnen(_ url: URL) {
        guard url.scheme?.lowercased() == "groupbanking" else { return }
        if Kern.sperre.gesperrt || Kern.modell.tresor == nil { wartet = url; return }
        wartet = nil
        let m = Kern.modell
        guard an else {
            m.fehler = "Ein Link wollte eine Überweisung vorbereiten. Überweisungslinks sind ausgeschaltet; der Schalter steht in den Einstellungen unter Sicherheit."
            return
        }
        switch lesen(url) {
        case .failure(let f): m.fehler = "Der Überweisungslink wurde nicht übernommen. " + f.text
        case .success(let e):
            // Läuft schon eine Rückfrage zu einem Link, bleibt es bei diesem: Bestätigt wird, was angezeigt ist.
            if m.ueberweisungOffen { if m.linkWartet == nil { m.linkWartet = e } }
            else { m.ueberweisungEntwurf = e; m.ueberweisungOffen = true }
        }
    }

    static func nachEntsperren() { if let u = wartet { oeffnen(u) } }

    /// Prüft den Link wie `prepare_transfer` im KI-Adapter. Unbekannte oder doppelte Parameter sind ein Fehler.
    static func lesen(_ url: URL) -> Result<Modell.UeberweisungEntwurf, Fehler> {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.host?.lowercased() == "ueberweisung",
              c.path.isEmpty || c.path == "/", c.port == nil, c.user == nil, c.password == nil, c.fragment == nil else {
            return .failure(Fehler(text: "Die Adresse ist unbekannt (erwartet wird groupbanking://ueberweisung)."))
        }
        var werte: [String: String] = [:]
        for q in c.queryItems ?? [] {
            guard ["name", "iban", "betrag", "zweck", "von"].contains(q.name) else { return .failure(Fehler(text: "Unbekannte Angabe „\(q.name)“.")) }
            guard werte[q.name] == nil else { return .failure(Fehler(text: "Die Angabe „\(q.name)“ steht doppelt im Link.")) }
            werte[q.name] = q.value ?? ""
        }
        let name = (werte["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let iban = (werte["iban"] ?? "").uppercased()
        let betrag = werte["betrag"] ?? ""
        let zweck = (werte["zweck"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .failure(Fehler(text: "Der Empfänger fehlt.")) }
        if name.count > 70 { return .failure(Fehler(text: "Der Empfänger ist länger als 70 Zeichen.")) }
        if iban.isEmpty { return .failure(Fehler(text: "Die IBAN fehlt.")) }
        if iban.contains(where: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) { return .failure(Fehler(text: "Die IBAN enthält Leerzeichen oder andere Zeichen.")) }
        if !validateIban(iban: iban) { return .failure(Fehler(text: "Die IBAN ist ungültig (Prüfziffer).")) }
        guard betrag.range(of: #"^[0-9]{1,9}\.[0-9]{2}$"#, options: .regularExpression) != nil,
              let cent = Int64(betrag.replacingOccurrences(of: ".", with: "")), cent > 0 else {
            return .failure(Fehler(text: "Der Betrag fehlt oder hat nicht die Form 12.34 (Euro mit Punkt, zwei Nachkommastellen, größer als null)."))
        }
        if zweck.count > 140 { return .failure(Fehler(text: "Der Verwendungszweck ist länger als 140 Zeichen.")) }
        // Absenderkonto: nur vorwählen, wenn genau ein Konto mit dieser IBAN überweisen kann; der Nutzer kann es ändern.
        var konto: Int64?
        var hinweis = ""
        if let von = werte["von"]?.uppercased() {
            if von.contains(where: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) || !validateIban(iban: von) {
                return .failure(Fehler(text: "Die IBAN des Absenderkontos („von“) ist ungültig."))
            }
            let passend = Kern.modell.alleKonten.filter { $0.connectionId != nil && $0.iban.uppercased().filter { !$0.isWhitespace } == von }
            if passend.count == 1 { konto = passend[0].id } else { hinweis = "Absenderkonto aus dem Link nicht gefunden. Bitte das Konto selbst wählen." }
        }
        return .success(Modell.UeberweisungEntwurf(konto: konto, name: name, iban: iban, betrag: Ueberweisung.betragText(cent), zweck: zweck,
                                                   hinweis: hinweis, ausLink: true))
    }
}
