// swift-tools-version: 6.2
import PackageDescription

/// mathdb's domain layer: page layout, line reading decisions, and the LaTeX document.
///
/// Pure and `Sendable`: no UIKit, PencilKit, SwiftData, or WebKit. The app supplies
/// recognizers through the protocols in `Reading/` and keeps all I/O on its side, so
/// everything here runs (and is tested) on the Mac with `swift test`.
let package = Package(
    name: "MathDBCore",
    platforms: [.iOS("27.0"), .macOS("26.0")],
    products: [
        .library(name: "MathDBCore", targets: ["MathDBCore"]),
    ],
    targets: [
        .target(name: "MathDBCore"),
        .testTarget(name: "MathDBCoreTests", dependencies: ["MathDBCore"]),
    ]
)
