import AppKit
import SwiftUI

final class QuickPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var localShortcut: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && localShortcut?(event) == true { return }
        super.sendEvent(event)
    }
}

@main @MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var status: NSStatusItem!
    private let state = Composer()
    private lazy var hotKey = HotKey()
    private var preferences: NSWindow?
    private let recorder = ShortcutRecorder()
    private var panel: QuickPanel!
    private var settingsReturn = false
    private var height: CGFloat = 128
    private let english = EnglishInput()
    private var insertion: Insertion?
    private var anchor: CGRect?
    private var placementScreen: NSScreen?
    private var session = 0
    private var notice: NSPanel?
    private var previousApp: NSRunningApplication?
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if NSClassFromString("XCTestCase") != nil { return }
        makeMenu()
        makePanel()
        state.settings = { [weak self] in self?.configure() }
        state.dismiss = { [weak self] in self?.hide() }
        state.copied = { [weak self] value,stamp in self?.finish(value,stamp:stamp) }
        hotKey.action = { [weak self] in
            guard let self else { return }
            if self.recorder.recording, let current = self.hotKey.current {
                self.recorder.receive(current)
            } else { self.toggle() }
        }
        do {
            if Preferences.configured { state.provider = try Preferences.load() }
            try hotKey.register(Preferences.shortcut)
            if state.provider != nil { show() }
            else { configure() }
        } catch { configure(message:Service.message(error)) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication,hasVisibleWindows flag: Bool) -> Bool {
        if let preferences { preferences.makeKeyAndOrderFront(nil) }
        else if !panel.isVisible { show() }
        return true
    }
    private func makeMenu() {
        let bar = NSMenu()
        let app = NSMenu()
        let edit = NSMenu(title:"编辑")
        for submenu in [app,edit] {
            let item = NSMenuItem()
            bar.addItem(item); item.submenu = submenu
        }
        app.addItem(withTitle:"设置…",action:#selector(openSettings),keyEquivalent:",").target = self
        app.addItem(withTitle:"退出 Plume",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        for (name,sel,key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(sel),keyEquivalent:key)
        }
        NSApp.mainMenu = bar
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let img = Feather.image.copy() as! NSImage
        img.size = .init(width:19,height:19); img.isTemplate = true
        status.button?.image = img
        status.button?.toolTip = "Plume · 快捷英文输入"
        status.button?.target = self; status.button?.action = #selector(statusClick)
        status.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
    }
    @objc private func statusClick() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            menu.addItem(withTitle:"快捷输入",action:#selector(toggle),keyEquivalent:"").target = self
            menu.addItem(withTitle:"设置…",action:#selector(openSettings),keyEquivalent:",").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle:"退出 Plume",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
        } else { toggle() }
    }
    @objc private func openSettings() { configure() }
    private func makePanel() {
        panel = QuickPanel(contentRect:.init(x:0,y:0,width:PanelGeometry.width,height:height),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        panel.level = .floating; panel.isMovableByWindowBackground = true
        panel.title = "Plume"; panel.appearance = NSAppearance(named:.aqua)
        panel.delegate = self
        panel.localShortcut = { [weak self] event in
            guard let self, self.hotKey.matches(event), self.state.editor?.hasMarkedText() != true else { return false }
            if !event.isARepeat { self.hide() }
            return true
        }
        let glass = NSVisualEffectView(frame:panel.contentView!.bounds)
        // The material and hosting view need separate clipping. A layer radius alone
        // leaves an unmasked square behind the rounded foreground on some macOS releases.
        glass.maskImage = PanelGeometry.mask()
        glass.blendingMode = .behindWindow; glass.material = .underWindowBackground
        glass.state = .active
        panel.contentView = glass
        let view = NSHostingView(rootView:PanelView(state:state,resize:{ [weak self] h in self?.updateHeight(h) }))
        view.wantsLayer = true
        view.layer?.cornerRadius = PanelGeometry.radius
        view.layer?.cornerCurve = .circular
        view.layer?.masksToBounds = true
        view.sizingOptions = []; view.frame = glass.bounds; view.autoresizingMask = [.width,.height]
        glass.addSubview(view)
    }
    private func updateHeight(_ h: CGFloat) {
        guard abs(height-h) > 0.5, h > 80 else { return }
        height = h
        if let anchor, let screen = placementScreen {
            panel.setFrame(PanelGeometry.placed(near:anchor,visible:screen.visibleFrame,height:h),display:true)
        } else {
            var frame = panel.frame
            frame.origin.y = max((panel.screen?.visibleFrame.minY ?? 0)+6,frame.maxY-h)
            frame.size.height = h
            panel.setFrame(frame,display:true)
        }
        panel.invalidateShadow()
    }
    func windowWillMove(_ notification: Notification) {
        if notification.object as? NSWindow === panel { anchor = nil }
    }
    @objc private func toggle() {
        if let preferences { NSApp.activate(ignoringOtherApps:true); preferences.makeKeyAndOrderFront(nil); return }
        if panel.isVisible { hide() } else { show(atCursor:true) }
    }
    private func show(atCursor: Bool = false) {
        guard !panel.isVisible, preferences == nil else { return }
        session += 1
        let ticket = session
        notice?.orderOut(nil)
        state.needsAccess = !AccessibilityAccess.allowed
        let pointer = NSEvent.mouseLocation
        let mouseScreen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        if atCursor {
            let (rect,target) = ExternalField.capture()
            insertion = target
            let cursorScreen = rect.flatMap { r in
                NSScreen.screens.first { $0.frame.contains(CGPoint(x:r.midX,y:r.midY)) }
            }
            placementScreen = cursorScreen ?? mouseScreen
            if let rect, cursorScreen != nil, rect.height < 150 {
                anchor = rect
            } else {
                anchor = CGRect(origin:pointer,size:.zero)
                placementScreen = mouseScreen
            }
        } else {
            insertion = nil; anchor = nil; placementScreen = mouseScreen
        }
        state.canInsert = insertion != nil
        let frame = placementScreen?.visibleFrame ?? .zero
        if let anchor {
            panel.setFrame(PanelGeometry.placed(near:anchor,visible:frame,height:height),display:true)
        } else {
            panel.setFrameOrigin(NSPoint(x:round(frame.midX-PanelGeometry.width/2),y:round(frame.midY+104-height)))
        }
        panel.makeKeyAndOrderFront(nil)
        state.focus()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session == ticket, self.panel.isKeyWindow else { return }
            self.state.focus()
            self.english.begin()
        }
    }
    private func hide() {
        session += 1
        state.stop()
        insertion = nil; anchor = nil; placementScreen = nil
        state.canInsert = false
        english.end()
        if panel.isVisible { panel.orderOut(nil) }
    }
    private func finish(_ text: String, stamp: Int) {
        let action = insertion
        let previous = panel.frame
        hide()
        guard let action else { return }
        let ticket = session
        DispatchQueue.main.asyncAfter(deadline:.now()+0.075) { [weak self] in
            guard let self, self.session == ticket, !self.panel.isVisible, self.preferences == nil else { return }
            if !action.commit(text,copiedAt:stamp,clipboard:self.state.board) {
                let message = self.state.board.changeCount == stamp ? "未能插入，已复制 · 可按 ⌘V 粘贴" : "剪贴板已变化，已取消插入"
                self.showNotice(message,near:previous)
            }
        }
    }
    private func showNotice(_ message: String,near frame: NSRect) {
        let toast = NSPanel(contentRect:NSRect(x:frame.midX-132,y:frame.midY-18,width:264,height:36),
                            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        toast.backgroundColor = .clear; toast.isOpaque = false; toast.ignoresMouseEvents = true
        toast.level = .floating; toast.hidesOnDeactivate = false
        toast.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient]
        toast.contentView = NSHostingView(rootView:Text(message).font(.system(size:13)).foregroundStyle(.white)
            .frame(width:264,height:36).background(.black.opacity(0.8),in:Capsule()))
        notice = toast
        toast.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline:.now()+1.8) { [weak toast] in toast?.orderOut(nil) }
    }
    func applicationWillTerminate(_ notification: Notification) { english.end() }
    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel {
            DispatchQueue.main.async { [weak self] in
                if let self, self.panel.isVisible && !self.panel.isKeyWindow { self.hide() }
            }
        }
    }
    private func configure(message: String = "") {
        if let preferences { NSApp.activate(ignoringOtherApps:true); preferences.makeKeyAndOrderFront(nil); return }
        settingsReturn = panel.isVisible
        hide()
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        let w = NSWindow(contentRect:.init(x:0,y:0,width:484,height:335),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        w.title = "Plume 设置"; w.isReleasedWhenClosed = false; w.delegate = self
        let view = SettingsView(recorder:recorder,draft:state.provider ?? Preferences.profile(),shortcut:Preferences.shortcut,message:message,save:{ [weak self] p,shortcut in
            guard let self else { return }
            try p.validate()
            let old = self.hotKey.current
            try self.hotKey.register(shortcut)
            do {
                if self.state.provider != p { try Preferences.save(p) }
                shortcut.store(in:Preferences.defaults)
            }
            catch {
                if let old { try? self.hotKey.register(old) } else { self.hotKey.clear() }
                throw error
            }
            self.state.changeProvider(p)
            self.settingsReturn = true
            self.preferences?.close()
        },cancel:{ [weak self] in self?.preferences?.close() })
        let host = NSHostingView(rootView:view)
        w.contentView = host
        w.setContentSize(host.fittingSize)
        preferences = w; w.center()
        NSApp.activate(ignoringOtherApps:true)
        w.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === preferences else { return }
        recorder.stop()
        preferences = nil
        if NSApp.isActive { previousApp?.activate(options:[]) }
        previousApp = nil
        if settingsReturn { DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { [weak self] in self?.show() } }
    }
}
