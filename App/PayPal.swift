import SwiftUI
import WebKit
import UniformTypeIdentifiers
import GiroCrabCore

/// Die Anmeldeseite der Bank in der App. Nichts wird gespeichert (keine bleibenden Website-Daten) und nichts
/// aus den Seiten gelesen: Das Fenster wartet nur auf den Sprung zur Rückleitungsadresse und gibt sie weiter.
@MainActor
final class BrowserLenker: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let rueckleitung = "https://localhost/girocrab/callback"
    let web: WKWebView
    private let rueck: String
    private let fertig: (URL) -> Void
    private var erledigt = false
    private var fenster: [WKWebView] = []
    private let start: URL
    private var neuVersuche = 0
    /// Die Adresse, mit der der Dienst die Bank um Zustimmung bittet (trägt `redirect_uri`). Sie lässt sich
    /// wiederholen; die Startadresse von Enable Banking nicht, ein zweiter Aufruf endet dort mit einem Fehler.
    private var zustimmung: URL?

    init(url: URL, rueck: String, fertig: @escaping (URL) -> Void) {
        start = url
        let k = WKWebViewConfiguration()
        k.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: k)
        self.rueck = rueck
        self.fertig = fertig
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.load(URLRequest(url: url))
    }

    /// Dieselbe Adresse wie die Rückleitung (Host und Pfad) mit der Antwort der Bank (`code` oder `error`).
    private func passt(_ url: URL) -> Bool {
        guard let r = URL(string: rueck.trimmingCharacters(in: .whitespaces)),
              let host = url.host?.lowercased(), host == r.host?.lowercased(),
              url.scheme?.lowercased() == r.scheme?.lowercased(), url.port == r.port else { return false }
        let soll = r.path.isEmpty ? "/" : r.path
        let ist = url.path.isEmpty ? "/" : url.path
        guard ist == soll || ist == soll + "/" else { return false }
        let teile = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return teile.contains { $0.name == "code" || $0.name == "error" }
    }

    /// Ruft die Anmeldeadresse noch einmal auf, im selben Fenster. Wer dort schon angemeldet ist,
    /// kommt direkt zur Zustimmung.
    func neuAufrufen() {
        guard !erledigt else { return }
        for f in fenster { f.removeFromSuperview() }
        fenster = []
        Self.spur("neu aufrufen " + (zustimmung == nil ? "Start" : "Zustimmung"))
        web.load(URLRequest(url: zustimmung ?? start))
    }

    /// PayPal verliert nach einer abgelehnten ersten Anmeldung (im Fenster ohne Cookies nach dem Einmalcode
    /// beobachtet, 18.12.2026) den Rückweg und landet auf der eigenen Startseite. Dann von selbst noch einmal.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let u = webView.url else { return }
        Self.spur("fertig " + Self.kurz(u))
        guard !erledigt, neuVersuche < 2, let host = u.host?.lowercased(),
              host == "paypal.com" || host.hasSuffix(".paypal.com"),
              // Startseite eines Privatkontos oder Händlerübersicht eines Geschäftskontos (`/mep/dashboard`).
              ["/myaccount", "/mep", "/businessmanage", "/businesshub"].contains(where: { u.path.hasPrefix($0) }) else { return }
        neuVersuche += 1
        neuAufrufen()
    }

    /// Host, Pfad und die Namen der Parameter, nie deren Werte.
    private static func kurz(_ u: URL) -> String {
        let namen = (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map(\.name)
        return (u.host ?? "?") + u.path + (namen.isEmpty ? "" : " ?" + namen.joined(separator: ","))
    }

    /// Nur im Entwicklungsbau: Weg der Anmeldung, falls sie wieder hängt.
    private static func spur(_ t: String) {
        #if DEBUG
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        var z = UserDefaults.standard.stringArray(forKey: "diag.anmeldung") ?? []
        z.append(f.string(from: Date()) + " " + t)
        UserDefaults.standard.set(Array(z.suffix(80)), forKey: "diag.anmeldung")
        #endif
    }

    private func melden(_ url: URL) {
        guard !erledigt else { return }
        erledigt = true
        web.stopLoading()
        fertig(url)
    }

    func webView(_ webView: WKWebView, decidePolicyFor aktion: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if let u = aktion.request.url, aktion.targetFrame?.isMainFrame ?? true {
            Self.spur("nach " + Self.kurz(u))
            if zustimmung == nil, u.scheme == "https",
               (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).contains(where: { $0.name == "redirect_uri" }) {
                zustimmung = u
            }
        }
        if let u = aktion.request.url, aktion.targetFrame?.isMainFrame ?? true, passt(u) {
            decisionHandler(.cancel)
            melden(u)
            return
        }
        // Hauptseiten nur über https.
        if aktion.targetFrame?.isMainFrame ?? true {
            let u = aktion.request.url
            guard u?.absoluteString == "about:blank" || u?.scheme?.lowercased() == "https" else {
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    /// Die Rückleitung ließ sich nicht laden (unter localhost läuft nichts): Die Adresse reicht.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let info = (error as NSError).userInfo
        let ziel = info[NSURLErrorFailingURLErrorKey] as? URL
            ?? (info[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
        if let u = ziel ?? webView.url, passt(u) { melden(u) }
    }

    /// Seiten, die ein neues Fenster öffnen: als Unterfenster darüberlegen, damit die Anmeldung weiterläuft.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let kind = WKWebView(frame: webView.bounds, configuration: configuration)
        #if os(macOS)
        kind.autoresizingMask = [.width, .height]
        #else
        kind.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        kind.navigationDelegate = self
        kind.uiDelegate = self
        webView.addSubview(kind)
        fenster.append(kind)
        return kind
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let i = fenster.firstIndex(of: webView) else { return }
        fenster.remove(at: i)
        webView.removeFromSuperview()
    }
}

#if os(macOS)
private struct WebAnsicht: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#else
private struct WebAnsicht: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#endif

struct AnmeldeBrowser: View {
    @State private var lenker: BrowserLenker

    init(url: URL, rueck: String = BrowserLenker.rueckleitung, fertig: @escaping (URL) -> Void) {
        _lenker = State(initialValue: BrowserLenker(url: url, rueck: rueck, fertig: fertig))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WebAnsicht(web: lenker.web)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            Button("Zustimmung erneut aufrufen") { lenker.neuAufrufen() }
                .buttonStyle(.bordered)
        }
    }
}

/// Zeilen für „Bankzugang hinzufügen“, wenn PayPal gewählt ist.
struct PayPalZugang: View {
    @Environment(Modell.self) private var m
    @Binding var name: String
    var schliessen: () -> Void

    @State private var bezeichnung = ""
    @State private var appId = ""
    @State private var pem = ""
    @State private var dateiWahl = false
    @State private var pruefung: [String]?
    @State private var laeuft = false
    @State private var fehler = ""
    @State private var anmeldung: Anmeldung?

    struct Anmeldung: Identifiable {
        let id = UUID()
        let url: URL
        let rueck: String
        let sitzung: EnableBankingEnrollment
    }

    /// Im Tresor liegt schon eine Schlüsseldatei von einer früheren Anmeldung.
    private var vorhanden: Bool {
        guard let t = m.tresor else { return false }
        let w: String? = (try? t.getSetting(key: "enablebanking.application_id")) ?? nil
        return !(w ?? "").isEmpty
    }
    private var bereit: Bool { (vorhanden || !appId.isEmpty) && !laeuft }

    var body: some View {
        Text("PayPal wird über Enable Banking (PSD2) gelesen. Dafür brauchst Du eine eigene Anwendung bei enablebanking.com, mit der Dein PayPal-Konto verknüpft ist, und deren Schlüsseldatei. Der Zugang liest nur, Geld senden geht darüber nicht.")
            .font(.caption).foregroundStyle(.secondary)
        TextField("Name der Bank", text: $name, prompt: Text("PayPal"))
        TextField("Bezeichnung", text: $bezeichnung, prompt: Text("zum Beispiel Privat"))
        LabeledContent("Schlüsseldatei") {
            HStack {
                Text(appId.isEmpty ? (vorhanden ? "aus dem Tresor" : "keine gewählt") : appId + ".pem")
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Button(vorhanden || !appId.isEmpty ? "Andere wählen …" : "Wählen …") { dateiWahl = true }
            }
        }
        .fileImporter(isPresented: $dateiWahl, allowedContentTypes: [UTType(filenameExtension: "pem") ?? .data, .data]) { ergebnis in
            guard case .success(let url) = ergebnis else { return }
            let frei = url.startAccessingSecurityScopedResource()
            defer { if frei { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains("PRIVATE KEY") else {
                fehler = "Das ist keine Schlüsseldatei von Enable Banking."
                return
            }
            pem = text
            appId = url.deletingPathExtension().lastPathComponent
            pruefung = nil
            fehler = ""
        }
        if !appId.isEmpty {
            Button("Anwendung prüfen") { pruefen() }.disabled(laeuft)
            if let p = pruefung {
                if p.isEmpty {
                    Label("Die Anwendung ist bereit.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    ForEach(p, id: \.self) { Text($0).font(.callout).foregroundStyle(.red) }
                }
            }
        }
        if !fehler.isEmpty { Text(fehler).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
        HStack {
            Button("Bei PayPal anmelden") { anmelden() }.disabled(!bereit)
            if laeuft { ProgressView().controlSize(.small) }
        }
        .sheet(item: $anmeldung) { a in
            VStack(alignment: .leading, spacing: 12) {
                Text("Bei PayPal anmelden").font(.title2.weight(.semibold))
                AnmeldeBrowser(url: a.url, rueck: a.rueck) { antwort in abschliessen(a, antwort) }
                    #if os(macOS)
                    .frame(width: 860, height: 600)
                    #endif
                Text("Melde Dich an und erlaube den Zugriff. Das Fenster schließt sich danach von selbst.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Abbrechen") { a.sitzung.cancel(); anmeldung = nil }.keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
            .interactiveDismissDisabled()
        }
    }

    private func pruefen() {
        guard let t = m.tresor else { return }
        laeuft = true
        Task {
            defer { laeuft = false }
            do {
                let e = try await t.checkEnableBankingApplication(applicationId: appId, privateKeyPem: pem,
                                                                  redirectUrl: BrowserLenker.rueckleitung)
                pruefung = e.problems
                fehler = ""
            } catch {
                pruefung = nil
                fehler = m.beschreibung(error)
            }
        }
    }

    private func anmelden() {
        guard let t = m.tresor else { return }
        laeuft = true
        fehler = ""
        Task {
            defer { laeuft = false }
            do {
                let s = try await t.beginEnableBankingEnrollment(
                    aspsp: "PayPal", country: "DE", displayName: name.isEmpty ? "PayPal" : name, label: bezeichnung,
                    applicationId: appId.isEmpty ? nil : appId, privateKeyPem: appId.isEmpty ? nil : pem, historyRange: nil)
                guard let url = URL(string: s.authorizationUrl()), url.scheme == "https" else {
                    fehler = "Enable Banking hat keine Anmeldeadresse geliefert."
                    return
                }
                anmeldung = Anmeldung(url: url, rueck: s.redirectUrl(), sitzung: s)
            } catch {
                fehler = m.beschreibung(error)
            }
        }
    }

    private func abschliessen(_ a: Anmeldung, _ antwort: URL) {
        anmeldung = nil
        laeuft = true
        Task {
            defer { laeuft = false }
            do {
                let id = try await a.sitzung.finish(callback: antwort.absoluteString)
                m.neuLaden()
                schliessen()
                if let z = m.zugaenge.first(where: { $0.id == id }) { m.zugangAbrufen(z) }
            } catch {
                fehler = m.beschreibung(error)
            }
        }
    }
}
