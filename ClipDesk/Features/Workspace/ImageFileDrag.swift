import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension LocalRepository {
    func dragImageJPEG(id: UUID, saved: Bool) throws -> Data {
        let payload = try saved ? collectionPayload(id: id) : historyPayload(id: id)
        guard let item = payload.items.first(where: { $0.contains { ImageThumbnail.types.contains($0.type) } }),
              let part = item.first(where: { $0.type == UTType.jpeg.identifier })
                ?? item.first(where: { ImageThumbnail.types.contains($0.type) }),
              let source = ImageThumbnail.checkedSource(part.data, type: part.type) else {
            throw ClipboardFailure.invalidImage
        }
        if part.type == UTType.jpeg.identifier { return part.data }
        guard let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ClipboardFailure.invalidImage }
        CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImageDestinationLossyCompressionQuality: 0.94, kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1)] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ClipboardFailure.invalidImage }
        return output as Data
    }
}

actor DragFiles {
    static let shared = DragFiles(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ClipDesk-Drag-JPG"))
    let directory: URL

    init(directory: URL) { self.directory = directory }

    func create(_ bytes: Data) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("ClipDesk-\(UUID().uuidString).jpg")
        guard fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw StorageFailure.unavailable
        }
        do {
            try bytes.write(to: url)
            return url
        } catch {
            remove(url)
            throw error
        }
    }

    func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    func cleanupAfterLaunch() { try? purgeExports() }

    func purgeExports() throws {
        let fm = FileManager.default
        do {
            guard try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
                throw ResetFailure.unsafePath
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        }
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.lastPathComponent.hasPrefix("ClipDesk-") && file.pathExtension == "jpg" {
            guard try fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular else {
                throw ResetFailure.unsafePath
            }
            try fm.removeItem(at: file)
        }
    }

    func expire(_ url: URL) async {
        try? await Task.sleep(for: .seconds(600))
        remove(url)
    }
}

struct ImageFileDrag: NSViewRepresentable {
    let failed: @MainActor () -> Void
    let load: @MainActor () -> (@Sendable () async throws -> Data)?

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.image = NSImage(systemSymbolName: "hand.draw.fill", accessibilityDescription: "Seret JPG")?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .semibold))
        view.contentTintColor = .white
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.systemIndigo.cgColor
        view.layer?.cornerRadius = 9
        view.toolTip = "Seret sebagai file JPG"
        view.setAccessibilityLabel("Seret sebagai file JPG")
        return view
    }

    func updateNSView(_ view: Handle, context: Context) {
        view.load = load
        view.failed = failed
    }

    final class Handle: NSImageView, NSDraggingSource {
        var load: (@MainActor () -> (@Sendable () async throws -> Data)?)?
        var failed: (@MainActor () -> Void)?
        private var origin: NSPoint?
        private var preparation: Task<Void, Never>?
        private var exported: URL?
        private var tracking: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseEntered(with event: NSEvent) { highlight(true) }
        override func mouseExited(with event: NSEvent) { highlight(false) }
        private func highlight(_ active: Bool) {
            layer?.backgroundColor = (active ? NSColor.systemBlue : NSColor.systemIndigo).cgColor
            if active && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
                pulse.values = [1, 1.12, 1]
                pulse.duration = 0.22
                layer?.add(pulse, forKey: "hover")
            }
        }

        override func mouseDown(with event: NSEvent) {
            preparation?.cancel()
            origin = event.locationInWindow
        }
        override func mouseUp(with event: NSEvent) {
            origin = nil
            preparation?.cancel()
        }
        override func mouseDragged(with event: NSEvent) {
            guard let origin, hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) >= 3,
                  let contents = load?(), let image else { return }
            self.origin = nil
            preparation = Task {
                do {
                    let data = try await contents()
                    try Task.checkCancellation()
                    let url = try await DragFiles.shared.create(data)
                    guard !Task.isCancelled, window?.isVisible == true, load?() != nil,
                          NSEvent.pressedMouseButtons & 1 != 0 else {
                        await DragFiles.shared.remove(url)
                        return
                    }
                    exported = url
                    let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                    item.setDraggingFrame(bounds, contents: image)
                    beginDraggingSession(with: [item], event: event, source: self)
                } catch {
                    if !Task.isCancelled { failed?() }
                }
            }
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            guard let url = exported else { return }
            exported = nil
            Task {
                if operation.isEmpty { await DragFiles.shared.remove(url) }
                else { await DragFiles.shared.expire(url) }
            }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
    }
}
