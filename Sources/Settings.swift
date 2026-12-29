import SwiftUI

@MainActor final class ShortcutRecorder: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var warning = ""
    private var monitor: Any?
    private var completion: ((Shortcut)->Void)?

    func begin(_ callback: @escaping (Shortcut)->Void) {
        stop()
        NSApp.keyWindow?.makeFirstResponder(nil)
        completion = callback
        recording = true
        // A temporary local event monitor only sees events delivered to Plume.
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown]) { [weak self] event in
            guard let self, self.recording else { return event }
            if event.type != .keyDown {
                self.stop()
                return event
            }
            if event.keyCode == 53 { self.stop() }
            else if !event.isARepeat { self.receive(Shortcut.from(event)) }
            return nil
        }
    }
    func receive(_ shortcut: Shortcut) {
        guard recording else { return }
        do {
            try shortcut.validate()
            let callback = completion
            stop()
            callback?(shortcut)
        } catch { warning = Service.message(error) }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        completion = nil
        recording = false
        warning = ""
    }
}

struct SettingsView: View {
    @ObservedObject var recorder: ShortcutRecorder
    @State var draft: Provider
    @State var shortcut: Shortcut
    @State var message: String
    @State private var access = AccessibilityAccess.allowed
    @State private var testing = false
    @State private var request: Task<Void,Never>?
    var save: (Provider,Shortcut) throws -> Void
    var cancel: () -> Void

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Image(nsImage:Feather.image).resizable().frame(width:30,height:30)
                Text("Plume").font(.custom("Palatino-BoldItalic",size:26))
                Spacer()
                Text("OpenAI 兼容接口").foregroundStyle(.secondary)
            }
            Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:12) {
                GridRow {
                    Text("API 地址")
                    TextField("https://api.example.com/v1",text:$draft.address)
                        .onChange(of:draft.address) { old,new in
                            var previous = draft; previous.address = old
                            if (try? previous.endpoint()) != (try? draft.endpoint()) { draft.key = "" }
                        }
                }
                GridRow {
                    Text("模型 ID")
                    TextField("服务端提供的模型名称",text:$draft.model)
                }
                GridRow {
                    Text("API Key")
                    SecureField("可留空，保存在 macOS 钥匙串",text:$draft.key)
                }
                GridRow {
                    Text("呼出快捷键")
                    VStack(alignment:.leading,spacing:5) {
                        HStack(spacing:8) {
                            Button {
                                if recorder.recording { recorder.stop() }
                                else {
                                    message = ""
                                    recorder.begin { value in shortcut = value }
                                }
                            } label: {
                                HStack(spacing:5) {
                                    Image(systemName:recorder.recording ? "keyboard" : "pencil")
                                    Text(recorder.recording ? "请按快捷键…" : shortcut.label)
                                        .fontWeight(.medium)
                                }.frame(width:128,height:20)
                            }
                            .help("点击后按下新组合，Esc 取消录入")
                            .accessibilityLabel(recorder.recording ? "正在录入快捷键" : "录入快捷键 " + shortcut.label)
                            Menu("预设") {
                                ForEach(Shortcut.presets.indices,id:\.self) { i in
                                    Button(Shortcut.presets[i].label) {
                                        shortcut = Shortcut.presets[i]; message = ""
                                    }
                                }
                            }.frame(width:76)
                            Button("恢复默认") {
                                shortcut = .standard; message = ""
                            }.disabled(shortcut == .standard)
                        }
                        Text(recorder.recording
                            ? (recorder.warning.isEmpty ? "按下新组合，按 Esc 取消录入。" : recorder.warning)
                            : "点击当前组合即可录入，保存后生效。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                    }
                }
                GridRow {
                    Text("光标回填")
                    VStack(alignment:.leading,spacing:4) {
                        if access {
                            Label("已允许辅助功能",systemImage:"checkmark.circle").fontWeight(.medium)
                        } else {
                            Button("开启辅助功能…") { AccessibilityAccess.request() }
                        }
                        Text("快捷键呼出时靠近光标，回车插入并复制。无法定位输入框时只复制。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }.textFieldStyle(.roundedBorder)
            VStack(alignment:.leading,spacing:5) {
                Text("填写基础地址（含版本路径）或完整的 /chat/completions 地址。")
                Text("按 Tab 校正时才发送输入内容，再按 Tab 接受。中文词会按语境补成英文。测试连接只发送固定例句。")
            }.font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
            Divider()
            HStack {
                Button(testing ? "取消测试" : "测试连接",action:test)
                if testing { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消",action:cancel).keyboardShortcut(.cancelAction)
                Button(Preferences.configured ? "保存" : "保存并开始") {
                    do {
                        draft.key = draft.key.trimmed
                        try save(draft,shortcut)
                    } catch { message = Service.message(error) }
                }.keyboardShortcut(.defaultAction).disabled(testing)
            }
        }.onDisappear { request?.cancel(); recorder.stop() }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didResignKeyNotification)) { _ in
            if recorder.recording { recorder.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            access = AccessibilityAccess.allowed
        }
        .onChange(of:draft) { _,_ in request?.cancel(); testing = false; message = "" }
        .padding(22).frame(width:484).fixedSize(horizontal:false,vertical:true)
        .tint(.primary)
    }
    private func test() {
        if testing { request?.cancel(); testing = false; message = ""; return }
        testing = true; message = ""
        var p = draft; p.key = draft.key.trimmed
        request = Task {
            do {
                let start = Date()
                let answer = try await Service.run("I look forward to hear from you.",provider:p)
                guard !Task.isCancelled else { return }
                message = String(format:"连接成功 · %.2f 秒\n",Date().timeIntervalSince(start)) + String(answer.english.prefix(140))
            } catch {
                guard !Task.isCancelled else { return }
                message = Service.message(error)
            }
            testing = false
        }
    }
}
