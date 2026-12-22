import SwiftUI
import GiroCrabCore

#if os(macOS)
struct Hauptfenster: View {
    @Environment(Modell.self) private var m
    @Environment(Logos.self) private var logos
    /// Kennung dieses Fensters: Eine Überweisung erscheint nur im ältesten offenen Hauptfenster.
    @State private var fensterID = UUID()

    var body: some View {
        @Bindable var m = m
        NavigationSplitView {
            Seitenleiste()
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 440)
        } detail: {
            if m.alleUngelesenen {
                UngeleseneAnsicht()
            } else if let konto = m.ausgewaehltesKonto {
                Kontoansicht(konto: konto)
            } else {
                ContentUnavailableView {
                    Label("Noch kein Konto", systemImage: "building.columns")
                } description: {
                    Text("Lege in den Einstellungen unter „Konten“ einen Bankzugang an, dann erscheinen hier die Umsätze.")
                } actions: {
                    SettingsLink { Text("Einstellungen öffnen …") }
                }
            }
        }
        .searchable(text: $m.suche, placement: .toolbar, prompt: "Suche nach Umsätzen …")
        .searchScopes($m.sucheUeberall, activation: .onSearchPresentation) {
            if m.alleKonten.count > 1 {
                Text("Dieses Konto").tag(false)
                Text("Alle Konten").tag(true)
            }
        }
        .toolbar {
            // Knöpfe des Systems. Benachbarte Knöpfe legt die Leiste auf dem Mac in eine gemeinsame Glasfläche, ein
            // fester Abstand (ToolbarSpacer) trennt sie nicht. Ein leerer Eintrag ohne Glas dazwischen teilt die Fläche.
            ToolbarItem(placement: .primaryAction) {
                Button { m.ueberweisungOffen = true } label: { Label("Überweisen", systemImage: "arrow.up.right") }
                    .labelStyle(.titleAndIcon)
                    .disabled(m.alleKonten.isEmpty)
                    .help("Überweisung")
            }
            // Schmaler geht es nicht: Die Leiste gibt dem Trenner immer 36 Punkte, und ganz leer wirft sie ihn weg.
            ToolbarItem(placement: .primaryAction) {
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    if let konto = m.alleKonten.first(where: { $0.id == m.auswahl }) { m.kontoAbrufen(konto) }
                } label: { Label("Konto abrufen", systemImage: "arrow.clockwise") }
                    .labelStyle(.titleAndIcon)
                    .disabled(m.abruf != nil || m.alleUngelesenen || m.auswahl == nil)
                    .help("Nur das gewählte Konto abrufen, auch wenn sein Abstand noch nicht um ist")
                Button { m.alleAbrufen() } label: { Label("Alle abrufen", systemImage: "arrow.triangle.2.circlepath") }
                    .labelStyle(.titleAndIcon)
                    .disabled(m.abruf != nil)
                    .help("Alle Konten abrufen, die nach ihrem Abstand fällig sind (⌘R)")
            }
        }
        .sheet(isPresented: Binding(get: { m.abruf != nil && !m.abrufInEinstellungen }, set: { _ in })) { AbrufBlatt() }
        .onAppear { if !m.hauptfenster.contains(fensterID) { m.hauptfenster.append(fensterID) } }
        .onDisappear { m.hauptfenster.removeAll { $0 == fensterID } }
        .sheet(isPresented: Binding(get: { m.ueberweisungOffen && !m.laeuftAbruf && !Kern.sperre.gesperrt && m.hauptfenster.first == fensterID },
                                    set: { if !$0 { m.ueberweisungOffen = false } })) { UeberweisungBlatt(schliessen: { m.ueberweisungOffen = false }) }
        .dropDestination(for: URL.self) { urls, _ in
            guard !m.ueberweisungOffen, let url = urls.first(where: { ["pdf", "png", "jpg", "jpeg", "heic", "tif", "tiff"].contains($0.pathExtension.lowercased()) }) else { return false }
            m.ueberweisungAus(url)
            return true
        }
        .task(id: m.alleKonten.map(\.id)) { await logos.appSymboleErgaenzen(m.alleKonten) }
        .alert("Hinweis", isPresented: Binding(get: { m.fehler != nil && !m.fehlerInEinstellungen }, set: { if !$0 { m.fehler = nil } })) {
            Button("OK") { m.fehler = nil }
        } message: {
            Text(m.fehler ?? "")
        }
    }
}
#endif

/// Rundes Zeichen mit Kürzel, bis die echten Logos kommen.
struct Monogramm: View {
    let text: String
    var farbe: Color = .accentColor
    var groesse: CGFloat = 28
    /// Konten: Quadrat mit den abgerundeten Ecken eines App-Symbols; sonst Kreis.
    var eckig = false

    var body: some View {
        Group {
            if eckig {
                RoundedRectangle(cornerRadius: groesse * 0.225, style: .continuous).fill(farbe.gradient)
            } else {
                Circle().fill(farbe.gradient)
            }
        }
        .frame(width: groesse, height: groesse)
        .overlay(Text(Format.monogramm(text)).font(.system(size: groesse * 0.38, weight: .semibold)).foregroundStyle(.white))
    }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
