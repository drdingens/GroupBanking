import SwiftUI
import GiroCrabCore

/// Verlauf eines Abrufs: Logo der Bank, Stand, Rückfragen und am Ende das Ergebnis je Zugang.
struct AbrufBlatt: View {
    @Environment(Modell.self) private var m
    @State private var wert = ""
    @State private var hoehe: CGFloat = 220

    private var fertig: Bool { m.abruf?.fertig == true }
    /// iPhone: Solange das Anmeldefenster offen ist, weicht die Liste der Ergebnisse, sonst passt das Blatt nicht auf den Schirm.
    private var ergebnisseAus: Bool {
        #if os(iOS)
        m.abruf?.browser != nil
        #else
        false
        #endif
    }
    private var fragt: Bool { if let art = m.eingabeArt { art != .browser && art != .geraet } else { false } }

    var body: some View {
        VStack(spacing: 14) {
            kopf
            if let url = m.abruf?.browser {
                AnmeldeBrowser(url: url) { m.eingabeFertig($0.absoluteString) }
                    .id(url)
                    #if os(iOS)
                    // Füllt den Platz zwischen Kopf und „Abbrechen“; der Knopf bleibt so immer im Bild.
                    .frame(maxHeight: .infinity)
                    #else
                    .frame(minHeight: 520)
                    #endif
            } else if let f = m.abruf?.frage, !f.message.isEmpty, m.eingabeArt != .pin {
                Text(f.message).font(.callout).multilineTextAlignment(.center)
                if let bild = f.image, let ns = PlattformBild(data: bild) {
                    Image(plattform: ns).resizable().interpolation(.none).scaledToFit().frame(maxHeight: 180)
                }
            }
            if m.eingabeArt == .geraet {
                VStack(spacing: 8) {
                    ForEach(m.abruf?.geraete ?? [], id: \.self) { name in
                        Button { m.eingabeFertig(name) } label: { Text(name).frame(maxWidth: .infinity) }
                    }
                }
                Text("GroupBanking merkt sich die Wahl für diesen Zugang. Ändern kannst Du sie in den Einstellungen des Zugangs.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if fragt {
                SecureField(m.eingabeArt == .pin ? "PIN oder Passwort" : "TAN", text: $wert)
                    .textContentType(.password)
                    .onSubmit { senden() }
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .font(.title3)
                    #endif
            }
            if let zeilen = m.abruf?.ergebnisse, !zeilen.isEmpty, !ergebnisseAus {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(zeilen, id: \.self) { Text($0).font(Plattform.blattText).textSelection(.enabled) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            knoepfe
        }
        .padding(20)
        #if os(iOS)
        .padding(.top, 8)
        .controlSize(.large)
        .fixedSize(horizontal: false, vertical: m.abruf?.browser == nil)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hoehe = $0 }
        .presentationDetents(m.abruf?.browser != nil ? [.large] : [.height(hoehe)])
        .presentationDragIndicator(.hidden)
        #endif
        .macBreite(m.abruf?.browser != nil ? 860 : 440)
        .interactiveDismissDisabled()
        #if os(macOS)
        .background(FensterMerker { m.abrufFenster.add($0) })
        #endif
        .animation(.default, value: fertig)
    }

    /// Logo der Bank, solange abgerufen wird; am Ende Haken oder Warnzeichen.
    private var kopf: some View {
        VStack(spacing: 10) {
            Group {
                if fertig {
                    Image(systemName: m.abruf?.glatt == true || allesGut ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(m.abruf?.glatt == true || allesGut ? Color.plus : Color.vorgemerkt)
                } else if let k = m.abruf?.konto {
                    LogoKreis(art: .konto(k), text: k.bankName.isEmpty ? k.name : k.bankName,
                              farbe: Color(hex: k.colorHex) ?? .accentColor, groesse: 52)
                } else {
                    Image(systemName: "building.columns").font(.system(size: 40)).foregroundStyle(.secondary)
                }
            }
            .frame(height: 54)
            Text(m.abruf?.bank ?? "").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            if let meldung = m.abruf?.meldung, !meldung.isEmpty {
                HStack(spacing: 8) {
                    if m.eingabeArt == nil && !fertig { ProgressView().controlSize(.small) }
                    Text(meldung).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Fertig und kein Zugang meldet einen Fehler (auch wenn es Rückfragen gab).
    private var allesGut: Bool {
        guard let a = m.abruf, !a.abgebrochen else { return false }
        return a.ergebnisse.allSatisfy { !$0.contains("Fehler") && !$0.hasSuffix("abgebrochen") }
    }

    @ViewBuilder private var knoepfe: some View {
        #if os(iOS)
        VStack(spacing: 10) {
            if fragt {
                Button { senden() } label: { Text("Weiter").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).disabled(wert.isEmpty)
            }
            if fertig {
                Button { m.abrufSchliessen() } label: { Text("Fertig").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button { m.abrufAbbrechen() } label: { Text("Abbrechen").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(.top, 4)
        #else
        HStack {
            Spacer()
            if fertig {
                Button("Fertig") { m.abrufSchliessen() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Abbrechen") { m.abrufAbbrechen() }.keyboardShortcut(.cancelAction)
            }
            if fragt {
                Button("Weiter") { senden() }.keyboardShortcut(.defaultAction).disabled(wert.isEmpty)
            }
        }
        .padding(.top, 4)
        #endif
    }

    private func senden() {
        let w = wert
        wert = ""
        m.eingabeFertig(w)
    }
}

#if os(macOS)
/// Meldet das Fenster, in dem die Ansicht liegt.
struct FensterMerker: NSViewRepresentable {
    let merken: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { let v = Sicht(); v.merken = merken; return v }
    func updateNSView(_ v: NSView, context: Context) {}
    final class Sicht: NSView {
        var merken: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let window { merken?(window) } }
    }
}
#endif
