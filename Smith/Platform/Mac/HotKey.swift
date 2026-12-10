#if os(macOS)
import SwiftUI
import Carbon.HIToolbox
import SmithCore

/// ⌥Space opens Smith's panel from anywhere. Carbon hotkeys work inside the sandbox
/// and need no Accessibility permission.
@MainActor
final class HotKey {
    static let shared = HotKey()
    private var hotKeyRef: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: (@MainActor () -> Void)?

    func register(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in HotKey.shared.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
        let hotKeyID = EventHotKeyID(signature: OSType(0x534D5448), id: 1) // "SMTH"
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handler { RemoveEventHandler(handler) }
        hotKeyRef = nil; handler = nil
    }
}

#endif
