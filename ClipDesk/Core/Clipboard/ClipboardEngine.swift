import AppKit

enum ClipboardFailure: Error, Equatable {
    case writeFailed
    case missingItem
    case invalidImage
    case sensitiveContent
}

struct ClipboardPayload: Codable, Equatable, Sendable {
    struct Representation: Codable, Equatable, Sendable {
        let type: String
        let data: Data
    }

    static let textTypes = ["public.utf8-plain-text", "public.url", "public.rtf", "public.html", "public.utf8-tab-separated-values-text"]
    static let allowedTypes = Set(textTypes).union(ImageThumbnail.types)
    static let maxBytes = 25 * 1024 * 1024
    static let maxTextBytes = 1024 * 1024
    static let legacyMaxBytes = 40 * 1024
    static let maxItems = 10
    let items: [[Representation]]

    var isValid: Bool {
        guard (1...Self.maxItems).contains(items.count) else { return false }
        var remaining = Self.maxBytes
        for item in items {
            guard !item.isEmpty, item.map(\.type) == Array(Set(item.map(\.type))).sorted() else { return false }
            var textRemaining = Self.maxTextBytes
            for part in item {
                guard Self.allowedTypes.contains(part.type), !part.data.isEmpty, part.data.count <= remaining else {
                    return false
                }
                remaining -= part.data.count
                if ImageThumbnail.types.contains(part.type) {
                    guard part.data.count <= ImageThumbnail.maxImageBytes else { return false }
                    continue
                }
                guard part.data.count <= textRemaining else { return false }
                textRemaining -= part.data.count
                if part.type == "public.url" {
                    guard let string = String(data: part.data, encoding: .utf8),
                          let url = URL(string: string), let scheme = url.scheme?.lowercased(),
                          ["http", "https", "mailto"].contains(scheme), !url.isFileURL else { return false }
                } else if part.type != "public.rtf" && String(data: part.data, encoding: .utf8) == nil {
                    return false
                }
            }
        }
        return true
    }

    var preview: String {
        guard let first = items.first else { return "Salinan" }
        for type in ["public.utf8-plain-text", "public.utf8-tab-separated-values-text", "public.url"] {
            if let data = first.first(where: { $0.type == type })?.data,
               let text = String(data: data, encoding: .utf8) { return String(text.prefix(100)) }
        }
        return kind
    }

    var kind: String {
        let types = items.flatMap { $0.map(\.type) }
        if types.contains("public.utf8-tab-separated-values-text") || items.contains(where: { item in
            item.contains { part in
                switch part.type {
                case "public.html":
                    return String(data: part.data, encoding: .utf8)?.range(of: "<table", options: .caseInsensitive) != nil
                case "public.utf8-plain-text":
                    return part.data.contains(9)
                default:
                    return false
                }
            }
        }) { return "Tabel" }
        if !ImageThumbnail.types.isDisjoint(with: types) { return "Gambar" }
        if types.contains("public.url") { return "Tautan" }
        if types.contains("public.rtf") || types.contains("public.html") { return "Teks berformat" }
        return "Teks"
    }
}

@MainActor
protocol ClipboardBoard {
    var changeCount: Int { get }
    func types(maxItems: Int) -> [Set<String>]?
    func data(for type: String, item: Int) -> Data?
    func write(_ payload: ClipboardPayload) throws -> Int
}

@MainActor
struct SystemClipboardBoard: ClipboardBoard {
    let pasteboard: NSPasteboard
    var changeCount: Int { pasteboard.changeCount }

    func types(maxItems: Int) -> [Set<String>]? {
        guard let items = pasteboard.pasteboardItems, (1...maxItems).contains(items.count) else { return nil }
        return items.map { Set($0.types.map(\.rawValue)) }
    }

    func data(for type: String, item: Int) -> Data? {
        guard let items = pasteboard.pasteboardItems, items.indices.contains(item) else { return nil }
        return items[item].data(forType: .init(type))
    }

    func write(_ payload: ClipboardPayload) throws -> Int {
        guard payload.isValid else { throw ClipboardFailure.writeFailed }
        let items = try payload.items.map { parts in
            let item = NSPasteboardItem()
            for part in parts {
                guard item.setData(part.data, forType: .init(part.type)) else { throw ClipboardFailure.writeFailed }
            }
            return item
        }
        let ownershipToken = pasteboard.clearContents()
        guard pasteboard.writeObjects(items) else { throw ClipboardFailure.writeFailed }
        return ownershipToken
    }
}

@MainActor
final class ClipboardEngine {
    private let board: any ClipboardBoard
    private let privacy: PrivacyPolicy
    private let savesImages: Bool
    private var observed: Int?

    init(board: any ClipboardBoard, privacy: PrivacyPolicy = PrivacyPolicy(), savesImages: Bool = true) {
        self.board = board
        self.privacy = privacy
        self.savesImages = savesImages
    }

    func start() { observed = board.changeCount }
    func stop() { observed = nil }

    // The active app is only an exclusion hint. The clipboard writer remains unknown.
    func next(permission: Bool, frontmost: () -> String?, now: () -> Date = Date.init) -> (ClipboardPayload, Date)? {
        guard let previous = observed else { return nil }
        guard permission else { stop(); return nil }
        let current = board.changeCount
        guard current != previous else { return nil }
        observed = current
        guard current > previous else { return nil }
        return snapshot(at: now(), token: current, frontmost: frontmost)
    }

    /// Called only from an explicit workspace import action after the OS permission check.
    func readCurrent(frontmost: () -> String?) -> ClipboardPayload? {
        snapshot(at: .now, token: board.changeCount, frontmost: frontmost)?.0
    }

    private func snapshot(at timestamp: Date, token current: Int,
                          frontmost: () -> String?) -> (ClipboardPayload, Date)? {
        let application = frontmost()
        guard privacy.rejectMetadata(types: [], sourceBundleID: application, permissionDenied: false) == nil,
              privacy.rejectMetadata(types: [], sourceBundleID: nil, permissionDenied: false) == nil,
              let types = board.types(maxItems: ClipboardPayload.maxItems),
              (1...ClipboardPayload.maxItems).contains(types.count),
              privacy.rejectMetadata(types: Set(types.flatMap { $0 }), sourceBundleID: application,
                                     permissionDenied: false) == nil,
              !types.joined().contains(where: Self.isFileType),
              board.changeCount == current else { return nil }

        var remaining = ClipboardPayload.maxBytes
        var items: [[ClipboardPayload.Representation]] = []
        for (index, item) in types.enumerated() {
            var parts: [ClipboardPayload.Representation] = []
            var textRemaining = ClipboardPayload.maxTextBytes
            let allowed = savesImages ? ClipboardPayload.allowedTypes : Set(ClipboardPayload.textTypes)
            var selected = item.intersection(allowed)
            let hasRichText = !item.isDisjoint(with: ["public.html", "public.rtf"])
            let hasPlainText = !item.isDisjoint(with: ["public.utf8-plain-text", "public.utf8-tab-separated-values-text"])
            if hasRichText && !hasPlainText {
                // Browsers can advertise an HTML image wrapper without a plain-text fallback.
                // Keep only the raster representation. Never resolve an HTML source URL.
                guard savesImages, !item.isDisjoint(with: ImageThumbnail.types) else { return nil }
                selected = item.intersection(ImageThumbnail.types)
            }
            if !selected.isDisjoint(with: ImageThumbnail.types) {
                // The same pixels may also be advertised as a much larger TIFF.
                // Read one supported encoding within the remaining transaction budget.
                var chosen: ClipboardPayload.Representation?
                for type in ["public.png", "public.jpeg", "public.tiff"] where selected.contains(type) {
                    guard board.changeCount == current else { return nil }
                    if let bytes = board.data(for: type, item: index), !bytes.isEmpty,
                       bytes.count <= min(remaining, ImageThumbnail.maxImageBytes) {
                        chosen = .init(type: type, data: bytes)
                        break
                    }
                }
                guard let chosen else { return nil }
                parts.append(chosen)
                remaining -= chosen.data.count
                selected.subtract(ImageThumbnail.types)
            }
            for type in selected.sorted() {
                guard board.changeCount == current,
                      let data = board.data(for: type, item: index),
                      !data.isEmpty, data.count <= remaining, data.count <= textRemaining else { return nil }
                remaining -= data.count
                textRemaining -= data.count
                // Larger text is inspected by the repository actor before it can be encrypted or written.
                if data.count <= CryptoService.maxSmallPayloadBytes {
                    let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                    guard privacy.rejectText(text) == nil else { return nil }
                }
                parts.append(.init(type: type, data: data))
            }
            items.append(parts.sorted { $0.type < $1.type })
        }

        let payload = ClipboardPayload(items: items)
        guard board.changeCount == current, frontmost() == application, payload.isValid else { return nil }
        return (payload, timestamp)
    }

    @discardableResult
    func restore(_ payload: ClipboardPayload) throws -> Int {
        let token = try board.write(payload)
        if observed != nil { observed = token }
        return token
    }

    private static func isFileType(_ type: String) -> Bool {
        let type = type.lowercased()
        return type == "public.file-url" || type == "nsfilenamespboardtype" || type.contains("filepromise")
            || type.contains("promised-file") || type == "com.apple.pasteboard.promised-file-content-type"
    }
}
