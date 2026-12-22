import SwiftUI
import GiroCrabCore

struct ZugangBlatt: View {
    @Environment(Modell.self) private var m
    var schliessen: () -> Void = {}

    @State private var vorlage = ""          // id einer FinTS-Vorlage, leer = Bankleitzahl
    @State private var blz = ""
    @State private var name = ""
    @State private var anmeldename = ""
    @State private var geraet = ""
    @State private var pin = ""
    @State private var clientId = ""
    @State private var speichern = true

    private let vorlagen = fintsPresets()
    private var gewaehlt: FinTsPreset? { vorlagen.first { $0.id == vorlage } }
    /// Feld für Bankleitzahl oder IBAN: bei „Andere Bank“ und bei Vorlagen ohne feste Bankleitzahl.
    private var blzNoetig: Bool { !hanseatic && !paypal && !paypalDirekt && !schluessel && !manuell && (gewaehlt.map { $0.blz.isEmpty } ?? true) }
    /// Hanseatic Bank (GenialCard): eigener Konnektor des Kerns, kein FinTS.
    private static let hanseaticTag = "konnektor:hanseatic"
    private var hanseatic: Bool { vorlage == Self.hanseaticTag }
    /// PayPal: über Enable Banking (PSD2), Anmeldung im Browserfenster.
    private static let paypalTag = "konnektor:paypal"
    private var paypal: Bool { vorlage == Self.paypalTag }
    /// PayPal-Geschäftskonto direkt: PayPals eigene Schnittstelle mit Client-ID und Secret einer eigenen App.
    /// Liefert anders als Enable Banking die Gebühr und die Art des Vorgangs.
    private static let paypalDirektTag = "konnektor:paypalDirekt"
    private var paypalDirekt: Bool { vorlage == Self.paypalDirektTag }
    /// Konto ohne Online-Zugang: ein Kredit oder Konto, das von Hand geführt wird.
    private static let manuellTag = "konnektor:manuell"
    private var manuell: Bool { vorlage == Self.manuellTag }
    /// Bitpanda: offizielle API, ein lesender API-Schlüssel statt Anmeldename und PIN.
    private static let bitpandaTag = "konnektor:bitpanda"
    private var bitpanda: Bool { vorlage == Self.bitpandaTag }
    /// Stripe: offizielle API, ein eingeschränkter lesender Schlüssel (rk_…).
    private static let stripeTag = "konnektor:stripe"
    private var stripe: Bool { vorlage == Self.stripeTag }
    /// SumUp: offizielle API mit API-Schlüssel (sup_sk_…); SumUp kennt keinen lesenden Schlüssel, GroupBanking fragt nur ab.
    private static let sumupTag = "konnektor:sumup"
    private var sumup: Bool { vorlage == Self.sumupTag }
    /// Dienste, die nur einen API-Schlüssel brauchen.
    private var schluessel: Bool { bitpanda || stripe || sumup }
    private var vorgabeName: String { hanseatic ? "Hanseatic Bank" : bitpanda ? "Bitpanda" : stripe ? "Stripe" : sumup ? "SumUp" : paypalDirekt ? "PayPal" : (bank?.name ?? "") }
    private var bereit: Bool {
        if schluessel { return !pin.isEmpty }
        if paypalDirekt { return anmeldename.contains("@") && !clientId.isEmpty && !pin.isEmpty }
        return (hanseatic || bank != nil) && !anmeldename.isEmpty && !pin.isEmpty
    }

    private var bank: (blz: String, url: String, name: String)? {
        if let v = gewaehlt {
            if !v.blz.isEmpty { return (v.blz, v.url, v.name) }
            guard let b = blzFromBankInput(input: blz) else { return nil }
            return (b, v.url, v.name)
        }
        guard let b = blzFromBankInput(input: blz), let info = lookupFintsBankByBlz(blz: b) else { return nil }
        return (info.blz, info.url, info.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Bankzugang hinzufügen").font(.title2.weight(.semibold)).padding([.horizontal, .top], 20)
            Form {
                Picker("Bank", selection: $vorlage) {
                    Text("Andere Bank (Bankleitzahl oder IBAN)").tag("")
                    Text("Hanseatic Bank (GenialCard)").tag(Self.hanseaticTag)
                    Text("PayPal (über Enable Banking)").tag(Self.paypalTag)
                    Text("PayPal Geschäftskonto (direkt)").tag(Self.paypalDirektTag)
                    Text("Bitpanda").tag(Self.bitpandaTag)
                    Text("Stripe").tag(Self.stripeTag)
                    Text("SumUp").tag(Self.sumupTag)
                    Text("Konto ohne Online-Zugang").tag(Self.manuellTag)
                    ForEach(vorlagen, id: \.id) { Text($0.name).tag($0.id) }
                }
                // Anmeldename und PIN gehören zu einer Bank und wandern nicht zur nächsten mit.
                .onChange(of: vorlage) { anmeldename = ""; pin = ""; geraet = ""; clientId = "" }
                if let v = gewaehlt, !v.note.isEmpty {
                    Text(v.note).font(.caption).foregroundStyle(.secondary)
                }
                if hanseatic {
                    Text("Anmeldung wie im Online-Banking der Hanseatic Bank. Der Zugang nutzt keine offizielle Schnittstelle und kann ausfallen, wenn die Bank ihr Online-Banking ändert.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if blzNoetig {
                    TextField("Bankleitzahl oder IBAN", text: $blz)
                    if !blz.isEmpty && gewaehlt == nil {
                        Text(bank?.name ?? "Diese Bank bietet kein FinTS an oder ist unbekannt.")
                            .font(.caption).foregroundStyle(bank == nil ? .red : .secondary)
                    }
                }
                if paypal {
                    PayPalZugang(name: $name, schliessen: schliessen)
                } else if manuell {
                    ManuellZugang(schliessen: schliessen)
                } else {
                TextField("Name der Bank", text: $name, prompt: Text(vorgabeName))
                if bitpanda {
                    Text("Lege bei Bitpanda unter Kontoeinstellungen › API-Schlüssel einen Schlüssel an, nur mit den lesenden Bereichen balance, transaction und trading. Er gilt höchstens ein Jahr.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if stripe {
                    Text("Lege im Stripe-Dashboard unter Entwickler › API-Schlüssel einen eingeschränkten Schlüssel an (beginnt mit rk_), nur mit Leserechten für Guthaben, Guthaben-Transaktionen, Zahlungen und Auszahlungen. Ein geheimer Schlüssel (sk_) wird nicht angenommen.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if sumup {
                    Text("Lege unter me.sumup.com › Einstellungen › Für Entwickler › API-Schlüssel einen eigenen Schlüssel nur für GroupBanking an (beginnt mit sup_sk_). SumUp kennt keinen Schlüssel nur zum Lesen; GroupBanking ruft damit nur Zahlungen, Gebühren und Auszahlungen ab.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if paypalDirekt {
                    Text("Nur für Geschäftskonten. Lege unter developer.paypal.com › Apps & Credentials im Bereich „Live“ eine App an, schalte dort „Transaction Search“ ein und alle anderen Funktionen aus. Client-ID und Secret der App kommen hier hinein. PayPal braucht nach dem Einschalten bis zu einigen Stunden, bis der Abruf geht.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("E-Mail-Adresse des PayPal-Kontos", text: $anmeldename)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.emailAddress)
                        #endif
                        .autocorrectionDisabled()
                    TextField("Client-ID", text: $clientId)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                } else {
                    TextField(hanseatic ? "Login-ID" : "Anmeldename", text: $anmeldename)
                }
                if !hanseatic, !schluessel, !paypalDirekt, let h = Plattform.anmeldeHinweis(blz: bank?.blz) {
                    Text(h).font(.caption).foregroundStyle(.secondary)
                }
                if !hanseatic, !schluessel, !paypalDirekt, let w = Plattform.anmeldeWarnung(blz: bank?.blz, name: anmeldename) {
                    Label(w, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                if !hanseatic, !schluessel, !paypalDirekt {
                    TextField("Gerät für die Freigabe", text: $geraet, prompt: Text("nur, wenn die Bank danach fragt"))
                }
                if paypalDirekt {
                    SecureField("Secret", text: $pin)
                    Text("Client-ID und Secret liegen verschlüsselt im Tresor. Ist der Abgleich über iCloud an, kommen sie auch auf Deine anderen Geräte.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    SecureField(schluessel ? "API-Schlüssel" : "PIN oder Passwort", text: $pin)
                    .textContentType(.password)
                    Toggle(schluessel ? "API-Schlüssel im Tresor speichern" : "PIN im Tresor speichern", isOn: $speichern)
                    Text(schluessel ? "Mit gespeichertem Schlüssel ruft GroupBanking ab, ohne jedes Mal danach zu fragen. Der Tresor ist verschlüsselt. Ist der Abgleich über iCloud an, kommt der Schlüssel auch auf Deine anderen Geräte." : "Mit gespeicherter PIN ruft GroupBanking ab, ohne jedes Mal danach zu fragen. Der Tresor ist verschlüsselt. Ist der Abgleich über iCloud an, kommt die PIN auch auf Deine anderen Geräte.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Hinzufügen und abrufen") {
                    if hanseatic {
                        m.zugangAnlegen(konnektor: .hanseaticBank, name: name.isEmpty ? vorgabeName : name,
                                        anmeldename: anmeldename, pin: pin, speichern: speichern)
                        schliessen()
                        return
                    }
                    if paypalDirekt {
                        m.paypalDirektAnlegen(name: name.isEmpty ? vorgabeName : name, email: anmeldename.trimmingCharacters(in: .whitespaces),
                                              clientId: clientId.trimmingCharacters(in: .whitespaces), secret: pin.trimmingCharacters(in: .whitespaces))
                        schliessen()
                        return
                    }
                    if schluessel {
                        let n = name.isEmpty ? vorgabeName : name
                        m.zugangAnlegen(konnektor: stripe ? .stripe : sumup ? .sumUp : .bitpanda, name: n, anmeldename: n, pin: pin, speichern: speichern)
                        schliessen()
                        return
                    }
                    guard let b = bank else { return }
                    m.zugangAnlegen(blz: b.blz, url: b.url, name: name.isEmpty ? b.name : name,
                                    anmeldename: anmeldename, geraet: geraet, pin: pin, speichern: speichern)
                    schliessen()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!bereit || paypal || manuell)
                .opacity(paypal || manuell ? 0 : 1)
            }
            .padding(20)
        }
        .macBreite(500)
    }
}
