import AppKit
import Carbon

enum HotKeyPreset: String, CaseIterable {
    case shiftCmdV = "shift_cmd_v"
    case optionSpace = "option_space"
    case ctrlOptionV = "ctrl_option_v"
    case shiftCmdC = "shift_cmd_c"

    var displayLabel: String {
        switch self {
        case .shiftCmdV: return "⇧⌘V (Shift + Command + V)"
        case .optionSpace: return "⌥Space (Option + Space)"
        case .ctrlOptionV: return "⌃⌥V (Control + Option + V)"
        case .shiftCmdC: return "⇧⌘C (Shift + Command + C)"
        }
    }

    var shortGlyph: String {
        switch self {
        case .shiftCmdV: return "⇧⌘V"
        case .optionSpace: return "⌥Space"
        case .ctrlOptionV: return "⌃⌥V"
        case .shiftCmdC: return "⇧⌘C"
        }
    }

    var carbonKeyCode: UInt32 {
        switch self {
        case .shiftCmdV, .ctrlOptionV: return UInt32(kVK_ANSI_V)
        case .optionSpace: return UInt32(kVK_Space)
        case .shiftCmdC: return UInt32(kVK_ANSI_C)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .shiftCmdV: return UInt32(cmdKey | shiftKey)
        case .optionSpace: return UInt32(optionKey)
        case .ctrlOptionV: return UInt32(controlKey | optionKey)
        case .shiftCmdC: return UInt32(cmdKey | shiftKey)
        }
    }
}

@MainActor
final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    var onTrigger: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    private static let defaultsKey = "CrispHotKeyPreset"

    var currentPreset: HotKeyPreset {
        get {
            if let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
               let preset = HotKeyPreset(rawValue: raw) {
                return preset
            }
            return .shiftCmdV
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.defaultsKey)
            register(preset: newValue)
        }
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

        register(preset: currentPreset)
    }

    func register(preset: HotKeyPreset) {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4352_5350), id: 1) // 'CRSP'
        RegisterEventHotKey(
            preset.carbonKeyCode,
            preset.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }
}
