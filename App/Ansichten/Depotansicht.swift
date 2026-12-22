import SwiftUI
import GiroCrabCore

/// Positionen eines Depots, wie der Kern sie beim Abruf ablegt. Depotumsätze gibt es per FinTS nicht.
struct DepotPositionen: View {
    @Environment(Modell.self) private var m
    let konto: Account
    @State private var gewaehlt: Position?

    struct Position: Identifiable {
        let h: Holding
        var id: String { h.isin + "|" + h.wkn + "|" + h.custodyType + "|" + h.name }
    }

    var body: some View {
        let liste = m.positionen(konto).map(Position.init)
        List {
            ForEach(liste) { p in
                Button { gewaehlt = p } label: { PositionsZeile(h: p.h, waehrung: konto.currency) }
                    .buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
        .overlay {
            if liste.isEmpty {
                ContentUnavailableView("Keine Positionen", systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text("Nach dem nächsten Abruf stehen hier die Wertpapiere des Depots."))
            }
        }
        .sheet(item: $gewaehlt) { p in
            PositionsDetails(h: p.h, waehrung: konto.currency) { gewaehlt = nil }
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                #endif
        }
    }
}

enum Depot {
    static func stueck(_ menge: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.numberStyle = .decimal
        // Kleine Bestände (Kryptowerte) brauchen mehr Stellen, sonst steht dort 0.
        f.maximumFractionDigits = abs(menge) < 1 ? 8 : 4
        return f.string(from: NSNumber(value: menge)) ?? "\(menge)"
    }

    static func prozent(_ p: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.positivePrefix = "+"
        return (f.string(from: NSNumber(value: p)) ?? "\(p)") + " %"
    }

    static func mitVorzeichen(_ cents: Int64, _ waehrung: String) -> String {
        (cents > 0 ? "+" : "") + Format.betrag(cents, waehrung)
    }

    static func farbe(_ cents: Int64) -> Color { cents < 0 ? .minus : cents > 0 ? .plus : .secondary }
}

struct PositionsZeile: View {
    let h: Holding
    let waehrung: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(h.name.isEmpty ? (h.isin.isEmpty ? h.wkn : h.isin) : h.name).lineLimit(2)
                Text("\(Depot.stueck(h.quantity)) × \(Format.betrag(h.currentPriceCents, waehrung))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.betrag(h.valueCents, waehrung)).fontWeight(.medium).monospacedDigit()
                if let d = h.profitLossPrevDayCents {
                    Text([Depot.mitVorzeichen(d, waehrung), h.profitLossPrevDayRel.map(Depot.prozent)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).monospacedDigit().foregroundStyle(Depot.farbe(d))
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct PositionsDetails: View {
    let h: Holding
    let waehrung: String
    let schliessen: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Wert", value: Format.betrag(h.valueCents, waehrung))
                    LabeledContent("Stückzahl", value: Depot.stueck(h.quantity))
                    LabeledContent("Kurs", value: Format.betrag(h.currentPriceCents, waehrung))
                    if !h.currency.isEmpty, h.currency != waehrung, let n = h.nativePriceCents {
                        LabeledContent("Kurs in \(h.currency)", value: Format.betrag(n, h.currency))
                    }
                }
                if let d = h.profitLossPrevDayCents {
                    Section("Zum Vortag") {
                        LabeledContent("Veränderung") { Text(Depot.mitVorzeichen(d, waehrung)).foregroundStyle(Depot.farbe(d)) }
                        if let r = h.profitLossPrevDayRel { LabeledContent("in Prozent", value: Depot.prozent(r)) }
                        if let k = h.prevDayPriceCents { LabeledContent("Kurs am Vortag", value: Format.betrag(k, waehrung)) }
                    }
                }
                Section("Zum Kaufkurs") {
                    if h.purchasePriceCents > 0 {
                        LabeledContent("Kaufkurs", value: Format.betrag(h.purchasePriceCents, waehrung))
                        let gv = h.profitLossPurchaseCents ?? h.valueCents - Int64((Double(h.purchasePriceCents) * h.quantity).rounded())
                        LabeledContent("Gewinn oder Verlust") { Text(Depot.mitVorzeichen(gv, waehrung)).foregroundStyle(Depot.farbe(gv)) }
                        if let r = h.profitLossPurchaseRel { LabeledContent("in Prozent", value: Depot.prozent(r)) }
                    } else {
                        Text("Die Bank liefert keinen Kaufkurs.").foregroundStyle(.secondary)
                    }
                }
                Section {
                    if !h.isin.isEmpty { LabeledContent("ISIN", value: h.isin) }
                    if !h.wkn.isEmpty { LabeledContent("WKN", value: h.wkn) }
                    if !h.custodyType.isEmpty { LabeledContent("Verwahrart", value: h.custodyType) }
                }
            }
            .formStyle(.grouped)
            .textSelection(.enabled)
            .navigationTitle(h.name.isEmpty ? "Position" : h.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig", action: schliessen) } }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 440)
        #endif
    }
}
