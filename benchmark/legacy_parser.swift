// The team's original parser, copied verbatim from OCRManager.swift (v1) as a baseline.
// It reads OCR segments in order and pairs each name with the next price it sees.

import Foundation

func legacyParse(texts: [String])
    -> (storeName: String, items: [(String, Int)], total: Int) {

    var storeName = ""
    var items: [(String, Int)] = []
    var total = 0

    let isPrice: (String) -> Bool = { s in
        let clean = s.replacingOccurrences(of: ",", with: "")
                     .replacingOccurrences(of: ".", with: "")
        guard let n = Int(clean) else { return false }
        return n >= 500
    }

    let toInt: (String) -> Int? = { s in
        let clean = s.replacingOccurrences(of: ",", with: "")
                     .replacingOccurrences(of: ".", with: "")
        return Int(clean)
    }

    let isSkippable: (String) -> Bool = { s in
        let lower = s.lowercased()
        let skipKeywords = [
            "subtotal", "payment", "debit", "kredit", "tunai",
            "kembali", "kembalian", "bayar", "thank", "please",
            "come again", "pembelian", "gratis", "layanan",
            "konsumen", "www", "http", "jl.", "boulevard",
            "summarecon", "ruko", "plaza", "mall", "pos",
            "check", "closed", "ppn", "dpp", "npwp", "hemat",
            "harga jual", "anda hemat", "diskon", "promo"
        ]
        return skipKeywords.contains(where: { lower.contains($0) })
    }

    let isQtyOrSymbol: (String) -> Bool = { s in
        let clean = s.replacingOccurrences(of: ",", with: "")
                     .replacingOccurrences(of: ".", with: "")
        if let n = Int(clean), n < 100 { return true }
        if ["-", "x", "X", "*"].contains(s) { return true }
        return false
    }

    for text in texts.prefix(5) {
        let lower = text.lowercased()
        if !isPrice(text) && !isQtyOrSymbol(text) &&
           !isSkippable(text) && text.count > 2 &&
           !lower.contains("@") && !lower.contains("/") {
            storeName = text
            break
        }
    }

    var i = 0
    while i < texts.count {
        let text  = texts[i]
        let lower = text.lowercased()

        if lower.contains("total") && !lower.contains("subtotal") {
            if i + 1 < texts.count, let t = toInt(texts[i + 1]) {
                total = t
            }
            i += 1; continue
        }

        if isSkippable(text) || lower.contains("subtotal") {
            i += 1; continue
        }

        if isQtyOrSymbol(text) { i += 1; continue }
        if isPrice(text)       { i += 1; continue }

        if text.count >= 3 && !lower.contains("@") {
            var j = i + 1
            while j < texts.count && isQtyOrSymbol(texts[j]) { j += 1 }
            if j < texts.count && isPrice(texts[j]) {
                let harga = toInt(texts[j]) ?? 0
                if !isSkippable(text) && harga >= 500 {
                    items.append((text, harga))
                    
                    i = j + 1
                    continue
                }
            }
        }

        i += 1
    }

    if total == 0 && !items.isEmpty {
        total = items.reduce(0) { $0 + $1.1 }
    }

    return (storeName, items, total)
}
