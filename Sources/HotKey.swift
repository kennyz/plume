import Carbon
import AppKit

struct Shortcut: Equatable {
    let code: Int
    let mask: Int

    static let presets = [
        Shortcut(code:kVK_Space,mask:optionKey),
        Shortcut(code:kVK_Space,mask:controlKey),
        Shortcut(code:kVK_Space,mask:controlKey | optionKey),
        Shortcut(code:kVK_Space,mask:optionKey | shiftKey),
        Shortcut(code:kVK_Space,mask:cmdKey | shiftKey),
        Shortcut(code:kVK_ANSI_E,mask:controlKey | optionKey),
        Shortcut(code:kVK_ANSI_E,mask:cmdKey | shiftKey)
    ]
    static let standard = presets[0]
    private static let functions = [kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,
                                    kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
    private static let special: [Int:String] = [
        kVK_Space:"Space",kVK_Return:"Return",kVK_Tab:"Tab",kVK_Delete:"Delete",
        kVK_ForwardDelete:"⌦",kVK_LeftArrow:"←",kVK_RightArrow:"→",kVK_UpArrow:"↑",kVK_DownArrow:"↓",
        kVK_PageUp:"Page Up",kVK_PageDown:"Page Down",kVK_Home:"Home",kVK_End:"End",
        kVK_ANSI_KeypadEnter:"Enter",kVK_ANSI_KeypadClear:"Clear"
    ]
    private static let symbols = [(controlKey,"⌃"),(optionKey,"⌥"),(shiftKey,"⇧"),(cmdKey,"⌘")]
    static func from(_ event: NSEvent) -> Self {
        var flags = 0
        if event.modifierFlags.contains(.option) { flags |= optionKey }
        if event.modifierFlags.contains(.control) { flags |= controlKey }
        if event.modifierFlags.contains(.command) { flags |= cmdKey }
        if event.modifierFlags.contains(.shift) { flags |= shiftKey }
        return Self(code:Int(event.keyCode),mask:flags)
    }

    private var keyName: String? {
        if let label = Self.special[code] { return label }
        if let i = Self.functions.firstIndex(of:code) { return "F\(i+1)" }
        guard (0...127).contains(code), code != kVK_Escape,
              let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(layout,kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let keyboard = UnsafeRawPointer(bytes).assumingMemoryBound(to:UCKeyboardLayout.self)
        var chars = [UniChar](repeating:0,count:8)
        var length = 0, dead: UInt32 = 0
        let status = withExtendedLifetime(layout) {
            UCKeyTranslate(keyboard,UInt16(code),UInt16(kUCKeyActionDisplay),0,UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask),&dead,8,&length,&chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let key = String(utf16CodeUnits:chars,count:length).uppercased()
        guard key.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        let keypad = (kVK_ANSI_KeypadDecimal...kVK_ANSI_Keypad9).contains(code)
        return keypad ? "Num " + key : key
    }
    var label: String {
        let modifiers = Self.symbols.compactMap { mask & $0.0 != 0 ? $0.1 : nil }.joined()
        return (modifiers.isEmpty ? "" : modifiers + " ") + (keyName ?? "?")
    }
    func validate() throws {
        let required = cmdKey | optionKey | controlKey
        guard mask & ~(required | shiftKey) == 0, keyName != nil else { throw Problem("无法使用这个按键，请换一个组合。") }
        guard mask & required != 0 || Self.functions.contains(code) else {
            throw Problem("请同时按住 ⌘、⌥ 或 ⌃，也可以单独使用 F1–F20。")
        }
    }
    static func read(from defaults: UserDefaults) -> Shortcut {
        if let fields = defaults.dictionary(forKey:"globalShortcut"),
           let code = fields["code"] as? Int, let mask = fields["mask"] as? Int {
            let saved = Self(code:code,mask:mask)
            if (try? saved.validate()) != nil { return saved }
        }
        let old = defaults.integer(forKey:"shortcut")
        return presets.indices.contains(old) ? presets[old] : standard
    }
    func store(in defaults: UserDefaults) {
        defaults.set(["code":code,"mask":mask],forKey:"globalShortcut")
        if let i = Self.presets.firstIndex(of:self) { defaults.set(i,forKey:"shortcut") }
    }
}

final class HotKey {
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var current: Shortcut?
    private var generation: UInt32 = 0
    var action: ()->Void = {}
    init() {
        var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),{ _,event,context in
            guard let context,let event else { return OSStatus(eventNotHandledErr) }
            var hotID = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,
                                    MemoryLayout<EventHotKeyID>.size,nil,&hotID) == noErr,
                  hotID.signature == 0x504C554D else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            guard owner.current != nil, hotID.id == owner.generation else { return OSStatus(eventNotHandledErr) }
            owner.action()
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
    }
    func matches(_ event: NSEvent) -> Bool { current == Shortcut.from(event) }
    func register(_ shortcut: Shortcut) throws {
        if current == shortcut { return }
        try shortcut.validate()
        guard handler != nil else { throw Problem("无法安装快捷键，请改用菜单栏。") }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature:0x504C554D,id:generation &+ 1)
        // Keep the existing shortcut live until macOS grants the replacement.
        guard RegisterEventHotKey(UInt32(shortcut.code),UInt32(shortcut.mask),id,GetApplicationEventTarget(),0,&ref) == noErr else {
            throw Problem("无法注册 \(shortcut.label)，可能已被占用。请换一个组合。")
        }
        clear()
        generation = id.id
        registration = ref; current = shortcut
    }
    func clear() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil; current = nil
    }
    deinit {
        clear()
        if let handler { RemoveEventHandler(handler) }
    }
}
