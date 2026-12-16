import Carbon.HIToolbox
import Foundation

/// A global hotkey registered with Carbon. Unlike an `NSEvent` global monitor
/// this needs no Accessibility permission — and, importantly, registration
/// *fails* with `eventHotKeyExistsErr` when another app already owns the
/// combination, which lets us avoid stealing a shortcut the user relies on.
final class HotKey {
    struct Combination {
        var keyCode: UInt32
        var modifiers: UInt32
        var label: String
    }

    let combination: Combination

    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let callback: () -> Void

    private static var instances: [UInt32: HotKey] = [:]
    private static var nextID: UInt32 = 1

    private init?(_ combination: Combination, callback: @escaping () -> Void) {
        self.combination = combination
        self.callback = callback

        let id = HotKey.nextID
        HotKey.nextID += 1

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            HotKey.instances[hotKeyID.id]?.callback()
            return noErr
        }, 1, &eventType, nil, &handler)

        let hotKeyID = EventHotKeyID(signature: OSType(0x434C4644 /* "CLFD" */), id: id)
        let status = RegisterEventHotKey(combination.keyCode, combination.modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        // eventHotKeyExistsErr (-9878) means another application holds it.
        guard status == noErr else {
            if let handler { RemoveEventHandler(handler) }
            return nil
        }

        HotKey.instances[id] = self
    }

    /// Tries each combination in order and returns the first one that is actually
    /// free. Returns nil only if every candidate is already taken.
    static func registerFirstAvailable(_ candidates: [Combination],
                                       callback: @escaping () -> Void) -> HotKey? {
        for candidate in candidates {
            if let hotKey = HotKey(candidate, callback: callback) { return hotKey }
        }
        return nil
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

extension HotKey.Combination {
    static let command = UInt32(cmdKey)
    static let option = UInt32(optionKey)
    static let control = UInt32(controlKey)
    static let shift = UInt32(shiftKey)

    /// Preference order for the toggle shortcut. Deliberately starts with
    /// multi-modifier combinations, which are far less likely to already be
    /// claimed by the system or by a launcher.
    static let togglePanelCandidates: [HotKey.Combination] = [
        .init(keyCode: UInt32(kVK_ANSI_C), modifiers: control | option | command, label: "⌃⌥⌘C"),
        .init(keyCode: UInt32(kVK_Space), modifiers: control | option, label: "⌃⌥Space"),
        .init(keyCode: UInt32(kVK_Space), modifiers: option | shift, label: "⌥⇧Space"),
        .init(keyCode: UInt32(kVK_ANSI_J), modifiers: control | option | command, label: "⌃⌥⌘J"),
        .init(keyCode: UInt32(kVK_Space), modifiers: option, label: "⌥Space"),
    ]

    /// A `hotKey` default such as "ctrl+opt+space" or "cmd+shift+k" overrides the
    /// candidate list entirely.
    static func fromUserDefaults() -> HotKey.Combination? {
        guard let raw = UserDefaults.standard.string(forKey: "hotKey")?.lowercased(),
              !raw.isEmpty
        else { return nil }

        var modifiers: UInt32 = 0
        var keyName = ""
        for part in raw.split(separator: "+").map(String.init) {
            switch part.trimmingCharacters(in: .whitespaces) {
            case "cmd", "command": modifiers |= command
            case "opt", "option", "alt": modifiers |= option
            case "ctrl", "control": modifiers |= control
            case "shift": modifiers |= shift
            case let other: keyName = other
            }
        }

        let keyCodes: [String: Int] = [
            "space": kVK_Space, "return": kVK_Return, "tab": kVK_Tab,
            "a": kVK_ANSI_A, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "f": kVK_ANSI_F,
            "g": kVK_ANSI_G, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "o": kVK_ANSI_O, "p": kVK_ANSI_P, "s": kVK_ANSI_S,
        ]
        guard let code = keyCodes[keyName], modifiers != 0 else { return nil }

        var label = ""
        if modifiers & control != 0 { label += "⌃" }
        if modifiers & option != 0 { label += "⌥" }
        if modifiers & shift != 0 { label += "⇧" }
        if modifiers & command != 0 { label += "⌘" }
        label += keyName == "space" ? "Space" : keyName.uppercased()

        return .init(keyCode: UInt32(code), modifiers: modifiers, label: label)
    }
}
