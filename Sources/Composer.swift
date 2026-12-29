import AppKit
import SwiftUI

@MainActor final class Composer: ObservableObject {
    enum Phase: Equatable { case idle, waiting, ready, ignored, accepted, failed(String) }
    typealias Process = (String, Provider) async throws -> Suggestion
    var process: Process = { try await Service.run($0,provider:$1) }
    @Published var text = ""
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var result: Suggestion?
    @Published var expanded = false
    @Published var provider: Provider?
    @Published var copyError = false
    weak var editor: ComposerTextView?
    var settings: () -> Void = {}
    var dismiss: () -> Void = {}
    @Published var canInsert = false
    @Published var needsAccess = false
    var copied: (String,Int) -> Void = { _,_ in }
    var board: NSPasteboard = .general
    private var source = ""
    private var revision = 0
    private var task: Task<Void,Never>?
    private var composing = false
    var translating: Bool { source.containsHan }
    var mixed: Bool { translating && source.range(of:"[A-Za-z]",options:.regularExpression) != nil }
    var hasChange: Bool { result != nil && result?.english != source.trimmed }
    var offering: Bool { phase == .ready && hasChange }
    var output: String? { text.trimmed.isEmpty || composing ? nil : text }
    var copyLabel: String {
        if canInsert { return "插入并复制" }
        if phase == .accepted { return translating ? "复制英文" : "复制修改稿" }
        return "复制原文"
    }
    var status: String {
        switch phase {
        case .idle: return "设置 API 后可按 Tab 校正"
        case .waiting: return translating ? "正在补全英文并校正…" : "正在校正…"
        case .accepted: return "已接受修改"
        case .ignored: return "已保留原文"
        case .failed(let error): return error
        case .ready:
            if !hasChange { return "未发现需要修改的地方" }
            if translating { return mixed ? "补全英文并校正" : "英文译文" }
            return result?.kind == "style" ? "更自然的说法" : "校正建议"
        }
    }
    func stop() {
        task?.cancel()
        task = nil
        revision += 1
        if phase == .waiting { phase = .idle }
    }
    func reset() {
        edit("")
        editor?.replace("")
    }
    func changeProvider(_ newProvider: Provider) {
        guard provider != newProvider else { return }
        provider = newProvider
        edit(text)
    }
    // Input changes only invalidate previous work. Only an explicit check sends text.
    func edit(_ value: String, composing: Bool = false) {
        guard value != text || composing != self.composing || result != nil || phase != .idle else { return }
        stop()
        self.composing = composing
        source = value; text = value; result = nil; expanded = false; copyError = false
        phase = .idle
    }
    func tab() {
        guard output != nil, editor?.hasMarkedText() != true else { return }
        switch phase {
        case .idle, .failed: check()
        case .ready: accept()
        case .ignored: undo()
        case .waiting, .accepted: break
        }
    }
    private func check() {
        guard let provider else { settings(); return }
        let value = text
        guard value.count <= 8000 else { phase = .failed("请缩短到 8,000 字以内。"); return }
        stop()
        phase = .waiting
        let id = revision, run = process
        task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let answer = try await run(value,provider)
                guard !Task.isCancelled, let self, id == self.revision else { return }
                self.result = answer
                self.expanded = self.hasChange && !answer.reason.isEmpty
                self.phase = .ready
            } catch {
                guard !Task.isCancelled, let self, id == self.revision else { return }
                self.phase = .failed(Service.message(error))
            }
        }
    }
    func focus() { if let editor { editor.window?.makeFirstResponder(editor) } }
    func accept() {
        guard offering, let result else { return }
        text = result.english; phase = .accepted
        editor?.replace(text); focus()
    }
    func ignore() {
        guard offering else { return }
        phase = .ignored; expanded = false; focus()
    }
    func undo() {
        guard phase == .accepted || phase == .ignored else { return }
        text = source; phase = .ready
        expanded = result?.reason.isEmpty == false
        editor?.replace(text); focus()
    }
    func copy() {
        guard editor?.hasMarkedText() != true, let value = output else { return }
        board.clearContents()
        if board.setString(value,forType:.string) {
            let stamp = board.changeCount
            reset()
            copied(value,stamp)
        }
        else { copyError = true }
    }
}
