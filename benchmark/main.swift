// Scores receipt total extraction against hand-labeled totals.
// dev/ (43 photos) was used to develop the parser; test/ (17 photos of different receipts) was not.
//   benchmark/run.sh                  → accuracy table, also written to results.md
//   benchmark/run.sh --dump <dir>     → OCR rows + parsed result per image, for debugging

import AppKit
import Foundation

func cgImage(_ path: String) -> CGImage? {
    NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

let args = CommandLine.arguments
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

if args.count > 2, args[1] == "--dump" {
    for f in try! FileManager.default.contentsOfDirectory(atPath: args[2]).sorted() {
        guard let img = cgImage(args[2] + "/" + f) else { continue }
        let rows = ReceiptReader.rows(from: ReceiptReader.recognize(img))
        let r = ReceiptReader.read(img)
        print("=== \(f)\n" + rows.joined(separator: "\n"))
        print("→ store: \(r.storeName) | total: \(r.total) | items: \(r.items.count) | date: \(r.date.map { "\($0)" } ?? "-")\n")
    }
    exit(0)
}

func labels(_ split: String) -> [String: Int] {
    try! JSONDecoder().decode([String: Int].self, from: Data(contentsOf: root.appendingPathComponent("\(split)_labels.json")))
}

// The v1 parser saw OCR segments one by one, top to bottom.
func legacyTotal(_ img: CGImage) -> Int {
    let segs = ReceiptReader.recognize(img).sorted { ($0.box.midY, -$0.box.minX) > ($1.box.midY, -$1.box.minX) }
    return legacyParse(texts: segs.map(\.text)).total
}

let configs: [(name: String, suffix: String, total: (CGImage) -> Int)] = [
    ("v1 parser (team)", "", legacyTotal),
    ("Row parser", "", { ReceiptReader.read($0).total }),
    ("Row parser + NAFNet restoration", "_restored", { ReceiptReader.read($0).total }),
]

func score(_ split: String, _ c: (name: String, suffix: String, total: (CGImage) -> Int)) -> String {
    var hit = 0, misses: [String] = []
    let l = labels(split)
    for (file, truth) in l.sorted(by: { $0.key < $1.key }) {
        let got = c.total(cgImage(root.appendingPathComponent("\(split)\(c.suffix)/\(file)").path)!)
        if got == truth { hit += 1 } else { misses.append("\(file): got \(got), want \(truth)") }
    }
    print("[\(split)] \(c.name) misses:\n  " + misses.joined(separator: "\n  "))
    return "\(hit)/\(l.count) (\(Int((Double(hit) / Double(l.count) * 100).rounded()))%)"
}

var report = "| Pipeline (Apple Vision OCR) | Dev: 43 receipts | Test: 17 held-out receipts |\n|---|---|---|\n"
for c in configs where FileManager.default.fileExists(atPath: root.appendingPathComponent("dev\(c.suffix)").path) { report += "| \(c.name) | \(score("dev", c)) | **\(score("test", c))** |\n" }
print("\n" + report)
try! report.write(to: root.appendingPathComponent("results.md"), atomically: true, encoding: .utf8)
