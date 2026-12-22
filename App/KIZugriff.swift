#if os(macOS)
import SwiftUI
import AppKit
import CryptoKit
import GiroCrabCore

/// KI-Zugriff (nur Mac): stellt die lesende Schnittstelle des Kerns auf einem Socket bereit, solange die App
/// entsperrt ist, und nimmt Überweisungsentwürfe des Adapters an. Ein Entwurf öffnet nur das Überweisungsfenster;
/// gesendet wird ausschließlich durch den Nutzer.
@MainActor @Observable
final class KIZugriff {
    private(set) var freigabe: ShareScope?
    /// Der eben erzeugte Schlüssel. Er wird nur einmal gezeigt; gespeichert ist nur sein Hash.
    private(set) var neuerSchluessel: String?
    private(set) var startFehler: String?
    private(set) var laeuft = false

    /// Überweisungsentwürfe annehmen: eigener Schalter, Vorgabe aus, gilt nur auf diesem Mac.
    var entwuerfeAn: Bool = UserDefaults.standard.bool(forKey: "ki.entwuerfe") {
        didSet { UserDefaults.standard.set(entwuerfeAn, forKey: "ki.entwuerfe"); abgleichen() }
    }

    @ObservationIgnored private var server: LocalApiServer?
    @ObservationIgnored private var waechter: DispatchSourceFileSystemObject?
    @ObservationIgnored private var beendet: NSObjectProtocol?
    /// Kennungen angenommener oder abgelehnter Entwürfe: Dieselbe Datei gilt kein zweites Mal.
    /// Bleibt über einen Neustart erhalten, solange ein Entwurf gelten könnte.
    @ObservationIgnored private var gesehen: [String: Date] = {
        let roh = UserDefaults.standard.dictionary(forKey: "ki.gesehen") as? [String: Double] ?? [:]
        return roh.mapValues { Date(timeIntervalSince1970: $0) }.filter { -$0.value.timeIntervalSinceNow < 2 * KIOrt.frist }
    }() {
        didSet { UserDefaults.standard.set(gesehen.mapValues(\.timeIntervalSince1970), forKey: "ki.gesehen") }
    }

    private var tresor: Vault? { Kern.sperre.gesperrt ? nil : Kern.modell.tresor }

    /// Bringt Socket und Entwurfsordner in den Stand, den Sperre und Einstellungen verlangen.
    /// Aufgerufen beim Sperren, Entsperren und nach jeder Änderung der Freigabe.
    func abgleichen() {
        guard let tresor else { anhalten(); freigabe = nil; neuerSchluessel = nil; return }
        do { freigabe = try tresor.localApiScope() } catch { anhalten(); startFehler = Kern.modell.beschreibung(error); return }
        // Stand von vor dem 19.12.2026 abends: Notizen waren fest aus, damit war die Suche immer gesperrt.
        // Ebenso gilt immer: Ein Assistent ändert hier nichts. Stimmt die gespeicherte Freigabe nicht dazu und lässt
        // sie sich nicht berichtigen, startet der Zugriff nicht.
        if var f = freigabe, f.shareNotes != Self.notizen(f) || f.allowEdits || f.allowRuleEdits {
            f.shareNotes = Self.notizen(f); f.allowEdits = false; f.allowRuleEdits = false
            do { try tresor.setLocalApiScope(scope: f); freigabe = f }
            catch { anhalten(); startFehler = Kern.modell.beschreibung(error); return }
        }
        guard let f = freigabe, f.enabled, !f.tokenSha256.isEmpty else { anhalten(); return }
        if server == nil {
            guard KIOrt.ordnerSichern(KIOrt.ordner) else {
                laeuft = false; startFehler = "Der Ordner für den KI-Zugriff ließ sich nicht anlegen."
                return
            }
            do {
                server = try LocalApiServer.start(vault: tresor, socketPath: KIOrt.socket, onChange: nil)
                laeuft = true; startFehler = nil
            } catch {
                laeuft = false; startFehler = Kern.modell.beschreibung(error)
                return
            }
            if beendet == nil {
                beendet = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { Kern.ki.anhalten() }
                }
            }
        }
        entwuerfeAn ? ordnerBeobachten() : ordnerSchliessen()
    }

    private func anhalten() {
        server?.stop(); server = nil; laeuft = false; startFehler = nil
        ordnerSchliessen()
    }

    // MARK: Einstellungen

    /// Der Kern erlaubt die Suche nur, wenn auch die Notizen geteilt sind. GroupBanking hat kein Feld für Notizen,
    /// deshalb gehen sie mit, sobald die drei sichtbaren Angaben geteilt sind (19.12.2026).
    private static func notizen(_ f: ShareScope) -> Bool { f.shareCounterparty && f.sharePurpose && f.shareAccountNumbers }

    func setzen(_ aendern: (inout ShareScope) -> Void) {
        guard let tresor, var f = freigabe else { return }
        aendern(&f)
        // Kategorien, Tags und Regeln ändert ein Assistent hier nie.
        f.allowEdits = false; f.allowRuleEdits = false; f.shareNotes = Self.notizen(f)
        do { try tresor.setLocalApiScope(scope: f) } catch { Kern.modell.fehler = Kern.modell.beschreibung(error) }
        if !f.enabled { neuerSchluessel = nil }
        abgleichen()
    }

    func schluesselErzeugen() {
        guard let tresor else { return }
        do { neuerSchluessel = try tresor.createLocalApiToken() } catch { Kern.modell.fehler = Kern.modell.beschreibung(error) }
        // Der alte Schlüssel gilt nicht mehr: Socket neu aufsetzen ist nicht nötig, der Kern prüft bei jeder Anfrage.
        abgleichen()
    }

    func widerrufen() {
        guard let tresor else { return }
        do { try tresor.revokeLocalApiToken() } catch { Kern.modell.fehler = Kern.modell.beschreibung(error) }
        neuerSchluessel = nil
        abgleichen()
    }

    func schluesselVergessen() { neuerSchluessel = nil }

    /// Eintrag für die MCP-Konfiguration eines Assistenten; mit Schlüssel nur direkt nach dem Erzeugen.
    func eintrag() -> String {
        let pfad = Bundle.main.executablePath ?? ""
        func q(_ s: String) -> String {
            let d = try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return d.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        }
        return """
        {
          "mcpServers": {
            "groupbanking": {
              "command": \(q(pfad)),
              "args": ["--mcp"],
              "env": { "\(KIOrt.schluesselVariable)": \(q(neuerSchluessel ?? "gcapi_…")) }
            }
          }
        }
        """
    }

    /// Befehl für Claude Code im Terminal.
    func befehl() -> String {
        let pfad = (Bundle.main.executablePath ?? "").replacingOccurrences(of: "'", with: "'\\''")
        return "claude mcp add groupbanking --scope user -e \(KIOrt.schluesselVariable)=\(neuerSchluessel ?? "gcapi_…") -- '\(pfad)' --mcp"
    }

    func kopieren(_ text: String) {
        Plattform.kopieren(text)
        // Mit Schlüssel in der Zwischenablage: nach einer Minute leeren, wenn noch derselbe Text darin liegt.
        guard neuerSchluessel != nil else { return }
        let stand = NSPasteboard.general.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            if NSPasteboard.general.changeCount == stand { NSPasteboard.general.clearContents() }
        }
    }

    // MARK: Überweisungsentwürfe

    private func ordnerBeobachten() {
        guard waechter == nil else { return }
        let ordner = KIOrt.entwuerfe
        guard KIOrt.ordnerSichern(ordner), KIOrt.entwuerfeSicher else { return }
        // Liegengebliebenes von früher ist verfallen. Nur eigene, gewöhnliche Dateien, nichts Fremdes;
        // ein Entwurf, der noch gelten kann, wird gleich gelesen statt gelöscht.
        for d in (try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where KIOrt.eigenerName(d) && KIOrt.echteDatei(d) {
            let alter = (try? d.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow } ?? .infinity
            if d.pathExtension != "json" || alter > KIOrt.frist { try? FileManager.default.removeItem(at: d) }
        }
        let fd = open(ordner.path, O_EVTONLY | O_NOFOLLOW)
        guard fd >= 0 else { return }
        let q = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        q.setEventHandler { MainActor.assumeIsolated { Kern.ki.entwuerfeLesen() } }
        q.setCancelHandler { close(fd) }
        q.resume()
        waechter = q
        // Was zwischen Aufräumen und Beobachten ankam, jetzt lesen.
        entwuerfeLesen()
    }

    /// Ohne Ordner kann der Adapter nichts ablegen und meldet das dem Assistenten. Gelöscht werden nur eigene,
    /// gewöhnliche Dateien in echten Ordnern; der Ordner selbst nur, wenn er danach leer ist.
    private func ordnerSchliessen() {
        waechter?.cancel(); waechter = nil
        let ordner = KIOrt.entwuerfe
        guard KIOrt.entwuerfeSicher else { return }
        for d in (try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil)) ?? []
        where KIOrt.eigenerName(d) && KIOrt.echteDatei(d) {
            try? FileManager.default.removeItem(at: d)
        }
        rmdir(ordner.path)
    }

    private func entwuerfeLesen() {
        let fm = FileManager.default
        guard KIOrt.entwuerfeSicher else { return }
        let alle = ((try? fm.contentsOfDirectory(at: KIOrt.entwuerfe, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { KIOrt.eigenerName($0) && KIOrt.echteDatei($0) }
        // Antworten, die kein Adapter abgeholt hat, und halb Geschriebenes nach einer Minute entfernen.
        for datei in alle where ["antwort", "neu"].contains(datei.pathExtension) {
            let alter = (try? datei.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow } ?? .infinity
            if alter > 60 { try? fm.removeItem(at: datei) }
        }
        gesehen = gesehen.filter { -$0.value.timeIntervalSinceNow < 2 * KIOrt.frist }
        for datei in alle where datei.pathExtension == "json" {
            let daten = try? Data(contentsOf: datei)
            try? fm.removeItem(at: datei)
            let antwort = datei.deletingPathExtension().appendingPathExtension("antwort")
            let (ok, text) = annehmen(daten, kennung: datei.deletingPathExtension().lastPathComponent)
            let roh = antwort.appendingPathExtension("neu")
            if let d = try? JSONSerialization.data(withJSONObject: ["ok": ok, "text": text]),
               fm.createFile(atPath: roh.path, contents: d, attributes: [.posixPermissions: 0o600]) {
                try? fm.moveItem(at: roh, to: antwort)
                // Holt kein Adapter die Antwort ab, räumt dieser Lauf sie nach einer Minute weg.
                DispatchQueue.main.asyncAfter(deadline: .now() + 65) { MainActor.assumeIsolated { Kern.ki.entwuerfeLesen() } }
            }
        }
    }

    private func annehmen(_ daten: Data?, kennung: String) -> (Bool, String) {
        guard entwuerfeAn, tresor != nil, let f = freigabe, f.enabled, !f.tokenSha256.isEmpty else {
            return (false, "GroupBanking nimmt gerade keine Überweisungsentwürfe an.")
        }
        guard let daten, let o = (try? JSONSerialization.jsonObject(with: daten)) as? [String: Any],
              o["kennung"] as? String == kennung, gesehen[kennung] == nil,
              let zeit = (o["zeit"] as? NSNumber)?.intValue, abs(Date().timeIntervalSince1970 - Double(zeit)) < KIOrt.frist else {
            return (false, "Der Entwurf war nicht lesbar oder verfallen.")
        }
        gesehen[kennung] = Date()
        let name = o["name"] as? String ?? "", iban = o["iban"] as? String ?? "", zweck = o["zweck"] as? String ?? ""
        // Nur eine ganze Zahl, kein Wahrheitswert und keine Kommazahl.
        let zahl = o["cent"] as? NSNumber
        let cent: Int64 = zahl.flatMap { n in
            CFGetTypeID(n) == CFBooleanGetTypeID() || CFNumberIsFloatType(n) ? nil : n.int64Value
        } ?? 0
        let kontoAngabe = (o["konto"] as? NSNumber)?.int64Value
        let erwartet = KIOrt.pruefwert(schluesselHash: f.tokenSha256.lowercased(), kennung: kennung, zeit: zeit, name: name, iban: iban, cent: cent,
                                       zweck: zweck, konto: kontoAngabe, von: o["von"] as? String ?? "")
        guard let pruefwert = o["pruefwert"] as? String, Self.gleich(pruefwert, erwartet) else {
            return (false, "GroupBanking lehnt den Zugangsschlüssel ab.")
        }
        let m = Kern.modell
        guard !m.ueberweisungOffen else {
            return (false, "In GroupBanking ist schon ein Überweisungsfenster offen. Der Nutzer muss es erst abschließen oder abbrechen; bitte keinen zweiten Entwurf ohne Rückfrage anlegen.")
        }
        // Ohne Hauptfenster gäbe es keinen Ort für die Überweisung, und sie sperrte die Abrufe.
        guard !m.hauptfenster.isEmpty else {
            return (false, "In GroupBanking ist kein Fenster offen. Der Nutzer muss GroupBanking erst öffnen.")
        }
        guard !name.isEmpty, name.count <= 70, zweck.count <= 140, cent > 0, cent <= 99_999_999_99, validateIban(iban: iban) else {
            return (false, "Die Angaben des Entwurfs sind ungültig.")
        }
        var konto: Int64?
        var zusatz = "Das Absenderkonto wählt der Nutzer im Fenster."
        if let k = kontoAngabe {
            guard f.accountIds.contains(k), let a = m.alleKonten.first(where: { $0.id == k }) else {
                return (false, "Das Absenderkonto ist in GroupBanking nicht geteilt.")
            }
            guard !a.iban.isEmpty, a.connectionId != nil else {
                return (false, "Von diesem Konto kann GroupBanking nicht überweisen.")
            }
            konto = k
            zusatz = "Das gewünschte Absenderkonto ist vorgewählt."
        }
        let von = (o["von"] as? String ?? "").prefix(40)
        m.ueberweisungEntwurf = Modell.UeberweisungEntwurf(konto: konto, name: name, iban: iban, betrag: Ueberweisung.betragText(cent),
                                                          zweck: zweck, vorbereitetVon: von.isEmpty ? "einem KI-Assistenten" : String(von))
        m.ueberweisungOffen = true
        NSApp.activate(ignoringOtherApps: true)
        return (true, zusatz)
    }

    /// Vergleich ohne frühen Abbruch.
    private static func gleich(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

struct KIEinstellungen: View {
    @Environment(Modell.self) private var m
    @State private var ki = Kern.ki
    @State private var kopiert = ""

    private func schalter(_ titel: String, _ pfad: WritableKeyPath<ShareScope, Bool>) -> some View {
        Toggle(titel, isOn: Binding(get: { ki.freigabe?[keyPath: pfad] ?? false }, set: { neu in ki.setzen { $0[keyPath: pfad] = neu } }))
    }

    var body: some View {
        Form {
            Section {
                schalter("Zugriff für KI-Assistenten auf diesem Mac erlauben", \.enabled)
                if let f = ki.freigabe, f.enabled {
                    LabeledContent("Stand", value: stand(f))
                }
            } footer: {
                Text("Ein Assistent wie Claude kann dann die geteilten Konten und ihre Umsätze lesen, solange GroupBanking läuft und entsperrt ist. Zugangsdaten und PINs sieht er nie. Was er liest, kann er an seinen Cloud-Dienst übertragen: Teile nur, was dort verarbeitet werden darf.")
            }
            if let f = ki.freigabe, f.enabled {
                Section("Geteilte Konten") {
                    ForEach(m.alleKonten, id: \.id) { k in
                        Toggle(isOn: Binding(get: { f.accountIds.contains(k.id) }, set: { an in
                            ki.setzen { s in s.accountIds.removeAll { $0 == k.id }; if an { s.accountIds.append(k.id) } }
                        })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(k.name)
                                Text(Format.kontoKennung(k.bankName, k.iban, k.accountNumber)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    schalter("Empfänger und Auftraggeber", \.shareCounterparty)
                    schalter("Verwendungszweck und Buchungstext", \.sharePurpose)
                    schalter("IBANs und Kontonummern", \.shareAccountNumbers)
                } header: { Text("Geteilte Angaben") } footer: {
                    Text("Ohne „IBANs und Kontonummern“ werden IBANs und lange Ziffernfolgen auch in Texten und Kontonamen unkenntlich gemacht. Die Suche in den Umsätzen geht nur, wenn alle drei Angaben geteilt sind.")
                }
                Section {
                    Toggle("Überweisungsentwürfe annehmen", isOn: $ki.entwuerfeAn)
                } footer: {
                    Text("Ein Assistent kann eine Überweisung nur vorbereiten. Das Überweisungsfenster öffnet sich ausgefüllt; gesendet wird erst, wenn Du die Angaben selbst prüfst und bei der Bank freigibst. Als Absender kann er nur ein geteiltes Konto vorschlagen.")
                }
                Section {
                    if let s = ki.neuerSchluessel {
                        LabeledContent("Neuer Schlüssel") { Text(s).font(.caption.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
                        Text("Der Schlüssel wird nur jetzt gezeigt. Kopiere den Eintrag oder den Befehl, bevor Du dieses Fenster schließt.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(f.tokenSha256.isEmpty ? "Zugangsschlüssel erzeugen" : "Neuen Schlüssel erzeugen") { ki.schluesselErzeugen(); kopiert = "" }
                        if !f.tokenSha256.isEmpty { Button("Zugriff widerrufen", role: .destructive) { ki.widerrufen(); kopiert = "" } }
                    }
                    if !f.tokenSha256.isEmpty {
                        HStack {
                            Button("Befehl für Claude Code kopieren") { ki.kopieren(ki.befehl()); kopiert = "Befehl kopiert." }
                            Button("Eintrag für andere Assistenten kopieren") { ki.kopieren(ki.eintrag()); kopiert = "Eintrag kopiert." }
                        }
                        if !kopiert.isEmpty {
                            Text(kopiert + (ki.neuerSchluessel != nil ? " Die Zwischenablage wird nach einer Minute geleert." : " Der Schlüssel fehlt darin; er wurde nur beim Erzeugen gezeigt."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Zugangsschlüssel") } footer: {
                    Text("Ein neuer Schlüssel ersetzt den alten sofort. „Zugriff widerrufen“ sperrt jeden Assistenten, bis Du einen neuen Schlüssel erzeugst und einträgst.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { ki.abgleichen() }
        .onDisappear { ki.schluesselVergessen() }
    }

    private func stand(_ f: ShareScope) -> String {
        if let e = ki.startFehler { return "Fehler: \(e)" }
        if f.tokenSha256.isEmpty { return "Aus, es fehlt ein Zugangsschlüssel" }
        return ki.laeuft ? "Bereit" : "Aus"
    }
}
#endif
