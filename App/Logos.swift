import SwiftUI
import GiroCrabCore

/// Lädt Logos über den Kern (DuckDuckGo, nur die Domain geht hinaus) und hält sie im Speicher.
@MainActor @Observable
final class Logos {
    static let bankenSchluessel = "logos.banken"
    static let haendlerSchluessel = "logos.haendler"

    private var bilder: [String: PlattformBild] = [:]
    @ObservationIgnored private var fehlt: Set<String> = []
    weak var modell: Modell?

    var banken: Bool = UserDefaults.standard.object(forKey: bankenSchluessel) as? Bool ?? true {
        didSet { UserDefaults.standard.set(banken, forKey: Logos.bankenSchluessel); anbieterSetzen(modell?.tresor) }
    }
    var haendler: Bool = UserDefaults.standard.object(forKey: haendlerSchluessel) as? Bool ?? true {
        didSet { UserDefaults.standard.set(haendler, forKey: Logos.haendlerSchluessel); anbieterSetzen(modell?.tresor) }
    }
    /// Wird erhöht, wenn sich ein eigenes Logo eines Kontos ändert; Ansichten lesen es, um neu zu zeichnen.
    var stand = 0

    /// Schaltet den Anbieter im Tresor: an, sobald einer der beiden Schalter an ist.
    func anbieterSetzen(_ tresor: Vault?) {
        try? tresor?.setSetting(key: "merchants.online_logos", value: (banken || haendler) ? "duckduckgo" : "off")
    }

    func kontoGeaendert(_ id: Int64) {
        bilder["datei:\(id)"] = nil
        stand += 1
    }

    @ObservationIgnored private var laufend: [String: Task<PlattformBild?, Never>] = [:]

    /// Sofort verfügbares Bild (Speicher oder eigene Datei), ohne Netz.
    func bild(_ domain: String?) -> PlattformBild? {
        guard let domain, !domain.isEmpty else { return nil }
        if let b = bilder[domain] { return b }
        if domain.hasPrefix("datei:"), let id = Int64(domain.dropFirst(6)) {
            return Plattform.bild(Account.eigenesBild(id))
        }
        return nil
    }

    /// Lädt ein Logo; mehrere Zeilen mit derselben Domain warten auf dieselbe Anfrage.
    func laden(_ domain: String) async -> PlattformBild? {
        if let b = bild(domain) { return b }
        if fehlt.contains(domain) || domain.hasPrefix("datei:") { return nil }
        if let t = laufend[domain] { return await t.value }
        guard let tresor = modell?.tresor else { return nil }
        let t = Task<PlattformBild?, Never> {
            guard let daten = try? await tresor.fetchLogo(domain: domain) else { return nil }
            return PlattformBild(data: daten)
        }
        laufend[domain] = t
        let b = await t.value
        laufend[domain] = nil
        if let b { bilder[domain] = b } else { fehlt.insert(domain) }
        return b
    }

    // MARK: App-Symbole aus dem App Store

    struct AppSymbol: Identifiable, Hashable {
        let id: Int
        let name: String
        let anbieter: String
        let finanzen: Bool
        let bild: URL
    }

    /// Sucht im deutschen App Store; an Apple geht nur der Suchbegriff.
    func appSymbole(suche: String) async -> [AppSymbol] {
        var teile = URLComponents(string: "https://itunes.apple.com/search")!
        teile.queryItems = [.init(name: "term", value: suche), .init(name: "country", value: "de"),
                            .init(name: "entity", value: "software"), .init(name: "limit", value: "12")]
        guard let url = teile.url, let (daten, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: daten) as? [String: Any],
              let treffer = json["results"] as? [[String: Any]] else { return [] }
        return treffer.compactMap { t in
            guard let id = t["trackId"] as? Int, let name = t["trackName"] as? String,
                  let b = (t["artworkUrl512"] ?? t["artworkUrl100"]) as? String, let bild = URL(string: b) else { return nil }
            return AppSymbol(id: id, name: name, anbieter: t["sellerName"] as? String ?? "",
                             finanzen: (t["primaryGenreName"] as? String) == "Finance", bild: bild)
        }
    }

    @discardableResult
    func appSymbolUebernehmen(_ s: AppSymbol, konto: Int64, vonSelbst: Bool = false) async -> Bool {
        guard let (daten, _) = try? await URLSession.shared.data(from: s.bild),
              modell?.kontoBildSetzen(konto, daten: daten) == true else { return false }
        // Ein von selbst gesetztes Symbol bekommt ein altes Datum: Im Abgleich gewinnt dann immer ein gewähltes Bild.
        if vonSelbst {
            try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceReferenceDate: 0)],
                                                   ofItemAtPath: Account.eigenesBild(konto).path)
        }
        kontoGeaendert(konto)
        return true
    }

    /// Suchbegriff für ein Konto: Name der Bank ohne Rechtsform; Miles-&-More-Karten haben eine eigene App.
    /// Ohne Banknamen der Name des Kontos, aber nur in der Suche, die Du selbst öffnest; die automatische
    /// Zuordnung (`appSymboleErgaenzen`) lässt Konten ohne Banknamen aus.
    static func suchbegriff(_ k: Account) -> String {
        if k.name.localizedCaseInsensitiveContains("miles & more") { return "Miles & More Kreditkarte" }
        var s = k.bankName
        for rechtsform in [" AG", " eG", " GmbH", " SE", " KGaA"] where s.hasSuffix(rechtsform) { s.removeLast(rechtsform.count) }
        return s.isEmpty ? k.name : s
    }

    /// Neue Konten bekommen einmal von selbst das erste passende App-Symbol (Kategorie Finanzen).
    func appSymboleErgaenzen(_ konten: [Account]) async {
        guard banken else { return }
        for k in konten {
            let schluessel = "logo.appsymbol.versucht.\(k.id)"
            if UserDefaults.standard.bool(forKey: schluessel) { continue }
            UserDefaults.standard.set(true, forKey: schluessel)
            if FileManager.default.fileExists(atPath: Account.eigenesBild(k.id).path) { continue }
            if !(UserDefaults.standard.string(forKey: Account.logoSchluessel(k.id)) ?? "").isEmpty { continue }
            // Erst eine App, die so heißt wie gesucht (Miles & More steht unter „Reisen“), sonst die erste Finanz-App.
            // Ohne Bank (Konto ohne Online-Zugang) wird nicht von selbst gesucht, sonst käme ein Treffer zum Kontonamen.
            if k.bankName.isEmpty { continue }
            let begriff = Logos.suchbegriff(k)
            if begriff.isEmpty { continue }
            let treffer = await appSymbole(suche: begriff)
            let passend = treffer.first { begriff.localizedCaseInsensitiveContains($0.name) } ?? treffer.first(where: \.finanzen)
            if let passend { await appSymbolUebernehmen(passend, konto: k.id, vonSelbst: true) }
        }
    }

    func vergessen(_ domain: String) { bilder[domain] = nil; fehlt.remove(domain) }

    func leeren() {
        _ = try? modell?.tresor?.clearLogoCache()
        bilder = [:]
        fehlt = []
    }
}

/// Logo im Kreis; ohne Logo das Monogramm. Beachtet die Schalter in den Einstellungen.
struct LogoKreis: View {
    @Environment(Logos.self) private var logos
    enum Art { case konto(Account), haendler(String?) }
    let art: Art
    let text: String
    var farbe: Color = .accentColor
    var groesse: CGFloat = 28

    private var domain: String? {
        _ = logos.stand
        switch art {
        case .konto(let k): return logos.banken ? k.logoDomain : nil
        case .haendler(let d): return logos.haendler ? d : nil
        }
    }

    @State private var geladen: PlattformBild?

    var body: some View {
        Group {
            if let b = logos.bild(domain) ?? geladen {
                bildAnsicht(b)
            } else {
                Monogramm(text: text, farbe: farbe, groesse: groesse, eckig: fuellend)
            }
        }
        .task(id: domain) {
            geladen = nil
            if let d = domain { geladen = await logos.laden(d) }
        }
    }

    /// Kontologos füllen ein Quadrat mit den Ecken eines App-Symbols; Händlerlogos behalten einen weißen Rand, damit nichts abgeschnitten wird.
    private var fuellend: Bool { if case .konto = art { return true } else { return false } }

    @ViewBuilder
    private func bildAnsicht(_ b: PlattformBild) -> some View {
        if fuellend {
            Image(plattform: b)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: groesse, height: groesse)
                .clipShape(RoundedRectangle(cornerRadius: groesse * 0.225, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: groesse * 0.225, style: .continuous).strokeBorder(.quaternary))
        } else {
            Image(plattform: b)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .padding(groesse * 0.14)
                .frame(width: groesse, height: groesse)
                .background(Circle().fill(.white))
                .overlay(Circle().strokeBorder(.quaternary))
                .clipShape(Circle())
        }
    }
}

struct DarstellungEinstellungen: View {
    @Environment(Modell.self) private var m
    @Environment(Logos.self) private var logos
    @AppStorage("gruppe.nurKopf") private var nurKopf = false
    var body: some View {
        @Bindable var logos = logos
        @Bindable var m = m
        Form {
            Section("Gruppen") {
                Toggle("Nur den Kopf der Gruppe einfärben", isOn: $nurKopf)
            }
            Section("Stripe und SumUp") {
                Toggle("Gebühr in der Zeile der Zahlung", isOn: $m.stripeEineZeile)
            }
            Section("PayPal") {
                Toggle("Einzüge ausblenden", isOn: $m.paypalEinzuegeAus)
                Text("PayPal holt das Geld für einen Kauf vom Bankkonto oder von der Karte. Dieser Einzug steht sonst als eigene Zeile neben der Zahlung. Gilt für direkt angebundene PayPal-Konten.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Logos") {
                Toggle("Bank-Logos", isOn: $logos.banken)
                Toggle("Händlerlogos", isOn: $logos.haendler)
                Text("Für ein Händlerlogo schickt GroupBanking nur die Website-Adresse an DuckDuckGo, zum Beispiel edeka.de. Für das Symbol eines Kontos sucht es mit dem Namen der Bank im App Store von Apple. Beträge, Kontonamen und Kontonummern werden nicht übertragen.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Gespeicherte Logos löschen") { logos.leeren() }
            }
        }
        .formStyle(.grouped)
    }
}

/// Wo eine Summe steht und was in die Summe einer Obergruppe zählt.
struct SummenEinstellungen: View {
    @Environment(Modell.self) private var m

    var body: some View {
        Form {
            if !m.obersteEbene.isEmpty {
                Section {
                    ForEach(m.obersteEbene, id: \.uuid) { g in
                        schalterzeile(g, eingerueckt: false, Binding(get: { m.summeZeigen(g) }, set: { m.summeZeigenSetzen(g, $0) }))
                        if m.istOber(g) {
                            ForEach(m.gruppen(in: g), id: \.uuid) { u in
                                schalterzeile(u, eingerueckt: true, Binding(get: { m.summeZeigen(u) }, set: { m.summeZeigenSetzen(u, $0) }))
                            }
                        }
                    }
                } header: {
                    Text("Summe zeigen")
                } footer: {
                    Text("Ausgeschaltet steht in der Kontenliste keine Summe an der Gruppe oder Obergruppe.")
                }
            }
            if m.obergruppen.contains(where: { !m.gruppen(in: $0).isEmpty }) {
                Section {
                    ForEach(m.obergruppen.filter { !m.gruppen(in: $0).isEmpty }, id: \.uuid) { o in
                        Text(o.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(m.gruppen(in: o), id: \.uuid) { u in
                            schalterzeile(u, eingerueckt: true, Binding(get: { m.eingerechnet(u) }, set: { m.eingerechnetSetzen(u, $0) }))
                        }
                    }
                } header: {
                    Text("In Obergruppe einrechnen")
                } footer: {
                    Text("Ausgeschaltet wird die Gruppe in der Summe ihrer Obergruppe nicht mitgerechnet.")
                }
            }
            if m.obersteEbene.isEmpty { Text("Noch keine Gruppe").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }

    private func schalterzeile(_ g: UserGroup, eingerueckt: Bool, _ an: Binding<Bool>) -> some View {
        Toggle(isOn: an) {
            Text(g.name).fontWeight(m.istOber(g) ? .semibold : .regular).padding(.leading, eingerueckt ? 18 : 0)
        }
    }
}

/// Die ganze Ordnung der Gruppen als Liste: Reihenfolge, Obergruppen, Zuordnung, Umbenennen, Löschen.
struct GruppenEinstellungen: View {
    @Environment(Modell.self) private var m
    @State private var neu = false
    @State private var neuOber = false
    @State private var name = ""
    @State private var loeschen: UserGroup?
    @State private var umbenennen: UserGroup?

    var body: some View {
        List {
            Section {
                ForEach(m.obersteEbene, id: \.uuid) { g in zeile(g) }
                    .onMove { von, nach in verschieben(m.obersteEbene, von, nach) }
                if m.obersteEbene.isEmpty { Text("Noch keine Gruppe").foregroundStyle(.secondary) }
            } header: {
                Text(m.obergruppen.isEmpty ? "Gruppen" : "Reihenfolge in der Kontenliste")
            } footer: {
                #if os(macOS)
                Text("Zeilen ziehen, um die Reihenfolge zu ändern. Doppelklick auf einen Namen benennt um.")
                #else
                Text("Zeilen am Griff ziehen, um die Reihenfolge zu ändern. Antippen eines Namens benennt um.")
                #endif
            }
            if !m.obergruppen.isEmpty {
                Section("Gruppen innerhalb der Obergruppen") {
                    ForEach(m.obergruppen, id: \.uuid) { o in
                        let reihe = m.gruppen(in: o)
                        Text(o.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(reihe, id: \.uuid) { g in zeile(g) }
                            .onMove { von, nach in verschieben(reihe, von, nach) }
                        if reihe.isEmpty { Text("Noch keine Gruppe").foregroundStyle(.tertiary) }
                    }
                }
            }
            let mitKonten = m.gruppen.filter { !m.istOber($0) && !$0.accounts.isEmpty }
            if !mitKonten.isEmpty {
                Section("Konten innerhalb der Gruppen") {}
                ForEach(mitKonten, id: \.uuid) { g in
                    Section(g.isUngrouped ? "Ohne Gruppe" : g.name) {
                        ForEach(g.accounts, id: \.id) { k in
                            HStack(spacing: 10) {
                                #if os(macOS)
                                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("Ziehen, um die Reihenfolge zu ändern")
                                #endif
                                LogoKreis(art: .konto(k), text: k.bankName.isEmpty ? k.name : k.bankName,
                                          farbe: Color(hex: k.colorHex) ?? .accentColor, groesse: 24)
                                Text(k.name).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(k.bankName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .onMove { von, nach in m.kontoReihe(g, von: von, nach: nach) }
                    }
                }
            }
            Section {
                Button("Neue Gruppe …") { name = ""; neu = true }
                Button("Neue Obergruppe …") { neuOber = true }
            }
        }
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        #endif
        .alert("Neue Gruppe", isPresented: $neu) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) {}
            Button("Anlegen") { m.gruppeAnlegen(name) }
        }
        .oberAnlegen($neuOber)
        .alert(umbenennen.map { m.istOber($0) ? "Obergruppe umbenennen" : "Gruppe umbenennen" } ?? "",
               isPresented: Binding(get: { umbenennen != nil }, set: { if !$0 { umbenennen = nil } })) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) {}
            Button("Umbenennen") { if let g = umbenennen { m.gruppeUmbenennen(g, name) } }
        }
        .alert(loeschen.map { (m.istOber($0) ? "Obergruppe" : "Gruppe") + " „\($0.name)“ löschen?" } ?? "",
               isPresented: Binding(get: { loeschen != nil }, set: { if !$0 { loeschen = nil } })) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) { if let g = loeschen { m.gruppeLoeschen(g) } }
        } message: {
            if let g = loeschen {
                Text(m.istOber(g) ? "Ihre Gruppen bleiben erhalten."
                     : "Ihre Konten bleiben erhalten und stehen danach unter „Ohne Gruppe“.")
            }
        }
    }

    private func zeile(_ g: UserGroup) -> some View {
        HStack(spacing: 10) {
            #if os(macOS)
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("Ziehen, um die Reihenfolge zu ändern")
            #endif
            Text(g.name).fontWeight(m.istOber(g) ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                #if os(macOS)
                .onTapGesture(count: 2) { name = g.name; umbenennen = g }
                #else
                .onTapGesture { name = g.name; umbenennen = g }
                #endif
            if m.istOber(g) {
                Text("Obergruppe").foregroundStyle(.secondary)
            } else if !m.obergruppen.isEmpty {
                Picker("Obergruppe", selection: Binding(
                    get: { m.obergruppe(von: g)?.uuid ?? "" },
                    set: { uuid in m.gruppeZuordnen(g, m.obergruppen.first { $0.uuid == uuid }) })) {
                    Text("Keine").tag("")
                    ForEach(m.obergruppen, id: \.uuid) { Text($0.name).tag($0.uuid) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            Button(role: .destructive) { loeschen = g } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Löschen")
                .accessibilityLabel("\(g.name) löschen")
        }
    }

    private func verschieben(_ reihe: [UserGroup], _ von: IndexSet, _ nach: Int) {
        var uuids = reihe.map(\.uuid)
        uuids.move(fromOffsets: von, toOffset: nach)
        m.gruppenReihe(uuids)
    }
}

struct Einstellungen: View {
    #if os(macOS)
    @Environment(Modell.self) private var m
    var body: some View {
        TabView {
            KontenEinstellungen()
                .tabItem { Label("Konten", systemImage: "building.columns") }
            GruppenEinstellungen()
                .tabItem { Label("Gruppierung", systemImage: "square.stack") }
            SummenEinstellungen()
                .tabItem { Label("Summen", systemImage: "sum") }
            DarstellungEinstellungen()
                .tabItem { Label("Darstellung", systemImage: "paintpalette") }
            AbrufEinstellungen()
                .tabItem { Label("Abruf", systemImage: "arrow.clockwise") }
            SicherheitEinstellungen()
                .tabItem { Label("Sicherheit", systemImage: "lock") }
            KIEinstellungen()
                .tabItem { Label("KI-Zugriff", systemImage: "sparkles") }
            UeberEinstellungen()
                .tabItem { Label("Über", systemImage: "info.circle") }
        }
        .frame(width: 920, height: 720)
        .onDisappear { m.einstellungenGeschlossen() }
        // Aus diesem Fenster ausgelöst, erscheinen Abruf und Hinweise hier und holen das Hauptfenster nicht nach vorn.
        .sheet(isPresented: Binding(get: { m.abruf != nil && m.abrufInEinstellungen }, set: { _ in })) { AbrufBlatt() }
        .alert("Hinweis", isPresented: Binding(get: { m.fehler != nil && m.fehlerInEinstellungen }, set: { if !$0 { m.fehler = nil } })) {
            Button("OK") { m.fehler = nil }
        } message: {
            Text(m.fehler ?? "")
        }
    }
    #else
    @Environment(Modell.self) private var m
    var schliessen: () -> Void = {}
    var body: some View {
        NavigationStack {
            List {
                NavigationLink { KontenEinstellungen().navigationTitle("Konten") } label: {
                    Label("Konten", systemImage: "building.columns")
                }
                NavigationLink { GruppenEinstellungen().navigationTitle("Gruppierung") } label: {
                    Label("Gruppierung", systemImage: "square.stack")
                }
                NavigationLink { SummenEinstellungen().navigationTitle("Summen") } label: {
                    Label("Summen", systemImage: "sum")
                }
                NavigationLink { DarstellungEinstellungen().navigationTitle("Darstellung") } label: {
                    Label("Darstellung", systemImage: "paintpalette")
                }
                NavigationLink { AbrufEinstellungen().navigationTitle("Abruf") } label: {
                    Label("Abruf", systemImage: "arrow.clockwise")
                }
                NavigationLink { SicherheitEinstellungen().navigationTitle("Sicherheit") } label: {
                    Label("Sicherheit", systemImage: "lock")
                }
                NavigationLink { UeberEinstellungen().navigationTitle("Über") } label: {
                    Label("Über", systemImage: "info.circle")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { schliessen() } } }
        }
        // Abruf und Hinweise hängen sonst an der Übersicht und kämen über diesem Blatt nicht durch.
        .sheet(isPresented: Binding(get: { m.abruf != nil }, set: { _ in })) {
            AbrufBlatt()
        }
        .alert("Hinweis", isPresented: Binding(get: { m.fehler != nil }, set: { if !$0 { m.fehler = nil } })) {
            Button("OK") { m.fehler = nil }
        } message: {
            Text(m.fehler ?? "")
        }
    }
    #endif
}

/// Blatt „App-Symbol suchen“: Treffer aus dem App Store, ein Klick übernimmt das Symbol.
struct AppSymbolSuche: View {
    @Environment(Logos.self) private var logos
    let konto: Account
    var schliessen: () -> Void
    @State private var begriff = ""
    @State private var treffer: [Logos.AppSymbol] = []
    @State private var sucht = false
    @State private var gesucht = false

    #if os(iOS)
    /// iPhone: Blatt mit Titel, Abbrechen oben, Suchfeld und Liste über die ganze Höhe.
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(treffer) { t in
                        Button {
                            Task { if await logos.appSymbolUebernehmen(t, konto: konto.id) { schliessen() } }
                        } label: { trefferZeile(t) }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("An Apple geht nur der Suchbegriff.")
                }
            }
            .overlay {
                if sucht { ProgressView() }
                else if gesucht && treffer.isEmpty { ContentUnavailableView("Nichts gefunden", systemImage: "magnifyingglass") }
            }
            .navigationTitle("App-Symbol suchen")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $begriff, placement: .navigationBarDrawer(displayMode: .always), prompt: "Suchbegriff")
            .onSubmit(of: .search) { suchen() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { schliessen() } }
            }
        }
        .onAppear {
            begriff = Logos.suchbegriff(konto)
            // Ohne Banknamen steht der Kontoname im Feld; gesucht wird erst auf Deinen Klick.
            if !konto.bankName.isEmpty { suchen() }
        }
    }
    #else
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("App-Symbol suchen").font(.title2.weight(.semibold))
            HStack {
                TextField("Suchbegriff", text: $begriff).onSubmit { suchen() }
                Button("Suchen") { suchen() }.disabled(begriff.isEmpty || sucht)
            }
            if sucht { ProgressView().controlSize(.small) }
            if gesucht && !sucht && treffer.isEmpty { Text("Nichts gefunden.").foregroundStyle(.secondary) }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(treffer) { t in
                        Button {
                            Task { if await logos.appSymbolUebernehmen(t, konto: konto.id) { schliessen() } }
                        } label: { trefferZeile(t).padding(6) }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 300)
            Text("An Apple geht nur der Suchbegriff.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .macBreite(460)
        .onAppear {
            begriff = Logos.suchbegriff(konto)
            // Ohne Banknamen steht der Kontoname im Feld; gesucht wird erst auf Deinen Klick.
            if !konto.bankName.isEmpty { suchen() }
        }
    }
    #endif

    private func trefferZeile(_ t: Logos.AppSymbol) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: t.bild) { $0.resizable() } placeholder: { Color.gray.opacity(0.2) }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(t.name).lineLimit(1)
                Text(t.anbieter).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private func suchen() {
        guard !begriff.isEmpty else { return }
        sucht = true
        Task {
            treffer = await logos.appSymbole(suche: begriff)
            sucht = false
            gesucht = true
        }
    }
}
