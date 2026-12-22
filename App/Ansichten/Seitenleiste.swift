import SwiftUI
import GiroCrabCore

struct Seitenleiste: View {
    @Environment(Modell.self) private var m
    @State private var neueGruppe = false
    @State private var neuerName = ""
    @State private var neueOber = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if m.ungelesenGesamt > 0 || m.alleUngelesenen { ungeleseneKarte }
                ForEach(m.gruppen, id: \.uuid) { g in
                    if m.istOber(g) {
                        OberKopf(gruppe: g)
                    } else {
                        if m.brauchtLinie(g) { Divider().padding(.top, 8) }
                        GruppenKarte(gruppe: g)
                    }
                }
                Menu {
                    Button("Neue Gruppe …") { neuerName = ""; neueGruppe = true }
                    Button("Neue Obergruppe …") { neueOber = true }
                } label: {
                    Label("Neue Gruppe", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            }
            .padding(12)
        }
        .alert("Neue Gruppe", isPresented: $neueGruppe) {
            TextField("Name", text: $neuerName)
            Button("Abbrechen", role: .cancel) {}
            Button("Anlegen") { m.gruppeAnlegen(neuerName) }
        }
        .oberAnlegen($neueOber)
    }

    /// Oben, wie bei Outbank: alle ungelesenen Umsätze über alle Konten.
    private var ungeleseneKarte: some View {
        Button { m.alleUngelesenen = true } label: {
            HStack(spacing: 8) {
                Text("Ungelesene Umsätze").font(.headline)
                Text("\(m.ungelesenGesamt)").font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.marke, in: Capsule())
                Spacer()
                Text(Format.betrag(m.ungelesenSumme))
                    .font(.title3.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(m.ungelesenSumme < 0 ? Color.minus : Color.plus)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .background(m.alleUngelesenen ? Color.auswahl : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        #endif
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

/// Fragt den Namen einer neuen Obergruppe ab. Heißt schon eine Gruppe so, bietet es an, sie hineinzulegen.
struct OberAnlegen: ViewModifier {
    @Environment(Modell.self) private var m
    @Binding var zeigen: Bool
    @State private var name = ""
    @State private var vorhanden: UserGroup?

    func body(content: Content) -> some View {
        content
            .alert("Neue Obergruppe", isPresented: $zeigen) {
                TextField("Name", text: $name)
                Button("Abbrechen", role: .cancel) { name = "" }
                Button("Anlegen") {
                    if let g = m.gleichnamig(name) {
                        if m.istOber(g) { m.fehler = "Es gibt schon eine Obergruppe „\(g.name)“." } else { vorhanden = g; return }
                    } else {
                        m.obergruppeAnlegen(name)
                    }
                    name = ""
                }
            } message: {
                Text("Zum Beispiel „Privat“ oder „Geschäftlich“. Gruppen ordnest Du über ihr Menü oder durch Ziehen zu.")
            }
            .alert("Es gibt schon eine Gruppe „\(vorhanden?.name ?? "")“", isPresented: Binding(get: { vorhanden != nil }, set: { if !$0 { vorhanden = nil; name = "" } })) {
                Button("Abbrechen", role: .cancel) {}
                Button("Hineinlegen") { if let g = vorhanden { m.obergruppeAnlegen(name, mit: g) } }
            } message: {
                Text("Soll sie in die neue Obergruppe gelegt werden?")
            }
    }
}

extension View {
    func oberAnlegen(_ zeigen: Binding<Bool>) -> some View { modifier(OberAnlegen(zeigen: zeigen)) }
}

/// Obergruppe: Linie und kleine Überschrift, rechts optional die Summe ihrer Gruppen.
struct OberKopf: View {
    @Environment(Modell.self) private var m
    let gruppe: UserGroup
    @State private var umbenennen = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 6) {
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(gruppe.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if m.summeZeigen(gruppe) {
                    let summe = m.oberSumme(gruppe)
                    let ohne = m.nichtEingerechnet(gruppe).map(\.name).joined(separator: ", ")
                    #if os(iOS)
                    if !ohne.isEmpty {
                        Text("ohne \(ohne)").font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    #endif
                    Text(Format.betrag(summe))
                        .font(.subheadline).monospacedDigit()
                        .foregroundStyle(summe < 0 ? Color.minus : .secondary)
                        .help(ohne.isEmpty ? "" : "ohne \(ohne)")
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 8)
        .contentShape(Rectangle())
        .draggable("gruppe:\(gruppe.uuid)")
        .dropDestination(for: String.self) { teile, _ in
            guard let t = teile.first, t.hasPrefix("gruppe:") else { return false }
            m.gruppeZiehen(String(t.dropFirst(7)), auf: gruppe)
            return true
        }
        .contextMenu {
            Button("Umbenennen …") { name = gruppe.name; umbenennen = true }
            Toggle("Summe zeigen", isOn: Binding(get: { m.summeZeigen(gruppe) }, set: { m.summeZeigenSetzen(gruppe, $0) }))
            Divider()
            Button("Nach oben") { m.gruppeSchieben(gruppe, um: -1) }.disabled(!m.kannSchieben(gruppe, um: -1))
            Button("Nach unten") { m.gruppeSchieben(gruppe, um: 1) }.disabled(!m.kannSchieben(gruppe, um: 1))
            Divider()
            Button("Obergruppe löschen", role: .destructive) { m.gruppeLoeschen(gruppe) }
        }
        .alert("Obergruppe umbenennen", isPresented: $umbenennen) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) {}
            Button("Umbenennen") { m.gruppeUmbenennen(gruppe, name) }
        }
    }
}

struct GruppenKarte: View {
    @Environment(Modell.self) private var m
    let gruppe: UserGroup
    @State private var umbenennen = false
    @State private var name = ""

    private var zu: Bool { m.zugeklappt.contains(gruppe.uuid) }
    private func gewaehlt(_ k: Account) -> Bool { m.auswahl == k.id && !m.alleUngelesenen }
    private var titel: String { gruppe.isUngrouped ? "Ohne Gruppe" : gruppe.name }
    @State private var farbwahl = false
    @AppStorage("gruppe.nurKopf") private var nurKopf = false
    private static let toenung = 0.20
    /// Die gewählte Farbe tönt die ganze Karte; ohne Farbe bleibt sie neutral.
    private var farbe: Color? { Color(hex: gruppe.colorHex) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button {
                    if zu { m.zugeklappt.remove(gruppe.uuid) } else { m.zugeklappt.insert(gruppe.uuid) }
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(zu ? 0 : 90))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                }
                .buttonStyle(.plain)
                // Eigene Reihe, mittig: An der Grundlinie der Überschrift ausgerichtet hing die kleine Marke zu tief.
                HStack(alignment: .center, spacing: 6) {
                    Text(titel).font(.headline)
                    let offen = gruppe.accounts.reduce(0) { $0 + (m.ungelesen[$1.id] ?? 0) }
                    if offen > 0 {
                        Zaehlmarke(zahl: offen)
                            .help(offen == 1 ? "1 ungelesener Umsatz in dieser Gruppe" : "\(offen) ungelesene Umsätze in dieser Gruppe")
                    }
                }
                Spacer()
                if gruppe.isUngrouped || m.summeZeigen(gruppe) {
                    Text(Format.betrag(gruppe.balanceCents))
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(gruppe.balanceCents < 0 ? Color.minus : .primary)
                }
                if !gruppe.isUngrouped { menue }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                if nurKopf, let farbe {
                    UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: zu ? 16 : 0,
                                           bottomTrailingRadius: zu ? 16 : 0, topTrailingRadius: 16, style: .continuous)
                        .fill(farbe.opacity(Self.toenung))
                }
            }
            .contentShape(Rectangle())
            .draggable(gruppe.isUngrouped ? "" : "gruppe:\(gruppe.uuid)")
            .dropDestination(for: String.self) { teile, _ in
                guard let t = teile.first else { return false }
                if t.hasPrefix("gruppe:"), !gruppe.isUngrouped {
                    m.gruppeZiehen(String(t.dropFirst(7)), auf: gruppe)
                    return true
                }
                if t.hasPrefix("konto:"), let id = Int64(t.dropFirst(6)) {
                    m.kontoVerschieben(id, nach: gruppe.isUngrouped ? nil : gruppe)
                    return true
                }
                return false
            }

            if !zu {
                Divider()
                VStack(spacing: 0) {
                    ForEach(Array(gruppe.accounts.enumerated()), id: \.element.id) { i, k in
                        // Feine Linie zwischen den Konten, ab dem Text (hinter dem Logo) bis zum Kartenrand.
                        // Neben dem gewählten Konto fällt sie weg, wie in Mail: Sie stieße an die graue Fläche.
                        if i > 0 {
                            // Eigene Linie statt Divider: Der ist auf der Glaskarte kaum zu sehen.
                            Rectangle().fill(Color.primary.opacity(0.16)).frame(height: Plattform.kontoLinie)
                                .padding(.leading, 16 + Plattform.kontoLogo + 10)
                                .opacity(gewaehlt(k) || gewaehlt(gruppe.accounts[i - 1]) ? 0 : 1)
                        }
                        KontoZeile(konto: k)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .glassEffect(nurKopf ? .regular : (farbe.map { .regular.tint($0.opacity(Self.toenung)) } ?? .regular), in: .rect(cornerRadius: 16))
        .sheet(isPresented: $farbwahl) {
            FarbBlatt(titel: titel, start: farbe) { m.gruppeFaerben(gruppe, $0) }
        }
        .alert("Gruppe umbenennen", isPresented: $umbenennen) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) {}
            Button("Umbenennen") { m.gruppeUmbenennen(gruppe, name) }
        }
    }

    private var menue: some View {
        Menu {
            Button("Umsätze exportieren …") { m.umsaetzeExportieren(konten: gruppe.accounts.map(\.id), name: titel) }
                .disabled(gruppe.accounts.isEmpty)
            Divider()
            Button("Umbenennen …") { name = gruppe.name; umbenennen = true }
            Button("Farbe …") { farbwahl = true }
            Toggle("Summe zeigen", isOn: Binding(get: { m.summeZeigen(gruppe) }, set: { m.summeZeigenSetzen(gruppe, $0) }))
            if !m.obergruppen.isEmpty {
                Menu("In Obergruppe") {
                    ForEach(m.obergruppen, id: \.uuid) { o in
                        Button(o.name) { m.gruppeZuordnen(gruppe, o) }.disabled(gruppe.parentUuid == o.uuid)
                    }
                    Divider()
                    Button("Keine") { m.gruppeZuordnen(gruppe, nil) }.disabled(m.obergruppe(von: gruppe) == nil)
                }
            }
            Divider()
            Button("Nach oben") { m.gruppeSchieben(gruppe, um: -1) }.disabled(!m.kannSchieben(gruppe, um: -1))
            Button("Nach unten") { m.gruppeSchieben(gruppe, um: 1) }.disabled(!m.kannSchieben(gruppe, um: 1))
            Divider()
            Button("Gruppe löschen", role: .destructive) { m.gruppeLoeschen(gruppe) }
        } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

enum Farben {
    struct Farbe { let name: String; let hex: String }
    static let alle = [
        Farbe(name: "Blau", hex: "#2F6FDE"), Farbe(name: "Grün", hex: "#2E9E5B"),
        Farbe(name: "Blaugrün", hex: "#0B6E6E"), Farbe(name: "Orange", hex: "#E08A1E"),
        Farbe(name: "Rot", hex: "#D64545"), Farbe(name: "Violett", hex: "#7D55C7"),
        Farbe(name: "Grau", hex: "#7A7F87"),
    ]
}

struct KontoZeile: View {
    @Environment(Modell.self) private var m
    @Environment(Logos.self) private var logos
    let konto: Account
    @State private var neueGruppe = false
    @State private var neuerName = ""
    @State private var umbenennen = false
    @State private var logoAendern = false
    @State private var loeschenFragen = false
    @State private var eingabe = ""

    private var gewaehlt: Bool { m.auswahl == konto.id && !m.alleUngelesenen }

    var body: some View {
        HStack(spacing: 10) {
            LogoKreis(art: .konto(konto),
                      text: konto.bankName.isEmpty ? konto.name : konto.bankName,
                      farbe: Color(hex: konto.colorHex) ?? .accentColor, groesse: Plattform.kontoLogo)
                .overlay(alignment: .topTrailing) {
                    if let n = m.ungelesen[konto.id] {
                        Zaehlmarke(zahl: n).offset(x: 7, y: -5)
                            .help(n == 1 ? "1 ungelesener Umsatz" : "\(n) ungelesene Umsätze")
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(konto.name).lineLimit(1)
                Text(Format.kontoKennung(konto.bankName, konto.iban, konto.accountNumber))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Format.betrag(konto.balanceCents, konto.currency))
                    .monospacedDigit()
                    .foregroundStyle(konto.balanceCents < 0 ? Color.minus : .primary)
                if let d = m.letzterAbruf(konto) {
                    Text(Format.abrufstand(d)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, Plattform.kontoZeileRand)
        #if os(macOS)
        // Gleicher Abstand zum Kartenrand rundum, Ecken passend zur Karte (16 − 6).
        .background(gewaehlt ? Color.auswahl : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        #endif
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            m.alleUngelesenen = false
            m.auswahl = konto.id
            m.kontoOffen = true
        }
        .draggable("konto:\(konto.id)")
        .dropDestination(for: String.self) { teile, _ in
            guard let t = teile.first, t.hasPrefix("konto:"), let id = Int64(t.dropFirst(6)) else { return false }
            m.kontoZiehen(id, auf: konto.id)
            return true
        }
        .contextMenu {
            if !konto.iban.isEmpty {
                Button("IBAN kopieren") { Plattform.kopieren(m.ibanRoh(konto)) }
                Button("Alle Daten kopieren") { Plattform.kopieren(m.kontodaten(konto)) }
                Divider()
            }
            Button("Umsätze exportieren …") { m.umsaetzeExportieren(konten: [konto.id], name: konto.name) }
            Divider()
            Button("Umbenennen …") { eingabe = konto.name; umbenennen = true }
            Button("Logo ändern …") {
                eingabe = UserDefaults.standard.string(forKey: Account.logoSchluessel(konto.id)) ?? ""
                logoAendern = true
            }
            Divider()
            Button("Nach oben") { m.kontoSchieben(konto.id, um: -1) }.disabled(!m.kannSchieben(konto.id, um: -1))
            Button("Nach unten") { m.kontoSchieben(konto.id, um: 1) }.disabled(!m.kannSchieben(konto.id, um: 1))
            Menu("In Gruppe verschieben") {
                ForEach(m.kontoGruppen, id: \.uuid) { g in
                    Button(g.name) { m.kontoVerschieben(konto.id, nach: g) }
                        .disabled(konto.userGroupUuid == g.uuid)
                }
                Divider()
                Button("Neue Gruppe …") { neuerName = ""; neueGruppe = true }
                Button("Ohne Gruppe") { m.kontoVerschieben(konto.id, nach: nil) }
                    .disabled(konto.userGroupUuid == nil)
            }
            // Konten ohne Online-Zugang gehören zu keinem Zugang: Sie werden hier gelöscht.
            if m.manuell.contains(konto.id) || m.kredite[konto.id] != nil {
                Divider()
                Button("Konto löschen …", role: .destructive) { loeschenFragen = true }
            }
        }
        .confirmationDialog("„\(konto.name)“ löschen?", isPresented: $loeschenFragen, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { m.kontoManuellLoeschen(konto.id) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Das Konto und seine von Hand eingetragenen Buchungen werden auf allen Deinen Geräten gelöscht.")
        }
        .alert("Neue Gruppe", isPresented: $neueGruppe) {
            TextField("Name", text: $neuerName)
            Button("Abbrechen", role: .cancel) {}
            Button("Anlegen") { m.gruppeAnlegen(neuerName, mitKonto: konto.id) }
        }
        .alert("Konto umbenennen", isPresented: $umbenennen) {
            TextField("Name", text: $eingabe)
            Button("Abbrechen", role: .cancel) {}
            Button("Umbenennen") { m.kontoUmbenennen(konto.id, eingabe) }
        }
        .alert("Logo ändern", isPresented: $logoAendern) {
            TextField("Website für das Logo", text: $eingabe)
            Button("Abbrechen", role: .cancel) {}
            Button("Übernehmen") { m.kontoLogoSetzen(konto.id, eingabe); logos.kontoGeaendert(konto.id) }
        } message: {
            Text("Zum Beispiel miles-and-more.com. Leer lassen für das Logo der Bank.")
        }
    }
}

/// Farbe einer Gruppe: feste Auswahl oder frei über die Farbwahl des Systems.
struct FarbBlatt: View {
    @Environment(\.dismiss) private var zu
    let titel: String
    let start: Color?
    let sichern: (String?) -> Void
    @State private var farbe: Color = .blue
    @State private var gewaehlt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Farbe für „\(titel)“").font(.title3.weight(.semibold))
            HStack(spacing: 12) {
                ForEach(Farben.alle, id: \.hex) { f in
                    let c = Color(hex: f.hex) ?? .gray
                    Button { farbe = c; gewaehlt = true } label: {
                        Circle().fill(c).frame(width: 30, height: 30)
                            .overlay {
                                if gewaehlt, farbe.hex == f.hex {
                                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(f.name)
                }
            }
            ColorPicker("Eigene Farbe", selection: Binding(get: { farbe }, set: { farbe = $0; gewaehlt = true }), supportsOpacity: false)
            HStack {
                Button("Keine Farbe") { sichern(nil); zu() }
                Spacer()
                Button("Abbrechen") { zu() }.keyboardShortcut(.cancelAction)
                Button("Sichern") { sichern(farbe.hex); zu() }.keyboardShortcut(.defaultAction).disabled(!gewaehlt)
            }
        }
        .padding(20)
        .macBreite(380)
        .presentationDetents([.height(260)])
        .onAppear { if let s = start { farbe = s } }
    }
}

extension Color {
    /// „#RRGGBB“ in sRGB.
    var hex: String {
        let r = resolve(in: EnvironmentValues())
        func b(_ w: Float) -> Int { Int((min(max(w, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(r.red), b(r.green), b(r.blue))
    }
}

/// Zahl der ungelesenen Umsätze als kleine blaue Marke, am Kontologo und hinter dem Gruppennamen.
struct Zaehlmarke: View {
    let zahl: Int
    var body: some View {
        // Einstellig ein Kreis, ab zwei Stellen wächst die Marke in die Breite. Ohne Rand: Mit weißem Rand
        // wurde sie zu groß und deckte zu viel vom Logo ab (18.12.2026).
        Text("\(zahl)").font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 4.5)
            .frame(minWidth: 17, minHeight: 17)
            .background(Color.marke, in: Capsule())
            .fixedSize()
    }
}

extension Color {
    /// Blau der Zählmarken, etwas dunkler als die Akzentfarbe (wie bei Outbank).
    static let marke = Color(red: 61 / 255, green: 105 / 255, blue: 200 / 255)
}
