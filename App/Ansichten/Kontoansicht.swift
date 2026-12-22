import SwiftUI
import GiroCrabCore

struct Kontoansicht: View {
    @Environment(Modell.self) private var m
    @FocusState private var listeImFokus: Bool
    let konto: Account

    /// Vormerkungen stehen vorn in der Liste (das Modell ordnet sie beim Laden).
    private var vorgemerkt: ArraySlice<Booking> { m.buchungen.prefix(while: \.isPending) }
    /// Kreditkarte per FinTS (Miles & More): Der Saldo der Bank enthält die Vormerkungen schon (16.12.2026 gegen die Bank-App geprüft).
    private var vormerkTitel: String { konto.kind == .creditCard && konto.connector == .finTsGeneric ? "davon vorgemerkt" : "Vormerkungen" }
    var body: some View {
        @Bindable var m = m
        VStack(spacing: 0) {
            kopf
            Divider()
            if konto.kind != .brokerage, m.nurUngelesene || m.ungelesen[konto.id] != nil {
                ungeleseneZeile
                Divider()
            }
            if m.manuell.contains(konto.id), m.kredite[konto.id] == nil, !Modell.istDemo {
                ManuellZeile(konto: konto)
                Divider()
            }
            if m.istBankKredit(konto), !m.globaleSuche {
                BankKreditKopf(konto: konto)
                Divider()
            }
            if let kredit = m.kredite[konto.id], !m.globaleSuche {
                ManuellKreditKopf(konto: konto, kredit: kredit)
                Divider()
            }
            // Die Suche über alle Konten zeigt immer Umsätze, auch wenn ein Depot gewählt ist.
            if konto.kind == .brokerage, !m.globaleSuche {
                DepotPositionen(konto: konto)
            } else {
            BuchungsListe {
                // Ohne Tagesbänder: Das Datum steht in jeder Zeile. Vormerkungen zuerst.
                ForEach(m.buchungen, id: \.id) { BuchungsZeile(buchung: $0).tag($0.id) }
                MehrLaden()
            }
            .umsatzListe()
            #if os(iOS)
            .listSectionSpacing(0)
            .environment(\.defaultMinListHeaderHeight, 0)
            .contentMargins(.top, 0, for: .scrollContent)
            #endif
            #if os(macOS)
            .focused($listeImFokus)
            .onAppear { listeImFokus = true }
            #endif
            .overlay {
                if m.buchungen.isEmpty {
                    ContentUnavailableView(m.nurUngelesene && m.suche.isEmpty ? "Keine ungelesenen Umsätze" : m.suche.isEmpty ? "Keine Umsätze" : (m.globaleSuche ? "In keinem Konto gefunden" : "In diesem Konto nichts gefunden"),
                                           systemImage: "list.bullet.rectangle")
                }
            }
            }
        }
        #if os(macOS)
        .navigationTitle(konto.name)
        #else
        .navigationTitle("")
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $m.suche, prompt: "Suche nach Umsätzen …")
        // Wie in Apple Mail: unten links der Filter (nur ungelesene), daneben die Suche.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { m.listeExportieren() } label: { Label("Umsätze exportieren", systemImage: "square.and.arrow.up") }
                    .disabled(m.buchungen.isEmpty)
            }
            ToolbarItem(placement: .bottomBar) {
                Button { m.nurUngelesene.toggle() } label: {
                    Label(m.nurUngelesene ? "Filter aus" : "Nur ungelesene",
                          systemImage: m.nurUngelesene ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                }
                .tint(m.nurUngelesene ? Color.accentColor : .primary)
            }
            ToolbarItem(placement: .bottomBar) {
                Button { m.ueberweisungOffen = true } label: { Label("Überweisen", systemImage: "arrow.up.right") }
            }
            ToolbarSpacer(.fixed, placement: .bottomBar)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            // „Alle gelesen“ unten rechts, unter dem Daumen (18.12.2026); nur bei Ungelesenen.
            if m.ungelesen[konto.id] != nil {
                ToolbarSpacer(.fixed, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { AlleGelesenLeiste { m.alleGelesen(konto.id) } }
            }
        }
        .refreshable { m.kontoAbrufen(konto) }
        .onAppear { m.sucheUeberall = false }
        .onDisappear { m.suche = "" }
        #endif
        .einzelheiten(m)
    }

    /// Zeile über der Liste: Zahl der ungelesenen Umsätze, Filter und „Alle gelesen“.
    private var ungeleseneZeile: some View {
        let n = m.ungelesen[konto.id] ?? 0
        return HStack(spacing: 12) {
            Circle().fill(Color.accentColor).frame(width: 8, height: 8)
            #if os(iOS)
            Text(n == 0 ? "Keine ungelesen" : "\(n) ungelesen")
            #else
            Text(n == 0 ? "Keine ungelesenen Umsätze" : n == 1 ? "1 ungelesener Umsatz" : "\(n) ungelesene Umsätze")
            #endif
            #if os(iOS)
            if m.nurUngelesene { Text("· gefiltert").foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            #else
            Spacer(minLength: 8)
            Button(m.nurUngelesene ? "Alle zeigen" : "Nur ungelesene") { m.nurUngelesene.toggle() }
            #endif
            #if os(macOS)
            if n > 0 { AlleGelesenKnopf { m.alleGelesen(konto.id) } }
            #endif
        }
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(.borderless)
        #if os(iOS)
        .font(.subheadline)
        #else
        .font(.callout)
        #endif
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }

    #if os(iOS)
    private var kopf: some View {
        HStack(alignment: .center, spacing: 10) {
            LogoKreis(art: .konto(konto), text: konto.bankName.isEmpty ? konto.name : konto.bankName,
                      farbe: Color(hex: konto.colorHex) ?? .accentColor, groesse: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(konto.name).font(.headline).lineLimit(1)
                Text(Format.kontoKennung(konto.bankName, konto.iban, konto.accountNumber))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Format.betrag(konto.balanceCents, konto.currency))
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(konto.balanceCents < 0 ? Color.minus : .primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Group {
                    if !vorgemerkt.isEmpty {
                        Text("\(vormerkTitel) \(Format.betrag(vorgemerkt.reduce(0) { $0 + $1.amountCents }, konto.currency))")
                    } else if !konto.balanceDate.isEmpty {
                        Text("Stand \(Format.datum(konto.balanceDate))")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .contextMenu {
            if !konto.iban.isEmpty {
                Button("IBAN kopieren") { Plattform.kopieren(m.ibanRoh(konto)) }
                Button("Alle Daten kopieren") { Plattform.kopieren(m.kontodaten(konto)) }
            }
        }
    }
    #else
    private var kopf: some View {
        HStack(alignment: .top, spacing: 14) {
            LogoKreis(art: .konto(konto),
                      text: konto.bankName.isEmpty ? konto.name : konto.bankName,
                      farbe: Color(hex: konto.colorHex) ?? .accentColor, groesse: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(konto.name).font(.title2.weight(.semibold))
                Text(Format.kontoKennung(konto.bankName, konto.iban, konto.accountNumber))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(Format.betrag(konto.balanceCents, konto.currency))
                    .font(.largeTitle.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(konto.balanceCents < 0 ? Color.minus : .primary)
                if !vorgemerkt.isEmpty {
                    Text("\(vormerkTitel) \(Format.betrag(vorgemerkt.reduce(0) { $0 + $1.amountCents }, konto.currency))")
                        .foregroundStyle(.secondary)
                }
                if !konto.balanceDate.isEmpty {
                    Text("Stand \(Format.datum(konto.balanceDate))")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(20)
        .contentShape(Rectangle())
        .contextMenu {
            if !konto.iban.isEmpty {
                Button("IBAN kopieren") { Plattform.kopieren(m.ibanRoh(konto)) }
                Button("Alle Daten kopieren") { Plattform.kopieren(m.kontodaten(konto)) }
            }
        }
    }
    #endif
}

struct BuchungsZeile: View {
    @Environment(Logos.self) private var logos
    @Environment(Modell.self) private var m
    /// Gewählte Zeile (Mac): neutraler grauer Grund, Schrift und Betrag behalten ihre Farbe.
    private var gewaehlt: Bool { m.gewaehlteBuchung == buchung.id }
    let buchung: Booking

    private var name: String {
        if let n = m.einzugName(buchung) { return n }
        if let u = m.paypalUmrechnung[buchung.id] { return u.name }
        if !buchung.merchantName.isEmpty { return buchung.merchantName }
        if !buchung.counterparty.isEmpty { return buchung.counterparty }
        return buchung.bookingText
    }
    /// Zweck für die Liste; bei Vormerkungen ohne das vorangestellte „Vorgemerkt“ der Bank (steht schon im Abschnitt).
    private var zweck: String {
        if let f = m.paypalEinzugFuer[buchung.id], !f.isEmpty { return "für " + f }
        if let u = m.paypalUmrechnung[buchung.id] { return u.dazu }
        let z = Format.listenzweck(buchung.cleanPurpose.isEmpty ? buchung.purpose : buchung.cleanPurpose)
        guard buchung.isPending, z.lowercased().hasPrefix("vorgemerkt") else { return z }
        return String(z.dropFirst("vorgemerkt".count)).trimmingCharacters(in: CharacterSet(charactersIn: " :,-·"))
    }

    /// Datumszeile über dem Namen: Buchungstag, bei Vormerkungen der Tag des Umsatzes; frühere Jahre mit Jahr.
    private var datum: String {
        let tag = String(buchung.bookingDate.prefix(10)), wert = String(buchung.valueDate.prefix(10))
        let d = buchung.isPending && !wert.isEmpty ? wert : tag
        let jahr = String(d.prefix(4)), heuer = String(Calendar.current.component(.year, from: Date()))
        return jahr == heuer ? Format.listendatum(d) : "\(Format.kurzdatum(d)) \(jahr)"
    }

    private var unterzeile: String {
        var teile: [String] = []
        if !zweck.isEmpty { teile.append(zweck) }
        if let g = m.stripeGebuehr[buchung.id] {
            teile.append("\(Format.betrag(buchung.amountCents, buchung.currency)) abzüglich \(Format.betrag(-g.amountCents, g.currency)) Gebühr")
        }
        return teile.joined(separator: " · ")
    }

    #if os(iOS)
    private static let logo: CGFloat = 34, punkt: CGFloat = 9
    private static let rand = EdgeInsets(top: 11, leading: 38, bottom: 11, trailing: 20)
    private static let zweitschrift = Font.subheadline
    #else
    private static let logo: CGFloat = 26, punkt: CGFloat = 8
    private static let rand = EdgeInsets(top: 7, leading: 38, bottom: 7, trailing: 20)
    private static let zweitschrift = Font.callout
    #endif

    /// Auf beiden Geräten wie in Apple Mail: zwei Zeilen, oben Name und Betrag halbfett, darunter der Zweck.
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // In kontoübergreifenden Listen (Ungelesene, Suche über alle Konten) steht links das Banklogo.
            if m.kontoInZeile, let k = m.konto(buchung.accountId) {
                LogoKreis(art: .konto(k), text: k.bankName.isEmpty ? k.name : k.bankName,
                          farbe: Color(hex: k.colorHex) ?? .accentColor, groesse: Self.logo)
            } else if logos.haendler {
                LogoKreis(art: .haendler(buchung.merchantDomain),
                          text: name, farbe: Color(hex: buchung.merchantHexColor) ?? .gray, groesse: Self.logo)
            }
            VStack(alignment: .leading, spacing: 2) {
                // Zeile 1: Datum, rechts das Konto in kontoübergreifenden Listen. Zeile 2: wer und wie viel. Zeile 3: Zweck.
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if buchung.isPending { Image(systemName: "clock").foregroundStyle(Color.vorgemerkt) }
                    Text(datum)
                    Spacer(minLength: 8)
                    if m.kontoInZeile { Text(buchung.accountName).lineLimit(1) }
                }
                .font(Self.zweitschrift).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(name).font(.body.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(Format.betrag(m.zeilenbetrag(buchung), buchung.currency))
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(m.zeilenbetrag(buchung) < 0 ? Color.minus : Color.plus)
                        .layoutPriority(1)
                }
                if !unterzeile.isEmpty {
                    Text(unterzeile).font(Self.zweitschrift).lineLimit(1)
                }
            }
        }
        // Punkt für ungelesen im Rand links, senkrecht mittig vor der Zeile (seit 22.12.2026; vorher wie in Apple Mail
        // neben der Datumszeile). Text und Trennlinie beginnen bei allen Zeilen an derselben Stelle.
        .overlay(alignment: .leading) {
            Circle().fill(Color.accentColor).frame(width: Self.punkt, height: Self.punkt).offset(x: -18).opacity(buchung.checked ? 0 : 1)
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowInsets(Self.rand)
        .contentShape(Rectangle())
        .contextMenu { gelesenMenue }
        .onTapGesture { m.gewaehlteBuchung = buchung.id }
        #if os(macOS)
        .listRowBackground(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(gewaehlt ? Color.auswahl : .clear).padding(.horizontal, 8))
        #endif
        #if os(iOS)
        .swipeActions(edge: .leading) {
            Button(buchung.checked ? "Ungelesen" : "Gelesen") { m.gelesenSetzen([buchung.id], !buchung.checked) }.tint(.accentColor)
        }
        #endif
    }

    @ViewBuilder private var gelesenMenue: some View {
        if buchung.checked { Button("Als ungelesen markieren") { m.gelesenSetzen([buchung.id], false) } }
        else { Button("Als gelesen markieren") { m.gelesenSetzen([buchung.id], true) } }
        if m.kannZurueckueberweisen(buchung) {
            Divider()
            Button("Zurücküberweisung") { m.zurueckueberweisen(buchung) }
        }
    }
}

/// Einzelheiten einer Buchung in der rechten Spalte (wie bei Outbank), nur lesend.
struct BuchungsDetails: View {
    @Environment(Modell.self) private var m
    let buchung: Booking
    @State private var loeschenFragen = false

    private var felder: [(String, String)] {
        let b = buchung
        var f: [(String, String)] = []
        func dazu(_ titel: String, _ wert: String) { if !wert.trimmingCharacters(in: .whitespaces).isEmpty { f.append((titel, wert)) } }
        dazu(b.amountCents < 0 ? "Empfänger" : "Auftraggeber", b.counterparty)
        if b.merchantName != b.counterparty { dazu("Händler", b.merchantName) }
        dazu("Zweck", b.purpose)
        if let g = m.stripeGebuehr[b.id] {
            dazu("Bruttobetrag", Format.betrag(b.amountCents, b.currency))
            dazu(g.externalId.hasPrefix("sumup:") ? "SumUp-Gebühr" : "Stripe-Gebühr", Format.betrag(g.amountCents, g.currency))
        }
        dazu("Konto", b.accountName)
        if let saldo = m.saldoDanach[b.id] { dazu("Kontostand danach", Format.betrag(saldo, b.currency)) }
        dazu("Datum", Format.datum(b.bookingDate))
        dazu("Valuta", Format.datum(b.valueDate))
        dazu("IBAN", b.counterpartyIban)
        dazu("Buchungstext", b.bookingText)
        dazu("Mandatsreferenz", b.mandateId)
        dazu("Gläubiger-ID", b.creditorId)
        dazu("End-to-End-Referenz", b.endToEndId)
        dazu("Notiz", b.note)
        return f
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer()
                    Text(Format.betrag(m.zeilenbetrag(buchung), buchung.currency))
                        .font(.system(size: 30, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(m.zeilenbetrag(buchung) < 0 ? Color.minus : Color.plus)
                    Spacer()
                }
                if buchung.isPending {
                    Label("Vorgemerkt, noch nicht gebucht", systemImage: "clock")
                        .font(.callout).foregroundStyle(Color.vorgemerkt)
                        .frame(maxWidth: .infinity)
                }
                Divider()
                ForEach(felder, id: \.0) { titel, wert in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(titel.uppercased()).font(.caption).foregroundStyle(.secondary)
                        Text(wert).textSelection(.enabled)
                    }
                }
                // Jede Buchung lässt sich löschen, etwa eine doppelte aus einem Import.
                Divider()
                Button("Buchung löschen", role: .destructive) { loeschenFragen = true }
                    .confirmationDialog("Buchung löschen?", isPresented: $loeschenFragen, titleVisibility: .visible) {
                        Button("Löschen", role: .destructive) { m.buchungLoeschen(buchung.id) }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        if !m.manuell.contains(buchung.accountId) {
                            Text("Liefert die Bank diese Buchung beim nächsten Abruf noch einmal, kommt sie zurück.")
                        }
                    }
            }
            .padding(18)
        }
        #if os(macOS)
        .toolbar {
            ToolbarItem {
                Button { m.gewaehlteBuchung = nil } label: { Label("Schließen", systemImage: "xmark") }
                    .help("Einzelheiten schließen")
            }
        }
        #else
        .navigationTitle("Einzelheiten")
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Alle ungelesenen Umsätze über alle Konten.
struct UngeleseneAnsicht: View {
    @Environment(Modell.self) private var m

    var body: some View {
        @Bindable var m = m
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    #if os(macOS)
                    Text("Ungelesene Umsätze").font(.title2.weight(.semibold))
                    #endif
                    Text(m.ungelesenGesamt == 1 ? "1 Umsatz in allen Konten" : "\(m.ungelesenGesamt) Umsätze in allen Konten")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(Format.betrag(m.ungelesenSumme))
                    .font(.title2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(m.ungelesenSumme < 0 ? Color.minus : Color.plus)
                #if os(macOS)
                if m.ungelesenGesamt > 0 { AlleGelesenKnopf { m.alleGelesen(nil) } }
                #endif
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            BuchungsListe {
                ForEach(m.buchungen, id: \.id) { BuchungsZeile(buchung: $0).tag($0.id) }
                MehrLaden()
            }
            .umsatzListe()
            #if os(iOS)
            .listSectionSpacing(0)
            .environment(\.defaultMinListHeaderHeight, 0)
            .contentMargins(.top, 0, for: .scrollContent)
            #endif
            .overlay {
                if m.buchungen.isEmpty { ContentUnavailableView("Keine ungelesenen Umsätze", systemImage: "checkmark.circle") }
            }
        }
        .navigationTitle("Ungelesene Umsätze")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if m.ungelesenGesamt > 0 {
                // Allein in der Leiste stünde der Knopf mittig; der Abstand schiebt ihn nach rechts wie in der Kontoansicht.
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { AlleGelesenLeiste { m.alleGelesen(nil) } }
            }
        }
        .refreshable { m.alleAbrufen() }
        #endif
        .einzelheiten(m)
    }
}

/// Umsatzliste. Mac: eigene graue Auswahl statt der blauen des Systems, Pfeiltasten gehen durch die Buchungen.
struct BuchungsListe<Inhalt: View>: View {
    @Environment(Modell.self) private var m
    @ViewBuilder var inhalt: () -> Inhalt
    var body: some View {
        #if os(macOS)
        ScrollViewReader { rolle in
            List { inhalt() }
                .focusable()
                .focusEffectDisabled()
                .background(Tastenfaenger())
                .onChange(of: m.gewaehlteBuchung) { _, id in if let id { rolle.scrollTo(id) } }
        }
        #else
        @Bindable var m = m
        List(selection: $m.gewaehlteBuchung) { inhalt() }
        #endif
    }
}

#if os(macOS)
/// Pfeiltasten und Escape für das Hauptfenster, unabhängig davon, wo der Tastaturfokus liegt.
/// Textfelder (Suche) und Blätter behalten ihre Tasten.
struct Tastenfaenger: NSViewRepresentable {
    final class Sicht: NSView {
        var waechter: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = waechter { NSEvent.removeMonitor(w); waechter = nil }
            guard window != nil else { return }
            waechter = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let fenster = self?.window, e.window === fenster, fenster.attachedSheet == nil,
                      !(fenster.firstResponder is NSText),
                      e.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return e }
                let m = Kern.modell
                switch e.keyCode {
                case 125: m.buchungWeiter(1); return nil
                case 126: m.buchungWeiter(-1); return nil
                case 53 where m.gewaehlteBuchung != nil: m.gewaehlteBuchung = nil; return nil
                default: return e
                }
            }
        }
        deinit { if let w = waechter { NSEvent.removeMonitor(w) } }
    }
    func makeNSView(context: Context) -> Sicht { Sicht() }
    func updateNSView(_ v: Sicht, context: Context) {}
}
#endif

extension Color {
    /// Auswahl in Seitenleiste und Umsatzliste: neutral, verträgt sich mit jeder Gruppenfarbe; dunkler als das Tagesband.
    static let auswahl = Color.primary.opacity(0.13)
}

/// Kopf eines Tages in der Umsatzliste; auf dem iPhone mit Linie darunter.
extension View {
    /// Umsatzliste: auf dem Mac mit eingerückter, abgerundeter Auswahl wie in Apple Mail.
    @ViewBuilder func umsatzListe() -> some View {
        #if os(macOS)
        listStyle(.inset)
        #else
        listStyle(.plain)
        #endif
    }
    /// Einzelheiten der gewählten Buchung: auf dem Mac als Spalte rechts, auf dem iPhone als eigene Seite.
    @ViewBuilder func einzelheiten(_ m: Modell) -> some View {
        let offen = Binding(get: { m.gewaehlteBuchung != nil }, set: { if !$0 { m.gewaehlteBuchung = nil } })
        #if os(macOS)
        inspector(isPresented: offen) {
            Group {
                if let b = m.buchungImDetail { BuchungsDetails(buchung: b) } else { Color.clear }
            }
            .inspectorColumnWidth(min: 280, ideal: 330, max: 440)
        }
        #else
        // Eigene Seite statt Blatt von unten (19.12.2026); das Blatt steht in der Marke einzelheiten-als-blatt.
        navigationDestination(isPresented: offen) {
            Group {
                if let b = m.buchungImDetail { BuchungsDetails(buchung: b) } else { Color.clear }
            }
        }
        #endif
    }
}

/// Dasselbe für die untere Leiste auf dem iPhone.
struct AlleGelesenLeiste: View {
    let aktion: () -> Void
    var body: some View {
        Button(action: aktion) {
            // Zwei Haken übereinandergeschoben, so schmal wie ein einzelnes Symbol der Leiste.
            ZStack {
                Image(systemName: "checkmark").offset(x: -3.5)
                Image(systemName: "checkmark").offset(x: 3.5)
            }
            .font(.footnote.weight(.bold))
            .frame(width: 22, height: 22)
        }
        .accessibilityLabel("Alle als gelesen markieren")
    }
}

/// „Alle als gelesen markieren“: zwei kleine blaue Haken (zwei Systemsymbole nebeneinander).
struct AlleGelesenKnopf: View {
    let aktion: () -> Void
    var body: some View {
        Button(action: aktion) {
            HStack(spacing: -5) {
                Image(systemName: "checkmark")
                Image(systemName: "checkmark")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Alle als gelesen markieren")
        .help("Alle als gelesen markieren")
    }
}

/// Letzte Zeile der Liste: Sobald sie sichtbar wird, lädt die nächste Seite.
struct MehrLaden: View {
    @Environment(Modell.self) private var m
    var body: some View {
        if m.mehrDa {
            HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                .onAppear { m.mehrLaden() }
                .listRowSeparator(.hidden)
        }
    }
}
