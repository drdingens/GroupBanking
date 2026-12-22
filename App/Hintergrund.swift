import SwiftUI
import GiroCrabCore
import UserNotifications
#if os(macOS)
import AppKit
#else
import BackgroundTasks
#endif

/// Die vier Zustandsobjekte der App. Fest angelegt, damit auch ein Start im Hintergrund (iOS) sie erreicht.
@MainActor
enum Kern {
    static let modell = Modell()
    static let logos = Logos()
    static let abgleich = Abgleich()
    static let sperre = Sperre()
    #if os(macOS)
    static let ki = KIZugriff()
    #endif

    /// Öffnet den Tresor und verdrahtet Abgleich und Logos. Mehrfacher Aufruf schadet nicht.
    static func starten() {
        guard modell.tresor == nil else { return }
        modell.abgleich = abgleich
        abgleich.modell = modell
        abgleich.logos = logos
        // Das Laden beim Start ist keine Änderung; ein offener Merker vom letzten Mal bleibt aber stehen.
        let offen = modell.lokalGeaendert
        modell.starten()
        logos.modell = modell
        logos.anbieterSetzen(modell.tresor)
        modell.lokalGeaendert = offen
        #if DEMO
        Task { await Demo.nachStart() }
        #endif
        abgleich.anstossen(sofort: true)
        abgleich.taktStarten()
        Hintergrund.taktStarten()
        Badge.erlaubnisHolen()
    }
}

/// Zahl der ungelesenen Umsätze am App-Symbol.
@MainActor
enum Badge {
    static var an: Bool {
        get { UserDefaults.standard.object(forKey: "badge.an") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "badge.an"); if newValue { erlaubnisHolen() }; setzen(Kern.modell.ungelesenGesamt) }
    }

    static func erlaubnisHolen() {
        #if os(iOS) && !DEMO
        guard an else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.badge]) { _, _ in
            Task { @MainActor in setzen(Kern.modell.ungelesenGesamt) }
        }
        #endif
    }

    static func setzen(_ zahl: Int) {
        let n = an ? zahl : 0
        #if os(macOS)
        NSApp?.dockTile.badgeLabel = n > 0 ? String(n) : nil
        #else
        #if !DEMO
        UNUserNotificationCenter.current().setBadgeCount(n) { _ in }
        #endif
        #endif
    }
}

/// Abruf ohne Zutun: auf dem Mac, solange die App läuft; auf dem iPhone, wenn iOS die App im Hintergrund weckt.
@MainActor
enum Hintergrund {
    static let kennung = "com.bodhranlabs.groupbanking.abruf"
    private static var takt: Task<Void, Never>?

    static var an: Bool {
        get { UserDefaults.standard.bool(forKey: "hintergrund.an") }
        set { UserDefaults.standard.set(newValue, forKey: "hintergrund.an"); planen() }
    }
    static var zuletzt: Date? { UserDefaults.standard.object(forKey: "hintergrund.zuletzt") as? Date }
    static var ergebnis: String { UserDefaults.standard.string(forKey: "hintergrund.ergebnis") ?? "" }

    /// Alle zehn Minuten nachsehen, ob ein Zugang fällig ist.
    static func taktStarten() {
        guard takt == nil else { return }
        takt = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(600))
                await lauf()
            }
        }
    }

    static func lauf() async {
        guard an else { return }
        Kern.starten()
        guard let text = await Kern.modell.stillAbrufen() else { return }
        UserDefaults.standard.set(Date(), forKey: "hintergrund.zuletzt")
        UserDefaults.standard.set(text, forKey: "hintergrund.ergebnis")
    }

    /// iPhone: iOS um den nächsten Weckruf bitten. Den Zeitpunkt bestimmt iOS.
    static func planen() {
        #if os(iOS)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: kennung)
        guard an else { return }
        let a = BGAppRefreshTaskRequest(identifier: kennung)
        a.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(a)
        #endif
    }
}

struct AbrufEinstellungen: View {
    @State private var hintergrund = Hintergrund.an
    @State private var badge = Badge.an

    var body: some View {
        Form {
            Section("Abruf im Hintergrund") {
                Toggle("Im Hintergrund abrufen", isOn: $hintergrund)
                    .onChange(of: hintergrund) { _, neu in Hintergrund.an = neu }
                if hintergrund, let z = Hintergrund.zuletzt {
                    LabeledContent("Zuletzt im Hintergrund", value: z.formatted(date: .abbreviated, time: .shortened))
                    if !Hintergrund.ergebnis.isEmpty { Text(Hintergrund.ergebnis).font(.callout) }
                }
                Text("GroupBanking ruft Zugänge mit gespeicherter PIN von selbst ab, höchstens einmal je Stunde und nie öfter, als beim Zugang eingestellt ist. Zugänge, die eine Freigabe verlangen, werden ausgelassen. Auf dem Mac geschieht das, solange GroupBanking läuft. Auf dem iPhone bestimmt iOS den Zeitpunkt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("App-Symbol") {
                Toggle("Ungelesene Umsätze am App-Symbol zeigen", isOn: $badge)
                    .onChange(of: badge) { _, neu in Badge.an = neu }
            }
        }
        .formStyle(.grouped)
    }
}
