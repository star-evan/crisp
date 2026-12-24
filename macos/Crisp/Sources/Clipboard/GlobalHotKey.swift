import AppKit
import Carbon

struct CustomHotKey: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var displayString: String
}

enum HotKeyPreset: String, CaseIterable {
    case shiftCmdV = "shift_cmd_v"
    case shiftCmdC = "shift_cmd_c"
    case optionCmdV = "option_cmd_v"
    case optionCmdC = "option_cmd_c"
    case optionSpace = "option_space"
    case ctrlOptionV = "ctrl_option_v"

    var displayLabel: String {
        switch self {
        case .shiftCmdV: return "⇧⌘V (Shift + Command + V)"
        case .shiftCmdC: return "⇧⌘C (Shift + Command + C)"
        case .optionCmdV: return "⌥⌘V (Option + Command + V)"
        case .optionCmdC: return "⌥⌘C (Option + Command + C)"
        case .optionSpace: return "⌥Space (Option + Space)"
        case .ctrlOptionV: return "⌃⌥V (Control + Option + V)"
        }
    }

    var shortGlyph: String {
        switch self {
        case .shiftCmdV: return "⇧⌘V"
        case .shiftCmdC: return "⇧⌘C"
        case .optionCmdV: return "⌥⌘V"
        case .optionCmdC: return "⌥⌘C"
        case .optionSpace: return "⌥Space"
        case .ctrlOptionV: return "⌃⌥V"
        }
    }

    var carbonKeyCode: UInt32 {
        switch self {
        case .shiftCmdV, .optionCmdV, .ctrlOptionV: return UInt32(kVK_ANSI_V)
        case .shiftCmdC, .optionCmdC: return UInt32(kVK_ANSI_C)
        case .optionSpace: return UInt32(kVK_Space)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .shiftCmdV: return UInt32(cmdKey | shiftKey)
        case .shiftCmdC: return UInt32(cmdKey | shiftKey)
        case .optionCmdV: return UInt32(cmdKey | optionKey)
        case .optionCmdC: return UInt32(cmdKey | optionKey)
        case .optionSpace: return UInt32(optionKey)
        case .ctrlOptionV: return UInt32(controlKey | optionKey)
        }
    }
}

@MainActor
final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    var onTrigger: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    private static let presetDefaultsKey = "CrispHotKeyPreset"
    private static let customDefaultsKey = "CrispCustomHotKey"

    var customHotKey: CustomHotKey? {
        get {
            guard let data = UserDefaults.standard.data(forKey: Self.customDefaultsKey) else { return nil }
            return try? JSONDecoder().decode(CustomHotKey.self, from: data)
        }
        set {
            if let val = newValue, let data = try? JSONEncoder().encode(val) {
                UserDefaults.standard.set(data, forKey: Self.customDefaultsKey)
                registerRaw(keyCode: val.keyCode, modifiers: val.carbonModifiers)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.customDefaultsKey)
                register(preset: currentPreset)
            }
        }
    }

    var currentPreset: HotKeyPreset {
        get {
            if let raw = UserDefaults.standard.string(forKey: Self.presetDefaultsKey),
               let preset = HotKeyPreset(rawValue: raw) {
                return preset
            }
            return .shiftCmdV
        }
        set {
            UserDefaults.standard.removeObject(forKey: Self.customDefaultsKey)
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.presetDefaultsKey)
            register(preset: newValue)
        }
    }

    var activeShortGlyph: String {
        if let custom = customHotKey {
            return custom.displayString
        }
        return currentPreset.shortGlyph
    }

    private init() {}

    func install() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData = userData, let event = event else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if status == noErr && hotKeyID.id == 1 {
                    let rawAddr = Int(bitPattern: userData)
                    DispatchQueue.main.async {
                        guard let ptr = UnsafeMutableRawPointer(bitPattern: rawAddr) else { return }
                        let mgr = Unmanaged<GlobalHotKeyManager>.fromOpaque(ptr).takeUnretainedValue()
                        mgr.onTrigger?()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        if let custom = customHotKey {
            registerRaw(keyCode: custom.keyCode, modifiers: custom.carbonModifiers)
        } else {
            register(preset: currentPreset)
        }
    }

    func register(preset: HotKeyPreset) {
        registerRaw(keyCode: preset.carbonKeyCode, modifiers: preset.carbonModifiers)
    }

    func registerRaw(keyCode: UInt32, modifiers: UInt32) {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4352_5350), id: 1) // 'CRSP'
        RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        return carbon
    }

    static func formatShortcut(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String?) -> String {
        var out = ""
        if flags.contains(.control) { out += "⌃" }
        if flags.contains(.option) { out += "⌥" }
        if flags.contains(.shift) { out += "⇧" }
        if flags.contains(.command) { out += "⌘" }

        switch Int(keyCode) {
        case kVK_Space: out += "Space"
        case kVK_Return: out += "↩"
        case kVK_Tab: out += "⇥"
        case kVK_Delete: out += "⌫"
        default:
            let keyStr = (characters ?? "").uppercased()
            out += keyStr.isEmpty ? "Key\(keyCode)" : keyStr
        }
        return out
    }
}
