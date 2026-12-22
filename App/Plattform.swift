import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
typealias PlattformBild = NSImage
#else
import UIKit
typealias PlattformBild = UIImage
#endif

extension Image {
    init(plattform bild: PlattformBild) {
        #if os(macOS)
        self.init(nsImage: bild)
        #else
        self.init(uiImage: bild)
        #endif
    }
}

/// Was auf Mac und iPhone verschieden heißt.
enum Plattform {
    /// Mac: Das Einstellungsfenster ist gerade das vordere Fenster.
    static var einstellungenVorn: Bool {
        #if os(macOS)
        NSApp.keyWindow?.identifier?.rawValue.contains("Settings") == true
        #else
        false
        #endif
    }

    /// Hinweis zur Form des Anmeldenamens, wo eine Bank eine besondere verlangt.
    static func anmeldeHinweis(blz: String?) -> String? {
        blz == "76030080" ? "Consorsbank: Kontonummer zehnstellig mit führenden Nullen, dahinter 001. Beispiel: 0001234567001." : nil
    }

    /// Warnung, wenn der Anmeldename nicht die Form hat, die die Bank erwartet. Die Consorsbank meldet einen
    /// falsch geformten Anmeldenamen als „PIN ungültig“ (18.12.2026: eine Null zu viel).
    static func anmeldeWarnung(blz: String?, name: String) -> String? {
        guard blz == "76030080", !name.isEmpty else { return nil }
        let n = name.trimmingCharacters(in: .whitespaces)
        guard n.allSatisfy(\.isNumber) else { return "Der Anmeldename darf bei der Consorsbank nur Ziffern enthalten." }
        if n.count != 13 { return "Der Anmeldename hat \(n.count) Stellen, die Consorsbank erwartet 13." }
        if !n.hasSuffix("001") { return "Der Anmeldename muss bei der Consorsbank auf 001 enden." }
        return nil
    }

    /// Wandelt beliebige Bilddaten in PNG; nil, wenn es kein Bild ist.
    static func png(_ daten: Data) -> Data? {
        #if os(macOS)
        guard let bild = NSImage(data: daten), let tiff = bild.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        #else
        return UIImage(data: daten)?.pngData()
        #endif
    }

    /// Mac: Sichern-Dialog für eine Textdatei. iPhone: Teilen-Blatt (Mail, Dateien, AirDrop).
    /// Gibt den Fehler zurück, wenn die Datei nicht geschrieben werden konnte; Abbrechen ist kein Fehler.
    @MainActor @discardableResult static func dateiWeitergeben(_ text: String, name: String) -> String? {
        #if os(macOS)
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        p.allowedContentTypes = [.commaSeparatedText]
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return nil }
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch {
            return "Die Datei ließ sich nicht speichern: \(error.localizedDescription)"
        }
        return nil
        #else
        let ordner = temporaer("Export")
        try? FileManager.default.removeItem(at: ordner)
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        let url = ordner.appendingPathComponent(name)
        do { try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection]) } catch {
            return "Die Datei ließ sich nicht anlegen: \(error.localizedDescription)"
        }
        let szene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard var oben = szene?.keyWindow?.rootViewController else { return "Die Datei ließ sich gerade nicht weitergeben. Bitte versuche es noch einmal." }
        while let v = oben.presentedViewController { oben = v }
        let blatt = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        blatt.popoverPresentationController?.sourceView = oben.view
        blatt.popoverPresentationController?.sourceRect = CGRect(x: oben.view.bounds.midX, y: oben.view.bounds.midY, width: 0, height: 0)
        oben.present(blatt, animated: true)
        return nil
        #endif
    }

    /// Mac: Ordner wählen (für den Ablageort der Auszüge).
    @MainActor static func ordnerWaehlen(start: URL?) -> URL? {
        #if os(macOS)
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.allowsMultipleSelection = false
        p.prompt = "Wählen"
        p.directoryURL = start
        return p.runModal() == .OK ? p.url : nil
        #else
        return nil
        #endif
    }

    /// Eigener Ordner für temporäre Dateien. Auf dem Mac teilen sich alle Programme den Ordner des Systems,
    /// deshalb liegt alles unter der Kennung dieser App.
    static func temporaer(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "GroupBanking", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    /// Löscht geöffnete Auszüge und Exporte aus dem eigenen Ordner für temporäre Dateien (beim Start).
    static func temporaereAufraeumen() {
        for n in ["Auszug", "Export"] { try? FileManager.default.removeItem(at: temporaer(n)) }
    }

    /// Zeigt ein PDF aus dem Tresor: Mac in Vorschau, iPhone im Teilen-Blatt.
    @MainActor static func pdfZeigen(_ daten: Data, name: String) {
        let ordner = temporaer("Auszug")
        try? FileManager.default.removeItem(at: ordner)
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        let url = ordner.appendingPathComponent(name)
        #if os(macOS)
        guard (try? daten.write(to: url, options: .atomic)) != nil else { return }
        NSWorkspace.shared.open(url)
        #else
        guard (try? daten.write(to: url, options: [.atomic, .completeFileProtection])) != nil else { return }
        let szene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard var oben = szene?.keyWindow?.rootViewController else { return }
        while let v = oben.presentedViewController { oben = v }
        let blatt = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        blatt.popoverPresentationController?.sourceView = oben.view
        blatt.popoverPresentationController?.sourceRect = CGRect(x: oben.view.bounds.midX, y: oben.view.bounds.midY, width: 0, height: 0)
        oben.present(blatt, animated: true)
        #endif
    }

    static func kopieren(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    static func bild(_ url: URL) -> PlattformBild? {
        guard let daten = try? Data(contentsOf: url) else { return nil }
        return PlattformBild(data: daten)
    }

    #if os(macOS)
    static let blattTitel = Font.headline
    static let blattText = Font.callout
    static let kontoLogo: CGFloat = 28
    static let kontoZeileRand: CGFloat = 8
    static let kontoLinie: CGFloat = 1
    #else
    static let blattTitel = Font.title2.weight(.semibold)
    static let blattText = Font.body
    /// So hoch wie Name und Unterzeile zusammen.
    static let kontoLogo: CGFloat = 35
    static let kontoZeileRand: CGFloat = 11
    static let kontoLinie: CGFloat = 0.67
    #endif

    static func oeffnen(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}

extension View {
    /// Feste Breite nur auf dem Mac (Blätter); auf dem iPhone füllt das Blatt den Schirm.
    /// Auf dem Mac bekommt beim Öffnen kein Eingabefeld den Cursor: sonst bietet macOS sofort
    /// Vorschläge an (Kontakte, Passwörter), und ohne Vorschlag bleibt ein leeres Glasfenster stehen.
    @ViewBuilder func macBreite(_ breite: CGFloat) -> some View {
        #if os(macOS)
        frame(width: breite).background(OhneStartfokus())
        #else
        self
        #endif
    }
}

#if os(macOS)
/// Nimmt beim Öffnen eines Blatts den Cursor auf sich, unsichtbar; Tab führt zum ersten Feld.
private struct OhneStartfokus: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Halter() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Halter: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window else { return }
            w.initialFirstResponder = self
            w.makeFirstResponder(self)
            // SwiftUI setzt den Cursor beim ersten Zeichnen auf das erste Feld: danach zurücknehmen
            DispatchQueue.main.async { [weak self, weak w] in
                guard let self, let w, w.firstResponder is NSTextView else { return }
                w.makeFirstResponder(self)
            }
        }
    }
}
#endif
