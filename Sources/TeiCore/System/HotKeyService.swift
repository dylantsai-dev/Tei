import Carbon.HIToolbox
import Foundation

public struct HotKeyDescriptor: Sendable, Equatable {
    public let id: UInt32
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let displayLabel: String

    public init(id: UInt32, keyCode: UInt32, modifiers: UInt32, displayLabel: String) {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayLabel = displayLabel
    }
}

/// 基于 Carbon RegisterEventHotKey 的全局快捷键服务，无需「辅助功能」权限即可生效。
@MainActor
public final class HotKeyService {
    private static let signature: OSType = 0x5445_494B // "TEIK"

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]

    public init() {}

    public func register(_ descriptor: HotKeyDescriptor, handler: @escaping () -> Void) {
        installEventHandlerIfNeeded()
        unregister(id: descriptor.id)

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: descriptor.id)
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            descriptor.keyCode,
            descriptor.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr, let hotKeyRef else { return }
        hotKeyRefs[descriptor.id] = hotKeyRef
        handlers[descriptor.id] = handler
    }

    public func unregister(id: UInt32) {
        if let ref = hotKeyRefs.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
        handlers.removeValue(forKey: id)
    }

    public func unregisterAll() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        handlers.removeAll()

        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let eventRef, let userData else {
                    return OSStatus(eventNotHandledErr)
                }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }

                let service = Unmanaged<HotKeyService>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    service.dispatch(id: id)
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
    }

    private func dispatch(id: UInt32) {
        handlers[id]?()
    }
}
