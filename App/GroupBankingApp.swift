import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Einstieg: Mit `--mcp` gestartet ist das Programm der Adapter für KI-Assistenten (ohne Fenster), sonst die App.
@main
enum Start {
    static func main() {
        #if os(macOS)
        if CommandLine.arguments.contains("--mcp") { KIAdapter.lauf() }
        #endif
        GroupBankingApp.main()
    }
}

struct GroupBankingApp: App {
    @State private var modell = Kern.modell
    @State private var logos = Kern.logos
    @State private var abgleich = Kern.abgleich
    @State private var sperre = Kern.sperre
    @Environment(\.scenePhase) private var phase

    init() {
        #if os(macOS)
        // macOS hält normale Eingabefelder für mögliche Passwortfelder und öffnet beim Klick ein
        // leeres Vorschlagsfenster (SPRoundedWindow). Das Raten ist aus; PIN-Felder sind als
        // Passwort gekennzeichnet und bekommen die Vorschläge des Passwort-Programms weiter.
        UserDefaults.standard.set(false, forKey: "NSAutoFillHeuristicsEnabled")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Wurzel()
                .environment(modell)
                .environment(logos)
                .environment(abgleich)
                .environment(sperre)
                .task { await sperre.entsperren() }
                .onOpenURL { Ueberweisungslink.oeffnen($0) }
                #if os(macOS)
                // Ein Link öffnet kein zweites Fenster, das vorhandene nimmt ihn an.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                #endif
                .onChange(of: sperre.gesperrt, initial: true) { _, gesperrt in
                    if !gesperrt { Kern.starten(); Ueberweisungslink.nachEntsperren() }
                    #if os(macOS)
                    Kern.ki.abgleichen()
                    #endif
                }
                .onChange(of: phase) { _, neu in
                    Sperre.spur("scenePhase \(neu)"); sperre.phase(neu)
                    if neu == .active, !sperre.gesperrt { abgleich.anstossen(sofort: true) }
                    if neu == .background { Hintergrund.planen() }
                }
        }
        #if os(macOS)
        #if DEMO
        .defaultSize(CGSize(width: 1440, height: 900))
        #else
        .defaultSize(NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 820))
        #endif
        .defaultPosition(.topLeading)
        #endif
        #if os(iOS)
        .backgroundTask(.appRefresh(Hintergrund.kennung)) {
            await Hintergrund.planen()
            await Hintergrund.lauf()
        }
        #endif
        .commands {
            #if os(macOS)
            CommandGroup(replacing: .appInfo) {
                Button("Über GroupBanking") { UeberFenster.zeigen() }
            }
            #endif
            CommandGroup(after: .newItem) {
                Button("Alle abrufen") { modell.alleAbrufen() }
                    .keyboardShortcut("r")
                    .disabled(sperre.gesperrt)
                Divider()
                Button("Umsätze exportieren …") { modell.listeExportieren() }
                    .keyboardShortcut("e")
                    .disabled(sperre.gesperrt || modell.auswahl == nil)
            }
        }
        #if os(macOS)
        Settings {
            Group {
                if sperre.gesperrt { Sperrschirm().frame(width: 920, height: 720) } else { Einstellungen() }
            }
            .environment(modell)
            .environment(logos)
            .environment(abgleich)
            .environment(sperre)
        }
        #endif
    }
}

/// Mac: Fenster mit Seitenleiste. iPhone: Kontenliste, aus der die Konten aufgeschoben werden.
private struct Wurzel: View {
    @Environment(Sperre.self) private var sperre

    var body: some View {
        ZStack {
            Group {
            #if os(macOS)
            Hauptfenster().frame(minWidth: 940, minHeight: 580)
                .onAppear { DispatchQueue.main.async { fensterEinrichten() } }
                .onChange(of: sperre.gesperrt) { _, zu in DispatchQueue.main.async { zu ? fensterKlein() : fensterGross() } }
            #else
            Startansicht()
            #endif
            }
            // Gesperrt nimmt der Inhalt darunter keine Eingabe und keinen Fokus an (sonst scheint sein Fokusrahmen durch).
            .disabled(sperre.gesperrt)
            .accessibilityHidden(sperre.gesperrt)
            if sperre.gesperrt { Sperrschirm() }
        }
    }

    #if os(macOS)
    /// Größe des Fensters, solange der Startschirm zu sehen ist (18.12.2026): klein und mittig,
    /// nach dem Entsperren wieder so groß wie zuvor.
    private static let klein = CGSize(width: 940, height: 580)
    private static let merker = "fenster.gross"
    private var fenster: NSWindow? { NSApp.windows.first { $0.isVisible && $0.canBecomeMain } }

    /// Beim Start: Erster Start mit dieser Fassung heißt Fenster so groß wie der Schirm (kein Vollbild),
    /// danach gilt die Größe, die der Mac sich merkt. Gesperrt kommt stattdessen das kleine Fenster.
    private func fensterEinrichten() {
        guard let f = fenster, let schirm = f.screen ?? NSScreen.main else { return }
        #if DEMO
        // Feste Größe für Bilder, mittig.
        let v = schirm.visibleFrame
        f.setFrame(CGRect(x: v.midX - 720, y: v.midY - 450, width: 1440, height: 900), display: true)
        return
        #endif
        if !UserDefaults.standard.bool(forKey: "fenster.schirmgross") {
            UserDefaults.standard.set(true, forKey: "fenster.schirmgross")
            if sperre.gesperrt { UserDefaults.standard.set(NSStringFromRect(schirm.visibleFrame), forKey: Self.merker) }
            else { f.setFrame(schirm.visibleFrame, display: true) }
        }
        if sperre.gesperrt { fensterKlein() }
    }

    private func fensterKlein() {
        guard let f = fenster, let schirm = f.screen ?? NSScreen.main else { return }
        // Wurde die App gesperrt beendet, hat der Mac sich das kleine Fenster gemerkt: dann gilt der Merker.
        if f.frame.size != Self.klein { UserDefaults.standard.set(NSStringFromRect(f.frame), forKey: Self.merker) }
        let v = schirm.visibleFrame
        f.setFrame(CGRect(x: v.midX - Self.klein.width / 2, y: v.midY - Self.klein.height / 2,
                          width: Self.klein.width, height: Self.klein.height), display: true, animate: false)
    }

    private func fensterGross() {
        guard let f = fenster, let text = UserDefaults.standard.string(forKey: Self.merker) else { return }
        let r = NSRectFromString(text)
        guard r.width >= Self.klein.width, r.height >= Self.klein.height else { return }
        f.setFrame(r, display: true, animate: true)
    }
    #endif
}

