import Carbon
import Foundation
import Observation

struct ShortcutBinding: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32

    static let choices: [(name: String, code: UInt32)] = [
        ("A", 0), ("B", 11), ("C", 8), ("D", 2), ("E", 14), ("F", 3), ("G", 5), ("H", 4),
        ("I", 34), ("J", 38), ("K", 40), ("L", 37), ("M", 46), ("N", 45), ("O", 31), ("P", 35),
        ("R", 15), ("S", 1), ("T", 17), ("U", 32), ("V", 9), ("W", 13), ("X", 7), ("Y", 16), ("Z", 6)
    ]

    static let masks: [(name: String, value: UInt32)] = [
        ("⌃⇧", UInt32(controlKey | shiftKey)), ("⌃⌥", UInt32(controlKey | optionKey)),
        ("⌘⇧", UInt32(cmdKey | shiftKey)), ("⌘⌥", UInt32(cmdKey | optionKey)),
        ("⌃⌥⇧", UInt32(controlKey | optionKey | shiftKey))
    ]

    static let standard = ShortcutBinding(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey))
    var isValid: Bool {
        Self.choices.contains { $0.code == keyCode } && Self.masks.contains { $0.value == modifiers }
    }
    var label: String {
        (Self.masks.first { $0.value == modifiers }?.name ?? "") +
            (Self.choices.first { $0.code == keyCode }?.name ?? "")
    }
}

enum ShortcutFailure: Error, Equatable {
    case invalid
    case registration(Int32)
}

@MainActor
protocol ShortcutBackend {
    func register(_ binding: ShortcutBinding, id: UInt32) throws
    func unregister(id: UInt32) throws
}

@MainActor
final class CarbonShortcutBackend: ShortcutBackend {
    private static let signature: OSType = 0x434C5044
    private var handler: EventHandlerRef?
    private var keys: [UInt32: EventHotKeyRef] = [:]
    var triggered: ((UInt32) -> Void)?

    func register(_ binding: ShortcutBinding, id: UInt32) throws {
        if handler == nil {
            var specification = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), Self.handleEvent, 1, &specification,
                                             Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { throw ShortcutFailure.registration(status) }
        }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(binding.keyCode, binding.modifiers,
                                        EventHotKeyID(signature: Self.signature, id: id),
                                        GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            removeIdleHandler()
            throw ShortcutFailure.registration(status)
        }
        keys[id] = ref
    }

    func unregister(id: UInt32) throws {
        guard let ref = keys[id] else { return }
        let status = UnregisterEventHotKey(ref)
        guard status == noErr else { throw ShortcutFailure.registration(status) }
        keys[id] = nil
        removeIdleHandler()
    }

    private func removeIdleHandler() {
        guard keys.isEmpty, let handler else { return }
        RemoveEventHandler(handler)
        self.handler = nil
    }

    // Application EventTarget calls this callback on the main AppKit event loop.
    private static let handleEvent: EventHandlerUPP = { _, event, context in
        guard let event, let context, Thread.isMainThread else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        let status = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
        guard status == noErr, key.signature == 0x434C5044 else { return OSStatus(eventNotHandledErr) }
        let id = key.id
        let backend = Unmanaged<CarbonShortcutBackend>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { backend.triggered?(id) }
        return noErr
    }
}

@Observable
@MainActor
final class GlobalShortcut {
    private static let disabledKey = "clipdesk.shortcutDisabled"
    private static let bindingKey = "clipdesk.shortcutBinding"
    private let defaults: UserDefaults
    private let backend: any ShortcutBackend
    private var activeID: UInt32?
    private var token: UInt32 = 0
    private(set) var binding: ShortcutBinding
    private(set) var enabled: Bool
    private(set) var active = false
    private(set) var failure: ShortcutFailure?
    var togglePanel: (() -> Void)?

    init(defaults: UserDefaults, backend: any ShortcutBackend) {
        self.defaults = defaults
        self.backend = backend
        let stored = defaults.data(forKey: Self.bindingKey).flatMap { try? JSONDecoder().decode(ShortcutBinding.self, from: $0) }
        binding = stored?.isValid == true ? stored ?? .standard : .standard
        enabled = !defaults.bool(forKey: Self.disabledKey)
        if let carbon = backend as? CarbonShortcutBackend {
            carbon.triggered = { [weak self] id in
                guard self?.activeID == id else { return }
                self?.togglePanel?()
            }
        }
    }

    func start() {
        if enabled { configure(binding, enabled: true) }
    }

    func configure(_ proposed: ShortcutBinding, enabled requested: Bool) {
        guard proposed.isValid else { failure = .invalid; return }
        failure = nil
        if requested && proposed == binding && active { return }
        do {
            if requested {
                token &+= 1
                let next = token
                try backend.register(proposed, id: next)
                do {
                    if let activeID { try backend.unregister(id: activeID) }
                } catch {
                    try? backend.unregister(id: next)
                    throw error
                }
                activeID = next
            } else if let activeID {
                try backend.unregister(id: activeID)
                self.activeID = nil
            }
            active = requested
            enabled = requested
            binding = proposed
            defaults.set(!requested, forKey: Self.disabledKey)
            if let value = try? JSONEncoder().encode(proposed) { defaults.set(value, forKey: Self.bindingKey) }
        } catch let error as ShortcutFailure {
            failure = error
        } catch {
            failure = .registration(-1)
        }
    }

    func stop() {
        if let activeID {
            do {
                try backend.unregister(id: activeID)
                self.activeID = nil
                active = false
            } catch let error as ShortcutFailure {
                failure = error
            } catch { failure = .registration(-1) }
        }
    }
}
