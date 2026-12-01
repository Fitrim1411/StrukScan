//  ReceiptReader.swift
//  StrukScan
//
//  On-device pipeline: Apple Vision OCR → group words into rows by position → parse.
//  No UIKit, so the same file runs in the app and in benchmark/ on a Mac.

import CoreGraphics
import Foundation
import Vision

struct ParsedReceipt {
    var storeName = ""
    var date: Date?
    var items: [(name: String, price: Int)] = []
    var total = 0
    var foundTotalRow = false
}

enum ReceiptReader {

    /// If no total row is found, the photo may be sideways or upside down: retry the other three
    /// orientations and keep the first that has one (or the one that reads the most text).
    static func read(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) -> ParsedReceipt {
        let turns: [CGImagePropertyOrientation: [CGImagePropertyOrientation]] =
            [.up: [.right, .left, .down], .right: [.up, .down, .left], .left: [.down, .up, .right], .down: [.left, .right, .up]]
        var best: (r: ParsedReceipt, chars: Int)?
        for o in [orientation] + (turns[orientation] ?? []) {
            let rows = rows(from: recognize(image, orientation: o))
            let r = parse(rows: rows)
            if r.foundTotalRow { return r }
            let chars = rows.joined().count
            if chars > best?.chars ?? -1 { best = (r, chars) }
        }
        return best!.r
    }

    // MARK: OCR

    /// Text boxes in Vision's normalized coordinates (origin bottom-left), de-skewed so that
    /// words on one printed line share a y even when the photo is tilted.
    static func recognize(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) -> [(text: String, box: CGRect)] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["id-ID", "en-US"]
        req.usesLanguageCorrection = false  // receipts are codes and numbers, not prose
        try? VNImageRequestHandler(cgImage: image, orientation: orientation).perform([req])
        let obs = req.results ?? []
        let slopes = obs.filter { $0.topRight.x - $0.topLeft.x > 0.1 }
            .map { ($0.topRight.y - $0.topLeft.y) / ($0.topRight.x - $0.topLeft.x) }.sorted()
        let tilt = slopes.isEmpty ? 0 : slopes[slopes.count / 2]
        return obs.compactMap { o in
            o.topCandidates(1).first.map { ($0.string, o.boundingBox.offsetBy(dx: 0, dy: -tilt * o.boundingBox.midX)) }
        }
    }

    /// Words whose vertical centers overlap become one row, read left to right, top to bottom.
    static func rows(from boxes: [(text: String, box: CGRect)]) -> [String] {
        var rows: [(midY: Double, h: Double, parts: [(x: Double, text: String)])] = []
        for b in boxes.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let i = rows.firstIndex(where: { abs($0.midY - b.box.midY) < min($0.h, b.box.height) * 0.6 }) {
                rows[i].parts.append((b.box.minX, b.text))
            } else {
                rows.append((b.box.midY, b.box.height, [(b.box.minX, b.text)]))
            }
        }
        return rows.map { $0.parts.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") }
    }

    // MARK: Parsing

    private static let amountRe = try! NSRegularExpression(
        pattern: #"(?<![\d.,])(?:rp\.?\s*)?(\d{1,3}(?:[.,]\d{3})+|\d{4,7})(?:[.,]00)?(?![\d.,])"#,
        options: .caseInsensitive)

    /// Rupiah amounts in a row, left to right ("Rp 15.000", "157,500", "12000", "45.000,00").
    static func amounts(_ s: String) -> [Int] {
        amountRe.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
            Int(s[Range($0.range(at: 1), in: s)!].filter(\.isNumber))
        }.filter { $0 >= 100 }
    }

    /// "total" plus common OCR slips: lotal, jotal, tota1, grano total…
    private static let totalRe = try! NSRegularExpression(pattern: #"[tlj1][o0]ta[l1i]|jumlah"#, options: .caseInsensitive)
    private static let finalRe = try! NSRegularExpression(pattern: #"gran[do]|akhir|belanja"#, options: .caseInsensitive)
    private static let notTotal = ["sub", "disc", "hemat", "ppn", "pajak", "tax", "dpp", "bayar",
                                   "tunai", "cash", "kembali", "change", "debit", "kredit", "card", "payment", "voucher"]
    private static let skip = notTotal + ["telp", "npwp", "kasir", "no.", "nota", "jl.", "jl ", "www", "member",
                                          "check", "closed", "terima kasih", "thank", "harga jual", "pos", "order", "item"]

    private static func has(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func parse(rows: [String]) -> ParsedReceipt {
        var r = ParsedReceipt()
        let lower = rows.map { $0.lowercased() }

        // Total: on a "total" row that isn't subtotal, tax, cash paid or change. A bare "Total" takes
        // its amount from the next row. "Grand total" / "total akhir" / "total belanja" win; otherwise the largest.
        let totalRows = lower.indices.filter { has(totalRe, lower[$0]) && !notTotal.contains(where: lower[$0].contains) }
        let found = totalRows.compactMap { i -> (amount: Int, final: Bool)? in
            let a = amounts(rows[i]).last ?? (i + 1 < rows.count ? amounts(rows[i + 1]).first : nil)
            return a.map { ($0, has(finalRe, lower[i])) }
        }
        r.foundTotalRow = !found.isEmpty
        r.total = (found.filter(\.final).first ?? found.max { $0.amount < $1.amount })?.amount ?? 0
        let end = totalRows.first ?? rows.count

        // Items: rows above the total that end in a price. A price-only row ("1 x 18.000  18.000")
        // belongs to the name on the row above it.
        var pendingName: String?
        for i in 0..<end where !skip.contains(where: { lower[i].contains($0) }) {
            let name = itemName(rows[i])
            guard let price = amounts(rows[i]).last else {
                pendingName = name.count >= 3 ? name : nil
                continue
            }
            if name.count >= 3 { r.items.append((name, price)) }
            else if let n = pendingName { r.items.append((n, price)) }
            pendingName = nil
        }
        if r.total == 0 { r.total = r.items.reduce(0) { $0 + $1.price } }

        r.storeName = rows.prefix(4).first { row in
            row.filter(\.isLetter).count >= 3 && !skip.contains { row.lowercased().contains($0) }
        } ?? ""
        r.date = rows.lazy.compactMap(date).first
        return r
    }

    /// Row text with prices, quantities and "x"/"@" markers stripped.
    static func itemName(_ row: String) -> String {
        let noAmounts = amountRe.stringByReplacingMatches(
            in: row, range: NSRange(row.startIndex..., in: row), withTemplate: "")
        return noAmounts.split(separator: " ")
            .filter { $0.contains { $0.isLetter } && !["x", "X", "@", "pcs", "Rp", "rp"].contains(String($0)) }
            .joined(separator: " ")
    }

    private static let dateRe = try! NSRegularExpression(
        pattern: #"\b(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{2,4})\b|\b(\d{4})-(\d{2})-(\d{2})\b"#)

    static func date(_ s: String) -> Date? {
        guard let m = dateRe.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        let g = { (i: Int) in Range(m.range(at: i), in: s).flatMap { Int(s[$0]) } }
        var c = DateComponents()
        if let y = g(4) { (c.year, c.month, c.day) = (y, g(5), g(6)) }
        else { (c.day, c.month, c.year) = (g(1), g(2), g(3).map { $0 < 100 ? 2000 + $0 : $0 }) }
        guard let d = c.day, let mo = c.month, (1...31).contains(d), (1...12).contains(mo) else { return nil }
        return Calendar(identifier: .gregorian).date(from: c)
    }
}
