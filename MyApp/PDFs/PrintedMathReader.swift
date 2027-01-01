import Foundation
import MathDBCore
import OSLog
import PDFKit
import PencilKit
import UIKit

/// Reads a picture of printed math into LaTeX. On the server (see backend/), because a
/// model good enough for this is too big for the app.
protocol PrintedMathReading: Sendable {
    func latex(fromPNG png: Data) async throws -> String
    /// Wakes the server so the first real read doesn't wait for it to start.
    func warmUp()
}

extension PrintedMathReading {
    func warmUp() {}
}

enum PrintedMathError: LocalizedError, Equatable {
    case offline
    case unauthorized
    case notReady
    case unreadable(String)
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .offline: "Can't reach the math server."
        case .unauthorized: "The math server didn't accept the app's key."
        case .notReady: "The math server is starting up. Try again in a moment."
        case .unreadable(let reason): reason
        case .server(let status): "The math server had a problem (\(status))."
        }
    }
}

/// Where the math server is and the key to use, from MathServer.plist in the app
/// (not in git: copy MathServer.example.plist and fill it in).
struct MathServerConfig: Equatable {
    var url: URL
    var apiKey: String

    static let bundled: MathServerConfig? = {
        guard let file = Bundle.main.url(forResource: "MathServer", withExtension: "plist"),
              let values = NSDictionary(contentsOf: file) as? [String: String],
              let url = values["URL"].flatMap(URL.init(string:)), url.scheme == "https" || url.host == "127.0.0.1",
              let key = values["APIKey"], !key.isEmpty, !key.hasPrefix("<") else { return nil }
        return MathServerConfig(url: url, apiKey: key)
    }()
}

/// The backend's POST /v1/latex.
struct MathServerClient: PrintedMathReading {
    let config: MathServerConfig
    var session: URLSession = .shared

    /// The configured server, or nil when the app has none (reading math is then off).
    static let configured: MathServerClient? = MathServerConfig.bundled.map { MathServerClient(config: $0) }

    private struct Reply: Decodable { var latex: String }
    private struct Problem: Decodable { var detail: String }

    func latex(fromPNG png: Data) async throws -> String {
        let boundary = "mathdb-\(UUID().uuidString)"
        var request = URLRequest(url: config.url.appending(path: "v1/latex"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(config.apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"math.png\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        body.append(png)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body

        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            Log.recognition.error("Math server unreachable: \(error.code.rawValue)")
            throw PrintedMathError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            return try JSONDecoder().decode(Reply.self, from: data).latex
        case 401: throw PrintedMathError.unauthorized
        case 503: throw PrintedMathError.notReady
        case 413, 422:
            throw PrintedMathError.unreadable((try? JSONDecoder().decode(Problem.self, from: data).detail)
                                               ?? "The math server couldn't read that picture.")
        default:
            Log.recognition.error("Math server answered \(status)")
            throw PrintedMathError.server(status)
        }
    }

    /// Fires GET /healthz and forgets it, so Lambda is started (about 4 s cold) by the
    /// time the first circle is read. At most once a minute; failures don't matter.
    func warmUp() {
        let now = Date()
        guard WarmUp.claim(at: now) else { return }
        let url = config.url.appending(path: "healthz"), session = session
        Task.detached(priority: .utility) {
            let started = Date()
            let status = (try? await session.data(for: URLRequest(url: url, timeoutInterval: 20)))
                .flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
            Log.export.info("Math server warm-up: \(status.map(String.init) ?? "failed") in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
        }
    }

    /// GET /readyz: whether the server is up with its model loaded.
    func checkReady() async -> Result<Void, PrintedMathError> {
        do {
            let (_, response) = try await session.data(from: config.url.appending(path: "readyz"))
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return .success(())
            case 503: return .failure(.notReady)
            case let status: return .failure(.server(status ?? 0))
            }
        } catch {
            return .failure(.offline)
        }
    }
}

/// When the last warm-up went out, shared by every client.
private enum WarmUp {
    nonisolated(unsafe) private static var last: Date?
    private static let lock = NSLock()

    static func claim(at now: Date) -> Bool {
        lock.withLock {
            if let last, now.timeIntervalSince(last) < 60 { return false }
            last = now
            return true
        }
    }
}

extension PDFStore {
    /// A page's picture, several times smaller, for sending.
    @concurrent
    nonisolated static func jpeg(fromPNG png: Data) async throws -> Data {
        guard let jpeg = UIImage(data: png)?.jpegData(compressionQuality: 0.8) else { throw BookLookupError.unreadable }
        return jpeg
    }

    /// A picture of part of a page (`rect` in page space), on white, for reading as math.
    /// Rendered at `scale` (3: about 216 dpi), and no more than `maxSide` pixels a side.
    /// `ink` (as `PDFItem.pageInk` keeps it) is drawn on top; nil leaves handwriting out.
    nonisolated static func png(of rect: CGRect, on page: PDFPage, scale: CGFloat = 3, maxSide: CGFloat = 2048,
                                ink: PKDrawing? = nil) -> Data? {
        let rect = rect.intersection(page.bounds(for: .cropBox)).integral
        guard rect.width >= 4, rect.height >= 4 else { return nil }
        // The page as printed: a highlight or outline over math could be misread.
        let marks = page.annotations.filter { $0.shouldDisplay && $0.userName?.hasPrefix(markPrefix) == true }
        marks.forEach { $0.shouldDisplay = false }
        defer { marks.forEach { $0.shouldDisplay = true } }
        // `rect` in the crop box as it's shown: from its own origin, and turned if the page is.
        let transform = page.transform(for: .cropBox)
        let boxRect = rect.applying(transform)
        let shown = page.bounds(for: .cropBox).applying(transform)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scale, maxSide / max(boxRect.width, boxRect.height))
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: boxRect.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: boxRect.size))
            let cg = context.cgContext
            // Page space is y-up; the image is y-down.
            cg.saveGState()
            cg.translateBy(x: 0, y: boxRect.height)
            cg.scaleBy(x: 1, y: -1)
            // `draw(with:to:)` draws the crop box from its own origin, which on many
            // real PDFs isn't the page's (0, 0), so move `rect` into the box's space.
            cg.translateBy(x: -boxRect.minX, y: -boxRect.minY)
            page.draw(with: .cropBox, to: cg)
            cg.restoreGState()
            if let ink, !ink.strokes.isEmpty {
                // Ink is kept from the shown box's top left, in units that make the box as
                // wide as the media box (`PDFReaderController.scale`).
                let factor = shown.width / page.bounds(for: .mediaBox).width
                let part = CGRect(x: boxRect.minX - shown.minX, y: shown.maxY - boxRect.maxY,
                                  width: boxRect.width, height: boxRect.height)
                // Light: PencilKit turns dark ink white in Dark Mode.
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    ink.transformed(using: CGAffineTransform(scaleX: factor, y: factor))
                        .image(from: part, scale: format.scale)
                        .draw(in: CGRect(origin: .zero, size: boxRect.size))
                }
            }
        }
        return image.pngData()
    }
}
