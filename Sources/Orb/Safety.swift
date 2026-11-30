#if os(macOS)
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import IOKit.hid

final class EmergencyHotKey {
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    let action: () -> Void
    private(set) var ready = false

    init(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           numericCast(MemoryLayout<EventHotKeyID>.size), nil, &id)
            guard status == noErr, id.signature == 0x4f524221, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<EmergencyHotKey>.fromOpaque(context).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, ctx, &handler)
        guard result == noErr else { return }
        let id = EventHotKeyID(signature: 0x4f524221, id: 1)
        let registered = RegisterEventHotKey(UInt32(kVK_Escape), UInt32(controlKey | optionKey | cmdKey),
                                             id, GetApplicationEventTarget(), 0, &hotkey)
        ready = registered == noErr && hotkey != nil
    }
    deinit {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

enum Permissions {
    static var canListen: Bool { CGPreflightListenEventAccess() }
    static var canPost: Bool { CGPreflightPostEventAccess() }
    static func requestListen() { _ = CGRequestListenEventAccess() }
    static func requestPost() { _ = CGRequestPostEventAccess() }
}
#endif
