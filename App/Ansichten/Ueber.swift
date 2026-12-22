import SwiftUI

/// Einstellungen › Über: Fassung, Dank an GiroCrab, Lizenz (GPL-3.0) und die Lizenzen der Bibliotheken.
/// Die Lizenztexte kommen beim Bauen aus vendor/GiroCrab (project.yml), damit sie zum Kern passen.
struct UeberEinstellungen: View {
    static let quellcode = URL(string: "https://github.com/drdingens/GroupBanking")!
    static let girocrab = URL(string: "https://github.com/GiroCrab/GiroCrab")!

    @State private var text: Lizenztext?

    private var fassung: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Sperrschirm.symbol?.resizable().frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GroupBanking").font(.title2.weight(.semibold))
                        Text("Fassung \(fassung)").foregroundStyle(.secondary)
                    }
                }
            }
            Section("Dank an GiroCrab") {
                Text("GroupBanking baut auf GiroCrab auf. Ohne die Arbeit von Dr. Prinz und allen Mitwirkenden gäbe es diese App nicht. Vielen Dank!")
                Link("GiroCrab auf GitHub", destination: Self.girocrab)
            }
            Section {
                Text("GroupBanking ist freie Software unter der GPL-3.0, der Quellcode ist öffentlich. Du darfst die App nutzen, weitergeben und ändern. Sie kommt ohne Gewährleistung, soweit das Gesetz es zulässt.")
                Link("Quellcode von GroupBanking", destination: Self.quellcode)
                Button("Lizenztext (GPL-3.0)") { text = Lizenztext(titel: "GPL-3.0", datei: "LICENSE", endung: nil) }
                Button("Lizenzen der Bibliotheken") {
                    text = Lizenztext(titel: "Bibliotheken", datei: "THIRD_PARTY_NOTICES", endung: "md")
                }
            } header: {
                Text("Lizenz")
            } footer: {
                Text("© 2026 Dr. Rolf Wagels (bodhránlabs) und die Mitwirkenden von GiroCrab. Genannte Marken gehören ihren Inhabern.")
            }
        }
        .formStyle(.grouped)
        .sheet(item: $text) { LizenzBlatt(inhalt: $0) }
    }
}

struct Lizenztext: Identifiable {
    let titel: String
    let datei: String
    let endung: String?
    var id: String { datei }

    /// Zeilenweise, damit die Liste auch bei langen Texten sofort da ist.
    var zeilen: [String] {
        guard let url = Bundle.main.url(forResource: datei, withExtension: endung),
              let t = try? String(contentsOf: url, encoding: .utf8) else { return ["Der Text fehlt in dieser Fassung."] }
        return t.components(separatedBy: "\n")
    }
}

private struct LizenzBlatt: View {
    let inhalt: Lizenztext
    @Environment(\.dismiss) private var schliessen
    @State private var zeilen: [String] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(zeilen.indices, id: \.self) { i in
                        Text(verbatim: zeilen[i].isEmpty ? " " : zeilen[i])
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .textSelection(.enabled)
                .padding()
            }
            .navigationTitle(inhalt.titel)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { schliessen() } } }
        }
        #if os(macOS)
        .frame(width: 720, height: 560)
        #endif
        .onAppear { zeilen = inhalt.zeilen }
    }
}
