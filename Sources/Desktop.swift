import AppKit
import ApplicationServices
import Carbon

enum PanelGeometry {
    static let radius: CGFloat = 19
    static let width: CGFloat = 518
    static func mask() -> NSImage {
        let side = 2 * radius + 2
        let image = NSImage(size:NSSize(width:side,height:side),flipped:false) { bounds in
            NSColor.black.setFill()
            NSBezierPath(roundedRect:bounds,xRadius:radius,yRadius:radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top:radius,left:radius,bottom:radius,right:radius)
        image.resizingMode = .stretch
        return image
    }
    // AX coordinates start at the upper left of the primary screen, including on secondary displays.
    static func appKitRect(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x:rect.minX,y:primaryTop - rect.maxY,width:rect.width,height:rect.height)
    }
    // In top-left AX coordinates, a zero-length range can be one line above its glyph.
    // Require corroborating evidence rather than moving every application's caret.
    static func verifiedCaret(_ caret: CGRect, glyph: CGRect?, field: CGRect?) -> CGRect {
        guard caret.width <= 2, caret.height > 0 else { return caret }
        if let glyph {
            let nearby = min(abs(caret.minX - glyph.minX),abs(caret.minX - glyph.maxX)) <= 2
            if nearby, abs(glyph.minY - caret.maxY) <= 2, abs(glyph.height - caret.height) <= 2 {
                return CGRect(x:caret.minX,y:glyph.minY,width:caret.width,height:glyph.height)
            }
        } else if let field, caret.minY < field.minY - 1,
                  caret.maxY >= field.minY - 1, caret.maxY + caret.height <= field.maxY + 1 {
            // Empty AppKit fields may report a caret above the field itself.
            return caret.offsetBy(dx:0,dy:caret.height)
        }
        return caret
    }
    static func placed(near anchor: CGRect, visible: CGRect, height: CGFloat) -> CGRect {
        let safe = visible.insetBy(dx:8,dy:8)
        let x = min(max(anchor.minX - 18,safe.minX),max(safe.minX,safe.maxX-width))
        let below = anchor.minY - 8 - safe.minY
        let above = safe.maxY - anchor.maxY - 8
        let y = below >= height || below >= above ? anchor.minY - 8 - height : anchor.maxY + 8
        return CGRect(x:round(x),y:round(max(safe.minY,min(safe.maxY-height,y))),width:width,height:height)
    }
}

@MainActor final class EnglishInput {
    private var previous: TISInputSource?
    private var selected: String?
    private static func string(_ source: TISInputSource, _ property: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source,property) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }
    private static func identifier(_ source: TISInputSource) -> String? {
        string(source,kTISPropertyInputSourceID)
    }
    static func preferredIDs(_ ids: [String], current: String?) -> String? {
        let english = ["com.apple.keylayout.ABC","com.apple.keylayout.US","com.apple.keylayout.British",
                       "com.apple.keylayout.Australian","com.apple.keylayout.USExtended","com.apple.keylayout.Dvorak"]
        if let current, ids.contains(current) { return current }
        return english.first(where:ids.contains) ?? ids.first
    }
    func begin() {
        guard previous == nil, let old = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        let filter = [kTISPropertyInputSourceType as String:kTISTypeKeyboardLayout as String,
                      kTISPropertyInputSourceIsASCIICapable as String:true] as CFDictionary
        guard let array = TISCreateInputSourceList(filter,false)?.takeRetainedValue() as? [TISInputSource] else { return }
        let candidates = array.filter { source in
            guard let raw = TISGetInputSourceProperty(source,kTISPropertyInputSourceLanguages) else { return false }
            let languages = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as NSArray
            return languages.contains("en")
        }
        let oldID = Self.identifier(old)
        let ids = candidates.compactMap(Self.identifier)
        var english = Self.preferredIDs(ids,current:oldID).flatMap { id in candidates.first { Self.identifier($0) == id } }
        if english == nil { english = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() }
        guard let english, let id = Self.identifier(english), id != oldID, TISSelectInputSource(english) == noErr else { return }
        previous = old
        selected = id
    }
    func end() {
        defer { previous = nil; selected = nil }
        guard let previous, let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              Self.identifier(now) == selected else { return }
        TISSelectInputSource(previous)
    }
}

@MainActor enum AccessibilityAccess {
    static var allowed: Bool { AXIsProcessTrusted() }
    static func request() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
    }
}

struct Selection: Equatable {
    let start: Int
    let length: Int
    var end: Int? {
        guard start >= 0, length >= 0, start <= Int.max - length else { return nil }
        return start + length
    }
}

@MainActor protocol InsertionTarget {
    func currentSelection() -> Selection?
    func moveCaret(to location: Int) -> Bool
    func insertAtCaret(_ text: String, at position: Int, clipboardValid: () -> Bool) -> Bool
}

@MainActor struct Insertion {
    let target: InsertionTarget
    let original: Selection
    func commit(_ text: String, copiedAt: Int, clipboard: NSPasteboard) -> Bool {
        guard !text.isEmpty, clipboard.changeCount == copiedAt, let end = original.end,
              target.currentSelection() == original else { return false }
        if original.length > 0 {
            // Collapse an existing selection to its trailing edge. Never replace the selected text.
            guard target.moveCaret(to:end), target.currentSelection() == Selection(start:end,length:0) else { return false }
        }
        guard clipboard.changeCount == copiedAt else { return false }
        return target.insertAtCaret(text,at:end) { clipboard.changeCount == copiedAt }
    }
}

private extension AXUIElement {
    func attribute(_ name: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self,name as CFString,&raw) == .success else { return nil }
        return raw
    }
    func element(_ name: String) -> AXUIElement? {
        guard let raw = attribute(name), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    func number<T>(_ name: String, _ kind: AXValueType, into result: inout T) -> Bool {
        guard let raw = attribute(name), CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to:&result) { AXValueGetValue(raw as! AXValue,kind,$0) }
    }
    func writable(_ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self,name as CFString,&settable) == .success && settable.boolValue
    }
    func selection() -> Selection? {
        var range = CFRange()
        guard number(kAXSelectedTextRangeAttribute,.cfRange,into:&range) else { return nil }
        let result = Selection(start:range.location,length:range.length)
        return result.end != nil ? result : nil
    }
    func caret(at location: Int) -> CGRect? {
        guard let caret = bounds(at:location,length:0) else { return nil }
        guard caret.width <= 2 else { return caret }
        let neighbor = bounds(at:location,length:1) ?? (location > 0 ? bounds(at:location-1,length:1) : nil)
        return PanelGeometry.verifiedCaret(caret,glyph:neighbor,field:neighbor == nil ? fieldRect() : nil)
    }
    private func bounds(at location: Int, length: Int) -> CGRect? {
        var range = CFRange(location:location,length:length)
        var raw: CFTypeRef?
        guard let param = AXValueCreate(.cfRange,&range),
              AXUIElementCopyParameterizedAttributeValue(self,kAXBoundsForRangeParameterizedAttribute as CFString,param,&raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(raw as! AXValue,.cgRect,&rect), rect.height > 0, rect.height < 180,
              rect.width >= 0, rect.width < 180, rect.minX.isFinite, rect.minY.isFinite else { return nil }
        return rect
    }
    func fieldRect() -> CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard number(kAXPositionAttribute,.cgPoint,into:&origin), number(kAXSizeAttribute,.cgSize,into:&size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin:origin,size:size)
    }
}

@MainActor final class ExternalField: InsertionTarget {
    private let app: AXUIElement
    private let field: AXUIElement
    private let window: AXUIElement?
    private let pid: pid_t
    private init(app: AXUIElement, field: AXUIElement, pid: pid_t) {
        self.app = app; self.field = field; self.pid = pid
        window = field.element(kAXWindowAttribute)
    }
    static func capture() -> (CGRect?,Insertion?) {
        guard AccessibilityAccess.allowed, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return (nil,nil) }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app,0.10)
        guard let field = app.element(kAXFocusedUIElementAttribute) else { return (nil,nil) }
        AXUIElementSetMessagingTimeout(field,0.08)
        let target = ExternalField(app:app,field:field,pid:front.processIdentifier)
        guard target.isEditable else { return (nil,nil) }
        let range = field.selection()
        if let ranges = field.attribute(kAXSelectedTextRangesAttribute) as? NSArray, ranges.count > 1 { return (nil,nil) }
        let cursor = range?.end.flatMap { field.caret(at:$0) }
        let rect = (cursor ?? field.fieldRect()).map { PanelGeometry.appKitRect($0,primaryTop:NSScreen.screens.first?.frame.maxY ?? 0) }
        return (rect,range.map { Insertion(target:target,original:$0) })
    }
    private var isEditable: Bool {
        guard let role = field.attribute(kAXRoleAttribute) as? String,
              (field.attribute(kAXSubroleAttribute) as? String) != kAXSecureTextFieldSubrole,
              (field.attribute("AXProtectedContent") as? Bool) != true,
              (field.attribute(kAXEnabledAttribute) as? Bool) != false,
              (field.attribute("AXEditable") as? Bool) != false else { return false }
        return [kAXTextAreaRole,kAXTextFieldRole,kAXComboBoxRole].contains(role) ||
            field.writable(kAXSelectedTextAttribute) || (field.attribute("AXEditable") as? Bool) == true
    }
    private var focused: Bool {
        guard AccessibilityAccess.allowed, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let active = app.element(kAXFocusedUIElementAttribute), CFEqual(active,field) else { return false }
        if let window {
            guard let current = active.element(kAXWindowAttribute), CFEqual(current,window) else { return false }
        }
        return isEditable
    }
    func currentSelection() -> Selection? {
        guard focused else { return nil }
        return field.selection()
    }
    func moveCaret(to location: Int) -> Bool {
        var range = CFRange(location:location,length:0)
        guard let wrapped = AXValueCreate(.cfRange,&range) else { return false }
        return AXUIElementSetAttributeValue(field,kAXSelectedTextRangeAttribute as CFString,wrapped) == .success
    }
    func insertAtCaret(_ text: String, at position: Int, clipboardValid: () -> Bool) -> Bool {
        let direct = field.writable(kAXSelectedTextAttribute)
        guard focused, field.selection() == Selection(start:position,length:0), clipboardValid() else { return false }
        if direct {
            // Never set AXValue. A failed write can be ambiguous, so do not paste a second time.
            return AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,text as CFString) == .success
        }
        // Some web editors expose a caret but not writable AXSelectedText. Paste only into the captured process.
        guard let down = CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:true),
              let up = CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.postToPid(pid); up.postToPid(pid)
        return true
    }
}
