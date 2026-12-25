/// What the user chose for a stroke with the pen. `.auto` lets the app decide.
public enum InkMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, math, text

    public var id: Self { self }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .math: "Math"
        case .text: "Text"
        }
    }

    public var systemImage: String {
        switch self {
        case .auto: "wand.and.sparkles"
        case .math: "function"
        case .text: "textformat"
        }
    }

    /// The kind this mode asks for, or `nil` for Auto.
    public var requestedKind: InkKind? {
        switch self {
        case .auto: nil
        case .math: .math
        case .text: .text
        }
    }

    /// The mode that asks for `kind`.
    public init(_ kind: InkKind) {
        self = kind == .math ? .math : .text
    }

    /// The majority of the explicitly marked modes, or Auto if none are marked.
    public static func majority(of modes: some Sequence<InkMode>) -> InkMode {
        var text = 0
        var math = 0
        for mode in modes {
            if mode == .text { text += 1 } else if mode == .math { math += 1 }
        }
        if text == 0 && math == 0 { return .auto }
        return text > math ? .text : .math
    }
}

/// What ink was read as.
public enum InkKind: String, Codable, Equatable, Sendable {
    case math, text

    public var toggled: InkKind { self == .math ? .text : .math }
}
