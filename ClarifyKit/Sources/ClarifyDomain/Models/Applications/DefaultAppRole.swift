import Foundation

/// Common file and URL roles whose default macOS handler the user can inspect and switch in Applications.
public enum DefaultAppRole: String, CaseIterable, Identifiable, Sendable, Equatable {
    case webBrowser = "Web Browser"
    case mail = "Email"
    case pdf = "PDF Documents"
    case archive = "Archives"
    case plainText = "Plain Text"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .webBrowser: return "Opens HTTP and HTTPS links"
        case .mail: return "Opens mailto: compose links"
        case .pdf: return "Opens .pdf documents"
        case .archive: return "Opens .zip archives"
        case .plainText: return "Opens .txt plain-text files"
        }
    }

    public var symbolName: String {
        switch self {
        case .webBrowser: return "globe"
        case .mail: return "envelope.fill"
        case .pdf: return "doc.richtext.fill"
        case .archive: return "archivebox.fill"
        case .plainText: return "doc.plaintext.fill"
        }
    }
}

public struct DefaultAppOption: Identifiable, Sendable, Equatable, Hashable {
    public var id: URL { bundleURL }
    public let bundleURL: URL
    public let bundleIdentifier: String
    public let displayName: String

    public init(bundleURL: URL, bundleIdentifier: String, displayName: String) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
    }
}

public struct DefaultAppBinding: Identifiable, Sendable, Equatable {
    public var id: DefaultAppRole { role }
    public let role: DefaultAppRole
    public let currentHandler: DefaultAppOption?
    public let candidates: [DefaultAppOption]

    public init(role: DefaultAppRole, currentHandler: DefaultAppOption?, candidates: [DefaultAppOption]) {
        self.role = role
        self.currentHandler = currentHandler
        self.candidates = candidates
    }
}
