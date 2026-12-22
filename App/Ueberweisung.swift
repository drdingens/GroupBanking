import SwiftUI
import UniformTypeIdentifiers
import GiroCrabCore

/// Eine SEPA-Überweisung: Formular, Prüfen, Senden mit Freigabe. Gesendet wird genau einmal;
/// nach einem unklaren Ergebnis schickt die App nichts von selbst erneut.
@MainActor @Observable
final class Ueberweisung {
    enum Phase: Equatable {
        case formular, pruefen
        case laeuft(String)
        case pin
        case code(String)
        case empfaenger
        case echtzeitAbgelehnt(String)
        case fertig(String)
        case unklar(String)
        case fehler(String)
    }

    var konto: Int64?
    var name = ""
    var iban = ""
    var betrag = ""
    var zweck = ""
    var echtzeit = true
    var mitTermin = false
    var termin = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    /// Wer den Entwurf vorbereitet hat (KI-Schnittstelle); leer bei Eingabe von Hand.
    var vorbereitetVon = ""
    /// Die Angaben stammen aus einem Link (`Ueberweisungslink`); das Fenster weist darauf hin.
    var ausLink = false
    /// Hinweis nach dem Einlesen aus QR-Code oder Datei.
    var hinweis = ""
    var liest = false

    static func betragText(_ cent: Int64) -> String { String(format: "%lld,%02lld", cent / 100, cent % 100) }

    /// Ersetzt Empfänger, IBAN, Betrag und Zweck durch das Gelesene. Was nicht gefunden wurde, wird geleert,
    /// damit keine Angabe aus einer früheren Rechnung stehen bleibt (18.12.2026). Nur im Formular:
    /// Ein Einlesen, das erst nach „Weiter“ fertig wird, ändert nichts mehr.
    func uebernehmen(_ f: Einlesen.Fund) {
        guard phase == .formular else { return }
        lesenummer += 1; liest = false   // ein noch laufendes Einlesen überschreibt das hier nicht mehr
        let d = f.details
        name = d.name ?? ""
        iban = d.iban ?? ""
        betrag = (d.amountCents ?? 0) > 0 ? Self.betragText(d.amountCents!) : ""
        zweck = d.purpose ?? ""
        hinweis = f.hinweis
        vorschlaege = []
    }

    /// Zählt Einlesevorgänge und fremde Entwürfe: Nur das Ergebnis des jüngsten Vorgangs wird übernommen.
    private var lesenummer = 0

    /// Ein Entwurf aus einem Link ersetzt die Angaben vollständig, auch Termin und Echtzeit.
    func ersetzen(_ e: Modell.UeberweisungEntwurf) {
        lesenummer += 1; liest = false
        konto = e.konto; name = e.name; iban = e.iban; betrag = e.betrag; zweck = e.zweck
        vorbereitetVon = ""; hinweis = e.hinweis; ausLink = true; vorschlaege = []
        echtzeit = true; mitTermin = false
    }

    func einlesen(_ url: URL) async {
        lesenummer += 1
        let nummer = lesenummer
        liest = true
        let f = await Einlesen.datei(url)
        // Inzwischen wurde etwas anderes eingelesen oder ein Entwurf übernommen: Dieses Ergebnis verfällt.
        guard nummer == lesenummer else { return }
        liest = false
        guard phase == .formular else { return }
        if let f { uebernehmen(f) }
        else { hinweis = "In „\(url.lastPathComponent)“ wurden keine Zahlungsdaten gefunden." }
    }

    private(set) var phase: Phase = .formular
    private(set) var frage: Challenge?
    private(set) var pruefung: PayeeCheck?
    private(set) var vorschlaege: [KnownRecipient] = []

    @ObservationIgnored private var sitzung: TransferSession?
    @ObservationIgnored private var fortsetzung: CheckedContinuation<String?, Never>?
    @ObservationIgnored private var abbruch = false
    @ObservationIgnored private var sendet = false
    @ObservationIgnored private var uebergeben = false
    @ObservationIgnored weak var modell: Modell?

    // MARK: Eingaben prüfen

    var ibanKurz: String { iban.uppercased().filter { !$0.isWhitespace } }
    var ibanGueltig: Bool { validateIban(iban: ibanKurz) }
    var bank: String { ibanGueltig ? (bankNameForIban(iban: ibanKurz) ?? "") : "" }
    var ibanLesbar: String {
        stride(from: 0, to: ibanKurz.count, by: 4).map { i -> String in
            let a = ibanKurz.index(ibanKurz.startIndex, offsetBy: i)
            return String(ibanKurz[a..<(ibanKurz.index(a, offsetBy: 4, limitedBy: ibanKurz.endIndex) ?? ibanKurz.endIndex)])
        }.joined(separator: " ")
    }

    /// Betrag in Cent aus „12,34“, „12.34“ oder „1.234,56“; nil, wenn es keine Zahl ist.
    var cent: Int64? {
        var t = betrag.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "€", with: "").replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty else { return nil }
        if t.contains(",") {
            // Punkte nur als Tausenderpunkte („1.234,56“), sonst ist die Eingabe keine Zahl.
            guard t.range(of: #"^(\d{1,3}(\.\d{3})+|\d+),\d{1,2}$"#, options: .regularExpression) != nil else { return nil }
            t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        guard t.count <= 12 else { return nil }
        guard t.allSatisfy({ $0.isNumber || $0 == "." }), t.filter({ $0 == "." }).count <= 1,
              let d = Decimal(string: t, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let teile = t.split(separator: ".", omittingEmptySubsequences: false)
        if teile.count == 2, teile[1].count > 2 { return nil }
        let c = NSDecimalNumber(decimal: d * 100).int64Value
        return c > 0 ? c : nil
    }

    var vollstaendig: Bool {
        konto != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty && ibanGueltig && cent != nil && zweck.count <= 140
    }

    /// Konten, von denen überwiesen werden kann: mit IBAN und Bankzugang.
    func konten(_ m: Modell) -> [Account] {
        #if DEMO
        return m.alleKonten.filter { $0.kind == .checking }
        #else
        return m.alleKonten.filter { !$0.iban.isEmpty && $0.connectionId != nil }
        #endif
    }

    func vorschlagen() {
        let q = name.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, let tresor = modell?.tresor else { vorschlaege = []; return }
        vorschlaege = ((try? tresor.suggestRecipients(query: q, limit: 5)) ?? []).filter { $0.iban != ibanKurz || $0.name != name }
    }

    func uebernehmen(_ e: KnownRecipient) {
        name = e.name
        iban = e.iban
        vorschlaege = []
    }

    func zumPruefen() { if vollstaendig, !liest { phase = .pruefen } }
    func zurueck() { phase = .formular }

    // MARK: Senden

    func eingabe(_ wert: String?) {
        fortsetzung?.resume(returning: wert)
        fortsetzung = nil
    }

    private func fragen(_ p: Phase) async -> String? {
        await withCheckedContinuation { k in
            fortsetzung = k
            phase = p
        }
    }

    func senden(alsEchtzeit: Bool? = nil) async {
        // Nur von der Prüfseite (oder nach abgelehnter Echtzeit) und nie zweimal zugleich.
        switch phase {
        case .pruefen, .echtzeitAbgelehnt: break
        default: return
        }
        guard !sendet, let m = modell, let tresor = m.tresor, let konto, let cent,
              let k = m.alleKonten.first(where: { $0.id == konto }), let zugang = k.connectionId else { return }
        sendet = true
        defer { sendet = false }
        // Was gesendet wird, steht ab hier fest, auch wenn sich das Formular noch ändert.
        let empfaenger = name.trimmingCharacters(in: .whitespaces), zielIban = ibanKurz
        let text = zweck.trimmingCharacters(in: .whitespaces)
        let sofort = (alsEchtzeit ?? echtzeit) && !mitTermin, terminTag = mitTermin ? termin : nil
        abbruch = false
        uebergeben = false
        var geheim = ""
        if !((try? tresor.connectionStatus(connectionId: zugang))?.hasPin ?? false) {
            guard let p = await fragen(.pin), !p.isEmpty else { phase = .pruefen; return }
            geheim = p
        }
        phase = .laeuft("Überweisung wird an die Bank geschickt …")
        let tag: String? = terminTag.map {
            let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
            return f.string(from: $0)
        }
        let auftrag = SepaTransferRequest(accountId: konto, recipientName: empfaenger,
                                          recipientIban: zielIban, recipientBic: nil, amountCents: cent,
                                          purpose: text, instant: sofort, executionDate: tag)
        do {
            let s = try tresor.beginTransfer(request: auftrag, secret: geheim, demo: false)
            sitzung = s
            uebergeben = true
            try await lauf(s, schritt: try await s.start())
        } catch {
            sitzung = nil
            // Ab der Übergabe an die Bank ist bei Abbrüchen der Verbindung offen, ob der Auftrag ankam.
            if uebergeben, Self.offenNach(error) { phase = .unklar(m.beschreibung(error)) }
            else {
                var text = m.beschreibung(error)
                // Die Bank kennt das Gerät für die Freigabe nicht: sagen, wo es eingestellt wird.
                // Nur wenn die Bank das Gerät nicht kennt, nicht etwa bei einem gesperrten Gerät.
                let geraet = text.range(of: "TAN-Gerät", options: .caseInsensitive) != nil || text.range(of: "TAN-Medium", options: .caseInsensitive) != nil
                let unbekannt = ["nicht bekannt", "unbekannt", "nicht gefunden"].contains { text.range(of: $0, options: .caseInsensitive) != nil }
                if geraet && unbekannt {
                    text += "\n\nDie Bank kennt das Gerät für die Freigabe nicht. Wähle es in den Einstellungen unter Konten bei diesem Zugang über „Geräte der Bank zeigen“."
                }
                phase = .fehler(text)
            }
        }
        m.neuLaden()
    }

    /// Fehler, nach denen nicht feststeht, ob die Bank den Auftrag bekommen hat: Verbindung, unlesbare Antwort,
    /// beendete Sitzung. Eine Antwort der Bank (Ablehnung, falsche PIN) ist dagegen eindeutig.
    private static func offenNach(_ error: Error) -> Bool {
        guard let e = error as? CoreError else { return true }
        switch e {
        case .Network, .Protocol, .SessionClosed, .Database: return true
        default: return false
        }
    }

    private func lauf(_ s: TransferSession, schritt erster: TransferStep) async throws {
        var schritt = erster
        while true {
            // Ein Ergebnis, das schon da ist, wird gezeigt, auch wenn inzwischen „Abbrechen“ gedrückt wurde.
            if abbruch {
                switch schritt {
                case .finished, .outcomeUnknown, .instantDeclined: break
                default: await abbrechenBeiBank(); return
                }
            }
            switch schritt {
            case .finished(let e):
                var t = e.instant ? "Die Bank hat die Echtzeitüberweisung angenommen." : "Die Bank hat die Überweisung angenommen."
                if let f = e.recordError { t += " Sie ließ sich in GroupBanking nicht vermerken (\(f)). Bitte nicht erneut senden." }
                phase = .fertig(t)
                sitzung = nil
                return
            case .needsPayeeConfirmation(let check):
                pruefung = check
                // Bestätigt die Bank den Namen und verlangt nur ihren eigenen Bestätigungsschritt (Postbank), wird nicht gefragt.
                if check.result != .match {
                    guard await fragen(.empfaenger) == "senden" else { await abbrechenBeiBank(); return }
                }
                phase = .laeuft("Überweisung wird an die Bank geschickt …")
                schritt = try await s.confirmPayee()
            case .instantDeclined(let grund):
                phase = .echtzeitAbgelehnt(grund)
                sitzung = nil
                return
            case .outcomeUnknown(let grund, _):
                phase = .unklar(grund)
                sitzung = nil
                return
            case .needsChallenge(let c), .stillWaiting(let c):
                frage = c
                switch c.kind {
                case .code, .imageCode:
                    guard let code = await fragen(.code(c.message)), !code.isEmpty else { await abbrechenBeiBank(); return }
                    phase = .laeuft("TAN wird geprüft …")
                    schritt = try await s.submitCode(code: code)
                case .redirect:
                    phase = .laeuft("Bitte im Browser freigeben.")
                    if case .needsChallenge = schritt, let u = c.redirectUrl, let url = URL(string: u), url.scheme?.lowercased() == "https" { Plattform.oeffnen(url) }
                    try await Task.sleep(for: .seconds(Int(max(2, c.pollIntervalSeconds))))
                    schritt = try await s.poll()
                default:
                    phase = .laeuft(s.awaitsOrderApproval() ? "Bitte die Überweisung in der App Deiner Bank freigeben."
                                                            : "Bitte die Anmeldung in der App Deiner Bank freigeben.")
                    try await Task.sleep(for: .seconds(Int(max(1, c.pollIntervalSeconds))))
                    schritt = try await s.poll()
                }
            }
        }
    }

    /// Während des Sendens: zieht den Auftrag bei der Bank zurück und sagt, ob das bestätigt ist.
    func abbrechen() {
        abbruch = true
        if fortsetzung != nil { eingabe(nil) }
    }

    private func abbrechenBeiBank() async {
        guard let s = sitzung else { phase = .pruefen; return }
        switch await s.cancel() {
        case .cancelled:
            phase = .fehler("Abgebrochen. Die Bank hat keinen Auftrag ausgeführt.")
        case .cancellationPending(let g), .cancellationUnknown(let g), .cancellationFailed(let g):
            phase = .unklar("Der Abbruch ist von der Bank nicht bestätigt: \(g)")
        }
        sitzung = nil
    }
}

struct UeberweisungBlatt: View {
    @Environment(Modell.self) private var m
    @State private var u = Ueberweisung()
    @State private var wert = ""
    @State private var dateiWahl = false
    @State private var scanner = false
    var schliessen: () -> Void

    var body: some View {
        NavigationStack {
            inhalt
                .navigationTitle(titel)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { leiste }
        }
        .macBreite(520)
        #if os(macOS)
        .frame(minHeight: 460)
        #endif
        .interactiveDismissDisabled()
        .alert("Überweisung aus einem Link", isPresented: Binding(get: { m.linkWartet != nil }, set: { if !$0 { m.linkWartet = nil } })) {
            if u.phase == .formular {
                Button("Ersetzen") {
                    if let e = m.linkWartet { u.ersetzen(e) }
                    m.linkWartet = nil
                }
                Button("Verwerfen", role: .cancel) { m.linkWartet = nil }
            } else {
                Button("OK", role: .cancel) { m.linkWartet = nil }
            }
        } message: {
            if u.phase == .formular, let e = m.linkWartet {
                Text("Es ist schon eine Überweisung offen. Sollen ihre Angaben durch den Entwurf aus dem Link ersetzt werden?\n\n\(e.name), \(Format.ibanGruppen(e.iban)), \(e.betrag) €")
            } else {
                Text("Die offene Überweisung muss erst abgeschlossen oder abgebrochen werden. Der Link wurde nicht übernommen.")
            }
        }
        .onAppear {
            u.modell = m
            if let e = m.ueberweisungEntwurf {
                u.konto = e.konto; u.name = e.name; u.iban = e.iban; u.betrag = e.betrag; u.zweck = e.zweck
                u.vorbereitetVon = e.vorbereitetVon
                u.hinweis = e.hinweis
                u.ausLink = e.ausLink
                m.ueberweisungEntwurf = nil
            }
            // Bei einem Entwurf von außen (Link, KI-Assistent) wählt der Nutzer das Absenderkonto selbst,
            // wenn der Entwurf keines nennt (19.12.2026).
            if u.konto == nil, !u.ausLink, u.vorbereitetVon.isEmpty {
                let moeglich = u.konten(m)
                u.konto = moeglich.first(where: { $0.id == m.auswahl })?.id ?? moeglich.first?.id
            }
        }
    }

    private var titel: String {
        switch u.phase {
        case .formular: "Überweisung"
        case .pruefen: "Bitte prüfen"
        default: "Überweisung"
        }
    }

    @ToolbarContentBuilder private var leiste: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            switch u.phase {
            case .formular: Button("Abbrechen") { schliessen() }
            case .pruefen: Button("Zurück") { u.zurueck() }
            case .laeuft, .pin, .code, .empfaenger: Button("Abbrechen") { u.abbrechen() }
            default: EmptyView()
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            switch u.phase {
            case .formular: Button("Weiter") { u.zumPruefen() }.disabled(!u.vollstaendig || u.liest)
            case .pruefen: Button("Jetzt überweisen") { Task { await u.senden() } }
            case .fertig, .unklar, .fehler, .echtzeitAbgelehnt: Button("Fertig") { schliessen() }
            default: EmptyView()
            }
        }
    }

    @ViewBuilder private var inhalt: some View {
        switch u.phase {
        case .formular: formular
        case .pruefen: pruefen
        case .laeuft(let text): meldung(text, laeuft: true)
        case .pin: abfrage("PIN oder Passwort der Bank", feld: "PIN oder Passwort")
        case .code(let text): abfrage(text.isEmpty ? "TAN erforderlich" : text, feld: "TAN")
        case .empfaenger: empfaengerpruefung
        case .echtzeitAbgelehnt(let grund):
            VStack(alignment: .leading, spacing: 14) {
                Label("Echtzeitüberweisung nicht möglich", systemImage: "bolt.slash").font(.headline)
                Text(grund).foregroundStyle(.secondary)
                Text("Es wurde nichts ausgeführt. Du kannst den Auftrag als normale Überweisung senden. Das ist ein neuer Auftrag mit eigener Freigabe.")
                Button("Als normale Überweisung senden") { u.echtzeit = false; Task { await u.senden(alsEchtzeit: false) } }
                    .buttonStyle(.borderedProminent)
                Spacer()
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        case .fertig(let text): ergebnis(text, symbol: "checkmark.circle.fill", farbe: .plus)
        case .unklar(let text):
            ergebnis("Unklar, ob die Überweisung ausgeführt wurde. Bitte sieh auf dem Konto nach, bevor Du sie noch einmal sendest.\n\n\(text)",
                     symbol: "exclamationmark.triangle.fill", farbe: .vorgemerkt)
        case .fehler(let text): ergebnis(text, symbol: "xmark.circle.fill", farbe: .minus)
        }
    }

    private var formular: some View {
        @Bindable var u = u
        return Form {
            if u.ausLink {
                Section {
                    Label("Entwurf aus einem Link. Niemand außer Dir hat die Angaben geprüft: Bitte Empfänger, IBAN, Betrag und Zweck selbst gegenlesen.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.vorgemerkt)
                }
            }
            Section {
                #if os(iOS)
                Button { scanner = true } label: { Label("QR-Code scannen", systemImage: "qrcode.viewfinder") }
                Button { dateiWahl = true } label: { Label("Aus Datei einlesen …", systemImage: "doc.viewfinder") }
                #else
                Button { dateiWahl = true } label: { Label("Rechnung oder QR-Code einlesen …", systemImage: "doc.viewfinder") }
                #endif
                if u.liest {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Wird gelesen …").foregroundStyle(.secondary) }
                } else if !u.hinweis.isEmpty {
                    Text(u.hinweis).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                #if os(macOS)
                Text("PDF oder Bild. Du kannst die Datei auch auf dieses Fenster ziehen. Gelesen wird auf diesem Mac, es wird nichts übertragen.")
                #else
                Text("PDF oder Bild. Gelesen wird auf diesem Gerät, es wird nichts übertragen.")
                #endif
            }
            Section("Von") {
                Picker("Konto", selection: $u.konto) {
                    // Ohne Vorwahl steht das da, bis ein Konto gewählt ist.
                    if u.konto == nil { Text("Bitte Konto wählen").tag(Int64?.none) }
                    ForEach(u.konten(m), id: \.id) { k in
                        Text("\(k.name) · \(Format.betrag(k.balanceCents, k.currency))").tag(Optional(k.id))
                    }
                }
            }
            Section("An") {
                TextField("Empfänger", text: $u.name)
                    .onChange(of: u.name) { u.vorschlagen() }
                ForEach(u.vorschlaege, id: \.iban) { e in
                    Button { u.uebernehmen(e) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.name)
                            Text(e.iban).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                TextField("IBAN", text: $u.iban)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
                if !u.ibanKurz.isEmpty {
                    if u.ibanGueltig {
                        Text(u.bank.isEmpty ? "IBAN gültig" : u.bank).font(.caption).foregroundStyle(.secondary)
                    } else if u.ibanKurz.count >= 15 {
                        Text("Diese IBAN ist nicht gültig.").font(.caption).foregroundStyle(Color.minus)
                    }
                }
                if !u.vorbereitetVon.isEmpty {
                    Text("Vorbereitet von \(u.vorbereitetVon). Bitte alle Angaben prüfen.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Betrag und Zweck") {
                TextField("Betrag in Euro", text: $u.betrag)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                TextField("Verwendungszweck", text: $u.zweck, axis: .vertical).lineLimit(1...3)
                if u.zweck.count > 140 {
                    Text("Höchstens 140 Zeichen, es sind \(u.zweck.count).").font(.caption).foregroundStyle(Color.minus)
                }
            }
            Section("Ausführung") {
                Toggle("Echtzeitüberweisung", isOn: $u.echtzeit).disabled(u.mitTermin)
                Toggle("Zu einem späteren Termin", isOn: $u.mitTermin)
                if u.mitTermin {
                    DatePicker("Termin", selection: $u.termin, in: Date()..., displayedComponents: .date)
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $dateiWahl, allowedContentTypes: [.pdf, .image]) { ergebnis in
            if case .success(let url) = ergebnis { Task { await u.einlesen(url) } }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await u.einlesen(url) }
            return true
        }
        #if os(iOS)
        .sheet(isPresented: $scanner) {
            QRScannerBlatt { fund in
                u.uebernehmen(fund)
                scanner = false
            } schliessen: { scanner = false }
        }
        #endif
    }

    private var pruefen: some View {
        let k = m.alleKonten.first { $0.id == u.konto }
        return Form {
            if u.ausLink {
                Section {
                    Label("Entwurf aus einem Link. Niemand außer Dir hat die Angaben geprüft: Bitte Empfänger, IBAN, Betrag und Zweck selbst gegenlesen.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.vorgemerkt)
                }
            }
            Section {
                LabeledContent("Betrag") {
                    Text(Format.betrag(u.cent ?? 0)).font(.title2.weight(.semibold)).monospacedDigit()
                }
                LabeledContent("Von") {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(k?.name ?? "")
                        if let k { Text(Format.kontoKennung(k.bankName, k.iban, k.accountNumber)).font(.caption).monospacedDigit() }
                    }
                }
                LabeledContent("An", value: u.name)
                LabeledContent("IBAN", value: u.ibanLesbar)
                if !u.bank.isEmpty { LabeledContent("Bank", value: u.bank) }
                LabeledContent("Verwendungszweck", value: u.zweck.isEmpty ? "ohne" : u.zweck)
                LabeledContent("Ausführung", value: u.mitTermin ? "am \(u.termin.formatted(date: .abbreviated, time: .omitted))"
                                                                : (u.echtzeit ? "sofort, als Echtzeitüberweisung" : "sofort"))
            }
            Section {
                Text("Nach „Jetzt überweisen“ gibst Du den Auftrag in der App Deiner Bank frei. Vorher geht nichts hinaus.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func meldung(_ text: String, laeuft: Bool) -> some View {
        VStack(spacing: 16) {
            if laeuft { ProgressView() }
            Text(text).multilineTextAlignment(.center)
            if let f = u.frage, !f.message.isEmpty { Text(f.message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func abfrage(_ text: String, feld: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text)
            if let bild = u.frage?.image, let b = PlattformBild(data: bild) {
                Image(plattform: b).resizable().interpolation(.none).scaledToFit().frame(maxHeight: 180)
            }
            SecureField(feld, text: $wert)
                .textFieldStyle(.roundedBorder)
                .onSubmit { absenden() }
            Button("Weiter") { absenden() }.buttonStyle(.borderedProminent).disabled(wert.isEmpty)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func absenden() {
        let w = wert
        wert = ""
        u.eingabe(w)
    }

    private var empfaengerpruefung: some View {
        let p = u.pruefung
        return VStack(alignment: .leading, spacing: 14) {
            Label("Der Name passt nicht sicher zum Konto", systemImage: "person.fill.questionmark").font(.headline)
            switch p?.result {
            case .closeMatch: Text("Die Empfängerbank meldet einen ähnlichen Namen: \(p?.bankName ?? "").")
            case .noMatch: Text("Die Empfängerbank meldet: Der Name „\(p?.enteredName ?? "")“ gehört nicht zu dieser IBAN.")
            default: Text("Die Empfängerbank konnte den Namen nicht prüfen. \(p?.reason ?? "")")
            }
            if let hinweis = p?.notice, !hinweis.isEmpty { Text(hinweis).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Button("Nicht senden") { u.eingabe(nil) }.buttonStyle(.borderedProminent)
                Button("Trotzdem senden") { u.eingabe("senden") }
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ergebnis(_ text: String, symbol: String, farbe: Color) -> some View {
        VStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 44)).foregroundStyle(farbe)
            Text(text).multilineTextAlignment(.center).textSelection(.enabled)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if os(iOS)
import VisionKit

/// Kamera-Scanner für den Überweisungs-QR-Code (GiroCode).
struct QRScannerBlatt: View {
    var gefunden: (Einlesen.Fund) -> Void
    var schliessen: () -> Void
    @State private var meldung = "Halte die Kamera auf den QR-Code der Rechnung."

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    QRScanner { nutzlast in
                        if let f = Einlesen.ausQR(nutzlast) { gefunden(f) }
                        else { meldung = "Das ist kein QR-Code für eine Überweisung." }
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .bottom) {
                        Text(meldung).font(.callout).multilineTextAlignment(.center)
                            .padding(12).glassEffect(.regular, in: .rect(cornerRadius: 14)).padding(20)
                    }
                } else {
                    ContentUnavailableView("Kamera nicht verfügbar", systemImage: "camera",
                                           description: Text("Erlaube GroupBanking den Zugriff auf die Kamera in den Einstellungen des iPhones."))
                }
            }
            .navigationTitle("QR-Code scannen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { schliessen() } } }
        }
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    var gelesen: (String) -> Void

    func makeCoordinator() -> Helfer { Helfer(gelesen) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let s = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                          recognizesMultipleItems: false, isHighlightingEnabled: true)
        s.delegate = context.coordinator
        return s
    }

    func updateUIViewController(_ s: DataScannerViewController, context: Context) {
        if !s.isScanning { try? s.startScanning() }
    }

    static func dismantleUIViewController(_ s: DataScannerViewController, coordinator: Helfer) { s.stopScanning() }

    final class Helfer: NSObject, DataScannerViewControllerDelegate {
        let gelesen: (String) -> Void
        private var letzte = ""
        init(_ gelesen: @escaping (String) -> Void) { self.gelesen = gelesen }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for i in addedItems {
                if case .barcode(let b) = i, let p = b.payloadStringValue, p != letzte {
                    letzte = p
                    gelesen(p)
                }
            }
        }
    }
}
#endif
