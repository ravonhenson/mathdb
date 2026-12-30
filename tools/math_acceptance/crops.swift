// Finds printed math in a PDF (from its text layer) and saves each block as the app
// would send it to the math server: the circled area at 3x, cut from the crop box.
// usage: crops <pdf> <first page> <last page> <max crops> <out dir>
import AppKit
import PDFKit

let args = CommandLine.arguments
let document = PDFDocument(url: URL(fileURLWithPath: args[1]))!
let first = Int(args[2])!, last = min(Int(args[3])!, document.pageCount - 1), limit = Int(args[4])!
let out = URL(fileURLWithPath: args[5], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let mathMarks = CharacterSet(charactersIn: "=⋅+−×≤≥<>∑∫√∂≠≈→∈∀∃αβγδθλμπσφωΩΔ^")
func isMath(_ text: String) -> Bool {
    let words = text.split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 4 }
    return text.unicodeScalars.contains(where: mathMarks.contains) && words.count <= 1
}

func png(_ rect: CGRect, on page: PDFPage) -> Data? {
    let rect = rect.intersection(page.bounds(for: .cropBox)).integral
    guard rect.width >= 8, rect.height >= 8 else { return nil }
    let scale: CGFloat = 3
    let boxRect = rect.applying(page.transform(for: .cropBox))
    let ctx = CGContext(data: nil, width: Int(rect.width * scale), height: Int(rect.height * scale), bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(.white)
    ctx.fill(CGRect(x: 0, y: 0, width: rect.width * scale, height: rect.height * scale))
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: -boxRect.minX, y: -boxRect.minY)
    page.draw(with: .cropBox, to: ctx)
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])
}

var manifest: [[String: Any]] = []
outer: for index in first...last {
    guard let page = document.page(at: index),
          let lines = page.selection(for: page.bounds(for: .cropBox))?.selectionsByLine() else { continue }
    // Consecutive math lines form a block, as a reader would circle a display equation.
    var blocks: [(CGRect, [String])] = []
    var previousWasMath = false
    for line in lines {
        let text = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let bounds = line.bounds(for: page)
        guard !text.isEmpty, bounds.width > 4 else { continue }
        if isMath(text) {
            if previousWasMath, let lastBlock = blocks.last, lastBlock.0.minY - bounds.maxY < bounds.height * 1.2 {
                blocks[blocks.count - 1] = (lastBlock.0.union(bounds), lastBlock.1 + [text])
            } else {
                blocks.append((bounds, [text]))
            }
            previousWasMath = true
        } else {
            previousWasMath = false
        }
    }
    for (rect, texts) in blocks where rect.height >= 8 {
        let name = String(format: "p%03d-%02d", index + 1, manifest.filter { ($0["page"] as! Int) == index + 1 }.count + 1)
        guard let data = png(rect.insetBy(dx: -6, dy: -6), on: page) else { continue }
        try data.write(to: out.appending(path: "\(name).png"))
        manifest.append(["name": name, "page": index + 1, "lines": texts.count, "printed": texts.joined(separator: " / ")])
        if manifest.count >= limit { break outer }
    }
}
try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: out.appending(path: "manifest.json"))
print("\(manifest.count) crops")
