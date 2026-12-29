import SwiftUI
import AppKit

final class ComposerTextView: NSTextView {
    weak var state: Composer?
    var onResize: ((CGFloat) -> Void)?
    func resizeEditor() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for:textContainer)
        let height = layoutManager.usedRect(for:textContainer).height
        onResize?(min(168,max(28,ceil(height)+3)))
    }
    func replace(_ value: String) {
        string = value
        undoManager?.removeAllActions()
        setSelectedRange(NSRange(location:(value as NSString).length,length:0))
        scrollRangeToVisible(selectedRange())
        resizeEditor()
    }
    override func didChangeText() {
        super.didChangeText()
        resizeEditor()
        state?.edit(string,composing:hasMarkedText())
    }
    override func unmarkText() {
        super.unmarkText()
        if state?.phase == .idle && !string.isEmpty { state?.edit(string) }
    }
    override func keyDown(with event: NSEvent) {
        guard let state, !hasMarkedText() else { super.keyDown(with:event); return }
        switch event.keyCode {
        case 36,76:
            if event.modifierFlags.contains(.shift) { insertNewline(nil) }
            else if !event.isARepeat { state.copy() }
        case 48 where event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty:
            if !event.isARepeat { state.tab() }
        case 53: state.dismiss()
        default: super.keyDown(with:event)
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "z" where state?.phase == .accepted || state?.phase == .ignored: state?.undo()
            case "a": selectAll(nil)
            case "x": cut(nil)
            case "c": copy(nil)
            case "v": pasteAsPlainText(nil)
            case ",": state?.settings()
            default: return super.performKeyEquivalent(with:event)
            }
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
}

struct NativeEditor: NSViewRepresentable {
    let state: Composer
    @Binding var height: CGFloat
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let view = ComposerTextView(frame:NSRect(x:0,y:0,width:480,height:28))
        view.state = state; state.editor = view
        view.isRichText = false; view.drawsBackground = false; view.allowsUndo = true
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width:480,height:CGFloat.greatestFiniteMagnitude)
        view.font = NSFont(name:"AvenirNext-Medium",size:19) ?? .systemFont(ofSize:19)
        view.textColor = .black; view.insertionPointColor = .black
        view.selectedTextAttributes = [.backgroundColor:NSColor(white:0.1,alpha:0.18)]
        view.setAccessibilityLabel("输入英文或中文")
        view.onResize = { value in
            DispatchQueue.main.async { if height != value { height = value } }
        }
        scroll.documentView = view
        view.replace(state.text)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
