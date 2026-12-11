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
    /// Why the shortcut isn't working (another app has ⌥Space, say), for Settings to show; nil when it is.
    private(set) var problem: String?

    /// "SMTH": the signature Smith's hotkey is registered under.
    private static let signature = OSType(0x534D5448)

    /// Registers the shortcut. False (with `problem` set) when the system refused it.
    @discardableResult
    func register(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) -> Bool {
        unregister()
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in HotKey.shared.action?() }
            return noErr
        }, 1, &eventSpec, nil, &handler)
        guard handlerStatus == noErr else {
            handler = nil
            problem = "The ⌥Space shortcut couldn’t be set up (error \(handlerStatus))."
            return false
        }
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: 1)
        let registerStatus = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard registerStatus == noErr else {
            hotKeyRef = nil
            problem = registerStatus == OSStatus(eventHotKeyExistsErr)
                ? "Another app is already using ⌥Space, so it doesn’t open Smith. The menu bar icon and the Dock still do."
                : "The ⌥Space shortcut couldn’t be registered (error \(registerStatus))."
            return false
        }
        problem = nil
        return true
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handler { RemoveEventHandler(handler) }
        hotKeyRef = nil; handler = nil
    }
}

#endif
