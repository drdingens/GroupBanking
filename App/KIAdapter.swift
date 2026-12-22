#if os(macOS)
import Foundation
import CryptoKit
import GiroCrabCore

/// Orte und Namen der KI-Schnittstelle, gemeinsam für die App und den Adapter.
enum KIOrt {
    static let schluesselVariable = "GROUPBANKING_API_TOKEN"
    static var ordner: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            #if DEMO
            .appendingPathComponent("GroupBanking Demo/local-api", isDirectory: true)
            #else
            .appendingPathComponent("GroupBanking/local-api", isDirectory: true)
            #endif
    }
    static var socket: String { ordner.appendingPathComponent("groupbanking.sock").path }
    /// Hier legt der Adapter Überweisungsentwürfe ab; die App liest und löscht sie sofort.
    static var entwuerfe: URL { ordner.appendingPathComponent("entwuerfe", isDirectory: true) }
    /// So lange gilt ein abgelegter Entwurf.
    static let frist: TimeInterval = 300

    /// Prüfwert eines Entwurfs. In der Datei steht nie der Zugangsschlüssel, nur dieser Wert: Er gilt für genau
    /// diese Angaben, diese Kennung und diesen Zeitpunkt. Als Schlüssel dient der Hash des Zugangsschlüssels,
    /// den die App im Tresor hat und den der Adapter aus seinem Schlüssel rechnet.
    static func pruefwert(schluesselHash: String, kennung: String, zeit: Int, name: String, iban: String, cent: Int64,
                          zweck: String, konto: Int64?, von: String) -> String {
        let felder = [kennung, String(zeit), name, iban, String(cent), zweck, konto.map(String.init) ?? "", von]
        let text = felder.map { "\($0.utf8.count):\($0)" }.joined()
        let mac = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: Data(schluesselHash.utf8)))
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    static func hash(_ schluessel: String) -> String {
        SHA256.hash(data: Data(schluessel.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Ein eigener, echter Ordner mit Rechten nur für den Nutzer. Eine Verknüpfung oder Datei an der Stelle wird
    /// entfernt (nur sie, nicht ihr Ziel). `false`: Der Ort ist nicht sicher benutzbar.
    static func ordnerSichern(_ url: URL) -> Bool {
        var st = stat()
        if lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) != S_IFDIR { unlink(url.path) }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else { return false }
        return chmod(url.path, 0o700) == 0
    }

    /// Ein echter Ordner (keine Verknüpfung) des Nutzers; prüft nichts an und legt nichts an.
    static func echterOrdner(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR && st.st_uid == getuid()
    }

    /// Eine gewöhnliche Datei (keine Verknüpfung, kein Ordner).
    static func echteDatei(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    /// Dateinamen, die die App im Entwurfsordner anlegt oder liest: Kennung aus Buchstaben, Ziffern und Bindestrich.
    static func eigenerName(_ url: URL) -> Bool {
        var name = url.lastPathComponent
        for e in [".neu", ".antwort", ".json"] where name.hasSuffix(e) { name.removeLast(e.count) }
        guard url.lastPathComponent != name, !name.isEmpty, name.count <= 80 else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Ordner und Entwurfsordner sind echte Ordner des Nutzers: Erst dann wird darin gelesen oder gelöscht.
    static var entwuerfeSicher: Bool { echterOrdner(ordner) && echterOrdner(entwuerfe) }
}

/// Der MCP-Adapter: dasselbe Programm wie die App, gestartet mit `--mcp` vom Assistenten. Er spricht MCP über
/// stdio und reicht jede Anfrage an den Socket der laufenden, entsperrten App weiter. Den Tresor öffnet er nie.
/// Überweisungen kann er nur als Entwurf ablegen; gesendet wird ausschließlich in der App durch den Nutzer.
enum KIAdapter {
    private static var klient = "KI-Assistent"

    static func lauf() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let zeile = readLine(strippingNewline: true) {
            guard let d = zeile.data(using: .utf8),
                  let anfrage = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
            if let antwort = behandeln(anfrage) { schreiben(antwort) }
        }
        exit(0)
    }

    private static func schreiben(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return }
        print(s)
    }

    private static func behandeln(_ a: [String: Any]) -> [String: Any]? {
        let methode = a["method"] as? String ?? ""
        guard let id = a["id"] else { return nil }          // Mitteilungen bekommen keine Antwort
        let p = a["params"] as? [String: Any] ?? [:]
        func ok(_ r: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": r] }
        switch methode {
        case "initialize":
            if let n = (p["clientInfo"] as? [String: Any])?["name"] as? String, !n.isEmpty { klient = n }
            let bekannt = ["2025-06-18", "2025-03-26", "2024-11-05"]
            let gefragt = p["protocolVersion"] as? String ?? ""
            return ok(["protocolVersion": bekannt.contains(gefragt) ? gefragt : bekannt[0],
                       "capabilities": ["tools": ["listChanged": false]],
                       "serverInfo": ["name": "groupbanking", "title": "GroupBanking", "version": "1"]])
        case "ping": return ok([:])
        case "tools/list": return ok(["tools": werkzeuge])
        case "tools/call":
            let name = p["name"] as? String ?? ""
            let args = p["arguments"] as? [String: Any] ?? [:]
            let (text, fehler) = aufruf(name, args)
            return ok(["content": [["type": "text", "text": text]], "isError": fehler])
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Unbekannte Methode"]]
        }
    }

    // MARK: Werkzeuge

    private static var werkzeuge: [[String: Any]] {
        func w(_ name: String, _ text: String, _ felder: [String: Any] = [:], pflicht: [String] = [], lesend: Bool = true) -> [String: Any] {
            ["name": name, "description": text,
             "inputSchema": ["type": "object", "properties": felder, "required": pflicht],
             "annotations": ["readOnlyHint": lesend, "destructiveHint": false, "openWorldHint": false]]
        }
        let s: [String: Any] = ["type": "string"], z: [String: Any] = ["type": "integer"]
        return [
            w("get_info", "Stand der Freigabe in GroupBanking: Zahl der geteilten Konten, geteilte Angaben, letzter Abruf."),
            w("list_accounts", "Die in GroupBanking geteilten Konten mit id, Name, Saldo in Cent, Währung und letztem Abruf."),
            w("list_transactions", "Umsätze der geteilten Konten, neueste zuerst. Beträge in Cent (amount_cents, negativ = Ausgang). Weitere Seiten über cursor aus next_cursor.",
              ["account_ids": ["type": "array", "items": z], "date_from": s, "date_to": s,
               "direction": ["type": "string", "enum": ["income", "expense", "all"]],
               "search": s, "cursor": s, "limit": z]),
            w("get_summary", "Einnahmen und Ausgaben je Währung für einen Zeitraum (höchstens drei Jahre), Daten als YYYY-MM-DD.",
              ["date_from": s, "date_to": s, "account_ids": ["type": "array", "items": z]], pflicht: ["date_from", "date_to"]),
            w("prepare_transfer", "Legt in GroupBanking einen Entwurf für eine SEPA-Überweisung an. Das Überweisungsfenster öffnet sich ausgefüllt; gesendet wird erst, wenn der Nutzer dort selbst prüft und freigibt. Nie zwei Entwürfe für dieselbe Zahlung anlegen. account_id ist die id des Absenderkontos aus list_accounts; ohne sie wählt der Nutzer das Konto im Fenster.",
              ["creditor_name": s, "creditor_iban": s, "amount_eur": ["type": "number"], "remittance": s, "account_id": z],
              pflicht: ["creditor_name", "creditor_iban", "amount_eur"], lesend: false),
        ]
    }

    private static func aufruf(_ name: String, _ args: [String: Any]) -> (String, Bool) {
        let methode: String
        switch name {
        case "get_info": methode = "info"
        case "list_accounts": methode = "accounts"
        case "list_transactions": methode = "transactions"
        case "get_summary": methode = "summary"
        case "prepare_transfer": return entwurf(args)
        default: return ("Unbekanntes Werkzeug: \(name)", true)
        }
        switch anfrage(methode, args) {
        case .success(let r):
            let d = (try? JSONSerialization.data(withJSONObject: r, options: [.withoutEscapingSlashes, .fragmentsAllowed])) ?? Data()
            return (String(data: d, encoding: .utf8) ?? "", false)
        case .failure(let f): return (f.text, true)
        }
    }

    // MARK: Socket

    private struct Fehler: Error { let text: String }

    private static var schluessel: String { ProcessInfo.processInfo.environment[KIOrt.schluesselVariable] ?? "" }

    /// Eine Anfrage an die App: eine JSON-Zeile hin, eine zurück.
    private static func anfrage(_ methode: String, _ params: [String: Any]) -> Result<Any, Fehler> {
        guard !schluessel.isEmpty else {
            return .failure(Fehler(text: "Der Zugangsschlüssel fehlt (\(KIOrt.schluesselVariable) im Eintrag des Assistenten)."))
        }
        let nichtDa = Fehler(text: "GroupBanking ist nicht erreichbar. Die App muss auf diesem Mac laufen und entsperrt sein, und der KI-Zugriff muss in den Einstellungen eingeschaltet sein.")
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(nichtDa) }
        defer { close(fd) }
        var adr = sockaddr_un()
        adr.sun_family = sa_family_t(AF_UNIX)
        let pfad = Array(KIOrt.socket.utf8)
        guard pfad.count < MemoryLayout.size(ofValue: adr.sun_path) else { return .failure(nichtDa) }
        withUnsafeMutableBytes(of: &adr.sun_path) { $0.copyBytes(from: pfad) }
        let verbunden = withUnsafePointer(to: &adr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard verbunden == 0 else { return .failure(nichtDa) }
        // Der Schlüssel geht nur an einen Prozess desselben Nutzers.
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return .failure(nichtDa) }
        var warten = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &warten, socklen_t(MemoryLayout<timeval>.size))
        guard var zeile = try? JSONSerialization.data(withJSONObject: ["v": 1, "token": schluessel, "method": methode, "params": params]) else {
            return .failure(Fehler(text: "Die Anfrage ließ sich nicht bilden."))
        }
        zeile.append(0x0A)
        let geschrieben = zeile.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard geschrieben == zeile.count else { return .failure(nichtDa) }
        var antwort = Data(), puffer = [UInt8](repeating: 0, count: 65536)
        while !antwort.contains(0x0A) {
            let n = read(fd, &puffer, puffer.count)
            if n <= 0 { break }
            antwort.append(puffer, count: n)
        }
        guard let o = (try? JSONSerialization.jsonObject(with: antwort)) as? [String: Any] else {
            return .failure(Fehler(text: "GroupBanking hat nicht lesbar geantwortet."))
        }
        if let f = o["error"] as? [String: Any] {
            let code = f["code"] as? String ?? ""
            let text: String
            switch code {
            case "unauthorized": text = "GroupBanking lehnt den Zugangsschlüssel ab. Er wurde widerrufen oder ersetzt, oder der KI-Zugriff ist ausgeschaltet."
            case "locked": text = "GroupBanking ist gesperrt. Bitte die App entsperren."
            case "disabled": text = "Der KI-Zugriff ist in GroupBanking ausgeschaltet."
            case "not_shared": text = "Das Konto oder die Angabe ist in GroupBanking nicht geteilt."
            case "busy": text = "GroupBanking ist gerade beschäftigt. Bitte gleich noch einmal."
            default: text = "GroupBanking meldet: \(f["message"] as? String ?? code)"
            }
            return .failure(Fehler(text: text))
        }
        return .success(o["result"] ?? [:])
    }

    // MARK: Überweisungsentwurf

    private static func entwurf(_ a: [String: Any]) -> (String, Bool) {
        let name = (a["creditor_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let iban = (a["creditor_iban"] as? String ?? "").uppercased().filter { !$0.isWhitespace }
        let zweck = (a["remittance"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let euro = (a["amount_eur"] as? NSNumber)?.doubleValue ?? 0
        // Erst den Bereich prüfen: Int64 aus einer zu großen Zahl beendet das Programm.
        guard euro.isFinite, euro > 0, euro <= 99_999_999.99 else { return ("Der Betrag muss größer als null sein.", true) }
        let genau = euro * 100
        guard abs(genau - genau.rounded()) < 1e-6 else { return ("Der Betrag hat mehr als zwei Nachkommastellen. Es wurde kein Entwurf angelegt.", true) }
        let cent = Int64(genau.rounded())
        if name.isEmpty || name.count > 70 { return ("Der Name des Empfängers fehlt oder ist länger als 70 Zeichen.", true) }
        if !validateIban(iban: iban) { return ("Die IBAN ist ungültig (Prüfziffer). Es wurde kein Entwurf angelegt.", true) }
        if cent <= 0 || cent > 99_999_999_99 { return ("Der Betrag muss größer als null sein.", true) }
        if zweck.count > 140 { return ("Der Verwendungszweck ist länger als 140 Zeichen.", true) }
        // Erst prüfen, ob die App läuft, entsperrt ist und den Schlüssel annimmt.
        var konto: Int64?
        if let k = (a["account_id"] as? NSNumber)?.int64Value {
            guard case .success(let r) = anfrage("accounts", [:]) else {
                if case .failure(let f) = anfrage("info", [:]) { return (f.text, true) }
                return ("Die Konten ließen sich nicht lesen.", true)
            }
            let liste = (r as? [[String: Any]]) ?? ((r as? [String: Any])?["accounts"] as? [[String: Any]]) ?? []
            guard liste.contains(where: { ($0["id"] as? NSNumber)?.int64Value == k }) else {
                return ("Das Absenderkonto \(k) ist in GroupBanking nicht geteilt. Es wurde kein Entwurf angelegt.", true)
            }
            konto = k
        } else if case .failure(let f) = anfrage("info", [:]) {
            return (f.text, true)
        }
        let kennung = UUID().uuidString
        let zeit = Int(Date().timeIntervalSince1970)
        var inhalt: [String: Any] = ["kennung": kennung, "zeit": zeit, "name": name, "iban": iban, "cent": cent, "zweck": zweck, "von": klient]
        if let konto { inhalt["konto"] = konto }
        inhalt["pruefwert"] = KIOrt.pruefwert(schluesselHash: KIOrt.hash(schluessel), kennung: kennung, zeit: zeit, name: name, iban: iban,
                                              cent: cent, zweck: zweck, konto: konto, von: klient)
        let datei = KIOrt.entwuerfe.appendingPathComponent(kennung + ".json")
        let antwort = KIOrt.entwuerfe.appendingPathComponent(kennung + ".antwort")
        // Erst unter anderem Namen schreiben, dann umbenennen: Die App sieht die Datei nie halb geschrieben.
        let roh = KIOrt.entwuerfe.appendingPathComponent(kennung + ".neu")
        guard let d = try? JSONSerialization.data(withJSONObject: inhalt),
              FileManager.default.createFile(atPath: roh.path, contents: d, attributes: [.posixPermissions: 0o600]),
              (try? FileManager.default.moveItem(at: roh, to: datei)) != nil else {
            try? FileManager.default.removeItem(at: roh)
            return ("GroupBanking nimmt keine Überweisungsentwürfe an. Der Schalter dafür steht in den Einstellungen unter KI-Zugriff.", true)
        }
        defer { try? FileManager.default.removeItem(at: datei); try? FileManager.default.removeItem(at: antwort) }
        for _ in 0..<100 {
            usleep(100_000)
            guard let r = try? Data(contentsOf: antwort),
                  let o = (try? JSONSerialization.jsonObject(with: r)) as? [String: Any] else { continue }
            let text = o["text"] as? String ?? ""
            if o["ok"] as? Bool == true {
                let lesbar = stride(from: 0, to: iban.count, by: 4).map { i -> String in
                    let s = iban.index(iban.startIndex, offsetBy: i)
                    return String(iban[s..<(iban.index(s, offsetBy: 4, limitedBy: iban.endIndex) ?? iban.endIndex)])
                }.joined(separator: " ")
                return ("Entwurf liegt im Überweisungsfenster von GroupBanking: \(name), \(lesbar), \(String(format: "%lld,%02lld", cent / 100, cent % 100)) €"
                        + (zweck.isEmpty ? "" : ", Zweck „\(zweck)“") + ". Der Nutzer prüft und gibt dort selbst frei. \(text)", false)
            }
            return (text.isEmpty ? "GroupBanking hat den Entwurf abgelehnt." : text, true)
        }
        return ("GroupBanking hat nicht geantwortet. Ob der Entwurf im Überweisungsfenster liegt, ist nicht bekannt: Bitte den Nutzer fragen und nicht von selbst erneut anlegen. Der Schalter „Überweisungsentwürfe annehmen“ steht in den Einstellungen unter KI-Zugriff.", true)
    }
}
#endif
