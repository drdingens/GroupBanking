import SwiftUI
import GiroCrabCore

/// Eingaben von Hand: Beträge, Prozent und Datum.
enum Eingabe {
    /// Cent aus „1.234,56“, „12,5“, „12.34“, „250.000“ oder „-50“; nil, wenn es keine Zahl ist.
    static func cent(_ text: String) -> Int64? {
        var t = text.replacingOccurrences(of: "€", with: "").replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "−", with: "-")
        let minus = t.hasPrefix("-")
        if minus || t.hasPrefix("+") { t.removeFirst() }
        guard !t.isEmpty, t.count <= 14 else { return nil }
        if t.contains(",") {
            guard t.range(of: #"^(\d{1,3}(\.\d{3})+|\d+),\d{1,2}$"#, options: .regularExpression) != nil else { return nil }
            t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else if t.range(of: #"^\d{1,3}(\.\d{3})+$"#, options: .regularExpression) != nil {
            t = t.replacingOccurrences(of: ".", with: "")   // „250.000“: Tausenderpunkte
        }
        guard t.range(of: #"^\d+(\.\d{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        let teile = t.split(separator: ".")
        guard let ganz = Int64(teile[0]) else { return nil }
        var bruch: Int64 = 0
        if teile.count > 1 { let b = String(teile[1]); bruch = (Int64(b) ?? 0) * (b.count == 1 ? 10 : 1) }
        let c = ganz * 100 + bruch
        return minus ? -c : c
    }

    /// „1234,56“ für ein Eingabefeld.
    static func text(_ cent: Int64) -> String {
        let a = abs(cent)
        return (cent < 0 ? "-" : "") + "\(a / 100),\(String(format: "%02d", a % 100))"
    }

    /// Zinssatz in Millionsteln aus „3,45“ (Prozent); nil, wenn es keine Zahl zwischen 0 und 100 ist.
    static func ppm(_ text: String) -> Int64? {
        let t = text.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
        guard t.range(of: #"^\d{1,2}(\.\d{1,4})?$"#, options: .regularExpression) != nil, let d = Double(t) else { return nil }
        return Int64((d * 10_000).rounded())
    }

    static func prozent(_ ppm: Int64) -> String {
        var t = String(format: "%.4f", Double(ppm) / 10_000).replacingOccurrences(of: ".", with: ",")
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(",") { t.removeLast() }
        return t
    }

    private static let isoFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func iso(_ d: Date) -> String { isoFormat.string(from: d) }
    static func datum(_ iso: String) -> Date? { isoFormat.date(from: String(iso.prefix(10))) }
}

/// Felder eines von Hand geführten Kredits, für Anlegen und Ändern.
struct KreditEingabe: Equatable {
    var name = ""
    var rest = ""
    var stichtag = Date()
    var original = ""
    var zins = ""
    var regel = ""

    init() {}
    init(_ s: LoanSetup) {
        name = s.name
        rest = Eingabe.text(s.anchorBalanceCents)
        stichtag = Eingabe.datum(s.anchorDate) ?? Date()
        original = s.originalCents.map(Eingabe.text) ?? ""
        zins = s.interestRatePpm.map(Eingabe.prozent) ?? ""
        regel = s.matchExpr
    }

    /// nil, solange eine Angabe fehlt oder keine Zahl ist.
    var setup: LoanSetup? {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, let r = Eingabe.cent(rest), r >= 0 else { return nil }
        let o = original.trimmingCharacters(in: .whitespaces)
        let z = zins.trimmingCharacters(in: .whitespaces)
        if !o.isEmpty, (Eingabe.cent(o) ?? -1) <= 0 { return nil }
        if !z.isEmpty, Eingabe.ppm(z) == nil { return nil }
        return LoanSetup(name: name.trimmingCharacters(in: .whitespaces), originalCents: o.isEmpty ? nil : Eingabe.cent(o),
                         anchorDate: Eingabe.iso(stichtag), anchorBalanceCents: r,
                         interestRatePpm: z.isEmpty ? nil : Eingabe.ppm(z),
                         matchExpr: regel.trimmingCharacters(in: .whitespaces))
    }
}

/// Die Zeilen des Kreditformulars samt Vorschau, welche Buchungen die Regel trifft.
struct KreditFelder: View {
    @Environment(Modell.self) private var m
    @Binding var e: KreditEingabe
    /// Beim Ändern: das Konto des Kredits, damit von Hand verknüpfte Buchungen mitzählen.
    var konto: Int64?

    var body: some View {
        TextField("Name", text: $e.name, prompt: Text("zum Beispiel Hauskredit"))
        TextField("Restschuld", text: $e.rest, prompt: Text("in Euro"))
            .zahlenfeld()
        DatePicker("Stand vom", selection: $e.stichtag, in: ...Date(), displayedComponents: .date)
        TextField("Ursprüngliche Kreditsumme", text: $e.original, prompt: Text("freiwillig"))
            .zahlenfeld()
        TextField("Zinssatz in Prozent", text: $e.zins, prompt: Text("freiwillig"))
            .zahlenfeld()
        TextField("Rate erkennen an", text: $e.regel, prompt: Text("zum Beispiel Darlehen 4711"))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
        Text("Ein Wort oder eine Nummer aus Name oder Zweck der Rate auf Deinem Girokonto. Passende Buchungen nach dem Stichtag senken die Restschuld von selbst, mit Zinssatz nur um den Tilgungsanteil. Leer: Du trägst die Restschuld von Hand nach.")
            .font(.caption).foregroundStyle(.secondary)
        if !e.regel.trimmingCharacters(in: .whitespaces).isEmpty, let s = e.setup {
            switch m.kreditVorschau(konto, s) {
            case .success(let v):
                Text(v.matchCount == 0 ? "Keine Buchung passt." : v.matchCount == 1 ? "1 Buchung passt:" : "\(v.matchCount) Buchungen passen, die neuesten:")
                    .font(.caption).foregroundStyle(v.matchCount == 0 ? .orange : .secondary)
                ForEach(v.matches.prefix(3), id: \.id) { b in
                    HStack {
                        Text("\(Format.datum(b.bookingDate)) · \(b.counterparty.isEmpty ? b.purpose : b.counterparty)").lineLimit(1)
                        Spacer()
                        Text(Format.betrag(b.amountCents, b.currency)).monospacedDigit()
                    }
                    .font(.caption)
                }
            case .failure(let f):
                Label(f.text, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// Ein früherer Zinssatz im Formular: bis zu welchem Tag er galt.
struct ZinsZeile: Identifiable {
    let id = UUID()
    var bis = Date()
    var zins = ""

    init() {}
    init(_ p: LoanRatePeriod) {
        bis = Eingabe.datum(p.until) ?? Date()
        zins = Eingabe.prozent(p.ratePpm)
    }

    static func gueltig(_ l: [ZinsZeile]) -> Bool { l.allSatisfy { Eingabe.ppm($0.zins) != nil } }

    static func perioden(_ l: [ZinsZeile]) -> [LoanRatePeriod] {
        l.compactMap { z in Eingabe.ppm(z.zins).map { LoanRatePeriod(until: Eingabe.iso(z.bis), ratePpm: $0) } }
    }
}

/// Abschnitt „Frühere Zinssätze“ in den Kreditangaben.
struct FruehereZinssaetze: View {
    @Binding var zeilen: [ZinsZeile]

    var body: some View {
        Section {
            ForEach($zeilen) { $z in
                HStack {
                    TextField("Zinssatz", text: $z.zins, prompt: Text("1,5")).zahlenfeld()
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 70)
                    Text("% bis")
                    DatePicker("bis", selection: $z.bis, displayedComponents: .date).labelsHidden()
                    Spacer()
                    Button { zeilen.removeAll { $0.id == z.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            Button("Früheren Zinssatz hinzufügen") { zeilen.append(ZinsZeile()) }
        } header: {
            Text("Frühere Zinssätze")
        } footer: {
            Text("Galt früher ein anderer Zinssatz, trage ihn mit dem letzten Tag ein, an dem er galt. Dann rechnet GroupBanking Zinsen und Tilgung auch für diese Zeit richtig.")
        }
    }
}

struct Meldung: Error { let text: String }

extension View {
    /// Zahlen mit Komma: auf dem iPhone die Zifferntastatur.
    @ViewBuilder func zahlenfeld() -> some View {
        #if os(iOS)
        self.keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }
}

/// „Konto ohne Online-Zugang“ im Blatt „Bankzugang hinzufügen“: ein Kredit oder ein Konto, das von Hand geführt wird.
struct ManuellZugang: View {
    @Environment(Modell.self) private var m
    var schliessen: () -> Void

    @State private var kredit = true
    @State private var e = KreditEingabe()
    @State private var name = ""
    @State private var art = AccountKind.checking
    @State private var stand = ""

    static let arten: [(AccountKind, String)] = [
        (.checking, "Girokonto"), (.savings, "Sparkonto"), (.timeDeposit, "Festgeld"),
        (.buildingSavings, "Bausparvertrag"), (.creditCard, "Kreditkarte"), (.cash, "Bargeld"),
    ]

    private var bereit: Bool {
        kredit ? e.setup != nil : !name.trimmingCharacters(in: .whitespaces).isEmpty && (stand.isEmpty || Eingabe.cent(stand) != nil)
    }

    var body: some View {
        Picker("Art", selection: $kredit) {
            Text("Kredit").tag(true)
            Text("Konto").tag(false)
        }
        .pickerStyle(.segmented)
        if kredit {
            KreditFelder(e: $e, konto: nil)
        } else {
            TextField("Name", text: $name, prompt: Text("zum Beispiel Sparbuch"))
            Picker("Kontoart", selection: $art) {
                ForEach(Self.arten, id: \.0) { Text($0.1).tag($0.0) }
            }
            TextField("Anfangsstand", text: $stand, prompt: Text("in Euro, Schulden mit Minus"))
                .zahlenfeld()
            Text("Buchungen trägst Du danach im Konto von Hand ein.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Button(kredit ? "Kredit anlegen" : "Konto anlegen") {
            if kredit, let s = e.setup { m.kreditAnlegen(s) }
            else if !kredit { m.kontoManuellAnlegen(name: name.trimmingCharacters(in: .whitespaces), art: art, standCent: Eingabe.cent(stand) ?? 0) }
            schliessen()
        }
        .disabled(!bereit)
    }
}

/// Kopf über den Umsätzen eines von Hand geführten Kredits: Restschuld seit dem Stichtag, Fortschritt und die Raten.
struct ManuellKreditKopf: View {
    @Environment(Modell.self) private var m
    let konto: Account
    let kredit: ManualLoan
    @State private var aendern = false

    private func zeile(_ titel: String, _ wert: String) -> some View {
        LabeledContent(titel) { Text(wert).monospacedDigit() }
    }

    var body: some View {
        let s = kredit.status, w = konto.currency
        VStack(alignment: .leading, spacing: 6) {
            zeile("Restschuld", Format.betrag(s.remainingCents, w))
            if !s.asOfDate.isEmpty { zeile("Stand vom", Format.datum(s.asOfDate)) }
            if let o = kredit.setup.originalCents, o > 0 {
                zeile("Ursprüngliche Kreditsumme", Format.betrag(o, w))
                ProgressView(value: Double(max(0, o - s.remainingCents)), total: Double(o))
                zeile("Getilgt", "\(Int((Double(max(0, o - s.remainingCents)) / Double(o) * 100).rounded())) %")
            }
            if let z = kredit.setup.interestRatePpm { zeile("Zinssatz", Eingabe.prozent(z) + " %") }
            if let l = s.lastPaymentCents { zeile("Rate", Format.betrag(l, w)) }
            if let n = s.monthsLeft { zeile("Voraussichtlich noch", n == 1 ? "1 Monat" : "\(n) Monate") }
            Divider().padding(.vertical, 2)
            zeile("Stand am Stichtag \(Format.datum(kredit.setup.anchorDate))", Format.betrag(kredit.setup.anchorBalanceCents, w))
            zeile(s.paymentCount == 1 ? "1 Rate seit dem Stichtag" : "\(s.paymentCount) Raten seit dem Stichtag", Format.betrag(s.paidCents, w))
            if s.interestCents != 0 {
                zeile("davon Tilgung", Format.betrag(s.principalCents, w))
                zeile("davon Zinsen", Format.betrag(s.interestCents, w))
            }
            RatenAbschnitt(konto: konto)
            if kredit.setup.matchExpr.isEmpty {
                Text("Dieser Kredit erkennt keine Raten. Trage unter „Ändern“ ein, woran die Rate zu erkennen ist, oder setze dort von Zeit zu Zeit eine neue Restschuld.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Ändern …") { aendern = true }
            }
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .sheet(isPresented: $aendern) {
            KreditAendernBlatt(konto: konto, setup: kredit.setup, schliessen: { aendern = false })
        }
    }
}

/// „Kredit ändern“ eines Kredits ohne Online-Zugang; hält seine Eingaben selbst, damit „Sichern“
/// immer den aktuellen Stand der Felder sieht.
struct KreditAendernBlatt: View {
    @Environment(Modell.self) private var m
    let konto: Account
    let schliessen: () -> Void
    @State private var e: KreditEingabe
    @State private var zinsen: [ZinsZeile] = []
    /// Frühere Zinssätze ließen sich nicht lesen: nicht speichern, sonst wären sie gelöscht.
    @State private var zinsenFehlen = false
    /// Grund, wenn das Sichern scheiterte; das Blatt bleibt dann offen.
    @State private var meldung: String?

    init(konto: Account, setup: LoanSetup, schliessen: @escaping () -> Void) {
        self.konto = konto
        self.schliessen = schliessen
        _e = State(initialValue: KreditEingabe(setup))
    }

    /// Warum „Sichern“ nicht geht; nil, wenn alles passt.
    private var sperrgrund: String? {
        if zinsenFehlen { return "Die früheren Zinssätze ließen sich nicht lesen." }
        if let meldung { return meldung }
        if e.setup == nil { return "Name, Restschuld, Kreditsumme oder Zinssatz ist keine gültige Angabe." }
        if !ZinsZeile.gueltig(zinsen) { return "Ein früherer Zinssatz ist keine Zahl." }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Kredit ändern").font(.title2.weight(.semibold)).padding([.horizontal, .top], 20)
            Form {
                KreditFelder(e: $e, konto: konto.id)
                FruehereZinssaetze(zeilen: $zinsen)
            }
            .formStyle(.grouped)
            HStack {
                if let g = sperrgrund {
                    Text(g).font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Sichern") {
                    guard let s = e.setup else { return }
                    meldung = m.kreditAendern(konto.id, s, zinsen: ZinsZeile.perioden(zinsen))
                    if meldung == nil { schliessen() }
                }
                .keyboardShortcut(.defaultAction).disabled(sperrgrund != nil && meldung == nil)
            }
            .padding(20)
        }
        .macBreite(500)
        .onChange(of: e) { meldung = nil }
        .onChange(of: zinsen.map { "\($0.zins)|\(Eingabe.iso($0.bis))" }) { meldung = nil }
        .onAppear {
            let p = m.kreditZinssaetze(konto.id)
            zinsenFehlen = p == nil
            zinsen = (p ?? []).map(ZinsZeile.init)
        }
    }
}

/// Die Raten eines Kredits aus den zahlenden Konten: Anzahl seit Beginn, Summe, Tilgung und Zinsen.
struct RatenAbschnitt: View {
    @Environment(Modell.self) private var m
    let konto: Account
    /// Tilgung und Zinsen über alle Raten.
    var aufteilen = true

    private func zeile(_ titel: String, _ wert: String) -> some View {
        LabeledContent(titel) { Text(wert).monospacedDigit() }
    }

    var body: some View {
        let w = konto.currency
        if let h = m.kreditRaten(konto.id) {
            let anzahl = h.payments.filter { $0.amountCents > 0 }.count + h.assumedMonths.count
            Divider().padding(.vertical, 2)
            zeile("Raten seit \(Monate.lang(h.firstMonth))", "\(anzahl)")
            zeile("Gezahlt", Format.betrag(h.paidCents + h.assumedCents, w))
            if aufteilen, let t = h.principalCents, let z = h.interestCents {
                zeile("davon Tilgung", Format.betrag(t, w))
                zeile(h.computedMonths > 0 ? "davon Zinsen, teils berechnet" : "davon Zinsen", Format.betrag(z, w))
            }
            if aufteilen, h.extrasCents > 0 { zeile("Sondertilgungen", Format.betrag(h.extrasCents, w)) }
            if aufteilen, h.principalCents != nil, let x = h.extraPrincipalCents { zeile("Außerdem getilgt ohne Rate", Format.betrag(x, w)) }
            if aufteilen, h.computedMonths > 0, h.interestCents != nil {
                let monate = h.computedMonths == 1 ? "einem Monat" : "\(h.computedMonths) Monaten"
                Text("Zinsen in \(monate) aus Restschuld und Zinssatz berechnet, sonst aus dem Buchungstext der Bank."
                     + (h.extraPrincipalCents != nil && m.istBankKredit(konto) ? " Was ohne Rate getilgt wurde, ist darin nicht berücksichtigt; trägst Du es unter „Kreditangaben“ als Sondertilgung ein, stimmen die Zinsen genauer." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !h.assumedMonths.isEmpty {
                let n = h.assumedMonths.count
                Text("\(n == 1 ? "1 Rate" : "\(n) Raten") ohne erkennbare Buchung, als bezahlt angenommen: \(Monate.spannen(h.assumedMonths))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Zeile unter dem Kontokopf eines von Hand geführten Kontos: Buchung eintragen, Stand korrigieren.
struct ManuellZeile: View {
    @Environment(Modell.self) private var m
    let konto: Account
    @State private var buchen = false
    @State private var korrigieren = false
    @State private var ziel = ""

    var body: some View {
        HStack(spacing: 16) {
            Button { buchen = true } label: { Label("Buchung eintragen", systemImage: "plus") }
            Spacer()
            Button("Stand korrigieren …") { ziel = Eingabe.text(konto.balanceCents); korrigieren = true }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .sheet(isPresented: $buchen) { ManuelleBuchung(konto: konto) }
        .alert("Stand korrigieren", isPresented: $korrigieren) {
            TextField("Neuer Stand in Euro", text: $ziel)
            Button("Abbrechen", role: .cancel) {}
            Button("Korrigieren") { if let c = Eingabe.cent(ziel) { m.standKorrigieren(konto.id, c) } }
        } message: {
            Text("Der Unterschied zum jetzigen Stand wird als Buchung von heute eingetragen.")
        }
    }
}

/// Blatt für eine Buchung von Hand.
struct ManuelleBuchung: View {
    @Environment(Modell.self) private var m
    @Environment(\.dismiss) private var zu
    let konto: Account
    @State private var ausgang = true
    @State private var betrag = ""
    @State private var tag = Date()
    @State private var name = ""
    @State private var zweck = ""

    private var cent: Int64? {
        guard let c = Eingabe.cent(betrag), c != 0 else { return nil }
        return ausgang ? -abs(c) : abs(c)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Buchung eintragen").font(.title2.weight(.semibold)).padding([.horizontal, .top], 20)
            Form {
                Picker("Richtung", selection: $ausgang) {
                    Text("Ausgang").tag(true)
                    Text("Eingang").tag(false)
                }
                .pickerStyle(.segmented)
                TextField("Betrag", text: $betrag, prompt: Text("in Euro")).zahlenfeld()
                DatePicker("Datum", selection: $tag, displayedComponents: .date)
                TextField(ausgang ? "Empfänger" : "Auftraggeber", text: $name)
                TextField("Zweck", text: $zweck)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Abbrechen") { zu() }.keyboardShortcut(.cancelAction)
                Button("Eintragen") {
                    if let c = cent {
                        m.buchungSichern(konto.id, ManualBookingSetup(bookingDate: Eingabe.iso(tag), amountCents: c,
                                                                      counterparty: name.trimmingCharacters(in: .whitespaces),
                                                                      purpose: zweck.trimmingCharacters(in: .whitespaces),
                                                                      categoryId: nil, note: ""))
                    }
                    zu()
                }
                .keyboardShortcut(.defaultAction).disabled(cent == nil)
            }
            .padding(20)
        }
        .macBreite(460)
    }
}

/// Kopf über den Umsätzen eines Kredits von der Bank: Restschuld, Fortschritt und Tilgungsplan aus den eingetragenen Angaben.
struct BankKreditKopf: View {
    @Environment(Modell.self) private var m
    let konto: Account
    @State private var angaben = false

    private func zeile(_ titel: String, _ wert: String) -> some View {
        LabeledContent(titel) { Text(wert).monospacedDigit() }
    }

    var body: some View {
        let w = konto.currency
        let rest = max(0, -konto.balanceCents)
        let original = konto.initialBalanceCents.map { abs($0) }.flatMap { $0 > 0 ? $0 : nil }
        let c = m.kreditBedingungen(konto.id)
        let plan = m.kreditPlan(konto.id)
        VStack(alignment: .leading, spacing: 6) {
            zeile("Restschuld", Format.betrag(rest, w))
            if let o = original {
                zeile("Ursprüngliche Kreditsumme", Format.betrag(o, w))
                ProgressView(value: Double(max(0, o - rest)), total: Double(o))
                zeile("Getilgt", "\(Int((Double(max(0, o - rest)) / Double(o) * 100).rounded())) %")
            }
            if let z = c?.interestRatePpm { zeile("Zinssatz", Eingabe.prozent(z) + " %") }
            if let p = plan {
                zeile("Rate", Format.betrag(p.paymentCents, w))
                if let f = p.fixedUntil {
                    zeile("Zinsbindung bis", Format.datum(f))
                    if let r = p.balanceAtFixedEndCents { zeile("Restschuld am Ende der Zinsbindung", Format.betrag(r, w)) }
                }
                if let e = p.payoffDate { zeile("Voraussichtlich abbezahlt", Format.datum(e)) }
            } else if let f = c?.fixedUntil {
                zeile("Zinsbindung bis", Format.datum(f))
            }
            RatenAbschnitt(konto: konto)
            HStack {
                Spacer()
                Button("Kreditangaben …") { angaben = true }
            }
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .sheet(isPresented: $angaben) {
            BankKreditAngaben(konto: konto, schliessen: { angaben = false })
        }
    }
}

/// Eintragen von ursprünglicher Summe, Zinssatz, Rate oder Tilgung und Zinsbindung eines Bankkredits.
struct BankKreditAngaben: View {
    @Environment(Modell.self) private var m
    let konto: Account
    let schliessen: () -> Void
    @State private var original = ""
    @State private var zins = ""
    @State private var rate = ""
    @State private var tilgung = ""
    @State private var mitBindung = false
    @State private var bindung = Date()
    @State private var suche = ""
    @State private var sonder: [SonderZeile] = []
    @State private var zinsen: [ZinsZeile] = []
    /// Sondertilgungen, frühere Zinssätze oder Suchbegriff ließen sich nicht lesen: nicht speichern, sonst wären sie gelöscht.
    @State private var unvollstaendig = false
    /// Grund, wenn das Sichern scheiterte; das Blatt bleibt dann offen.
    @State private var meldung: String?

    struct SonderZeile: Identifiable {
        let id = UUID()
        var tag = Date()
        var betrag = ""
    }

    private var gueltig: Bool {
        (original.isEmpty || Eingabe.cent(original) != nil) && (zins.isEmpty || Eingabe.ppm(zins) != nil)
            && (rate.isEmpty || Eingabe.cent(rate) != nil) && (tilgung.isEmpty || Eingabe.ppm(tilgung) != nil)
            && sonder.allSatisfy { (Eingabe.cent($0.betrag) ?? 0) != 0 } && ZinsZeile.gueltig(zinsen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Kreditangaben").font(.title2.weight(.semibold)).padding([.horizontal, .top], 20)
            Form {
                TextField("Ursprüngliche Kreditsumme", text: $original, prompt: Text("freiwillig"))
                TextField("Zinssatz in %", text: $zins)
                TextField("Monatliche Rate", text: $rate)
                    .onChange(of: rate) { if !rate.isEmpty { tilgung = "" } }
                TextField("Oder anfängliche Tilgung in %", text: $tilgung)
                    .onChange(of: tilgung) { if !tilgung.isEmpty { rate = "" } }
                Toggle("Zinsbindung", isOn: $mitBindung)
                if mitBindung { DatePicker("bis", selection: $bindung, displayedComponents: .date) }
                FruehereZinssaetze(zeilen: $zinsen)
                Section {
                    TextField("Suchbegriff für die Rate", text: $suche, prompt: Text("z. B. die Darlehensnummer"))
                } footer: {
                    Text("Raten, die von einem anderen Konto abgehen und diesen Begriff enthalten, gehören dann zu diesem Kredit. Monate ohne erkennbare Rate gelten als bezahlt.")
                }
                Section {
                    ForEach($sonder) { $z in
                        HStack {
                            DatePicker("Sondertilgung am", selection: $z.tag, displayedComponents: .date)
                            TextField("Betrag", text: $z.betrag, prompt: Text("Betrag")).zahlenfeld()
                                .multilineTextAlignment(.trailing).frame(maxWidth: 110)
                            Button { sonder.removeAll { $0.id == z.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    Button("Sondertilgung hinzufügen") { sonder.append(SonderZeile()) }
                } header: {
                    Text("Sondertilgungen")
                } footer: {
                    Text("Was zusätzlich zu den Raten getilgt wurde. Damit rechnet GroupBanking die Zinsen genauer; die Restschuld kommt weiter von der Bank.")
                }
            }
            .formStyle(.grouped)
            HStack {
                if unvollstaendig {
                    Text("Die gespeicherten Angaben ließen sich nicht vollständig lesen.").font(.caption).foregroundStyle(.orange)
                } else if let meldung {
                    Text(meldung).font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Sichern") {
                    let r = Eingabe.cent(rate).map { abs($0) }
                    let c = LoanConditions(interestRatePpm: Eingabe.ppm(zins),
                                           repaymentRatePpm: r == nil ? Eingabe.ppm(tilgung) : nil,
                                           paymentCents: r,
                                           fixedUntil: mitBindung ? Eingabe.iso(bindung) : nil)
                    meldung = m.kreditAngabenSetzen(konto.id, original: Eingabe.cent(original).map { abs($0) }, c,
                                          suche: suche.trimmingCharacters(in: .whitespaces),
                                          sonder: sonder.compactMap { z in
                                              Eingabe.cent(z.betrag).map { LoanExtraPayment(date: Eingabe.iso(z.tag), amountCents: abs($0)) }
                                          },
                                          zinsen: ZinsZeile.perioden(zinsen))
                    if meldung == nil { schliessen() }
                }
                .keyboardShortcut(.defaultAction).disabled(!gueltig || unvollstaendig)
            }
            .padding(20)
        }
        .macBreite(460)
        .onAppear {
            if let o = konto.initialBalanceCents, o != 0 { original = Eingabe.text(abs(o)) }
            guard let s = m.kreditRatenSuche(konto.id), let e = m.kreditSondertilgungen(konto.id),
                  let p = m.kreditZinssaetze(konto.id), let c = m.kreditBedingungen(konto.id) else {
                unvollstaendig = true
                return
            }
            suche = s
            sonder = e.map { SonderZeile(tag: Eingabe.datum($0.date) ?? Date(), betrag: Eingabe.text($0.amountCents)) }
            zinsen = p.map(ZinsZeile.init)
            if let z = c.interestRatePpm { zins = Eingabe.prozent(z) }
            if let p = c.paymentCents { rate = Eingabe.text(p) }
            if let t = c.repaymentRatePpm { tilgung = Eingabe.prozent(t) }
            if let f = c.fixedUntil, let d = Eingabe.datum(f) { mitBindung = true; bindung = d }
        }
    }
}

/// Monate der Form JJJJ-MM für die Ratenübersicht.
enum Monate {
    private static func datum(_ m: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = "yyyy-MM"
        return f.date(from: m)
    }

    private static func text(_ m: String, _ format: String) -> String {
        guard let d = datum(m) else { return m }
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.dateFormat = format
        return f.string(from: d)
    }

    /// „Januar 2020“
    static func lang(_ m: String) -> String { text(m, "LLLL yyyy") }

    private static func folgt(_ a: String, _ b: String) -> Bool {
        guard let x = datum(a), let y = datum(b),
              let n = Calendar(identifier: .gregorian).date(byAdding: .month, value: 1, to: x) else { return false }
        return n == y
    }

    /// Aufeinanderfolgende Monate zusammengefasst: „Juni bis Aug. 2020, Feb. bis Apr. 2022“.
    static func spannen(_ monate: [String]) -> String {
        var teile: [(String, String)] = []
        for m in monate {
            if let l = teile.last, folgt(l.1, m) { teile[teile.count - 1].1 = m } else { teile.append((m, m)) }
        }
        return teile.map { a, b in
            if a == b { return text(a, "LLL yyyy") }
            if a.prefix(4) == b.prefix(4) { return "\(text(a, "LLL")) bis \(text(b, "LLL yyyy"))" }
            return "\(text(a, "LLL yyyy")) bis \(text(b, "LLL yyyy"))"
        }.joined(separator: ", ")
    }
}
