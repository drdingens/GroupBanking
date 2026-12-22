import Foundation
import Vision
import PDFKit
import ImageIO
import GiroCrabCore

/// Liest Zahlungsdaten aus einem PDF oder Bild: zuerst ein QR-Code (GiroCode), sonst der Text.
/// Alles läuft auf dem Gerät, nichts wird übertragen.
enum Einlesen {
    enum Quelle { case qr, text }
    struct Fund {
        var details: PaymentDetails
        var quelle: Quelle
        var hinweis: String {
            switch quelle {
            case .qr: "Aus dem QR-Code gelesen. Bitte alle Angaben prüfen."
            case .text: "Aus dem Text der Rechnung gelesen, das kann danebenliegen. Bitte alle Angaben genau prüfen."
            }
        }
    }

    static func nutzbar(_ d: PaymentDetails) -> Bool { d.iban != nil || d.amountCents != nil }

    static func ausQR(_ nutzlast: String) -> Fund? {
        guard let d = parseEpcPayload(payload: nutzlast), d.iban != nil else { return nil }
        return Fund(details: d, quelle: .qr)
    }

    static func datei(_ url: URL) async -> Fund? {
        await Task.detached(priority: .userInitiated) { lesen(url) }.value
    }

    private static func lesen(_ url: URL) -> Fund? {
        let frei = url.startAccessingSecurityScopedResource()
        defer { if frei { url.stopAccessingSecurityScopedResource() } }
        var bilder: [CGImage] = []
        var text = ""
        if let pdf = PDFDocument(url: url) {
            for i in 0..<min(pdf.pageCount, 6) {
                guard let seite = pdf.page(at: i) else { continue }
                if let b = bild(seite) { bilder.append(b) }
                text += (seite.string ?? "") + "\n"
            }
        } else if let q = CGImageSourceCreateWithURL(url as CFURL, nil), let b = CGImageSourceCreateImageAtIndex(q, 0, nil) {
            bilder.append(b)
        } else {
            return nil
        }
        for b in bilder {
            for n in qrCodes(b) { if let f = ausQR(n) { return f } }
        }
        // Gescanntes PDF oder Foto ohne Textebene: Texterkennung.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 40 {
            text = bilder.map(texterkennung).joined(separator: "\n")
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var d = parsePaymentText(text: text)
        // Der Kern nimmt den ersten Betrag im Text, oft eine Einzelposition. Hier zählt nur ein
        // Betrag, der als Endbetrag bezeichnet ist; sonst bleibt das Feld leer.
        d.amountCents = endbetrag(text)
        return nutzbar(d) ? Fund(details: d, quelle: .text) : nil
    }

    /// Betrag aus einer Zeile mit „Zahlbetrag“, „Rechnungsbetrag“ und Ähnlichem (oder der Zeile danach).
    static func endbetrag(_ text: String) -> Int64? {
        let woerter = ["zahlbetrag", "zu zahlen", "zahlender betrag", "zu überweisen", "überweisungsbetrag", "rechnungsbetrag",
                       "gesamtbetrag", "endbetrag", "endsumme", "gesamtsumme", "rechnungssumme", "bruttobetrag", "summe brutto", "gesamt brutto"]
        let zeilen = text.components(separatedBy: .newlines).map { $0.lowercased() }
        for wort in woerter {
            for (i, z) in zeilen.enumerated() where z.contains(wort) && !z.contains("netto") {
                if let c = letzterBetrag(z) { return c }
                // Steht in der Zeile ein Betrag, der nicht zählt (Gutschrift mit Minus), wird nicht in der nächsten gesucht.
                if z.range(of: #"\d,\d{2}(?!\d)"#, options: .regularExpression) != nil { continue }
                if i + 1 < zeilen.count, let c = letzterBetrag(zeilen[i + 1]) { return c }
            }
        }
        return nil
    }

    /// Letzter Betrag der Zeile. Beträge mit Minus davor (Gutschrift) und mit mehr als neun Stellen zählen nicht.
    private static func letzterBetrag(_ zeile: String) -> Int64? {
        guard let muster = try? NSRegularExpression(pattern: "(?<![\\d.,])(?<![-−–]\\s{0,2})(\\d{1,3}(?:\\.\\d{3}){1,2}|\\d{1,9}),(\\d{2})(?![\\d,])"),
              let t = muster.matches(in: zeile, range: NSRange(zeile.startIndex..., in: zeile)).last,
              let ganz = Range(t.range(at: 1), in: zeile), let rest = Range(t.range(at: 2), in: zeile),
              let euro = Int64(zeile[ganz].replacingOccurrences(of: ".", with: "")), let c = Int64(zeile[rest]) else { return nil }
        let wert = euro * 100 + c
        return wert > 0 ? wert : nil
    }

    private static func bild(_ seite: PDFPage) -> CGImage? {
        let r = seite.bounds(for: .mediaBox)
        guard r.width > 0, r.height > 0 else { return nil }
        // Dreifache Größe für QR-Codes und Texterkennung, je Seite aber höchstens 16 Millionen Bildpunkte.
        let faktor: CGFloat = min(3, (16_000_000 / (r.width * r.height)).squareRoot())
        let w = Int(r.width * faktor), h = Int(r.height * faktor)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: faktor, y: faktor)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        seite.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    static func qrCodes(_ b: CGImage) -> [String] {
        let a = VNDetectBarcodesRequest()
        a.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: b).perform([a])
        return (a.results ?? []).compactMap(\.payloadStringValue)
    }

    private static func texterkennung(_ b: CGImage) -> String {
        let a = VNRecognizeTextRequest()
        a.recognitionLevel = .accurate
        a.recognitionLanguages = ["de-DE", "en-US"]
        a.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: b).perform([a])
        return (a.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
