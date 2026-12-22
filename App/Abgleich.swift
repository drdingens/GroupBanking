import SwiftUI
import CryptoKit
import GiroCrabCore

/// Abgleich zwischen den Geräten über einen iCloud-Ordner der App.
/// Jedes Gerät schreibt ein verschlüsseltes Abbild seines Tresors („tresor-<Gerät>.groupbanking“) und führt
/// die Abbilder der anderen im Kern zusammen. Die Schlüssel dazu kommen über den iCloud-Schlüsselbund.
@MainActor @Observable
final class Abgleich {
    nonisolated static let behaelter = "iCloud.com.bodhranlabs.groupbanking"

    var an: Bool = UserDefaults.standard.object(forKey: "abgleich.an") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(an, forKey: "abgleich.an")
            if an { anstossen(sofort: true) }
        }
    }
    private(set) var stand = ""
    private(set) var zuletzt: Date?
    private(set) var laeuft = false

    @ObservationIgnored weak var modell: Modell?
    @ObservationIgnored weak var logos: Logos?
    @ObservationIgnored private var geplant: Task<Void, Never>?
    @ObservationIgnored private var takt: Task<Void, Never>?

    struct Ergebnis: Sendable {
        var keinICloud = false
        var andere = 0
        var gelesen = 0
        var laedtNoch = 0
        var ohneSchluessel = 0
        var unlesbar = 0
        var geschrieben = false
        var logosGeholt: [Int64] = []
        var gesehen: [String: Double] = [:]
        var fehler: String?
    }

    /// Stößt einen Abgleich an; mehrere Anstöße kurz hintereinander werden zu einem.
    func anstossen(sofort: Bool = false) {
        guard an else { return }
        geplant?.cancel()
        geplant = Task { [weak self] in
            if !sofort { try? await Task.sleep(for: .seconds(3)) }
            guard !Task.isCancelled else { return }
            await self?.lauf()
        }
    }

    /// Sieht regelmäßig nach, ob ein anderes Gerät ein neues Abbild gebracht hat.
    func taktStarten() {
        guard takt == nil else { return }
        takt = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                await self?.lauf()
            }
        }
    }

    func lauf() async {
        // Die Demo gleicht nie ab.
        guard !Modell.istDemo, an, !laeuft, let m = modell, let tresor = m.tresor, m.abruf == nil, !m.stillLaeuft else { return }
        laeuft = true
        defer { laeuft = false }
        let schreiben = m.lokalGeaendert
        m.lokalGeaendert = false
        let gesehen = (UserDefaults.standard.dictionary(forKey: "abgleich.gesehen.5") as? [String: Double]) ?? [:]
        let geraet = Schluessel.geraet
        let e = await Task.detached(priority: .utility) {
            Abgleich.arbeiten(tresor: tresor, schreiben: schreiben, gesehen: gesehen, geraet: geraet)
        }.value
        UserDefaults.standard.set(e.gesehen, forKey: "abgleich.gesehen.5")
        if (e.fehler != nil || e.keinICloud) && schreiben { m.lokalGeaendert = true }
        for id in e.logosGeholt { logos?.kontoGeaendert(id) }
        if e.gelesen > 0 || !e.logosGeholt.isEmpty { m.neuLaden(vonAbgleich: true) }
        if !e.keinICloud { await einstellungenAbgleichen(m) }
        zuletzt = e.keinICloud ? zuletzt : Date()
        stand = Abgleich.text(e)
    }

    private static func text(_ e: Ergebnis) -> String {
        if e.keinICloud { return "iCloud Drive ist auf diesem Gerät nicht verfügbar." }
        if let f = e.fehler { return "Fehler beim Abgleich: \(f)" }
        var teile: [String] = []
        teile.append(e.andere == 0 ? "Noch kein anderes Gerät gefunden." : (e.andere == 1 ? "1 anderes Gerät." : "\(e.andere) andere Geräte."))
        if e.laedtNoch > 0 { teile.append("iCloud lädt noch.") }
        if e.ohneSchluessel > 0 { teile.append("Der Schlüssel eines Geräts ist noch nicht im iCloud-Schlüsselbund angekommen.") }
        if e.unlesbar > 0 { teile.append("Das Abbild eines Geräts war nicht lesbar und wurde ausgelassen.") }
        return teile.joined(separator: " ")
    }

    nonisolated private static func name(_ geraet: String) -> String { "tresor-\(geraet).groupbanking" }

    nonisolated private static func arbeiten(tresor: Vault, schreiben: Bool, gesehen: [String: Double], geraet: String) -> Ergebnis {
        var e = Ergebnis()
        e.gesehen = gesehen
        let fm = FileManager.default
        guard let wurzel = fm.url(forUbiquityContainerIdentifier: behaelter) else { e.keinICloud = true; return e }
        let ordner = wurzel.appendingPathComponent("Abgleich", isDirectory: true)
        do {
            try fm.createDirectory(at: ordner, withIntermediateDirectories: true)
            let eigen = ordner.appendingPathComponent(name(geraet))
            let dateien = try fm.contentsOfDirectory(at: ordner, includingPropertiesForKeys:
                [.contentModificationDateKey, .ubiquitousItemDownloadingStatusKey], options: [])
            for datei in dateien {
                var n = datei.lastPathComponent
                // Platzhalter von iCloud für noch nicht geladene Dateien: „.name.icloud“.
                if n.hasPrefix("."), n.hasSuffix(".icloud") { n = String(n.dropFirst().dropLast(7)) }
                guard n.hasPrefix("tresor-"), n.hasSuffix(".groupbanking"), n != name(geraet) else { continue }
                let fremd = String(n.dropFirst(7).dropLast(13))
                guard UUID(uuidString: fremd) != nil else { continue }
                e.andere += 1
                let werte = try? datei.resourceValues(forKeys: [.contentModificationDateKey, .ubiquitousItemDownloadingStatusKey])
                if datei.lastPathComponent != n || (werte?.ubiquitousItemDownloadingStatus != nil && werte?.ubiquitousItemDownloadingStatus != .current) {
                    try? fm.startDownloadingUbiquitousItem(at: datei)
                    e.laedtNoch += 1
                    continue
                }
                let stempel = werte?.contentModificationDate?.timeIntervalSince1970 ?? 0
                if gesehen[n] == stempel { continue }
                guard let schluessel = Schluessel.fremder(fremd) else { e.ohneSchluessel += 1; continue }
                let kopie = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".vault")
                defer { try? fm.removeItem(at: kopie) }
                var koordFehler: NSError?
                var innen: Error?
                NSFileCoordinator().coordinate(readingItemAt: datei, options: [], error: &koordFehler) { url in
                    do { try fm.copyItem(at: url, to: kopie) } catch { innen = error }
                }
                // Ein unlesbares Abbild hält die anderen und das eigene nicht auf; es wird beim nächsten Mal wieder versucht.
                if koordFehler != nil || innen != nil { e.unlesbar += 1; continue }
                do { _ = try tresor.mergeOtherVault(otherPath: kopie.path, key: schluessel) }
                catch { e.unlesbar += 1; continue }
                zugangsdatenUebernehmen(von: kopie, schluessel: schluessel, nach: tresor)
                e.gesehen[n] = stempel
                e.gelesen += 1
            }
            // Eigenes Abbild: nach lokalen Änderungen, nach einem Zusammenführen und beim ersten Mal.
            // Ein Tresor ohne Konten schreibt kein erstes Abbild. Liegt schon eines, wird auch der leere Stand
            // geschrieben, damit nach dem Löschen des letzten Kontos nicht das alte, gefüllte Abbild liegen bleibt.
            let liegt = fm.fileExists(atPath: eigen.path)
            let leer = try tresor.listAccounts().isEmpty
            if (schreiben || e.gelesen > 0 || !liegt), liegt || !leer {
                let neu = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".vault")
                defer { try? fm.removeItem(at: neu) }
                try tresor.writeSnapshot(destPath: neu.path)
                var koordFehler: NSError?
                var innen: Error?
                NSFileCoordinator().coordinate(writingItemAt: eigen, options: .forReplacing, error: &koordFehler) { url in
                    do {
                        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: neu) }
                        else { try fm.copyItem(at: neu, to: url) }
                    } catch { innen = error }
                }
                if let f = koordFehler ?? innen { throw f }
                e.geschrieben = true
            }
            e.logosGeholt = logosAbgleichen(ordner: ordner, konten: try tresor.listAccounts())
        } catch {
            e.fehler = error.localizedDescription
        }
        return e
    }

    /// Das Zusammenführen des Kerns lässt gespeicherte PINs und den Gerätenamen für die Freigabe aus.
    /// Sie kommen hier aus dem Abbild des anderen Geräts dazu, wo dieses Gerät noch keine hat.
    nonisolated private static func zugangsdatenUebernehmen(von kopie: URL, schluessel: Data, nach tresor: Vault) {
        guard let fremd = try? Vault.open(path: kopie.path, key: schluessel),
              let dort = try? fremd.listBankConnections(), let hier = try? tresor.listBankConnections() else { return }
        // Zugangsdaten gehen nur an einen Zugang, der eindeutig derselbe ist: gleiche geräteübergreifende
        // Kennung des Kerns auf beiden Seiten, je genau einmal. Sonst wird nichts übernommen, statt PIN oder
        // Einwilligung dem falschen Zugang zu geben (etwa bei drei PayPal-Konten ohne Anmeldename).
        let kennung: (Vault, Int64) -> String? = { v, nr in (try? v.connectionSyncKey(connectionId: nr)).flatMap { $0.isEmpty ? nil : $0 } }
        var hierNach: [String: [BankConnection]] = [:], dortZahl: [String: Int] = [:]
        for h in hier { if let k = kennung(tresor, h.id) { hierNach[k, default: []].append(h) } }
        let dortMit = dort.compactMap { d in kennung(fremd, d.id).map { (d, $0) } }
        for (_, k) in dortMit { dortZahl[k, default: 0] += 1 }
        for (d, k) in dortMit {
            guard dortZahl[k] == 1, let hiesige = hierNach[k], hiesige.count == 1, let h = hiesige.first,
                  h.connector == d.connector else { continue }
            // „PIN löschen“ gilt für alle Geräte: Nach dem Löschvermerk kommt keine PIN aus einem Abbild zurück.
            let geloescht = { UserDefaults.standard.object(forKey: "pin.stand.\(h.id)") as? Bool == false }
            if !geloescht(), (try? tresor.connectionStatus(connectionId: h.id).hasPin) == false,
               let pin = (try? fremd.getSetting(key: "pin.conn.\(d.id)")) ?? nil, !pin.isEmpty {
                try? tresor.setConnectionPin(connectionId: h.id, pin: pin)
                // Während dieses Laufs gelöscht: Die eben übernommene PIN gleich wieder entfernen.
                if geloescht() { try? tresor.setConnectionPin(connectionId: h.id, pin: nil) }
            }
            // Schlüsseldatei von Enable Banking (PayPal), wo dieses Gerät noch keine hat.
            if d.connector == .enableBanking, ((try? tresor.connectionEnableBankingKey(connectionId: h.id)) ?? nil ?? "").isEmpty,
               let app = (try? fremd.connectionEnableBankingApp(connectionId: d.id)) ?? nil, !app.applicationId.isEmpty,
               let pem = (try? fremd.connectionEnableBankingKey(connectionId: d.id)) ?? nil, !pem.isEmpty {
                _ = try? tresor.setConnectionEnableBankingApp(connectionId: h.id, applicationId: app.applicationId, privateKeyPem: pem)
            }
            // Einwilligung von Enable Banking (PSD2-Sitzung): Der Abgleich des Kerns lässt Sitzungen aus, deshalb
            // gibt die App sie mit. Eine Sitzung, die dieses Gerät schon einmal hatte, kommt nicht zurück:
            // Sonst wanderte eine abgelaufene Sitzung zwischen den Geräten hin und her.
            if d.connector == .enableBanking {
                let merker = "eb.sitzungen.\(h.id)"
                var gesehen = Set(UserDefaults.standard.stringArray(forKey: merker) ?? [])
                var notiz = "Zugang \(h.id)"
                var eigene: String?
                do { eigene = try tresor.connectionPsd2Session(connectionId: h.id); notiz += eigene == nil ? ", hier keine" : ", hier vorhanden" }
                catch { notiz += ", hier Fehler: \(error)" }
                if let m = eigene.flatMap(sitzungsMarke) { gesehen.insert(m.marke) }
                var fremde: String?
                do { fremde = try fremd.connectionPsd2Session(connectionId: d.id); notiz += fremde == nil ? ", dort keine" : ", dort vorhanden" }
                catch { notiz += ", dort Fehler: \(error)" }
                if let fremde, let f = sitzungsMarke(fremde) {
                    if gesehen.contains(f.marke) { notiz += ", schon bekannt" }
                    else if let e = eigene.flatMap(sitzungsMarke), f.bis <= e.bis { notiz += ", hiesige gilt länger" }
                    else {
                        do { try tresor.adoptConnectionPsd2Session(connectionId: h.id, session: fremde); gesehen.insert(f.marke); notiz += ", übernommen" }
                        catch { notiz += ", Übernahme Fehler: \(error)" }
                    }
                }
                UserDefaults.standard.set(Array(gesehen.sorted().suffix(20)), forKey: merker)
                #if DEBUG
                // Mitschrift im Entwicklungsbau: nur ob eine Sitzung da ist, nie ihr Inhalt.
                var z = UserDefaults.standard.stringArray(forKey: "diag.sitzung") ?? []
                z.append("\(Date().formatted(date: .omitted, time: .standard)) \(notiz)")
                UserDefaults.standard.set(Array(z.suffix(40)), forKey: "diag.sitzung")
                #endif
            }
            // Client-ID und Secret eines direkten PayPal-Zugangs, wo dieses Gerät noch keine hat.
            if d.connector == .payPal {
                // Beide Werte gehören zusammen und kommen nur gemeinsam: wenn hier einer fehlt oder wenn sie
                // dort später geändert wurden (neues Secret bei PayPal).
                let idFeld = "paypal.client_id.conn.", secretFeld = "paypal.client_secret.conn.", zeitFeld = "paypal.geaendert.conn."
                let lesen: (Vault, String, Int64) -> String = { v, feld, nr in ((try? v.getSetting(key: feld + String(nr))) ?? nil) ?? "" }
                let dortId = lesen(fremd, idFeld, d.id), dortSecret = lesen(fremd, secretFeld, d.id)
                let dortZeit = Int(lesen(fremd, zeitFeld, d.id)) ?? 0, hierZeit = Int(lesen(tresor, zeitFeld, h.id)) ?? 0
                let fehlt = lesen(tresor, idFeld, h.id).isEmpty || lesen(tresor, secretFeld, h.id).isEmpty
                if !dortId.isEmpty, !dortSecret.isEmpty, fehlt || dortZeit > hierZeit {
                    // Beide oder keiner: Scheitert das Secret, kommt die alte Client-ID zurück.
                    let altId = lesen(tresor, idFeld, h.id)
                    if (try? tresor.setSetting(key: idFeld + String(h.id), value: dortId)) != nil {
                        if (try? tresor.setSetting(key: secretFeld + String(h.id), value: dortSecret)) != nil {
                            if dortZeit > 0 { try? tresor.setSetting(key: zeitFeld + String(h.id), value: String(dortZeit)) }
                        } else {
                            try? tresor.setSetting(key: idFeld + String(h.id), value: altId)
                        }
                    }
                }
            }
            let geraet = "fints.tan_medium."
            if ((try? tresor.getSetting(key: geraet + String(h.id))) ?? nil ?? "").isEmpty,
               let name = (try? fremd.getSetting(key: geraet + String(d.id))) ?? nil, !name.isEmpty {
                try? tresor.setSetting(key: geraet + String(h.id), value: name)
            }
        }
    }

    /// Kennmarke einer PSD2-Sitzung (Hash ihrer ID, nie die ID selbst) und bis wann sie gilt.
    nonisolated private static func sitzungsMarke(_ json: String) -> (marke: String, bis: String)? {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let id = o["session_id"] as? String, !id.isEmpty else { return nil }
        let marke = SHA256.hash(data: Data(id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return (marke, o["valid_until"] as? String ?? "")
    }

    /// Eigene Logo-Bilder: je Konto eine Datei „logo-<Kennung>.png“ im iCloud-Ordner, die neuere Fassung gewinnt.
    /// Eine leere Datei heißt: Das Bild wurde entfernt. Liefert die Konten, deren Bild sich hier geändert hat.
    nonisolated private static func logosAbgleichen(ordner: URL, konten: [Account]) -> [Int64] {
        let fm = FileManager.default
        let wolke = ordner.appendingPathComponent("Logos", isDirectory: true)
        try? fm.createDirectory(at: wolke, withIntermediateDirectories: true)
        func stempel(_ u: URL) -> Double? {
            (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970
        }
        /// Legt `quelle` (oder eine leere Datei) an die Stelle von `ziel`. Erst liegt die neue Fassung fertig
        /// daneben, dann wird ersetzt: Scheitert etwas, bleibt die alte stehen. Sagt, ob es geklappt hat.
        func ersetzen(_ ziel: URL, durch quelle: URL?, koordiniert: Bool) -> Bool {
            let neu = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? fm.removeItem(at: neu) }
            if let quelle {
                guard (try? fm.copyItem(at: quelle, to: neu)) != nil else { return false }
            } else {
                guard fm.createFile(atPath: neu.path, contents: Data()) else { return false }
            }
            func tauschen(_ url: URL) -> Bool {
                if fm.fileExists(atPath: url.path) { return (try? fm.replaceItemAt(url, withItemAt: neu)) != nil }
                return (try? fm.moveItem(at: neu, to: url)) != nil
            }
            guard koordiniert else { return tauschen(ziel) }
            var f: NSError?
            var ok = false
            NSFileCoordinator().coordinate(writingItemAt: ziel, options: .forReplacing, error: &f) { url in ok = tauschen(url) }
            return ok && f == nil
        }
        // Frühere Fassungen nannten die Dateien nach der IBAN. Sie ziehen auf den Hash-Namen um oder fallen weg.
        for k in konten where !k.kennung.isEmpty {
            let alt = wolke.appendingPathComponent("logo-\(k.kennung).png")
            // Noch nicht geladen: laden lassen, beim nächsten Lauf zieht die Datei um.
            if fm.fileExists(atPath: wolke.appendingPathComponent(".logo-\(k.kennung).png.icloud").path) {
                try? fm.startDownloadingUbiquitousItem(at: alt)
                continue
            }
            guard fm.fileExists(atPath: alt.path) else { continue }
            let neu = wolke.appendingPathComponent("logo-\(k.wolke).png")
            var f: NSError?
            NSFileCoordinator().coordinate(writingItemAt: alt, options: .forMoving, error: &f) { url in
                if fm.fileExists(atPath: neu.path) { try? fm.removeItem(at: url) } else { try? fm.moveItem(at: url, to: neu) }
            }
        }
        var geaendert: [Int64] = []
        for k in konten where !k.kennung.isEmpty {
            let lokal = Account.eigenesBild(k.id)
            let fern = wolke.appendingPathComponent("logo-\(k.wolke).png")
            let platzhalter = wolke.appendingPathComponent(".logo-\(k.wolke).png.icloud")
            if fm.fileExists(atPath: platzhalter.path) { try? fm.startDownloadingUbiquitousItem(at: fern); continue }
            let entferntAm = UserDefaults.standard.double(forKey: "logo.entfernt.\(k.kennung)")
            let l = fm.fileExists(atPath: lokal.path) ? stempel(lokal) : nil
            var f = fm.fileExists(atPath: fern.path) ? stempel(fern) : nil
            if f != nil, let status = (try? fern.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus,
               status != .current {
                try? fm.startDownloadingUbiquitousItem(at: fern)
                continue
            }
            // Hier entfernt: als leere Datei weitergeben, wenn die Fassung in iCloud älter ist.
            if entferntAm > 0 {
                var weitergegeben = true
                if l == nil, let ff = f, ff < entferntAm {
                    weitergegeben = ersetzen(fern, durch: nil, koordiniert: true)
                    f = stempel(fern)
                }
                // Der Vermerk fällt erst weg, wenn das Entfernen in iCloud angekommen ist.
                if weitergegeben { UserDefaults.standard.removeObject(forKey: "logo.entfernt.\(k.kennung)") }
                if l == nil { continue }
            }
            if let ll = l, f == nil || ll > f! + 2 {
                _ = ersetzen(fern, durch: lokal, koordiniert: true)
            } else if let ff = f, l == nil || ff > l! + 2 {
                let leer = ((try? fm.attributesOfItem(atPath: fern.path))?[.size] as? Int ?? 0) == 0
                if leer {
                    if l != nil { try? fm.removeItem(at: lokal); geaendert.append(k.id) }
                } else {
                    try? fm.createDirectory(at: lokal.deletingLastPathComponent(), withIntermediateDirectories: true)
                    var fe: NSError?
                    var geholt = false
                    NSFileCoordinator().coordinate(readingItemAt: fern, options: [], error: &fe) { url in
                        geholt = ersetzen(lokal, durch: url, koordiniert: false)
                    }
                    if geholt {
                        try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: ff)], ofItemAtPath: lokal.path)
                        geaendert.append(k.id)
                    }
                }
            }
        }
        return geaendert
    }
}

/// Einstellungen › Sicherheit: Sperre und Abgleich.
struct SicherheitEinstellungen: View {
    @Environment(Abgleich.self) private var abgleich
    @Environment(Sperre.self) private var sperre
    @State private var links = Ueberweisungslink.an

    var body: some View {
        @Bindable var abgleich = abgleich
        @Bindable var sperre = sperre
        Form {
            Section("Sperre") {
                Toggle("Mit \(Sperre.verfahren) entsperren", isOn: $sperre.an)
                Text("GroupBanking fragt beim Öffnen nach \(Sperre.verfahren), auf dem iPhone auch nach fünf Minuten im Hintergrund, auf dem Mac nach dem Sperren des Bildschirms.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Überweisungslinks") {
                Toggle("Überweisungslinks annehmen", isOn: $links)
                    .onChange(of: links) { _, neu in Ueberweisungslink.an = neu }
                Text("Ein Link der Form groupbanking://ueberweisung… öffnet das Überweisungsfenster ausgefüllt, etwa aus Deinem eigenen Werkzeug. Gesendet wird nur, wenn Du prüfst und bei der Bank freigibst. Jede Website kann einen solchen Link setzen, deshalb ist das in der Vorgabe aus und gilt nur auf diesem Gerät.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Abgleich zwischen Deinen Geräten") {
                Toggle("Über iCloud abgleichen", isOn: $abgleich.an)
                if abgleich.an {
                    if !abgleich.stand.isEmpty { Text(abgleich.stand) }
                    if let z = abgleich.zuletzt {
                        LabeledContent("Zuletzt abgeglichen", value: z.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Jetzt abgleichen") { abgleich.anstossen(sofort: true) }.disabled(abgleich.laeuft)
                }
                Text("Jedes Gerät legt ein verschlüsseltes Abbild seines Tresors in iCloud ab, samt gespeicherter PINs. Der Schlüssel dazu liegt im iCloud-Schlüsselbund. Eigene Logo-Bilder gehen mit. Logo-Websites und der Abrufabstand bleiben je Gerät.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
