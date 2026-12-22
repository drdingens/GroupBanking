import SwiftUI
import UniformTypeIdentifiers
import GiroCrabCore

/// Einstellungen › Konten: Bankzugänge mit ihren Konten, rechts die Angaben zum Gewählten.
struct KontenEinstellungen: View {
    @Environment(Modell.self) private var m
    @State private var auswahl: Eintrag?
    @State private var entfernen: Account?
    @State private var neuerZugang = false

    enum Eintrag: Hashable { case zugang(Int64), konto(Int64) }

    #if os(iOS)
    /// iPhone: Liste, ein Tipp öffnet die Angaben.
    var body: some View {
        List {
            ForEach(m.zugaenge, id: \.id) { z in
                Section {
                    NavigationLink {
                        ZugangAngaben(zugang: z).navigationTitle(z.displayName)
                    } label: { Label("Bankzugang", systemImage: "building.columns") }
                    ForEach(m.konten(von: z), id: \.id) { k in
                        NavigationLink {
                            KontoAngaben(konto: k).navigationTitle(k.name)
                        } label: {
                            HStack(spacing: 10) {
                                LogoKreis(art: .konto(k), text: k.bankName.isEmpty ? k.name : k.bankName,
                                          farbe: Color(hex: k.colorHex) ?? .accentColor, groesse: 26)
                                Text(k.name)
                            }
                        }
                    }
                } header: { Text(z.displayName) }
            }
            if !m.ohneZugang.isEmpty {
                Section("Ohne Online-Zugang") {
                    ForEach(m.ohneZugang, id: \.id) { k in
                        NavigationLink {
                            KontoAngaben(konto: k).navigationTitle(k.name)
                        } label: {
                            HStack(spacing: 10) {
                                LogoKreis(art: .konto(k), text: k.bankName.isEmpty ? k.name : k.bankName,
                                          farbe: Color(hex: k.colorHex) ?? .accentColor, groesse: 26)
                                Text(k.name)
                            }
                        }
                    }
                }
            }
            Section {
                Button { neuerZugang = true } label: { Label("Bankzugang hinzufügen", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $neuerZugang) { ZugangBlatt(schliessen: { neuerZugang = false }) }
    }
    #else
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $auswahl) {
                    ForEach(m.zugaenge, id: \.id) { z in
                        Label(z.displayName, systemImage: "building.columns")
                            .tag(Eintrag.zugang(z.id))
                        ForEach(m.konten(von: z), id: \.id) { k in
                            HStack(spacing: 8) {
                                LogoKreis(art: .konto(k), text: k.bankName.isEmpty ? k.name : k.bankName,
                                          farbe: Color(hex: k.colorHex) ?? .accentColor, groesse: 18)
                                Text(k.name)
                            }
                            .padding(.leading, 16)
                            .tag(Eintrag.konto(k.id))
                            .contextMenu {
                                Button("Konto entfernen …", role: .destructive) { entfernen = k }
                            }
                        }
                    }
                    if !m.ohneZugang.isEmpty {
                        Label("Ohne Online-Zugang", systemImage: "pencil.and.list.clipboard")
                            .selectionDisabled()
                        ForEach(m.ohneZugang, id: \.id) { k in
                            HStack(spacing: 8) {
                                LogoKreis(art: .konto(k), text: k.bankName.isEmpty ? k.name : k.bankName,
                                          farbe: Color(hex: k.colorHex) ?? .accentColor, groesse: 18)
                                Text(k.name)
                            }
                            .padding(.leading, 16)
                            .tag(Eintrag.konto(k.id))
                        }
                    }
                }
                Divider()
                HStack {
                    Button { neuerZugang = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .help("Bankzugang hinzufügen")
                    Spacer()
                }
                .padding(8)
            }
            .frame(width: 260)
            .confirmationDialog("„\(entfernen?.name ?? "")“ entfernen?",
                                isPresented: Binding(get: { entfernen != nil }, set: { if !$0 { entfernen = nil } })) {
                Button("Entfernen", role: .destructive) {
                    guard let k = entfernen else { return }
                    if auswahl == .konto(k.id) { auswahl = k.connectionId.map { .zugang($0) } }
                    m.kontoEntfernen(k.id)
                }
            } message: {
                Text("Das Konto und seine Umsätze werden aus GroupBanking gelöscht und nicht mehr abgerufen. Bei der Bank ändert sich nichts.")
            }
            Divider()
            Group {
                switch auswahl {
                case .zugang(let id):
                    if let z = m.zugaenge.first(where: { $0.id == id }) { ZugangAngaben(zugang: z).id(id) }
                case .konto(let id):
                    if let k = m.alleKonten.first(where: { $0.id == id }) {
                        KontoAngaben(konto: k, nachEntfernen: { auswahl = k.connectionId.map { .zugang($0) } }).id(id)
                    }
                case nil:
                    ContentUnavailableView("Bankzugang oder Konto wählen", systemImage: "building.columns")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $neuerZugang) { ZugangBlatt(schliessen: { neuerZugang = false }) }
    }
    #endif
}

struct ZugangAngaben: View {
    @Environment(Modell.self) private var m
    let zugang: BankConnection
    @State private var abstandGeaendert = 0
    @State private var name = ""
    @State private var anmeldename = ""
    @State private var geraet = ""
    @State private var pin = ""
    @State private var loeschenFragen = false
    @State private var paypalId = ""
    @State private var pinLoeschenFragen = false
    @State private var gesichert: [String] = []
    @Environment(\.dismiss) private var zurueck

    var body: some View {
        Form {
            Section {
                TextField("Name der Bank", text: $name)
                TextField("Anmeldename", text: $anmeldename)
                if let h = Plattform.anmeldeHinweis(blz: zugang.bankCode) {
                    Text(h).font(.caption).foregroundStyle(.secondary)
                }
                if let w = Plattform.anmeldeWarnung(blz: zugang.bankCode, name: anmeldename) {
                    Label(w, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                TextField("Gerät für die Freigabe", text: $geraet, prompt: Text("nur, wenn die Bank danach fragt"))
                    .autocorrectionDisabled()
                if Modell.geraetIstAnmeldename(geraet, anmeldename) {
                    Label("Das ist der Anmeldename, nicht das Gerät. Wähl das Gerät über „Geräte der Bank zeigen“.",
                          systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                if zugang.connector == .finTsGeneric {
                    Button("Geräte der Bank zeigen") { m.geraeteZeigen(zugang) }
                        .disabled(m.abruf != nil)
                        .einzeln()
                }
                LabeledContent("Bankleitzahl", value: zugang.bankCode)
                HStack {
                    Spacer()
                    Button("Änderungen sichern") {
                        m.zugangAendern(zugang, name: name, anmeldename: anmeldename, geraet: geraet)
                        if m.fehler == nil { gesichert = [name, anmeldename, geraet] }
                    }
                    // Nach dem Sichern wird der Knopf grau: Vergleich mit dem zuletzt gesicherten Stand.
                    .disabled([name, anmeldename, geraet] == gesichert || Modell.geraetIstAnmeldename(geraet, anmeldename))
                }
            }
            Section("Konten") {
                let liste = m.konten(von: zugang)
                if liste.isEmpty { Text("Noch keine Konten abgerufen.").foregroundStyle(.secondary) }
                ForEach(liste, id: \.id) { Text($0.name) }
                ForEach(m.entfernteKonten(von: zugang), id: \.accountRef) { e in
                    HStack {
                        Text(e.name.isEmpty ? e.number : e.name).foregroundStyle(.secondary)
                        Text("entfernt").font(.caption).foregroundStyle(.tertiary)
                        Spacer()
                        Button("Wieder abrufen") { m.kontoWiederAbrufen(zugang, e.accountRef) }
                            .disabled(m.abruf != nil)
                    }
                }
                Text("Name, Gruppe und Logo eines Kontos änderst Du, wenn Du das Konto links wählst. Der Name des Zugangs erscheint nur hier.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Ältere Umsätze") {
                Button("Ältere Umsätze holen") { m.aeltereUmsaetzeHolen(zugang) }
                    .disabled(m.abruf != nil)
                    .einzeln()
                Text("Holt einmal alle Umsätze, die die Bank herausgibt, oft ein bis zwei Jahre. Die Bank verlangt dafür meist eine Freigabe. Danach geht es wie gewohnt weiter.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Dienste mit API-Schlüssel (Bitpanda, Stripe, SumUp) haben keine PIN: derselbe Abschnitt, andere Wörter.
            let mitSchluessel = [ConnectorKind.bitpanda, .stripe, .sumUp].contains(zugang.connector)
            if zugang.connector == .payPal {
                Section("Zugangsdaten der PayPal-App") {
                    TextField("Client-ID", text: $paypalId).autocorrectionDisabled()
                    SecureField("Secret", text: $pin)
                    Button("Neue Zugangsdaten speichern") {
                        do { try m.paypalDatenSetzen(zugang.id, clientId: paypalId.trimmingCharacters(in: .whitespaces), secret: pin.trimmingCharacters(in: .whitespaces)); paypalId = ""; pin = "" }
                        catch { m.fehler = m.beschreibung(error) }
                    }
                    .disabled(paypalId.isEmpty || pin.isEmpty)
                    Text("Nur nötig, wenn Du bei PayPal ein neues Secret erzeugt hast. Die gespeicherten Zugangsdaten werden nicht angezeigt.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Section(mitSchluessel ? "API-Schlüssel" : "PIN") {
                    if m.pinGespeichert(zugang) {
                        LabeledContent(mitSchluessel ? "API-Schlüssel" : "PIN", value: "im Tresor gespeichert")
                        Button(mitSchluessel ? "Gespeicherten Schlüssel löschen" : "Gespeicherte PIN löschen", role: .destructive) { pinLoeschenFragen = true }
                            .confirmationDialog(mitSchluessel ? "API-Schlüssel löschen?" : "PIN löschen?", isPresented: $pinLoeschenFragen, titleVisibility: .visible) {
                                Button("Löschen", role: .destructive) { m.pinSetzen(zugang, nil) }
                                Button("Abbrechen", role: .cancel) {}
                            } message: {
                                Text(mitSchluessel ? "Er wird auf allen Deinen Geräten gelöscht. Beim nächsten Abruf fragt GroupBanking wieder danach."
                                                   : "Sie wird auf allen Deinen Geräten gelöscht. Beim nächsten Abruf fragt GroupBanking wieder danach.")
                            }
                    } else {
                        SecureField(mitSchluessel ? "API-Schlüssel" : "PIN oder Passwort", text: $pin)
                    .textContentType(.password)
                        Button(mitSchluessel ? "Schlüssel im Tresor speichern" : "PIN im Tresor speichern") { m.pinSetzen(zugang, pin); pin = "" }.disabled(pin.isEmpty)
                    }
                }
            }
            Section("Abruf") {
                Picker("Beim Abruf aller Konten", selection: Binding(get: { m.abrufAbstand(zugang) },
                                                                    set: { m.abrufAbstandSetzen(zugang, $0); abstandGeaendert += 1 })) {
                    ForEach(Modell.Abrufabstand.allCases) { Text($0.titel).tag($0) }
                }
                .id(abstandGeaendert)
                if m.abrufAbstand(zugang) == .monatstag {
                    Picker("Ab dem", selection: Binding(get: { m.abrufTag(zugang) }, set: { m.abrufTagSetzen(zugang, $0); abstandGeaendert += 1 })) {
                        ForEach(1...31, id: \.self) { Text("\($0).").tag($0) }
                    }
                    Text("Läuft beim ersten Abruf an oder nach diesem Tag mit, danach erst wieder im nächsten Monat. In kürzeren Monaten gilt der letzte Tag.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let unix = zugang.lastSyncUnix, unix > 0 {
                    LabeledContent("Zuletzt abgerufen",
                                   value: Date(timeIntervalSince1970: TimeInterval(unix)).formatted(.relative(presentation: .named)))
                }
                Text("Vorgabe für alle Konten dieses Zugangs; einzelne Konten können einen eigenen Abstand haben. „Abrufen“ hier unten ruft immer alle Konten dieses Zugangs ab.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Abrufen") { m.zugangAbrufen(zugang) }.disabled(m.abruf != nil).einzeln()
                    Spacer()
                    Button("Bankzugang löschen", role: .destructive) { loeschenFragen = true }.einzeln()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            name = zugang.displayName
            anmeldename = zugang.loginName
            geraet = m.geraetName(zugang)
            gesichert = [name, anmeldename, geraet]
        }
        // Nach einem Abruf kann das Gerät im Abruf-Fenster gewählt worden sein.
        .onChange(of: m.abruf == nil) {
            geraet = m.geraetName(zugang)
            if gesichert.count == 3 { gesichert[2] = geraet }
        }
        .confirmationDialog("„\(zugang.displayName)“ löschen?", isPresented: $loeschenFragen) {
            Button("Löschen", role: .destructive) {
                m.zugangLoeschen(zugang)
                #if os(iOS)
                zurueck()
                #endif
            }
        } message: {
            Text("Der Zugang und seine Konten mit allen Umsätzen werden aus GroupBanking entfernt.")
        }
    }
}

struct KontoAngaben: View {
    @Environment(Modell.self) private var m
    @Environment(Logos.self) private var logos
    let konto: Account
    var nachEntfernen: () -> Void = {}
    @State private var name = ""
    @State private var website = ""
    @State private var iban = ""
    @State private var entfernenFragen = false
    @State private var abstandGeaendert = 0
    @Environment(\.dismiss) private var zurueck
    @State private var appSymbolSuchen = false
    @State private var bildImport = false
    @State private var umsatzImport = false
    @State private var importDatei: ImportDatei?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name).onSubmit { m.kontoUmbenennen(konto.id, name) }
                Picker("Gruppe", selection: Binding(
                    get: { konto.userGroupUuid ?? "" },
                    set: { uuid in m.kontoVerschieben(konto.id, nach: m.kontoGruppen.first { $0.uuid == uuid }) })) {
                    Text("Ohne Gruppe").tag("")
                    ForEach(m.kontoGruppen, id: \.uuid) { Text($0.name).tag($0.uuid) }
                }
                if ohneZugang {
                    TextField("IBAN", text: $iban, prompt: Text("freiwillig"))
                        .onSubmit { m.kontoIbanSetzen(konto.id, iban) }
                    Text("Mit der IBAN erkennt GroupBanking die Bank und zeigt ihr Logo. Logo und Einstellungen des Kontos werden dann auch zwischen Deinen Geräten abgeglichen.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    LabeledContent("Bank", value: konto.bankName)
                    LabeledContent("Nummer", value: Format.kurznummer(konto.iban, konto.accountNumber))
                }
                HStack {
                    Spacer()
                    if ohneZugang {
                        Button("IBAN sichern") { m.kontoIbanSetzen(konto.id, iban) }.disabled(ibanRoh == konto.iban)
                    }
                    Button("Name sichern") { m.kontoUmbenennen(konto.id, name) }.disabled(name == konto.name)
                }
            }
            if !ohneZugang {
            Section("Abruf") {
                Picker("Abstand", selection: Binding(get: { m.kontoAbstand(konto)?.rawValue ?? -1 },
                                                     set: { m.kontoAbstandSetzen(konto, Modell.Abrufabstand(rawValue: $0)); abstandGeaendert += 1 })) {
                    Text("Wie der Zugang").tag(-1)
                    ForEach(Modell.Abrufabstand.allCases) { Text($0.titel).tag($0.rawValue) }
                }
                .id(abstandGeaendert)
                if m.kontoAbstand(konto) == .monatstag {
                    Picker("Ab dem", selection: Binding(get: { m.kontoTag(konto) }, set: { m.kontoTagSetzen(konto, $0); abstandGeaendert += 1 })) {
                        ForEach(1...31, id: \.self) { Text("\($0).").tag($0) }
                    }
                    Text("Läuft beim ersten Abruf an oder nach diesem Tag mit, danach erst wieder im nächsten Monat. In kürzeren Monaten gilt der letzte Tag.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Für Konten, die sich selten ändern, zum Beispiel ein Kredit: Sie bleiben beim Abruf aus, bis der Abstand um ist.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            AuszugAbschnitt(konto: konto)
            }
            Section("Logo") {
                HStack(spacing: 12) {
                    LogoKreis(art: .konto(konto), text: konto.bankName.isEmpty ? konto.name : konto.bankName,
                              farbe: Color(hex: konto.colorHex) ?? .accentColor, groesse: 44)
                    VStack(alignment: .leading, spacing: 6) {
                        Button("App-Symbol suchen …") { appSymbolSuchen = true }.einzeln()
                        Button("Eigenes Bild wählen …") { bildWaehlen() }.einzeln()
                        if logos.stand >= 0, FileManager.default.fileExists(atPath: Account.eigenesBild(konto.id).path) {
                            Button("Bild entfernen") {
                                m.kontoBildSetzen(konto.id, nil)
                                logos.kontoGeaendert(konto.id)
                            }
                            .einzeln()
                        }
                    }
                }
                TextField("Website für das Logo", text: $website, prompt: Text("zum Beispiel miles-and-more.com"))
                    .onSubmit { m.kontoLogoSetzen(konto.id, website); logos.kontoGeaendert(konto.id) }
                Text("Ein App-Symbol oder eigenes Bild geht vor. Ohne Bild und ohne Website zeigt GroupBanking das Logo der Bank.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Website sichern") { m.kontoLogoSetzen(konto.id, website); logos.kontoGeaendert(konto.id) }
                }
            }
            Section("Ältere Umsätze") {
                Button("Umsätze importieren …") { umsatzImport = true }.einzeln()
                Text("Zum Beispiel ein Export aus Outbank oder MoneyMoney (CSV). Erst kommt ein Probelauf; Umsätze, die schon da sind, werden nicht doppelt übernommen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Spacer()
                    Button(ohneZugang ? "Konto löschen …" : "Konto entfernen …", role: .destructive) { entfernenFragen = true }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $bildImport, allowedContentTypes: [.image]) { ergebnis in
            if case .success(let url) = ergebnis { bildUebernehmen(url) }
        }
        .background {
            // Zweiter Dateiwähler an eigener Ansicht: zwei fileImporter an derselben Ansicht stören sich.
            Color.clear.fileImporter(isPresented: $umsatzImport, allowedContentTypes: [.commaSeparatedText, .plainText, .xml, .data]) { ergebnis in
                switch ergebnis {
                case .failure(let e):
                    m.fehler = "Die Datei ließ sich nicht öffnen: \(e.localizedDescription)"
                case .success(let url):
                    let frei = url.startAccessingSecurityScopedResource()
                    defer { if frei { url.stopAccessingSecurityScopedResource() } }
                    do { importDatei = ImportDatei(daten: try Data(contentsOf: url), name: url.lastPathComponent) } catch {
                        m.fehler = "„\(url.lastPathComponent)“ ließ sich nicht lesen: \(error.localizedDescription)"
                    }
                }
            }
        }
        .sheet(item: $importDatei) { d in UmsatzImport(konto: konto, datei: d, schliessen: { importDatei = nil }) }
        .sheet(isPresented: $appSymbolSuchen) { AppSymbolSuche(konto: konto, schliessen: { appSymbolSuchen = false }) }
        .confirmationDialog("„\(konto.name)“ entfernen?", isPresented: $entfernenFragen) {
            Button("Entfernen", role: .destructive) {
                let id = konto.id
                nachEntfernen()
                if ohneZugang { m.kontoManuellLoeschen(id) } else { m.kontoEntfernen(id) }
                #if os(iOS)
                zurueck()
                #endif
            }
        } message: {
            Text(ohneZugang ? "Das Konto und seine von Hand eingetragenen Buchungen werden auf allen Deinen Geräten gelöscht."
                            : "Das Konto und seine Umsätze werden aus GroupBanking gelöscht und nicht mehr abgerufen. Bei der Bank ändert sich nichts.")
        }
        .onAppear {
            name = konto.name
            iban = konto.iban
            website = UserDefaults.standard.string(forKey: Account.logoSchluessel(konto.id)) ?? ""
        }
    }

    private var ohneZugang: Bool { m.manuell.contains(konto.id) || m.kredite[konto.id] != nil }
    private var ibanRoh: String { String(iban.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    private func bildWaehlen() { bildImport = true }

    private func bildUebernehmen(_ url: URL) {
        let frei = url.startAccessingSecurityScopedResource()
        defer { if frei { url.stopAccessingSecurityScopedResource() } }
        m.kontoBildSetzen(konto.id, url)
        logos.kontoGeaendert(konto.id)
    }
}

extension View {
    /// iPhone: In einer Formularzeile mit mehreren Knöpfen löst ein Tipp sonst alle aus.
    @ViewBuilder func einzeln() -> some View {
        #if os(iOS)
        buttonStyle(.borderless)
        #else
        self
        #endif
    }
}

struct ImportDatei: Identifiable {
    let id = UUID()
    let daten: Data
    let name: String
}

/// Probelauf und Import einer Umsatzdatei in ein Konto.
struct UmsatzImport: View {
    @Environment(Modell.self) private var m
    let konto: Account
    let datei: ImportDatei
    let schliessen: () -> Void
    @State private var vorschau: Result<MoneyMoneyImportPreview, Meldung>?
    @State private var fertig: Result<MoneyMoneyImportResult, Meldung>?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Umsätze importieren").font(.title2.weight(.semibold))
            Text("\(datei.name) → \(konto.name)").font(.callout).foregroundStyle(.secondary).lineLimit(2)
            switch fertig {
            case .success(let r):
                Text(r.imported == 1 ? "1 Umsatz übernommen." : "\(r.imported) Umsätze übernommen.")
                if r.duplicates > 0 { Text("\(r.duplicates) waren schon da.").foregroundStyle(.secondary) }
            case .failure(let f):
                Label(f.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case nil:
                switch vorschau {
                case .success(let v):
                    LabeledContent("Umsätze in der Datei", value: "\(v.totalRows)")
                    if let a = v.dateRangeStart, let b = v.dateRangeEnd {
                        LabeledContent("Zeitraum", value: "\(Format.datum(a)) bis \(Format.datum(b))")
                    }
                    LabeledContent("Schon vorhanden", value: "\(v.duplicatesSkippedOrEnriched)")
                    LabeledContent("Neu", value: "\(v.newBookings)")
                case .failure(let f):
                    Label(f.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case nil:
                    ProgressView().controlSize(.small)
                }
            }
            HStack {
                Spacer()
                if case .none = fertig {
                    Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                    Button("Importieren") { fertig = m.importieren(konto.id, datei.daten, datei.name) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!kannImportieren)
                } else {
                    Button("Fertig") { schliessen() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .macBreite(440)
        .task { vorschau = m.importVorschau(konto.id, datei.daten, datei.name) }
    }

    private var kannImportieren: Bool {
        if case .success(let v) = vorschau { return v.newBookings > 0 }
        return false
    }
}

/// Kontoauszüge eines Kontos: mit dem Abruf holen, jetzt holen, Ablageort (nur Mac), die letzten Auszüge.
struct AuszugAbschnitt: View {
    @Environment(Modell.self) private var m
    let konto: Account
    @State private var alle = false
    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var neueSchluessel = false

    var body: some View {
        let liste = m.auszuege(konto.id)
        Section("Kontoauszüge") {
            Toggle("Auszüge beim Abruf mitholen", isOn: Binding(get: { m.auszuegeMitAbruf(konto.id) },
                                                              set: { m.auszuegeMitAbrufSetzen(konto.id, $0) }))
            if let z = m.zugang(von: konto), Modell.istComdirect(z) {
                if !m.comdirectSchluesselDa() || neueSchluessel {
                    TextField("Client-ID", text: $clientId).autocorrectionDisabled()
                    SecureField("Client-Secret", text: $clientSecret)
                    Button("Schlüssel sichern") {
                        m.comdirectSchluesselSetzen(id: clientId, secret: clientSecret)
                        clientId = ""; clientSecret = ""; neueSchluessel = false
                    }
                    .disabled(clientId.isEmpty || clientSecret.isEmpty)
                } else {
                    LabeledContent("Client-ID und Secret") {
                        HStack { Text("gespeichert").foregroundStyle(.secondary); Button("Ändern") { neueSchluessel = true } }
                    }
                }
                Toggle("Postbox der comdirect abrufen", isOn: Binding(get: { m.archivAn(z) }, set: { m.archivSetzen(z, $0) }))
                    .disabled(!m.comdirectSchluesselDa())
                Text("Die comdirect gibt Auszüge nicht per FinTS heraus, nur in der Postbox über ihre eigene Schnittstelle. Dafür braucht GroupBanking Client-ID und Secret aus dem comdirect-Entwicklerportal. Du gibst in der comdirect-App frei. Beim Abruf von Hand höchstens einmal in der Woche, im Hintergrund nie.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let z = m.zugang(von: konto), Modell.hatArchiv(z) {
                Toggle("Online-Archiv der Consorsbank abrufen", isOn: Binding(get: { m.archivAn(z) }, set: { m.archivSetzen(z, $0) }))
                Text("Die Consorsbank gibt Auszüge nicht per FinTS heraus, nur im Online-Archiv. GroupBanking meldet sich dort mit Kontonummer und PIN an, Du gibst in der Consorsbank-App frei. Beim Abruf von Hand höchstens einmal in der Woche, im Hintergrund nie.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Auszüge jetzt holen") { m.auszuegeHolen(konto) }
                .disabled(m.abruf != nil)
                .einzeln()
            Text("Beim Abruf höchstens einmal in der Woche. „Jetzt holen“ fragt die Bank sofort, meist mit Freigabe.")
                .font(.caption).foregroundStyle(.secondary)
            #if os(macOS)
            LabeledContent("Ablageort") {
                HStack {
                    Text(m.auszugOrdner(konto.id).map { $0.lastPathComponent } ?? "keiner")
                        .foregroundStyle(m.auszugOrdner(konto.id) == nil ? .secondary : .primary)
                        .help(m.auszugOrdner(konto.id)?.path ?? "")
                    Button("Wählen …") {
                        if let url = Plattform.ordnerWaehlen(start: m.auszugOrdner(konto.id)) { m.auszugOrdnerSetzen(konto.id, url) }
                    }
                    if m.auszugOrdner(konto.id) != nil {
                        Button("Entfernen") { m.auszugOrdnerSetzen(konto.id, nil) }
                    }
                }
            }
            Toggle("In Jahresordner ablegen", isOn: Binding(get: { m.auszugJahre(konto.id) }, set: { m.auszugJahreSetzen(konto.id, $0) }))
            Text("Neue Auszüge legt GroupBanking dort ab, als „\(m.auszugJahre(konto.id) ? "2026/" : "")\(Modell.auszugName("2026-10-31", konto.name))“ mit dem Datum des Auszugs. Was dort schon liegt, wird nicht überschrieben.")
                .font(.caption).foregroundStyle(.secondary)
            #endif
            if liste.isEmpty {
                Text("Noch keine Auszüge abgeholt.").foregroundStyle(.secondary)
            } else {
                ForEach(alle ? liste : Array(liste.prefix(6)), id: \.id) { d in
                    HStack {
                        Text(Format.datum(Modell.auszugDatum(d))).monospacedDigit()
                        Text(d.title).lineLimit(1).foregroundStyle(.secondary)
                        Spacer()
                        #if os(macOS)
                        if m.auszugAbgelegt(konto.id, d.id) {
                            Image(systemName: "checkmark.circle").foregroundStyle(.secondary).help("abgelegt")
                        }
                        #endif
                        Button("Öffnen") { m.auszugOeffnen(d, konto.name) }
                    }
                }
                if liste.count > 6 {
                    Button(alle ? "Weniger zeigen" : "Alle \(liste.count) zeigen") { alle.toggle() }.einzeln()
                }
            }
        }
    }
}
