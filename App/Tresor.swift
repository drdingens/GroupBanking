import Foundation
import Security
import GiroCrabCore

/// Öffnet den verschlüsselten Tresor des GiroCrab-Kerns. Der Schlüssel liegt im Schlüsselbund,
/// die FinTS-Produktnummer kommt beim Bauen aus Config/Geheim.xcconfig.
enum Tresor {
    static let dienst = "com.bodhranlabs.groupbanking"
    #if DEMO
    /// Ordner unter Application Support; die Demo hat ihren eigenen und berührt den echten Tresor nicht.
    static let ordnerName = "GroupBanking Demo"
    #else
    static let ordnerName = "GroupBanking"
    #endif

    static var produktnummer: String? {
        let p = (Bundle.main.object(forInfoDictionaryKey: "GBFinTSProduktnummer") as? String) ?? ""
        return p.count == 25 ? p : nil
    }

    static func oeffnen() throws -> Vault {
        let ordner = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(ordnerName, isDirectory: true)
        try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        #if DEMO
        let tresor = try Vault.open(path: ordner.appendingPathComponent("groupbanking.vault").path, key: Demo.schluessel)
        try Demo.fuellen(tresor)
        return tresor
        #else
        let tresor = try Vault.open(path: ordner.appendingPathComponent("groupbanking.vault").path,
                                    key: try schluessel())
        if let pid = produktnummer, (try? tresor.getSetting(key: "fints.product_id")) ?? nil != pid {
            try tresor.setSetting(key: "fints.product_id", value: pid)
            try tresor.setFintsProductIdMode(mode: "own")
        }
        // Erster Abruf je Konto: 90 Tage. Mehr verlangt bei der Miles-&-More-Karte eine Freigabe,
        // die die Deutsche Bank derzeit mit „TAN-Gerät nicht bekannt“ ablehnt.
        if (try? tresor.getSetting(key: "sync.days_back")) ?? nil != "90" {
            try tresor.setSetting(key: "sync.days_back", value: "90")
        }
        // Zugänge, die noch mit „alles“ angelegt wurden, holen ebenfalls nur 90 Tage.
        for z in (try? tresor.listBankConnections()) ?? [] where ((try? tresor.pendingFullHistory(connectionId: z.id)) ?? nil) != nil {
            try? tresor.cancelFullHistory(connectionId: z.id)
        }
        return tresor
        #endif
    }

    private static func schluessel() throws -> Data { try Schluessel.eigener() }
}

/// Tresorschlüssel im Schlüsselbund. Jedes Gerät hat seinen eigenen Schlüssel und legt ihn als
/// synchronisierbaren Eintrag ab („tresor-<Gerät>“): Über den iCloud-Schlüsselbund können die anderen
/// Geräte damit das Abbild dieses Geräts öffnen. Der Schlüssel selbst verlässt Apples Schlüsselbund nie.
enum Schluessel {
    static let dienst = Tresor.dienst

    /// Bleibende Kennung dieses Geräts für Abbild und Schlüssel.
    static var geraet: String {
        if let g = UserDefaults.standard.string(forKey: "geraet.id") { return g }
        let g = UUID().uuidString
        UserDefaults.standard.set(g, forKey: "geraet.id")
        return g
    }

    private static func geteilt(_ geraet: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: dienst,
         kSecAttrAccount as String: "tresor-\(geraet)",
         kSecAttrSynchronizable as String: true,
         kSecUseDataProtectionKeychain as String: true]
    }

    private static func lesen(_ suche: [String: Any]) -> Data? {
        var s = suche
        s[kSecReturnData as String] = true
        var ergebnis: CFTypeRef?
        guard SecItemCopyMatching(s as CFDictionary, &ergebnis) == errSecSuccess,
              let d = ergebnis as? Data, d.count == 32 else { return nil }
        return d
    }

    private static func geteiltSichern(_ schluessel: Data) -> OSStatus {
        var e = geteilt(geraet)
        e[kSecAttrLabel as String] = "GroupBanking Tresor"
        e[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        e[kSecValueData as String] = schluessel
        return SecItemAdd(e as CFDictionary, nil)
    }

    /// Der alte, nur lokale Eintrag aus den ersten Fassungen.
    private static let alt: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                             kSecAttrService as String: dienst,
                                             kSecAttrAccount as String: "tresor"]

    /// Ob der Schlüssel dieses Geräts im synchronisierbaren Schlüsselbund liegt.
    static var geteiltVorhanden: Bool { lesen(geteilt(geraet)) != nil }

    static func eigener() throws -> Data {
        if let d = lesen(geteilt(geraet)) { return d }
        if let d = lesen(alt) {
            // Umzug in den synchronisierbaren Schlüsselbund; der alte Eintrag fällt erst weg, wenn der neue liegt.
            if geteiltSichern(d) == errSecSuccess, lesen(geteilt(geraet)) == d {
                SecItemDelete(alt as CFDictionary)
            }
            return d
        }
        var neu = Data(count: 32)
        let ok = neu.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard ok == errSecSuccess else { throw TresorFehler.zufall }
        var status = geteiltSichern(neu)
        if status != errSecSuccess {
            var e = alt
            e[kSecAttrLabel as String] = "GroupBanking Tresor"
            e[kSecValueData as String] = neu
            status = SecItemAdd(e as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TresorFehler.schluesselbund(status) }
        return neu
    }

    /// Schlüssel eines anderen Geräts, sobald der iCloud-Schlüsselbund ihn gebracht hat.
    static func fremder(_ geraet: String) -> Data? { lesen(geteilt(geraet)) }
}

enum TresorFehler: LocalizedError {
    case zufall, schluesselbund(OSStatus)
    var errorDescription: String? {
        switch self {
        case .zufall: "Kein Zufallsschlüssel möglich."
        case .schluesselbund(let s): "Schlüsselbund meldet Fehler \(s)."
        }
    }
}
