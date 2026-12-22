#if os(iOS)
import SwiftUI
import GiroCrabCore

/// iPhone: Gruppenkarten mit Summen; ein Tipp auf ein Konto schiebt seine Umsätze auf.
struct Startansicht: View {
    @Environment(Modell.self) private var m
    @Environment(Logos.self) private var logos
    @State private var einstellungen = false

    var body: some View {
        @Bindable var m = m
        NavigationStack {
            Group {
                if m.alleKonten.isEmpty {
                    ContentUnavailableView {
                        Label("Noch kein Konto", systemImage: "building.columns")
                    } description: {
                        Text("Lege in den Einstellungen unter „Konten“ einen Bankzugang an, dann erscheinen hier die Konten.")
                    } actions: {
                        Button("Einstellungen öffnen …") { einstellungen = true }
                    }
                } else if !m.suche.isEmpty {
                    suchergebnisse
                } else {
                    Seitenleiste()
                }
            }
            .navigationTitle("Konten")
            .navigationDestination(isPresented: $m.kontoOffen) {
                if let konto = m.ausgewaehltesKonto { Kontoansicht(konto: konto) }
            }
            .navigationDestination(isPresented: $m.alleUngelesenen) { UngeleseneAnsicht() }
            .searchable(text: $m.suche, prompt: "Suche in allen Konten …")
            .onChange(of: m.suche) { if !m.kontoOffen && !m.alleUngelesenen { m.sucheUeberall = true } }
            .refreshable { m.alleAbrufen() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { einstellungen = true } label: { Label("Einstellungen", systemImage: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { m.ueberweisungOffen = true } label: { Label("Überweisen", systemImage: "arrow.up.right") }
                        .disabled(m.alleKonten.isEmpty)
                }
            }
        }
        .sheet(isPresented: Binding(get: { m.ueberweisungOffen && !m.laeuftAbruf && !Kern.sperre.gesperrt }, set: { if !$0 { m.ueberweisungOffen = false } })) { UeberweisungBlatt(schliessen: { m.ueberweisungOffen = false }) }
        .sheet(isPresented: $einstellungen) { Einstellungen(schliessen: { einstellungen = false }) }
        // Über den Einstellungen zeigt deren Blatt Abruf und Hinweise selbst (Einstellungen in Logos.swift).
        .sheet(isPresented: Binding(get: { m.abruf != nil && !einstellungen }, set: { _ in })) {
            AbrufBlatt()
        }
        .task(id: m.alleKonten.map(\.id)) { await logos.appSymboleErgaenzen(m.alleKonten) }
        .alert("Hinweis", isPresented: Binding(get: { m.fehler != nil && !einstellungen }, set: { if !$0 { m.fehler = nil } })) {
            Button("OK") { m.fehler = nil }
        } message: {
            Text(m.fehler ?? "")
        }
    }

    /// Treffer der Suche über alle Konten; ein Tipp öffnet die Einzelheiten.
    private var suchergebnisse: some View {
        List {
            ForEach(m.buchungen, id: \.id) { BuchungsZeile(buchung: $0) }
        }
        .listStyle(.plain)
        // Tastatur weg beim Scrollen und beim Antippen eines Treffers, sonst bleibt sie auf der Seite mit den Einzelheiten stehen.
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: m.gewaehlteBuchung) {
            if m.gewaehlteBuchung != nil {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        .overlay {
            if m.buchungen.isEmpty {
                ContentUnavailableView("In keinem Konto gefunden", systemImage: "magnifyingglass")
            }
        }
        .navigationDestination(isPresented: Binding(get: { m.gewaehlteBuchung != nil && !m.kontoOffen && !m.alleUngelesenen },
                                                    set: { if !$0 { m.gewaehlteBuchung = nil } })) {
            if let b = m.buchungImDetail { BuchungsDetails(buchung: b) } else { Color.clear }
        }
    }
}
#endif
