import SwiftUI
import LocalAuthentication
#if os(macOS)
import AppKit
#endif

/// Sperrt die Oberfläche, bis Touch ID, Face ID oder das Gerätekennwort bestätigt ist.
@MainActor @Observable
final class Sperre {
    var an: Bool = UserDefaults.standard.object(forKey: "sperre.an") as? Bool ?? Sperre.vorgabe {
        didSet { UserDefaults.standard.set(an, forKey: "sperre.an") }
    }
    private(set) var gesperrt: Bool {
        didSet {
            #if os(macOS)
            // Der KI-Zugriff endet mit dem Sperren, auch wenn kein Fenster offen ist, das es beobachten könnte.
            if gesperrt, !oldValue { Kern.ki.abgleichen() }
            #endif
        }
    }
    private(set) var meldung = ""
    #if DEMO
    static let vorgabe = false
    #else
    static let vorgabe = true
    #endif
    @ObservationIgnored private var fragt = false
    @ObservationIgnored private var imHintergrundSeit: Date?

    init() {
        gesperrt = UserDefaults.standard.object(forKey: "sperre.an") as? Bool ?? Sperre.vorgabe
        #if os(macOS)
        let sperren: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.sperren() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: sperren)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: sperren)
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: sperren)
        #else
        // Direkt von UIKit, nicht über die Szenenphase von SwiftUI: Die Abdeckung muss liegen, bevor das System
        // das Bild für den App-Umschalter aufnimmt.
        let n = NotificationCenter.default
        #if DEBUG
        // Nur im Entwicklungsbau: Mitschrift der Meldungen, falls die Abdeckung wieder ausbleibt.
        Sperre.spur("start app=\(UIApplication.shared.applicationState.rawValue)")
        for (name, t) in [(UIApplication.willResignActiveNotification, "app willResign"), (UIScene.willDeactivateNotification, "szene willDeactivate"),
                          (UIApplication.didEnterBackgroundNotification, "app background"), (UIScene.didEnterBackgroundNotification, "szene background"),
                          (UIApplication.didBecomeActiveNotification, "app active"), (UIScene.didActivateNotification, "szene active")] {
            n.addObserver(forName: name, object: nil, queue: nil) { _ in Sperre.spur(t) }
        }
        #endif
        // Ohne Warteschlange: Der Block läuft dann sofort in der Meldung selbst. Über die Hauptwarteschlange kam
        // die Abdeckung erst nach dem Bild, das das System für den App-Umschalter aufnimmt.
        for name in [UIApplication.willResignActiveNotification, UIScene.willDeactivateNotification] {
            n.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.phase(.inactive) }
            }
        }
        for name in [UIApplication.didEnterBackgroundNotification, UIScene.didEnterBackgroundNotification] {
            n.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.phase(.background) }
            }
        }
        n.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.phase(.active) }
        }
        #endif
    }

    /// „Touch ID“, „Face ID“ oder, ohne beides, „dem Gerätekennwort“.
    static var verfahren: String {
        let k = LAContext()
        _ = k.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch k.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "dem Gerätekennwort"
        }
    }

    func sperren() {
        if an { gesperrt = true }
    }

    /// iPhone: nach fünf Minuten im Hintergrund wieder sperren. Sobald die App nicht mehr vorn ist, liegt der
    /// Startschirm über allem (auch über offenen Blättern), damit im App-Umschalter nichts zu lesen ist.
    func phase(_ p: ScenePhase) {
        #if os(iOS)
        switch p {
        case .background:
            if imHintergrundSeit == nil { imHintergrundSeit = Date() }
            abdecken()
        case .inactive:
            abdecken()
        case .active:
            if let seit = imHintergrundSeit, Date().timeIntervalSince(seit) > 300 { sperren() }
            imHintergrundSeit = nil
            // Gesperrt bleibt die Abdeckung liegen; gefragt wird vom Startschirm darunter und von ihrem Knopf.
            if !gesperrt { aufdecken() }
        @unknown default: break
        }
        #endif
    }

    #if os(iOS)
    /// Die Abdeckung liegt als Ansicht in den vorhandenen Fenstern, nicht in einem eigenen: Ein Fenster, das erst
    /// beim Hochwischen entsteht, zeigt das System im App-Umschalter erst, wenn die App im Hintergrund ist.
    @ObservationIgnored private var abdeckung: [UIHostingController<AnyView>] = []

    private func abdecken() {
        guard an, abdeckung.isEmpty else { return }
        let fenster = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows)
        for f in fenster {
            let h = UIHostingController(rootView: AnyView(Sperrschirm(vonSelbst: false).environment(self)))
            h.view.frame = f.bounds
            h.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            h.view.backgroundColor = .systemBackground
            f.addSubview(h.view)
            h.view.layoutIfNeeded()
            abdeckung.append(h)
        }
        CATransaction.flush()   // sofort zeichnen, nicht erst im nächsten Durchlauf
        Sperre.spur("liegt in \(abdeckung.count) Fenster(n)")
    }

    private func aufdecken() {
        for h in abdeckung { h.view.removeFromSuperview() }
        abdeckung = []
    }
    #endif

    /// Nur zur Fehlersuche: Zeitpunkte der Meldungen und der Abdeckung.
    nonisolated static func spur(_ t: String) {
        #if DEBUG
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        var z = UserDefaults.standard.stringArray(forKey: "diag.abdeckung") ?? []
        z.append("\(f.string(from: Date())) \(t)")
        UserDefaults.standard.set(Array(z.suffix(120)), forKey: "diag.abdeckung")
        #endif
    }

    private func aufgedeckt() {
        #if os(iOS)
        aufdecken()
        #endif
    }

    func entsperren() async {
        guard gesperrt, !fragt else { return }
        guard an else { gesperrt = false; aufgedeckt(); return }
        fragt = true
        defer { fragt = false }
        let k = LAContext()
        var f: NSError?
        guard k.canEvaluatePolicy(.deviceOwnerAuthentication, error: &f) else {
            // Gerät ganz ohne Kennwort: nichts, womit man sperren könnte. Jeder andere Grund lässt gesperrt.
            if let f, f.domain == LAError.errorDomain, f.code == LAError.passcodeNotSet.rawValue {
                gesperrt = false
                aufgedeckt()
            } else {
                meldung = "Entsperren ist gerade nicht möglich."
            }
            return
        }
        do {
            Sperre.spur("frage")
            defer { Sperre.spur("frage fertig") }
            if try await k.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "GroupBanking entsperren") {
                gesperrt = false
                meldung = ""
                aufgedeckt()
            }
        } catch {
            meldung = "Nicht entsperrt."
        }
    }
}

struct Sperrschirm: View {
    /// Beim Erscheinen gleich nach Touch ID oder Face ID fragen. Die Abdeckung auf dem iPhone fragt nicht selbst.
    var vonSelbst = true
    @Environment(Sperre.self) private var sperre
    @Environment(\.colorScheme) private var schema

    static var symbol: Image? {
        #if os(macOS)
        NSImage(named: "Startsymbol").map { Image(nsImage: $0) }
        #else
        UIImage(named: "Startsymbol.png").map { Image(uiImage: $0) }
        #endif
    }

    private var knopf: String {
        switch Sperre.verfahren {
        case "Face ID": "Mit Face ID entsperren"
        case "Touch ID": "Mit Touch ID entsperren"
        default: "Entsperren"
        }
    }

    private var grund: LinearGradient {
        let farben: [Color] = schema == .dark
            ? [Color(red: 0.05, green: 0.09, blue: 0.20), Color(red: 0.08, green: 0.15, blue: 0.32)]
            : [Color(red: 0.93, green: 0.96, blue: 1.0), Color(red: 0.80, green: 0.87, blue: 0.98)]
        return LinearGradient(colors: farben, startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let symbol = Self.symbol {
                symbol.resizable().interpolation(.high).frame(width: 132, height: 132)
            }
            Text("Willkommen bei GroupBanking")
                .font(.largeTitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.top, 18)
            Text("Deine Konten, nach Gruppen geordnet.")
                .font(.title3).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            Button(knopf) { Task { await sperre.entsperren() } }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 32)
                .opacity(sperre.gesperrt ? 1 : 0)
            Text(sperre.meldung.isEmpty ? " " : sperre.meldung)
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.top, 10)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(grund.ignoresSafeArea())
        .task { if vonSelbst { await sperre.entsperren() } }
    }
}
